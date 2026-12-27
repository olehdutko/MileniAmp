#include "AudioMeter.h"
#include <math.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "The render callback requires lock-free atomics");
_Static_assert(sizeof(unsigned int) == sizeof(float), "Peak bits must fit in the atomic");

struct RetroPeak {
    atomic_uint bits;
};

RetroPeak *RetroPeakCreate(void) {
    RetroPeak *peak = malloc(sizeof(*peak));
    if (peak != NULL) {
        atomic_init(&peak->bits, 0);
    }
    return peak;
}

void RetroPeakDestroy(RetroPeak *peak) {
    free(peak);
}

void RetroPeakRecord(RetroPeak *peak, float value) {
    if (!isfinite(value) || value <= 0) {
        return;
    }
    // Positive IEEE 754 floats sort in the same order as their unsigned bits.
    unsigned int candidate;
    memcpy(&candidate, &value, sizeof(value));
    unsigned int current = atomic_load_explicit(&peak->bits, memory_order_relaxed);
    while (candidate > current &&
           !atomic_compare_exchange_weak_explicit(
               &peak->bits, &current, candidate, memory_order_relaxed, memory_order_relaxed)) {
    }
}

float RetroPeakTake(RetroPeak *peak) {
    const unsigned int bits = atomic_exchange_explicit(&peak->bits, 0, memory_order_relaxed);
    float value;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

// The producer and consumer each own a slot. An atomic exchange hands off the
// middle slot. The fresh bit lets the producer replace an unread visual frame.
enum { FreshFrame = 4, CaptureOn = 1 };

struct PCMFrame {
    float samples[RetroPCMFrameCount];
    double rate;
    unsigned int generation;
};

struct RetroPCM {
    struct PCMFrame slots[3];
    atomic_uint middle;
    atomic_uint capture;
    unsigned int writer;
    unsigned int reader;
    unsigned int writingGeneration;
    size_t writingCount;
};

RetroPCM *RetroPCMCreate(void) {
    RetroPCM *buffer = calloc(1, sizeof(*buffer));
    if (buffer != NULL) {
        atomic_init(&buffer->middle, 1);
        atomic_init(&buffer->capture, 0);
        buffer->reader = 2;
    }
    return buffer;
}

void RetroPCMDestroy(RetroPCM *buffer) {
    free(buffer);
}

void RetroPCMSetCapture(RetroPCM *buffer, bool capture) {
    unsigned int previous = atomic_load_explicit(&buffer->capture, memory_order_relaxed);
    atomic_store_explicit(&buffer->capture, ((previous & ~CaptureOn) + 2) | (capture ? CaptureOn : 0),
                          memory_order_release);
}

void RetroPCMWrite(RetroPCM *buffer, const float *samples, size_t count, size_t stride, double rate) {
    const unsigned int generation = atomic_load_explicit(&buffer->capture, memory_order_acquire);
    if ((generation & CaptureOn) == 0 || count == 0 || !isfinite(rate) || rate <= 0) {
        return;
    }
    if (generation != buffer->writingGeneration ||
        buffer->slots[buffer->writer].rate != rate) {
        buffer->writingGeneration = generation;
        buffer->writingCount = 0;
    }

    while (count > 0) {
        struct PCMFrame *frame = &buffer->slots[buffer->writer];
        size_t available = RetroPCMFrameCount - buffer->writingCount;
        size_t length = count < available ? count : available;
        frame->rate = rate;
        for (size_t i = 0; i < length; ++i) {
            float sample = samples[i * stride];
            frame->samples[buffer->writingCount + i] = isfinite(sample) ? sample : 0;
        }
        buffer->writingCount += length;
        count -= length;
        if (count > 0) {
            samples += length * stride;
        }
        if (buffer->writingCount == RetroPCMFrameCount) {
            frame->generation = generation;
            unsigned int previous =
                atomic_exchange_explicit(&buffer->middle, buffer->writer | FreshFrame, memory_order_acq_rel);
            buffer->writer = previous & ~FreshFrame;
            buffer->writingCount = 0;
        }
    }
}

bool RetroPCMTake(RetroPCM *buffer, float *samples, double *rate) {
    if ((atomic_load_explicit(&buffer->middle, memory_order_acquire) & FreshFrame) == 0) {
        return false;
    }
    unsigned int previous = atomic_exchange_explicit(&buffer->middle, buffer->reader, memory_order_acq_rel);
    buffer->reader = previous & ~FreshFrame;
    const struct PCMFrame *frame = &buffer->slots[buffer->reader];
    if (frame->generation != atomic_load_explicit(&buffer->capture, memory_order_acquire)) {
        return false;
    }
    memcpy(samples, frame->samples, sizeof(frame->samples));
    *rate = frame->rate;
    return true;
}

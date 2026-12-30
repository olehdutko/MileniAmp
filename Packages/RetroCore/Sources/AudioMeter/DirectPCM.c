#include "DirectPCM.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2, "The hardware callback needs lock-free frame counters");

struct RetroDirectPCM {
    atomic_ullong written;
    atomic_ullong read;
    atomic_bool formatMismatch;
    size_t capacity;
    unsigned channels;
    unsigned sampleBytes;
    unsigned rightShift;
    AudioDeviceID device;
    AudioDeviceIOProcID proc;
    unsigned char data[];
};

RetroDirectPCM *RetroDirectCreate(size_t capacity, unsigned channels, unsigned sampleBytes,
                                  unsigned rightShift) {
    if (capacity == 0 || (capacity & (capacity - 1)) != 0 || channels == 0 || channels > 2 ||
        sampleBytes < 2 || sampleBytes > 4 || rightShift > 16 ||
        capacity > (SIZE_MAX - sizeof(RetroDirectPCM)) / (channels * sampleBytes)) {
        return NULL;
    }

    RetroDirectPCM *pcm = malloc(sizeof(*pcm) + capacity * channels * sampleBytes);
    if (!pcm) return NULL;
    atomic_init(&pcm->written, 0);
    atomic_init(&pcm->read, 0);
    atomic_init(&pcm->formatMismatch, false);
    pcm->capacity = capacity;
    pcm->channels = channels;
    pcm->sampleBytes = sampleBytes;
    pcm->rightShift = rightShift;
    pcm->device = 0;
    pcm->proc = NULL;
    return pcm;
}

void RetroDirectDestroy(RetroDirectPCM *pcm) {
    RetroDirectStop(pcm);
    // If the driver could still invoke the callback, keep its memory valid.
    if (pcm->proc == NULL) free(pcm);
}

size_t RetroDirectSpace(const RetroDirectPCM *pcm) {
    uint64_t written = atomic_load_explicit(&pcm->written, memory_order_relaxed);
    uint64_t read = atomic_load_explicit(&pcm->read, memory_order_acquire);
    return pcm->capacity - (written - read);
}

size_t RetroDirectWrite(RetroDirectPCM *pcm, const int32_t *samples, size_t frames) {
    uint64_t written = atomic_load_explicit(&pcm->written, memory_order_relaxed);
    size_t space = RetroDirectSpace(pcm);
    if (frames > space) frames = space;

    size_t frameBytes = pcm->channels * pcm->sampleBytes;
    for (size_t frame = 0; frame < frames; ++frame) {
        size_t slot = (written + frame) & (pcm->capacity - 1);
        unsigned char *destination = pcm->data + slot * frameBytes;
        for (unsigned channel = 0; channel < pcm->channels; ++channel) {
            int32_t sample = *samples++;
            uint32_t word = (uint32_t)(sample >> pcm->rightShift);
            for (unsigned byte = 0; byte < pcm->sampleBytes; ++byte) {
                destination[byte] = (unsigned char)(word >> (8 * byte));
            }
            destination += pcm->sampleBytes;
        }
    }
    atomic_store_explicit(&pcm->written, written + frames, memory_order_release);
    return frames;
}

size_t RetroDirectRead(RetroDirectPCM *pcm, void *output, size_t frames) {
    size_t frameBytes = pcm->channels * pcm->sampleBytes;
    uint64_t read = atomic_load_explicit(&pcm->read, memory_order_relaxed);
    uint64_t written = atomic_load_explicit(&pcm->written, memory_order_acquire);
    size_t count = written - read;
    if (count > frames) count = frames;

    size_t offset = read & (pcm->capacity - 1);
    size_t first = pcm->capacity - offset;
    if (first > count) first = count;

    unsigned char *bytes = output;
    memcpy(bytes, pcm->data + offset * frameBytes, first * frameBytes);
    memcpy(bytes + first * frameBytes, pcm->data, (count - first) * frameBytes);
    memset(bytes + count * frameBytes, 0, (frames - count) * frameBytes);
    atomic_store_explicit(&pcm->read, read + count, memory_order_release);
    return count;
}

uint64_t RetroDirectFramesRead(const RetroDirectPCM *pcm) {
    return atomic_load_explicit(&pcm->read, memory_order_acquire);
}

bool RetroDirectFormatMismatch(const RetroDirectPCM *pcm) {
    return atomic_load_explicit(&pcm->formatMismatch, memory_order_relaxed);
}

static OSStatus RetroDirectIO(AudioDeviceID device, const AudioTimeStamp *now, const AudioBufferList *input,
                       const AudioTimeStamp *inputTime, AudioBufferList *output,
                       const AudioTimeStamp *outputTime, void *context) {
    RetroDirectPCM *pcm = context;
    size_t frameBytes = pcm->channels * pcm->sampleBytes;
    if (output->mNumberBuffers == 1 && output->mBuffers[0].mNumberChannels == pcm->channels &&
        output->mBuffers[0].mData && output->mBuffers[0].mDataByteSize % frameBytes == 0) {
        RetroDirectRead(pcm, output->mBuffers[0].mData, output->mBuffers[0].mDataByteSize / frameBytes);
    } else {
        atomic_store_explicit(&pcm->formatMismatch, true, memory_order_relaxed);
        for (UInt32 index = 0; index < output->mNumberBuffers; ++index) {
            AudioBuffer buffer = output->mBuffers[index];
            if (buffer.mData) memset(buffer.mData, 0, buffer.mDataByteSize);
        }
    }
    return 0;
}

static OSStatus disableInput(AudioDeviceID device, AudioDeviceIOProcID proc) {
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyStreams, kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain
    };
    UInt32 bytes = 0;
    OSStatus status = AudioObjectGetPropertyDataSize(device, &address, 0, NULL, &bytes);
    if (status == kAudioHardwareUnknownPropertyError || (status == noErr && bytes == 0)) return noErr;
    if (status != noErr) return status;
    if (bytes % sizeof(AudioStreamID) != 0 || bytes / sizeof(AudioStreamID) > 128) {
        return kAudioHardwareBadPropertySizeError;
    }

    UInt32 count = bytes / sizeof(AudioStreamID);
    size_t size = offsetof(AudioHardwareIOProcStreamUsage, mStreamIsOn) + count * sizeof(UInt32);
    AudioHardwareIOProcStreamUsage *usage = calloc(1, size);
    if (usage == NULL) return kAudioHardwareUnspecifiedError;
    usage->mIOProc = (void *)proc;
    usage->mNumberStreams = count;
    address.mSelector = kAudioDevicePropertyIOProcStreamUsage;
    status = AudioObjectSetPropertyData(device, &address, 0, NULL, (UInt32)size, usage);
    free(usage);
    return status;
}

OSStatus RetroDirectStart(RetroDirectPCM *pcm, AudioDeviceID device) {
    if (pcm->proc != NULL) return kAudioHardwareIllegalOperationError;

    AudioDeviceIOProcID proc = NULL;
    OSStatus status = AudioDeviceCreateIOProcID(device, RetroDirectIO, pcm, &proc);
    if (status != noErr) return status;
    status = disableInput(device, proc);
    if (status == noErr) status = AudioDeviceStart(device, proc);
    if (status != noErr) {
        AudioDeviceDestroyIOProcID(device, proc);
        return status;
    }
    pcm->device = device;
    pcm->proc = proc;
    return noErr;
}

void RetroDirectStop(RetroDirectPCM *pcm) {
    if (pcm->proc == NULL) return;
    AudioDeviceStop(pcm->device, pcm->proc);
    OSStatus status = AudioDeviceDestroyIOProcID(pcm->device, pcm->proc);
    if (status == noErr || status == kAudioHardwareBadObjectError || status == kAudioHardwareBadDeviceError) {
        pcm->proc = NULL;
        pcm->device = 0;
    }
}

#ifndef MILENIAMP_DIRECT_PCM_H
#define MILENIAMP_DIRECT_PCM_H

#include <CoreAudio/CoreAudio.h>
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

typedef struct RetroDirectPCM RetroDirectPCM;

RetroDirectPCM *RetroDirectCreate(size_t capacity, unsigned channels, unsigned sampleBytes,
                                  unsigned rightShift);
void RetroDirectDestroy(RetroDirectPCM *pcm);
size_t RetroDirectSpace(const RetroDirectPCM *pcm);
size_t RetroDirectWrite(RetroDirectPCM *pcm, const int32_t *samples, size_t frames);
size_t RetroDirectRead(RetroDirectPCM *pcm, void *output, size_t frames);
uint64_t RetroDirectFramesRead(const RetroDirectPCM *pcm);
bool RetroDirectFormatMismatch(const RetroDirectPCM *pcm);
OSStatus RetroDirectStart(RetroDirectPCM *pcm, AudioDeviceID device);
void RetroDirectStop(RetroDirectPCM *pcm);

#endif

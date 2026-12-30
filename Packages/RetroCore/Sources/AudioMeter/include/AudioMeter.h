#ifndef RETROAMP_AUDIO_METER_H
#define RETROAMP_AUDIO_METER_H

#include <stdbool.h>
#include <stddef.h>
#include "DirectPCM.h"

typedef struct RetroPeak RetroPeak;
RetroPeak *RetroPeakCreate(void);
void RetroPeakDestroy(RetroPeak *peak);
void RetroPeakRecord(RetroPeak *peak, float value);
float RetroPeakTake(RetroPeak *peak);

enum { RetroPCMFrameCount = 2048 };
typedef struct RetroPCM RetroPCM;
RetroPCM *RetroPCMCreate(void);
void RetroPCMDestroy(RetroPCM *buffer);
void RetroPCMSetCapture(RetroPCM *buffer, bool capture);
void RetroPCMWrite(RetroPCM *buffer, const float *samples, size_t count, size_t stride, double rate);
bool RetroPCMTake(RetroPCM *buffer, float *samples, double *rate);

#endif

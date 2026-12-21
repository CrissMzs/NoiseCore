#ifndef NOISE_STREAM_DSP_H
#define NOISE_STREAM_DSP_H
#include <MediaToolbox/MediaToolbox.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NoiseStreamDSP NoiseStreamDSP;
typedef struct {
    float frequency;
    float gain;
    float q;
    int32_t type; /* 0 low shelf, 1 peak, 2 high shelf */
    bool enabled;
} NoiseStreamBand;

NoiseStreamDSP * _Nullable NoiseStreamDSPCreate(void);
void NoiseStreamDSPRelease(NoiseStreamDSP * _Nonnull state);
MTAudioProcessingTapRef _Nullable NoiseStreamDSPCreateTap(NoiseStreamDSP * _Nonnull state) CF_RETURNS_RETAINED;
void NoiseStreamDSPConfigure(NoiseStreamDSP * _Nonnull state, bool eq, float master,
                             const NoiseStreamBand * _Nonnull bands, int32_t count, bool normalization, bool meter);
float NoiseStreamDSPAmplitude(const NoiseStreamDSP * _Nonnull state);
#ifdef __cplusplus
}
#endif
#endif

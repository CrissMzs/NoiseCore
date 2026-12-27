#pragma once
typedef struct NoiseORTSession NoiseORTSession;
int noise_ort_available(const char *library);
NoiseORTSession *noise_ort_open(const char *library,const char *model);
int noise_ort_run(NoiseORTSession *s,float *input,float *output);
void noise_ort_close(NoiseORTSession *s);

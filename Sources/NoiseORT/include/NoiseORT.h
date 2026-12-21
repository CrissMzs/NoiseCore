#pragma once
typedef struct NoiseORTSession NoiseORTSession;
NoiseORTSession *noise_ort_open(const char *library,const char *model);
int noise_ort_run(NoiseORTSession *s,float *input,float *output);
void noise_ort_close(NoiseORTSession *s);

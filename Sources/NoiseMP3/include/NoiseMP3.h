#pragma once
typedef struct NoiseMP3 NoiseMP3;
NoiseMP3 *noise_mp3_open(const char *path);
NoiseMP3 *noise_mp3_open_bitrate(const char *path,int bitrate);
int noise_mp3_encode(NoiseMP3 *s,const float *left,const float *right,int count,unsigned char *out,int capacity);
int noise_mp3_finish(NoiseMP3 *s,unsigned char *out,int capacity);
void noise_mp3_close(NoiseMP3 *s);

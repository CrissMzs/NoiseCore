#include "NoiseMP3.h"
#include <stdlib.h>
#include <dlfcn.h>
struct NoiseMP3 {
    void *library,*encoder;
    int (*close)(void *);
    int (*encode)(void *,const float *,const float *,int,unsigned char *,int);
    int (*finish)(void *,unsigned char *,int);
};
void noise_mp3_close(NoiseMP3 *s) {
    if (!s) return;
    if (s->encoder && s->close) s->close(s->encoder);
    if (s->library) dlclose(s->library);
    free(s);
}
NoiseMP3 *noise_mp3_open(const char *path) { return noise_mp3_open_bitrate(path,128); }
NoiseMP3 *noise_mp3_open_bitrate(const char *path,int bitrate) {
    if (bitrate!=96 && bitrate!=128) return NULL;
    NoiseMP3 *s=calloc(1,sizeof(*s));
    if (!s) return NULL;
    s->library=dlopen(path,RTLD_NOW|RTLD_LOCAL);
    if (!s->library) goto fail;
    void *(*init)(void)=dlsym(s->library,"lame_init");
    s->close=dlsym(s->library,"lame_close");
    s->encode=dlsym(s->library,"lame_encode_buffer_ieee_float");
    s->finish=dlsym(s->library,"lame_encode_flush");
    int (*params)(void *)=dlsym(s->library,"lame_init_params");
    if (!init || !s->close || !s->encode || !s->finish || !params || !(s->encoder=init())) goto fail;
    const char *names[]={"lame_set_in_samplerate","lame_set_out_samplerate","lame_set_num_channels","lame_set_brate","lame_set_quality","lame_set_bWriteVbrTag"};
    const int values[]={44100,44100,2,bitrate,3,0};
    for (int i=0;i<6;i++) {
        int (*setting)(void *,int)=dlsym(s->library,names[i]);
        if (!setting || setting(s->encoder,values[i])<0) goto fail;
    }
    if (params(s->encoder)<0) goto fail;
    return s;
fail:
    noise_mp3_close(s);
    return NULL;
}
int noise_mp3_encode(NoiseMP3 *s,const float *left,const float *right,int count,unsigned char *out,int capacity) {
    return s->encode(s->encoder,left,right,count,out,capacity);
}
int noise_mp3_finish(NoiseMP3 *s,unsigned char *out,int capacity) {
    return s->finish(s->encoder,out,capacity);
}

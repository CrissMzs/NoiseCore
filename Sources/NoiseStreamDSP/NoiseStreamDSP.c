#include "NoiseStreamDSP.h"
#include <AudioToolbox/AudioToolbox.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>

#define BANDS 10
#define CHANNELS 8
#define PI 3.14159265358979323846

typedef struct { double b0,b1,b2,a1,a2; bool active; } Filter;
typedef struct { double z1,z2; } History;
typedef struct {
    _Atomic float frequency,gain,q;
    _Atomic int type;
    _Atomic bool enabled;
} AtomicBand;
struct NoiseStreamDSP {
    _Atomic unsigned references,revision;
    _Atomic bool eq,normalization,meter;
    _Atomic float master,amplitude;
    AtomicBand settings[BANDS];
    unsigned applied;
    bool valid,normalize,measure,hasEQ;
    unsigned channels;
    double rate,masterGain,masterTarget,normalGain,energy,target,peak,squares;
    uint64_t samples,frames;
    Filter filters[BANDS];
    History history[CHANNELS][BANDS];
};

static double clamp(double v,double lo,double hi) { return isfinite(v)?fmin(hi,fmax(lo,v)):lo; }
static void retain(NoiseStreamDSP *s){atomic_fetch_add_explicit(&s->references,1,memory_order_relaxed);}
void NoiseStreamDSPRelease(NoiseStreamDSP *s){if(atomic_fetch_sub_explicit(&s->references,1,memory_order_acq_rel)==1)free(s);}
NoiseStreamDSP *NoiseStreamDSPCreate(void) {
    NoiseStreamDSP *s=calloc(1,sizeof(*s));
    if(!s)return NULL;
    atomic_init(&s->references,1);atomic_init(&s->revision,0);
    atomic_init(&s->eq,false);atomic_init(&s->normalization,false);atomic_init(&s->meter,false);
    atomic_init(&s->master,0);atomic_init(&s->amplitude,0);
    for(int i=0;i<BANDS;i++){
        atomic_init(&s->settings[i].frequency,1000);atomic_init(&s->settings[i].gain,0);atomic_init(&s->settings[i].q,1);
        atomic_init(&s->settings[i].type,1);atomic_init(&s->settings[i].enabled,false);
    }
    return s;
}
void NoiseStreamDSPConfigure(NoiseStreamDSP *s,bool eq,float master,const NoiseStreamBand *bands,int32_t count,bool normalization,bool meter) {
    /* Single writer (main thread); lock-free, coherent snapshot on render thread. */
    atomic_fetch_add_explicit(&s->revision,1,memory_order_acq_rel);
    atomic_store_explicit(&s->eq,eq,memory_order_relaxed);
    atomic_store_explicit(&s->normalization,normalization,memory_order_relaxed);
    atomic_store_explicit(&s->meter,meter,memory_order_relaxed);
    atomic_store_explicit(&s->master,master,memory_order_relaxed);
    for(int i=0;i<BANDS;i++){
        NoiseStreamBand b=i<count?bands[i]:(NoiseStreamBand){1000,0,1,1,false};
        atomic_store_explicit(&s->settings[i].frequency,b.frequency,memory_order_relaxed);
        atomic_store_explicit(&s->settings[i].gain,b.gain,memory_order_relaxed);
        atomic_store_explicit(&s->settings[i].q,b.q,memory_order_relaxed);
        atomic_store_explicit(&s->settings[i].type,b.type,memory_order_relaxed);
        atomic_store_explicit(&s->settings[i].enabled,b.enabled,memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&s->revision,1,memory_order_release);
    if(!meter)atomic_store_explicit(&s->amplitude,0,memory_order_relaxed);
}
float NoiseStreamDSPAmplitude(const NoiseStreamDSP *s){return atomic_load_explicit(&s->amplitude,memory_order_relaxed);}
static Filter coefficients(NoiseStreamBand b,double rate,bool eq){
    if(!eq||!b.enabled||fabs(b.gain)<0.001)return (Filter){1,0,0,0,0,false};
    double a=pow(10,clamp(b.gain,-12,12)/40),w=2*PI*clamp(b.frequency,20,fmin(20000,rate*.49))/rate;
    double c=cos(w),si=sin(w),alpha=si/(2*clamp(b.q,.1,10));
    double b0,b1,b2,a0,a1,a2;
    if(b.type==0||b.type==2){
        double u=2*sqrt(a)*si/sqrt(2.0);
        if(b.type==0){b0=a*((a+1)-(a-1)*c+u);b1=2*a*((a-1)-(a+1)*c);b2=a*((a+1)-(a-1)*c-u);a0=(a+1)+(a-1)*c+u;a1=-2*((a-1)+(a+1)*c);a2=(a+1)+(a-1)*c-u;}
        else{b0=a*((a+1)+(a-1)*c+u);b1=-2*a*((a-1)+(a+1)*c);b2=a*((a+1)+(a-1)*c-u);a0=(a+1)-(a-1)*c+u;a1=2*((a-1)-(a+1)*c);a2=(a+1)-(a-1)*c-u;}
    }else{b0=1+alpha*a;b1=-2*c;b2=1-alpha*a;a0=1+alpha/a;a1=-2*c;a2=1-alpha/a;}
    return (Filter){b0/a0,b1/a0,b2/a0,a1/a0,a2/a0,true};
}
static void update(NoiseStreamDSP *s){
    unsigned revision=atomic_load_explicit(&s->revision,memory_order_acquire);
    if((revision&1)||revision==s->applied)return;
    NoiseStreamBand bands[BANDS];
    bool eq=atomic_load_explicit(&s->eq,memory_order_relaxed),normalize=atomic_load_explicit(&s->normalization,memory_order_relaxed),meter=atomic_load_explicit(&s->meter,memory_order_relaxed);
    float master=atomic_load_explicit(&s->master,memory_order_relaxed);
    for(int i=0;i<BANDS;i++){
        AtomicBand *b=&s->settings[i];
        bands[i]=(NoiseStreamBand){atomic_load_explicit(&b->frequency,memory_order_relaxed),atomic_load_explicit(&b->gain,memory_order_relaxed),atomic_load_explicit(&b->q,memory_order_relaxed),atomic_load_explicit(&b->type,memory_order_relaxed),atomic_load_explicit(&b->enabled,memory_order_relaxed)};
    }
    atomic_thread_fence(memory_order_acquire);
    if(revision!=atomic_load_explicit(&s->revision,memory_order_relaxed))return;
    if(normalize!=s->normalize){s->squares=0;s->samples=0;s->frames=0;s->energy=0;s->peak=0;s->target=1;}
    s->normalize=normalize;s->measure=meter;s->hasEQ=false;
    for(int i=0;i<BANDS;i++){
        Filter f=coefficients(bands[i],s->rate,eq);
        Filter old=s->filters[i];
        if(f.active!=old.active||f.b0!=old.b0||f.b1!=old.b1||f.b2!=old.b2||f.a1!=old.a1||f.a2!=old.a2)
            for(unsigned c=0;c<CHANNELS;c++)s->history[c][i]=(History){0,0};
        s->filters[i]=f;s->hasEQ|=f.active;
    }
    s->masterTarget=eq?pow(10,clamp(master,-12,6)/20):1;
    s->applied=revision;
}
static void initialize(MTAudioProcessingTapRef tap,void *clientInfo,void **storage){(void)tap;retain(clientInfo);*storage=clientInfo;}
static void finalize(MTAudioProcessingTapRef tap){NoiseStreamDSPRelease(MTAudioProcessingTapGetStorage(tap));}
static void prepare(MTAudioProcessingTapRef tap,CMItemCount maximum,const AudioStreamBasicDescription *format){
    (void)maximum;
    NoiseStreamDSP *s=MTAudioProcessingTapGetStorage(tap);
    s->rate=format->mSampleRate;s->channels=format->mChannelsPerFrame;
    s->valid=format->mFormatID==kAudioFormatLinearPCM && (format->mFormatFlags&kAudioFormatFlagIsFloat) && !(format->mFormatFlags&kAudioFormatFlagIsBigEndian) && format->mBitsPerChannel==32 && s->channels>0 && s->channels<=CHANNELS && s->rate>=8000 && s->rate<=384000;
    s->applied=UINT32_MAX;s->masterGain=1;s->masterTarget=1;s->normalGain=1;s->target=1;
    s->squares=0;s->samples=0;s->frames=0;s->energy=0;s->peak=0;
    memset(s->history,0,sizeof(s->history));memset(s->filters,0,sizeof(s->filters));
    if(s->valid)update(s);
}
static void unprepare(MTAudioProcessingTapRef tap){NoiseStreamDSP *s=MTAudioProcessingTapGetStorage(tap);s->valid=false;atomic_store_explicit(&s->amplitude,0,memory_order_relaxed);}
static void process(MTAudioProcessingTapRef tap,CMItemCount requested,MTAudioProcessingTapFlags flags,AudioBufferList *list,CMItemCount *count,MTAudioProcessingTapFlags *outFlags){
    (void)flags;
    OSStatus status=MTAudioProcessingTapGetSourceAudio(tap,requested,list,outFlags,NULL,count);
    NoiseStreamDSP *s=MTAudioProcessingTapGetStorage(tap);
    if(status!=noErr){*count=0;return;}
    if(!s->valid||*count<=0)return;
    unsigned channels=0;
    for(unsigned b=0;b<list->mNumberBuffers;b++){
        AudioBuffer *buffer=&list->mBuffers[b];
        if(!buffer->mData||!buffer->mNumberChannels||buffer->mNumberChannels>CHANNELS||buffer->mDataByteSize<(uint64_t)*count*buffer->mNumberChannels*sizeof(float))return;
        channels+=buffer->mNumberChannels;
    }
    if(channels!=s->channels)return;
    update(s);
    if((*outFlags & kMTAudioProcessingTapFlag_StartOfStream)!=0){
        memset(s->history,0,sizeof(s->history));s->energy=0;s->target=1;s->normalGain=1;s->frames=0;s->samples=0;s->squares=0;s->peak=0;
    }
    if(!s->normalize&&!s->measure&&!s->hasEQ&&fabs(s->masterGain-1)<1e-5&&fabs(s->masterTarget-1)<1e-5&&fabs(s->normalGain-1)<1e-5)return;
    double sum=0,peak=0;
    if(s->normalize||s->measure){
        for(unsigned b=0;b<list->mNumberBuffers;b++){
            AudioBuffer *buffer=&list->mBuffers[b];const float *p=buffer->mData;
            uint64_t n=(uint64_t)*count*buffer->mNumberChannels;
            for(uint64_t i=0;i<n;i++){double x=isfinite(p[i])?p[i]:0;sum+=x*x;peak=fmax(peak,fabs(x));}
        }
        if(s->measure)atomic_store_explicit(&s->amplitude,(float)sqrt(sum/((double)*count*channels)),memory_order_relaxed);
        if(s->normalize){
            s->samples+=(uint64_t)*count*channels;s->frames+=(uint64_t)*count;s->squares+=sum;s->peak=fmax(s->peak,peak);
            if(s->frames>=s->rate*.25){
                double rms=sqrt(s->squares/fmax(1,(double)s->samples));
                if(rms>=.012){s->energy=s->energy>0?.85*s->energy+.15*rms:rms;s->target=clamp(fmin(.126/s->energy,.89/fmax(s->peak,.001)),.25,1.41);}
                s->samples=0;s->frames=0;s->squares=0;s->peak=0;
            }
        }
    }
    if(!s->hasEQ&&fabs(s->masterGain-1)<1e-5&&fabs(s->masterTarget-1)<1e-5&&!s->normalize&&fabs(s->normalGain-1)<1e-5)return;
    double smoothing=1-exp(-1/(s->rate*.25)),masterSmooth=1-exp(-1/(s->rate*.03));
    /* Per frame ramps are shared across channels; no heap work on the render thread. */
    for(CMItemCount frame=0;frame<*count;frame++){
        s->normalGain+=(s->target-s->normalGain)*smoothing;
        s->masterGain+=(s->masterTarget-s->masterGain)*masterSmooth;
        double gain=s->normalGain*s->masterGain;
        unsigned channel=0;
        for(unsigned b=0;b<list->mNumberBuffers;b++){
            AudioBuffer *buffer=&list->mBuffers[b];float *p=buffer->mData;
            for(unsigned c=0;c<buffer->mNumberChannels;c++,channel++){
                size_t index=(size_t)frame*buffer->mNumberChannels+c;
                double x=isfinite(p[index])?p[index]:0;
                for(int j=0;j<BANDS&&s->hasEQ;j++){
                    Filter f=s->filters[j];if(!f.active)continue;
                    History *h=&s->history[channel][j];
                    double y=f.b0*x+h->z1;h->z1=f.b1*x-f.a1*y+h->z2;h->z2=f.b2*x-f.a2*y;
                    if(!isfinite(y)||!isfinite(h->z1)||!isfinite(h->z2)){*h=(History){0,0};continue;}
                    x=y;
                }
                p[index]=(float)clamp(x*gain,-1,1);
            }
        }
    }
}
MTAudioProcessingTapRef NoiseStreamDSPCreateTap(NoiseStreamDSP *s){
    MTAudioProcessingTapRef tap=NULL;
    MTAudioProcessingTapCallbacks callbacks={kMTAudioProcessingTapCallbacksVersion_0,s,initialize,finalize,prepare,unprepare,process};
    OSStatus status=MTAudioProcessingTapCreate(kCFAllocatorDefault,&callbacks,kMTAudioProcessingTapCreationFlag_PreEffects,&tap);
    if(status!=noErr||!tap)return NULL;
    return tap;
}

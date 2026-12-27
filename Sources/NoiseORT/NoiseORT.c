#include "NoiseORT.h"
#ifdef NOISE_BUNDLED_ORT
#include <onnxruntime_c_api.h>
#include <dlfcn.h>
struct NoiseORTSession {
    void *library;
    const OrtApi *api;
    OrtEnv *env;
    OrtSession *session;
    OrtMemoryInfo *memory;
    OrtAllocator *allocator;
    char *input;
    char *output;
};
int noise_ort_available(const char *path) {
    if (!path) return 0;
    void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!library) return 0;
    const OrtApiBase *(*base)(void) = (const OrtApiBase *(*)(void))dlsym(library, "OrtGetApiBase");
    int available = base && base()->GetApi(ORT_API_VERSION) != NULL;
    dlclose(library);
    return available;
}
#define CHECK(call) do { OrtStatus *err = (call); if (err) { s->api->ReleaseStatus(err); goto cleanup; } } while (0)
void noise_ort_close(NoiseORTSession *s) {
    if (!s) return;
    if (s->input) s->allocator->Free(s->allocator,s->input);
    if (s->output) s->allocator->Free(s->allocator,s->output);
    if (s->memory) s->api->ReleaseMemoryInfo(s->memory);
    if (s->session) s->api->ReleaseSession(s->session);
    if (s->env) s->api->ReleaseEnv(s->env);
    if (s->library) dlclose(s->library);
    free(s);
}
NoiseORTSession *noise_ort_open(const char *library,const char *model) {
    NoiseORTSession *s = calloc(1,sizeof(*s));
    OrtSessionOptions *opts = NULL;
    if (!s) return NULL;
    s->library = dlopen(library,RTLD_NOW|RTLD_LOCAL);
    if (!s->library) goto cleanup;
    const OrtApiBase *(*base)(void) = (const OrtApiBase *(*)(void))dlsym(s->library,"OrtGetApiBase");
    if (!base || !(s->api=base()->GetApi(ORT_API_VERSION))) goto cleanup;
    CHECK(s->api->CreateEnv(ORT_LOGGING_LEVEL_WARNING,"NoiseK",&s->env));
    CHECK(s->api->CreateSessionOptions(&opts));
    CHECK(s->api->SetIntraOpNumThreads(opts,2));
    CHECK(s->api->CreateSession(s->env,model,opts,&s->session));
    CHECK(s->api->GetAllocatorWithDefaultOptions(&s->allocator));
    CHECK(s->api->SessionGetInputName(s->session,0,s->allocator,&s->input));
    CHECK(s->api->SessionGetOutputName(s->session,0,s->allocator,&s->output));
    CHECK(s->api->CreateCpuMemoryInfo(OrtArenaAllocator,OrtMemTypeDefault,&s->memory));
    s->api->ReleaseSessionOptions(opts);
    return s;
cleanup:
    if (opts) s->api->ReleaseSessionOptions(opts);
    noise_ort_close(s);
    return NULL;
}
int noise_ort_run(NoiseORTSession *s,float *input,float *output) {
    int result=0;
    const int64_t shape[]={1,4,2048,256};
    const size_t n=4*2048*256;
    const char *inputs[]={s->input}, *outputs[]={s->output};
    OrtValue *x=NULL,*y=NULL;
    OrtTensorTypeAndShapeInfo *info=NULL;
    size_t count=0;
    void *data=NULL;
    ONNXTensorElementDataType type;
    CHECK(s->api->CreateTensorWithDataAsOrtValue(s->memory,input,n*sizeof(float),shape,4,ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT,&x));
    const OrtValue *values[]={x};
    CHECK(s->api->Run(s->session,NULL,inputs,values,1,outputs,1,&y));
    CHECK(s->api->GetTensorTypeAndShape(y,&info));
    CHECK(s->api->GetTensorShapeElementCount(info,&count));
    CHECK(s->api->GetTensorElementType(info,&type));
    if (count!=n || type!=ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) goto cleanup;
    CHECK(s->api->GetTensorMutableData(y,&data));
    memcpy(output,data,n*sizeof(float));
    result=1;
cleanup:
    if (info) s->api->ReleaseTensorTypeAndShapeInfo(info);
    if (x) s->api->ReleaseValue(x);
    if (y) s->api->ReleaseValue(y);
    return result;
}
#else
// Development builds without an embedded runtime retain all non-neural features.
int noise_ort_available(const char *library) { return 0; }
NoiseORTSession *noise_ort_open(const char *library,const char *model) { return 0; }
int noise_ort_run(NoiseORTSession *s,float *input,float *output) { return 0; }
void noise_ort_close(NoiseORTSession *s) {}
#endif

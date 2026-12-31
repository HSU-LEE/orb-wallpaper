#include "CModel.h"
#include <onnxruntime/onnxruntime_c_api.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

struct CModel {
    OrtSession *session;
};

static const OrtApi *api;
static OrtEnv *environment;
static OrtMemoryInfo *memory;
static pthread_once_t once = PTHREAD_ONCE_INIT;

static void start_runtime(void) {
    api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!api) return;
    OrtStatus *status = api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "orb", &environment);
    if (!status) status = api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memory);
    if (status) {
        api->ReleaseStatus(status);
        api = NULL;
    }
}

/// 상태가 괜찮으면 1, 아니면 이유를 적고 0.
static int ok(OrtStatus *status, char **error) {
    if (!status) return 1;
    *error = strdup(api->GetErrorMessage(status));
    api->ReleaseStatus(status);
    return 0;
}

CModel *cmodel_open(const char *path, int threads, char **error) {
    pthread_once(&once, start_runtime);
    if (!api) {
        *error = strdup("ONNX Runtime을 시작하지 못했습니다");
        return NULL;
    }
    CModel *model = calloc(1, sizeof *model);
    OrtSessionOptions *options = NULL;
    int opened = ok(api->CreateSessionOptions(&options), error)
        && ok(api->SetIntraOpNumThreads(options, threads), error)
        && ok(api->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_ALL), error)
        && ok(api->CreateSession(environment, path, options, &model->session), error);
    if (options) api->ReleaseSessionOptions(options);
    if (!opened) {
        free(model);
        return NULL;
    }
    return model;
}

void cmodel_close(CModel *model) {
    if (!model) return;
    api->ReleaseSession(model->session);
    free(model);
}

int cmodel_run(CModel *model, const CModelInput *inputs, size_t input_count, const char *output_name, CModelOutput *output, char **error) {
    enum { most = 8 };
    if (input_count > most) {
        *error = strdup("입력이 너무 많습니다");
        return 0;
    }
    const char *names[most];
    OrtValue *values[most] = {0};
    OrtValue *result = NULL;
    OrtTensorTypeAndShapeInfo *info = NULL;
    int succeeded = 1;

    for (size_t i = 0; succeeded && i < input_count; i++) {
        size_t count = 1;
        for (size_t d = 0; d < inputs[i].rank; d++) count *= (size_t)inputs[i].shape[d];
        names[i] = inputs[i].name;
        int is_float = inputs[i].floats != NULL;
        void *data = is_float ? (void *)inputs[i].floats : (void *)inputs[i].integers;
        succeeded = ok(api->CreateTensorWithDataAsOrtValue(
            memory, data, count * (is_float ? sizeof(float) : sizeof(int64_t)), inputs[i].shape, inputs[i].rank,
            is_float ? ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT : ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, &values[i]), error);
    }

    float *data = NULL;
    succeeded = succeeded
        && ok(api->Run(model->session, NULL, names, (const OrtValue *const *)values, input_count, &output_name, 1, &result), error)
        && ok(api->GetTensorTypeAndShape(result, &info), error)
        && ok(api->GetTensorShapeElementCount(info, &output->count), error)
        && ok(api->GetDimensionsCount(info, &output->rank), error);
    if (succeeded && output->rank > 8) {
        *error = strdup("결과의 차원이 너무 많습니다");
        succeeded = 0;
    }
    succeeded = succeeded
        && ok(api->GetDimensions(info, output->shape, output->rank), error)
        && ok(api->GetTensorMutableData(result, (void **)&data), error);
    if (succeeded) {
        output->values = malloc(output->count * sizeof(float));
        memcpy(output->values, data, output->count * sizeof(float));
    }

    if (info) api->ReleaseTensorTypeAndShapeInfo(info);
    if (result) api->ReleaseValue(result);
    for (size_t i = 0; i < input_count; i++) if (values[i]) api->ReleaseValue(values[i]);
    return succeeded;
}

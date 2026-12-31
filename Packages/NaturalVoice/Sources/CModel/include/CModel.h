#pragma once
#include <stddef.h>
#include <stdint.h>

/// ONNX 모델 파일 하나. Swift에서 부르기 번거로운 ONNX Runtime의 C 함수들을 감싼다.
typedef struct CModel CModel;

typedef struct {
    const char *name;
    /// floats와 integers 가운데 하나만 채운다.
    const float *floats;
    const int64_t *integers;
    const int64_t *shape;
    size_t rank;
} CModelInput;

typedef struct {
    float *values;
    size_t count;
    int64_t shape[8];
    size_t rank;
} CModelOutput;

/// 실패하면 NULL을 돌려주고 error에 이유를 적는다. error는 free로 지운다.
CModel *cmodel_open(const char *path, int threads, char **error);
void cmodel_close(CModel *model);

/// 성공하면 1. output->values는 free로 지운다.
int cmodel_run(CModel *model, const CModelInput *inputs, size_t input_count, const char *output_name, CModelOutput *output, char **error);

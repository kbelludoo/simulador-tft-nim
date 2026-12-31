// Kernel OpenCL para avaliacao em lote da julgadora ternaria TFT (586x512).
// 1 work-group (WG=64 threads) por tabuleiro: acesso coalescido a w1T[col * h + linha]
// e reducao em memoria local (LDS) para a cabeca 0.

#define WG_SIZE 64

inline float fast_tanh_cl(float x) {
    float xc = clamp(x, -3.0f, 3.0f);
    float x2 = xc * xc;
    return xc * (27.0f + x2) / (27.0f + 9.0f * x2);
}

__kernel void eval_tft_batch(
    __global const float* w1T,         // [d * h] pre-escalada
    __global const float* b1,          // [h]
    __global const float* w2Ef0,       // [h] pre-escalada
    const float b2_0,
    const int d,
    const int h,
    const int nBoards,
    __global const int* featOffsets,   // [nBoards]
    __global const int* featCounts,    // [nBoards]
    __global const int* featIdx,       // [totalFeats]
    __global const float* featVal,     // [totalFeats]
    __global float* outScores          // [nBoards]
) {
    int boardId = get_group_id(0);
    if (boardId >= nBoards) return;

    int lid = get_local_id(0);
    int offset = featOffsets[boardId];
    int count = featCounts[boardId];

    // Cada thread cuida de um subconjunto de neuronios ocultos (max h=512 -> 8 por thread)
    float localSum = 0.0f;
    for (int linha = lid; linha < h; linha += WG_SIZE) {
        float acc = b1[linha];
        for (int k = 0; k < count; ++k) {
            int idx = featIdx[offset + k];
            float val = featVal[offset + k];
            acc += w1T[idx * h + linha] * val;
        }
        localSum += w2Ef0[linha] * fast_tanh_cl(acc);
    }

    __local float partial[WG_SIZE];
    partial[lid] = localSum;
    barrier(CLK_LOCAL_MEM_FENCE);

    for (int stride = WG_SIZE / 2; stride > 0; stride >>= 1) {
        if (lid < stride) {
            partial[lid] += partial[lid + stride];
        }
        barrier(CLK_LOCAL_MEM_FENCE);
    }

    if (lid == 0) {
        outScores[boardId] = b2_0 + partial[0];
    }
}

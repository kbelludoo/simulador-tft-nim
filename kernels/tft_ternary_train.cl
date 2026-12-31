// Kernels OpenCL para treino completo da julgadora ternaria TFT (BitNet b1.58 + STE + Adam).
// Zero atomics no hot path:
//  - forward_batch: usa lista esparsa por tabuleiro (board -> features)
//  - backward_and_adam_w1: usa lista esparsa transposta do mini-lote (col -> boards),
//    com 1 thread por (col, linha) fazendo Adam in-place direto na VRAM.

inline float fast_tanh_tr(float x) {
    float xc = clamp(x, -4.0f, 4.0f);
    return tanh(xc);
}

__kernel void quantize_w1(
    __global const float* w1,
    __global float* w1Ef,
    __global float* escala1,
    const int d,
    const int h
) {
    int linha = get_global_id(0);
    if (linha >= h) return;
    int base = linha * d;
    float soma = 0.0f;
    for (int i = 0; i < d; ++i) {
        soma += fabs(w1[base + i]);
    }
    float esc = soma / (float)d;
    if (esc == 0.0f) esc = 1e-6f;
    escala1[linha] = esc;
    float invEsc = 1.0f / esc;
    for (int i = 0; i < d; ++i) {
        float q = clamp(rint(w1[base + i] * invEsc), -1.0f, 1.0f);
        w1Ef[base + i] = q * esc;
    }
}

__kernel void quantize_w2(
    __global const float* w2,
    __global float* w2Ef,
    __global float* escala2,
    const int h
) {
    int saida = get_global_id(0);
    if (saida >= 2) return;
    int base = saida * h;
    float soma = 0.0f;
    for (int i = 0; i < h; ++i) {
        soma += fabs(w2[base + i]);
    }
    float esc = soma / (float)h;
    if (esc == 0.0f) esc = 1e-6f;
    escala2[saida] = esc;
    float invEsc = 1.0f / esc;
    for (int i = 0; i < h; ++i) {
        float q = clamp(rint(w2[base + i] * invEsc), -1.0f, 1.0f);
        w2Ef[base + i] = q * esc;
    }
}

__kernel void forward_hidden(
    __global const float* w1Ef,       // [h * d]
    __global const float* b1,         // [h]
    __global const int* featOffsets,  // [batchBoards]
    __global const int* featCounts,   // [batchBoards]
    __global const int* featIdx,
    __global const float* featVal,
    __global float* oculto,           // [batchBoards * h]
    const int d,
    const int h,
    const int batchBoards
) {
    int gid = get_global_id(0);
    int total = batchBoards * h;
    if (gid >= total) return;
    int board = gid / h;
    int linha = gid % h;

    int off = featOffsets[board];
    int cnt = featCounts[board];
    int wBase = linha * d;

    float soma = b1[linha];
    for (int k = 0; k < cnt; ++k) {
        soma += w1Ef[wBase + featIdx[off + k]] * featVal[off + k];
    }
    oculto[gid] = fast_tanh_tr(soma);
}

__kernel void forward_out_and_loss(
    __global const float* w2Ef,       // [2 * h]
    __global const float* b2,         // [2]
    __global const float* oculto,     // [batchBoards * h]
    __global const int* placements,   // [batchBoards]
    __global float* dSaida,           // [batchBoards * 2]
    __global float* lobbyLoss,        // [batchLobbies]
    __global int* lobbyPairs,         // [batchLobbies]
    const int h,
    const int batchLobbies
) {
    int li = get_global_id(0);
    if (li >= batchLobbies) return;

    float s0[8];
    float s1[8];
    int pl[8];
    float ds0[8];
    float ds1[8];

    int baseBoard = li * 8;
    for (int b = 0; b < 8; ++b) {
        int bIdx = baseBoard + b;
        int oBase = bIdx * h;
        float acc0 = b2[0];
        float acc1 = b2[1];
        for (int linha = 0; linha < h; ++linha) {
            float hv = oculto[oBase + linha];
            acc0 += w2Ef[linha] * hv;
            acc1 += w2Ef[h + linha] * hv;
        }
        s0[b] = acc0;
        s1[b] = acc1;
        pl[b] = placements[bIdx];
        ds0[b] = 0.0f;
        ds1[b] = 0.0f;
    }

    float lossSum = 0.0f;
    int pairs = 0;
    for (int a = 0; a < 8; ++a) {
        for (int b = 0; b < 8; ++b) {
            if (pl[a] < pl[b]) {
                float dif = s0[a] - s0[b];
                float p = 1.0f / (1.0f + exp(-clamp(dif, -30.0f, 30.0f)));
                float peso = 1.0f + 0.5f * (float)(8 - pl[a]) / 7.0f;
                lossSum += peso * -log(fmax(p, 1e-7f));
                pairs += 1;
                float g = peso * (p - 1.0f);
                ds0[a] += g;
                ds0[b] -= g;
            }
        }
    }

    for (int b = 0; b < 8; ++b) {
        float alvo = (pl[b] <= 4) ? 1.0f : 0.0f;
        float p = 1.0f / (1.0f + exp(-clamp(s1[b], -30.0f, 30.0f)));
        ds1[b] += 0.5f * (p - alvo);
        int bIdx = baseBoard + b;
        dSaida[bIdx * 2 + 0] = ds0[b];
        dSaida[bIdx * 2 + 1] = ds1[b];
    }

    lobbyLoss[li] = lossSum;
    lobbyPairs[li] = pairs;
}

__kernel void compute_dpre(
    __global const float* w2Ef,       // [2 * h]
    __global const float* oculto,     // [batchBoards * h]
    __global const float* dSaida,     // [batchBoards * 2]
    __global float* dPre,             // [batchBoards * h]
    const int h,
    const int batchBoards
) {
    int gid = get_global_id(0);
    int total = batchBoards * h;
    if (gid >= total) return;
    int board = gid / h;
    int linha = gid % h;

    float ds0 = dSaida[board * 2 + 0];
    float ds1 = dSaida[board * 2 + 1];
    float dOcu = ds0 * w2Ef[linha] + ds1 * w2Ef[h + linha];
    float hv = oculto[gid];
    dPre[gid] = dOcu * (1.0f - hv * hv);
}

__kernel void backward_adam_w2(
    __global float* w2,
    __global float* m2,
    __global float* v2,
    __global const float* oculto,     // [batchBoards * h]
    __global const float* dSaida,     // [batchBoards * 2]
    const int h,
    const int batchBoards,
    const float invLote,
    const float lr,
    const float wd,
    const float bc1,
    const float bc2
) {
    int gid = get_global_id(0);
    int total = 2 * h;
    if (gid >= total) return;
    int saida = gid / h;
    int linha = gid % h;

    float gSum = 0.0f;
    for (int b = 0; b < batchBoards; ++b) {
        gSum += dSaida[b * 2 + saida] * oculto[b * h + linha];
    }
    float p = w2[gid];
    float g = gSum * invLote + wd * p;
    float m = 0.9f * m2[gid] + 0.1f * g;
    float v = 0.999f * v2[gid] + 0.001f * g * g;
    m2[gid] = m;
    v2[gid] = v;
    w2[gid] = p - lr * (m / bc1) / (sqrt(v / bc2) + 1e-8f);
}

__kernel void backward_adam_b2(
    __global float* b2,
    __global float* mb2,
    __global float* vb2,
    __global const float* dSaida,
    const int batchBoards,
    const float invLote,
    const float lr,
    const float bc1,
    const float bc2
) {
    int saida = get_global_id(0);
    if (saida >= 2) return;
    float gSum = 0.0f;
    for (int b = 0; b < batchBoards; ++b) {
        gSum += dSaida[b * 2 + saida];
    }
    float g = gSum * invLote;
    float m = 0.9f * mb2[saida] + 0.1f * g;
    float v = 0.999f * vb2[saida] + 0.001f * g * g;
    mb2[saida] = m;
    vb2[saida] = v;
    b2[saida] -= lr * (m / bc1) / (sqrt(v / bc2) + 1e-8f);
}

__kernel void backward_adam_b1(
    __global float* b1,
    __global float* mb1,
    __global float* vb1,
    __global const float* dPre,       // [batchBoards * h]
    const int h,
    const int batchBoards,
    const float invLote,
    const float lr,
    const float bc1,
    const float bc2
) {
    int linha = get_global_id(0);
    if (linha >= h) return;
    float gSum = 0.0f;
    for (int b = 0; b < batchBoards; ++b) {
        gSum += dPre[b * h + linha];
    }
    float g = gSum * invLote;
    float m = 0.9f * mb1[linha] + 0.1f * g;
    float v = 0.999f * vb1[linha] + 0.001f * g * g;
    mb1[linha] = m;
    vb1[linha] = v;
    b1[linha] -= lr * (m / bc1) / (sqrt(v / bc2) + 1e-8f);
}

// 1 thread por peso (linha, col) usando a lista esparsa transposta do mini-lote (col -> boards)
__kernel void backward_adam_w1(
    __global float* w1,               // [h * d]
    __global float* m1,               // [h * d]
    __global float* v1,               // [h * d]
    __global const float* dPre,       // [batchBoards * h]
    __global const int* colOffsets,   // [d]
    __global const int* colCounts,    // [d]
    __global const int* colBoards,
    __global const float* colVals,
    const int d,
    const int h,
    const float invLote,
    const float lr,
    const float wd,
    const float bc1,
    const float bc2
) {
    int gid = get_global_id(0);
    int total = h * d;
    if (gid >= total) return;
    int linha = gid / d;
    int col = gid % d;

    int off = colOffsets[col];
    int cnt = colCounts[col];

    float gSum = 0.0f;
    for (int k = 0; k < cnt; ++k) {
        int b = colBoards[off + k];
        float val = colVals[off + k];
        gSum += dPre[b * h + linha] * val;
    }

    float p = w1[gid];
    float g = gSum * invLote + wd * p;
    float m = 0.9f * m1[gid] + 0.1f * g;
    float v = 0.999f * v1[gid] + 0.001f * g * g;
    m1[gid] = m;
    v1[gid] = v;
    w1[gid] = p - lr * (m / bc1) / (sqrt(v / bc2) + 1e-8f);
}

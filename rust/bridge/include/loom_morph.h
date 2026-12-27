#ifndef LOOM_MORPH_H
#define LOOM_MORPH_H

#include "loom_bridge.h"

typedef struct {
    float px, py, pz, u, nx, ny, nz, v;
    float w0, w1, w2, w3;
    uint16_t j0, j1, j2, j3;
    uint32_t pad0, pad1;
} LoomModelVertex3D;

typedef struct {
    uint32_t vertex;
    float x, y, z, nx, ny, nz;
} LoomMorphDelta;

LoomBridgeAnswer loom_morph_target(size_t vertices, const float *_Nonnull positions, size_t position_count,
                                   const float *_Nonnull normals, size_t normal_count, const float *_Nonnull base, size_t base_count);
LoomBridgeAnswer loom_morph_make(const uint64_t *_Nonnull targets, const float *_Nonnull rest, size_t count);
uint32_t loom_morph_deltas(uint64_t target, LoomMorphDelta *_Nonnull output, size_t count);
uint32_t loom_morph_apply(uint64_t morph, const float *_Nonnull weights, size_t count,
                          const LoomModelVertex3D *_Nonnull base, LoomModelVertex3D *_Nonnull output, size_t vertices);

#endif

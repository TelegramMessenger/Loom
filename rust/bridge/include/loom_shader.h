#ifndef LOOM_SHADER_H
#define LOOM_SHADER_H

#include "loom_bridge.h"

typedef void (*LoomShaderSample)(void *_Nonnull, uint32_t, float, float, bool, float, float *_Nonnull);

LoomBridgeAnswer loom_shader_program(const uint64_t *_Nonnull words, size_t count, uint8_t mode);
LoomBridgeAnswer loom_shader_fields(uint64_t program);
double loom_shader_work(uint64_t program);
LoomBridgeAnswer loom_shader_metal(uint64_t program, const uint8_t *_Nonnull name, size_t count);
LoomBridgeAnswer loom_shader_wgsl(uint64_t program);
LoomBridgeAnswer loom_shader_machine(uint64_t program);
uint32_t loom_shader_info(uint64_t machine, uint64_t *_Nonnull output, size_t length);
uint32_t loom_shader_run(uint64_t machine, uint64_t changes, const float *_Nonnull slots, size_t count,
                         uint32_t mode, float *_Nonnull output, size_t length, LoomShaderSample _Nullable sample, void *_Nullable context);
uint32_t loom_shader_draw(uint64_t machine, uint64_t changes, const float *_Nonnull slots, size_t count,
                          size_t width, float *_Nonnull output, size_t length, double budget, LoomShaderSample _Nullable sample, void *_Nullable context);

typedef void (*LoomShaderTile)(void *_Nonnull, size_t, size_t, const float *_Nonnull, size_t);

LoomBridgeAnswer loom_shader_layer(size_t width, size_t height);
size_t loom_shader_allocated(uint64_t layer);
bool loom_shader_tiles(uint64_t layer, LoomShaderTile _Nonnull visit, void *_Nonnull context);
LoomBridgeAnswer loom_shader_coverage(size_t width, size_t height, float x, float y);
bool loom_shader_add(uint64_t coverage, uint64_t placer, size_t count, float time, const float *_Nonnull args, size_t length);
uint32_t loom_shader_sprites(uint64_t fragment, uint64_t placer, size_t count, size_t width, size_t height,
                             float x, float y, float time, const float *_Nonnull args, size_t length,
                             uint64_t layer, float *_Nullable output, size_t floats, LoomShaderSample _Nullable sample, void *_Nullable context);

uint32_t loom_shader_records(uint64_t machine, float x, float y, size_t width,
                             const float *_Nonnull params, size_t count, const float *_Nonnull packed, size_t length,
                             float *_Nonnull output, size_t floats, LoomShaderSample _Nullable sample, void *_Nullable context);

#endif

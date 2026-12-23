#ifndef LOOM_TRACE_H
#define LOOM_TRACE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef double (*loom_trace_dispatch)(const char *_Nonnull name, const double *_Nonnull args, uint32_t count, int32_t *_Nonnull has_result);

int32_t loom_trace_serve(loom_trace_dispatch _Nonnull dispatch);

extern const char *_Nonnull const loom_trace_header_hash;

void lt_call(uint32_t index);
void lt_put_bool(bool v);
void lt_put_u8(uint8_t v);
void lt_put_i32(int32_t v);
void lt_put_u32(uint32_t v);
void lt_put_f32(float v);
void lt_put_f64(double v);
void lt_put_u64(uint64_t v);
void lt_put_i64(int64_t v);
void lt_put_string(const char *_Nonnull s);
void lt_put_bytes(const void *_Nullable data, size_t length);
void lt_wait(void);
bool lt_get_bool(void);
uint8_t lt_get_u8(void);
int32_t lt_get_i32(void);
uint32_t lt_get_u32(void);
float lt_get_f32(void);
double lt_get_f64(void);
uint64_t lt_get_u64(void);
int64_t lt_get_i64(void);
void lt_get_bytes(void *_Nullable data, size_t length);
void lt_done(void);

#endif

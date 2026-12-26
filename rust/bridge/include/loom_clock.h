#ifndef LOOM_CLOCK_H
#define LOOM_CLOCK_H

#include "loom_bridge.h"

/* A timeline lives in a table of the thread that made it: a call from another thread is refused (step answers LOOM_BRIDGE_REFUSED, free answers false). */
uint64_t loom_clock_timeline_new(void);
bool loom_clock_timeline_free(uint64_t handle);
/* input and output are arrays of 64-bit words, count and length are in bytes */
uint32_t loom_clock_timeline_step(uint64_t handle, const uint64_t *_Nonnull input, size_t count, uint64_t *_Nonnull output, size_t length);

#endif

#ifndef LOOM_BRIDGE_H
#define LOOM_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define LOOM_BRIDGE_DONE 0u
#define LOOM_BRIDGE_REFUSED 1u
#define LOOM_BRIDGE_FAILED 2u

typedef struct { uint64_t id; size_t length; uint32_t state; } LoomBridgeAnswer;

bool loom_bridge_read(uint64_t id, uint8_t *_Nonnull buffer, size_t length);
bool loom_bridge_read_numbers(uint64_t id, uint32_t *_Nonnull buffer, size_t count);
bool loom_bridge_free(uint64_t id);

#endif

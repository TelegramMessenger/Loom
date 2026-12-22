#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stdbool.h>

bool loom_gpui_v1(uint32_t side, float radius, float width, uint32_t top, uint32_t bottom,
                  uint32_t count, float (*angle)(uint32_t), void (*pixel)(uint32_t, uint32_t));

#include "BridgeV2.h"

bool loom_gpui_v2_stage(LoomSurface surface, LoomBytes frame);
static inline LoomBytes loom_bytes(CFDataRef data) {
    return (LoomBytes){CFDataGetBytePtr(data), (size_t)CFDataGetLength(data)};
}
static inline bool loom_gpui_v2_submit(LoomSurface surface, CFDataRef frame) {
    return loom_gpui_v2(surface, loom_bytes(frame));
}
static inline bool loom_gpui_v2_resources(LoomSurface surface, CFDataRef frame) {
    return loom_gpui_v2_stage(surface, loom_bytes(frame));
}

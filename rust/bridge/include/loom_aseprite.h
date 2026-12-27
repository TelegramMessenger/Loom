#ifndef LOOM_ASEPRITE_H
#define LOOM_ASEPRITE_H

#include "loom_bridge.h"

LoomBridgeAnswer loom_aseprite_read(const uint8_t *_Nullable source, size_t length);
LoomBridgeAnswer loom_aseprite_frames(const uint8_t *_Nullable source, size_t length, uint64_t held);
bool loom_aseprite_frame(uint64_t id, size_t index, uint8_t *_Nullable pixels, size_t length);
LoomBridgeAnswer loom_aseprite_sheet(const uint8_t *_Nullable source, size_t length, uint64_t held, const uint64_t *_Nullable numbers, size_t count);

#endif

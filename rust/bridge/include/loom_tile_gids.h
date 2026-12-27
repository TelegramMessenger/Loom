#ifndef LOOM_TILE_GIDS_H
#define LOOM_TILE_GIDS_H

#include "loom_bridge.h"

LoomBridgeAnswer loom_tile_gids_encode(const uint32_t *_Nonnull gids, size_t length);
uint32_t loom_tile_gids_decode(const uint8_t *_Nonnull text, size_t length, uint32_t *_Nonnull gids, size_t count);

#endif

#ifndef LOOM_GRID_PATH_H
#define LOOM_GRID_PATH_H

#include "loom_bridge.h"

typedef struct {
    int64_t width, height, max_expanded;
    int32_t from_x, from_y, to_x, to_y;
    bool diagonal, smooth;
} LoomGridQuestion;

typedef struct { int64_t expanded; size_t count; uint32_t state; } LoomGridPath;

LoomBridgeAnswer loom_grid_path_new(void);
LoomGridPath loom_grid_path_find(uint64_t id, const uint8_t *_Nonnull blocked, size_t length, LoomGridQuestion question, int32_t *_Nonnull cells, size_t capacity);
uint32_t loom_grid_path_cells(uint64_t id, int32_t *_Nonnull cells, size_t length);
bool loom_grid_path_line_is_clear(const uint8_t *_Nonnull blocked, size_t length, LoomGridQuestion question);

#endif

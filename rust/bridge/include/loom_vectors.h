#ifndef LOOM_VECTORS_H
#define LOOM_VECTORS_H

#include "loom_bridge.h"

uint32_t loom_vector_effect(const uint8_t *_Nonnull source, size_t count, const double *_Nonnull numbers, size_t number_count, uint8_t *_Nonnull output, size_t length);
uint32_t loom_vector_scaling(const uint8_t *_Nonnull text, size_t length, uint8_t *_Nonnull scaling);

typedef struct { double x, y, width, height; } LoomVectorRect;
typedef struct { int64_t line, location; double x, advance, line_start; } LoomVectorPen;
typedef struct { int64_t line, location; LoomVectorRect frame; double origin[2]; } LoomVectorGlyph;
typedef struct { int64_t lines; double height, origin[2]; bool is_centered; } LoomVectorTextBox;
typedef struct { size_t glyph, copy; double center[2], anchor[2], distance; } LoomVectorLayout;
typedef struct { LoomVectorRect rect; double radius, offset, speed, inset; int64_t copies; } LoomVectorTextPath;
typedef struct { double distance; int64_t copy; } LoomVectorCluster;
typedef struct { double point[2], angle, time; } LoomVectorSample;
typedef struct { double carried, duration; uint32_t state; } LoomVectorPlan;

size_t loom_vector_layouts(LoomVectorTextBox box, const LoomVectorPen *_Nonnull pens, size_t pen_count, const LoomVectorGlyph *_Nonnull glyphs, size_t count, double tracking, LoomVectorLayout *_Nonnull output, size_t length);
LoomVectorPlan loom_vector_plan(LoomVectorTextPath path, const LoomVectorCluster *_Nonnull clusters, size_t count, bool animate, double carried, LoomVectorSample *_Nonnull output, size_t length);

#endif

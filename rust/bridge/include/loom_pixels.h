#ifndef LOOM_PIXELS_H
#define LOOM_PIXELS_H

#include "loom_bridge.h"

uint32_t loom_pixels_draw(const double *_Nonnull program, size_t count, const uint8_t *_Nonnull images, size_t image_length,
                          const float *_Nonnull mask, size_t mask_count, uint8_t *_Nonnull pixels, size_t length);
uint32_t loom_pixels_coverage(const double *_Nonnull program, size_t count, const float *_Nonnull mask, size_t mask_count,
                              float *_Nonnull values, size_t length);
uint32_t loom_pixels_bounds(const double *_Nonnull path, size_t count, double *_Nonnull bounds, size_t length);

typedef struct {
    float radius, radius_y, left, top, right, bottom;
    double width, height, scale;
    bool has_rect, extends_edges, linear_light;
} LoomPixelBlur;

uint32_t loom_pixels_box_blur(uint8_t *_Nonnull pixels, size_t length, size_t width, size_t height, size_t stride,
                              size_t kernel, size_t passes);
uint32_t loom_pixels_blur(float *_Nonnull pixels, size_t length, size_t width, size_t height, LoomPixelBlur look);
uint32_t loom_pixels_convolve(float *_Nonnull pixels, size_t length, size_t width, size_t height, bool horizontal,
                             const float *_Nonnull kernel, size_t count, bool extends_edges);
size_t loom_pixels_kernel(float sigma, bool paired, float *_Nonnull weights, size_t length);
uint32_t loom_pixels_floats(const uint8_t *_Nonnull bytes, size_t count, size_t width, size_t height, size_t stride,
                           float *_Nonnull pixels, size_t length);
uint32_t loom_pixels_bytes(const float *_Nonnull pixels, size_t count, uint8_t *_Nonnull bytes, size_t length);

typedef struct { intptr_t bytes_per_row; bool reuses_surface, known; } LoomBitmapPlanned;
typedef struct { intptr_t value; bool known; } LoomBitmapNumber;
typedef struct { double scale; uint64_t width, height; } LoomBitmapLine;

intptr_t loom_bitmap_owned_limit(void);
LoomBitmapPlanned loom_bitmap_plan(intptr_t width, intptr_t height, intptr_t bits_per_component);
LoomBitmapNumber loom_bitmap_row_bytes(intptr_t width, intptr_t bytes_per_pixel);
intptr_t loom_bitmap_canvas_width(intptr_t width, intptr_t height, bool sharing_stride);
uint64_t loom_bitmap_side(double points, double scale);
bool loom_bitmap_holds(intptr_t byte_count, intptr_t width, intptr_t height, intptr_t bytes_per_row);
LoomBitmapNumber loom_bitmap_offset(double x, double y, double scale, intptr_t width, intptr_t height, intptr_t bytes_per_row);
LoomBitmapLine loom_bitmap_line(double width, double height, double scale);

#endif

#ifndef LOOM_PIXELS_H
#define LOOM_PIXELS_H

#include "loom_bridge.h"

uint32_t loom_pixels_draw(const double *_Nonnull program, size_t count, const uint8_t *_Nonnull images, size_t image_length,
                          const float *_Nonnull mask, size_t mask_count, uint8_t *_Nonnull pixels, size_t length);
uint32_t loom_pixels_coverage(const double *_Nonnull program, size_t count, const float *_Nonnull mask, size_t mask_count,
                              float *_Nonnull values, size_t length);
uint32_t loom_pixels_bounds(const double *_Nonnull path, size_t count, double *_Nonnull bounds, size_t length);

#endif

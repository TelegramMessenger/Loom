#ifndef LOOM_VECTORS_H
#define LOOM_VECTORS_H

#include "loom_bridge.h"

uint32_t loom_vector_effect(const uint8_t *_Nonnull source, size_t count, const double *_Nonnull numbers, size_t number_count, uint8_t *_Nonnull output, size_t length);
uint32_t loom_vector_scaling(const uint8_t *_Nonnull text, size_t length, uint8_t *_Nonnull scaling);

#endif

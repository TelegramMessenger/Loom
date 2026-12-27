#ifndef LOOM_REGEX_H
#define LOOM_REGEX_H

#include "loom_bridge.h"

LoomBridgeAnswer loom_regex_program(const uint8_t *_Nonnull pattern, size_t length, int64_t group);
int32_t loom_regex_matches(uint64_t program, const uint8_t *_Nonnull text, size_t length);
uint32_t loom_regex_extract(uint64_t program, const uint8_t *_Nonnull text, size_t length);
uint32_t loom_regex_find_all(uint64_t program, const uint8_t *_Nonnull text, size_t length, uint32_t *_Nonnull places, size_t count);
LoomBridgeAnswer loom_regex_filter(const uint8_t *_Nonnull pattern, size_t length);
int32_t loom_regex_allows(uint64_t filter, const uint8_t *_Nonnull text, size_t length);
size_t loom_regex_cost(size_t input, const uint8_t *_Nonnull pattern, size_t length);
LoomBridgeAnswer loom_regex_problem(const uint8_t *_Nonnull pattern, size_t length);

#endif

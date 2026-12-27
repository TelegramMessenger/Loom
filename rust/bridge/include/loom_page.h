#ifndef LOOM_PAGE_H
#define LOOM_PAGE_H

#include "loom_bridge.h"

LoomBridgeAnswer loom_page_schema(const uint8_t *_Nonnull document, size_t length, uint32_t trust);
LoomBridgeAnswer loom_page_translations(const uint8_t *_Nonnull data, size_t length);
LoomBridgeAnswer loom_page_open(const uint8_t *_Nonnull document, size_t length, uint32_t trust, const uint8_t *_Nonnull config, size_t config_length);
LoomBridgeAnswer loom_page_requirements(const uint8_t *_Nonnull document, size_t length, uint32_t trust, const uint8_t *_Nonnull config, size_t config_length);
LoomBridgeAnswer loom_page_vectors(uint64_t id);
LoomBridgeAnswer loom_page_accessibility_action(uint64_t id, uint64_t revision, uint32_t row, uint32_t action, const uint8_t *_Nonnull coordinates, size_t length);
LoomBridgeAnswer loom_page_accessibility(uint64_t id);
LoomBridgeAnswer loom_page_observe(uint64_t id, const uint8_t *_Nonnull request, size_t length);
LoomBridgeAnswer loom_page_frame(uint64_t id);
LoomBridgeAnswer loom_page_refresh_environment(uint64_t id, const uint8_t *_Nonnull config, size_t length);
LoomBridgeAnswer loom_page_input(uint64_t id, const uint8_t *_Nonnull commands, size_t length);
LoomBridgeAnswer loom_page_turn(uint64_t id, const uint8_t *_Nullable commands, size_t length);
LoomBridgeAnswer loom_page_step(uint64_t id, const uint8_t *_Nonnull commands, size_t length);
LoomBridgeAnswer loom_page_advance(uint64_t id, const uint8_t *_Nonnull commands, size_t length);

#endif

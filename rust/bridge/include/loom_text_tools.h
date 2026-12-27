#ifndef LOOM_TEXT_TOOLS_H
#define LOOM_TEXT_TOOLS_H

#include "loom_bridge.h"

uint32_t loom_text_links(const uint16_t *_Nonnull text, size_t length, uint32_t *_Nonnull answer, size_t count);
bool loom_text_has_complete_link_tail(const uint16_t *_Nonnull text, size_t length, size_t start, size_t end);

#endif

#ifndef LOOM_WEB_H
#define LOOM_WEB_H

#include <stdint.h>

uint32_t loom_web_input_length(void);
void loom_web_input_copy(uint8_t *_Nonnull bytes, uint32_t length);
void loom_web_title(const char *_Nonnull title);
void loom_web_log(uint32_t level, const char *_Nonnull text);

#endif

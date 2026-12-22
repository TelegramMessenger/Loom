#ifndef LOOM_HOST_H
#define LOOM_HOST_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __ANDROID__
void loom_android_log(const char *_Nonnull text);
void loom_android_ime_state(uint64_t session, uint32_t flags, int32_t limit, const char *_Nonnull text, int32_t sel_start, int32_t sel_end, int32_t comp_start, int32_t comp_end, uint64_t commits, uint64_t ack_seq, bool restart);
uint32_t loom_android_ime_text_len(void);
uint8_t loom_android_ime_text_byte(uint32_t index);
#endif

void loom_text_begin(void);
void loom_text_span(const char *_Nonnull text, const char *_Nonnull family, float size, float weight, uint32_t flags, uint32_t color, uint32_t background, float kern);
void loom_text_attachment(const char *_Nonnull text, float size, float width);
uint32_t loom_text_end(float max, uint32_t limit, uint32_t truncation, float indent);
void loom_text_free(uint32_t id);
uint32_t loom_text_lines(uint32_t id);
bool loom_text_truncated(uint32_t id);
float loom_text_ascent(uint32_t id);
float loom_text_descent(uint32_t id);
float loom_text_line_width(uint32_t id, uint32_t line);
uint32_t loom_text_line_start(uint32_t id, uint32_t line);
uint32_t loom_text_line_end(uint32_t id, uint32_t line);
float loom_text_x(uint32_t id, uint32_t line, uint32_t byte);
uint32_t loom_text_byte(uint32_t id, uint32_t line, float x);
void loom_text_paint(uint32_t id, uint32_t line, float x, float baseline, float scale, float opacity, bool tinted, uint32_t color);

void loom_clip_push(float x, float y, float w, float h);
void loom_clip_pop(void);
void loom_gradient(float angle);
void loom_gradient_stop(float at, uint32_t color);
void loom_quad(float x, float y, float w, float h, float tl, float tr, float br, float bl, uint32_t color, float border, uint32_t border_color);
void loom_shadow(float x, float y, float w, float h, float radius, float dx, float dy, float blur, float spread, bool inset, uint32_t color);
void loom_path_begin(void);
void loom_path_move(float x, float y);
void loom_path_line(float x, float y);
void loom_path_cubic(float ax, float ay, float bx, float by, float x, float y);
void loom_path_close(void);
void loom_path_dash(float length);
void loom_path_fill(uint32_t color, bool even_odd);
void loom_path_stroke(uint32_t color, float width, uint32_t cap, uint32_t join);
void loom_cursor(uint32_t kind);

uint32_t loom_image_open(const char *_Nonnull path);
uint32_t loom_image_state(uint32_t id);
uint32_t loom_image_width(uint32_t id);
uint32_t loom_image_height(uint32_t id);
double loom_image_duration(uint32_t id);
bool loom_image_paint(uint32_t id, double time, float x, float y, float w, float h, float ix, float iy, float iw, float ih, float tl, float tr, float br, float bl, uint32_t tint, float opacity);

bool loom_host_run(const char *_Nonnull title, float width, float height,
                   void (*_Nonnull frame)(float width, float height, float scale, double time),
                   void (*_Nonnull mouse)(uint32_t kind, float x, float y, uint32_t button, uint32_t clicks, uint32_t modifiers),
                   void (*_Nonnull scroll)(float x, float y, float dx, float dy, bool precise),
                   void (*_Nonnull key)(uint32_t kind, uint32_t code, uint32_t modifiers));
bool loom_host_capture(const char *_Nonnull path, float width, float height, float scale,
                       void (*_Nonnull frame)(float width, float height, float scale, double time),
                       void (*_Nonnull mouse)(uint32_t kind, float x, float y, uint32_t button, uint32_t clicks, uint32_t modifiers),
                       void (*_Nonnull scroll)(float x, float y, float dx, float dy, bool precise),
                       void (*_Nonnull key)(uint32_t kind, uint32_t code, uint32_t modifiers),
                       bool (*_Nonnull step)(uint32_t index));
void loom_host_send_mouse(uint32_t kind, float x, float y, bool secondary);
void loom_host_send_scroll(float x, float y, float dx, float dy);
bool loom_host_send_key(const char *_Nonnull text, bool typed);
void loom_host_redraw(void);
void loom_host_wake(double seconds);
#ifdef _WIN32
#include <stddef.h>
typedef struct { uint8_t *_Nonnull data; size_t length; } LoomClipboardBuffer;
typedef struct { const uint8_t *_Nonnull data; size_t length; } LoomClipboardBytes;
size_t loom_clipboard_size(uint32_t kind);
bool loom_clipboard_read(uint32_t kind, LoomClipboardBuffer bytes);
bool loom_clipboard_write(uint32_t kind, LoomClipboardBytes bytes);
static inline bool loom_read_bytes(uint32_t kind, uint8_t *_Nonnull data, size_t length) {
    return loom_clipboard_read(kind, (LoomClipboardBuffer){data, length});
}
static inline bool loom_write_bytes(uint32_t kind, const uint8_t *_Nonnull data, size_t length) {
    return loom_clipboard_write(kind, (LoomClipboardBytes){data, length});
}
#endif
void loom_host_on_paste(void (*_Nonnull paste)(void));
void loom_host_copy(const char *_Nonnull text);
void loom_host_open_url(const char *_Nonnull url);
void loom_host_quit(void);

#endif

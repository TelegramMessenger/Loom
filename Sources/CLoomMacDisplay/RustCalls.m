#import <Foundation/Foundation.h>
#import "LoomRustCalls.h"

extern bool loom_bridge_read(uint64_t, uint8_t *, size_t) __attribute__((weak_import));
extern bool loom_bridge_free(uint64_t) __attribute__((weak_import));
extern LoomRustAnswer loom_page_open_hosted(const uint8_t *, size_t, uint32_t, const uint8_t *, size_t, uint64_t, LoomRustAsk) __attribute__((weak_import));
extern bool loom_page_answer(uint64_t, const uint8_t *, size_t) __attribute__((weak_import));
extern LoomRustAnswer loom_page_element(uint64_t, uint32_t) __attribute__((weak_import));
extern LoomRustAnswer loom_page_element_into(uint64_t, uint32_t, uint8_t *, size_t) __attribute__((weak_import));
extern LoomRustAnswer loom_page_motion(uint64_t) __attribute__((weak_import));
extern LoomRustAnswer loom_page_advance(uint64_t, const uint8_t *, size_t) __attribute__((weak_import));

static const LoomRustAnswer missing = {0, 0, 3};

bool LoomRustRead(uint64_t id, uint8_t *buffer, size_t length) { return loom_bridge_read && loom_bridge_read(id, buffer, length); }
bool LoomRustFree(uint64_t id) { return loom_bridge_free && loom_bridge_free(id); }
LoomRustAnswer LoomRustOpenPage(const uint8_t *document, size_t length, uint32_t trust, const uint8_t *config, size_t configLength, uint64_t host, LoomRustAsk ask) {
    return loom_page_open_hosted ? loom_page_open_hosted(document, length, trust, config, configLength, host, ask) : missing;
}
bool LoomRustReply(uint64_t request, const uint8_t *answer, size_t length) { return loom_page_answer && loom_page_answer(request, answer, length); }
LoomRustAnswer LoomRustElement(uint64_t page, uint32_t instance) { return loom_page_element ? loom_page_element(page, instance) : missing; }
LoomRustAnswer LoomRustElementInto(uint64_t page, uint32_t instance, uint8_t *buffer, size_t capacity) {
    return loom_page_element_into ? loom_page_element_into(page, instance, buffer, capacity) : LoomRustElement(page, instance);
}
LoomRustAnswer LoomRustMotion(uint64_t page) { return loom_page_motion ? loom_page_motion(page) : missing; }
LoomRustAnswer LoomRustAdvance(uint64_t page, const uint8_t *commands, size_t length) {
    return loom_page_advance ? loom_page_advance(page, commands, length) : missing;
}

#ifndef LOOM_SIGNATURES_H
#define LOOM_SIGNATURES_H

#include "loom_bridge.h"

bool loom_signatures_verify(const uint8_t *_Nonnull signature, size_t signature_length, const uint8_t *_Nonnull digest, size_t digest_length,
                            const uint8_t *_Nonnull certificate, size_t certificate_length);
LoomBridgeAnswer loom_signatures_record(const uint8_t *_Nonnull message, size_t length);

#endif

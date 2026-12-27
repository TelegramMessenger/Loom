#ifndef LOOM_PHYSICS_2D_H
#define LOOM_PHYSICS_2D_H

#include "loom_bridge.h"

typedef struct { float x, y; } LoomPhysicsPoint;

typedef struct {
    LoomPhysicsPoint origin, turn, center, center_before, turn_before, local_center, velocity;
    float spin, mass, inertia;
    uint32_t flags;
} LoomPhysicsBody;

LoomBridgeAnswer loom_physics_2d_open(void);
uint32_t loom_physics_2d_run(uint64_t id, const uint32_t *_Nonnull commands, size_t count, uint32_t *_Nonnull answer, size_t length);
uint32_t loom_physics_2d_bodies(uint64_t id, const uint32_t *_Nonnull commands, size_t count, LoomPhysicsBody *_Nonnull bodies, size_t slots);
LoomBridgeAnswer loom_physics_2d_list(uint64_t id, uint32_t what);

#endif

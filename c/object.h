/* The Lean objects more than one file of c/ builds. */
#pragma once

#include <lean/lean.h>

/* `Except UInt32 α`: `.error` is constructor 0, `.ok` constructor 1. */
static inline lean_object *except_error(uint32_t e) {
    lean_object *r = lean_alloc_ctor(0, 1, 0);
    lean_ctor_set(r, 0, lean_box_uint32(e));
    return r;
}

static inline lean_object *except_ok(lean_object *v) {
    lean_object *r = lean_alloc_ctor(1, 1, 0);
    lean_ctor_set(r, 0, v);
    return r;
}

/* `α × β`. */
static inline lean_object *pair(lean_object *a, lean_object *b) {
    lean_object *p = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(p, 0, a);
    lean_ctor_set(p, 1, b);
    return p;
}

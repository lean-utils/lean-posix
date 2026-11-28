/*
 * The check every binding makes of a Lean string before libc reads it as a C
 * string. Included by the C files of this directory that read one;
 * `lakefile.lean` traces it for their objects.
 */
#pragma once

#include <string.h>

#include <lean/lean.h>

/* Whether the Lean string `s` holds a NUL byte, at which libc would end it. A
   string's size counts the NUL after its bytes, which is not one of them. */
static inline int has_nul(b_lean_obj_arg s) {
    return memchr(lean_string_cstr(s), 0, lean_string_size(s) - 1) != NULL;
}

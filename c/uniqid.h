/*
 * `proc_pidinfo`'s flavor 17, PROC_PIDUNIQIDENTIFIERINFO, which no public header
 * of the SDK declares: copied from XNU's `bsd/sys/proc_info_private.h` as read in
 * xnu-12377.121.6. `killSession` reads a process's pid version by it, for one
 * whose audit token macOS refuses (docs/decisions/0015-built-audit-token.md);
 * no other binding may rest on it. The asserts hold this declaration to itself
 * and to the SDK's `audit_token_t`; that the kernel's reply has this layout is
 * checked only by `lake test`, on the macOS it runs on.
 */
#ifndef LEAN_POSIX_UNIQID_H
#define LEAN_POSIX_UNIQID_H

#include <mach/message.h>
#include <stddef.h>
#include <stdint.h>

#define LEAN_POSIX_PIDUNIQIDENTIFIERINFO 17

struct lean_posix_uniqidentifierinfo {
    uint8_t p_uuid[16];
    uint64_t p_uniqueid;
    uint64_t p_puniqueid;
    int32_t p_idversion;
    int32_t p_orig_ppidversion;
    uint64_t p_reserve2;
    uint64_t p_reserve3;
};

/* Where a token holds the pid and the pid version: the words XNU's
   `proc_find_audit_token` looks a process up by (`get_audit_token_pid`) and
   compares. */
#define LEAN_POSIX_TOKEN_PID 5
#define LEAN_POSIX_TOKEN_PIDVERSION 7

_Static_assert(sizeof(struct lean_posix_uniqidentifierinfo) == 56, "XNU's size of it is 56");
_Static_assert(offsetof(struct lean_posix_uniqidentifierinfo, p_idversion) == 32, "the pid version is at 32");
_Static_assert(sizeof(((audit_token_t *)0)->val) == 8 * sizeof(uint32_t) &&
    sizeof(audit_token_t) == sizeof(((audit_token_t *)0)->val), "an audit token is eight 32-bit words");

#endif

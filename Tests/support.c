/*
 * The externs of `Tests/Main.lean` on signal actions and masks: `struct
 * sigaction`, `sigset_t` and every constant come from the SDK's headers; each
 * one's doc comment there is its contract. Linked into `tests` only.
 */
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>

#include <lean/lean.h>

LEAN_EXPORT lean_obj_res lean_posix_test_no_restart(uint32_t sig) {
    struct sigaction a;
    uint32_t r = 0;
    if (sigaction((int)sig, NULL, &a) != 0) r = (uint32_t)errno;
    else {
        a.sa_flags &= ~SA_RESTART;
        if (sigaction((int)sig, &a, NULL) != 0) r = (uint32_t)errno;
    }
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

LEAN_EXPORT lean_obj_res lean_posix_test_disposition(uint32_t sig) {
    struct sigaction a;
    uint32_t r;
    if (sigaction((int)sig, NULL, &a) != 0) r = 1000u + (uint32_t)errno;
    else r = a.sa_handler == SIG_DFL ? 0u : a.sa_handler == SIG_IGN ? 1u : 2u;
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

LEAN_EXPORT lean_obj_res lean_posix_test_blocked(uint32_t sig) {
    sigset_t m;
    sigemptyset(&m);
    pthread_sigmask(SIG_BLOCK, NULL, &m);
    return lean_io_result_mk_ok(lean_box(sigismember(&m, (int)sig) == 1));
}

LEAN_EXPORT lean_obj_res lean_posix_test_block_signal(uint32_t sig) {
    sigset_t s;
    sigemptyset(&s);
    int failed = sigaddset(&s, (int)sig) != 0 || pthread_sigmask(SIG_BLOCK, &s, NULL) != 0;
    return lean_io_result_mk_ok(lean_box(failed));
}

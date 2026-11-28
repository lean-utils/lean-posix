/*
 * The externs of `Tests/Main.lean` on signal actions and masks, on a
 * descriptor's flags, the lowest free descriptor and a stale `errno`: `struct
 * sigaction`, `sigset_t` and every constant come from the SDK's headers; each
 * one's doc comment there is its contract. Linked into `tests` only.
 */
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <unistd.h>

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

LEAN_EXPORT lean_obj_res lean_posix_test_nonblocking(uint32_t fd) {
    int f = fcntl((int)fd, F_GETFL);
    return lean_io_result_mk_ok(lean_box_uint32(f < 0 ? 2u : (f & O_NONBLOCK) != 0));
}

LEAN_EXPORT lean_obj_res lean_posix_test_lowest_free(void) {
    int d = open("/dev/null", O_RDONLY | O_CLOEXEC);
    if (d >= 0) close(d);
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)d));
}

lean_obj_res lean_posix_process_start_raw(uint32_t pid);

/* `processStart`'s C, called with `errno` left at `stale` by an earlier call,
 * with nothing between that could change it. */
LEAN_EXPORT lean_obj_res lean_posix_test_process_start_after(uint32_t pid, uint32_t stale) {
    errno = (int)stale;
    return lean_posix_process_start_raw(pid);
}

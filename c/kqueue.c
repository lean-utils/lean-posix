/*
 * The kqueue bindings of Posix/Kqueue.lean, whose doc comments are the
 * contract: `struct kevent`, `struct sigaction` and every constant come from
 * the SDK's headers.
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <string.h>
#include <sys/event.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#include <lean/lean.h>

#include "cstr.h"

/* The errnos Posix/Kqueue.lean writes as numbers. */
_Static_assert(ENOENT == 2, "ENOENT is 2");
_Static_assert(ESRCH == 3, "ESRCH is 3");
_Static_assert(EIO == 5, "EIO is 5");
_Static_assert(EBADF == 9, "EBADF is 9");
_Static_assert(EINVAL == 22, "EINVAL is 22");
_Static_assert(EMFILE == 24, "EMFILE is 24");

/* Applies one change to `kq`: kevent's result. */
static int change(int kq, uintptr_t ident, int16_t filter, uint16_t flags, uint32_t fflags, void *udata) {
    struct kevent c;
    EV_SET(&c, ident, filter, flags, fflags, 0, udata);
    return kevent(kq, &c, 1, NULL, 0, NULL);
}

/* Blocks for one event, resuming when a signal interrupts the wait: kevent's
 * result. */
static int next(int kq, struct kevent *e) {
    int n;
    do n = kevent(kq, NULL, 0, e, 1, NULL);
    while (n < 0 && errno == EINTR);
    return n;
}

/* A descriptor of `path` for its events, or -1 with errno. Without O_NONBLOCK the
 * open of a FIFO waits for a writer (and open(2) names a dial-up line's carrier as
 * another wait it does not make with it). The flag is for the open alone, so, when
 * the descriptor's flags can be read, the call asks to take it off again, and does
 * not look at the answer: the open has succeeded. Observed on macOS 27.2: two
 * devices answered that change with an error (ENODEV, ENOTTY) and had the flag off
 * all the same. */
static int open_events(b_lean_obj_arg path) {
    if (has_nul(path)) {
        errno = EINVAL;
        return -1;
    }
    int fd = open(lean_string_cstr(path), O_EVTONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return -1;
    int flags = fcntl(fd, F_GETFL);
    if (flags >= 0) (void)fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);
    return fd;
}

/* `openEventsRaw`: the descriptor, or 0x80000000 or-ed with the errno. */
LEAN_EXPORT lean_obj_res lean_posix_open_events(b_lean_obj_arg path) {
    int fd = open_events(path);
    return lean_io_result_mk_ok(lean_box_uint32(fd < 0 ? 0x80000000u | (uint32_t)errno : (uint32_t)fd));
}

/* A new close-on-exec kqueue, or -1 with errno, nothing left open. */
static int new_kqueue(void) {
    int kq = kqueue();
    if (kq >= 0 && fcntl(kq, F_SETFD, FD_CLOEXEC) != 0) {
        int e = errno;
        close(kq);
        errno = e;
        return -1;
    }
    return kq;
}

/* Whether `pid` names one process to watch: a positive `pid_t`. EVFILT_PROC
   takes a watch of 0, the kernel's task, whose exit never comes. */
static int one_process(uint32_t pid) {
    return pid > 0 && pid <= INT32_MAX;
}

/* A watch of the exit of `pid` on `kq`, once: 0 or the errno, EINVAL for a `pid`
   that names no one process. */
static int exit_watch(int kq, uint32_t pid) {
    if (!one_process(pid)) return EINVAL;
    return change(kq, pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, NULL) != 0 ? errno : 0;
}

/* `watchSession`'s registrations on `kq`, and `fd` made non-blocking, the last
 * step, so that a failure before it leaves `fd` as it was: 0 or the errno;
 * `*exited` when the process watch said ESRCH. */
static int session_watches(int kq, uint32_t pid, int fd, uint8_t has_dir, int dir, int *exited) {
    if (change(kq, (uintptr_t)fd, EVFILT_READ, EV_ADD, 0, NULL) != 0) return errno;
    if (has_dir && change(kq, (uintptr_t)dir, EVFILT_VNODE, EV_ADD | EV_CLEAR, NOTE_WRITE, NULL) != 0) return errno;
    int e = exit_watch(kq, pid);
    if (e == ESRCH) *exited = 1;
    else if (e != 0) return e;
    int flags = fcntl(fd, F_GETFL);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) != 0) return errno;
    return 0;
}

/* `watchSessionRaw`: the kqueue, bit 32 set when `pid` had exited; or the high
 * bit or-ed with the errno, no kqueue left open. */
LEAN_EXPORT lean_obj_res lean_posix_watch_session(uint32_t pid, uint32_t fd, uint8_t has_dir, uint32_t dir) {
    int e = 0, exited = 0, kq = -1;
    /* Before the kqueue is made: it takes the lowest free number, which a
     * closed `fd` or `dir` may be. */
    if (!one_process(pid))
        e = EINVAL;
    else if (fcntl((int)fd, F_GETFD) < 0 || (has_dir && fcntl((int)dir, F_GETFD) < 0))
        e = errno;
    else if ((kq = new_kqueue()) < 0)
        e = errno;
    else if ((e = session_watches(kq, pid, (int)fd, has_dir, (int)dir, &exited)) != 0)
        close(kq);
    uint64_t r = e != 0 ? (1ull << 63) | (uint32_t)e : ((uint64_t)exited << 32) | (uint32_t)kq;
    return lean_io_result_mk_ok(lean_box_uint64(r));
}

/* `nextEventRaw`: the event's code, or 0x80000000 or-ed with the errno. A wait
 * with no timeout that gives no event and no error, which kevent(2) does not
 * describe, is EIO. */
LEAN_EXPORT lean_obj_res lean_posix_next_event(uint32_t kq) {
    struct kevent e;
    int n = next((int)kq, &e);
    uint32_t r = n < 0                                  ? 0x80000000u | (uint32_t)errno
                 : n != 1                               ? 0x80000000u | EIO
                 : e.filter == EVFILT_PROC              ? 2
                 : e.filter == EVFILT_VNODE             ? 3
                 : (e.flags & EV_EOF) && e.data == 0    ? 1
                                                        : 0;
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

/* `watchReadRaw` and `watchWriteRaw`: 0 or the errno. Without EV_CLEAR, so that
 * an event comes for as long as the descriptor is ready. */
static lean_obj_res fd_watch(uint32_t kq, uint32_t fd, int16_t filter) {
    uint32_t r = change((int)kq, fd, filter, EV_ADD, 0, NULL) != 0 ? (uint32_t)errno : 0;
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

LEAN_EXPORT lean_obj_res lean_posix_watch_read(uint32_t kq, uint32_t fd) { return fd_watch(kq, fd, EVFILT_READ); }

LEAN_EXPORT lean_obj_res lean_posix_watch_write(uint32_t kq, uint32_t fd) { return fd_watch(kq, fd, EVFILT_WRITE); }

LEAN_EXPORT lean_obj_res lean_posix_unwatch_read(uint32_t kq, uint32_t fd) {
    change((int)kq, fd, EVFILT_READ, EV_DELETE, 0, NULL);
    return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res lean_posix_unwatch_write(uint32_t kq, uint32_t fd) {
    change((int)kq, fd, EVFILT_WRITE, EV_DELETE, 0, NULL);
    return lean_io_result_mk_ok(lean_box(0));
}

/* `kqOpenRaw`: the kqueue, or 0x80000000 or-ed with the errno. */
LEAN_EXPORT lean_obj_res lean_posix_kq_open(void) {
    int k = new_kqueue();
    return lean_io_result_mk_ok(lean_box_uint32(k < 0 ? 0x80000000u | (uint32_t)errno : (uint32_t)k));
}

/* `kqSetupRaw`: each change in a call of its own, as one failing change of a
 * call with no room for events stops those after it; 0 or the first errno. */
LEAN_EXPORT lean_obj_res lean_posix_kq_setup(uint32_t kq) {
    static const struct {
        uintptr_t ident;
        int16_t filter;
    } watched[] = {{STDIN_FILENO, EVFILT_READ}, {SIGWINCH, EVFILT_SIGNAL}, {SIGCONT, EVFILT_SIGNAL}};
    uint32_t r = 0;
    for (size_t i = 0; i < sizeof watched / sizeof watched[0]; i++)
        if (change((int)kq, watched[i].ident, watched[i].filter, EV_ADD, 0, NULL) != 0 && r == 0) r = (uint32_t)errno;
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

/* `catchSignals`' handler: it does nothing, so the signal only arrives on the
 * kqueue that watches it. */
static void caught(int sig) { (void)sig; }

LEAN_EXPORT lean_obj_res lean_posix_catch_signals(uint32_t kq, b_lean_obj_arg sigs) {
    struct sigaction a;
    memset(&a, 0, sizeof a);
    a.sa_handler = caught;
    sigemptyset(&a.sa_mask);
    a.sa_flags = SA_RESTART;
    uint32_t r = 0;
    size_t n = lean_array_size(sigs);
    for (size_t i = 0; i < n && r == 0; i++) {
        int s = (int)lean_unbox_uint32(lean_array_get_core(sigs, i));
        if (s <= 0 || s >= NSIG || s == SIGKILL || s == SIGSTOP) {
            r = EINVAL;
            break;
        }
        if (change((int)kq, (uintptr_t)s, EVFILT_SIGNAL, EV_ADD, 0, NULL) != 0 || sigaction(s, &a, NULL) != 0)
            r = (uint32_t)errno;
    }
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

LEAN_EXPORT lean_obj_res lean_posix_next_signal_raw(uint32_t kq) {
    struct kevent e;
    int n = next((int)kq, &e);
    uint64_t r = n < 0                               ? (1ull << 63) | (uint32_t)errno
                 : n != 1 || e.filter != EVFILT_SIGNAL ? (1ull << 63) | EINVAL
                                                     : (uint64_t)(uint32_t)e.ident;
    return lean_io_result_mk_ok(lean_box_uint64(r));
}

LEAN_EXPORT lean_obj_res lean_posix_watch(uint32_t kq, b_lean_obj_arg path, uint32_t tag) {
    uint32_t r;
    int fd = open_events(path);
    if (fd < 0) r = 0x80000000u | (uint32_t)errno;
    else if (change((int)kq, (uintptr_t)fd, EVFILT_VNODE, EV_ADD | EV_CLEAR,
                    NOTE_DELETE | NOTE_WRITE | NOTE_EXTEND | NOTE_RENAME, (void *)(uintptr_t)tag) != 0) {
        r = 0x80000000u | (uint32_t)errno;
        close(fd);
    } else r = (uint32_t)fd;
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

/* An event's bit in `kqWaitUntil`'s result: 4 marks a changed file's descriptor,
 * 16 a pid, 64 a readable descriptor other than stdin and 128 a writable one,
 * which go into their arrays. */
static uint32_t bit(const struct kevent *e) {
    return e->filter == EVFILT_READ     ? (e->ident == STDIN_FILENO ? 1 : 64)
           : e->filter == EVFILT_WRITE  ? 128
           : e->filter == EVFILT_SIGNAL ? (e->ident == SIGCONT ? 32 : 2)
           : e->filter == EVFILT_PROC   ? 16
           : e->udata                   ? 8
                                        : 4;
}

static lean_object *pair(lean_object *a, lean_object *b) {
    lean_object *p = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(p, 0, a);
    lean_ctor_set(p, 1, b);
    return p;
}

LEAN_EXPORT lean_obj_res lean_posix_kq_wait_until(uint32_t kq, uint8_t forever, uint32_t ms) {
    struct kevent e[64];
    struct timespec ts = {0, 0};
    uint64_t end = forever ? 0 : clock_gettime_nsec_np(CLOCK_MONOTONIC) + (uint64_t)ms * 1000000ull;
    int n;
    for (;;) {
        uint64_t left = 1;
        if (!forever) {
            uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC);
            left = now < end ? end - now : 0;
            ts.tv_sec = (time_t)(left / 1000000000ull);
            ts.tv_nsec = (long)(left % 1000000000ull);
        }
        n = kevent((int)kq, NULL, 0, e, 64, forever ? NULL : &ts);
        if (n >= 0 || errno != EINTR) break;
        if (left == 0) {
            n = 0;
            break;
        }
    }
    /* `kqWaitUntil`'s encoding (`ofWaitRaw` decodes it): the events' bits or-ed,
     * or 0x80000000 or-ed with the errno. */
    uint32_t m = n < 0 ? 0x80000000u | (uint32_t)errno : 0;
    lean_object *fds = lean_mk_empty_array();
    lean_object *pids = lean_mk_empty_array();
    lean_object *readable = lean_mk_empty_array();
    lean_object *writable = lean_mk_empty_array();
    for (int i = 0; i < n; i++) {
        uint32_t b = bit(&e[i]);
        m |= b;
        if (b == 4) fds = lean_array_push(fds, lean_box_uint32((uint32_t)e[i].ident));
        if (b == 16) pids = lean_array_push(pids, lean_box_uint32((uint32_t)e[i].ident));
        if (b == 64) readable = lean_array_push(readable, lean_box_uint32((uint32_t)e[i].ident));
        if (b == 128) writable = lean_array_push(writable, lean_box_uint32((uint32_t)e[i].ident));
    }
    return lean_io_result_mk_ok(
        pair(lean_box_uint32(m), pair(fds, pair(pids, pair(readable, writable)))));
}

/* `watchExit`. A kqueue holds one watch of a pid, and an EV_ADD of a pid it holds
 * changes that watch without looking the pid up again: for a process that has
 * exited, its exit unread, it says 0 (macOS 27.2). So a pid whose watch `kq` holds
 * is first watched on a kqueue of the call's own, whose answer is a new watch's.
 *
 * EV_ENABLE is the question: ENOENT when `kq` holds no watch of the pid. It
 * changes a held watch as the EV_ADD does, so it names NOTE_EXIT too; no watch
 * made here is disabled or has other flags or a udata.
 *
 * The last EV_ADD runs for a held watch too: another thread may have read the
 * exit meanwhile, and then no watch is left to answer for.
 *
 * Not caught: a pid that a new process took while the old exit is unread, which
 * the question finds live (the doc comment's known defect). */
static int exit_watch_again(int kq, uint32_t pid) {
    if (!one_process(pid)) return EINVAL;
    if (change(kq, pid, EVFILT_PROC, EV_ENABLE, NOTE_EXIT, NULL) != 0) {
        if (errno != ENOENT) return errno;
    } else {
        int own = new_kqueue();
        if (own < 0) return errno;
        int e = exit_watch(own, pid);
        close(own);
        if (e != 0) return e;
    }
    return exit_watch(kq, pid);
}

LEAN_EXPORT lean_obj_res lean_posix_watch_exit(uint32_t kq, uint32_t pid) {
    uint32_t r = (uint32_t)exit_watch_again((int)kq, pid);
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

/* `unwatchExitRaw`: 0 or the errno. */
LEAN_EXPORT lean_obj_res lean_posix_unwatch_exit(uint32_t kq, uint32_t pid) {
    uint32_t r = change((int)kq, pid, EVFILT_PROC, EV_DELETE, 0, NULL) != 0 ? (uint32_t)errno : 0;
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

LEAN_EXPORT lean_obj_res lean_posix_await_exits(uint32_t kq, uint32_t n) {
    struct kevent e[64];
    uint32_t left = n, r = 0;
    while (left > 0) {
        /* Room for no more than are still awaited: what is read is gone from `kq`. */
        int got = kevent((int)kq, NULL, 0, e, left < 64 ? (int)left : 64, NULL);
        if (got < 0) {
            if (errno == EINTR) continue;
            r = (uint32_t)errno;
            break;
        }
        left = (uint32_t)got >= left ? 0 : left - (uint32_t)got;
    }
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

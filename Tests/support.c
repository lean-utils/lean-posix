/*
 * The externs of `Tests/Main.lean` on signal actions and masks, on a
 * descriptor's flags, the lowest free descriptor, a stale `errno`, a child's
 * stop, a traced stop, a process's pid version, a text held from libc's
 * `strerror` and the run's watchdog: `struct sigaction`, `sigset_t` and every
 * constant come from the SDK's headers, but `c/uniqid.h`'s; each one's doc
 * comment there is its contract. Linked into `tests` only.
 */
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <lean/lean.h>

#include "../c/uniqid.h"

LEAN_EXPORT lean_obj_res lean_posix_test_pid_version_layout(uint32_t pid) {
    struct lean_posix_uniqidentifierinfo info;
    audit_token_t t;
    mach_msg_type_number_t n = TASK_AUDIT_TOKEN_COUNT;
    mach_port_name_t port = MACH_PORT_NULL;
    uint32_t r = 0;
    int got = proc_pidinfo((int)pid, LEAN_POSIX_PIDUNIQIDENTIFIERINFO, 0, &info, (int)sizeof info);
    if (got != (int)sizeof info) r = 1;
    else if (task_name_for_pid(mach_task_self(), (int)pid, &port) != KERN_SUCCESS ||
             task_info(port, TASK_AUDIT_TOKEN, (task_info_t)&t, &n) != KERN_SUCCESS || n != TASK_AUDIT_TOKEN_COUNT)
        r = 2;
    else if (t.val[LEAN_POSIX_TOKEN_PID] != pid) r = 3;
    else if (t.val[LEAN_POSIX_TOKEN_PIDVERSION] != (uint32_t)info.p_idversion) r = 4;
    if (MACH_PORT_VALID(port)) mach_port_deallocate(mach_task_self(), port);
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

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

LEAN_EXPORT lean_obj_res lean_posix_test_ignore_signal(uint32_t sig) {
    return lean_io_result_mk_ok(lean_box(signal((int)sig, SIG_IGN) == SIG_ERR));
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

LEAN_EXPORT lean_obj_res lean_posix_test_wait_stopped(uint32_t pid) {
    siginfo_t info;
    int r;
    do {
        memset(&info, 0, sizeof info);
        r = waitid(P_PID, (id_t)pid, &info, WSTOPPED | WEXITED | WNOWAIT);
    } while (r < 0 && errno == EINTR);
    uint32_t e = r < 0 ? (uint32_t)errno : info.si_code == CLD_STOPPED ? 0u : (uint32_t)EINVAL;
    return lean_io_result_mk_ok(lean_box_uint32(e));
}

LEAN_EXPORT lean_obj_res lean_posix_test_trace_stop(void) {
    uint32_t e = ptrace(PT_TRACE_ME, 0, NULL, 0) != 0 || raise(SIGSTOP) != 0 ? (uint32_t)errno : 0;
    return lean_io_result_mk_ok(lean_box_uint32(e));
}

lean_obj_res lean_posix_process_start_raw(uint32_t pid);

/* `processStart`'s C, called with `errno` left at `stale` by an earlier call,
 * with nothing between that could change it. */
LEAN_EXPORT lean_obj_res lean_posix_test_process_start_after(uint32_t pid, uint32_t stale) {
    errno = (int)stale;
    return lean_posix_process_start_raw(pid);
}

/* The section the watchdog names: a copy that is never freed, as the watchdog
 * may be reading it; one per section of a run. */
static _Atomic(const char *) watchdog_in = "(none yet)";
static unsigned watchdog_seconds;

LEAN_EXPORT lean_obj_res lean_posix_test_watchdog_section(b_lean_obj_arg name) {
    const char *copy = strdup(lean_string_cstr(name));
    atomic_store(&watchdog_in, copy != NULL ? copy : "(no memory for its name)");
    return lean_io_result_mk_ok(lean_box(0));
}

/* The line, in a thread of its own: a write to a stderr whose reader stopped
 * reading may never return. */
static void *watchdog_report(void *unused) {
    (void)unused;
    char line[256];
    int n = snprintf(line, sizeof line, "FAIL watchdog: the run passed its deadline of %u s in section %s\n",
                     watchdog_seconds, atomic_load(&watchdog_in));
    if (n >= (int)sizeof line) {
        n = (int)sizeof line - 1;
        line[n - 1] = '\n';
    }
    if (n > 0) {
        ssize_t written = write(STDERR_FILENO, line, (size_t)n);
        (void)written;
    }
    _exit(255);
}

/* Sleeps `seconds`; every signal is blocked in the watchdog's threads. */
static void watchdog_sleep(unsigned seconds) {
    struct timespec left = {.tv_sec = (time_t)seconds, .tv_nsec = 0};
    while (nanosleep(&left, &left) != 0 && errno == EINTR) {}
}

/* A thread of its own, outside Lean's runtime: it runs whatever Lean's threads
 * are blocked in. It ends the process once the line is written, or after one
 * second without that (also when no thread could be made to write it). */
static void *watchdog(void *unused) {
    (void)unused;
    watchdog_sleep(watchdog_seconds);
    pthread_t report;
    if (pthread_create(&report, NULL, watchdog_report, NULL) == 0) watchdog_sleep(1);
    _exit(255);
}

/* Started with every signal blocked, which the thread inherits: none sent to the
 * process is given to it. */
LEAN_EXPORT lean_obj_res lean_posix_test_watchdog_start(uint32_t seconds) {
    watchdog_seconds = seconds;
    sigset_t all, before;
    sigfillset(&all);
    int e = pthread_sigmask(SIG_SETMASK, &all, &before);
    if (e != 0) return lean_io_result_mk_ok(lean_box_uint32((uint32_t)e));
    pthread_t thread;
    e = pthread_create(&thread, NULL, watchdog, NULL);
    if (e == 0) e = pthread_detach(thread);
    int restored = pthread_sigmask(SIG_SETMASK, &before, NULL);
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)(e != 0 ? e : restored)));
}

/* The pointer `strerror` last gave `lean_posix_test_strerror_hold`: for a
 * number libc does not know, into its one static buffer. */
static const char *held_text;

/* Calls libc's `strerror`, as another user of it in this process would, and keeps
 * the pointer. */
LEAN_EXPORT lean_obj_res lean_posix_test_strerror_hold(uint32_t e) {
    held_text = strerror((int)e);
    return lean_io_result_mk_ok(lean_box(0));
}

/* What the kept pointer says now; "" with none kept. */
LEAN_EXPORT lean_obj_res lean_posix_test_strerror_held(void) {
    return lean_io_result_mk_ok(lean_mk_string(held_text != NULL ? held_text : ""));
}

/* The room a byte array was allocated with. */
LEAN_EXPORT size_t lean_posix_test_capacity(b_lean_obj_arg bytes) { return lean_sarray_capacity(bytes); }

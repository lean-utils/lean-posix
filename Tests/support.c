/*
 * The externs of `Tests/Main.lean` on signal actions and masks, on a
 * descriptor's flags, the lowest free descriptor, a stale `errno`, a child's
 * stop, a traced stop, a process's pid version, a text held from libc's
 * `strerror`, and the run's watchdog and supervisor: `struct sigaction`,
 * `sigset_t` and every constant come from the SDK's headers, but
 * `c/uniqid.h`'s; each one's doc comment there is its contract. Linked into
 * `tests` only.
 */
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <mach/mach.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/filio.h>
#include <sys/ioctl.h>
#include <sys/ptrace.h>
#include <sys/stat.h>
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

/* A detached thread running `run`, started with every signal blocked, which it
 * inherits: none sent to the process is given to it. 0 or the error number. */
static int detached(void *(*run)(void *)) {
    sigset_t all, before;
    sigfillset(&all);
    int e = pthread_sigmask(SIG_SETMASK, &all, &before);
    if (e != 0) return e;
    pthread_t thread;
    e = pthread_create(&thread, NULL, run, NULL);
    if (e == 0) e = pthread_detach(thread);
    int restored = pthread_sigmask(SIG_SETMASK, &before, NULL);
    return e != 0 ? e : restored;
}

LEAN_EXPORT lean_obj_res lean_posix_test_watchdog_start(uint32_t seconds) {
    watchdog_seconds = seconds;
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)detached(watchdog)));
}

/* The supervisor (`superviseRaw` in `Tests/Main.lean`, which states its
 * contract) and what the process it starts runs first. */

/* The descriptor on which a supervised process holds the read end of a pipe
 * whose only write end is its supervisor's. */
#define SUPERVISOR_FD 3

/* The supervisor's own descriptors are put here or above, clear of those its
 * child is given. */
#define SUPERVISOR_OWN_FD 10

/* How long the supervisor, once its child ended, waits with no byte accepted by
 * its caller's stdout or stderr before it exits and leaves the rest unwritten.
 * The caller, which may have stopped reading, is the external producer; one
 * that goes on taking bytes is waited for. */
#define RELAY_STALL_MS 1000 /* delay: external deadline: the caller reading the supervisor's output */

extern char **environ;

/* The bytes the caller's descriptors accepted, of both streams. */
static _Atomic uint64_t relay_accepted;

/* The supervisor's own line, empty for none: written into `verdict_text` and
 * published with release by the main thread before it closes the "ended" pipe,
 * taken with acquire by a relay after its drain. */
static char verdict_text[128];
static _Atomic(const char *) supervisor_verdict = "";

struct relay {
    int from, to, ended, done;
    int last; /* whether it writes the verdict after its drain */
};

/* All of `buf` to `to`, in pieces of at most PIPE_BUF, the bytes accepted
 * counted; 0 when `to` takes no more. */
static int relay_write(int to, const char *buf, size_t n) {
    while (n > 0) {
        ssize_t w = write(to, buf, n < PIPE_BUF ? n : PIPE_BUF);
        if (w >= 0) {
            buf += w;
            n -= (size_t)w;
            atomic_fetch_add(&relay_accepted, (uint64_t)w);
        } else if (errno == EAGAIN) {
            /* A caller's descriptor that is non-blocking. */
            struct pollfd p = {.fd = to, .events = POLLOUT};
            if (poll(&p, 1, -1) < 0 && errno != EINTR) return 0;
        } else if (errno != EINTR) {
            return 0;
        }
    }
    return 1;
}

/* One pipe of the child's, copied until `ended` closes; then what it holds when
 * the relay sees that and no more, as a process the child left may go on
 * writing; then the verdict when `last`, and a byte to `done`. A pipe whose bytes
 * the caller takes no more of is closed, so that its writers get EPIPE: at once
 * while the child runs, with the supervisor's end after it. */
static void *relay(void *arg) {
    struct relay *r = arg;
    char buf[4096];
    struct pollfd p[2] = {{.fd = r->from, .events = POLLIN}, {.fd = r->ended, .events = POLLIN}};
    for (;;) {
        if (poll(p, 2, -1) < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (p[1].revents != 0) break;
        if (p[0].revents == 0) continue;
        ssize_t n = read(p[0].fd, buf, sizeof buf);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0 || !relay_write(r->to, buf, (size_t)n)) {
            close(p[0].fd);
            p[0].fd = -1; /* poll passes a negative descriptor by */
        }
    }
    int left = 0;
    if (p[0].fd >= 0 && ioctl(p[0].fd, FIONREAD, &left) != 0) left = 0;
    while (left > 0) {
        ssize_t n = read(p[0].fd, buf, (size_t)left < sizeof buf ? (size_t)left : sizeof buf);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0 || !relay_write(r->to, buf, (size_t)n)) break;
        left -= (int)n;
    }
    if (r->last) {
        const char *verdict = atomic_load_explicit(&supervisor_verdict, memory_order_acquire);
        relay_write(r->to, verdict, strlen(verdict));
    }
    ssize_t told = write(r->done, "", 1);
    (void)told;
    return NULL;
}

/* Whether the caller's stdout takes what its stderr would, as after `2>&1`: one
 * device and inode, and stdout open for writing. macOS gives every internet
 * socket inode 0, so none counts. */
static int streams_merged(void) {
    struct stat out, err;
    return fstat(STDOUT_FILENO, &out) == 0 && fstat(STDERR_FILENO, &err) == 0 && out.st_dev == err.st_dev &&
           out.st_ino == err.st_ino && out.st_ino != 0 && (fcntl(STDOUT_FILENO, F_GETFL) & O_ACCMODE) != O_RDONLY;
}

/* A pipe, both ends at SUPERVISOR_OWN_FD or above and close-on-exec: 0 or the
 * errno. */
static int own_pipe(int fd[2]) {
    int low[2];
    if (pipe(low) != 0) return errno;
    int e = 0;
    for (int i = 0; i < 2; i++) {
        fd[i] = fcntl(low[i], F_DUPFD_CLOEXEC, SUPERVISOR_OWN_FD);
        if (fd[i] < 0) e = errno;
    }
    /* After both copies, so that a copy takes neither number. */
    close(low[0]);
    close(low[1]);
    return e;
}

/* `path child mode`, with the caller's 0 when it is open, `out` as 1, `err` as
 * 2, `watch` as SUPERVISOR_FD and no other descriptor, in this process's group:
 * 0 or the errno. */
static int spawn_supervised(pid_t *pid, const char *path, const char *mode, int out, int err, int watch) {
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    int e = posix_spawn_file_actions_init(&actions);
    if (e != 0) return e;
    e = posix_spawnattr_init(&attr);
    if (e != 0) {
        posix_spawn_file_actions_destroy(&actions);
        return e;
    }
    e = posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (e == 0 && fcntl(STDIN_FILENO, F_GETFD) >= 0)
        e = posix_spawn_file_actions_addinherit_np(&actions, STDIN_FILENO);
    if (e == 0) e = posix_spawn_file_actions_adddup2(&actions, out, STDOUT_FILENO);
    if (e == 0) e = posix_spawn_file_actions_adddup2(&actions, err, STDERR_FILENO);
    if (e == 0) e = posix_spawn_file_actions_adddup2(&actions, watch, SUPERVISOR_FD);
    char *argv[] = {(char *)path, (char *)"child", (char *)mode, NULL};
    if (e == 0) e = posix_spawn(pid, path, &actions, &attr, argv, environ);
    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&actions);
    return e;
}

/* Returns only with the errno of a supervisor that did not start; otherwise it
 * ends the process. The main thread writes nothing: it waits for the child, then
 * for the relays, so a caller that stops reading holds neither wait. */
LEAN_EXPORT lean_obj_res lean_posix_test_supervise(b_lean_obj_arg path, b_lean_obj_arg mode) {
    int out[2], err[2], watch[2], ended[2], done[2];
    /* Merged streams take one pipe, which keeps the order between them and puts
     * no part of one inside a write of the other. */
    int merged = streams_merged();
    int streams = merged ? 1 : 2;
    int e = own_pipe(out);
    if (e == 0 && !merged) e = own_pipe(err);
    if (e == 0) e = own_pipe(watch);
    if (e == 0) e = own_pipe(ended);
    if (e == 0) e = own_pipe(done);
    /* An ignored SIGCHLD, as a caller may leave it, would reap the child unseen. */
    if (e == 0 && signal(SIGCHLD, SIG_DFL) == SIG_ERR) e = errno;
    pid_t pid = 0;
    if (e == 0)
        e = spawn_supervised(&pid, lean_string_cstr(path), lean_string_cstr(mode), out[1], merged ? out[1] : err[1],
                             watch[0]);
    if (e != 0) return lean_io_result_mk_ok(lean_box_uint32((uint32_t)e));
    close(out[1]);
    if (!merged) close(err[1]);
    close(watch[0]);
    /* After the spawn, which gives the child the action as it was: a stream the
     * caller closed gives its relay an error and does not end this process. From
     * here a failure ends this process, and with it the child (`watch`). */
    if (signal(SIGPIPE, SIG_IGN) == SIG_ERR) _exit(255);
    static struct relay relays[2];
    relays[0] = (struct relay){
        .from = out[0], .to = STDOUT_FILENO, .ended = ended[0], .done = done[1], .last = merged};
    if (!merged)
        relays[1] =
            (struct relay){.from = err[0], .to = STDERR_FILENO, .ended = ended[0], .done = done[1], .last = 1};
    for (int i = 0; i < streams; i++) {
        pthread_t thread;
        if (pthread_create(&thread, NULL, relay, &relays[i]) != 0) _exit(255);
    }
    int status = 0;
    pid_t got;
    do got = waitpid(pid, &status, WUNTRACED);
    while (got < 0 && errno == EINTR);
    int code = 255;
    if (got != pid) {
        snprintf(verdict_text, sizeof verdict_text, "FAIL supervisor: waitpid failed with errno %d\n", errno);
    } else if (WIFSTOPPED(status)) {
        snprintf(verdict_text, sizeof verdict_text, "FAIL supervisor: the run was stopped by signal %d\n",
                 WSTOPSIG(status));
        /* The one child, not yet reaped, so the pid is still its own. */
        kill(pid, SIGKILL);
        do got = waitpid(pid, &status, 0);
        while (got < 0 && errno == EINTR);
    } else if (WIFSIGNALED(status)) {
        snprintf(verdict_text, sizeof verdict_text, "FAIL supervisor: the run was ended by signal %d\n",
                 WTERMSIG(status));
    } else {
        code = WEXITSTATUS(status);
    }
    atomic_store_explicit(&supervisor_verdict, verdict_text, memory_order_release);
    close(ended[1]);
    uint64_t accepted = atomic_load(&relay_accepted);
    for (int finished = 0; finished < streams;) {
        struct pollfd p = {.fd = done[0], .events = POLLIN};
        int n = poll(&p, 1, RELAY_STALL_MS);
        if (n > 0) {
            char c;
            if (read(done[0], &c, 1) == 1) finished++;
        } else if (n == 0) {
            uint64_t now = atomic_load(&relay_accepted);
            if (now == accepted) break;
            accepted = now;
        } else if (errno != EINTR) {
            break;
        }
    }
    _exit(code);
}

/* Reads the supervisor's pipe, on which nothing is ever written: its end is the
 * supervisor's. It writes nothing: a write could block, and keep the run alive. */
static void *supervisor_gone(void *unused) {
    (void)unused;
    char c;
    ssize_t n;
    do n = read(SUPERVISOR_FD, &c, 1);
    while (n > 0 || (n < 0 && errno == EINTR));
    _exit(255);
}

/* The descriptor is made close-on-exec first, so that no program this one
 * starts holds it. */
LEAN_EXPORT lean_obj_res lean_posix_test_supervised(void) {
    if (fcntl(SUPERVISOR_FD, F_SETFD, FD_CLOEXEC) != 0)
        return lean_io_result_mk_ok(lean_box_uint32((uint32_t)errno));
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)detached(supervisor_gone)));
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

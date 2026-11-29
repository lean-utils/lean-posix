/*
 * The bindings of Posix/Spawn.lean, whose doc comments are the contract:
 * every constant and wait-status macro comes from the SDK's headers.
 */
#include <Availability.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include <lean/lean.h>

#include "cstr.h"

/* The errnos Posix/Spawn.lean writes as numbers. */
_Static_assert(ECHILD == 10, "ECHILD is 10");
_Static_assert(EINVAL == 22, "EINVAL is 22");
_Static_assert(EMFILE == 24, "EMFILE is 24");

/* Held by every `pipe` and spawn of this file while a descriptor it makes is not
   yet close-on-exec (macOS has no `pipe2`) and over every `posix_spawn`, so that
   no spawn here gives its child such a descriptor; also while the descriptors of
   a spawn's pipes and kqueue are moved above 2. Never over a wait for a helper or
   a child (docs/decisions/0019-spawn-lock-scope.md). What a spawn opens before it
   takes the lock is close-on-exec from the call that makes it. */
static pthread_mutex_t spawn_lock = PTHREAD_MUTEX_INITIALIZER;

/* A pipe in `p`, both ends close-on-exec: 0, or -1 with errno and no end left
   open. */
static int pipe_cloexec(int p[2]) {
    if (pipe(p) != 0) return -1;
    if (fcntl(p[0], F_SETFD, FD_CLOEXEC) == 0 && fcntl(p[1], F_SETFD, FD_CLOEXEC) == 0) return 0;
    int e = errno;
    close(p[0]);
    close(p[1]);
    errno = e;
    return -1;
}

/* `fd`'s file at a descriptor of 3 or above, close-on-exec, `fd` closed; or
   -1 with errno. */
static int above2(int fd) {
    if (fd > 2) return fd;
    int d = fcntl(fd, F_DUPFD_CLOEXEC, 3);
    int e = errno;
    close(fd);
    errno = e;
    return d;
}

/* A pipe in `p`, both ends close-on-exec and above 2: so that no stream of a
   child's overwrites the end it inherits, so that a 0, 1 or 2 the parent has
   closed, whose number either end may have taken, stays closed, and so that
   `trySpawn` takes either end of `Posix.pipe`'s as a stream. 0, or -1 with errno
   and no end left open. */
static int pipe_above2(int p[2]) {
    if (pipe_cloexec(p) != 0) return -1;
    p[0] = above2(p[0]);
    if (p[0] >= 0) {
        p[1] = above2(p[1]);
        if (p[1] >= 0) return 0;
        int e = errno;
        close(p[0]);
        errno = e;
        return -1;
    }
    int e = errno;
    close(p[1]);
    errno = e;
    return -1;
}

/* Both ends close-on-exec and above 2, the read end in the low 32 bits; or the
   high bit or-ed with the errno. */
LEAN_EXPORT lean_obj_res lean_posix_pipe_raw(void) {
    int p[2];
    uint64_t r;
    pthread_mutex_lock(&spawn_lock);
    if (pipe_above2(p) != 0) {
        r = (1ULL << 63) | (uint32_t)errno;
    } else {
        r = (uint64_t)(uint32_t)p[0] | ((uint64_t)(uint32_t)p[1] << 32);
    }
    pthread_mutex_unlock(&spawn_lock);
    return lean_io_result_mk_ok(lean_box_uint64(r));
}

/* Whether `pid` names one process to wait for: a positive `pid_t`. To
   `waitpid(2)` 0 and a negative one mean any child, of a group or of all. */
static int one_process(uint32_t pid) {
    return pid > 0 && pid <= INT32_MAX;
}

/* The raw status of the child's end: a stop or continue report (low 7 bits
   _WSTOPPED) is passed by and the wait goes on. */
LEAN_EXPORT lean_obj_res lean_posix_wait_status(uint32_t pid) {
    if (!one_process(pid)) return lean_io_result_mk_error(lean_decode_io_error(EINVAL, NULL));
    int s = 0, r;
    do r = waitpid((pid_t)pid, &s, 0);
    while ((r < 0 && errno == EINTR) || (r >= 0 && (WIFSTOPPED(s) || WIFCONTINUED(s))));
    if (r < 0) return lean_io_result_mk_error(lean_decode_io_error(errno, NULL));
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)s));
}

/* Whether the child `pid` has ended, left unreaped, into `*ended`; with
   `options` 0 it waits for a report, with WNOHANG it only looks: 0 or the errno.
   A report that is no end is a stop's, which macOS gives a WEXITED wait too while
   nothing has taken it. */
static int look_ended(pid_t pid, int options, int *ended) {
    siginfo_t info;
    int r;
    do {
        memset(&info, 0, sizeof info);
        r = waitid(P_PID, (id_t)pid, &info, WEXITED | WNOWAIT | options);
    } while (r < 0 && errno == EINTR);
    if (r < 0) return errno;
    *ended = info.si_pid == pid &&
             (info.si_code == CLD_EXITED || info.si_code == CLD_KILLED || info.si_code == CLD_DUMPED);
    return 0;
}

/* Whether the kernel reaps this process's children itself, as `sigaction` says
   with SA_NOCLDWAIT: set when the process itself sets SIGCHLD to SIG_IGN or
   SA_NOCLDWAIT. An ignore inherited across exec has no such flag, and its children
   stay to be waited for. */
static int kernel_reaps(void) {
    struct sigaction a;
    return sigaction(SIGCHLD, NULL, &a) == 0 && (a.sa_flags & SA_NOCLDWAIT);
}

/* A blocking `waitid` alone cannot wait past an untaken stop report: with WNOWAIT
   it returns it again at once, and taking it would change what others see. So the
   wait for a running child is a kqueue's, for its exit. */
static int wait_unreaped(pid_t pid) {
    int kq = -1, ended = 0, e;
    for (;;) {
        e = look_ended(pid, WNOHANG, &ended);
        if (e != 0 || ended) break;
        if (kq < 0) {
            kq = kqueue();
            if (kq < 0 || fcntl(kq, F_SETFD, FD_CLOEXEC) != 0) {
                e = errno;
                break;
            }
        }
        struct kevent change, event;
        EV_SET(&change, (uintptr_t)pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
        if (kevent(kq, &change, 1, NULL, 0, NULL) == 0) {
            int n;
            do n = kevent(kq, NULL, 0, &event, 1, NULL);
            while (n < 0 && errno == EINTR);
            if (n < 0) {
                e = errno;
                break;
            }
        } else if (errno == EINTR) {
            continue;
        } else if (errno != ESRCH) {
            e = errno;
            break;
        }
        /* The child is exiting (the event, or ESRCH). One the kernel reaps itself
           is not to be waited for with `waitid`: XNU wakes a `waitid` blocked on it
           only once this process has no child left (`reap_child_locked`). */
        if (kernel_reaps()) {
            e = ECHILD;
            break;
        }
        /* XNU says the exit before the child is a zombie `waitid` finds, so this
           look waits for that. */
        e = look_ended(pid, 0, &ended);
        if (e != 0 || ended) break;
    }
    if (kq >= 0) close(kq);
    return e;
}

/* `Except UInt32 Unit`. */
LEAN_EXPORT lean_obj_res lean_posix_wait_unreaped(uint32_t pid) {
    int e = one_process(pid) ? wait_unreaped((pid_t)pid) : EINVAL;
    lean_object *r = lean_alloc_ctor(e == 0 ? 1 : 0, 1, 0);
    lean_ctor_set(r, 0, e == 0 ? lean_box(0) : lean_box_uint32((uint32_t)e));
    return lean_io_result_mk_ok(r);
}

LEAN_EXPORT lean_obj_res lean_posix_write_all(uint32_t fd, b_lean_obj_arg bytes) {
    size_t n = lean_sarray_size(bytes), got = 0;
    uint32_t e = 0;
    while (got < n) {
        /* macOS refuses a longer write with EINVAL. */
        size_t most = n - got > INT_MAX ? INT_MAX : n - got;
        ssize_t r = write((int)fd, lean_sarray_cptr(bytes) + got, most);
        if (r > 0) got += (size_t)r;
        else if (r < 0 && errno == EINTR) continue;
        else {
            e = r < 0 ? (uint32_t)errno : EIO;
            break;
        }
    }
    return lean_io_result_mk_ok(lean_box_uint32(e));
}

/* The stages of a failed spawn, as `SpawnFailure.ofStage` decodes them. The
   ctty helper (helper/ctty.c) reports 0, 3, 6 (its wait to go on), 7 and 9
   (the identity record) with the same numbers. */
enum {
    STAGE_EXEC = 0,
    STAGE_DEVNULL = 1,
    STAGE_DUP2 = 2,
    STAGE_PIPE = 4,
    STAGE_RESULT = 6,
    STAGE_HELPER = 8,
    STAGE_CHDIR = 10
};

/* The child's working directory, by a descriptor of it: the POSIX.1-2024 name
   where the deployment target has it (macOS 26), the _np one, which macOS 26
   deprecates, below. The SDK's availability attributes, every warning an
   error, refuse a target that has neither (below macOS 10.15). */
static int add_fchdir(posix_spawn_file_actions_t *fa, int fd) {
#if __MAC_OS_X_VERSION_MIN_REQUIRED >= 260000
    return posix_spawn_file_actions_addfchdir(fa, fd);
#else
    return posix_spawn_file_actions_addfchdir_np(fa, fd);
#endif
}

/* The ctty helper's protocol, version 5, which helper/ctty.c speaks too: its
   first argument is the marker, and the first 8 bytes it writes to the result
   pipe are the greeting. A helper of another version refuses the marker and
   writes no greeting. `lake test` spawns through the helper, so a mismatch
   between the two copies fails it. */
#define CTTY_MARKER "--lean-posix-ctty-v5"
#define CTTY_GREETING "lpctty5\n"

static uint64_t failed(int stage, int err) {
    return (1ULL << 63) | ((uint64_t)(stage & 0xff) << 32) | (uint32_t)err;
}

/* Reads up to `n` bytes into `buf`, past EINTR and short reads, until the
   pipe's end: the number read, and in `*err` the errno of a read that failed
   (0 at the end). */
static size_t read_upto(int fd, void *buf, size_t n, int *err) {
    size_t got = 0;
    *err = 0;
    while (got < n) {
        ssize_t r = read(fd, (char *)buf + got, n - got);
        if (r > 0) got += (size_t)r;
        else if (r < 0 && errno == EINTR) continue;
        else {
            if (r < 0) *err = errno;
            break;
        }
    }
    return got;
}

/* Kills the helper `pid`, unless it has exited already, and reaps it. */
static void kill_and_reap(pid_t pid) {
    int s;
    kill(pid, SIGKILL);
    while (waitpid(pid, &s, 0) < 0 && errno == EINTR) {}
}

/* Watches the exec and the exit of the child `pid` on `kq`: 0, ESRCH when it
   has exited already, or the errno. */
static int watch_exec(int kq, pid_t pid) {
    struct kevent c, r;
    int got;
    EV_SET(&c, (uintptr_t)pid, EVFILT_PROC, EV_ADD | EV_RECEIPT, NOTE_EXEC | NOTE_EXIT, 0, NULL);
    do got = kevent(kq, &c, 1, &r, 1, NULL);
    while (got < 0 && errno == EINTR);
    if (got < 0) return errno;
    if (got != 1 || !(r.flags & EV_ERROR)) return EIO;
    return (int)r.data;
}

/* A kqueue for `await_exec`, close-on-exec and above 2, so that another thread
   that puts a stream back on a closed 0, 1 or 2 during the wait does not replace
   it (one that does so before the move still can); or -1 with the errno in
   `*err`. Under `spawn_lock`. */
static int exec_queue(int *err) {
    int kq = kqueue();
    if (kq >= 0) kq = above2(kq);
    if (kq >= 0 && fcntl(kq, F_SETFD, FD_CLOEXEC) != 0) {
        int e = errno;
        close(kq);
        errno = e;
        kq = -1;
    }
    *err = kq < 0 ? errno : 0;
    return kq;
}

/* What became of the helper `pid`, which has greeted on `result` and waits for a
   byte on `go`: the pid once the kernel says it executed the program, or the
   failure, the helper then killed and reaped. The kernel's word alone says the
   exec happened (NOTE_EXEC, which XNU posts before the program runs, and so
   before its exit): the end of the result pipe says only that its write end was
   closed, by an exec or by a death. The watch is made before the helper is let
   go on, so no exec goes unseen. `go`'s read end is still open here, so the
   write raises no SIGPIPE. `kq` is `exec_queue`'s, closed here, or -1 with
   `kqerr` its errno. */
static uint64_t await_exec(pid_t pid, int result, int go, int kq, int kqerr) {
    if (kq < 0) {
        kill_and_reap(pid);
        return failed(STAGE_RESULT, kqerr);
    }
    int e = watch_exec(kq, pid), exec = 0;
    if (e == 0) {
        ssize_t w;
        do w = write(go, "", 1);
        while (w < 0 && errno == EINTR);
        if (w != 1) e = w < 0 ? errno : EIO;
    }
    if (e == 0) {
        struct kevent r;
        int got;
        do got = kevent(kq, NULL, 0, &r, 1, NULL);
        while (got < 0 && errno == EINTR);
        if (got != 1) e = got < 0 ? errno : EIO;
        else exec = (r.fflags & NOTE_EXEC) != 0;
    }
    close(kq);
    if (exec) return (uint64_t)(uint32_t)pid;
    /* The helper is gone (an exit without an exec, or before the watch), and ran
       no program; or the watch or the write failed, and it is ended here while it
       still waits for `go`, which the caller closes only after this; or the wait
       itself failed after the write, and the program may have started: its
       process, not any it made, is ended here. */
    kill_and_reap(pid);
    if (e != 0 && e != ESRCH) return failed(STAGE_RESULT, e);
    /* What the helper said before it ended, if anything: read without waiting,
       as a process another thread started may hold the write end. */
    int rec[2], rerr = 0;
    size_t got = 0;
    int fl = fcntl(result, F_GETFL);
    if (fl < 0 || fcntl(result, F_SETFL, fl | O_NONBLOCK) < 0) rerr = errno;
    else got = read_upto(result, rec, sizeof rec, &rerr);
    if (got == sizeof rec) return failed(rec[0], rec[1]);
    return failed(STAGE_RESULT, rerr && rerr != EAGAIN ? rerr : EIO);
}

/* Starts the helper at `helper`, given the child's descriptors and environment:
   it does setsid and TIOCSCTTY when asked, writes the identity record to
   `record` when it is not 0, and the execve along `c` once `g` lets it. 0 with
   its pid in `*pid`, or `posix_spawn`'s errno. */
static int start_ctty(pid_t *pid, const char *helper, posix_spawn_file_actions_t *fa, posix_spawnattr_t *at,
                      const int p[2], const int g[2], char **c, size_t nc, char **argv, size_t na, char **env,
                      int setsid_, int ctty, int record) {
    char wfd[16], gfd[16], rfd[16], count[24];
    snprintf(wfd, sizeof wfd, "%d", p[1]);
    snprintf(gfd, sizeof gfd, "%d", g[0]);
    snprintf(rfd, sizeof rfd, "%d", record);
    snprintf(count, sizeof count, "%zu", nc);
    char **v = malloc((8 + nc + na + 1) * sizeof(char *));
    if (!v) lean_internal_panic_out_of_memory();
    v[0] = (char *)helper;
    v[1] = CTTY_MARKER;
    v[2] = wfd;
    v[3] = gfd;
    v[4] = setsid_ ? "1" : "0";
    v[5] = ctty ? "1" : "0";
    v[6] = rfd;
    v[7] = count;
    for (size_t i = 0; i < nc; i++) v[8 + i] = c[i];
    for (size_t i = 0; i < na; i++) v[8 + nc + i] = argv[i];
    v[8 + nc + na] = NULL;
    int r = posix_spawn(pid, helper, fa, at, v, env);
    free(v);
    return r;
}

/* What became of the started helper `pid`: its greeting on `result` and then
   `await_exec`, whose `go`, `kq` and `kqerr` these are. It waits for the helper,
   so it runs without `spawn_lock`. */
static uint64_t await_ctty(pid_t pid, int result, int go, int kq, int kqerr) {
    char hello[8];
    int rerr;
    size_t got = read_upto(result, hello, sizeof hello, &rerr);
    if (!rerr && got == 8 && memcmp(hello, CTTY_GREETING, 8) == 0) return await_exec(pid, result, go, kq, kqerr);
    if (kq >= 0) close(kq);
    kill_and_reap(pid);
    return rerr ? failed(STAGE_RESULT, rerr) : failed(STAGE_HELPER, EPROTONOSUPPORT);
}

/* Whether a string of the array `a` holds a NUL byte. */
static int any_has_nul(b_lean_obj_arg a) {
    for (size_t i = 0; i < lean_array_size(a); i++)
        if (has_nul(lean_array_get_core(a, i))) return 1;
    return 0;
}

/* `spawnRaw` of Posix/Spawn.lean, with the ctty helper's path. With `only`,
   the child gets its 0, 1 and 2 and the descriptors of `keep`, no other
   (POSIX_SPAWN_CLOEXEC_DEFAULT, posix_spawn_file_actions_addinherit_np); the
   parent's own are left as they are, so no copy is made. With `hasCwd`, the
   child (or the helper, which executes the program there) starts in the
   directory `cwd`, which the parent opens first (O_SEARCH), so that a
   directory it cannot enter fails here, at STAGE_CHDIR with its own errno,
   rather than as the exec's along PATH. `spawn_lock` is taken once `cwd` and
   /dev/null are open, whose open may wait on a filesystem, not at all by a call
   refused by then, and let go before the wait for a helper. */
LEAN_EXPORT lean_obj_res lean_posix_spawn(b_lean_obj_arg paths, b_lean_obj_arg argv, b_lean_obj_arg envs,
                                          uint32_t in, uint32_t out, uint32_t err, uint8_t setsid_,
                                          uint8_t ctty, uint8_t only, b_lean_obj_arg keep,
                                          uint32_t record, b_lean_obj_arg helper, uint8_t hasCwd,
                                          b_lean_obj_arg cwd) {
    extern char **environ;
    size_t nc = lean_array_size(paths), na = lean_array_size(argv), ne = lean_array_size(envs), nv = 0;
    while (environ[nv]) nv++;
    char **c = malloc((nc + 1) * sizeof(char *));
    char **v = malloc((na + 1) * sizeof(char *));
    char **e = malloc((ne + nv + 1) * sizeof(char *));
    if (!c || !v || !e) lean_internal_panic_out_of_memory();
    for (size_t i = 0; i < nc; i++) c[i] = (char *)lean_string_cstr(lean_array_get_core(paths, i));
    c[nc] = NULL;
    for (size_t i = 0; i < na; i++) v[i] = (char *)lean_string_cstr(lean_array_get_core(argv, i));
    v[na] = NULL;
    /* env's NAME=value entries first; then the parent's, but for the names env
       holds, with or without a value. */
    size_t k = 0;
    for (size_t i = 0; i < ne; i++) {
        const char *x = lean_string_cstr(lean_array_get_core(envs, i));
        if (strchr(x, '=')) e[k++] = (char *)x;
    }
    for (size_t j = 0; j < nv; j++) {
        int keep = 1;
        for (size_t i = 0; i < ne && keep; i++) {
            const char *x = lean_string_cstr(lean_array_get_core(envs, i));
            const char *q = strchr(x, '=');
            size_t n = q ? (size_t)(q - x) : strlen(x);
            if (strncmp(environ[j], x, n) == 0 && environ[j][n] == '=') keep = 0;
        }
        if (keep) e[k++] = environ[j];
    }
    e[k] = NULL;

    int fds[3] = {(int)in, (int)out, (int)err};
    size_t nk = only ? lean_array_size(keep) : 0;
    int nul = -1, dir = -1, p[2] = {-1, -1}, g[2] = {-1, -1}, faInit = 0, piped = 0;
    posix_spawn_file_actions_t fa;
    uint64_t res = 0;
    /* A string the child would get cut at a NUL byte is refused before anything
       is made. `paths` come from `argv`'s first word and PATH, which holds none,
       and `helper` from the program's own path. */
    if (hasCwd && has_nul(cwd)) res = failed(STAGE_CHDIR, EINVAL);
    else if (any_has_nul(argv) || any_has_nul(envs)) res = failed(STAGE_EXEC, EINVAL);
    /* A source or a kept descriptor that is not open is refused before
       anything is made, so that no descriptor made here can take its number. */
    for (int i = 0; i < 3 && !res; i++) {
        /* -1 is `inherit`, -2 `devNull`; below them is a number of 2^31 or more,
           which is no descriptor. */
        if (fds[i] < -2) res = failed(STAGE_DUP2, EBADF);
        else if (fds[i] >= 0 && fcntl(fds[i], F_GETFD) < 0) res = failed(STAGE_DUP2, errno);
    }
    for (size_t i = 0; i < nk && !res; i++)
        if (fcntl((int)lean_unbox_uint32(lean_array_get_core(keep, i)), F_GETFD) < 0) res = failed(STAGE_DUP2, errno);
    if (!res && record != 0 && fcntl((int)record, F_GETFD) < 0) res = failed(STAGE_DUP2, errno);
    /* Through the helper: for a controlling terminal, or the identity record. */
    int helped = ctty || record != 0;
    if (!res && hasCwd) {
        /* Above 2, so that a 0, 1 or 2 the parent has closed stays closed in
           the child; close-on-exec, so that neither the helper nor the program
           keeps it. */
        dir = open(lean_string_cstr(cwd), O_SEARCH | O_CLOEXEC);
        if (dir >= 0) dir = above2(dir);
        if (dir < 0) res = failed(STAGE_CHDIR, errno);
    }
    if (!res && (fds[0] == -2 || fds[1] == -2 || fds[2] == -2)) {
        nul = open("/dev/null", O_RDWR | O_CLOEXEC);
        if (nul >= 0) nul = above2(nul);
        if (nul < 0) res = failed(STAGE_DEVNULL, errno);
    }
    /* A call refused already makes nothing more, so it waits for nobody. */
    int locked = !res;
    if (locked) pthread_mutex_lock(&spawn_lock);
    if (!res && helped) {
        if (pipe_above2(p) != 0) res = failed(STAGE_PIPE, errno);
        else if (pipe_above2(g) != 0) {
            res = failed(STAGE_PIPE, errno);
            close(p[0]);
            close(p[1]);
        } else piped = 1;
    }
    if (!res) {
        int r = posix_spawn_file_actions_init(&fa);
        if (r != 0) res = failed(STAGE_DUP2, r);
        else faInit = 1;
        /* First, before any action that could take the directory's number. */
        if (!res && dir >= 0) {
            r = add_fchdir(&fa, dir);
            if (r != 0) res = failed(STAGE_CHDIR, r);
        }
        for (int i = 0; i < 3 && !res; i++) {
            /* Every source is above 2 (trySpawn refuses 0, 1 and 2; /dev/null
               was moved), so no dup2 here overwrites a later one's source. */
            int src = fds[i] == -2 ? nul : fds[i];
            if (src == -1) continue;
            r = posix_spawn_file_actions_adddup2(&fa, src, i);
            if (r != 0) res = failed(STAGE_DUP2, r);
        }
        if (!res && helped) {
            /* The helper's ends of the result and go pipes, which it makes
               close-on-exec again. */
            r = posix_spawn_file_actions_addinherit_np(&fa, p[1]);
            if (r == 0) r = posix_spawn_file_actions_addinherit_np(&fa, g[0]);
            if (r != 0) res = failed(STAGE_DUP2, r);
        }
        if (!res && record != 0) {
            /* The record's descriptor, which the helper closes before its exec. */
            r = posix_spawn_file_actions_addinherit_np(&fa, (int)record);
            if (r != 0) res = failed(STAGE_DUP2, r);
        }
        /* Under POSIX_SPAWN_CLOEXEC_DEFAULT only what the actions name stays
           open: the 0, 1 and 2 the child inherits as they are, and `keep`,
           close-on-exec cleared in the child only. A 0, 1 or 2 the parent has
           closed, or whose descriptor is close-on-exec, is not named, so it is
           closed in the child: a close-on-exec one is no stream of the child's
           but something that took the number: a pipe end, or a kqueue, which
           posix_spawn refuses to inherit (EBADF). */
        for (int i = 0; i < 3 && only && !res; i++) {
            if (fds[i] != -1) continue;
            int fl = fcntl(i, F_GETFD);
            if (fl >= 0 && !(fl & FD_CLOEXEC)) {
                r = posix_spawn_file_actions_addinherit_np(&fa, i);
                if (r != 0) res = failed(STAGE_DUP2, r);
            }
        }
        for (size_t i = 0; i < nk && !res; i++) {
            r = posix_spawn_file_actions_addinherit_np(&fa, (int)lean_unbox_uint32(lean_array_get_core(keep, i)));
            if (r != 0) res = failed(STAGE_DUP2, r);
        }
    }
    posix_spawnattr_t at;
    int atInit = 0;
    if (!res) {
        /* The session is the helper's to make with ctty, after its fork. */
        short flags = (short)(POSIX_SPAWN_SETSIGDEF | (setsid_ && !ctty ? POSIX_SPAWN_SETSID : 0)
                              | (only ? POSIX_SPAWN_CLOEXEC_DEFAULT : 0));
        /* SIGPIPE, which Lean ignores, and SIGTSTP, which `termCtl
           .installHandlers` does, at their defaults in the child, as in a helper,
           which ignores SIGPIPE itself until its exec. No other action and not
           the mask: those are inherited. */
        sigset_t defaults;
        sigemptyset(&defaults);
        sigaddset(&defaults, SIGPIPE);
        sigaddset(&defaults, SIGTSTP);
        int r = posix_spawnattr_init(&at);
        if (r == 0) atInit = 1;
        if (r == 0) r = posix_spawnattr_setflags(&at, flags);
        if (r == 0) r = posix_spawnattr_setsigdefault(&at, &defaults);
        if (r != 0) res = failed(STAGE_EXEC, r);
    }
    pid_t child = 0;
    int kq = -1, kqerr = 0, started = 0;
    if (!res && helped) {
        int r = start_ctty(&child, lean_string_cstr(helper), &fa, &at, p, g, c, nc, v, na, e, setsid_ && ctty, ctty,
                           (int)record);
        if (r != 0) res = failed(STAGE_HELPER, r);
        else started = 1;
    } else if (!res) {
        int r;
        /* Each path in turn, as execvp tries them: one the kernel finds no file
           at is passed by, and when the name is looked up on PATH (it has no
           `/`, as `candidates` of Posix/Spawn.lean decides) so is one it gives
           ELOOP or ENAMETOOLONG; EACCES is said if some path gave it and none ran;
           any other errno ends the search. */
        int searched = na > 0 && !strchr(v[0], '/');
        int seen = 0, stop = 0, er = 0;
        pid_t pid = 0;
        for (size_t i = 0; i < nc && !res && !stop; i++) {
            r = posix_spawn(&pid, c[i], &fa, &at, v, e);
            if (r == 0) res = (uint64_t)(uint32_t)pid;
            else if (r == EACCES) seen = 1;
            else if (r != ENOENT && r != ENOTDIR && !(searched && (r == ELOOP || r == ENAMETOOLONG))) {
                er = r;
                stop = 1;
            }
        }
        if (!res) res = failed(STAGE_EXEC, stop ? er : seen ? EACCES : ENOENT);
    }
    /* The helper's alone: gone from here before another spawn can be made, and
       before the kqueue, which may need its place in the descriptor table. */
    if (piped) close(p[1]);
    if (started) kq = exec_queue(&kqerr);
    if (locked) pthread_mutex_unlock(&spawn_lock);
    if (started) res = await_ctty(child, p[0], g[1], kq, kqerr);
    if (piped) {
        close(p[0]);
        close(g[0]);
        close(g[1]);
    }
    if (atInit) posix_spawnattr_destroy(&at);
    if (faInit) posix_spawn_file_actions_destroy(&fa);
    if (nul >= 0) close(nul);
    if (dir >= 0) close(dir);
    free(c);
    free(v);
    free(e);
    return lean_io_result_mk_ok(lean_box_uint64(res));
}

/*
 * A library the tests insert (DYLD_INSERT_LIBRARIES) into some jobs of
 * `Tests/term_job.c` and into `tests drain-steal`. With
 * LEAN_POSIX_TEST_SIGNAL_IN_EXEC set to a signal's number, the first `execve`
 * (`execResume`'s with a hand-over) sends this process that signal, as another process
 * would, waits until it is pending on the calling thread, says so on stderr,
 * executes, and says so if that returns. When nothing sends it on to this
 * thread, it never gets here or never goes on: the signal is another thread's.
 * With LEAN_POSIX_TEST_HOLD_RESTORE set, the first `tcsetattr` to a canonical
 * mode says so on stderr and holds its thread for ever, a signal handler
 * stopped halfway. With LEAN_POSIX_TEST_SIGNAL_IN_RESTORE set to a signal's
 * number as the library is loaded, the first `tcsetattr` to a canonical mode says
 * so on stderr and raises that signal on its thread before it changes anything:
 * the signal arrives again before the mode is put back. With
 * LEAN_POSIX_TEST_REFUSE_RAW set to an errno, the next
 * `tcsetattr` to a non-canonical mode fails with it, changing nothing, and unsets
 * the variable; LEAN_POSIX_TEST_REFUSE_COOKED does the same to the next one to a
 * canonical mode, and that refusal is said on stderr. With LEAN_POSIX_TEST_SIGNAL_IN_LEAVE set to a signal's number
 * as the library is loaded, the first `write` to stdout that begins with CAN (what
 * leaves the full screen) is made, says so on stderr, and raises that signal on
 * its thread before it returns: the signal arrives again during the write. With
 * LEAN_POSIX_TEST_SHORT_WRITES set as the library is loaded, while the last
 * `tcsetattr` that went through set a non-canonical mode, every other `write` to
 * stdout fails with EINTR, writing nothing, from the first on, and the ones
 * between write one, two or three bytes in turn, but the second of those that
 * begins with CAN fails with EIO; the first call says so on stderr. With
 * LEAN_POSIX_TEST_LEAVE_IN_WRITE set to a signal's number as the library is
 * loaded, the first such `write` writes one byte, then raises that signal on its
 * thread, and the next `raise` of it does nothing, so its handler returns, as when
 * another thread has ignored the signal meanwhile. With
 * LEAN_POSIX_TEST_STOP_AT_WRITE set as the library is loaded, the first `write`
 * to stdout after each `tcsetattr` to a non-canonical mode that went through is
 * preceded by a SIGSTOP of its thread, each such write is said on stderr with its
 * number since that change, and more than eight before the next one end the
 * process with status 9; with
 * LEAN_POSIX_TEST_EINTR_AFTER_STOP set too, that first write fails with EINTR,
 * writing nothing. With
 * LEAN_POSIX_TEST_STEAL_READ set to a descriptor, the
 * first `read` of it is preceded by a read of one byte, as by a second reader
 * that came between the caller's look at the pipe and its `read`; a second
 * `read` of it, which could wait for ever for that byte, ends the process with
 * status 3. With LEAN_POSIX_TEST_EINTR_PREAD set (`tests pread-eintr`), the first
 * and the third `pread` fail with EINTR, reading nothing, each saying so on
 * stderr. In `tests size-hint`: with LEAN_POSIX_TEST_FSTAT_SIZE set to a number,
 * `fstat` of a regular file gives it as the size; with
 * LEAN_POSIX_TEST_PREAD_AT_MOST set to one, every `pread` asks for no more than
 * that; with LEAN_POSIX_TEST_PREAD_FAIL set to "CALL:ERRNO", the CALLth `pread`,
 * from 1, fails with that errno, reading nothing. Each says on stderr, once, that
 * it changed a call. With LEAN_POSIX_TEST_KILL_PID set to a pid (`tests kill-faults`),
 * LEAN_POSIX_TEST_KILL_FAULT says what meets a `killSession` of it:
 * "signal-eperm" refuses every signal of it by audit token with EPERM, as for a
 * process that is not the caller's, and "signal-eperm-once" and
 * "signal-esrch-once" the first with EPERM or ESRCH, as one that meets an exec,
 * and a lookup between that EPERM and the next signal ends this process with
 * status 6; "signal-eagain" says EAGAIN of every signal of it;
 * "lookup-refused" fails every `task_name_for_pid` of it, as macOS refuses
 * another user's, and so do the faults whose names go on from it:
 * "lookup-refused-version-short" gives its `proc_pidinfo` of flavor 17 one byte
 * less, "lookup-refused-version-altered" the next pid version in it, and
 * "lookup-refused-signal-eperm" and "lookup-refused-signal-eperm-once" are the
 * signal's faults too; a `proc_pidinfo` of flavor 17 of the pid with no such
 * fault ends this process with status 11, one with no `task_name_for_pid` of it
 * since the last watch with status 10, and one between a refused signal and its
 * second send with 6. A second send of a refused signal with another token ends
 * this process with status 12. Under "signal-eperm" and the "lookup-refused"
 * faults, stderr says "refused signal sent" at each refusal made here, "built
 * token signalled: R" at each signal of a "lookup-refused" fault passed to the
 * kernel, R what it returned, and "version read short" at a shortened read; "lookup-passing" gives it no port, which `task_info` meets as
 * a task passing, and "lookup-passing-once" the first two times, one
 * `killSession` lookup's both tries; "listed-twice" has `proc_listallpids` name
 * it a second time, and says "listed twice" on stderr when it did;
 * "listing-count" and "listing-fill" have every `proc_listallpids` without or
 * with a buffer give 0 with EPERM, their "-silent" forms 0 with errno left as it
 * was ("listing-fill-silent" leaving ENOTTY in it after each call without a
 * buffer), and "listing-later" those with a buffer give 0 with EPERM once a signal
 * of it was sent; "listing-full-once" has the first listing with a buffer say it
 * filled it, giving only zeros, and says on stderr whether the next one's buffer
 * is larger, and "listing-full" has every one say it filled its buffer, saying
 * on stderr whether that one is larger than the one before. Whatever the
 * fault, a `kill` of it that sends a signal ends this process with status 4, and
 * a wait of `killSession`'s (a `kevent` for 64 events with no end) while no
 * signal of it was sent, which would never return, with status 5. A watch of its
 * exit (a `kevent` of that one change) with no `task_name_for_pid` of it since
 * the one before, or a signal of it by token with no such watch since its last
 * lookup, ends it with status 10: the watch could then be of another process
 * than the one signalled, had the pid passed on between the calls. Only the
 * order of the calls is checked, not what they answered nor which token or
 * queue they used. With
 * LEAN_POSIX_TEST_GUARD_PIDS set (`tests refused-pids`), a `kill` of 0, -1 or
 * INT32_MIN ends this process with status 7 before it reaches the kernel, so a
 * library that does not refuse them signals nothing, and `kill(INT32_MAX, 0)`,
 * a pid no process has, answers 0: how the tests see that the guard is there.
 * With LEAN_POSIX_TEST_REFUSE_MALLOC set to a size (`tests exec-no-memory`),
 * the first `malloc` of exactly that many bytes fails with ENOMEM. With
 * LEAN_POSIX_TEST_SPAWN_AT_COPY set to a descriptor (`tests dup-spawn`), the
 * first `dup`, or `fcntl` that duplicates (F_DUPFD, F_DUPFD_CLOEXEC), of it is
 * followed, before it returns, by a child as another thread's spawn would start
 * one, and a line on stderr says whether that child has the descriptor and the
 * copy. With LEAN_POSIX_TEST_REFUSE_WATCH set to "read", "vnode" or "proc"
 * (`tests watch-refused`), a `kevent` of one change that adds a read watch of
 * descriptor 200, a vnode watch of descriptor 201 or a process watch, as
 * `watchSession`'s are there, fails with ENOMEM; set to "winch"
 * (`tests kq-setup-closed`), one that adds a watch of SIGWINCH. With
 * LEAN_POSIX_TEST_SAY_EINTR set (`tests next-event-signal`), a `kevent` of no
 * change that fails with EINTR says so on stderr. With
 * LEAN_POSIX_TEST_SHORT_PIDINFO set (`tests short-pidinfo`), a `proc_pidinfo` of
 * this process gives 0, a short result, and leaves `errno` as it was. The
 * LEAN_POSIX_TEST_KILL_FAULT "refused-pid-reused" refuses the pid's first signal
 * and its resend with EPERM, and from then on `sysctl` gives the pid a start one
 * second later, as of another process that took it. With
 * LEAN_POSIX_TEST_DIE_AT_EXEC set (given to the ctty helper by the spawn's
 * environment), the first `execve` does not happen: "kill" ends the process with
 * SIGKILL, "exit" with status 0, and "stop" stops it with SIGSTOP, and ends it
 * with status 9 if it is continued. In the helper too,
 * LEAN_POSIX_TEST_REFUSE_FSYNC and LEAN_POSIX_TEST_REFUSE_KQUEUE, each set to an
 * errno, fail every `fsync` and every `kqueue` with it, the second saying so on
 * stderr. With LEAN_POSIX_TEST_REFUSE_NEXT_KQUEUE set to an errno, the next
 * `kqueue` of a process fails with it, says so on stderr and unsets the variable.
 * In the helper also, with LEAN_POSIX_TEST_ZERO_WRITE set, the write of
 * the record's line takes 4 bytes, and the next to that descriptor none, with
 * `errno` 0, and stderr says so. In the caller of a spawn through the helper
 * (`tests spawn-record`), LEAN_POSIX_TEST_REFUSE_WATCH set to "exec" refuses its
 * watch of the helper's exec, and set to "caller" the helper's watch of it; with
 * LEAN_POSIX_TEST_EXIT_BEFORE_WAIT set, the caller's wait for the exec begins
 * only once the child has exited. With LEAN_POSIX_TEST_EXIT_BEFORE_WATCH set, the
 * caller's watch of the exec is made only once the child has exited, and stderr
 * says whether it was refused with ESRCH. With LEAN_POSIX_TEST_REFUSE_WAIT set,
 * the caller's wait for the exec fails with ENOMEM, only once the child has
 * stopped (set to "stopped") or has exited (set to "ended"), and stderr says
 * which. LEAN_POSIX_TEST_LOSE_CALLER (`tests
 * spawn-orphan`), "exit" or "exec": before the caller's `posix_spawn` of the
 * helper, a child is forked that keeps every descriptor, the go pipe's among
 * them, its pid said on stdout as "holder PID"; the caller, once it watches for
 * the exec, goes no further, so it never lets the helper go on; and the helper,
 * as it begins to wait, ends the caller with SIGKILL ("exit"), or has it execute
 * `/bin/cat` ("exec"), by SIGUSR2, which this library blocks as it is loaded, in
 * the helper and so in its program too. The holder closes its stdout, so that the
 * stream ends when the helper and the program are gone. With
 * LEAN_POSIX_TEST_HOLD_PUBLISH set (`tests spawn-orphan` again), the helper is
 * held twice as it publishes its record: at its first `getsid`, the first call
 * it makes for that, before it writes, and at its first `fsync`, after the line
 * is written and before it closes the descriptor. Each time it says "held PID"
 * or "written PID" on stdout, its own pid, and goes on once it has read a byte
 * from stdin. With LEAN_POSIX_TEST_HOLD_START set (`tests spawn-held`), the helper
 * is held likewise as this library is loaded into it, before its greeting, and
 * says "started PID". With LEAN_POSIX_TEST_SPAWN_LOCK set to "pipe" or "spawn"
 * or "kqueue" (`tests spawn-lock`), once descriptor 200 is open, the first call of
 * that name outside the helper (`pipe` and `kqueue`, once the call has returned;
 * `posix_spawn`, before it makes the child) writes a line to
 * descriptor 201 and is held until another thread is found waiting for the mutex
 * the held thread holds (one at most: with more the process ends), or calls `pipe`,
 * `posix_spawn` or `kqueue` itself; stderr says "probe: contended" or "probe: intruded". With
 * LEAN_POSIX_TEST_EINTR set (`tests once-hooks`), the first two
 * `read`s of descriptor 200, the first two `write`s of descriptor 201, the first
 * two `waitid`s and the first two waits for an exit (as below) fail with EINTR,
 * doing nothing, each saying so on stderr; a `waitid` without WNOHANG made while
 * the kernel reaps this process's children (SA_NOCLDWAIT, which a caller must not
 * make: it may never return) says so on stderr too and ends the process, with
 * status 9, in place of making it. With LEAN_POSIX_TEST_AT_EXIT_WAIT set
 * (`tests once-hooks` again), a `kevent` that waits for one event, with no timeout,
 * on a kqueue last given a watch of a process's exit (`waitUnreaped`'s), first
 * says on stderr whether that process has a stop nothing has taken, then sends one
 * so stopped SIGCONT, or else closes descriptor 202, so that it ends only once its
 * end is waited for. With LEAN_POSIX_TEST_AT_EXIT_WATCH set (`tests once-gone`),
 * a watch of a process's exit first closes descriptor 202 and waits for that
 * process's end (leaving it unreaped, or, where the kernel reaps it, on a kqueue
 * of its own), then makes the watch and says on stderr whether it failed with
 * ESRCH. With LEAN_POSIX_TEST_EINTR_WAITS set (`tests wait-eintr`), the first two
 * `read`s of descriptor 203, blocking `flock`s, `waitpid`s, caller's watches of
 * a helper's exec, its waits on such a watch, `kevent` waits for 64 events with
 * no timeout and such waits with one fail with EINTR, doing nothing, each saying
 * so on stderr. With LEAN_POSIX_TEST_CONTINUE_TRACED set
 * (`tests traced-wait`), a `waitpid` that is given a stop, a traced child's,
 * says so on stderr and continues the child (PT_CONTINUE, no signal) before it
 * returns the stop. A hook that cannot do its part ends its
 * process with status 9.
 */
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/file.h>
#include <sys/ptrace.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

#include "../c/uniqid.h"

static int signalled_execve(const char *path, char *const argv[], char *const env[]) {
    const char *die = getenv("LEAN_POSIX_TEST_DIE_AT_EXEC");
    if (die && strcmp(die, "kill") == 0) kill(getpid(), SIGKILL);
    if (die && strcmp(die, "exit") == 0) _exit(0);
    if (die && strcmp(die, "stop") == 0) {
        kill(getpid(), SIGSTOP);
        _exit(9);
    }
    const char *s = getenv("LEAN_POSIX_TEST_SIGNAL_IN_EXEC");
    if (!s) return execve(path, argv, env); /* this library's own calls are not interposed */
    int sig = atoi(s);
    /* Not the next build's too: `env` is the caller's own copy. */
    size_t n = 0, k = 0;
    while (env[n]) n++;
    char *rest[n + 1];
    for (size_t i = 0; i < n; i++)
        if (strncmp(env[i], "LEAN_POSIX_TEST_SIGNAL_IN_EXEC=", 31) != 0) rest[k++] = env[i];
    rest[k] = NULL;
    unsetenv("LEAN_POSIX_TEST_SIGNAL_IN_EXEC");
    kill(getpid(), sig);
    sigset_t pending;
    do sched_yield();
    while (sigpending(&pending) != 0 || !sigismember(&pending, sig));
    (void)write(STDERR_FILENO, "pending\n", 8);
    int r = execve(path, argv, rest);
    (void)write(STDERR_FILENO, "returned\n", 9);
    return r;
}

/* Whether the last mode set was not canonical. */
static atomic_int raw_mode = 0;
/* The writes to stdout since the last such change, for
 * LEAN_POSIX_TEST_STOP_AT_WRITE. */
static atomic_int writes_since_raw = 0;

static void say(const char *line);
static void lock_point(const char *name);

/* Read once, as this library is loaded: `tcsetattr` runs in signal handlers. */
static int signal_in_restore = 0;

__attribute__((constructor)) static void read_signal_in_restore(void) {
    const char *s = getenv("LEAN_POSIX_TEST_SIGNAL_IN_RESTORE");
    if (s) signal_in_restore = atoi(s);
    unsetenv("LEAN_POSIX_TEST_SIGNAL_IN_RESTORE"); /* not the next build's too */
}

static int held_tcsetattr(int fd, int when, const struct termios *t) {
    static atomic_flag raised = ATOMIC_FLAG_INIT;
    if (signal_in_restore != 0 && (t->c_lflag & ICANON) && !atomic_flag_test_and_set(&raised)) {
        static const char m[] = "signalled in restore\n";
        (void)write(STDERR_FILENO, m, sizeof m - 1);
        raise(signal_in_restore); /* this library's own calls are not interposed */
    }
    static atomic_flag taken = ATOMIC_FLAG_INIT;
    if (getenv("LEAN_POSIX_TEST_HOLD_RESTORE") && (t->c_lflag & ICANON) && !atomic_flag_test_and_set(&taken)) {
        unsetenv("LEAN_POSIX_TEST_HOLD_RESTORE"); /* not the next build's too */
        (void)write(STDERR_FILENO, "held\n", 5);
        for (;;) pause();
    }
    const char *name = t->c_lflag & ICANON ? "LEAN_POSIX_TEST_REFUSE_COOKED" : "LEAN_POSIX_TEST_REFUSE_RAW";
    const char *refuse = getenv(name);
    if (refuse) {
        int e = atoi(refuse);
        unsetenv(name);
        if (t->c_lflag & ICANON) {
            static const char m[] = "restore refused\n";
            (void)write(STDERR_FILENO, m, sizeof m - 1);
        }
        errno = e;
        return -1;
    }
    int r = tcsetattr(fd, when, t);
    int e = errno;
    if (r == 0) atomic_store(&raw_mode, !(t->c_lflag & ICANON));
    if (r == 0 && !(t->c_lflag & ICANON)) atomic_store(&writes_since_raw, 0);
    lock_point("tcsetattr");
    errno = e;
    return r;
}

/* Whether this call is one the variable `var` fails: one of the first two
   counted in `*done`, which one thread makes. */
static int interrupted_by(const char *var, int *done, const char *call) {
    if (*done >= 2 || !getenv(var)) return 0;
    ++*done;
    char line[64];
    int n = snprintf(line, sizeof line, "probe: %s interrupted\n", call);
    (void)write(STDERR_FILENO, line, (size_t)n); /* this library's own calls are not interposed */
    errno = EINTR;
    return 1;
}

static int interrupted(int *done, const char *call) {
    return interrupted_by("LEAN_POSIX_TEST_EINTR", done, call);
}

static int interrupted_wait(int *done, const char *call) {
    return interrupted_by("LEAN_POSIX_TEST_EINTR_WAITS", done, call);
}

static int interrupted_flock(int fd, int op) {
    static int done = 0;
    if ((op == LOCK_EX || op == LOCK_SH) && interrupted_wait(&done, "flock")) return -1;
    return flock(fd, op);
}

/* With LEAN_POSIX_TEST_EINTR_PREAD set, the first `pread`, and the third, fail
   with EINTR: the first try of each of two calls that retry. The two others, of
   `tests size-hint`, are at the top. */
static ssize_t interrupted_pread(int fd, void *buf, size_t n, off_t offset) {
    static int calls = 0; /* one thread reads */
    static int made = 0, shortened = 0;
    const char *fail = getenv("LEAN_POSIX_TEST_PREAD_FAIL");
    if (fail) {
        const char *colon = strchr(fail, ':');
        if (colon && ++made == atoi(fail)) {
            say("probe: pread failed\n");
            errno = atoi(colon + 1);
            return -1;
        }
    }
    const char *most = getenv("LEAN_POSIX_TEST_PREAD_AT_MOST");
    if (most && n > (size_t)atoll(most)) {
        n = (size_t)atoll(most);
        if (!shortened++) say("probe: pread shortened\n");
    }
    if (getenv("LEAN_POSIX_TEST_EINTR_PREAD") && calls < 4 && calls++ % 2 == 0) {
        static const char m[] = "probe: pread interrupted\n";
        (void)write(STDERR_FILENO, m, sizeof m - 1); /* this library's own calls are not interposed */
        errno = EINTR;
        return -1;
    }
    return pread(fd, buf, n, offset);
}

/* LEAN_POSIX_TEST_FSTAT_SIZE, at the top. */
static int sized_fstat(int fd, struct stat *st) {
    static int said = 0;
    int r = fstat(fd, st); /* this library's own calls are not interposed */
    const char *size = getenv("LEAN_POSIX_TEST_FSTAT_SIZE");
    if (r == 0 && size && S_ISREG(st->st_mode)) {
        st->st_size = (off_t)atoll(size);
        if (!said++) say("probe: size changed\n");
    }
    return r;
}

static pid_t continued_waitpid(pid_t pid, int *status, int options) {
    static int done = 0;
    if (interrupted_wait(&done, "waitpid")) return -1;
    pid_t r = waitpid(pid, status, options);
    if (r > 0 && status && WIFSTOPPED(*status) && getenv("LEAN_POSIX_TEST_CONTINUE_TRACED")) {
        static const char m[] = "probe: wait given a stop, continued\n";
        (void)write(STDERR_FILENO, m, sizeof m - 1); /* this library's own calls are not interposed */
        if (ptrace(PT_CONTINUE, r, (caddr_t)1, 0) != 0) _exit(9);
    }
    return r;
}

static int interrupted_waitid(idtype_t type, id_t id, siginfo_t *info, int options) {
    static int done = 0;
    if (interrupted(&done, "waitid")) return -1;
    struct sigaction a;
    if (!(options & WNOHANG) && sigaction(SIGCHLD, NULL, &a) == 0 && (a.sa_flags & SA_NOCLDWAIT)) {
        const char *line = "probe: blocking waitid, children reaped by the kernel\n";
        (void)write(STDERR_FILENO, line, strlen(line));
        _exit(9);
    }
    return waitid(type, id, info, options);
}

static ssize_t robbed_read(int fd, void *buf, size_t n) {
    static int interrupts = 0;
    if (fd == 200 && interrupted(&interrupts, "read")) return -1;
    static int waits = 0;
    if (fd == 203 && interrupted_wait(&waits, "read")) return -1;
    static int stolen = 0, done = 0; /* one thread reads this descriptor */
    const char *s = getenv("LEAN_POSIX_TEST_STEAL_READ");
    if (!s || fd != atoi(s)) return read(fd, buf, n);
    if (done) _exit(3);
    if (!stolen) {
        char c;
        while (read(fd, &c, 1) < 0 && errno == EINTR) {}
        stolen = 1;
    }
    ssize_t r = read(fd, buf, n);
    done = !(r < 0 && errno == EINTR); /* the caller retries that one */
    return r;
}

/* Whether a child started now, with every descriptor not close-on-exec, has
   `fd`: "open", "closed", or "unknown" when it could not be asked. */
static const char *in_child(int fd) {
    char path[32];
    snprintf(path, sizeof path, "/dev/fd/%d", fd);
    char *argv[] = {"/bin/test", "-e", path, NULL}, *env[] = {NULL};
    pid_t pid, r;
    int status;
    if (posix_spawn(&pid, argv[0], NULL, NULL, argv, env) != 0) return "unknown";
    do r = waitpid(pid, &status, 0);
    while (r < 0 && errno == EINTR);
    if (r != pid || !WIFEXITED(status) || WEXITSTATUS(status) > 1) return "unknown";
    return WEXITSTATUS(status) == 0 ? "open" : "closed";
}

static void spawn_at_copy(int fd, int copy) {
    static atomic_flag probed = ATOMIC_FLAG_INIT;
    const char *s = getenv("LEAN_POSIX_TEST_SPAWN_AT_COPY");
    if (!s || copy < 0 || fd != atoi(s) || atomic_flag_test_and_set(&probed)) return;
    int e = errno;
    const char *original = in_child(fd), *copied = in_child(copy);
    dprintf(STDERR_FILENO, "probe: original %s, copy %s\n", original, copied);
    errno = e;
}

static int probed_dup(int fd) {
    int r = dup(fd);
    spawn_at_copy(fd, r);
    return r;
}

/* `fcntl`'s one optional argument, an int or a pointer, passed on as it came. */
static int probed_fcntl(int fd, int cmd, ...) {
    va_list ap;
    va_start(ap, cmd);
    void *arg = va_arg(ap, void *);
    va_end(ap);
    int r = fcntl(fd, cmd, arg);
    if (cmd == F_DUPFD || cmd == F_DUPFD_CLOEXEC) spawn_at_copy(fd, r);
    return r;
}

/* The pid a fault is for, when it is `fault`'s turn, else 0. */
static pid_t faulted(const char *fault) {
    const char *p = getenv("LEAN_POSIX_TEST_KILL_PID"), *f = getenv("LEAN_POSIX_TEST_KILL_FAULT");
    return p && f && strcmp(f, fault) == 0 ? atoi(p) : 0;
}

static int watched_kill(pid_t pid, int sig) {
    if (getenv("LEAN_POSIX_TEST_GUARD_PIDS")) {
        if (pid == 0 || pid == -1 || pid == INT32_MIN) _exit(7);
        if (pid == INT32_MAX && sig == 0) return 0;
    }
    const char *p = getenv("LEAN_POSIX_TEST_KILL_PID");
    if (p && pid == atoi(p) && sig != 0) _exit(4);
    return kill(pid, sig);
}

extern int proc_signal_with_audittoken(audit_token_t *, int);

/* Whether `pid` is the one whose lookup is refused. */
static int lookup_refused(pid_t pid) {
    const char *p = getenv("LEAN_POSIX_TEST_KILL_PID"), *f = getenv("LEAN_POSIX_TEST_KILL_FAULT");
    return p && f && pid != 0 && pid == atoi(p) && strncmp(f, "lookup-refused", 14) == 0;
}

/* One thread calls killSession: whether a signal of the pid was sent, and
   whether its refused one is to be sent again. */
static int sent = 0, resend = 0, reused_after = 0;
/* The calls `killSession` has made on the pid: its token looked up, then its
   exit watched, after which it may be signalled. A later lookup starts over. */
static enum { UNSEEN, LOOKED_UP, WATCHED } step = UNSEEN;
/* The token of the refused signal that is to be sent again. */
static audit_token_t refused_token;

static void say(const char *line) { (void)write(STDERR_FILENO, line, strlen(line)); }

/* A refusal of `t` made here: the next send of the pid, if `again`, is to be by
   the same token. */
static int refuse(const audit_token_t *t, int again) {
    refused_token = *t;
    resend = again;
    return EPERM;
}

static int faulted_signal(audit_token_t *t, int sig) {
    static int met = 0;
    pid_t pid = (pid_t)t->val[5]; /* the token's pid, as `audit_token_to_pid` of libbsm reads it */
    const char *target = getenv("LEAN_POSIX_TEST_KILL_PID");
    if (target && pid == atoi(target) && step != WATCHED) _exit(10);
    if (resend && memcmp(&refused_token, t, sizeof *t) != 0) _exit(12);
    resend = 0;
    if (pid == faulted("signal-eperm") || pid == faulted("lookup-refused-signal-eperm")) {
        static int refusals = 0;
        say("refused signal sent\n");
        return refuse(t, ++refusals == 1);
    }
    if (pid == faulted("signal-eagain")) return EAGAIN;
    if (reused_after < 2 && pid == faulted("refused-pid-reused")) return refuse(t, ++reused_after == 1);
    if (!met && (pid == faulted("signal-eperm-once") || pid == faulted("lookup-refused-signal-eperm-once"))) {
        met = 1;
        if (lookup_refused(pid)) say("refused signal sent\n");
        return refuse(t, 1);
    }
    if (!met && pid == faulted("signal-esrch-once")) return met = 1, ESRCH;
    int r = proc_signal_with_audittoken(t, sig);
    const char *p = getenv("LEAN_POSIX_TEST_KILL_PID");
    if (r == 0 && p && pid == atoi(p)) sent = 1;
    if (lookup_refused(pid)) {
        char line[64];
        snprintf(line, sizeof line, "built token signalled: %d\n", r);
        say(line);
    }
    return r;
}

/* Whether this process is the ctty helper. */
static int in_helper(void) { return strcmp(getprogname(), "lean-posix-ctty") == 0; }

/* The parent this process had as the library was loaded. */
static pid_t first_parent = 0;

__attribute__((constructor)) static void block_for_lost_caller(void) {
    first_parent = getppid();
    const char *s = getenv("LEAN_POSIX_TEST_LOSE_CALLER");
    if (!s || strcmp(s, "exec") != 0) return;
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, SIGUSR2);
    pthread_sigmask(SIG_BLOCK, &set, NULL);
}

/* The helper's wait at one point, once (`*held`), when the variable `name` is
   set. */
static void hold_helper(const char *name, const char *said, int *held) {
    if (!getenv(name) || !in_helper() || *held) return;
    *held = 1;
    if (dprintf(STDOUT_FILENO, "%s %d\n", said, (int)getpid()) < 0) _exit(9);
    char c;
    ssize_t r;
    do r = read(STDIN_FILENO, &c, 1);
    while (r < 0 && errno == EINTR);
    if (r != 1) _exit(9);
}

__attribute__((constructor)) static void hold_start(void) {
    static int held = 0; /* the helper is single-threaded */
    hold_helper("LEAN_POSIX_TEST_HOLD_START", "started", &held);
}

static pid_t held_getsid(pid_t pid) {
    static int held = 0; /* the helper is single-threaded */
    hold_helper("LEAN_POSIX_TEST_HOLD_PUBLISH", "held", &held);
    return getsid(pid);
}

static int held_fsync(int fd) {
    static int held = 0;
    hold_helper("LEAN_POSIX_TEST_HOLD_PUBLISH", "written", &held);
    const char *refuse = getenv("LEAN_POSIX_TEST_REFUSE_FSYNC");
    if (refuse && in_helper()) {
        errno = atoi(refuse);
        return -1;
    }
    return fsync(fd);
}

static int refused_kqueue(void) {
    const char *refuse = getenv("LEAN_POSIX_TEST_REFUSE_KQUEUE");
    if (refuse && in_helper()) {
        say("probe: helper kqueue refused\n");
        errno = atoi(refuse);
        return -1;
    }
    const char *next = getenv("LEAN_POSIX_TEST_REFUSE_NEXT_KQUEUE");
    if (next) {
        int e = atoi(next);
        unsetenv("LEAN_POSIX_TEST_REFUSE_NEXT_KQUEUE");
        say("probe: kqueue refused\n");
        errno = e;
        return -1;
    }
    int kq = kqueue();
    int e = errno;
    lock_point("kqueue");
    errno = e;
    return kq;
}

/* Waits for the child `pid`, leaving it unreaped, in a state `options` names,
   which is to be `code`, unless that is 0. */
static void await_child(pid_t pid, int options, int code) {
    siginfo_t info;
    int r;
    do {
        memset(&info, 0, sizeof info);
        r = waitid(P_PID, (id_t)pid, &info, options | WNOWAIT);
    } while (r < 0 && errno == EINTR);
    if (r != 0 || (code != 0 && info.si_code != code)) _exit(9);
}

/* LEAN_POSIX_TEST_SPAWN_LOCK, at the top; read once, as this library is loaded,
   never in `pthread_mutex_lock`. */
static const char *lock_hold = NULL;

__attribute__((constructor)) static void read_lock_hold(void) { lock_hold = getenv("LEAN_POSIX_TEST_SPAWN_LOCK"); }

enum { MUTEXES = 16 };
/* The mutexes this thread holds; then the held thread's, set before `holding`. */
static __thread pthread_mutex_t *own[MUTEXES];
static __thread int nown = 0, is_holder = 0;
static pthread_mutex_t *holders[MUTEXES];
static atomic_int nholders = 0, holding = 0, contended = 0, intruded = 0;

static int tracked_lock(pthread_mutex_t *m) {
    if (!lock_hold) return pthread_mutex_lock(m); /* this library's own calls are not interposed */
    int r = pthread_mutex_trylock(m);
    if (r == EBUSY) {
        if (atomic_load(&holding))
            for (int i = 0; i < atomic_load(&nholders); i++)
                if (holders[i] == m) atomic_store(&contended, 1);
        r = pthread_mutex_lock(m);
    }
    if (r == 0) {
        if (nown == MUTEXES) {
            say("probe: too many mutexes\n");
            _exit(9);
        }
        own[nown++] = m;
    }
    return r;
}

static int tracked_unlock(pthread_mutex_t *m) {
    if (lock_hold)
        for (int i = nown - 1; i >= 0; i--)
            if (own[i] == m) {
                own[i] = own[--nown];
                break;
            }
    return pthread_mutex_unlock(m);
}

/* A `pipe`, `posix_spawn`, `kqueue` or `tcsetattr` (`name`) of the process: the one held,
   or one that got in while it is held. */
static void lock_point(const char *name) {
    static atomic_flag taken = ATOMIC_FLAG_INIT;
    if (!lock_hold || in_helper() || fcntl(200, F_GETFD) < 0) return;
    if (atomic_load(&holding)) {
        if (!is_holder) atomic_store(&intruded, 1);
        return;
    }
    if (strcmp(lock_hold, name) != 0 || atomic_flag_test_and_set(&taken)) return;
    is_holder = 1;
    /* One: a wait for it is then a wait for the lock this call holds. */
    if (nown > 1) {
        say("probe: more than one mutex held\n");
        _exit(9);
    }
    for (int i = 0; i < nown; i++) holders[i] = own[i];
    atomic_store(&nholders, nown);
    atomic_store(&holding, 1);
    if (write(201, "held\n", 5) != 5) _exit(9);
    while (!atomic_load(&contended) && !atomic_load(&intruded)) sched_yield();
    atomic_store(&holding, 0);
    say(atomic_load(&intruded) ? "probe: intruded\n" : "probe: contended\n");
}

static int held_pipe(int p[2]) {
    int r = pipe(p);
    int e = errno;
    lock_point("pipe");
    errno = e;
    return r;
}

static int held_posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *fa,
    const posix_spawnattr_t *at, char *const argv[], char *const env[]) {
    if (getenv("LEAN_POSIX_TEST_LOSE_CALLER") && !in_helper()) {
        pid_t holder = fork();
        if (holder == 0) {
            close(STDOUT_FILENO);
            for (;;) pause();
        }
        if (holder < 0) _exit(9);
        dprintf(STDOUT_FILENO, "holder %d\n", (int)holder);
    }
    lock_point("spawn");
    return posix_spawn(pid, path, fa, at, argv, env);
}

static int watched_kevent(int kq, const struct kevent *changes, int nchanges, struct kevent *events, int nevents,
    const struct timespec *timeout) {
    const char *killed = getenv("LEAN_POSIX_TEST_KILL_PID");
    if (killed && !sent && nchanges == 0 && nevents == 64 && !timeout) _exit(5);
    static int endless = 0, timed = 0;
    if (nchanges == 0 && nevents == 64 &&
        interrupted_wait(timeout ? &timed : &endless, timeout ? "timed wait" : "endless wait"))
        return -1;
    if (killed && nchanges == 1 && changes->filter == EVFILT_PROC && (changes->flags & EV_ADD) &&
        (changes->fflags & NOTE_EXIT) && changes->ident == (uintptr_t)atoi(killed)) {
        if (step != LOOKED_UP) _exit(10);
        step = WATCHED;
    }
    /* The kqueue last given a watch of a process's exit, and that process. */
    static int exit_kq = -1;
    static pid_t exit_pid = 0;
    if (getenv("LEAN_POSIX_TEST_AT_EXIT_WAIT")) {
        if (nchanges == 1 && changes->filter == EVFILT_PROC && (changes->flags & EV_ADD) &&
            (changes->fflags & NOTE_EXIT)) {
            exit_kq = kq;
            exit_pid = (pid_t)changes->ident;
        } else if (kq == exit_kq && nchanges == 0 && nevents == 1 && !timeout) {
            static int done = 0;
            if (interrupted(&done, "exit wait")) return -1;
            siginfo_t info;
            memset(&info, 0, sizeof info);
            if (waitid(P_PID, (id_t)exit_pid, &info, WSTOPPED | WNOWAIT | WNOHANG) != 0) _exit(9);
            int is_stopped = info.si_pid == exit_pid && info.si_code == CLD_STOPPED;
            const char *line = is_stopped ? "probe: exit wait, stopped\n" : "probe: exit wait, running\n";
            (void)write(STDERR_FILENO, line, strlen(line));
            exit_kq = -1;
            /* A running child may be gone, reaped by the kernel, once the
               descriptor is closed: only a stopped one is signalled. */
            if (!is_stopped) close(202);
            else if (kill(exit_pid, SIGCONT) != 0) _exit(9);
        }
    }
    if (getenv("LEAN_POSIX_TEST_AT_EXIT_WATCH") && nchanges == 1 && changes->filter == EVFILT_PROC &&
        (changes->flags & EV_ADD) && (changes->fflags & NOTE_EXIT)) {
        struct sigaction a;
        if (sigaction(SIGCHLD, NULL, &a) != 0) _exit(9);
        if (a.sa_flags & SA_NOCLDWAIT) {
            /* No `waitid` for a child the kernel reaps: its exit's event. */
            int own = kqueue();
            struct kevent watch, event;
            EV_SET(&watch, changes->ident, EVFILT_PROC, EV_ADD, NOTE_EXIT, 0, NULL);
            if (own < 0 || kevent(own, &watch, 1, NULL, 0, NULL) != 0) _exit(9);
            close(202);
            if (kevent(own, NULL, 0, &event, 1, NULL) != 1) _exit(9);
            close(own);
        } else {
            close(202);
            siginfo_t info;
            memset(&info, 0, sizeof info);
            if (waitid(P_PID, (id_t)changes->ident, &info, WEXITED | WNOWAIT) != 0 || info.si_code != CLD_EXITED)
                _exit(9);
        }
        int r = kevent(kq, changes, nchanges, events, nevents, timeout);
        int e = errno;
        const char *line = r != 0 && e == ESRCH ? "probe: exit watch, ESRCH\n" : "probe: exit watch, made\n";
        (void)write(STDERR_FILENO, line, strlen(line));
        errno = e;
        return r;
    }
    const char *w = getenv("LEAN_POSIX_TEST_REFUSE_WATCH");
    /* The caller's watch of the helper's exec, kept for its wait. */
    static int exec_kq = -1;
    static pid_t exec_pid = 0;
    int exec_watch = !in_helper() && nchanges == 1 && changes->filter == EVFILT_PROC && (changes->fflags & NOTE_EXEC);
    static int watches = 0, exec_waits = 0;
    if (exec_watch && interrupted_wait(&watches, "exec watch")) return -1;
    if (!in_helper() && nchanges == 0 && kq == exec_kq && interrupted_wait(&exec_waits, "exec wait")) return -1;
    if (w && nchanges == 1 && (changes->flags & EV_ADD) &&
        ((strcmp(w, "read") == 0 && changes->filter == EVFILT_READ && changes->ident == 200) ||
         (strcmp(w, "vnode") == 0 && changes->filter == EVFILT_VNODE && changes->ident == 201) ||
         (strcmp(w, "proc") == 0 && changes->filter == EVFILT_PROC) ||
         (strcmp(w, "exec") == 0 && exec_watch) ||
         (strcmp(w, "caller") == 0 && in_helper() && changes->filter == EVFILT_PROC) ||
         (strcmp(w, "winch") == 0 && changes->filter == EVFILT_SIGNAL && changes->ident == SIGWINCH))) {
        errno = ENOMEM;
        return -1;
    }
    const char *lose = getenv("LEAN_POSIX_TEST_LOSE_CALLER");
    static int lost = 0; /* the helper is single-threaded */
    if (lose && in_helper() && nchanges == 0 && !lost) {
        lost = 1;
        if (getppid() != first_parent || kill(first_parent, strcmp(lose, "exec") == 0 ? SIGUSR2 : SIGKILL) != 0) _exit(9);
    }
    if (!in_helper() && nchanges == 0 && kq == exec_kq) {
        exec_kq = -1;
        if (getenv("LEAN_POSIX_TEST_EXIT_BEFORE_WAIT")) await_child(exec_pid, WEXITED, 0);
        const char *refuse = getenv("LEAN_POSIX_TEST_REFUSE_WAIT");
        if (refuse) {
            int stopped = strcmp(refuse, "stopped") == 0;
            /* WEXITED too: a child that ended instead is no wait for ever. */
            await_child(exec_pid, stopped ? WSTOPPED | WEXITED : WEXITED, stopped ? CLD_STOPPED : CLD_EXITED);
            say(stopped ? "probe: exec wait refused, child stopped\n" : "probe: exec wait refused, child exited\n");
            errno = ENOMEM;
            return -1;
        }
    }
    int late = exec_watch && getenv("LEAN_POSIX_TEST_EXIT_BEFORE_WATCH") != NULL;
    if (late) await_child((pid_t)changes->ident, WEXITED, CLD_EXITED);
    int r = kevent(kq, changes, nchanges, events, nevents, timeout);
    if (r < 0 && errno == EINTR && nchanges == 0 && getenv("LEAN_POSIX_TEST_SAY_EINTR")) {
        say("probe: kevent EINTR\n");
        errno = EINTR;
    }
    if (late) {
        int e = errno;
        say(r == 1 && (events[0].flags & EV_ERROR) && events[0].data == ESRCH ? "probe: exec watch, ESRCH\n"
                                                                             : "probe: exec watch, no ESRCH\n");
        errno = e;
    }
    if (exec_watch) {
        exec_kq = kq;
        exec_pid = (pid_t)changes->ident;
        if (lose && strcmp(lose, "exit") == 0)
            for (;;) pause();
        if (lose) {
            sigset_t set;
            int got;
            sigemptyset(&set);
            sigaddset(&set, SIGUSR2);
            sigwait(&set, &got);
            char *argv[] = {"/bin/cat", NULL}, *env[] = {NULL};
            execve(argv[0], argv, env);
            _exit(8);
        }
    }
    return r;
}

static int restarted_sysctl(int *name, u_int namelen, void *old, size_t *oldlen, void *new, size_t newlen) {
    int r = sysctl(name, namelen, old, oldlen, new, newlen);
    if (r == 0 && reused_after == 2 && namelen == 4 && name[0] == CTL_KERN && name[1] == KERN_PROC &&
        name[2] == KERN_PROC_PID && name[3] == faulted("refused-pid-reused") && old &&
        *oldlen == sizeof(struct kinfo_proc))
        ((struct kinfo_proc *)old)->kp_proc.p_starttime.tv_sec += 1;
    return r;
}

static int short_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int size) {
    if (getenv("LEAN_POSIX_TEST_SHORT_PIDINFO") && pid == getpid()) return 0;
    const char *p = getenv("LEAN_POSIX_TEST_KILL_PID");
    int version = p && pid == atoi(p) && flavor == LEAN_POSIX_PIDUNIQIDENTIFIERINFO;
    if (version) {
        if (!lookup_refused(pid)) _exit(11);
        if (resend) _exit(6);
        if (step != LOOKED_UP) _exit(10);
    }
    int r = proc_pidinfo(pid, flavor, arg, buffer, size);
    /* A fault of the reply needs the kernel's whole one to change. */
    if (version && r != (int)sizeof(struct lean_posix_uniqidentifierinfo)) _exit(9);
    if (version && pid == faulted("lookup-refused-version-short")) {
        say("version read short\n");
        return r - 1;
    }
    if (version && pid == faulted("lookup-refused-version-altered")) {
        struct lean_posix_uniqidentifierinfo *info = buffer;
        info->p_idversion = (int32_t)((uint32_t)info->p_idversion + 1);
    }
    return r;
}

static kern_return_t faulted_lookup(mach_port_name_t task, int pid, mach_port_name_t *name) {
    static int passed = 0;
    if (resend) _exit(6);
    const char *p = getenv("LEAN_POSIX_TEST_KILL_PID");
    if (p && pid == atoi(p)) step = LOOKED_UP;
    if (lookup_refused(pid)) return KERN_FAILURE;
    if (pid != 0 && (pid == faulted("lookup-passing") || (passed < 2 && pid == faulted("lookup-passing-once") && ++passed))) {
        *name = MACH_PORT_NULL;
        return KERN_SUCCESS;
    }
    return task_name_for_pid(task, pid, name);
}

/* A failed listing is libproc's: 0, with errno. The count call has no buffer. */
static int faulted_listallpids(void *buffer, int size) {
    static int last = 0, listings = 0; /* one thread lists */
    if (buffer && faulted("listing-full")) {
        say(last && size > last ? "probe: listing full, larger\n" : "probe: listing full\n");
        last = size;
        return size / (int)sizeof(pid_t);
    }
    if (buffer && faulted("listing-full-once")) {
        if (++listings == 1) {
            say("probe: listing full\n");
            last = size;
            memset(buffer, 0, (size_t)size);
            return size / (int)sizeof(pid_t);
        }
        if (listings == 2)
            say(size > last ? "probe: listing again, larger\n" : "probe: listing again, no larger\n");
    }
    if (faulted(buffer ? "listing-fill" : "listing-count") || (buffer && sent && faulted("listing-later"))) {
        errno = EPERM;
        return 0;
    }
    if (faulted(buffer ? "listing-fill-silent" : "listing-count-silent")) return 0;
    int n = proc_listallpids(buffer, size);
    pid_t pid = faulted("listed-twice"), *all = buffer;
    if (pid != 0 && all && n > 0 && n < size / (int)sizeof(pid_t))
        for (int i = 0; i < n; i++)
            if (all[i] == pid) {
                all[n] = pid;
                (void)write(STDERR_FILENO, "listed twice\n", 13);
                return n + 1;
            }
    /* What an earlier call left in errno, for the silent fill that follows. */
    if (!buffer && faulted("listing-fill-silent")) errno = ENOTTY;
    return n;
}

/* Read once, as this library is loaded, never in `malloc`: with a `getenv` there
   the jobs of `execResume` and of a refused raw mode failed. */
static size_t refused_size = 0;

__attribute__((constructor)) static void read_refused_size(void) {
    const char *s = getenv("LEAN_POSIX_TEST_REFUSE_MALLOC");
    if (s) refused_size = strtoull(s, NULL, 10);
}

static void *refused_malloc(size_t size) {
    static atomic_flag refused = ATOMIC_FLAG_INIT;
    if (refused_size != 0 && size == refused_size && !atomic_flag_test_and_set(&refused)) {
        errno = ENOMEM;
        return NULL;
    }
    return malloc(size);
}

/* Read once, as this library is loaded: `write` runs in signal handlers. */
static int signal_in_leave = 0;

__attribute__((constructor)) static void read_signal_in_leave(void) {
    const char *s = getenv("LEAN_POSIX_TEST_SIGNAL_IN_LEAVE");
    if (s) signal_in_leave = atoi(s);
}

/* Read once, likewise. */
static int short_writes = 0, leave_in_write = 0;

__attribute__((constructor)) static void read_short_writes(void) {
    short_writes = getenv("LEAN_POSIX_TEST_SHORT_WRITES") != NULL;
    const char *s = getenv("LEAN_POSIX_TEST_LEAVE_IN_WRITE");
    if (s) leave_in_write = atoi(s);
}

/* Read once, likewise. */
static int stop_at_write = 0, eintr_after_stop = 0;

__attribute__((constructor)) static void read_stop_at_write(void) {
    stop_at_write = getenv("LEAN_POSIX_TEST_STOP_AT_WRITE") != NULL;
    eintr_after_stop = getenv("LEAN_POSIX_TEST_EINTR_AFTER_STOP") != NULL;
}

/* The signal whose next `raise` does nothing, or 0. */
static atomic_int swallowed = 0;

static int swallowed_raise(int sig) {
    int expected = sig;
    if (atomic_compare_exchange_strong(&swallowed, &expected, 0)) return 0;
    return raise(sig);
}

/* With LEAN_POSIX_TEST_ZERO_WRITE set, in the helper: the write of the record's
   line takes 4 bytes, and every later write to that descriptor takes none, with
   `errno` 0. */
static ssize_t signalled_write(int fd, const void *buf, size_t n) {
    static int zero_fd = -1; /* the helper is single-threaded */
    if (in_helper() && getenv("LEAN_POSIX_TEST_ZERO_WRITE")) {
        if (fd == zero_fd) {
            say("probe: record write of nothing\n");
            errno = 0;
            return 0;
        }
        if (n > 5 && memcmp(buf, "lpr3 ", 5) == 0) {
            zero_fd = fd;
            return write(fd, buf, 4);
        }
    }
    static int interrupts = 0;
    if (fd == 201 && interrupted(&interrupts, "write")) return -1;
    static atomic_flag raised = ATOMIC_FLAG_INIT;
    if (short_writes && fd == STDOUT_FILENO && n > 0 && atomic_load(&raw_mode)) {
        static atomic_uint calls = 0;
        unsigned call = atomic_fetch_add(&calls, 1);
        if (call == 0) {
            static const char m[] = "writes shortened\n";
            (void)write(STDERR_FILENO, m, sizeof m - 1);
        }
        if (call % 2 == 0) {
            errno = EINTR;
            return -1;
        }
        static atomic_int cancels = 0;
        if (*(const char *)buf == '\x18' && atomic_fetch_add(&cancels, 1) == 1) {
            errno = EIO;
            return -1;
        }
        size_t some = 1 + (call / 2) % 3;
        return write(fd, buf, n < some ? n : some);
    }
    if (stop_at_write && fd == STDOUT_FILENO && n > 0 && atomic_load(&raw_mode)) {
        int before = atomic_fetch_add(&writes_since_raw, 1);
        if (before >= 8) {
            say("probe: written again and again\n");
            _exit(9);
        }
        char line[32];
        snprintf(line, sizeof line, "probe: write %d\n", before + 1);
        say(line);
        if (before == 0) {
            raise(SIGSTOP); /* this library's own calls are not interposed */
            if (eintr_after_stop) {
                errno = EINTR;
                return -1;
            }
        }
    }
    static atomic_flag left = ATOMIC_FLAG_INIT;
    if (leave_in_write != 0 && fd == STDOUT_FILENO && n > 0 && atomic_load(&raw_mode) &&
        !atomic_flag_test_and_set(&left)) {
        ssize_t one = write(fd, buf, 1);
        atomic_store(&swallowed, leave_in_write);
        raise(leave_in_write); /* this library's own calls are not interposed */
        return one;
    }
    ssize_t r = write(fd, buf, n);
    if (signal_in_leave != 0 && fd == STDOUT_FILENO && n > 0 && *(const char *)buf == '\x18' &&
        !atomic_flag_test_and_set(&raised)) {
        static const char m[] = "signalled in leave\n";
        (void)write(STDERR_FILENO, m, sizeof m - 1);
        raise(signal_in_leave);
    }
    return r;
}

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    ssize_t (*replacement)(int, const void *, size_t);
    ssize_t (*replacee)(int, const void *, size_t);
} interposed_write = {signalled_write, write};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int);
    int (*replacee)(int);
} interposed_dup = {probed_dup, dup};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int);
    int (*replacee)(int);
} interposed_raise = {swallowed_raise, raise};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int, int, ...);
    int (*replacee)(int, int, ...);
} interposed_fcntl = {probed_fcntl, fcntl};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    void *(*replacement)(size_t);
    void *(*replacee)(size_t);
} interposed_malloc = {refused_malloc, malloc};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(pid_t, int);
    int (*replacee)(pid_t, int);
} interposed_kill = {watched_kill, kill};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(audit_token_t *, int);
    int (*replacee)(audit_token_t *, int);
} interposed_signal = {faulted_signal, proc_signal_with_audittoken};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    kern_return_t (*replacement)(mach_port_name_t, int, mach_port_name_t *);
    kern_return_t (*replacee)(mach_port_name_t, int, mach_port_name_t *);
} interposed_lookup = {faulted_lookup, task_name_for_pid};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int, const struct kevent *, int, struct kevent *, int, const struct timespec *);
    int (*replacee)(int, const struct kevent *, int, struct kevent *, int, const struct timespec *);
} interposed_kevent = {watched_kevent, kevent};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(void *, int);
    int (*replacee)(void *, int);
} interposed_listing = {faulted_listallpids, proc_listallpids};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(const char *, char *const[], char *const[]);
    int (*replacee)(const char *, char *const[], char *const[]);
} interposed = {signalled_execve, execve};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    ssize_t (*replacement)(int, void *, size_t);
    ssize_t (*replacee)(int, void *, size_t);
} interposed_read = {robbed_read, read};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    ssize_t (*replacement)(int, void *, size_t, off_t);
    ssize_t (*replacee)(int, void *, size_t, off_t);
} interposed_pread = {interrupted_pread, pread};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int, struct stat *);
    int (*replacee)(int, struct stat *);
} interposed_fstat = {sized_fstat, fstat};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int, int);
    int (*replacee)(int, int);
} interposed_flock = {interrupted_flock, flock};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    pid_t (*replacement)(pid_t, int *, int);
    pid_t (*replacee)(pid_t, int *, int);
} interposed_waitpid = {continued_waitpid, waitpid};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(idtype_t, id_t, siginfo_t *, int);
    int (*original)(idtype_t, id_t, siginfo_t *, int);
} interposed_waitid = {interrupted_waitid, waitid};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int, int, const struct termios *);
    int (*replacee)(int, int, const struct termios *);
} interposed_modes = {held_tcsetattr, tcsetattr};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(pid_t *, const char *, const posix_spawn_file_actions_t *, const posix_spawnattr_t *,
        char *const[], char *const[]);
    int (*replacee)(pid_t *, const char *, const posix_spawn_file_actions_t *, const posix_spawnattr_t *,
        char *const[], char *const[]);
} interposed_spawn = {held_posix_spawn, posix_spawn};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    pid_t (*replacement)(pid_t);
    pid_t (*replacee)(pid_t);
} interposed_getsid = {held_getsid, getsid};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int *);
    int (*replacee)(int *);
} interposed_pipe = {held_pipe, pipe};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(pthread_mutex_t *);
    int (*replacee)(pthread_mutex_t *);
} interposed_lock = {tracked_lock, pthread_mutex_lock};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(pthread_mutex_t *);
    int (*replacee)(pthread_mutex_t *);
} interposed_unlock = {tracked_unlock, pthread_mutex_unlock};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int);
    int (*replacee)(int);
} interposed_fsync = {held_fsync, fsync};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(void);
    int (*replacee)(void);
} interposed_kqueue = {refused_kqueue, kqueue};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int *, u_int, void *, size_t *, void *, size_t);
    int (*replacee)(int *, u_int, void *, size_t *, void *, size_t);
} interposed_sysctl = {restarted_sysctl, sysctl};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int, int, uint64_t, void *, int);
    int (*replacee)(int, int, uint64_t, void *, int);
} interposed_pidinfo = {short_pidinfo, proc_pidinfo};

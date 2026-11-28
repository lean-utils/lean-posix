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
 * stopped halfway. With LEAN_POSIX_TEST_STEAL_READ set to a descriptor, the
 * first `read` of it is preceded by a read of one byte, as by a second reader
 * that came between the caller's look at the pipe and its `read`; a second
 * `read` of it, which could wait for ever for that byte, ends the process with
 * status 3. With LEAN_POSIX_TEST_REFUSE_KILL set to a pid, `kill` of it fails
 * with EPERM and sends nothing, as for a process that is not the caller's
 * (`tests refused-kill`).
 */
#include <errno.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>

static int signalled_execve(const char *path, char *const argv[], char *const env[]) {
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

static int held_tcsetattr(int fd, int when, const struct termios *t) {
    static atomic_flag taken = ATOMIC_FLAG_INIT;
    if (getenv("LEAN_POSIX_TEST_HOLD_RESTORE") && (t->c_lflag & ICANON) && !atomic_flag_test_and_set(&taken)) {
        unsetenv("LEAN_POSIX_TEST_HOLD_RESTORE"); /* not the next build's too */
        (void)write(STDERR_FILENO, "held\n", 5);
        for (;;) pause();
    }
    return tcsetattr(fd, when, t);
}

static ssize_t robbed_read(int fd, void *buf, size_t n) {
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

static int refused_kill(pid_t pid, int sig) {
    const char *s = getenv("LEAN_POSIX_TEST_REFUSE_KILL");
    if (!s || pid != atoi(s)) return kill(pid, sig);
    errno = EPERM;
    return -1;
}

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(pid_t, int);
    int (*replacee)(pid_t, int);
} interposed_kill = {refused_kill, kill};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(const char *, char *const[], char *const[]);
    int (*replacee)(const char *, char *const[], char *const[]);
} interposed = {signalled_execve, execve};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    ssize_t (*replacement)(int, void *, size_t);
    ssize_t (*replacee)(int, void *, size_t);
} interposed_read = {robbed_read, read};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int, int, const struct termios *);
    int (*replacee)(int, int, const struct termios *);
} interposed_modes = {held_tcsetattr, tcsetattr};

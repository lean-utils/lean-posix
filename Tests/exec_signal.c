/*
 * A library the tests insert (DYLD_INSERT_LIBRARIES) into some jobs of
 * `Tests/term_job.c`. With LEAN_POSIX_TEST_SIGNAL_IN_EXEC set to a signal's
 * number, the first `execv` sends this process that signal, as another process
 * would, waits until it is pending on the calling thread, says so on stderr,
 * executes, and says so if that returns. When nothing sends it on to this
 * thread, it never gets here or never goes on: the signal is another thread's.
 * With LEAN_POSIX_TEST_HOLD_RESTORE set, the first `tcsetattr` to a canonical
 * mode says so on stderr and holds its thread for ever, a signal handler
 * stopped halfway.
 */
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <termios.h>
#include <unistd.h>

static int signalled_execv(const char *path, char *const argv[]) {
    const char *s = getenv("LEAN_POSIX_TEST_SIGNAL_IN_EXEC");
    if (!s) return execv(path, argv); /* this library's own calls are not interposed */
    int sig = atoi(s);
    unsetenv("LEAN_POSIX_TEST_SIGNAL_IN_EXEC");
    kill(getpid(), sig);
    sigset_t pending;
    do sched_yield();
    while (sigpending(&pending) != 0 || !sigismember(&pending, sig));
    (void)write(STDERR_FILENO, "pending\n", 8);
    int r = execv(path, argv);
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

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(const char *, char *const[]);
    int (*replacee)(const char *, char *const[]);
} interposed = {signalled_execv, execv};

__attribute__((used, section("__DATA,__interpose"))) static const struct {
    int (*replacement)(int, int, const struct termios *);
    int (*replacee)(int, int, const struct termios *);
} interposed_modes = {held_tcsetattr, tcsetattr};

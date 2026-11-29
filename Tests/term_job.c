/*
 * `lean-posix-term-job SCENARIO TESTS`: what a job-control shell does to a
 * full-screen job, for `lake test` (Tests/Main.lean, `termStops`). It must lead
 * a session with no controlling terminal: it takes a new pty as that terminal,
 * starts `TESTS term-job MODE` on it in a process group of its own, in the
 * foreground, and stops, continues and signals it. In the hand-over scenarios
 * the job is this program as `predecessor KIND TESTS`: a build that leaves the
 * terminal raw, hands it over and executes `TESTS --resume`. A job whose
 * `execResume` runs this program, with `--resume`, makes it a successor with no
 * constructor, as an older build: it reports the hand-over it was given, leaves
 * the full screen and puts back the terminal as handed. Every step waits for
 * an event
 * (bytes on the pty, a line of the job's report on its stderr, a stop or an end
 * from waitpid); a deadline only fails a run that hangs. Exit 0 when the scenario
 * passed, else the failure on stderr.
 *
 * `lean-posix-term-job signals` is no scenario: it says on stdout the actions of
 * SIGHUP, SIGPIPE and SIGTSTP and the signals blocked, as it was started with
 * them, for the tests of what a spawned child gets (`spawnSignals`). A Lean
 * program cannot say that: its runtime ignores SIGPIPE before `main`.
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

extern char **environ;

#define CANCEL "\x18\x1b\\\x1b[?2026l"
#define SCREEN "\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[2J"
#define ENTER SCREEN "\x1b[?1000h\x1b[?1006h"
#define ENTER_MOTION SCREEN "\x1b[?1003h\x1b[?1006h"
#define MOUSE_OFF "\x1b[?1006l\x1b[?1003l\x1b[?1000l"
/* What `reenter` writes before the screen of `enter`. */
#define AGAIN CANCEL MOUSE_OFF
#define LEAVE                                                                                                       \
    CANCEL "\x1b[?1006l\x1b[?1003l\x1b[?1000l\x1b]22;\x1b\\\x1b[0m\x1b[?7h\x1b[?25h\x1b[?1049l"

#define ROOM 8192

static int master = -1, slave = -1;
/* The pipe that is the job's stderr: its report. */
static int report[2] = {-1, -1};
static pid_t job = -1;
/* The modes the terminal had when the job started, and those the "shell" sets. */
static struct termios found, shell;
/* The pty's bytes and the report's, not yet matched. */
static char tty[ROOM], said[ROOM];
static size_t tty_n = 0, said_n = 0;
/* What is awaited now, for a failure's message. */
static const char *volatile awaited = "a stop or an end";

static void end_job(void) {
    if (job > 0) {
        kill(-job, SIGKILL);
        kill(job, SIGKILL);
    }
}

static void quoted(const char *name, const char *s, size_t n) {
    fprintf(stderr, "%s: \"", name);
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (c >= 32 && c < 127) fputc(c, stderr);
        else fprintf(stderr, "\\x%02x", c);
    }
    fprintf(stderr, "\"\n");
}

static void fail(const char *what) {
    int e = errno;
    fprintf(stderr, "%s (errno %d)\n", what, e);
    quoted("pty", tty, tty_n);
    quoted("report", said, said_n);
    end_job();
    exit(1);
}

static void expect(int ok, const char *what) {
    if (!ok) fail(what);
}

static void hung(int sig) {
    (void)sig;
    static const char m[] = "hung: an awaited event did not come: ";
    (void)write(STDERR_FILENO, m, sizeof m - 1);
    (void)write(STDERR_FILENO, awaited, strlen(awaited));
    (void)write(STDERR_FILENO, "\nthe report not yet matched:\n", 29);
    (void)write(STDERR_FILENO, said, said_n);
    end_job();
    _exit(2);
}

/* One read of `fd` appended to `buf`: 0 at its end. */
static int more(int fd, char *buf, size_t *n) {
    expect(*n < ROOM, "too much output");
    ssize_t r;
    do r = read(fd, buf + *n, ROOM - *n);
    while (r < 0 && errno == EINTR);
    expect(r >= 0, "read");
    *n += (size_t)r;
    return r > 0;
}

/* Waits for `needle` in `buf`, then drops everything through it. */
static void await(int fd, char *buf, size_t *n, const char *needle) {
    size_t len = strlen(needle);
    awaited = needle;
    for (;;) {
        char *at = memmem(buf, *n, needle, len);
        if (at) {
            size_t used = (size_t)(at - buf) + len;
            memmove(buf, buf + used, *n - used);
            *n -= used;
            awaited = "a stop or an end";
            return;
        }
        if (!more(fd, buf, n)) fail(needle);
    }
}

static void await_tty(const char *needle) { await(master, tty, &tty_n, needle); }
static void await_said(const char *line) { await(report[0], said, &said_n, line); }

/* Takes what the pty holds now, without waiting. */
static void drain_keeping(void) {
    struct pollfd p = {master, POLLIN, 0};
    while (poll(&p, 1, 0) == 1 && (p.revents & POLLIN))
        if (!more(master, tty, &tty_n)) break;
}

/* `drain_keeping`, then forgets that with what was read before: how many bytes it
 * was. */
static size_t drain(void) {
    drain_keeping();
    size_t n = tty_n;
    tty_n = 0;
    return n;
}

static void make_report(void) {
    expect(pipe(report) == 0, "pipe");
    fcntl(report[0], F_SETFD, FD_CLOEXEC);
    fcntl(report[1], F_SETFD, FD_CLOEXEC);
}

/* Starts the job, suspended until it is continued, so that it has the foreground
 * (where a scenario gives it that) before it touches the terminal. */
static void start_argv(char *const argv[], int ttou_ignored, int usr1_blocked) {
    posix_spawn_file_actions_t fa;
    posix_spawnattr_t at;
    sigset_t defaults, mask;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, slave, 0);
    posix_spawn_file_actions_adddup2(&fa, slave, 1);
    posix_spawn_file_actions_adddup2(&fa, report[1], 2);
    sigfillset(&defaults);
    sigdelset(&defaults, SIGKILL);
    sigdelset(&defaults, SIGSTOP);
    sigemptyset(&mask);
    if (usr1_blocked) sigaddset(&mask, SIGUSR1);
    if (ttou_ignored) { /* ignored, as inherited from this process, and blocked */
        sigdelset(&defaults, SIGTTOU);
        sigaddset(&mask, SIGTTOU);
    }
    posix_spawnattr_init(&at);
    posix_spawnattr_setpgroup(&at, 0);
    posix_spawnattr_setsigdefault(&at, &defaults);
    posix_spawnattr_setsigmask(&at, &mask);
    posix_spawnattr_setflags(&at, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK |
                                      POSIX_SPAWN_START_SUSPENDED | POSIX_SPAWN_CLOEXEC_DEFAULT);
    errno = posix_spawn(&job, argv[0], &fa, &at, argv, environ);
    expect(errno == 0, "posix_spawn");
}

static void start(const char *tests, const char *mode, int ttou_ignored) {
    char *argv[] = {(char *)tests, "term-job", (char *)mode, NULL};
    start_argv(argv, ttou_ignored, 0);
}

static void cont(void) { expect(kill(-job, SIGCONT) == 0, "SIGCONT"); }

/* Gives the job the foreground and continues it, as `fg` does. */
static void fg(void) {
    expect(tcsetpgrp(slave, job) == 0, "tcsetpgrp to the job");
    cont();
}

static void entered(void) {
    await_said("ready\n");
    await_tty(ENTER);
}

/* The job's next stop or end. */
static int next_status(void) {
    int st;
    pid_t r;
    do r = waitpid(job, &st, WUNTRACED);
    while (r < 0 && errno == EINTR);
    expect(r == job, "waitpid");
    if (!WIFSTOPPED(st)) job = -1;
    return st;
}

static void stopped_by(int sig) {
    int st = next_status();
    if (!WIFSTOPPED(st) || WSTOPSIG(st) != sig) {
        fprintf(stderr, "wanted a stop by %d, got status 0x%x\n", sig, st);
        fail("stop");
    }
}

static void stop(void) {
    expect(kill(job, SIGSTOP) == 0, "SIGSTOP");
    stopped_by(SIGSTOP);
}

/* Takes the terminal from the job, as a shell does after a stop: the foreground,
 * then canonical mode of its own, without echo (so a queued key writes nothing),
 * with `extra` local flags. */
static void take(tcflag_t extra) {
    expect(tcsetpgrp(slave, getpgrp()) == 0, "tcsetpgrp to the shell");
    shell = found;
    shell.c_lflag |= ICANON | extra;
    shell.c_lflag &= ~(tcflag_t)ECHO;
    expect(tcsetattr(slave, TCSANOW, &shell) == 0, "tcsetattr");
}

static void key(char c) { expect(write(master, &c, 1) == 1, "write a key"); }

static struct termios modes_of(int fd) {
    struct termios t;
    expect(tcgetattr(fd, &t) == 0, "tcgetattr");
    return t;
}

static struct termios modes(void) { return modes_of(slave); }

/* The shell's modes still, PENDIN aside, which the kernel sets by itself. */
static void expect_shell_modes(void) {
    struct termios t = modes();
    tcflag_t pending = (tcflag_t)PENDIN;
    expect((t.c_lflag & ~pending) == (shell.c_lflag & ~pending) && t.c_iflag == shell.c_iflag &&
               t.c_oflag == shell.c_oflag,
           "the shell's terminal modes are changed");
}

/* The key queued while the terminal was cooked read after `reenter`: the terminal
 * is raw, and the job's reads left its open file as it was. */
static void read_queued(void) {
    await_said("read k\n");
    expect((modes().c_lflag & ICANON) == 0, "ICANON is clear after reenter");
    /* `slave` is the open file the job's descriptors 0 and 1 are, as a shell's. */
    expect((fcntl(slave, F_GETFL) & O_NONBLOCK) == 0, "the shared open file stays blocking");
}

/* The screen taken again, and the queued key read. */
static void reentered(void) {
    await_tty(AGAIN ENTER);
    await_said("reentered 0\n");
    read_queued();
}

static void quit(void) {
    key('q');
    await_said("read q\n");
    await_tty(LEAVE);
    int st = next_status();
    expect(WIFEXITED(st) && WEXITSTATUS(st) == 0, "the job exits 0");
    expect((modes().c_lflag & (ICANON | ECHO)) == (ICANON | ECHO), "the modes are put back");
}

static void foreground(const char *tests) {
    start(tests, "peek", 0);
    close(report[1]);
    fg();
    entered();
    stop();
    take(0);
    key('k'); /* no newline: a read in canonical mode would wait for one */
    fg();
    await_said("before nothing\n");
    reentered();
    quit();
}

static void background(const char *tests) {
    start(tests, "plain", 1);
    close(report[1]);
    fg();
    entered();
    stop();
    take(0);
    key('k');
    drain();
    cont();
    stopped_by(SIGTTOU);
    expect(drain() == 0, "bytes written in the background");
    expect_shell_modes();
    fg();
    await_tty(AGAIN ENTER);
    await_said("reentered 0\n");
    await_said("ttou ignored, blocked\n");
    read_queued();
    quit();
}

/* The job ends by SIGTERM, the screen left, the shell's modes kept. */
static void died_by_sigterm(void) {
    int st = next_status();
    if (!WIFSIGNALED(st) || WTERMSIG(st) != SIGTERM) {
        fprintf(stderr, "wanted death by SIGTERM, got status 0x%x\n", st);
        fail("SIGTERM");
    }
    /* Ended: what it wrote is in the pty now, so nothing is waited for. */
    drain_keeping();
    expect(memmem(tty, tty_n, LEAVE, strlen(LEAVE)) != NULL, "the screen is not left");
    expect_shell_modes();
}

/* SIGTERM to the job in the background, stopped by SIGTTOU in reenter (`ttou`) or
 * by SIGSTOP before it, as a shell's `kill %1` sends it: SIGTERM, then SIGCONT.
 * TOSTOP makes a write from the background raise SIGTTOU too. */
static void terminated(const char *tests, int ttou) {
    start(tests, "plain", 0);
    close(report[1]);
    fg();
    entered();
    stop();
    take(TOSTOP);
    if (ttou) {
        cont();
        stopped_by(SIGTTOU);
    }
    drain();
    expect(kill(job, SIGTERM) == 0, "SIGTERM");
    cont();
    died_by_sigterm();
}

/* SIGTERM alone to a job that runs in the background, its handler's own case: no
 * stop, no `reenter`. */
static void terminated_running(const char *tests) {
    start(tests, "plain", 0);
    close(report[1]);
    fg();
    entered();
    take(TOSTOP);
    drain();
    expect(kill(job, SIGTERM) == 0, "SIGTERM");
    died_by_sigterm();
}

/* The job's parent, a process of its own here, exits while another group holds the
 * terminal's foreground: the job's group is then orphaned, in the background. */
static void orphan(const char *tests) {
    int up[2], go[2];
    expect(pipe(up) == 0 && pipe(go) == 0, "pipe");
    pid_t parent = fork(); /* this harness has one thread */
    expect(parent >= 0, "fork");
    if (parent == 0) {
        close(go[1]);
        start(tests, "plain", 0);
        if (write(up[1], &job, sizeof job) != sizeof job) _exit(1);
        char c;
        (void)read(go[0], &c, 1); /* until the harness closes its end */
        _exit(0);
    }
    close(report[1]);
    close(up[1]);
    close(go[0]);
    expect(read(up[0], &job, sizeof job) == sizeof job, "the job's pid");
    fg();
    entered();
    take(0);
    drain();
    close(go[1]);
    int st;
    pid_t r;
    do r = waitpid(parent, &st, 0);
    while (r < 0 && errno == EINTR);
    expect(r == parent && WIFEXITED(st) && WEXITSTATUS(st) == 0, "the job's parent exits");
    cont();
    await_said("reentered 5\n"); /* EIO */
    await_said("end\n");
    /* The report's end is the job's, which is no child of this process. */
    while (more(report[0], said, &said_n)) said_n = 0;
    job = -1;
    expect(drain() == 0, "bytes written by an orphaned job");
    expect_shell_modes();
}

/* Ends by one of `a` or `b`, the screen left and the terminal cooked again with
 * the modes it had when the job started. */
static void died_restored(int a, int b) {
    int st = next_status();
    if (!WIFSIGNALED(st) || (WTERMSIG(st) != a && WTERMSIG(st) != b)) {
        fprintf(stderr, "wanted death by %d or %d, got status 0x%x\n", a, b, st);
        fail("signal");
    }
    drain_keeping();
    expect(memmem(tty, tty_n, LEAVE, strlen(LEAVE)) != NULL, "the screen is not left");
    shell = found;
    expect_shell_modes();
}

/* A job whose writes raise SIGPIPE while it ignores it: `reenter` goes through
 * where the last `installHandlers` gave SIGPIPE no handler, and ends the job
 * where it gave it one (`Tests/Main.lean`, "reenter-ignored"). */
static void reenter_ignored(const char *tests) {
    start(tests, "reenter-ignored", 0);
    close(report[1]);
    fg();
    entered();
    await_said("reentered 0\n");
    await_said("again 0\n");
    died_restored(SIGPIPE, SIGPIPE);
}

/* The signals `execResume` blocks. */
static sigset_t held(void) {
    static const int sigs[] = {SIGHUP,  SIGINT,  SIGQUIT,   SIGPIPE, SIGALRM, SIGTERM,
                               SIGXCPU, SIGXFSZ, SIGVTALRM, SIGPROF, SIGUSR1, SIGUSR2};
    sigset_t s;
    sigemptyset(&s);
    for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) sigaddset(&s, sigs[i]);
    return s;
}

/* The jobs started from here on get `lean-posix-exec-signal.dylib` inserted,
 * which is next to `tests`. */
static void insert_library(const char *tests) {
    char lib[1024];
    const char *slash = strrchr(tests, '/');
    expect(slash != NULL, "the tests' directory");
    snprintf(lib, sizeof lib, "%.*s/lean-posix-exec-signal.dylib", (int)(slash - tests), tests);
    expect(setenv("DYLD_INSERT_LIBRARIES", lib, 1) == 0, "setenv");
}

/* The `kqueue` of `installHandlers` fails (`Tests/exec_signal.c`): the first
 * `reenter` makes the one that records, which the second reads, ending the job by
 * the SIGPIPE sent between them while ignored (`Tests/Main.lean`,
 * "reenter-late-kqueue"). */
static void reenter_late_kqueue(const char *tests) {
    insert_library(tests);
    start(tests, "reenter-late-kqueue", 0);
    close(report[1]);
    fg();
    await_said("probe: kqueue refused\n");
    await_said("installed\n");
    entered();
    await_said("reentered 0\n");
    died_restored(SIGPIPE, SIGPIPE);
}

/* SIGTERM, then SIGTERM again before the handler's restore of the mode
 * (`Tests/exec_signal.c`): the handler runs again, which puts the terminal
 * back. */
static void signal_in_restore(const char *tests) {
    insert_library(tests);
    expect(setenv("LEAN_POSIX_TEST_SIGNAL_IN_RESTORE", "15", 1) == 0, "setenv");
    start(tests, "plain", 0);
    close(report[1]);
    fg();
    entered();
    expect(kill(job, SIGTERM) == 0, "SIGTERM");
    await_said("signalled in restore\n");
    died_restored(SIGTERM, SIGTERM);
}

/* SIGTERM to a job that has the handlers and no full screen: it ends the job,
 * nothing written. */
static void term_not_entered(const char *tests) {
    start(tests, "not-entered", 0);
    close(report[1]);
    fg();
    await_said("ready\n");
    expect(kill(job, SIGTERM) == 0, "SIGTERM");
    int st = next_status();
    if (!WIFSIGNALED(st) || WTERMSIG(st) != SIGTERM) {
        fprintf(stderr, "wanted death by SIGTERM, got status 0x%x\n", st);
        fail("SIGTERM");
    }
    expect(drain() == 0, "bytes written");
    shell = found;
    expect_shell_modes();
}

/* SIGTERM, then SIGTERM again during the handler's write of what leaves the
 * screen (`Tests/exec_signal.c`), when its action is the default: the terminal
 * is put back by then. */
static void signal_in_leave(const char *tests) {
    insert_library(tests);
    expect(setenv("LEAN_POSIX_TEST_SIGNAL_IN_LEAVE", "15", 1) == 0, "setenv");
    start(tests, "plain", 0);
    close(report[1]);
    fg();
    entered();
    expect(kill(job, SIGTERM) == 0, "SIGTERM");
    await_said("signalled in leave\n");
    died_restored(SIGTERM, SIGTERM);
}

/* SIGTERM to a job whose stdout is a pipe with no reader and whose SIGPIPE has
 * the handler: the handler's write raises SIGPIPE, whose handler's write raises
 * it again, at its default by then, which ends the job with the terminal put
 * back. By SIGPIPE, as one thread of the job, its first, is given both signals:
 * the harness's SIGTERM and the write's SIGPIPE. */
static void broken_pipe(const char *tests) {
    start(tests, "broken-pipe", 0);
    close(report[1]);
    fg();
    await_said("ready\n");
    expect((modes().c_lflag & ICANON) == 0, "raw in the full screen");
    expect(kill(job, SIGTERM) == 0, "SIGTERM");
    int st = next_status();
    if (!WIFSIGNALED(st) || WTERMSIG(st) != SIGPIPE) {
        fprintf(stderr, "wanted death by SIGPIPE, got status 0x%x\n", st);
        fail("SIGPIPE");
    }
    shell = found;
    expect_shell_modes();
}

/* A build handing its terminal over, as `kind` says: it leaves the terminal raw
 * (not for "cooked", nor for "foreign-entered", whose hand-over holds modes the
 * terminal does not have: ECHO off), puts the hand-over in the environment as
 * c/term.c writes it (the pid and mouse mode zero for the "old" kind, another
 * pid for the "foreign" ones, no hex at all for "malformed"), blocks the signals
 * (not for the "old" and "foreign-pass" kinds),
 * ignores SIGHUP for "carry",
 * raises SIGTERM for the kinds that die of it, so that it is pending across the
 * exec, and executes `tests --resume`, which does what LEAN_POSIX_TEST_NEXT
 * says. */
static int predecessor(const char *kind, const char *tests) {
    int old = !strcmp(kind, "old"), dies = strstr(kind, "term") != NULL;
    int entered = !strcmp(kind, "foreign-entered");
    struct termios as_found = modes_of(STDIN_FILENO), raw = as_found, handed = as_found;
    unsigned char wire[128] = {0};
    char hex[257];
    if (entered) handed.c_lflag &= ~(tcflag_t)ECHO;
    memcpy(wire, &handed, sizeof handed);
    if (!old) {
        uint32_t pid = (uint32_t)getpid() + (strstr(kind, "foreign") ? 1 : 0);
        for (int i = 0; i < 4; i++) wire[120 + i] = (unsigned char)(pid >> (8 * i));
        wire[127] = 2; /* mouse buttons */
    }
    for (int i = 0; i < 128; i++) snprintf(hex + 2 * i, 3, "%02x", wire[i]);
    if (strstr(kind, "malformed")) strcpy(hex, "not a terminal");
    if (!strstr(kind, "cooked") && !entered) {
        cfmakeraw(&raw);
        expect(tcsetattr(STDIN_FILENO, TCSANOW, &raw) == 0, "raw");
    }
    expect(setenv("LEAN_POSIX_TERMIOS", hex, 1) == 0, "setenv");
    expect(setenv("LEAN_POSIX_TEST_NEXT", dies ? "die" : kind, 1) == 0, "setenv");
    if (!old && strcmp(kind, "foreign-pass")) {
        sigset_t s = held();
        expect(sigprocmask(SIG_BLOCK, &s, NULL) == 0, "block");
    }
    if (!strcmp(kind, "carry")) expect(signal(SIGHUP, SIG_IGN) != SIG_ERR, "ignore SIGHUP");
    if (dies) expect(raise(SIGTERM) == 0, "raise");
    char *argv[] = {(char *)tests, "--resume", NULL};
    execv(tests, argv);
    fail("execv");
    return 1;
}

/* A next build with no constructor, which reads the hand-over from its
 * environment: reports how many entries carry it, whose pid it names and its
 * mouse byte, then leaves the full screen and puts back the terminal it
 * carries. */
static int successor(void) {
    const char *h = getenv("LEAN_POSIX_TERMIOS");
    unsigned char wire[128];
    expect(h != NULL && strlen(h) == 256 && strspn(h, "0123456789abcdef") == 256, "a hand-over of 256 hex digits");
    for (int i = 0; i < 128; i++) {
        unsigned v;
        expect(sscanf(h + 2 * i, "%2x", &v) == 1, "hex");
        wire[i] = (unsigned char)v;
    }
    int entries = 0;
    for (char **e = environ; *e; e++) entries += !strncmp(*e, "LEAN_POSIX_TERMIOS=", 19);
    uint32_t pid = 0;
    for (int i = 0; i < 4; i++) pid |= (uint32_t)wire[120 + i] << (8 * i);
    fprintf(stderr, "wire: entries %d, pid %s, mouse %02x\n", entries, pid == (uint32_t)getpid() ? "own" : "other",
            wire[127]);
    struct termios as_found;
    memcpy(&as_found, wire, sizeof as_found);
    expect(write(STDOUT_FILENO, LEAVE, strlen(LEAVE)) == (ssize_t)strlen(LEAVE), "leave");
    expect(tcsetattr(STDIN_FILENO, TCSANOW, &as_found) == 0, "the terminal as handed");
    return 0;
}

static void hand_over_from(const char *self, const char *kind, const char *tests) {
    char *argv[] = {(char *)self, "predecessor", (char *)kind, (char *)tests, NULL};
    start_argv(argv, 0, 0);
    close(report[1]);
    fg();
}

/* The job exits 0, having reported nothing more that was awaited. */
static void exits(void) {
    int st = next_status();
    if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) {
        fprintf(stderr, "wanted exit 0, got status 0x%x\n", st);
        while (said_n < ROOM && more(report[0], said, &said_n)) {}
        fail("exit");
    }
}

/* Exits 0 with the screen left and the modes of the start. */
static void exits_restored(void) {
    exits();
    drain_keeping();
    expect(memmem(tty, tty_n, LEAVE, strlen(LEAVE)) != NULL, "the screen is not left");
    shell = found;
    expect_shell_modes();
}

/* All the job wrote that nothing awaited before is `all`. */
static void expect_rest(const char *all, const char *what) {
    expect(tty_n == strlen(all) && !memcmp(tty, all, tty_n), what);
}

static void enter_twice(const char *tests) {
    start(tests, "enter-twice", 0);
    close(report[1]);
    fg();
    entered();
    await_said("entered 0\n");
    exits_restored();
}

/* All the job wrote is one entry and its leave: a failed `enter` wrote nothing. */
static void expect_one_entry(void) {
    static const char all[] = ENTER LEAVE;
    expect(tty_n == sizeof all - 1 && !memcmp(tty, all, tty_n), "more or less than one entry and its leave written");
}

static void enter_refused(const char *tests) {
    insert_library(tests);
    start(tests, "enter-refused", 0);
    close(report[1]);
    fg();
    await_said("first 1, held 1\n");
    await_said("again 1, held 0\n");
    exits_restored();
    expect_one_entry();
}

static void enter_background(const char *tests) {
    start(tests, "enter-background", 0);
    close(report[1]);
    fg();
    await_said("ready\n");
    stop();
    take(0);
    drain();
    cont();
    stopped_by(SIGTTOU);
    expect(drain() == 0, "bytes written in the background");
    expect_shell_modes();
    fg();
    await_said("entered 1\n");
    await_said("again 0\n");
    exits();
    drain_keeping();
    expect_one_entry();
    /* As found by the entry that went through: the shell's. */
    expect_shell_modes();
}

/* `reenter` into each mouse mode from another: every report `enter` can turn on
 * goes off before the screen and the reports of the new mode. */
static void reenter_modes(const char *tests) {
    static const char all[] = ENTER_MOTION AGAIN SCREEN AGAIN ENTER_MOTION AGAIN ENTER LEAVE;
    start(tests, "reenter-modes", 0);
    close(report[1]);
    fg();
    await_said("entered 0, reentered 0 0 0\n");
    exits();
    drain_keeping();
    expect(tty_n == sizeof all - 1 && !memcmp(tty, all, tty_n), "not all that enter and reenter write, once and in order");
    shell = found;
    expect_shell_modes();
}

/* Every write of `enter` and `reenter` short or interrupted
 * (`Tests/exec_signal.c`): all they write arrives, once and in order, but what
 * leaves a partial sequence in the second `reenter`, whose write fails (EIO). */
static void short_writes(const char *tests) {
    static const char all[] = ENTER MOUSE_OFF ENTER_MOTION AGAIN ENTER MOUSE_OFF ENTER LEAVE;
    insert_library(tests);
    expect(setenv("LEAN_POSIX_TEST_SHORT_WRITES", "1", 1) == 0, "setenv");
    start(tests, "short-writes", 0);
    close(report[1]);
    fg();
    await_said("writes shortened\n");
    await_said("entered 0, again 0, reentered 0 0\n");
    exits();
    drain_keeping();
    expect(tty_n == sizeof all - 1 && !memcmp(tty, all, tty_n), "not all that enter and reenter write, once and in order");
    shell = found;
    expect_shell_modes();
}

/* A handler that leaves the screen during `enter`'s first write and returns
 * (`Tests/exec_signal.c`): nothing of the screen is written after it. */
static void left_in_write(const char *tests) {
    static const char all[] = "\x1b" LEAVE;
    insert_library(tests);
    expect(setenv("LEAN_POSIX_TEST_LEAVE_IN_WRITE", "15", 1) == 0, "setenv");
    start(tests, "left-in-write", 0);
    close(report[1]);
    fg();
    await_said("entered 0\n");
    exits();
    drain_keeping();
    expect(tty_n == sizeof all - 1 && !memcmp(tty, all, tty_n), "written after the screen was left");
    shell = found;
    expect_shell_modes();
}

/* A `leave` on one thread while another is inside `enter`, held after its change
 * of mode (`Tests/exec_signal.c`): it waits for that call to enter the screen
 * whole, then leaves it. */
static void two_threads(const char *tests) {
    insert_library(tests);
    expect(setenv("LEAN_POSIX_TEST_SPAWN_LOCK", "tcsetattr", 1) == 0, "setenv");
    start(tests, "two-threads", 0);
    close(report[1]);
    fg();
    await_said("probe: contended\n");
    await_said("entered 0, left 0\n");
    exits_restored();
    expect_one_entry();
}

/* The job's group put in the background between the change of mode of `enter`
 * and its first write (`Tests/exec_signal.c` stops the job there), as `kind`
 * says. "caught" and "no-restart", SIGTTOU caught, with and without SA_RESTART,
 * under TOSTOP: `enter`, and `reenter` after it, drop what they would write and
 * return. "default": the signal stops the job at each try, and the screen is
 * written once in the foreground. "blocked", "ignored", "no-tostop" and
 * "foreground" (SIGTTOU caught and blocked, ignored, no TOSTOP, or the group left
 * in the foreground): a write interrupted there (made to fail with EINTR) is made
 * again, which goes through. */
static void ttou_write(const char *tests, const char *kind) {
    int drops = !strcmp(kind, "caught") || !strcmp(kind, "no-restart");
    int front = !strcmp(kind, "foreground");
    int retried = front || !strcmp(kind, "blocked") || !strcmp(kind, "ignored") || !strcmp(kind, "no-tostop");
    tcflag_t tostop = !strcmp(kind, "no-tostop") ? 0 : TOSTOP;
    char mode[32];
    snprintf(mode, sizeof mode, "ttou-%s", kind);
    insert_library(tests);
    expect(setenv("LEAN_POSIX_TEST_STOP_AT_WRITE", "1", 1) == 0, "setenv");
    if (retried) expect(setenv("LEAN_POSIX_TEST_EINTR_AFTER_STOP", "1", 1) == 0, "setenv");
    start(tests, mode, 0);
    close(report[1]);
    fg();
    stopped_by(SIGSTOP);
    if (front) { /* TOSTOP alone: the foreground stays the job's */
        struct termios t = modes();
        t.c_lflag |= TOSTOP;
        expect(tcsetattr(slave, TCSANOW, &t) == 0, "TOSTOP");
    } else take(tostop);
    expect(drain() == 0, "bytes written before the first write");
    cont();
    if (!drops && !retried) {
        stopped_by(SIGTTOU);
        cont(); /* in the background still: the write is made again */
        stopped_by(SIGTTOU);
        expect(drain() == 0, "bytes written in the background");
        fg();
    }
    /* Dropped: one try of each sequence, two of `enter`'s and four of `reenter`'s. */
    await_said(drops ? "probe: write 1\nprobe: write 2\nentered 0\n" : "entered 0\n");
    if (drops) {
        stopped_by(SIGTTOU); /* `reenter`'s change of mode */
        fg();
        stopped_by(SIGSTOP);
        take(tostop);
        cont();
        await_said("probe: write 1\nprobe: write 2\nprobe: write 3\nprobe: write 4\nreentered 0\n");
    }
    exits();
    drain_keeping();
    expect_rest(drops ? "" : ENTER, "not what is to be written");
    /* In the foreground no shell took the terminal: the job left it raw. */
    if (!front) expect_shell_modes();
}

/* `leave` in the background: the kernel stops the job in the restore of the
 * mode, which fails (EINTR) once it is continued; the next one, in the
 * foreground, puts back the terminal as found. */
static void leave_background(const char *tests) {
    start(tests, "leave-background", 0);
    close(report[1]);
    fg();
    entered();
    stop();
    take(0);
    drain();
    cont();
    stopped_by(SIGTTOU);
    expect(drain() == 0, "bytes written in the background");
    expect_shell_modes();
    fg();
    await_said("left 4\n"); /* EINTR */
    await_said("again 0\n");
    exits_restored();
    expect_rest(LEAVE, "the interrupted leave wrote");
}

/* The restore of the mode refused with EACCES (`Tests/exec_signal.c`): the
 * `leave` writes nothing; `term`, a signal then leaves the screen and puts the
 * terminal back; else the job's own later `leave`. */
static void leave_refused(const char *tests, int term) {
    insert_library(tests);
    start(tests, term ? "leave-refused-term" : "leave-refused", 0);
    close(report[1]);
    fg();
    entered();
    await_said("left 13\n");
    if (term) {
        expect((modes().c_lflag & ICANON) == 0, "raw after the refused leave");
        expect(drain() == 0, "bytes written by the refused leave");
        expect(kill(job, SIGTERM) == 0, "SIGTERM");
        died_restored(SIGTERM, SIGTERM);
        expect_rest(LEAVE, "more or less than the handler's leave written");
    } else {
        await_said("held 0, entered 0, again 0 0\n");
        exits_restored();
        expect_rest(MOUSE_OFF ENTER LEAVE, "more than the second enter and one leave written");
    }
}

/* The screen handed over after a refused `leave`: nothing is written until the
 * next build leaves it. */
static void leave_refused_exec(const char *tests) {
    insert_library(tests);
    start(tests, "leave-refused-exec", 0);
    close(report[1]);
    fg();
    entered();
    await_said("left 13\n");
    await_said("after-refused: took 0, left 0\n");
    exits_restored();
    expect_rest(LEAVE, "more or less than the next build's leave written");
}

/* A path that ends the job whose restore of the mode is refused: what leaves the
 * screen is written all the same, the last of `rest` (all not yet matched), and
 * the terminal stays raw. */
static void died_leaving_raw(int sig, const char *rest) {
    await_said("restore refused\n");
    int st = next_status();
    if (!WIFSIGNALED(st) || WTERMSIG(st) != sig) {
        fprintf(stderr, "wanted death by %d, got status 0x%x\n", sig, st);
        fail("signal");
    }
    drain_keeping();
    expect_rest(rest, "not the bytes of one leave at the end");
    expect((modes().c_lflag & ICANON) == 0, "raw after the refused restore");
}

/* The first restore of the mode is the handler's. */
static void term_refused(const char *tests) {
    insert_library(tests);
    expect(setenv("LEAN_POSIX_TEST_REFUSE_COOKED", "13", 1) == 0, "setenv");
    start(tests, "plain", 0);
    close(report[1]);
    fg();
    entered();
    expect(kill(job, SIGTERM) == 0, "SIGTERM");
    died_leaving_raw(SIGTERM, LEAVE);
}

/* The first restore of the mode is the one of the `reenter` that ends the job
 * (`reenter_ignored`). */
static void reenter_refused(const char *tests) {
    insert_library(tests);
    expect(setenv("LEAN_POSIX_TEST_REFUSE_COOKED", "13", 1) == 0, "setenv");
    start(tests, "reenter-ignored", 0);
    close(report[1]);
    fg();
    entered();
    await_said("reentered 0\n");
    await_said("again 0\n");
    died_leaving_raw(SIGPIPE, AGAIN ENTER AGAIN ENTER LEAVE);
}

static void handed_scenarios(const char *self, const char *scenario, const char *tests) {
    if (!strcmp(scenario, "handover-term") || !strcmp(scenario, "handover-malformed-term")) {
        hand_over_from(self, scenario + strlen("handover-"), tests);
        if (strstr(scenario, "malformed")) {
            /* The repaired modes are the system's defaults. */
            int st = next_status();
            expect(WIFSIGNALED(st) && WTERMSIG(st) == SIGTERM, "death by SIGTERM");
            drain_keeping();
            expect(memmem(tty, tty_n, LEAVE, strlen(LEAVE)) != NULL, "the screen is not left");
            expect((modes().c_lflag & (ICANON | ECHO)) == (ICANON | ECHO), "cooked");
        } else died_restored(SIGTERM, SIGTERM);
    } else if (!strcmp(scenario, "handover-cooked-term")) {
        /* Not left raw: nothing is taken or written, and the signal is let in. */
        hand_over_from(self, "cooked-term", tests);
        int st = next_status();
        expect(WIFSIGNALED(st) && WTERMSIG(st) == SIGTERM, "death by SIGTERM");
        expect(drain() == 0, "bytes written");
        shell = found;
        expect_shell_modes();
    } else if (!strcmp(scenario, "handover-adopt")) {
        hand_over_from(self, "adopt", tests);
        await_said("first: gone true, took 0 0, entered 0\n");
        await_said("mask []\n");
        await_said("second: gone true, took 0\n");
        await_said("wire: entries 1, pid own, mouse 03\n");
        /* Entering a screen held turns the mode before off first. */
        exits();
        drain_keeping();
        expect(memmem(tty, tty_n, "\x1b[?1000l\x1b[?1049h", 16) != NULL, "the mouse reports are not turned off");
        expect(memmem(tty, tty_n, LEAVE, strlen(LEAVE)) != NULL, "the screen is not left");
        shell = found;
        expect_shell_modes();
    } else if (!strcmp(scenario, "handover-old")) {
        hand_over_from(self, "old", tests);
        await_said("old: gone true, took 0\n");
        await_said("wire: entries 1, pid own, mouse 00\n");
        exits_restored();
    } else if (!strcmp(scenario, "handover-carry")) {
        hand_over_from(self, "carry", tests);
        await_said("hup ign term caught\n");
        await_said("carry: gone true, took 0\n");
        await_said("wire: entries 1, pid own, mouse 02\n");
        exits_restored();
    } else if (!strcmp(scenario, "handover-malformed")) {
        /* The constructor repairs it, and `takeHanded` then finds none. */
        hand_over_from(self, "malformed", tests);
        await_said("malformed: gone true, took 1\n");
        exits();
        drain_keeping();
        expect(memmem(tty, tty_n, LEAVE, strlen(LEAVE)) != NULL, "the screen is not left");
        expect((modes().c_lflag & (ICANON | ECHO)) == (ICANON | ECHO), "cooked");
    } else if (!strcmp(scenario, "handover-leave-refused")) {
        insert_library(tests);
        hand_over_from(self, "leave-refused", tests);
        await_said("leave-refused: took 0, left 13, took 0, left 0, took 1\n");
        exits_restored();
        expect_rest(LEAVE, "more or less than the second leave written");
    } else if (!strcmp(scenario, "handover-foreign")) {
        hand_over_from(self, "foreign", tests);
        await_said("foreign: gone true, blocked true, took 0\n");
        exits_restored();
    } else if (!strcmp(scenario, "handover-foreign-entered")) {
        hand_over_from(self, "foreign-entered", tests);
        await_said("foreign-entered: took 1, left 0\n");
        exits_restored();
    } else if (!strcmp(scenario, "handover-foreign-pass")) {
        hand_over_from(self, "foreign-pass", tests);
        await_said("foreign-pass: exec 2 22, term false\n");
        await_said("mask []\n");
        await_said("foreign-passed: gone true, blocked false, took 0\n");
        exits_restored();
    } else fail("no such scenario");
}

/* One line, `1 ACTION 13 ACTION 18 ACTION blocked N...`, each ACTION dfl, ign or
   caught, and the blocked signals in order. */
static int signal_state(void) {
    static const int asked[] = {SIGHUP, SIGPIPE, SIGTSTP};
    for (size_t i = 0; i < sizeof asked / sizeof asked[0]; i++) {
        struct sigaction a;
        if (sigaction(asked[i], NULL, &a) != 0) return 1;
        printf("%d %s ", asked[i], a.sa_handler == SIG_DFL ? "dfl" : a.sa_handler == SIG_IGN ? "ign" : "caught");
    }
    sigset_t mask;
    if (sigprocmask(SIG_BLOCK, NULL, &mask) != 0) return 1;
    printf("blocked");
    for (int s = 1; s < NSIG; s++)
        if (sigismember(&mask, s) == 1) printf(" %d", s);
    printf("\n");
    return fflush(stdout) != 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "signals")) return signal_state();
    if (argc == 4 && !strcmp(argv[1], "predecessor")) return predecessor(argv[2], argv[3]);
    if (argc == 2 && !strcmp(argv[1], "--resume")) return successor();
    if (argc != 3) {
        fprintf(stderr, "usage: lean-posix-term-job SCENARIO TESTS\n");
        return 2;
    }
    signal(SIGTTOU, SIG_IGN);
    signal(SIGTTIN, SIG_IGN);
    signal(SIGHUP, SIG_IGN);
    signal(SIGALRM, hung);
    alarm(60); /* delay: test deadline: one scenario; its expiry fails it and kills the job */
    expect(getsid(0) == getpid(), "not a session leader");
    char name[128];
    master = posix_openpt(O_RDWR | O_NOCTTY);
    expect(master >= 0 && grantpt(master) == 0 && unlockpt(master) == 0 && ptsname_r(master, name, sizeof name) == 0,
           "a pty");
    slave = open(name, O_RDWR);
    expect(slave >= 0 && ioctl(slave, TIOCSCTTY, 0) == 0, "the controlling terminal");
    fcntl(master, F_SETFD, FD_CLOEXEC);
    fcntl(slave, F_SETFD, FD_CLOEXEC);
    found = modes();
    expect((found.c_lflag & (ICANON | ECHO)) == (ICANON | ECHO), "a new pty is cooked");
    make_report();
    if (!strcmp(argv[1], "foreground")) foreground(argv[2]);
    else if (!strcmp(argv[1], "background")) background(argv[2]);
    else if (!strcmp(argv[1], "enter-twice")) enter_twice(argv[2]);
    else if (!strcmp(argv[1], "enter-refused")) enter_refused(argv[2]);
    else if (!strcmp(argv[1], "two-threads")) two_threads(argv[2]);
    else if (!strcmp(argv[1], "enter-background")) enter_background(argv[2]);
    else if (!strcmp(argv[1], "short-writes")) short_writes(argv[2]);
    else if (!strcmp(argv[1], "reenter-modes")) reenter_modes(argv[2]);
    else if (!strcmp(argv[1], "left-in-write")) left_in_write(argv[2]);
    else if (!strncmp(argv[1], "ttou-", 5)) ttou_write(argv[2], argv[1] + 5);
    else if (!strcmp(argv[1], "leave-background")) leave_background(argv[2]);
    else if (!strcmp(argv[1], "leave-refused")) leave_refused(argv[2], 0);
    else if (!strcmp(argv[1], "leave-refused-term")) leave_refused(argv[2], 1);
    else if (!strcmp(argv[1], "leave-refused-exec")) leave_refused_exec(argv[2]);
    else if (!strcmp(argv[1], "term-refused")) term_refused(argv[2]);
    else if (!strcmp(argv[1], "reenter-refused")) reenter_refused(argv[2]);
    else if (!strcmp(argv[1], "term-ttou")) terminated(argv[2], 1);
    else if (!strcmp(argv[1], "term-stop")) terminated(argv[2], 0);
    else if (!strcmp(argv[1], "term-running")) terminated_running(argv[2]);
    else if (!strcmp(argv[1], "orphan")) orphan(argv[2]);
    else if (!strcmp(argv[1], "reenter-ignored")) reenter_ignored(argv[2]);
    else if (!strcmp(argv[1], "reenter-late-kqueue")) reenter_late_kqueue(argv[2]);
    else if (!strcmp(argv[1], "signal-in-restore")) signal_in_restore(argv[2]);
    else if (!strcmp(argv[1], "term-not-entered")) term_not_entered(argv[2]);
    else if (!strcmp(argv[1], "signal-in-leave")) signal_in_leave(argv[2]);
    else if (!strcmp(argv[1], "broken-pipe")) broken_pipe(argv[2]);
    else if (!strncmp(argv[1], "handover-", 9)) handed_scenarios(argv[0], argv[1], argv[2]);
    else if (!strcmp(argv[1], "exec-old")) {
        start(argv[2], "exec-old", 0);
        close(report[1]);
        fg();
        entered();
        await_said("wire: entries 1, pid own, mouse 02\n");
        exits_restored();
    } else if (!strcmp(argv[1], "exec-failed")) {
        start(argv[2], "exec-failed", 0);
        close(report[1]);
        fg();
        entered();
        await_said("exec 2, env true true, gone true\n");
        await_said("mask []\n");
        await_said("waiting\n");
        expect(kill(job, SIGTERM) == 0, "SIGTERM");
        died_restored(SIGTERM, SIGTERM);
    } else if (!strcmp(argv[1], "exec-mask")) {
        char *job_argv[] = {argv[2], "term-job", "exec-mask", NULL};
        start_argv(job_argv, 0, 1);
        close(report[1]);
        fg();
        await_said("exec 2, usr1 true, term false\n");
        await_said("mask [30]\n");
        await_said("took 1\n");
        exits_restored();
    } else if (!strcmp(argv[1], "exec-pending") || !strcmp(argv[1], "exec-blocked") ||
               !strcmp(argv[1], "exec-handler") || !strcmp(argv[1], "exec-handler-refused")) {
        /* "-refused": the restore of `execResume`, which follows the held one,
         * is refused. */
        int refused = !strcmp(argv[1], "exec-handler-refused");
        insert_library(argv[2]);
        if (refused) expect(setenv("LEAN_POSIX_TEST_REFUSE_COOKED", "13", 1) == 0, "setenv");
        start(argv[2], refused ? "exec-handler" : argv[1], 0);
        close(report[1]);
        fg();
        entered();
        if (refused) {
            await_said("held\n");
            key('k');
            died_leaving_raw(SIGTERM, LEAVE);
        } else if (!strcmp(argv[1], "exec-handler")) {
            await_said("held\n");
            key('k');
            died_restored(SIGTERM, SIGTERM);
        } else if (!strcmp(argv[1], "exec-blocked")) {
            died_restored(SIGUSR1, SIGUSR1);
        } else {
            await_said("pending\n");
            died_restored(SIGTERM, SIGTERM);
        }
        while (more(report[0], said, &said_n)) {}
        /* The pending signal ends the next build, not a failed exec. */
        if (!strcmp(argv[1], "exec-pending"))
            expect(memmem(said, said_n, "returned", 8) == NULL, "the exec failed");
        expect(memmem(said, said_n, "survived", 8) == NULL, "a next build ran main");
    } else if (!strcmp(argv[1], "exec-signal")) {
        /* SIGTERM at whatever point of the failing `execResume`s it falls. */
        start(argv[2], "exec-loop", 0);
        close(report[1]);
        fg();
        entered();
        await_said("looping\n");
        expect(kill(job, SIGTERM) == 0, "SIGTERM");
        died_restored(SIGTERM, SIGTERM);
    } else if (!strcmp(argv[1], "overflow-main") || !strcmp(argv[1], "overflow-worker") ||
               !strcmp(argv[1], "overflow-first-thread")) {
        /* Without LEAN_MAIN_USE_THREAD=0 Lean's `main` is on a thread it made. */
        if (!strcmp(argv[1], "overflow-first-thread")) setenv("LEAN_MAIN_USE_THREAD", "0", 1);
        start(argv[2], !strcmp(argv[1], "overflow-worker") ? "overflow-worker" : "overflow", 0);
        close(report[1]);
        fg();
        entered();
        await_said(!strcmp(argv[1], "overflow-first-thread") ? "first true\n" : "first false\n");
        died_restored(SIGSEGV, SIGBUS);
    } else if (!strcmp(argv[1], "trap")) {
        /* A signal SA_RESETHAND does not reset on macOS, as SIGILL. */
        start(argv[2], "plain", 0);
        close(report[1]);
        fg();
        entered();
        expect(kill(job, SIGTRAP) == 0, "SIGTRAP");
        died_restored(SIGTRAP, SIGTRAP);
    } else fail("no such scenario");
    return 0;
}

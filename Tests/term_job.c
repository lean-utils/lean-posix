/*
 * `lean-posix-term-job SCENARIO TESTS`: what a job-control shell does to a
 * full-screen job, for `lake test` (Tests/Main.lean, `termStops`). It must lead
 * a session with no controlling terminal: it takes a new pty as that terminal,
 * starts `TESTS term-job MODE` on it in a process group of its own, in the
 * foreground, and stops, continues and signals it. Every step waits for an event
 * (bytes on the pty, a line of the job's report on its stderr, a stop or an end
 * from waitpid); a deadline only fails a run that hangs. Exit 0 when the scenario
 * passed, else the failure on stderr.
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

extern char **environ;

#define CANCEL "\x18\x1b\\\x1b[?2026l"
#define ENTER "\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[2J\x1b[?1000h\x1b[?1006h"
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
static void start(const char *tests, const char *mode, int ttou_ignored) {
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
    char *argv[] = {(char *)tests, "term-job", (char *)mode, NULL};
    errno = posix_spawn(&job, tests, &fa, &at, argv, environ);
    expect(errno == 0, "posix_spawn");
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

static struct termios modes(void) {
    struct termios t;
    expect(tcgetattr(slave, &t) == 0, "tcgetattr");
    return t;
}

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
    await_tty(CANCEL ENTER);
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
    await_tty(CANCEL ENTER);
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

int main(int argc, char **argv) {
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
    else if (!strcmp(argv[1], "term-ttou")) terminated(argv[2], 1);
    else if (!strcmp(argv[1], "term-stop")) terminated(argv[2], 0);
    else if (!strcmp(argv[1], "term-running")) terminated_running(argv[2]);
    else if (!strcmp(argv[1], "orphan")) orphan(argv[2]);
    else fail("no such scenario");
    return 0;
}

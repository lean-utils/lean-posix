/*
 * The terminal at stdin and stdout for `Posix.termCtl` (Posix/Term.lean, whose
 * doc comment is the contract): the terminal as found and whether the full
 * screen is entered, in two statics, so the state is process-global, the
 * handler of every signal that ends a process and can be caught, and the read of
 * the terminal that never waits (`Posix.termRead`).
 */
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <termios.h>
#include <unistd.h>

#include <lean/lean.h>

/* The terminal as found, and whether the full screen is entered (so `saved` is
 * to be put back). `on` is read by the signal handler. */
static struct termios saved;
static volatile sig_atomic_t on = 0;

static const char enter_seq[] = "\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[2J";
static const char mouse_seq[] = "\x1b[?1000h\x1b[?1006h";
static const char motion_seq[] = "\x1b[?1003h\x1b[?1006h";
/* Ends what a frame may have been cut in the middle of: a partial escape or
 * control sequence (CAN, then ST) and synchronized output (mode 2026). */
#define CANCEL_SEQ "\x18\x1b\\\x1b[?2026l"
static const char cancel_seq[] = CANCEL_SEQ;
/* After that: mouse reports off, the pointer shape reset (OSC 22), attributes
 * reset, autowrap and the cursor back, the alternate screen left. */
static const char leave_seq[] = CANCEL_SEQ
    "\x1b[?1006l\x1b[?1003l\x1b[?1000l\x1b]22;\x1b\\\x1b[0m\x1b[?7h\x1b[?25h\x1b[?1049l";

/* `LEAN_POSIX_TERMIOS` holds WIRE bytes in lowercase hex, the `struct termios`
 * first and zeros after it. The size is the one every build before this file
 * wrote (its buffer was 16 unsigned longs), kept because a build hands the
 * terminal to the next build it executes, which may be built from either. */
#define WIRE 128
_Static_assert(sizeof(struct termios) <= WIRE, "struct termios fits the hand-over format");

/* The signals that end a process and can be caught. */
static const int ending[] = {
    SIGHUP, SIGINT, SIGQUIT, SIGILL, SIGTRAP, SIGABRT, SIGEMT, SIGFPE, SIGBUS, SIGSEGV,
    SIGSYS, SIGPIPE, SIGALRM, SIGTERM, SIGXCPU, SIGXFSZ, SIGVTALRM, SIGPROF, SIGUSR1, SIGUSR2,
};
#define ENDINGS (sizeof ending / sizeof ending[0])

/* Leaves the full screen if it is entered and, with `restore`, puts the terminal
 * back as found. Async-signal-safe: `write` and `tcsetattr` only. */
static void leave(int restore) {
    if (on) {
        (void)write(STDOUT_FILENO, leave_seq, sizeof leave_seq - 1);
        if (restore) tcsetattr(STDIN_FILENO, TCSANOW, &saved);
        on = 0;
    }
}

static sigset_t only_ttou(void) {
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, SIGTTOU);
    return s;
}

/* Whether this process may change the terminal's modes without being stopped:
 * stdin is not its controlling terminal, or its group holds the foreground. */
static int in_foreground(void) {
    pid_t front = tcgetpgrp(STDIN_FILENO);
    return front < 0 || front == getpgrp();
}

/* Leaves, then dies of `sig` with its default action, the handler having reset
 * itself (SA_RESETHAND) and the signal being unblocked (SA_NODEFER). In the
 * background (stdin is the controlling terminal and another process group holds
 * its foreground) the terminal's modes are another's, so they are left as they
 * are, and SIGTTOU is blocked so that nothing here stops the process instead of
 * ending it (the write, under TOSTOP). `raise` returns only when the signal is
 * ignored or blocked by then; errno is then put back (the mask is, by the return
 * from the handler). A signal arriving while the terminal is restored restores it
 * again before it ends the process. */
static void handler(int sig) {
    int e = errno;
    sigset_t ttou = only_ttou();
    pthread_sigmask(SIG_BLOCK, &ttou, NULL);
    leave(in_foreground());
    raise(sig);
    errno = e;
}

/* A kqueue of this file's own that records the ending signals as they are sent,
 * whichever thread they are then delivered to, a stopped process's included; -1
 * until `watch_posted` made it. */
static int posted = -1;

static void watch_posted(void) {
    if (posted >= 0) return;
    posted = kqueue();
    if (posted < 0) return;
    fcntl(posted, F_SETFD, FD_CLOEXEC);
    struct kevent c[ENDINGS];
    for (size_t i = 0; i < ENDINGS; i++) EV_SET(&c[i], ending[i], EVFILT_SIGNAL, EV_ADD, 0, 0, NULL);
    kevent(posted, c, ENDINGS, NULL, 0, NULL);
}

/* Whether `sig`, sent, ends this process: not blocked here, and either not yet
 * taken by `handler` or taken, which reset it to the default. */
static int ends(int sig) {
    sigset_t mask;
    struct sigaction a;
    if (pthread_sigmask(SIG_BLOCK, NULL, &mask) != 0 || sigismember(&mask, sig)) return 0;
    return sigaction(sig, NULL, &a) == 0 && (a.sa_handler == handler || a.sa_handler == SIG_DFL);
}

/* What `posted` recorded since the last call, into `e`: how many. */
static int take_posted(struct kevent e[ENDINGS]) {
    struct timespec now = {0, 0};
    return posted < 0 ? 0 : kevent(posted, NULL, 0, e, ENDINGS, &now);
}

/* An ending signal sent since the last call ends the process here and now, the
 * screen left: the thread it was delivered to may not have run its handler yet,
 * and this one must not stop the process again before it did. */
static void end_if_sent(void) {
    struct kevent e[ENDINGS];
    int n = take_posted(e);
    for (int i = 0; i < n; i++) {
        int sig = (int)e[i].ident;
        if (!ends(sig)) continue;
        sigset_t ttou = only_ttou(), mask;
        pthread_sigmask(SIG_BLOCK, &ttou, &mask);
        leave(in_foreground());
        signal(sig, SIG_DFL);
        raise(sig);
        pthread_sigmask(SIG_SETMASK, &mask, NULL); /* another thread changed the signal meanwhile */
    }
}

enum mouse { MOUSE_OFF, MOUSE_BUTTONS, MOUSE_MOTION };

static void write_enter(enum mouse mouse) {
    (void)write(STDOUT_FILENO, enter_seq, sizeof enter_seq - 1);
    if (mouse == MOUSE_BUTTONS) (void)write(STDOUT_FILENO, mouse_seq, sizeof mouse_seq - 1);
    if (mouse == MOUSE_MOTION) (void)write(STDOUT_FILENO, motion_seq, sizeof motion_seq - 1);
}

static uint32_t enter_screen(enum mouse mouse) {
    if (tcgetattr(STDIN_FILENO, &saved) != 0) return 1;
    struct termios raw = saved;
    cfmakeraw(&raw);
    on = 1;
    tcsetattr(STDIN_FILENO, TCSANOW, &raw);
    write_enter(mouse);
    return 0;
}

/* `TermOp.reenter`: raw mode again, made from `saved` (the terminal is not read:
 * its modes now may be the shell's), then the screen. The mode comes first, with
 * SIGTTOU at its default and unblocked, so that in the background the kernel stops
 * the process group inside `tcsetattr`, before anything is written, until it is
 * continued; the call then gives EINTR (macOS) and is made again, which goes
 * through in the foreground and stops the group again in the background. Before
 * each call an ending signal sent meanwhile ends the process: the next call could
 * stop it before another thread ran that signal's handler. EIO, an orphaned
 * process group in the background, gives the screen up: nothing is written then or
 * by a later leave. */
static uint32_t reenter_screen(enum mouse mouse) {
    if (!on) return 1;
    struct termios raw = saved;
    cfmakeraw(&raw);
    struct sigaction dfl, before;
    memset(&dfl, 0, sizeof dfl);
    dfl.sa_handler = SIG_DFL;
    sigemptyset(&dfl.sa_mask);
    sigset_t ttou = only_ttou(), mask;
    sigaction(SIGTTOU, &dfl, &before);
    pthread_sigmask(SIG_UNBLOCK, &ttou, &mask);
    watch_posted();
    int e;
    do {
        end_if_sent();
        e = !on ? -1 : tcsetattr(STDIN_FILENO, TCSANOW, &raw) == 0 ? 0 : errno;
    } while (e == EINTR);
    pthread_sigmask(SIG_SETMASK, &mask, NULL);
    sigaction(SIGTTOU, &before, NULL);
    if (e == EIO) on = 0;
    if (e != 0) return e < 0 ? 1 : (uint32_t)e;
    (void)write(STDOUT_FILENO, cancel_seq, sizeof cancel_seq - 1);
    write_enter(mouse);
    return 0;
}

static int hex_digit(char c) {
    return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
}

static uint32_t take_handed(void) {
    const char *h = getenv("LEAN_POSIX_TERMIOS");
    unsigned char wire[WIRE];
    uint32_t r = 1;
    if (h) {
        int n = 0, bad = 0;
        while (!bad && n < WIRE) {
            int hi = hex_digit(h[2 * n]);
            int lo = hi < 0 ? -1 : hex_digit(h[2 * n + 1]);
            if (hi < 0 || lo < 0) bad = 1;
            else wire[n++] = (unsigned char)(hi * 16 + lo);
        }
        if (!bad && !h[2 * n]) {
            memcpy(&saved, wire, sizeof saved);
            on = 1;
            r = 0;
        }
    }
    unsetenv("LEAN_POSIX_TERMIOS");
    return r;
}

static uint32_t hand_over(void) {
    static const char hex[] = "0123456789abcdef";
    unsigned char wire[WIRE] = {0};
    char h[WIRE * 2 + 1];
    memcpy(wire, &saved, sizeof saved);
    for (int i = 0; i < WIRE; i++) {
        h[2 * i] = hex[wire[i] >> 4];
        h[2 * i + 1] = hex[wire[i] & 15];
    }
    h[sizeof h - 1] = 0;
    return on && setenv("LEAN_POSIX_TERMIOS", h, 1) == 0 ? 0 : 1;
}

static void install(void) {
    struct sigaction a;
    memset(&a, 0, sizeof a);
    a.sa_handler = handler;
    sigemptyset(&a.sa_mask);
    a.sa_flags = SA_RESETHAND | SA_NODEFER;
    for (size_t i = 0; i < ENDINGS; i++) sigaction(ending[i], &a, NULL);
    signal(SIGTSTP, SIG_IGN);
    watch_posted();
    struct kevent old[ENDINGS];
    (void)take_posted(old); /* recorded until now: forgotten; a handler ends the process */
}

/* `TermOp.code`'s theorem that no op is a signal's number counts on signals
 * being 1 to 31. */
_Static_assert(NSIG == 32, "signal numbers are 1 to 31");

/* `op` is `TermOp.code` (Posix/Term.lean), the only caller; a signal arrives
 * through `handler`, never here. A number no op encodes does nothing and gives
 * 1. */
LEAN_EXPORT lean_obj_res lean_posix_term_ctl(uint32_t op) {
    uint32_t r = 0;
    if (op == 0) r = enter_screen(MOUSE_BUTTONS);
    else if (op == 1005) r = enter_screen(MOUSE_OFF);
    else if (op == 1006) r = enter_screen(MOUSE_MOTION);
    else if (op == 1007) r = reenter_screen(MOUSE_BUTTONS);
    else if (op == 1008) r = reenter_screen(MOUSE_OFF);
    else if (op == 1009) r = reenter_screen(MOUSE_MOTION);
    else if (op == 1000) leave(1);
    else if (op == 1001) install();
    else if (op == 1002) r = take_handed();
    else if (op == 1003) r = hand_over();
    else if (op == 1004) unsetenv("LEAN_POSIX_TERMIOS");
    else r = 1;
    return lean_io_result_mk_ok(lean_box_uint32(r));
}

/* `termReadRaw`: `Except UInt32 ByteArray`, the bytes of one read of at most `n`
 * or the errno. It reads an open of its own of the terminal at stdin, made
 * non-blocking: O_NONBLOCK on descriptor 0 would be set on the open file the
 * shell shares. The controlling terminal is opened as /dev/tty, which any user the
 * process runs as may open (`tcgetpgrp` succeeds on that terminal only), another
 * terminal by its name. */
LEAN_EXPORT lean_obj_res lean_posix_term_read(size_t n) {
    char name[128];
    lean_object *b = NULL;
    const char *path = "/dev/tty";
    int e = 0;
    if (tcgetpgrp(STDIN_FILENO) < 0) {
        e = ttyname_r(STDIN_FILENO, name, sizeof name);
        path = name;
    }
    if (e == 0) {
        int fd = open(path, O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC);
        if (fd < 0) e = errno;
        else {
            b = lean_alloc_sarray(1, 0, n);
            ssize_t r;
            do r = read(fd, lean_sarray_cptr(b), n);
            while (r < 0 && errno == EINTR);
            if (r < 0) {
                e = errno;
                lean_dec(b);
            } else lean_sarray_set_size(b, (size_t)r);
            close(fd);
        }
    }
    lean_object *res = lean_alloc_ctor(e == 0 ? 1 : 0, 1, 0);
    lean_ctor_set(res, 0, e == 0 ? b : lean_box_uint32((uint32_t)e));
    return lean_io_result_mk_ok(res);
}

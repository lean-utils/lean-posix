/*
 * The terminal at stdin and stdout for `Posix.termCtl` (Posix/Term.lean, whose
 * doc comment is the contract): the terminal as found and whether the full
 * screen is entered, in statics, so the state is process-global, the handler of
 * every signal that ends a process, can be caught and is not ignored, the
 * hand-over of the terminal to the next build (`Posix.execResume`, and the
 * constructor that takes it there), and the read of the terminal that never waits (`Posix.termRead`).
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/ttydefaults.h>
#include <termios.h>
#include <unistd.h>

#include <lean/lean.h>

#include "cstr.h"

/* The errnos Posix/Term.lean writes as numbers. */
_Static_assert(EIO == 5, "EIO is 5");
_Static_assert(ENOTTY == 25, "ENOTTY is 25");
_Static_assert(EWOULDBLOCK == 35, "EWOULDBLOCK is 35");

/* The terminal as found, and whether the full screen is entered (so `saved` is
 * to be put back). `on` is read by the signal handler, on whichever thread: it is
 * stored with release (`set_entered`) after `saved` is written and loaded with
 * acquire (`entered`), so a handler that sees it set by that store reads the
 * `saved` written before it. That orders the publication only: it does not keep
 * `saved` from being written again, once `on` is cleared, while a handler that
 * saw it set still reads it. */
static struct termios saved;
static _Atomic int on = 0;
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "a signal handler may access `on`");

static int entered(void) { return atomic_load_explicit(&on, memory_order_acquire); }
static void set_entered(int v) { atomic_store_explicit(&on, v, memory_order_release); }

/* The signal `handler` is ending the process by, on whichever thread; 0 when it
 * is not running. `Posix.execResume` reads it, so that its `execv` does not cut
 * that short. */
static _Atomic int ending_by = 0;
/* Whether the full screen entered is one taken from a predecessor, whose raw
 * mode is on the terminal now and so is never read into `saved`. */
static int handed = 0;

static const char enter_seq[] = "\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[2J";
static const char mouse_seq[] = "\x1b[?1000h\x1b[?1006h";
static const char motion_seq[] = "\x1b[?1003h\x1b[?1006h";
static const char mouse_off_seq[] = "\x1b[?1006l\x1b[?1003l\x1b[?1000l";
/* Ends what a frame may have been cut in the middle of: a partial escape or
 * control sequence (CAN, then ST) and synchronized output (mode 2026). */
#define CANCEL_SEQ "\x18\x1b\\\x1b[?2026l"
static const char cancel_seq[] = CANCEL_SEQ;
/* After that: mouse reports off, the pointer shape reset (OSC 22), attributes
 * reset, autowrap and the cursor back, the alternate screen left. */
static const char leave_seq[] = CANCEL_SEQ
    "\x1b[?1006l\x1b[?1003l\x1b[?1000l\x1b]22;\x1b\\\x1b[0m\x1b[?7h\x1b[?25h\x1b[?1049l";

/* The environment variable a hand-over travels in. */
#define HANDED "LEAN_POSIX_TERMIOS"

/* `LEAN_POSIX_TERMIOS` holds WIRE bytes in lowercase hex: the `struct termios`
 * first; at WIRE_PID the pid of the process that wrote it, 4 bytes, the lowest
 * first; at WIRE_MOUSE the mouse mode plus 1; zeros elsewhere. A zero pid or
 * mouse byte, as every build before these fields wrote, means unknown. The size
 * is the one every build before this file wrote (its buffer was 16 unsigned
 * longs), kept because a build hands the terminal to the next build it executes,
 * which may be built from either. */
#define WIRE 128
#define WIRE_PID 120
#define WIRE_MOUSE 127
_Static_assert(sizeof(struct termios) <= WIRE_PID, "struct termios fits the hand-over format");

/* The signals that end a process and can be caught. */
static const int ending[] = {
    SIGHUP, SIGINT, SIGQUIT, SIGILL, SIGTRAP, SIGABRT, SIGEMT, SIGFPE, SIGBUS, SIGSEGV,
    SIGSYS, SIGPIPE, SIGALRM, SIGTERM, SIGXCPU, SIGXFSZ, SIGVTALRM, SIGPROF, SIGUSR1, SIGUSR2,
};
#define ENDINGS (sizeof ending / sizeof ending[0])

/* Those of `ending` that come from outside the code that is running, which
 * `Posix.execResume` blocks over its `execv`: never a fault's own signal. */
static const int held[] = {
    SIGHUP, SIGINT, SIGQUIT, SIGPIPE, SIGALRM, SIGTERM, SIGXCPU, SIGXFSZ, SIGVTALRM, SIGPROF, SIGUSR1, SIGUSR2,
};
#define HELDS (sizeof held / sizeof held[0])

static sigset_t held_set(void) {
    sigset_t s;
    sigemptyset(&s);
    for (size_t i = 0; i < HELDS; i++) sigaddset(&s, held[i]);
    return s;
}

/* Leaves the full screen if it is entered and, with `restore`, puts the terminal
 * back as found: 0, or the errno of a failed restore. The screen then stays
 * entered (`on`), so a later call, or a signal in the foreground, restores
 * `saved`, which an `enter` meanwhile does not read again. After a failed restore
 * nothing is written, so the screen is as entered, unless the process is ending
 * (`last`): then what leaves the screen is written all the same, as no later
 * call is sure to. The mode comes before
 * the write: a signal during the write may end the process at once (the one
 * `dying` names, set to its default between the two, or the SIGPIPE a broken
 * pipe raises a second time), and the write may block. `dying`, `handler`'s
 * signal, is 0 for every other caller; it is set to the default only after the
 * call that changes the mode, where `restore` asks for one, so that until then it
 * runs `handler` again. `on` is cleared after the write, so a handler that
 * interrupts it writes the whole sequence again.
 * Async-signal-safe: `write`, `tcsetattr`, `signal` and a lock-free atomic
 * only. */
static int leave(int restore, int dying, int last) {
    if (!entered()) return 0;
    int e = restore && tcsetattr(STDIN_FILENO, TCSANOW, &saved) != 0 ? errno : 0;
    if (e != 0 && !last) return e;
    if (dying != 0) signal(dying, SIG_DFL);
    (void)write(STDOUT_FILENO, leave_seq, sizeof leave_seq - 1);
    if (e == 0) set_entered(0);
    return e;
}

static sigset_t only_ttou(void) {
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, SIGTTOU);
    return s;
}

/* Whether the terminal at `fd` is not this process's controlling terminal, or
 * its group holds the foreground there: for stdin, whether it may change the
 * terminal's modes without being stopped. */
static int in_foreground(int fd) {
    pid_t front = tcgetpgrp(fd);
    return front < 0 || front == getpgrp();
}

/* Leaves, then dies of `sig` with its default action, which `leave` sets between
 * its restore of the mode and its write; with no screen to leave only the call
 * here sets it, which also undoes a `forward` that `execResume` installed before
 * it. Without one the `raise` would run the handler again and again. The
 * signal is unblocked (SA_NODEFER) and its action is not reset as it arrives
 * (no SA_RESETHAND): sent again before the default is set, it runs the handler
 * again, on the same alternate stack when the same thread is given it, which
 * restores the terminal before it ends the process. So does a fault inside the
 * handler before then. In the
 * background (stdin is the controlling terminal and another process group holds
 * its foreground) the terminal's modes are another's, so they are left as they
 * are, and SIGTTOU is blocked so that nothing here stops the process instead of
 * ending it (the write, under TOSTOP). `raise` returns only when the signal is
 * ignored or blocked by then; errno is then put back (the mask is, by the return
 * from the handler). Another signal arriving while the terminal is restored
 * restores it again before it ends the process. */
static void handler(int sig) {
    ending_by = sig;
    int e = errno;
    sigset_t ttou = only_ttou();
    pthread_sigmask(SIG_BLOCK, &ttou, NULL);
    leave(in_foreground(STDIN_FILENO), sig, 1);
    signal(sig, SIG_DFL);
    raise(sig);
    ending_by = 0;
    errno = e;
}

/* A kqueue of this file's own that records, as they are sent, the signals the
 * last `set_handlers` gave `handler` (`caught`, by their index in `ending`),
 * whichever thread they are then delivered to, a stopped process's included; -1
 * until `watch_posted` made it. One it found ignored is not recorded: the kernel
 * records an ignored signal too, and `ends` sees only the action it has later. */
static int posted = -1;
static int caught[ENDINGS];

/* Has `posted` record the signals of `caught` and no other. One change a call:
 * the delete of one not recorded fails (ENOENT), which would leave the changes
 * after it undone. */
static void record_caught(void) {
    for (size_t i = 0; i < ENDINGS; i++) {
        struct kevent c;
        EV_SET(&c, ending[i], EVFILT_SIGNAL, caught[i] ? EV_ADD : EV_DELETE, 0, 0, NULL);
        kevent(posted, &c, 1, NULL, 0, NULL);
    }
}

/* Makes `posted`, unless it is there. */
static void watch_posted(void) {
    if (posted >= 0) return;
    posted = kqueue();
    if (posted < 0) return;
    record_caught();
}

/* Whether `sig`, sent, ends this process: not blocked here, and its action
 * `handler` or the default, which `handler` sets as it ends the process. */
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

/* A recorded signal sent since the last call ends the process here and now, the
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
        leave(in_foreground(STDIN_FILENO), 0, 1);
        signal(sig, SIG_DFL);
        raise(sig);
        pthread_sigmask(SIG_SETMASK, &mask, NULL); /* another thread changed the signal meanwhile */
    }
}

enum mouse { MOUSE_OFF, MOUSE_BUTTONS, MOUSE_MOTION };

/* The mouse mode the full screen was last entered with, plus 1, as the
 * hand-over carries it; 0 when it was taken from a build that did not say. */
static unsigned char mouse_wire = 0;

/* Whether a write to stdout made now would be interrupted by a SIGTTOU that
 * stops nothing, so that making it again would go on for as long as this lasts:
 * stdout's terminal has TOSTOP, this process's group is not in its foreground,
 * and SIGTTOU is caught and not blocked by this thread. At its default the signal
 * stops the group, ignored or blocked it lets the write through. */
static int ttou_refuses(void) {
    struct termios t;
    struct sigaction a;
    sigset_t mask;
    return !in_foreground(STDOUT_FILENO) && tcgetattr(STDOUT_FILENO, &t) == 0 && (t.c_lflag & TOSTOP) &&
           sigaction(SIGTTOU, NULL, &a) == 0 && a.sa_handler != SIG_DFL && a.sa_handler != SIG_IGN &&
           pthread_sigmask(SIG_BLOCK, NULL, &mask) == 0 && !sigismember(&mask, SIGTTOU);
}

/* Writes the `n` bytes at `s`, a sequence of `enter` or `reenter`, to stdout:
 * after a short write, or one a signal interrupted (EINTR), what is left is
 * written, unless `ttou_refuses`, which drops it. Nothing is written once the
 * screen no longer counts as entered (a handler that returned has written what
 * leaves it). Any other failure drops the rest, unreported. */
static void write_screen(const char *s, size_t n) {
    while (n > 0 && entered()) {
        ssize_t w = write(STDOUT_FILENO, s, n);
        if (w == 0 || (w < 0 && (errno != EINTR || ttou_refuses()))) return;
        if (w > 0) {
            s += w;
            n -= (size_t)w;
        }
    }
}

static void write_enter(enum mouse mouse) {
    mouse_wire = (unsigned char)(mouse + 1);
    write_screen(enter_seq, sizeof enter_seq - 1);
    if (mouse == MOUSE_BUTTONS) write_screen(mouse_seq, sizeof mouse_seq - 1);
    if (mouse == MOUSE_MOTION) write_screen(motion_seq, sizeof motion_seq - 1);
}

/* While the screen is entered, `saved` is the terminal as first found (or as
 * handed): the mode on it now is raw, so it is not read again. A failed change of
 * mode leaves the screen as it was; `on` is then never set again, as a handler
 * may have left the screen meanwhile. */
static uint32_t enter_screen(enum mouse mouse) {
    int again = entered();
    if (!again) {
        if (tcgetattr(STDIN_FILENO, &saved) != 0) return 1;
        handed = 0;
    }
    struct termios raw = saved;
    cfmakeraw(&raw);
    if (!again) set_entered(1); /* before the change, so that a signal during it puts `saved` back */
    if (tcsetattr(STDIN_FILENO, TCSANOW, &raw) != 0) {
        if (!again) set_entered(0);
        return 1;
    }
    set_entered(1);
    /* Entered already: the reports of the mode before go off first. */
    if (again) write_screen(mouse_off_seq, sizeof mouse_off_seq - 1);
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
    if (!entered()) return 1;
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
        e = !entered() ? -1 : tcsetattr(STDIN_FILENO, TCSANOW, &raw) == 0 ? 0 : errno;
    } while (e == EINTR);
    pthread_sigmask(SIG_SETMASK, &mask, NULL);
    sigaction(SIGTTOU, &before, NULL);
    if (e == EIO) set_entered(0);
    if (e != 0) return e < 0 ? 1 : (uint32_t)e;
    write_screen(cancel_seq, sizeof cancel_seq - 1);
    /* Nothing says the reports of the mode before are off: they go off first. */
    write_screen(mouse_off_seq, sizeof mouse_off_seq - 1);
    write_enter(mouse);
    return 0;
}

static int hex_digit(char c) {
    return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
}

/* The WIRE bytes of `h`, when it is exactly their lowercase hex. */
static int parse_wire(const char *h, unsigned char wire[WIRE]) {
    for (int i = 0; i < WIRE; i++) {
        int hi = hex_digit(h[2 * i]);
        int lo = hi < 0 ? -1 : hex_digit(h[2 * i + 1]);
        if (hi < 0 || lo < 0) return 0;
        wire[i] = (unsigned char)(hi * 16 + lo);
    }
    return !h[2 * WIRE];
}

/* Whether `wire` names another process: a pid, and not this one. */
static int foreign(const unsigned char wire[WIRE]) {
    uint32_t pid = 0;
    for (int i = 0; i < 4; i++) pid |= (uint32_t)wire[WIRE_PID + i] << (8 * i);
    return pid != 0 && pid != (uint32_t)getpid();
}

static void take(const unsigned char wire[WIRE]) {
    memcpy(&saved, wire, sizeof saved);
    mouse_wire = wire[WIRE_MOUSE] <= MOUSE_MOTION + 1 ? wire[WIRE_MOUSE] : 0;
    handed = 1;
    set_entered(1);
}

/* Whether the terminal at stdin is one a predecessor left raw and this process
 * may change: a terminal, not in canonical mode, this process in its
 * foreground. */
static int left_raw(void) {
    struct termios t;
    return tcgetattr(STDIN_FILENO, &t) == 0 && !(t.c_lflag & ICANON) && in_foreground(STDIN_FILENO);
}

/* A hand-over that cannot be read holds no terminal as found: when the terminal
 * was left raw, sets the system's default cooked mode flags
 * (<sys/ttydefaults.h>), the control characters and sizes as they are, then
 * leaves the full screen (second, as a write may block). SIGTTOU is blocked, so
 * that a foreground lost meanwhile stops nothing. */
static void repair(void) {
    struct termios t;
    if (!left_raw() || tcgetattr(STDIN_FILENO, &t) != 0) return;
    sigset_t ttou = only_ttou(), mask;
    pthread_sigmask(SIG_BLOCK, &ttou, &mask);
    t.c_iflag = TTYDEF_IFLAG | (t.c_iflag & IUTF8);
    t.c_oflag = TTYDEF_OFLAG;
    t.c_lflag = TTYDEF_LFLAG;
    tcsetattr(STDIN_FILENO, TCSANOW, &t);
    (void)write(STDOUT_FILENO, leave_seq, sizeof leave_seq - 1);
    pthread_sigmask(SIG_SETMASK, &mask, NULL);
}

/* The hand-over this process holds, when `holding`: the one `hand_over` made for
 * the next build, or the one this build was started with and has not taken, which
 * the constructor copied. It is here and not in the environment, which nothing
 * after the constructor writes: another thread may be reading it (a spawn).
 * Under `handover_lock`. */
static pthread_mutex_t handover_lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned char handover[WIRE];
static int holding = 0;

static void hold(const unsigned char wire[WIRE]) {
    pthread_mutex_lock(&handover_lock);
    memcpy(handover, wire, WIRE);
    holding = 1;
    pthread_mutex_unlock(&handover_lock);
}

/* Whether a hand-over is held, into `wire`; with `drop`, held no longer. */
static int held_handover(unsigned char wire[WIRE], int drop) {
    pthread_mutex_lock(&handover_lock);
    int there = holding;
    if (there) memcpy(wire, handover, WIRE);
    if (drop) holding = 0;
    pthread_mutex_unlock(&handover_lock);
    return there;
}

static void drop_handover(void) {
    unsigned char wire[WIRE];
    (void)held_handover(wire, 1);
}

/* Drops the hand-over held unless it is another process's. No call makes the one
 * held another process's (`hand_over` names this one; only the constructor, before
 * any other thread, and a `fork` leave such a one), so none appears between the
 * two calls. */
static void drop_unless_foreign(void) {
    unsigned char wire[WIRE];
    if (held_handover(wire, 0) && !foreign(wire)) drop_handover();
}

/* 0 when the full screen held was taken from a predecessor, by the constructor
 * or an earlier call, or is taken now from the hand-over held. While the screen
 * is entered nothing is copied, as `handler` may be reading `saved`: one taken
 * already drops the hand-over held; one this process entered refuses it, which
 * stays held. */
static uint32_t take_handed(void) {
    if (entered()) {
        if (!handed) return 1;
        drop_handover();
        return 0;
    }
    unsigned char wire[WIRE];
    if (!held_handover(wire, 1)) return 1;
    take(wire);
    return 0;
}

/* The room `NAME=hex` of a hand-over takes, its NUL included. */
#define ENTRY (sizeof HANDED + 2 * WIRE + 1)

static void handed_entry(const unsigned char wire[WIRE], char entry[ENTRY]) {
    static const char hex[] = "0123456789abcdef";
    memcpy(entry, HANDED "=", sizeof HANDED);
    char *h = entry + sizeof HANDED;
    for (int i = 0; i < WIRE; i++) {
        h[2 * i] = hex[wire[i] >> 4];
        h[2 * i + 1] = hex[wire[i] & 15];
    }
    h[2 * WIRE] = 0;
}

/* The process's environment with `entry` in place of any entry of its name, for
 * one `execve`: the caller frees the array, not its strings. */
static char **environment_with(char *entry) {
    extern char **environ;
    size_t n = 0;
    while (environ[n]) n++;
    char **e = malloc((n + 2) * sizeof(char *));
    if (!e) lean_internal_panic_out_of_memory();
    size_t k = 0;
    for (size_t j = 0; j < n; j++)
        if (strncmp(environ[j], HANDED "=", sizeof HANDED) != 0) e[k++] = environ[j];
    e[k++] = entry;
    e[k] = NULL;
    return e;
}

static uint32_t hand_over(void) {
    if (!entered()) return 1;
    unsigned char wire[WIRE] = {0};
    uint32_t pid = (uint32_t)getpid();
    memcpy(wire, &saved, sizeof saved);
    for (int i = 0; i < 4; i++) wire[WIRE_PID + i] = (unsigned char)(pid >> (8 * i));
    wire[WIRE_MOUSE] = mouse_wire;
    hold(wire);
    return 0;
}

/* An alternate signal stack for the calling thread, unless it has one (every
 * thread of Lean's does), so that the handler of a stack overflow has a stack to
 * run on. Never freed. Without memory for it the thread goes without. */
static void ensure_altstack(void) {
    stack_t s;
    if (sigaltstack(NULL, &s) != 0 || !(s.ss_flags & SS_DISABLE)) return;
    memset(&s, 0, sizeof s);
    s.ss_sp = malloc(SIGSTKSZ);
    s.ss_size = SIGSTKSZ;
    if (s.ss_sp && sigaltstack(&s, NULL) != 0) free(s.ss_sp);
}

static void set_handlers(void) {
    struct sigaction a;
    ensure_altstack();
    memset(&a, 0, sizeof a);
    a.sa_handler = handler;
    sigemptyset(&a.sa_mask);
    a.sa_flags = SA_NODEFER | SA_ONSTACK;
    /* One found ignored stays ignored, for this process and, past an exec, for
     * the next program. */
    for (size_t i = 0; i < ENDINGS; i++) {
        struct sigaction found;
        int ignored = sigaction(ending[i], NULL, &found) == 0 && found.sa_handler == SIG_IGN;
        caught[i] = !ignored && sigaction(ending[i], &a, NULL) == 0;
    }
    signal(SIGTSTP, SIG_IGN);
    if (posted >= 0) record_caught();
    else watch_posted();
    struct kevent old[ENDINGS];
    (void)take_posted(old); /* recorded until now: forgotten; a handler ends the process */
}

static void unblock_held(void) {
    sigset_t s = held_set();
    pthread_sigmask(SIG_UNBLOCK, &s, NULL);
}

/* In the next build, before Lean's runtime starts and while this is the only
 * thread, so that every later one inherits the mask left here. The variable is
 * copied and always unset, so that no later reader or child sees it. A hand-over
 * this process's pid wrote, or one that names none: the terminal left raw is
 * taken and the handlers installed; one this process may not take (`left_raw`)
 * is held for `take_handed`. One that cannot be read is repaired. Then, in each
 * of those cases, the signals the predecessor may have blocked are unblocked:
 * one that arrived meanwhile is delivered here. Another process's hand-over (a
 * child that inherited the variable) is held for `take_handed` and nothing else
 * is done, as with no variable. */
__attribute__((constructor)) static void take_at_start(void) {
    const char *h = getenv(HANDED);
    if (!h) return;
    unsigned char wire[WIRE];
    int readable = parse_wire(h, wire);
    unsetenv(HANDED);
    if (!readable) repair();
    else {
        if (foreign(wire)) {
            hold(wire);
            return;
        }
        if (left_raw()) {
            take(wire);
            set_handlers();
        } else hold(wire);
    }
    unblock_held();
}

/* The thread in `execv` while `forward` is installed; one such thread at a time,
 * under `exec_lock`. */
static _Atomic(pthread_t) exec_thread;
static pthread_mutex_t exec_lock = PTHREAD_MUTEX_INITIALIZER;

/* A signal another thread was given while `exec_thread` holds the set blocked,
 * sent on to it, where it stays pending across `execv`. */
static void forward(int sig) {
    int e = errno;
    if (pthread_kill(atomic_load(&exec_thread), sig) != 0) raise(sig);
    errno = e;
}

/* `Posix.execResume`: the errno of a failed exec. A hand-over held goes to the
 * successor in an environment of the `execve`'s own, this process's unchanged;
 * without one this is `execv`. Another process's hand-over is passed on as
 * without `takes`, nothing blocked and nothing dropped: the successor's
 * constructor holds it and unblocks nothing. With `takes`, and any other
 * hand-over held, the successor unblocks `held`, so it is blocked
 * here: a signal then stays pending until the successor has taken the terminal.
 * The mask is this thread's only, and the process's first thread, which Lean
 * leaves waiting, would be given the signal instead; so each of `held` that would
 * end the process (the default, or `handler`) goes to `forward` meanwhile. Not
 * one this thread had blocked before: sent on here by a call that then fails, it
 * would stay pending for ever, so it keeps its action, and a successful `execv`
 * may cut that short. When `handler` is already
 * running on another thread, the process ends here, as it was about to: the
 * `execv` would stop it halfway. */
LEAN_EXPORT lean_obj_res lean_posix_exec_resume(b_lean_obj_arg path, uint8_t takes) {
    if (has_nul(path)) {
        /* Refused as a failed `execv` is left: with `takes`, no hand-over held
         * but another process's. */
        if (takes) {
            pthread_mutex_lock(&exec_lock);
            drop_unless_foreign();
            pthread_mutex_unlock(&exec_lock);
        }
        return lean_io_result_mk_ok(lean_box_uint32(EINVAL));
    }
    const char *p = lean_string_cstr(path);
    char *const a[] = {(char *)p, "--resume", NULL};
    if (takes) pthread_mutex_lock(&exec_lock);
    /* Read under the lock: another call's failure drops it. */
    unsigned char wire[WIRE];
    int there = held_handover(wire, 0);
    if (takes && (!there || foreign(wire))) {
        pthread_mutex_unlock(&exec_lock);
        takes = 0;
    }
    if (!there) {
        execv(p, a);
        return lean_io_result_mk_ok(lean_box_uint32((uint32_t)errno));
    }
    char entry[ENTRY];
    handed_entry(wire, entry);
    char **env = environment_with(entry);
    if (!takes) {
        execve(p, a, env);
        int e = errno;
        free(env);
        return lean_io_result_mk_ok(lean_box_uint32((uint32_t)e));
    }
    sigset_t set = held_set(), mask;
    pthread_sigmask(SIG_BLOCK, &set, &mask);
    atomic_store(&exec_thread, pthread_self());
    struct sigaction f, before[HELDS];
    int forwarded[HELDS] = {0};
    memset(&f, 0, sizeof f);
    f.sa_handler = forward;
    sigfillset(&f.sa_mask);
    f.sa_flags = SA_RESTART;
    for (size_t i = 0; i < HELDS; i++)
        if (!sigismember(&mask, held[i]) && sigaction(held[i], NULL, &before[i]) == 0 &&
            (before[i].sa_handler == handler || before[i].sa_handler == SIG_DFL))
            forwarded[i] = sigaction(held[i], &f, NULL) == 0;
    /* From here no `handler` starts for a signal sent to `forward`. */
    int by = atomic_load(&ending_by);
    if (by) {
        sigset_t ttou = only_ttou();
        pthread_sigmask(SIG_BLOCK, &ttou, NULL);
        leave(in_foreground(STDIN_FILENO), 0, 1);
        signal(by, SIG_DFL);
        sigset_t one;
        sigemptyset(&one);
        sigaddset(&one, by);
        pthread_sigmask(SIG_UNBLOCK, &one, NULL);
        raise(by);
    }
    execve(p, a, env);
    int e = errno;
    for (size_t i = 0; i < HELDS; i++)
        if (forwarded[i]) sigaction(held[i], &before[i], NULL);
    drop_handover();
    free(env);
    /* Last: a pending signal is delivered now, to the disposition put back. */
    pthread_sigmask(SIG_SETMASK, &mask, NULL);
    pthread_mutex_unlock(&exec_lock);
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)e));
}

/* `TermOp.code`'s theorem that no op is a signal's number counts on signals
 * being 1 to 31. */
_Static_assert(NSIG == 32, "signal numbers are 1 to 31");

/* One `lean_posix_term_ctl` at a time: its ops read and write `saved`, `on`,
 * `handed`, `mouse_wire`, `posted` and `caught` and change SIGTTOU's action
 * (`reenter`). Held over the dispatch, so over its writes and over the change of
 * mode in which a background `reenter` is stopped; another thread's op waits as
 * long. No signal path takes it (`handler`, `forward`, and `leave` and
 * `end_if_sent` take nothing), so an ending signal still ends the process while
 * it is held; neither do `execResume`, which has `exec_lock`, and the
 * constructor, which runs while this is the only thread. Taken before
 * `handover_lock`, never inside it. */
static pthread_mutex_t ctl_lock = PTHREAD_MUTEX_INITIALIZER;

/* `op` is `TermOp.code` (Posix/Term.lean), the only caller; a signal arrives
 * through `handler`, never here. A number no op encodes does nothing and gives
 * 1. */
LEAN_EXPORT lean_obj_res lean_posix_term_ctl(uint32_t op) {
    uint32_t r = 0;
    pthread_mutex_lock(&ctl_lock);
    if (op == 0) r = enter_screen(MOUSE_BUTTONS);
    else if (op == 1005) r = enter_screen(MOUSE_OFF);
    else if (op == 1006) r = enter_screen(MOUSE_MOTION);
    else if (op == 1007) r = reenter_screen(MOUSE_BUTTONS);
    else if (op == 1008) r = reenter_screen(MOUSE_OFF);
    else if (op == 1009) r = reenter_screen(MOUSE_MOTION);
    else if (op == 1000) {
        r = (uint32_t)leave(1, 0, 0);
        if (r == 0) handed = 0;
    }
    else if (op == 1001) set_handlers();
    else if (op == 1002) r = take_handed();
    else if (op == 1003) r = hand_over();
    else if (op == 1004) drop_handover();
    else r = 1;
    pthread_mutex_unlock(&ctl_lock);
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
    /* macOS refuses a longer read with EINVAL. */
    if (n > INT_MAX) n = INT_MAX;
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

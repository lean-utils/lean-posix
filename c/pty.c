/*
 * The pty bindings of Posix/Pty.lean, whose doc comments are the contract:
 * `struct termios`, `struct winsize` and every constant come from the SDK's
 * headers.
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>
#include <util.h>

#include <lean/lean.h>

/* The errnos Posix/Pty.lean writes as numbers. */
_Static_assert(EBADF == 9, "EBADF is 9");
_Static_assert(EINVAL == 22, "EINVAL is 22");
_Static_assert(EMFILE == 24, "EMFILE is 24");
_Static_assert(ENOTTY == 25, "ENOTTY is 25");
_Static_assert(ERANGE == 34, "ERANGE is 34");

static lean_object *pair(uint32_t a, uint32_t b) {
    lean_object *p = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(p, 0, lean_box_uint32(a));
    lean_ctor_set(p, 1, lean_box_uint32(b));
    return p;
}

/* `openPtyRaw`: the master and the slave, or 0x80000000 or-ed with the errno of
 * the step that failed and 0, nothing left open. */
LEAN_EXPORT lean_obj_res lean_posix_open_pty(void) {
    struct termios t;
    char name[128];
    int s = -1;
    int m = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (m < 0) return lean_io_result_mk_ok(pair(0x80000000u | (uint32_t)errno, 0));
    /* Raw from the new slave's own attributes, so its speeds and its control
     * characters but VMIN and VTIME stay the system's. */
    if (grantpt(m) != 0 || unlockpt(m) != 0 || ptsname_r(m, name, sizeof name) != 0 ||
        (s = open(name, O_RDWR | O_NOCTTY | O_CLOEXEC)) < 0 || tcgetattr(s, &t) != 0 ||
        (cfmakeraw(&t), tcsetattr(s, TCSAFLUSH, &t)) != 0) {
        uint32_t e = (uint32_t)errno;
        if (s >= 0) close(s);
        close(m);
        return lean_io_result_mk_ok(pair(0x80000000u | e, 0));
    }
    return lean_io_result_mk_ok(pair((uint32_t)m, (uint32_t)s));
}

LEAN_EXPORT lean_obj_res lean_posix_tty_name(uint32_t fd) {
    char name[PATH_MAX];
    /* It returns the errno. */
    int e = ttyname_r((int)fd, name, sizeof name);
    lean_object *r = lean_alloc_ctor(e == 0 ? 1 : 0, 1, 0);
    lean_ctor_set(r, 0, e == 0 ? lean_mk_string(name) : lean_box_uint32((uint32_t)e));
    return lean_io_result_mk_ok(r);
}

/* `loginTtyRaw`: 0, or 0x80000000 or-ed with the errno. */
LEAN_EXPORT lean_obj_res lean_posix_login_tty(uint32_t fd) {
    return lean_io_result_mk_ok(lean_box_uint32(login_tty((int)fd) == 0 ? 0u : 0x80000000u | (uint32_t)errno));
}

LEAN_EXPORT lean_obj_res lean_posix_win_size(void) {
    struct winsize w = {0};
    int ok = ioctl(STDOUT_FILENO, TIOCGWINSZ, &w) == 0 && w.ws_row > 0 && w.ws_col > 0;
    return lean_io_result_mk_ok(pair(ok ? w.ws_row : 24, ok ? w.ws_col : 80));
}

LEAN_EXPORT lean_obj_res lean_posix_win_size_raw(uint32_t fd) {
    struct winsize w = {0};
    uint64_t r = ioctl((int)fd, TIOCGWINSZ, &w) == 0 ? ((uint64_t)w.ws_row << 16) | w.ws_col
                                                     : (1ull << 63) | (uint32_t)errno;
    return lean_io_result_mk_ok(lean_box_uint64(r));
}

LEAN_EXPORT lean_obj_res lean_posix_set_win_size(uint32_t fd, uint32_t rows, uint32_t cols) {
    struct winsize w = {0};
    /* `struct winsize` holds each in an unsigned short. */
    if (rows > USHRT_MAX || cols > USHRT_MAX) return lean_io_result_mk_ok(lean_box_uint32(EINVAL));
    w.ws_row = (unsigned short)rows;
    w.ws_col = (unsigned short)cols;
    return lean_io_result_mk_ok(lean_box_uint32(ioctl((int)fd, TIOCSWINSZ, &w) == 0 ? 0u : (uint32_t)errno));
}

/*
 * The descriptor bindings of Posix/Fd.lean, whose doc comments are the
 * contract: `struct stat`, `struct timeval` and every constant come from the
 * SDK's headers.
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/filio.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

#include <lean/lean.h>

#include "cstr.h"

/* The errnos Posix/Fd.lean writes as numbers. */
_Static_assert(ENOENT == 2, "ENOENT is 2");
_Static_assert(EINTR == 4, "EINTR is 4");
_Static_assert(ENXIO == 6, "ENXIO is 6");
_Static_assert(EBADF == 9, "EBADF is 9");
_Static_assert(EISDIR == 21, "EISDIR is 21");
_Static_assert(EINVAL == 22, "EINVAL is 22");
_Static_assert(EMFILE == 24, "EMFILE is 24");
_Static_assert(ENOTTY == 25, "ENOTTY is 25");
_Static_assert(ESPIPE == 29, "ESPIPE is 29");
_Static_assert(EPIPE == 32, "EPIPE is 32");
_Static_assert(EAGAIN == 35, "EAGAIN is 35");
_Static_assert(EFTYPE == 79, "EFTYPE is 79");

/* `read_from` below takes `INT64_MAX` for the largest `off_t`. */
_Static_assert(sizeof(off_t) == sizeof(int64_t) && (off_t)-1 < 0, "off_t is a signed 64-bit integer");

/* `Except UInt32 α`: `.error` is constructor 0, `.ok` constructor 1. */
static lean_object *except_error(uint32_t e) {
    lean_object *r = lean_alloc_ctor(0, 1, 0);
    lean_ctor_set(r, 0, lean_box_uint32(e));
    return r;
}

static lean_object *except_ok(lean_object *v) {
    lean_object *r = lean_alloc_ctor(1, 1, 0);
    lean_ctor_set(r, 0, v);
    return r;
}

LEAN_EXPORT lean_obj_res lean_posix_dup2(uint32_t from, uint32_t to) {
    return lean_io_result_mk_ok(dup2((int)from, (int)to) < 0 ? except_error((uint32_t)errno)
                                                             : except_ok(lean_box(0)));
}

LEAN_EXPORT lean_obj_res lean_posix_dup_private(uint32_t fd) {
    /* One call: after a `dup`, a spawn in another thread could come before the
       `fcntl` that sets close-on-exec. */
    int d = fcntl((int)fd, F_DUPFD_CLOEXEC, 0);
    return lean_io_result_mk_ok(d < 0 ? except_error((uint32_t)errno)
                                      : except_ok(lean_box_uint32((uint32_t)d)));
}

LEAN_EXPORT lean_obj_res lean_posix_close(uint32_t fd) {
    close((int)fd);
    return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res lean_posix_read(uint32_t fd, size_t n) {
    lean_object *b = lean_alloc_sarray(1, 0, n);
    ssize_t r;
    do r = read((int)fd, lean_sarray_cptr(b), n);
    while (r < 0 && errno == EINTR);
    lean_sarray_set_size(b, r > 0 ? (size_t)r : 0);
    return lean_io_result_mk_ok(b);
}

/* `pread` of at most `n` bytes from `offset`, retried past EINTR. No file holds a byte at the largest
   `off_t` or past it, and a larger offset would be negative as an `off_t`: from
   there it reads nothing, by a read of no bytes at 0, which still fails as a read
   of the descriptor does (a directory's EISDIR). */
static ssize_t read_from(int fd, void *buf, size_t n, uint64_t offset) {
    /* macOS refuses a longer read with EINVAL, and `buf` has no room for one
       (`buffer_for`). */
    if (n > INT_MAX) {
        errno = EINVAL;
        return -1;
    }
    if (offset >= (uint64_t)INT64_MAX) {
        n = 0;
        offset = 0;
    }
    ssize_t r;
    do r = pread(fd, buf, n, (off_t)offset);
    while (r < 0 && errno == EINTR);
    return r;
}

/* The open of a file to `read_from`. Without O_NONBLOCK that of a FIFO waits for
   a writer, and that of a serial line for its carrier. */
static int open_to_read(b_lean_obj_arg path) {
    return open(lean_string_cstr(path), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
}

/* The most to ask of a read of at most `n` bytes at `offset` of the file `st`
   describes: nothing from the largest `off_t` on (`read_from`), of a directory or
   of a FIFO, whose `pread` fails whatever the length; what a regular file holds
   past `offset` by its size; `n` of anything else, such as a device, whose size
   bounds nothing. */
static size_t most_from(const struct stat *st, uint64_t offset, size_t n) {
    if (offset >= (uint64_t)INT64_MAX || S_ISDIR(st->st_mode) || S_ISFIFO(st->st_mode)) return 0;
    if (!S_ISREG(st->st_mode)) return n;
    uint64_t size = (uint64_t)st->st_size;
    uint64_t left = offset < size ? size - offset : 0;
    return left < n ? (size_t)left : n;
}

/* The buffer for `read_from` of `most` bytes: none of them for a read it
   refuses. */
static lean_object *buffer_for(size_t most) {
    return lean_alloc_sarray(1, 0, most > INT_MAX ? 0 : most);
}

LEAN_EXPORT lean_obj_res lean_posix_read_at(b_lean_obj_arg path, uint64_t offset, size_t n) {
    struct stat st;
    lean_object *b = NULL;
    int fd = has_nul(path) ? -1 : open_to_read(path);
    if (fd >= 0) {
        if (fstat(fd, &st) == 0) {
            size_t most = most_from(&st, offset, n);
            b = buffer_for(most);
            ssize_t r = read_from(fd, lean_sarray_cptr(b), most, offset);
            lean_sarray_set_size(b, r > 0 ? (size_t)r : 0);
        }
        close(fd);
    }
    if (b == NULL) b = lean_alloc_sarray(1, 0, 0);
    return lean_io_result_mk_ok(b);
}

static lean_object *pair(lean_object *a, lean_object *b) {
    lean_object *p = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(p, 0, a);
    lean_ctor_set(p, 1, b);
    return p;
}

/* `Except UInt32 (UInt32 × UInt64 × UInt64 × ByteArray)`. */
LEAN_EXPORT lean_obj_res lean_posix_read_file_at_raw(b_lean_obj_arg path, uint64_t offset, size_t n) {
    struct stat st;
    lean_object *res = NULL;
    uint32_t e = 0;
    int nul = has_nul(path);
    int fd = nul ? -1 : open_to_read(path);
    if (fd < 0) e = nul ? EINVAL : (uint32_t)errno;
    else if (fstat(fd, &st) != 0) {
        e = (uint32_t)errno;
        close(fd);
    } else if (S_ISDIR(st.st_mode)) {
        /* Said here, not left to a file system's `pread` of no bytes. */
        e = EISDIR;
        close(fd);
    } else {
        size_t most = most_from(&st, offset, n);
        lean_object *b = buffer_for(most);
        ssize_t r = read_from(fd, lean_sarray_cptr(b), most, offset);
        if (r < 0) {
            e = (uint32_t)errno;
            lean_dec(b);
        }
        close(fd);
        if (r >= 0) {
            lean_sarray_set_size(b, (size_t)r);
            lean_object *p = pair(lean_box_uint32((uint32_t)st.st_dev),
                                  pair(lean_box_uint64((uint64_t)st.st_ino),
                                       pair(lean_box_uint64((uint64_t)st.st_size), b)));
            res = except_ok(p);
        }
    }
    if (res == NULL) res = except_error(e);
    return lean_io_result_mk_ok(res);
}

LEAN_EXPORT lean_obj_res lean_posix_set_nonblocking(uint32_t fd, uint8_t on) {
    /* One call that changes this flag only: F_GETFL then F_SETFL would write back
       flags another changed in between. */
    int v = on;
    return lean_io_result_mk_ok(ioctl((int)fd, FIONBIO, &v) == 0 ? except_ok(lean_box(0))
                                                                  : except_error((uint32_t)errno));
}

LEAN_EXPORT lean_obj_res lean_posix_read_once(uint32_t fd, size_t n) {
    /* Refused here as the kernel refuses it, before a buffer that size. */
    if (n > INT_MAX) return lean_io_result_mk_ok(except_error(EINVAL));
    lean_object *b = lean_alloc_sarray(1, 0, n);
    ssize_t r;
    do r = read((int)fd, lean_sarray_cptr(b), n);
    while (r < 0 && errno == EINTR);
    if (r < 0) {
        uint32_t e = (uint32_t)errno;
        lean_dec(b);
        return lean_io_result_mk_ok(except_error(e));
    }
    lean_sarray_set_size(b, (size_t)r);
    return lean_io_result_mk_ok(except_ok(b));
}

/* `writeOnceRaw`: `Except UInt32 UInt32`, the count at most INT_MAX. */
LEAN_EXPORT lean_obj_res lean_posix_write_once(uint32_t fd, b_lean_obj_arg bytes, size_t offset) {
    size_t size = lean_sarray_size(bytes);
    if (offset > size) return lean_io_result_mk_ok(except_error(EINVAL));
    size_t n = size - offset > INT_MAX ? INT_MAX : size - offset;
    ssize_t r;
    do r = write((int)fd, lean_sarray_cptr(bytes) + offset, n);
    while (r < 0 && errno == EINTR);
    return lean_io_result_mk_ok(r < 0 ? except_error((uint32_t)errno)
                                      : except_ok(lean_box_uint32((uint32_t)r)));
}

LEAN_EXPORT lean_obj_res lean_posix_open_nonblocking(b_lean_obj_arg path) {
    if (has_nul(path)) return lean_io_result_mk_ok(except_error(EINVAL));
    int fd = open(lean_string_cstr(path), O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    return lean_io_result_mk_ok(fd < 0 ? except_error((uint32_t)errno)
                                       : except_ok(lean_box_uint32((uint32_t)fd)));
}

LEAN_EXPORT lean_obj_res lean_posix_drain_now(uint32_t fd) {
    int n = 0;
    if (ioctl((int)fd, FIONREAD, &n) != 0 || n < 0) n = 0;
    lean_object *b = lean_alloc_sarray(1, 0, (size_t)n);
    ssize_t r = 0;
    /* One read: a second one would wait, on a blocking descriptor, for bytes
       another reader took since the FIONREAD. */
    if (n > 0)
        do r = read((int)fd, lean_sarray_cptr(b), (size_t)n);
        while (r < 0 && errno == EINTR);
    lean_sarray_set_size(b, r > 0 ? (size_t)r : 0);
    return lean_io_result_mk_ok(b);
}

LEAN_EXPORT lean_obj_res lean_posix_handle_fd(b_lean_obj_arg h) {
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)fileno((FILE *)lean_get_external_data(h))));
}

LEAN_EXPORT lean_obj_res lean_posix_isatty(uint32_t fd) {
    return lean_io_result_mk_ok(lean_box(isatty((int)fd) == 1));
}

LEAN_EXPORT lean_obj_res lean_posix_strerror(uint32_t e) {
    return lean_io_result_mk_ok(lean_mk_string(strerror((int)e)));
}

LEAN_EXPORT lean_obj_res lean_posix_set_times(b_lean_obj_arg path, uint64_t ms) {
    struct timeval v[2];
    v[0].tv_sec = (time_t)(ms / 1000);
    v[0].tv_usec = (suseconds_t)(ms % 1000) * 1000;
    v[1] = v[0];
    if (has_nul(path)) return lean_io_result_mk_ok(lean_box_uint32(EINVAL));
    return lean_io_result_mk_ok(lean_box_uint32(utimes(lean_string_cstr(path), v) == 0 ? 0u : (uint32_t)errno));
}

/* `appendLine`'s raw result: `Except UInt32 Bool`. */
LEAN_EXPORT lean_obj_res lean_posix_append_line(b_lean_obj_arg path, b_lean_obj_arg bytes) {
    size_t n = lean_sarray_size(bytes);
    uint32_t e = 0;
    int cut = 0;
    if (has_nul(path)) e = EINVAL;
    else if (n > 0) {
        int fd = open(lean_string_cstr(path), O_RDWR | O_APPEND | O_CREAT | O_CLOEXEC, 0666);
        struct stat st;
        if (fd < 0) e = (uint32_t)errno;
        else if (fstat(fd, &st) != 0) e = (uint32_t)errno;
        else if (!S_ISREG(st.st_mode)) e = EFTYPE;
        else if (st.st_size > 0) {
            char last;
            ssize_t r;
            do r = pread(fd, &last, 1, st.st_size - 1);
            while (r < 0 && errno == EINTR);
            if (r < 0) e = (uint32_t)errno;
            else if (r == 0) e = EIO; /* shrunk since the fstat */
            else cut = last != '\n';
        }
        if (fd >= 0 && e == 0) {
            /* One buffer, the newline first when the last line is cut, so that
               a write of it all is one append. */
            char *buf = NULL;
            if (cut) {
                buf = malloc(n + 1);
                if (!buf) lean_internal_panic_out_of_memory();
                buf[0] = '\n';
                memcpy(buf + 1, lean_sarray_cptr(bytes), n);
            }
            const char *p = cut ? buf : (const char *)lean_sarray_cptr(bytes);
            size_t left = cut ? n + 1 : n;
            while (left > 0) {
                ssize_t w = write(fd, p, left);
                if (w > 0) {
                    p += w;
                    left -= (size_t)w;
                } else if (w < 0 && errno == EINTR) continue;
                else {
                    e = w < 0 ? (uint32_t)errno : EIO;
                    break;
                }
            }
            free(buf);
        }
        /* A write's error may come only at the close: said when none came first. */
        if (fd >= 0 && close(fd) != 0 && e == 0) e = (uint32_t)errno;
    }
    return lean_io_result_mk_ok(e != 0 ? except_error(e) : except_ok(lean_box(cut)));
}

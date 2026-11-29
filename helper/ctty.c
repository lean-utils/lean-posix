/*
 * lean-posix-ctty: the helper through which `Posix.trySpawn` starts a program
 * on a controlling terminal (`ctty`), since macOS's posix_spawn has no
 * attribute for one (docs/decisions/0001-ctty-helper.md), or one that records
 * its own identity before it runs (`record`, docs/decisions/0002-spawn-record.md).
 * Lake builds it as the target `lean-posix-ctty`; the library looks for it next
 * to `IO.appPath`.
 *
 * Protocol version 5, which c/spawn.c speaks too:
 *
 *     lean-posix-ctty --lean-posix-ctty-v5 FD GO SETSID CTTY RECORD N PATH... ARG...
 *
 * spawned with the child's stdin, stdout and stderr already in place and the
 * child's environment. FD is the write end of the result pipe and GO the read
 * end of the go pipe, both inherited; SETSID and CTTY are 1 or 0; RECORD is 0 or
 * an inherited descriptor above 2; then N paths to try in order and the
 * program's arguments. It is spawned with SIGPIPE and SIGTSTP at their defaults
 * (POSIX_SPAWN_SETSIGDEF); every other signal is as after any exec (one the
 * caller ignores stays ignored, one it catches is at its default), and the mask
 * is the calling thread's. It ignores SIGPIPE from its start, so that a write
 * with no reader left, to FD or RECORD, is an error it handles and not
 * its end, and puts the default back for its execve's, so the program starts with
 * it; after execve's that all failed it ignores it again. The helper makes FD and
 * GO close-on-exec and writes the greeting `lpctty5\n` to FD; then it calls setsid
 * (if SETSID is 1) and ioctl(0, TIOCSCTTY) (if CTTY is 1); with RECORD, it
 * writes the line `lpr3 PID SID BOOT ABSTIME\n` (its pid, which the program
 * keeps, and its session, in decimal; the boot session's UUID,
 * `kern.bootsessionuuid`; and its start, `ri_proc_start_abstime` of
 * proc_pid_rusage, in decimal: the identity `Posix.processIdentity` gives, which
 * `Posix.SpawnRecord.parse` reads) to RECORD, fsyncs it and closes it, so the
 * program never holds it. The line is proof that it was published, not that the
 * exec happened. Then it waits until the caller is watching for its exec: a byte
 * on GO, GO's end, or the caller's exit or exec (so a program whose caller died is
 * still run); then it execve's each path in turn, as `trySpawn` without ctty tries
 * them. On a failure it writes a record of two native ints, the stage (0 the
 * exec, 3 setsid, 6 the wait for GO, 7 TIOCSCTTY, 9 the identity record) and
 * the errno, and exits 127, the program not run. A successful exec says nothing
 * here: the caller learns of it from the kernel (a kqueue's NOTE_EXEC, which it
 * registers before it writes to GO), and takes an exit without one as a program
 * not run, whether a record is on FD or not.
 * Any other first argument, or a malformed one, is refused with exit status 127,
 * before any greeting, so the library finds a helper of another version by the
 * greeting's absence. The helper writes nothing then: stderr is the child's
 * already, and a write to it could block the helper, and so its caller, before it
 * exits.
 *
 * Single-threaded and linked with libSystem only.
 */
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/event.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <unistd.h>

#define CTTY_MARKER "--lean-posix-ctty-v5"
#define CTTY_GREETING "lpctty5\n"

extern char **environ;

/* A decimal number of at most 9 digits, or -1. */
static long number(const char *s) {
    long n = 0;
    size_t i = 0;
    for (; s[i] && i < 9; i++) {
        if (s[i] < '0' || s[i] > '9') return -1;
        n = n * 10 + (s[i] - '0');
    }
    return i == 0 || s[i] ? -1 : n;
}

static int write_all(int fd, const void *buf, size_t n) {
    size_t put = 0;
    while (put < n) {
        ssize_t r = write(fd, (const char *)buf + put, n - put);
        if (r > 0) put += (size_t)r;
        else if (r < 0 && errno == EINTR) continue;
        else {
            /* A write that takes nothing sets no errno. */
            if (r == 0) errno = EIO;
            return -1;
        }
    }
    return 0;
}

static int flag(const char *s) { return strcmp(s, "0") == 0 || strcmp(s, "1") == 0; }

/* Writes this process's `lpr3 PID SID BOOT ABSTIME\n` to `fd`, fsyncs and closes it: 0, or
   the errno of what failed (`fd` closed in any case). */
static int publish(int fd) {
    struct rusage_info_v0 info;
    char boot[64], line[160];
    size_t n = sizeof boot - 1;
    pid_t pid = getpid(), sid = getsid(0);
    int e = 0;
    if (sid < 0) e = errno;
    else if (sysctlbyname("kern.bootsessionuuid", boot, &n, NULL, 0) != 0
             || proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&info) != 0)
        e = errno != 0 ? errno : EIO;
    if (e == 0) {
        boot[n] = '\0';
        /* Anything but a UUID's 36 characters would make a record nothing reads. */
        if (strlen(boot) != 36) e = EIO;
    }
    if (e == 0) {
        int k = snprintf(line, sizeof line, "lpr3 %d %d %s %llu\n", (int)pid, (int)sid, boot,
                         (unsigned long long)info.ri_proc_start_abstime);
        int r;
        if (write_all(fd, line, (size_t)k) < 0) e = errno;
        else {
            do r = fsync(fd);
            while (r < 0 && errno == EINTR);
            if (r < 0) e = errno;
        }
    }
    if (close(fd) < 0 && e == 0) e = errno;
    return e;
}

/* `kevent` past EINTR. */
static int kevent_retried(int kq, const struct kevent *c, int nc, struct kevent *r, int nr) {
    int got;
    do got = kevent(kq, c, nc, r, nr, NULL);
    while (got < 0 && errno == EINTR);
    return got;
}

/* Waits until the caller says it watches for this process's exec, by a byte on
   `go` or its end, or until the caller exits or executes another program, then closes
   `go`: 0, or the errno. The caller's exit and exec are watched too, since a
   process another thread of it started may hold the pipe's write end, which then
   does not end with them. A caller that is gone already has left this process to
   pid 1. */
static int await_go(int go) {
    pid_t parent = getppid();
    int kq = kqueue();
    if (kq < 0) return errno;
    struct kevent c, r;
    int e = 0, gone = parent == 1;
    EV_SET(&c, (uintptr_t)go, EVFILT_READ, EV_ADD | EV_RECEIPT, 0, 0, NULL);
    if (kevent_retried(kq, &c, 1, &r, 1) != 1) e = errno != 0 ? errno : EIO;
    else if (r.data != 0) e = (int)r.data;
    if (e == 0 && !gone) {
        EV_SET(&c, (uintptr_t)parent, EVFILT_PROC, EV_ADD | EV_RECEIPT, NOTE_EXIT | NOTE_EXEC, 0, NULL);
        if (kevent_retried(kq, &c, 1, &r, 1) != 1) e = errno != 0 ? errno : EIO;
        else if (r.data == ESRCH) gone = 1;
        else if (r.data != 0) e = (int)r.data;
        /* Gone before the watch, whose pid another may have by now. */
        else if (getppid() != parent) gone = 1;
    }
    /* Either event: the caller wrote or closed, or it exited or executed. */
    if (e == 0 && !gone && kevent_retried(kq, NULL, 0, &r, 1) != 1) e = errno != 0 ? errno : EIO;
    close(kq);
    close(go);
    return e;
}

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);
    long fd = argc >= 8 ? number(argv[2]) : -1;
    long go = argc >= 8 ? number(argv[3]) : -1;
    long record = argc >= 8 ? number(argv[6]) : -1;
    long n = argc >= 8 ? number(argv[7]) : -1;
    if (argc < 8 || strcmp(argv[1], CTTY_MARKER) != 0 || fd < 3 || go < 3 || go == fd || n < 0 || n > argc - 8
        || !flag(argv[4]) || !flag(argv[5]) || record < 0 || (record > 0 && record < 3) || record == fd
        || record == go)
        return 127;
    int w = (int)fd;
    if (fcntl(w, F_SETFD, FD_CLOEXEC) < 0 || fcntl((int)go, F_SETFD, FD_CLOEXEC) < 0
        || write_all(w, CTTY_GREETING, 8) < 0)
        return 127;
    int stage = 0, err = 0;
    if (argv[4][0] == '1' && setsid() < 0) {
        stage = 3;
        err = errno;
    }
    if (stage == 0 && argv[5][0] == '1' && ioctl(0, TIOCSCTTY, 0) < 0) {
        stage = 7;
        err = errno;
    }
    if (stage == 0 && record > 0 && (err = publish((int)record)) != 0) stage = 9;
    /* After the record, which a caller's death must not delay. */
    if (stage == 0 && (err = await_go((int)go)) != 0) stage = 6;
    if (stage == 0) {
        char **paths = argv + 8, **args = argv + 8 + n;
        int seen = 0, stop = 0;
        /* Looked up on PATH: the name has no `/`, as in c/spawn.c. */
        int searched = args[0] && !strchr(args[0], '/');
        signal(SIGPIPE, SIG_DFL);
        for (long i = 0; i < n && !stop; i++) {
            execve(paths[i], args, environ);
            if (errno == EACCES) seen = 1;
            else if (errno != ENOENT && errno != ENOTDIR
                     && !(searched && (errno == ELOOP || errno == ENAMETOOLONG))) {
                err = errno;
                stop = 1;
            }
        }
        /* No program: the report below may have no reader left. */
        signal(SIGPIPE, SIG_IGN);
        if (!stop) err = seen ? EACCES : ENOENT;
    }
    int rec[2] = {stage, err};
    write_all(w, rec, sizeof rec);
    return 127;
}

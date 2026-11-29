/*
 * The process bindings of Posix/Process.lean, whose doc comments are the
 * contract: `struct proc_bsdinfo`, `struct rusage`, `struct rusage_info_v0`,
 * `audit_token_t` and every constant come from the SDK's headers, but flavor 17
 * of `proc_pidinfo` and where a token holds its pid and pid version
 * (`uniqid.h`).
 */
#include <errno.h>
#include <libproc.h>
#include <mach/mach.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <unistd.h>

#include <lean/lean.h>

#include "cstr.h"
#include "uniqid.h"

/* The errnos Posix/Process.lean writes as numbers. */
_Static_assert(EPERM == 1, "EPERM is 1");
_Static_assert(ESRCH == 3, "ESRCH is 3");
_Static_assert(EIO == 5, "EIO is 5");
_Static_assert(EINVAL == 22, "EINVAL is 22");
_Static_assert(EAGAIN == 35, "EAGAIN is 35");
_Static_assert(ENOSYS == 78, "ENOSYS is 78");

LEAN_EXPORT lean_obj_res lean_posix_exec(b_lean_obj_arg argv, b_lean_obj_arg what) {
    size_t n = lean_array_size(argv);
    /* An empty `argv` has no `v[0]` for execvp to look up, and a word with a
       NUL byte would reach the program cut at it. */
    int refused = n == 0;
    for (size_t i = 0; i < n && !refused; i++) refused = has_nul(lean_array_get_core(argv, i));
    char **v = refused ? NULL : malloc((n + 1) * sizeof(char *));
    if (v) {
        for (size_t i = 0; i < n; i++) v[i] = (char *)lean_string_cstr(lean_array_get_core(argv, i));
        v[n] = NULL;
        execvp(v[0], v);
    } else {
        errno = refused ? EINVAL : ENOMEM;
    }
    perror(lean_string_cstr(what));
    free(v);
    return lean_io_result_mk_ok(lean_box(0));
}

/* `kill(2)`: 0 or the errno. 0 (the caller's group), -1 (every process the
   caller may signal) and INT32_MIN (no group's negation) are EINVAL and never
   reach the kernel. */
static uint32_t send_signal(int32_t pid, int sig) {
    if (pid == 0 || pid == -1 || pid == INT32_MIN) return EINVAL;
    return kill((pid_t)pid, sig) == 0 ? 0 : (uint32_t)errno;
}

LEAN_EXPORT lean_obj_res lean_posix_kill_now(int32_t pid) {
    return lean_io_result_mk_ok(lean_box_uint32(send_signal(pid, SIGKILL)));
}

LEAN_EXPORT lean_obj_res lean_posix_kill(int32_t pid, uint32_t sig) {
    return lean_io_result_mk_ok(lean_box_uint32(send_signal(pid, (int)sig)));
}

LEAN_EXPORT lean_obj_res lean_posix_alarm(uint32_t seconds) {
    alarm(seconds); /* delay: external deadline: the caller's own, given in seconds */
    return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res lean_posix_default_signals(void) {
    static const int sigs[] = {SIGHUP, SIGINT, SIGQUIT, SIGPIPE, SIGTERM, SIGTSTP};
    for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) signal(sigs[i], SIG_DFL);
    return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res lean_posix_default_pipe(void) {
    signal(SIGPIPE, SIG_DFL);
    return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res lean_posix_process_start_raw(uint32_t pid) {
    struct proc_bsdinfo info;
    uint64_t r;
    /* A short result that sets no errno is EIO, not what an earlier call left. */
    errno = 0;
    if (proc_pidinfo((int)pid, PROC_PIDTBSDINFO, 0, &info, (int)sizeof info) == (int)sizeof info)
        r = info.pbi_start_tvsec * 1000000ull + info.pbi_start_tvusec;
    else {
        int e = errno;
        r = (1ull << 63) | (uint64_t)(e != 0 ? e : EIO);
    }
    return lean_io_result_mk_ok(lean_box_uint64(r));
}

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

LEAN_EXPORT lean_obj_res lean_posix_peak_rss(void) {
    struct rusage ru = {0};
    getrusage(RUSAGE_SELF, &ru);
    return lean_io_result_mk_ok(lean_box_usize((size_t)ru.ru_maxrss));
}

/* proc_listallpids' number of pids, above 0, or -1 with errno. A failure of it
   is 0 with errno (libproc's `proc_listpids`), and a listing names the caller at
   least, so none is a failure too: EIO when it sets no errno. */
static int listed_pids(pid_t *b, int size) {
    errno = 0;
    int n = proc_listallpids(b, size);
    if (n > 0) return n;
    if (errno == 0) errno = EIO;
    return -1;
}

/* Every pid the system has now, in `*out` (malloc'd, the caller frees it):
   their number, or -1 with errno. proc_listallpids takes the buffer's size in
   bytes and gives the number of pids it filled; a buffer it fills is grown
   and the call made again, as processes may have been made meanwhile. */
static int all_pids(pid_t **out) {
    int n = listed_pids(NULL, 0);
    if (n < 0) return -1;
    for (int cap = n * 2 + 64, tries = 0; tries < 16; cap *= 2, tries++) {
        pid_t *b = malloc((size_t)cap * sizeof(pid_t));
        if (!b) lean_internal_panic_out_of_memory();
        int got = listed_pids(b, cap * (int)sizeof(pid_t));
        if (got < 0) {
            int e = errno;
            free(b);
            errno = e;
            return -1;
        }
        if (got < cap) {
            *out = b;
            return got;
        }
        free(b);
    }
    errno = EAGAIN;
    return -1;
}

/* When the process that holds `pid` started (`kinfo_proc`'s `p_starttime`, in
   microseconds), in `*start`: 1; 0 when no process holds the pid; or -1 with
   errno. Read by sysctl, which says it of any process, another user's and one
   running a setuid program too; an exec keeps it. */
static int start_of(pid_t pid, uint64_t *start) {
    int name[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
    struct kinfo_proc info;
    size_t n = sizeof info;
    if (sysctl(name, 4, &info, &n, NULL, 0) != 0) return errno == ESRCH ? 0 : -1;
    if (n == 0) return 0;
    if (n != sizeof info) {
        errno = EIO;
        return -1;
    }
    *start = (uint64_t)info.kp_proc.p_starttime.tv_sec * 1000000ull + (uint64_t)info.kp_proc.p_starttime.tv_usec;
    return 1;
}

/* A member a signal was refused for: its pid, when it started, which tells it
   from a later process that takes the pid, and the errno. */
struct refusal {
    pid_t pid;
    uint64_t start;
    int err;
};

/* Whether `pid` is one of the `n` refused of `ref`, or no process any more: 1;
   0 when it is to be listed; or -1 with errno. */
static int skipped_pid(pid_t pid, const struct refusal *ref, size_t n) {
    uint64_t start = 0;
    int read = 0;
    for (size_t i = 0; i < n; i++) {
        if (ref[i].pid != pid) continue;
        if (!read) {
            read = start_of(pid, &start);
            if (read <= 0) return read < 0 ? -1 : 1;
        }
        if (ref[i].start == start) return 1;
    }
    return 0;
}

/* The live processes of session `sid` but the caller and the `nskip` refused
   processes of `skip`, each once (`kill_round` waits for one exit per entry, and a pid has
   one watch), in `*out` (malloc'd): their number, or -1 with errno. getsid fails
   with ESRCH for a process that has exited (a zombie included), which is no
   member; any other failure of it fails the whole listing. */
static int members(pid_t sid, const struct refusal *skip, size_t nskip, pid_t **out) {
    pid_t *all;
    int n = all_pids(&all);
    if (n < 0) return -1;
    pid_t self = getpid();
    int k = 0;
    for (int i = 0; i < n; i++) {
        pid_t p = all[i];
        if (p <= 0 || p == self) continue;
        int skipped = 0;
        for (int j = 0; j < k && !skipped; j++) skipped = all[j] == p;
        if (skipped) continue;
        pid_t s = getsid(p);
        if (s < 0 && errno == ESRCH) continue;
        if (s >= 0 && s != sid) continue;
        if (s >= 0) skipped = skipped_pid(p, skip, nskip);
        if (s < 0 || skipped < 0) {
            int e = errno;
            free(all);
            errno = e;
            return -1;
        }
        if (!skipped) all[k++] = p;
    }
    *out = all;
    return k;
}

static lean_object *pid_array(const pid_t *p, size_t n) {
    lean_object *a = lean_alloc_array(n, n);
    for (size_t i = 0; i < n; i++) lean_array_set_core(a, i, lean_box_uint32((uint32_t)p[i]));
    return a;
}

/* A session no caller may name: 0 and 1 (launchd's), and the caller's own. */
static int forbidden_session(uint32_t sid) {
    return sid <= 1 || sid > (uint32_t)INT32_MAX || getsid(0) == (pid_t)sid;
}

/* `Except UInt32 (Array UInt32)`. */
LEAN_EXPORT lean_obj_res lean_posix_session_members(uint32_t sid) {
    if (sid == 0 || sid > (uint32_t)INT32_MAX) return lean_io_result_mk_ok(except_error(EINVAL));
    pid_t *m;
    int n = members((pid_t)sid, NULL, 0, &m);
    if (n < 0) return lean_io_result_mk_ok(except_error((uint32_t)errno));
    lean_object *a = pid_array(m, (size_t)n);
    free(m);
    return lean_io_result_mk_ok(except_ok(a));
}

/* `Except UInt32 String`: the boot session's UUID, or the errno. */
LEAN_EXPORT lean_obj_res lean_posix_boot_session_raw(void) {
    char uuid[64];
    size_t n = sizeof uuid - 1;
    if (sysctlbyname("kern.bootsessionuuid", uuid, &n, NULL, 0) != 0)
        return lean_io_result_mk_ok(except_error((uint32_t)errno));
    uuid[n] = '\0';
    /* Anything but a UUID's 36 characters would make a record nothing reads. */
    if (strlen(uuid) != 36) return lean_io_result_mk_ok(except_error(EIO));
    return lean_io_result_mk_ok(except_ok(lean_mk_string(uuid)));
}

/* `Except UInt32 UInt64`: when `pid` started, in the kernel's absolute time
   units (`ri_proc_start_abstime`), a zombie's too, or the errno. `pid` is 1 to
   2^31-1, which the caller makes sure of. */
LEAN_EXPORT lean_obj_res lean_posix_start_abstime_raw(uint32_t pid) {
    struct rusage_info_v0 info;
    if (proc_pid_rusage((int)pid, RUSAGE_INFO_V0, (rusage_info_t *)&info) != 0) {
        int e = errno;
        return lean_io_result_mk_ok(except_error((uint32_t)(e != 0 ? e : EIO)));
    }
    return lean_io_result_mk_ok(except_ok(lean_box_uint64(info.ri_proc_start_abstime)));
}

/* In libproc from macOS 14.2, declared there without an availability
   attribute: weak, so that a program on an older macOS loads, and
   `signalAuditToken` and `killSession` say ENOSYS. */
extern int proc_signal_with_audittoken(audit_token_t *, int) __attribute__((weak_import));

/* The audit token of the task `task` names (a task's port or its name port). */
static kern_return_t token_of(mach_port_t task, audit_token_t *t) {
    mach_msg_type_number_t n = TASK_AUDIT_TOKEN_COUNT;
    kern_return_t kr = task_info(task, TASK_AUDIT_TOKEN, (task_info_t)t, &n);
    if (kr == KERN_SUCCESS && n != TASK_AUDIT_TOKEN_COUNT) kr = KERN_FAILURE;
    return kr;
}

/* What `task_info` says of a name port that stopped being the pid's task's while
   it was asked: seen of a child that execs (docs/decisions/0005-audit-token.md),
   and KERN_TERMINATED, which says the same. */
static int in_passing(kern_return_t kr) {
    return kr == KERN_INVALID_ARGUMENT || kr == MACH_SEND_INVALID_DEST || kr == MIG_SERVER_DIED ||
        kr == KERN_TERMINATED;
}

/* `Except UInt32 ByteArray`, the token's bytes. */
static lean_object *token_ok(const audit_token_t *t) {
    lean_object *a = lean_alloc_sarray(1, sizeof *t, sizeof *t);
    memcpy(lean_sarray_cptr(a), t, sizeof *t);
    return except_ok(a);
}

LEAN_EXPORT lean_obj_res lean_posix_self_audit_token(void) {
    audit_token_t t;
    if (token_of(mach_task_self(), &t) != KERN_SUCCESS) return lean_io_result_mk_ok(except_error(EIO));
    return lean_io_result_mk_ok(token_ok(&t));
}

/* The audit token of the process that has pid `pid` (1 to 2^31-1), in `*t`: 0,
   or an errno. A failure on a pid that getsid still finds live is looked up a
   second time and then reported: EPERM when the name port was refused both
   times, EAGAIN when it was refused once or the port stopped being the task's or
   was never one (an exec or an exit under way), EIO otherwise; ESRCH when getsid
   finds no live process. */
static int pid_token(pid_t pid, audit_token_t *t) {
    int e = 0, refused = 0;
    for (int attempt = 0; attempt < 2; attempt++) {
        mach_port_name_t port = MACH_PORT_NULL;
        kern_return_t kr = task_name_for_pid(mach_task_self(), pid, &port);
        if (kr == KERN_SUCCESS) {
            kr = token_of(port, t);
            if (MACH_PORT_VALID(port)) mach_port_deallocate(mach_task_self(), port);
            if (kr == KERN_SUCCESS) return 0;
            e = in_passing(kr) ? EAGAIN : EIO;
        } else if (kr == KERN_FAILURE) e = ++refused == 2 ? EPERM : EAGAIN;
        else e = EIO;
        if (getsid(pid) < 0 && errno == ESRCH) return ESRCH;
    }
    return e;
}

/* An audit token naming the process that has pid `pid` during the call, built
   from its pid version, for `kill_round` alone and only for one whose token
   `pid_token` was refused (docs/decisions/0015-built-audit-token.md): 1, with
   `*t` the pid and the version and every other word 0 (the kernel finds the
   process by those two); or 0, `*t` untouched, when `proc_pidinfo` gives
   anything but flavor 17's size. */
static int built_token(pid_t pid, audit_token_t *t) {
    struct lean_posix_uniqidentifierinfo info;
    if (proc_pidinfo(pid, LEAN_POSIX_PIDUNIQIDENTIFIERINFO, 0, &info, (int)sizeof info) != (int)sizeof info) return 0;
    memset(t, 0, sizeof *t);
    t->val[LEAN_POSIX_TOKEN_PID] = (uint32_t)pid;
    t->val[LEAN_POSIX_TOKEN_PIDVERSION] = (uint32_t)info.p_idversion;
    return 1;
}

/* `processAuditToken`'s `Except UInt32 ByteArray`. */
LEAN_EXPORT lean_obj_res lean_posix_process_audit_token(uint32_t pid) {
    if (pid == 0 || pid > (uint32_t)INT32_MAX) return lean_io_result_mk_ok(except_error(EINVAL));
    audit_token_t t;
    int e = pid_token((pid_t)pid, &t);
    return lean_io_result_mk_ok(e == 0 ? token_ok(&t) : except_error((uint32_t)e));
}

/* 0 when the signal was sent, or the errno, which the call itself returns. */
LEAN_EXPORT lean_obj_res lean_posix_signal_audit_token(b_lean_obj_arg token, uint32_t sig) {
    audit_token_t t;
    int r;
    if (&proc_signal_with_audittoken == NULL) r = ENOSYS;
    else if (lean_sarray_size(token) != sizeof t || sig == 0 || sig >= NSIG) r = EINVAL;
    else {
        memcpy(&t, lean_sarray_cptr(token), sizeof t);
        r = proc_signal_with_audittoken(&t, (int)sig);
    }
    return lean_io_result_mk_ok(lean_box_uint32((uint32_t)r));
}

/* Drops the watch of `pid` on `kq`; an exit it queued already stays queued,
   and the round's wait passes it by. */
static void unwatch(int kq, pid_t pid) {
    struct kevent c;
    EV_SET(&c, (uintptr_t)pid, EVFILT_PROC, EV_DELETE, 0, 0, NULL);
    kevent(kq, &c, 1, NULL, 0, NULL);
}

/* One round of `killSession` over the members `m`, each pid in it once: when
   each one started is read (for a refusal to name the process, not the pid; read
   before the token, so a pid that passes on in between is tried again), then its
   audit token is taken (or, when macOS refuses it with EPERM, built:
   `built_token`), then its exit is watched on the round's new kqueue, then
   its session is read again, then SIGKILL is sent by that token, never by pid.
   The token is taken before the check, so when the check passes it is the
   checked process's or a dead one's (`AuditToken`): the signal reaches a member
   or nothing. It is taken before the watch too: a signal by it that is sent
   finds its process still holding the pid, so that process held it when the
   watch was made, and the watch is of the process signalled (as far as a token
   names one process, `AuditToken`'s 32 bits of pid version). The round blocks
   until the watch of every member the signal was sent to has said its exit,
   counting each one's once and no other event.

   A pid no process holds at the read of its start, or whose watch fails with
   ESRCH, has exited already and gets no signal. A member is left for the next
   listing, its exit not waited for, when its token's lookup says ESRCH or
   EAGAIN, or the signal says ESRCH: it exited, or it execs or exec'd and lives
   on. A lookup's EPERM whose token cannot be built either, any other errno of
   the lookup (for a member still in the session) or of the signal adds the member to `refused`, a signal's EPERM
   only when the same token gets it twice. The number of processes the signal was
   sent to, or -1 with errno when the kqueue, a watch or the read of a start
   fails otherwise; no member whose watch or read failed is signalled. */
static int kill_round(pid_t sid, const pid_t *m, int n, struct refusal *refused, size_t *nref) {
    int kq = kqueue();
    if (kq < 0) return -1;
    /* 1 for each member whose exit the round still waits for. */
    char *awaited = calloc((size_t)n + 1, 1);
    if (!awaited) lean_internal_panic_out_of_memory();
    int killed = 0, waiting = 0, failed = 0;
    for (int i = 0; i < n && !failed; i++) {
        uint64_t start = 0;
        int there = start_of(m[i], &start);
        if (there < 0) {
            failed = errno;
            break;
        }
        if (there == 0) continue;
        audit_token_t t;
        int e = pid_token(m[i], &t);
        /* Refused: the same order and the same signal by token follow. */
        if (e == EPERM && built_token(m[i], &t)) e = 0;
        /* After the token: see above. */
        struct kevent c, r;
        EV_SET(&c, (uintptr_t)m[i], EVFILT_PROC, EV_ADD | EV_RECEIPT, NOTE_EXIT, 0, NULL);
        int got;
        do got = kevent(kq, &c, 1, &r, 1, NULL);
        while (got < 0 && errno == EINTR);
        if (got < 0) failed = errno;
        else if (got != 1 || !(r.flags & EV_ERROR)) failed = EIO;
        else if (r.data == ESRCH) continue;
        else if (r.data != 0) failed = (int)r.data;
        if (failed) break;
        if (getsid(m[i]) != sid) {
            /* Gone, or the pid is another process's now: not a member. */
            unwatch(kq, m[i]);
            continue;
        }
        /* EAGAIN is the lookup's word for "later"; of the signal it would be a
           refusal. */
        int again = e == EAGAIN;
        if (e == 0) {
            e = proc_signal_with_audittoken(&t, SIGKILL);
            /* A signal to an execing child was seen to say EPERM
               (docs/decisions/0007): once more by the same token, which reaches
               no other process; every time seen, it said ESRCH. */
            if (e == EPERM) e = proc_signal_with_audittoken(&t, SIGKILL);
        }
        if (e == 0) {
            killed++;
            awaited[i] = 1;
            waiting++;
            continue;
        }
        if (e != ESRCH && !again) {
            refused[(*nref)++] = (struct refusal){m[i], start, e};
        }
        unwatch(kq, m[i]);
    }
    while (waiting > 0 && !failed) {
        struct kevent e[64];
        int got = kevent(kq, NULL, 0, e, 64, NULL);
        if (got < 0 && errno == EINTR) continue;
        if (got < 0) {
            failed = errno;
            break;
        }
        for (int j = 0; j < got; j++) {
            if (e[j].filter != EVFILT_PROC || !(e[j].fflags & NOTE_EXIT)) continue;
            for (int i = 0; i < n; i++)
                if (awaited[i] && (uintptr_t)m[i] == e[j].ident) {
                    awaited[i] = 0;
                    waiting--;
                    break;
                }
        }
    }
    free(awaited);
    close(kq);
    if (failed) {
        errno = failed;
        return -1;
    }
    return killed;
}

/* `killSession`'s raw result: `Except UInt32 (UInt32 × Array UInt64 × Array
   UInt32)`, the number killed, each refused pid in the low 32 bits with its
   errno above, and the members left after the last round. */
LEAN_EXPORT lean_obj_res lean_posix_kill_session_raw(uint32_t sid, uint32_t rounds) {
    if (forbidden_session(sid)) return lean_io_result_mk_ok(except_error(EINVAL));
    if (&proc_signal_with_audittoken == NULL) return lean_io_result_mk_ok(except_error(ENOSYS));
    size_t cap = 64, nref = 0;
    struct refusal *refused = malloc(cap * sizeof *refused);
    if (!refused) lean_internal_panic_out_of_memory();
    uint32_t killed = 0;
    pid_t *m = NULL;
    int n = 0, failed = 0;
    for (uint32_t round = 0;; round++) {
        n = members((pid_t)sid, refused, nref, &m);
        if (n < 0) {
            failed = errno;
            break;
        }
        if (n == 0 || round == rounds) break;
        if (nref + (size_t)n > cap) {
            while (nref + (size_t)n > cap) cap *= 2;
            refused = realloc(refused, cap * sizeof *refused);
            if (!refused) lean_internal_panic_out_of_memory();
        }
        int k = kill_round((pid_t)sid, m, n, refused, &nref);
        free(m);
        m = NULL;
        if (k < 0) {
            failed = errno;
            break;
        }
        killed += (uint32_t)k;
    }
    lean_object *res;
    if (failed) res = except_error((uint32_t)failed);
    else {
        lean_object *ref = lean_alloc_array(nref, nref);
        for (size_t i = 0; i < nref; i++)
            lean_array_set_core(ref, i, lean_box_uint64((uint64_t)(uint32_t)refused[i].pid |
                                                         ((uint64_t)(uint32_t)refused[i].err << 32)));
        lean_object *t = lean_alloc_ctor(0, 2, 0);
        lean_ctor_set(t, 0, ref);
        lean_ctor_set(t, 1, pid_array(m, (size_t)n));
        lean_object *p = lean_alloc_ctor(0, 2, 0);
        lean_ctor_set(p, 0, lean_box_uint32(killed));
        lean_ctor_set(p, 1, t);
        res = except_ok(p);
    }
    free(m);
    free(refused);
    return lean_io_result_mk_ok(res);
}

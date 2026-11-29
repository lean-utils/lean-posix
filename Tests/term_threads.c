/*
 * `lean-posix-term-threads`: each op of `c/term.c`'s `lean_posix_term_ctl` called
 * from two threads that nothing here orders, built with `c/term.c` under
 * ThreadSanitizer, which can report two threads' accesses to the same memory, one
 * of them a write and not both atomic, with nothing ordering them, whether or not
 * the two met there. Each op gets a pair of threads of its own, started from a state this thread sets up, in which the op succeeds, called
 * once or twice. The terminal is a pty of its own at stdin, which this does not
 * make its controlling terminal, and stdout is /dev/null. Exit 0; 1 when the
 * setup, a thread or a call fails. A run that reaches its exit after a report of
 * ThreadSanitizer's ends with the `exitcode` of its options when their
 * `abort_on_error` is off, as `tests` sets both.
 */
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>
#include <util.h>

#include <lean/lean.h>

#if !__has_feature(thread_sanitizer)
#error "built without ThreadSanitizer, this would report no race"
#endif

lean_obj_res lean_posix_term_ctl(uint32_t op);

/* `TermOp.code` (Posix/Term.lean), by hand. */
enum {
    ENTER = 0, LEAVE = 1000, INSTALL = 1001, TAKE = 1002, HAND = 1003, DROP = 1004,
    ENTER_OFF = 1005, ENTER_MOTION = 1006, REENTER = 1007, REENTER_OFF = 1008, REENTER_MOTION = 1009,
};

/* The state a pair starts from: the screen left; entered, a hand-over held; or
 * left, a hand-over held. */
enum from { LEFT, ENTERED, HANDED };

/* Every op. `installHandlers` first, so that its pair makes `posted`. */
static struct pair {
    uint32_t op;
    enum from from;
} pairs[] = {
    {INSTALL, LEFT},        {ENTER, LEFT},          {ENTER_OFF, ENTERED},  {ENTER_MOTION, ENTERED},
    {REENTER, ENTERED},     {REENTER_OFF, ENTERED}, {REENTER_MOTION, ENTERED},
    {HAND, ENTERED},        {TAKE, HANDED},         {DROP, ENTERED},       {LEAVE, ENTERED},
};

static uint32_t ctl(uint32_t op) {
    lean_object *res = lean_posix_term_ctl(op);
    uint32_t r = lean_unbox_uint32(lean_io_result_get_value(res));
    lean_dec(res);
    return r;
}

/* NULL when the call gave 0. */
static void *call(void *pair) {
    return ctl(((struct pair *)pair)->op) == 0 ? NULL : pair;
}

static int set_up(enum from from) {
    if (ctl(LEAVE) != 0) return 0;
    if (from == LEFT) return 1;
    if (ctl(ENTER) != 0 || ctl(HAND) != 0) return 0;
    return from != HANDED || ctl(LEAVE) == 0;
}

int main(void) {
    int master, slave, null = open("/dev/null", O_WRONLY);
    if (null < 0 || openpty(&master, &slave, NULL, NULL, NULL) != 0 || dup2(slave, STDIN_FILENO) < 0 ||
        dup2(null, STDOUT_FILENO) < 0) {
        perror("setup");
        return 1;
    }
    for (size_t i = 0; i < sizeof pairs / sizeof pairs[0]; i++) {
        pthread_t a, b;
        void *failed_a, *failed_b;
        if (!set_up(pairs[i].from) || pthread_create(&a, NULL, call, &pairs[i]) != 0 ||
            pthread_create(&b, NULL, call, &pairs[i]) != 0 || pthread_join(a, &failed_a) != 0 ||
            pthread_join(b, &failed_b) != 0 || failed_a != NULL || failed_b != NULL) {
            fprintf(stderr, "the pair of op %u failed\n", pairs[i].op);
            return 1;
        }
    }
    return 0;
}

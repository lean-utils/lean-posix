lean-posix: a program cannot wait on its kqueue for a descriptor to become readable or writable

Requires: none

agent-deck runs several ptys and the user's terminal in one loop (rofrol/agent-deck#3). `Posix.Kqueue` watches stdin, signals, files and process exits, but no other descriptor: `c/kqueue.c` registers EVFILT_READ only for stdin, a session's pipe and watched files, and nothing registers EVFILT_WRITE.

To do: watch and unwatch an arbitrary descriptor for readability and, separately, writability on a `kqOpen` kqueue, with the ready descriptors listed in `KqEvents`; no timer.

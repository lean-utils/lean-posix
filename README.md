# lean-posix

POSIX calls Lean 4's library lacks, as Lean bindings, for macOS. The bindings of
`Posix.Fd`, `Posix.Pty`, `Posix.Lock`, `Posix.Process`, `Posix.Spawn`,
`Posix.Kqueue` and `Posix.Term` are C in `c/fd.c`, `c/pty.c`, `c/lock.c`,
`c/process.c`, `c/spawn.c`, `c/kqueue.c` and `c/term.c`, which Lake compiles
against the macOS SDK's headers. Every binding's contract is in its doc
comment.

Written for rr's watcher, supervisor and terminal UI, and kept apart so that
their shells hold no C of their own.

## What it binds

| Module          | What                                                              |
| --------------- | ----------------------------------------------------------------- |
| `Posix.Fd`      | `dup`, `dup2`, `close`, `read`, `pread`, a pipe drained without waiting, the descriptor under a `Handle`, a descriptor set non-blocking or blocking (`FIONBIO`), one `read` or `write` that gives its errno, an `open` for reading and writing that takes no controlling terminal, non-blocking and close-on-exec, `isatty`, `strerror`, a file's times (`utimes`), a file's device, inode, size and bytes from an offset, on one descriptor (`fstat`, `pread`), a line appended after a check of the last byte, on one descriptor (`O_APPEND`, `fstat`, `pread`, `write`) |
| `Posix.Pty`     | a raw pty (`openpty`'s steps, both ends close-on-exec from the open), `login_tty`, the window size, read and set, a terminal's name (`ttyname_r`) |
| `Posix.Process` | `execvp`, `execv` of a new build, `kill` of a process or group (never the caller's group as 0, nor every process as -1), the processes of a session and the end of all of them, given the leader's identity and refused when another process holds its pid (`proc_listallpids`, `getsid`, SIGKILL in rounds until a round finds none left to kill), a process's identity that a clock step cannot repeat (boot UUID, pid, `ri_proc_start_abstime`) and the reading of a spawn's record, `alarm`, default signals before exec, a process's start time (`proc_pidinfo`), a process's audit token and a signal by it, which a process that took a reused pid does not get, its 32-bit pid version differing (`task_name_for_pid`, `proc_signal_with_audittoken`, macOS 14.2), for a session's member that macOS refuses a token, such as a setuid program, one built from `proc_pidinfo`'s flavor 17, which no public header declares, peak RSS |
| `Posix.Spawn`   | a spawn that says whether its exec failed (`posix_spawn` along PATH, no `fork`), the child's SIGPIPE and SIGTSTP at their defaults (`POSIX_SPAWN_SETSIGDEF`), every other ignored signal and the mask inherited, in a session of its own, on a controlling terminal if asked (through the helper `lean-posix-ctty`), handing the child the descriptors named and no other if asked (`POSIX_SPAWN_CLOEXEC_DEFAULT`, `posix_spawn_file_actions_addinherit_np`), the child's identity and session written and synced to a descriptor before its program runs if asked (through the same helper), in a working directory of its own if asked (opened by the parent first, `O_SEARCH`, then `posix_spawn_file_actions_addfchdir`), `pipe`, `waitpid`, `waitOutcome` (of one process by its pid; an exit code kept apart from a signal), a wait for a child's end that leaves it unreaped (`waitid`, `WNOWAIT`; a kqueue while it runs), a write of every byte |
| `Posix.Lock`    | exclusive `flock` on a file or a directory, such a lock handed to the next program this process executes (`fstat`, `stat`), `link` that fails on a taken name |
| `Posix.Kqueue`  | kqueue: a process's exit with its output pipe and a directory; the exits of processes that need not be children; stdin, SIGWINCH, SIGCONT, files, exits of processes and any descriptor becoming readable or writable for a full-screen program, waited for with or without a timeout; catchable signals as events (`catchSignals`, `nextSignal`) |
| `Posix.Term`    | a full-screen terminal in raw mode, with click or any-motion mouse reports or none, restored (mouse reports off, the pointer shape reset) on every exit and signal that can be caught (a stack overflow included), and handed to a new build across `exec`, which can take it before its runtime starts, signals held meanwhile; the full screen taken again after a stop (in the background the process stops until it has the foreground), and a read of the terminal that never waits |

## Why not `Std.Internal.UV`

Lean ships libuv bindings in `Std.Internal.UV` (as of Lean v4.34.0: TCP, UDP,
timers, DNS, signals, system information and the event loop behind
`Std.Async`; nightly-2026-10-25 adds nothing of the below). They do not cover what these programs need: no pty, no file
watching (libuv's `fs_event` is not bound), no process groups, no exec in the
same process, no terminal modes, no `flock`, no process's exit as an event and no process's start
time. `IO.Process` spawns and waits, but
cannot report a process's exit as an event beside its output; its `Child.kill`
sends SIGKILL or SIGTERM only, and to a process group only for a child it started
with `setsid`, that child's group.
On leanprover/lean4:nightly-2026-11-19 (`uv_spawn`,
https://github.com/leanprover/lean4/pull/16418) it throws when the program
cannot be started, where it used to start a child that exited 255 (a file the
system cannot run directly it gives to `/bin/sh`); its child inherits no descriptor beyond 0, 1 and 2, and starts with every signal at its
default and none blocked.

## Platform

macOS only: the constants (flags, errnos, ioctl numbers, struct layouts) are
macOS's. The C files take them from the SDK's headers; the errnos the Lean
sources and their doc comments write as numbers are macOS's too, each also
asserted against the SDK in its module's C file.

The deployment target is the compiler's default (none is set), or
`MACOSX_DEPLOYMENT_TARGET`. The C picks between an API and its older `_np` name
by it where macOS renamed one (`posix_spawn_file_actions_addfchdir`, macOS 26;
`_np` from 10.15), and the SDK's availability attributes, every warning an
error, fail the build for a target that has neither. Without the variable, the
compiler's default can follow the host's macOS version. The lakefile adds the
target the compiler reports to the trace of what it compiles from `c/`, `helper/`
and the tests' C, so another target, whatever sets it, builds those again. One
call has no such
attribute, `proc_signal_with_audittoken` (macOS 14.2): it is linked weakly, and
`signalAuditToken` says ENOSYS where it is missing (not tried on such a macOS).

Building needs the macOS SDK, from Xcode or the Command Line Tools
(`xcode-select --install`): Lake finds it with `xcrun --show-sdk-path` and
compiles `c/*.c` with the Lean toolchain's clang. This holds for every package
that requires lean-posix, as its executables link that C.

## Use

```lean
require «lean-posix» from git "https://github.com/lean-utils/lean-posix" @ "<commit>"
```

and `import Posix`. Pin a commit; each pinned commit carries a tag `pin/<sha12>`
so it stays fetchable.

A program that spawns with `ctty := true` or `record := some fd` needs the helper `lean-posix-ctty`
next to its own executable, where `trySpawn` looks for it (beside
`IO.appPath`): `lake build lean-posix/lean-posix-ctty` builds it, or name it in
an executable's `needs`
(`` needs := #[`@«lean-posix»/«lean-posix-ctty»] ``). Either way it is written to
the bin directory of the workspace's root package (by default its
`.lake/build/bin`). An executable of another package of that workspace (a
dependency's, say `lake build dep/exe`) is by default built into that package's
own bin directory, where `needs` does not put the helper: copy it there. Install
it beside the executable wherever that is installed. Without it, such a spawn
fails with the stage `ctty helper` and ENOENT; with a helper that speaks another
version of its protocol, with EPROTONOSUPPORT.

## Tests

    lake test

runs each binding against the system: a file read by device, inode and offset as it is appended to, truncated in place and replaced by rename, a pty, locks, a lock handed across exec, links, kqueue events of a
process, its pipe, a directory and files, the exits of processes watched
while alive, after their exit and after their reaping, on their own kqueue and a full-screen
program's, a full-screen program's wait that times out with nothing and one an event ends first, processes' start times, identities across fork, exec, exit and reaping, a session ended by its leader's identity and refused by another's, one with a setuid member, spawn records read in both formats, exec, kill, audit tokens across a child's exec, exit and reaping, spawns that
run and spawns whose exec or setup fails, each with its errno, non-blocking descriptors, single reads and writes with their errnos, also interrupted ones, a terminal opened by its name, a child waited for and left unreaped, one stopped on the way too, spawns in a working directory given (directly and through the helper) and ones whose directory cannot be entered, the signal actions and mask a spawned child starts with, a helper that ends before its exec or whose caller does, and the terminal's full
screen entered with and without mouse reports, left, and left on a signal, with mouse reports
turned off and the pointer shape reset, stopped and continued, put in the background during its
writes, and handed to a new build with signals arriving on the way, in children on a pty.

Before a change lands on `main`, the queue runner rr2 runs `main`'s `.rr2/check`
on it: `lake test`, which builds every default target and runs these tests.

## License

Apache License 2.0, see `LICENSE`.

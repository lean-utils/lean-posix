# lean-posix's own rules for agents

- Everything is Lean or C: the bindings, their tests, the checks (`lake build`,
  `lake test`) and any helper or stand-in a test needs. No shell, bash, perl or
  Python files in this repository; the one exception is `.rr2/check` (below).
  A binding's C is a function in `c/*.c` bound with
  `@[extern "lean_posix_..."]`, which includes the SDK's headers
  (`DECISIONS.md`, "C files"). The tests' externs on `struct sigaction` and
  `sigset_t`, a descriptor's flags, a stale `errno`, a text held from libc's
  `strerror` and the run's watchdog and supervisor are in `Tests/support.c`, linked into
  `tests` only, its symbols `lean_posix_test_*`. In `c/`, exported symbols are
  `lean_posix_*` and everything else is `static`. Lake compiles `c/*.c` (the
  `leanposixc` extern_lib in `lakefile.lean`) with the toolchain's clang
  against the macOS SDK, every warning an error.
- `.rr2/check` is the check rr2 runs (from `main`'s tree) on each rebased merge
  candidate before it lands: one shebang line, `#!/usr/bin/env -S lake test --`,
  mode 100755.
  - The `--` hands the script's own path, which the kernel appends, to the test
    driver; Lake refuses it as an argument of `lake test` itself.
    `Tests/Main.lean`'s `main` runs the whole suite for arguments it does not
    name, so no name it matches may be such a path.
  - `lake test` builds what `lake build` builds because the driver `needs` every
    default target (`lakefile.lean`); a new default target goes there too.
  - rr2 refuses a branch that changes `.rr2/check` until the owner approves it
    (rr2's README, "The repository's checks at integration").
- The queue is `issues/ORDER` with one `issues/ID.md` per item, in rr's format:
  sections `## Next, in order`, `## Proposed`, `## Needs a decision`; one
  `ID TITLE` line per item, ID six characters of a-z and 2-7; the item's file
  starts with its title. It changes only through rr2's
  `rr2 issue add|move|edit|finish` (run from rr2's checkout as
  `lake -d <rr2> exe rr2 issue ...` in this repository), under the queue lock,
  each change committed at once; never by hand or with `ad todo`, which edits
  without the lock. An agent rr2 runs on an item changes no file under
  `issues/`: rr2 finishes the item and adds its proposals.
- macOS only: every constant (flags, errnos, ioctl numbers, struct layouts) is
  macOS's. `c/*.c` take them from the SDK's headers by name. Each errno that
  `Posix/` writes as a number, in code or a doc comment, is also asserted
  against the SDK in that module's C file (`_Static_assert`); one a module
  starts writing gets its assertion there in the same change. The assertion is
  a second copy: that the Lean number matches it is kept by hand. A Linux port
  would be new work (inotify and poll, Linux termios), not a change to a
  binding.
- A binding that gives libc a Lean string as a path, an argument or an
  environment entry refuses one with a NUL byte first (`has_nul`, `c/cstr.h`),
  and its doc comment says what comes back: libc would end the string there.
- Toolchain: `lean-toolchain`, `leanprover/lean4:nightly-2026-11-19`, the one
  every Lean repository of the owner uses (the owner's decision of
  2026-11-21, `DECISIONS.md`, "Toolchain"); no Lake dependencies.
- Each binding's contract is its doc comment, and consumers rely on it: a
  change to what a public declaration returns, blocks on, or leaves open or
  inherited is a public contract change (AGENTS.md, Human Responsibility).
- Consumers pin a commit; each pinned commit carries a tag `pin/<sha12>` here
  (`README.md`, "Use"). Moving rr2's tags when this history is rewritten is
  the owner's exception in `DECISIONS.md` ("History and pin tags").

## Architecture map

There is no shared core beyond the convention every module follows: a
descriptor or pid is a `UInt32`; a failure mostly comes back as a value (an
errno, a large number, the high bit set with the errno, or an `Except`), as
each doc comment states; `spawn`, `pipe`, `waitpid` and `waitOutcome` throw, and
`trySpawn` throws on a descriptor 0, 1 or 2. Whether a child inherits a
descriptor made here is stated in its doc comment ("which no child
inherits") where it is close-on-exec. `Posix.lean` imports
every module; consumers `import Posix`.

Modules, each under `Posix/`, all in `namespace Posix`:

- `Fd.lean`: descriptors. `dup2`, `dupPrivate` (close-on-exec from the call
  that makes the copy; both give the errno on failure), `close`, `read`, `readAt` (by
  path, opened and closed per call), `readFileAt` (device, inode, size and
  bytes from one descriptor; `FileAt`, `noSuchFile`), `appendLine` (a line
  appended after a check of the last byte, on one descriptor), `drainNow` (a pipe's
  bytes in one `read` of at most what it holds), `setNonblocking` (O_NONBLOCK, by
  FIONBIO), `readOnce` and `writeOnce` (one `read` or `write`, EINTR retried, or
  the errno), `openNonblocking` (a terminal's device by path: read and write, no
  controlling terminal, non-blocking, close-on-exec), `handleFd` (the descriptor under an
  `IO.FS.Handle`), `isatty`, `strerror`, `setTimes` (`utimes`). Its C is
  `c/fd.c`, with `struct stat`, `struct timeval` and the constants from the
  SDK's headers.
- `Pty.lean`: `openPty` (raw, or the errno), `loginTty` (or the errno),
  `winSize` (stdout's),
  `winSizeOf` (any descriptor's, or the errno), `setWinSize` (EINVAL for a
  dimension above 65535), `ttyName` (`ttyname_r`, or the errno). Its C is
  `c/pty.c`, with `struct termios`, `struct winsize` and the constants from
  the SDK's headers.
- `Process.lean`: `exec` (`execvp` in place), `execResume` (`execv` of
  `path --resume`), `killNow` (SIGKILL to a process or group, the errno), `kill` (any signal, the errno;
  both refuse 0, -1 and -2^31), `alarm`,
  `defaultSignals`, `defaultPipe`, `processStart` (`proc_pidinfo` start time;
  its raw encoding `processStartRaw` private),
  `ProcessIdentity` and `processIdentity` (boot UUID, pid and start in
  absolute time), `SpawnRecord`, its `parse` and `sessionLeader?` (the lines a
  `record` spawn writes, both formats),
  `sessionMembers` and `killSession` (a session's processes, ended by
  SIGKILL sent by audit token, never by pid
  (`docs/decisions/0007-kill-session-by-token.md`; for a member whose token
  macOS refuses, one built from its pid version, read by an undeclared
  `proc_pidinfo` flavor, `c/uniqid.h`,
  `docs/decisions/0015-built-audit-token.md`), in rounds that wait for their exits on a kqueue, after a check of the
  leader's identity, decided by `leaderRefusal` with a theorem; `SessionKill`,
  `SessionKillError`; `docs/decisions/0006-process-identity.md`),
  audit tokens (`AuditToken`, private bytes; `selfAuditToken`,
  `processAuditToken`, `signalAuditToken`, never a signal by pid;
  `docs/decisions/0005-audit-token.md`),
  `peakRss`. Its C is `c/process.c`, with `struct proc_bsdinfo`,
  `struct rusage`, `struct rusage_info_v0`, `struct kevent`, `audit_token_t` and the constants from the SDK's headers
  (flavor 17 and the token's two words are `c/uniqid.h`'s, copied from XNU),
  but `execResume`'s, which is in `c/term.c`: it holds the ending signals over
  the `execv` for the successor that takes the terminal
  (`docs/decisions/0004-hand-over-signals.md`).
- `Spawn.lean` (imports `Fd`): `trySpawn`/`spawn` (`posix_spawn` along
  `candidates`, the PATH lookup; the child's SIGPIPE and SIGTSTP at their
  defaults, `docs/decisions/0014-spawn-default-signals.md`; optionally `POSIX_SPAWN_SETSID`; with `ctty`,
  through the helper below, as with `record` (the child's identity and
  session written by the helper before the exec); with `keep`, the child gets the descriptors named
  and no other, by `POSIX_SPAWN_CLOEXEC_DEFAULT`; with `cwd`, it starts in that
  directory, opened by the parent first, a failure the stage `chdir`; `SpawnFailure`, `inherit`, `devNull`,
  `cttyHelperName`), `pipe`, `waitpid`, `waitOutcome` (both refuse a pid that is
  no positive `pid_t`; `ExitOutcome`: an exit
  code or a signal, decoded by `ExitOutcome.ofStatus` with theorems),
  `waitUnreaped` (a child's end waited for and left unreaped, or the errno;
  `waitid` with WNOWAIT, the wait for a running child on a kqueue,
  `docs/decisions/0013-wait-unreaped-kqueue.md`),
  `writeAll`. `pipe`'s ends are above 2. The raw encoding (`spawnRaw`) is private. One
  process-wide lock in `c/spawn.c` keeps the making of pipes and every
  `posix_spawn` here apart, never held over a wait for a helper or a child
  (`docs/decisions/0019-spawn-lock-scope.md`). The module's C is
  `c/spawn.c`, with the constants and wait-status macros from the SDK's
  headers.
- `helper/ctty.c`: the executable `lean-posix-ctty`, the Lake target of that
  name, through which a `ctty` or `record` spawn starts its program: `setsid`,
  `ioctl(TIOCSCTTY)`, the child's identity line written and synced to the
  `record` descriptor, the `execve`s, made once the parent watches for them (the
  go pipe; success is the kqueue's `NOTE_EXEC`,
  `docs/decisions/0008-exec-acknowledged.md`), and a failure reported on a
  close-on-exec result pipe, in a versioned protocol stated in its header and
  spoken by `c/spawn.c` (`docs/decisions/0001-ctty-helper.md`,
  `docs/decisions/0002-spawn-record.md`, `0006-process-identity.md`). Not linked
  into anything; Lake writes it to the root package's `.lake/build/bin`, and
  `trySpawn` looks for it next to `IO.appPath`.
- `Lock.lean`: `lockFile`/`unlock`, `lockHanded` (a lock handed across
  exec; `lockHeld`, `lockElsewhere`), `lockDir` (or the errno), `link`. The raw
  encodings (`lockRaw`, `lockDirRaw`, `lockHandedRaw`) are private. Its C is `c/lock.c`, with `struct stat` and
  the constants from the SDK's headers.
- `Kqueue.lean` (imports `Fd`): four kinds of waiting. A process and its
  output pipe and a directory (`openEvents`, `watchSession` and its
  `SessionWatch`, and `nextEvent`, each or the errno;
  `unwatchRead`); a full-screen program's stdin, SIGWINCH, SIGCONT, files, process
  exits and any descriptor becoming readable or writable (`kqOpen` and `kqSetup`,
  each with the errno on failure; `watch`, `watchExit`, `unwatchExit`, `watchRead`,
  `watchWrite`, `unwatchWrite`, `kqWait`, `kqWaitFor` and their `KqEvents`); the
  exits of processes that need not be children
  (`watchExits`, `ExitWatch`, `ExitWatch.forget`, `ExitWatch.wait`,
  `ExitWatch.waitAny`, `ExitWatch.close`, `ExitWatch.standIn` for a consumer's
  tests, `awaitExits`); catchable signals as events, each caught by a no-op handler
  that exec resets (`catchSignals`, `nextSignal`). Its C is `c/kqueue.c`,
  with `struct kevent`, `struct sigaction` and the constants from the SDK's
  headers; `ExitWatch`'s bookkeeping is Lean, its kqueue owned by a private
  state under a `Std.Mutex`, so one `wait`, `waitAny` or `close` closes it and
  it gives no consumer its number (`docs/decisions/0009-exit-watch-taken.md`,
  `0016-exit-watch-hidden.md`; `Tests/MustFail/ExitWatchHidden.lean` must not
  compile).
- `Term.lean`: `termCtl` (one entry point by a `TermOp`: enter with a
  `TermMouse` mode, take it again after a stop, leave, install signal handlers,
  hand the terminal across exec, as `LEAN_POSIX_TERMIOS` in the exec's own
  environment; its numbers private
  to the module, with theorems that they are distinct and no signal's),
  `termEnter` and `termRead` (the terminal read without waiting, through an open
  of its own; `TermRead`). Its C is `c/term.c`, which keeps the saved terminal,
  its "entered" and "handed" flags, the mouse mode, the hand-over held (never
  written to the environment) and a kqueue recording the
  signals given its handler as they are sent in statics, so the terminal state is
  process-global; a signal arrives only at its handlers, never through
  `termCtl` (`docs/decisions/0003-reenter-after-stop.md`). One mutex there lets one
  `termCtl` run at a time; no signal path, `execResume` or the constructor
  takes it. A constructor in it
  runs in every program that links it, before Lean's runtime starts: it takes a
  terminal handed to this process and unblocks the signals `execResume` blocks
  (`docs/decisions/0004-hand-over-signals.md`).

Allowed dependency directions: `Spawn` and `Kqueue` may import `Fd`
(`Kqueue` also imports `Std.Sync.Mutex`); no other
module imports another; nothing here imports a consumer. The tests import
`Posix` only.

## Trust, effects and failure

- Every binding is FFI into libc on macOS, unchecked by Lean. `c/*.c` take
  declarations, struct layouts and constants from the SDK the build uses
  (except `c/uniqid.h`, XNU's undeclared `proc_pidinfo` flavor 17 and the audit
  token's pid and version words, trusted for `killSession`'s fallback alone), and
  assert the errnos `Posix/` writes. Not checked, and caught only by `lake
  test` on that OS: that an `opaque`'s type and its C function agree (signature,
  result encoding), and that a number in Lean matches the C's. The
  `@[extern c inline]` expressions left in `Tests/Main.lean` and
  `Diag/SpawnStress.lean` write their declarations, and in the tests some
  constants and layouts, by hand, unchecked.
- Privileged or process-wide effects: `exec`/`execResume` replace the
  process; `killNow` and `kill` signal any pid or group the caller names (not the
  caller's group as 0, nor every process as -1), and
  `killSession` every process of the session whose leader's identity it is given,
  but the caller's own;
  `signalAuditToken` the process its token names, which any pid the caller may
  look up gives (`processAuditToken`);
  `catchSignals` catches the signals it is given process-wide with a no-op handler; `termCtl`
  installs handlers for every catchable terminating signal not ignored, ignores SIGTSTP,
  changes stdin's termios and writes escape sequences to stdout;
  `defaultSignals`/`defaultPipe` change signal dispositions; `termCtl .reenter`
  stops the process group (SIGTTOU) in the background, and ends this process when
  an ending signal was sent meanwhile; `execResume` with `successorTakes` and a
  hand-over held that is not another process's blocks ending signals in its thread
  and replaces their actions across the `execv`; the
  constructor of `c/term.c`, when `LEAN_POSIX_TERMIOS` is set, unsets it and
  changes the terminal, the handlers and the mask; `trySpawn`
  starts processes with `posix_spawn`, never `fork`, and a `ctty` spawn runs
  (and a `record` one) the executable `lean-posix-ctty` it finds next to `IO.appPath` with the
  child's descriptors and environment: whoever can write that directory
  decides what runs there, as they decide the program itself.
- Arguments are passed to `execve`/`execvp` as an array, never through a
  shell; validating them against the consumer's rules is the consumer's job.
- The library owns no persistent data. Files it opens, locks or links are
  the caller's paths.
- Deployment: the library is linked into consumers through `leanposixc`; the
  one separate piece is the `lean-posix-ctty` helper, which a consumer that
  spawns with `ctty` or `record` builds (`lake build lean-posix/lean-posix-ctty` writes it
  to the workspace root package's bin directory, by default its
  `.lake/build/bin`, which is the consumer's own only when the consumer is the
  root; an executable built elsewhere needs it copied beside it) and installs
  next to its executables, from the same pin (the protocol is versioned). Without it such
  a spawn fails at `ctty helper`.

## Consumers

Found by the lakefiles that require `«lean-posix»` (2026-11-09; ffprogress
checked 2026-11-28):

- rr2 (`lakefile.lean`, pinned commit).
- rr (`lakefile.lean`, pinned commit).
- ffprogress (`lakefile.lean`, pinned commit).
- lean-tui (`lakefile.lean`, pinned commit), and through it lean-markdown,
  which requires lean-tui only.

Other users, if any, are not known here.

## Verification

- `lake build`: the library and `leanposixc`, the C of `c/` (which fails on a
  false `_Static_assert`); the macOS SDK (Xcode or the Command Line Tools,
  `xcrun --show-sdk-path`) is a build requirement, of every consumer too.
- `lake test`: the `tests` executable (`Tests/Main.lean`, which needs the
  `lean-posix-ctty` target, built next to it, and links `Tests/support.c`, the
  Lake target `lean-posix-test-support`), each binding
  against the real system in a temporary directory, the terminal tests in
  children it starts on a pty (`tests term`, `tests term-signal`) and, for stops
  and continues, and for the hand-over to a new build and stack overflows, in jobs
  that the C harness `Tests/term_job.c` (the Lake target `lean-posix-term-job`)
  runs on a controlling terminal (`tests term-job`, `tests --resume`; one job
  has `Tests/exec_signal.c`, the Lake target `lean-posix-exec-signal`, inserted
  to send a signal inside its `execve`, one to send the handled signal again inside
  the handler's write, one to send it again before the handler's restore of the
  mode, one to shorten, interrupt and fail the writes of `enter`
  and `reenter`, one to leave the screen during such a write, one to fail the `kqueue` of
  `installHandlers`, one to hold an `enter` after its change of mode while
  another thread calls `leave`, some to stop a job before a screen write, count
  its writes and interrupt one, and some to refuse a change to raw or canonical
  mode, as
  `tests drain-steal` has it to take a
  byte before a drain's `read`, `tests pread-eintr` to interrupt the `pread` of
  `readAt` and `readFileAt`, `tests size-hint` to change the size their `fstat`
  gives and to shorten or fail their `pread`s, `tests once-hooks` to interrupt `readOnce`'s,
  `writeOnce`'s and `waitUnreaped`'s calls and to end a child only once its end is
  waited for, `tests wait-eintr` to interrupt the waits of `read`, `lockFile`,
  `waitOutcome`, a `record` spawn, `kqWait` and `kqWaitFor`,
  `tests once-gone` to end one before its exit is watched,
  `tests kill-faults` to fail the calls `killSession` makes on a member,
  `tests exec-no-memory` to fail `exec`'s allocation, `tests dup-spawn` to
  start a child as soon as `dupPrivate`'s copy exists, a helper spawn to end or
  stop the helper at its `execve`, `tests spawn-held` to hold a helper before
  its greeting or as it publishes its record while the same process makes a pipe
  and spawns, `tests spawn-lock` to hold a `pipe`, a `posix_spawn` or a
  `kqueue` and see another thread wait for the lock,
  `tests spawn-record` to refuse the watch of the exec or the helper's watch of
  its caller, to hold the caller's wait until the program has exited or its
  watch until the helper has, to fail that wait, or to fail the helper's
  `fsync` of its record or its `kqueue`,
  `tests spawn-orphan` to end the caller, or have it execute another program,
  before it lets the helper go on, or to hold the helper as it publishes its
  record,
  `tests watch-refused` to
  fail one of `watchSession`'s registrations, `tests next-event-signal` to say
  that a `kevent` wait was interrupted, `tests short-pidinfo` to give
  `processStart` a short `proc_pidinfo` result and `tests traced-wait` to continue a
  traced child once a `waitpid` is given its stop); the exit status is the number of
  failures, at most 255. The run has a deadline (`deadlineSeconds`), past which
  a watchdog thread names the section that was running and ends it with 255
  (most waits in the tests end only when the binding under test works). The
  suite (`tests suite`) runs under a supervisor, the process `lake test` starts,
  which copies its output, so that a child of the run that goes on does not keep
  the caller's output open, and ends a suite it sees stopped as failed; a stop of
  the whole process group gives no verdict until it is continued, and the
  supervisor ends no child of the suite
  (`docs/decisions/0020-test-supervisor.md`). `lean-posix-term-threads` (`Tests/term_threads.c`, the Lake target of that
  name) runs each op of `c/term.c` from two threads under ThreadSanitizer; it is
  built with Apple's clang (`xcrun --find clang`), as the toolchain's has no
  ThreadSanitizer runtime. Some tests run system programs (for
  example `stat(1)`) to compare results. One (`hiddenParts`) runs `lean` on
  `Tests/MustFail/ExitWatchHidden.lean`, which must give an error on each line
  it marks and on no other.
- `lake exe spawnstress ROUNDS SPAWNS THREADS [KIND,...]`
  (`Diag/SpawnStress.lean`): a diagnostic stress run of `trySpawn` in fresh
  processes whose other threads call into libSystem, counting each child's
  outcome; not a test, and not run by `lake test`. Its exit status is 1 when
  any spawn did not reach its exec and exit 0, or a worker made no call of a
  kind it was to stress with, and 2 for arguments that run nothing. Measured on macOS 27.2 arm64
  with `200 20 2`: 30 of 4000 children killed by SIGKILL with the forking
  `trySpawn`, none with `posix_spawn` (item 53zc6j).

## Types for lifecycles and invariants (Lean)

Source: the principles of Guyingjie's post "Thinking in types"
(https://x.com/guyingjie129/status/2116885870049714505). The rules below are
normative; the post is not required reading.

- Think in algebraic data types, not in state diagrams or flags: a lifecycle
  is a sum whose constructors carry only the data valid in that phase (no bag
  of flags and Options); decisions are a pure
  `step : State → Input → State × Array Out`, effects done by a thin IO
  shell. In this library most code is the shell: a binding is a C
  function, and what it decides there cannot be proved in Lean.
- Make illegal states and illegal arguments unrepresentable where the type
  says it plainly: an inductive instead of a numeric code (an `op`, a stage
  number, a bit in a mask), an `Except` or a structure instead of a high bit
  or a "large number" a caller must decode. Keep the raw encoding private to
  the module that decodes it. Otherwise state the guarantee as a theorem next
  to the pure Lean function it holds for (decoding, `candidates`,
  `watchExits`'s bookkeeping), its doc comment saying what it guarantees and
  what it assumes about the OS. Tests cover what neither reaches (the C, the
  kernel, real processes and terminals) and that the model reaches its states
  (no vacuous theorems).
- This refines AGENTS.md Rule 4: an inductive with payloads is its "explicit
  state type"; a transition or argument the type rules out needs no rejection
  test.
- Theorem statements and the definitions they rest on are the owner's
  decision; never weaken one to make a proof pass. Changing a public type to
  carry an invariant changes the contract of every consumer above: it needs
  the owner's approval here, and each consumer moves its pin in its own
  repository, through its own queue.
- Not for linear, single-owner or ephemeral code, nor for parsing at the I/O
  boundary: a plain function or enum is enough there.
- The bindings predate these rules: the high-bit
  and "large number" results that are still public are the
  current public contract. Moving one of them into a type is a contract
  change, proposed as its own queue item, never done in passing.

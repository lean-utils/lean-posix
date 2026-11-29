lean-posix: decide the low findings of the publication audit: fix, state or dismiss

Audit of 2026-11-29 at commit d5a7c1f: consult rounds 20261129-065336-88ef (spawn), 20261129-065337-71f9 (procq), 20261129-065337-650a (term), 20261129-065338-75eb (fdlock), 20261129-065338-59c0 (tests, hydrogen only). The findings below are not verified beyond reading the source unless said so; check each before changing anything. Items already queued that cover a finding are not repeated (bntbig, fm6pjj, u3tzui, iugcvy, rs73lr).

Spawn
- `waitUnreaped` may watch a recycled pid when another thread reaps the child between its check and its watch.
- `waitUnreaped`'s kqueue can be fd 0, 1 or 2 without close-on-exec for a moment, and a spawn in another thread then fails.
- a `keep`, stream or record descriptor that is open but not inheritable (a kqueue) fails at `exec` or `ctty helper`, not `dup2`; an unopened `record` fails at `dup2`.
- `kill_and_reap` may signal a reused pid when the kernel reaps the process's children (add to rs73lr's fix).
- a NULL `environ` crashes the spawn.

Process and kqueue
- `kill_round`'s kqueue is not close-on-exec.
- a task name port that is MACH_PORT_DEAD is not deallocated in `pid_token`.
- `openEvents` and `watch` descriptors are close-on-exec, but a fork without exec keeps them, against "no child inherits".
- `processStartAbstime`'s C does not clear errno before `proc_pid_rusage`.
- a later failed round of `killSession` discards what earlier rounds killed and refused.

Terminal
- `execResume` that fails: a signal another thread is just sending on can arrive after the caller's mask and actions are back, or at a thread that has ended.
- `enter`: the plain store of `on` needs the ordering item iugcvy gives `take`; the second `on = 1` after `tcsetattr` contradicts the comment that `on` is not set again.
- `reenter` restores SIGTTOU's old action over one another thread installed meanwhile, and the default applies process-wide during the call.
- `termRead` spins in the background when the program catches SIGTTIN.
- `termRead` gives `.ended` for an empty read under a mode with VMIN 0.
- a refused `handOver` leaves an earlier hand-over held.
- `termRead` uses a 128-byte name buffer where `ttyName` uses PATH_MAX.

Descriptors, pty, lock
- `unlock` only closes: any copy of the descriptor keeps the lock.
- a second blocking `lockFile` or `lockDir` in one process waits for itself.
- `lockHanded`: a replaced path after `stat`, a fork before close-on-exec is set, and a shared lock lost by a failed upgrade.
- `loginTty`: the C allocates a Lean result in a path documented for a child before exec; `dup2` failures inside `login_tty` are not seen; EPERM is not documented.
- `setWinSize` zeroes the pixel size, and the same size may send no SIGWINCH.
- `appendLine` can block in `open` on a device before refusing it, and reports a failed `close` after a complete write.

Tests (hydrogen)
- no test of `defaultSignals` beyond SIGTSTP and SIGCONT, of `unwatchExit`, of `kqWaitFor 0`, of `leave` when not entered, of `lockHanded` on an unlocked file, of `setTimes` on `.accessed`, or of the pipe and /dev/null stages.
- `sessions` leaves its `sleep 100` processes when `killSession` fails.

Refuted: an `n` near the maximum in `read` or `termRead` does not corrupt memory. A probe of `Posix.read` with `n` = USize.max - k, k from 0 to 4096 (sampled), ended each time with the runtime's panic (integer overflow, or out of memory). A claim that `open` without O_NOCTTY can take a controlling terminal does not apply to macOS as far as read here (not probed).

Check: `lake test`.

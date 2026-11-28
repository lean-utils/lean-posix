lean-posix: trySpawn leaves the child the parent's ignored signals and mask, unlike Lean's spawn

Question: should `trySpawn` start its child with every signal at its default and none blocked?
Options: reset only SIGPIPE and SIGTSTP to their defaults in the child | reset all and empty the mask | add an opt-in parameter, default unchanged | keep as is, documented

Found in item hilref. `c/spawn.c` (`lean_posix_spawn`) sets only `POSIX_SPAWN_SETSID` and `POSIX_SPAWN_CLOEXEC_DEFAULT`: no `SETSIGDEF`, no `SETSIGMASK`, and `helper/ctty.c` changes no signal state. So a signal the parent ignores (SIGPIPE in every Lean program, SIGTSTP after `termCtl .installHandlers`) stays ignored in the child, and the child blocks what the calling thread blocks. Probed on nightly-2026-11-19, macOS 27.2: `/bin/sh -c 'kill -PIPE $$; echo survived'` prints `survived` under `Posix.spawn` and ends by SIGPIPE (exit 141) under `IO.Process.spawn`. Today the only way to give a child the default is to change this process's own dispositions before the spawn (`defaultPipe`, `defaultSignals`), which is process-wide and undoes `installHandlers`.

It is a public contract change for the consumers (`AGENTS.project.md`, "Consumers"). The doc comments state the current behavior since hilref.
Check: `lake test`, with a child of a parent that ignores and blocks a signal.

Scope of the first option: `POSIX_SPAWN_SETSIGDEF` for SIGPIPE and SIGTSTP on the direct and the helper path; the mask and every other disposition stay inherited. The helper must still report a failure when its reader is gone (it ignores SIGPIPE itself and restores the default before its exec). Test on both paths, pinning that an ignored SIGHUP and a blocked signal are inherited, and what mask a child spawned from a Lean task thread gets; report if a Lean thread blocks either signal.

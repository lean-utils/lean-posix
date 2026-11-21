lean-posix: recheck what the docs and issue 2kfkur say about IO.Process.spawn on nightly-2026-11-19

Seen while moving to leanprover/lean4:nightly-2026-11-19 (item ugxmnw, commit fc75b97): Lean's `IO.Process.spawn` was reimplemented on libuv's `uv_spawn` (https://github.com/leanprover/lean4/pull/16418). Probed on that toolchain: it throws ENOENT for a missing program (it used to exit 255) and a child inherits no descriptor beyond 0, 1 and 2. ugxmnw updated the statements it found stale (Posix/Spawn.lean module doc, README "Why not Std.Internal.UV": the exec-failure clause). Two remain unchecked:

- README.md "Why not Std.Internal.UV" still says `IO.Process` cannot "kill a group"; the PR's description says `Child.kill` signals the process group of a `setsid` child. Check against the toolchain's `src/Init/System/IO.lean` and `src/runtime/process.cpp` and correct or keep the claim.
- issues/2kfkur.md says "Lean's own `IO.Process.spawn` calls the same libSystem `fork`"; on this toolchain it no longer forks (the PR says `uv_spawn` uses `posix_spawn` on macOS). Its premise for consumers' children needs restating through `rr2 issue edit`.

Check: read the toolchain's source; no code change expected.

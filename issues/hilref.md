lean-posix: recheck what the docs and issue 2kfkur say about IO.Process.spawn on nightly-2026-11-19

Requires: none

Seen while moving to leanprover/lean4:nightly-2026-11-19 (item ugxmnw, commit fc75b97): Lean's `IO.Process.spawn` was reimplemented on libuv's `uv_spawn` (https://github.com/leanprover/lean4/pull/16418). Probed on that toolchain: it throws ENOENT for a missing program (it used to exit 255) and a child inherits no descriptor beyond 0, 1 and 2. ugxmnw updated the statements it found stale (Posix/Spawn.lean module doc, README "Why not Std.Internal.UV": the exec-failure clause). Two remain unchecked:

- README.md "Why not Std.Internal.UV" still says `IO.Process` cannot "kill a group"; the PR's description says `Child.kill` signals the process group of a `setsid` child. Check against the toolchain's `src/Init/System/IO.lean` and `src/runtime/process.cpp` and correct or keep the claim.
- issues/2kfkur.md says "Lean's own `IO.Process.spawn` calls the same libSystem `fork`"; on this toolchain it no longer forks (the PR says `uv_spawn` uses `posix_spawn` on macOS). Its premise for consumers' children needs restating through `rr2 issue edit`.

Check: read the toolchain's source; no code change expected.

Stale statements added from the audit of 2026-11-28 (round 20261128-164615-371e: sol, fable); 2kfkur was dropped as obsolete, so its bullet above has nothing left to restate.
- `Posix/Kqueue.lean`: `catchSignals` still speaks of `trySpawn`'s fork window; the module doc says "two ways of waiting" before four.
- `Posix/Spawn.lean`'s module doc says Lean's spawn can copy a pipe's ends into its child and also that its child inherits nothing beyond 0, 1 and 2; `waitpid`'s doc compares with Lean's `Child.wait`, not rechecked.
- `README.md`: the Pty row says `openpty` (the code uses `posix_openpt`), "Platform" speaks of numbers in inline expressions, the Kqueue row omits `catchSignals`.
- `DECISIONS.md` "C files" says the other bindings stay inline expressions; `AGENTS.project.md`'s consumers omit ffprogress.
From 2kfkur: it asked for a re-run of `lake exe spawnstress` after the move to `posix_spawn` and none is recorded; run it once and record the counts in the item's commit message.

Upstream check of 2026-11-28 (read in the pinned toolchain's `src/lean/Init/System/IO.lean`, nightly-2026-11-19, https://github.com/leanprover/lean4/pull/16418):
- `IO.Process.spawn`'s child now starts with every signal at its default and none blocked. `Posix/Spawn.lean`'s module doc (its 'Signals are left as the parent has them' paragraph) is false, and the docs that speak of a child inheriting an ignored signal through Lean's spawn need the same check. Correct the text; whether `trySpawn` should reset signals too is a new item to propose, not to change here.\n- The same docs say `Child.kill` signals a `setsid` child's group and a child inherits no descriptor beyond 0, 1 and 2, so the claim that Lean's spawn can copy a pipe's ends is stale; strings with NUL are rejected there (see the item on refusing such strings here).\n- Check, not verified: Lean now reaps its children in the background. Whether `catchSignals` on SIGCHLD stops that (libuv's way of waiting on macOS) and leaves `Child.wait` blocked; a `waitpid` for any child would take them too (the item on refused pid numbers).

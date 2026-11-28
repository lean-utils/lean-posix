lean-posix: lakefile rebuilds the C when the deployment target changes, and say where a dependency's ctty helper lands

Requires: none

Found in the audit of 2026-11-28 (round 20261128-164615-371e: sol, fable, and the caller; read in `lakefile.lean`, the stale rebuild not run). `MACOSX_DEPLOYMENT_TARGET` is in no trace of `leanposixc` or `lean-posix-ctty`, so changing it keeps the old objects, with the old choice of `posix_spawn_file_actions_addfchdir` or `_np`, and the availability check does not run again. The helper is written to the root package's bin directory: an executable of a dependency package built from a larger workspace may not find it next to itself (sol; consumer layout not run).
Fix: add the variable's value to the traces (or pass it as a flag); document or test the helper's place.
Check: build, set the variable, build again: the objects are compiled again.
Reproduce each half first; a half that does not reproduce is reported, not changed.

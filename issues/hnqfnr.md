lean-posix: a helper that dies before its exec fails the spawn, a refused pid does not hide a later member, and openPty's doc matches trySpawn

Requires: none

Found in the audit of 2026-11-28 (round 20261128-162911-2f59: sol, fable, the caller). Narrowed by the coordinator and the models (round 20261128-165203-476c): fixes only; the limits that would only be stated are the owner's question in Needs a decision.
- `trySpawn` with `ctty` or `record` reads an end of the result pipe after the greeting as a successful exec: a helper killed between the greeting and the exec comes back as `.ok pid`, against "the exec has succeeded by then". Fix it, or if no reliable acknowledgement exists, report BLOCKED rather than weaken the doc. A record line proves publication, not an exec: say so.
- `killSession` keys `refused` by pid: a later member that reuses a refused pid is skipped and missing from `left` (theoretical).
- `openPty`'s doc says `spawn ... s s s` works for a slave that is 0, 1 or 2; `trySpawn` throws for those.
Check: `lake build`, `lake test`.

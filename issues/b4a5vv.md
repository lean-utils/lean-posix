Add .rr2/check: run lake test on every merge candidate, so integration no longer records the check as undeclared

Requires: none

The user, 2026-11-28 (translated: 'why is there none? it is needed'), after items wd54aa and 3pbobp were integrated with `Rr2-check: undeclared, no .rr2/check`: rr2 runs a repository's committed `.rr2/check` on the rebased candidate (rr2 commit 1b89041, 2026-11-24), and a repository without one still integrates (the owner's rollout decision of 2026-11-24, in that commit's message). lean-posix never got one.
Do, as lean-deps did (its commit bc777b0): `.rr2/check` is the one line `#!/usr/bin/env -S lake test --`, mode 100755; the `--` hands the appended path to the test driver. READ 2026-11-28: Tests/Main.lean's `main` runs the whole suite for an argument it does not name (the `| _` branch). Verify that `lake test` builds every default target `lake build` builds, and that the suite passes from a fresh worktree with no `.lake`. AGENTS.project.md admits the file as the one exception to 'no shell files' and states its rules; the README says the check runs before a change lands.
Check: `lake build`, `lake test` and `./.rr2/check` exit 0; with a temporary compile error `./.rr2/check` exits nonzero, then revert.
The branch adds `.rr2/check`, so rr2 refuses to integrate it until the owner approves its tip (`rr2 -C <lean-posix> integrate RUN --approve COMMIT`); that refusal is expected.

Decided by the user, 2026-11-28, asked in the lean-posix session: approve the integration of run 9199-1795885497326959 at tip c2054b235da7049b9b4d5bef95c3fb4201fee764, which adds .rr2/check, and restart the queue. Not chosen: approve without restarting; not yet.

lean-posix: record the owner's standing approval to push in DECISIONS.md

Requires: none

Decided by user 2026-11-29: consent to push, to be recorded somewhere permanently. The owner said it after the coordinator reported that item ho3nw5 still needs a go for its push.

Work: add to DECISIONS.md a dated entry: for this repository the owner approves, with no per-push go, pushing `main` to git@github.com:lean-utils/lean-posix.git and publishing a `pin/<sha12>` tag there. The coordinator applies to it the conditions of the owner's standing push approval for registry repositories: that exact URL (check the effective push URL), a fast-forward only, no push options, the repository's checks passing on that exact head, every outgoing commit belonging to approved items, a scan of every outgoing object for secrets with its result reported (a hit stops the push), the tag annotated and never moved or deleted, nothing that starts a release, deployment or paid action; `rr2 publish` where it is configured. The approval does not lift the rule that a library's breaking changes need their consumers verified (AGENTS.md, "Libraries and their consumers").

This item records the approval and pushes nothing.

Check: the entry is in DECISIONS.md; `lake test`.

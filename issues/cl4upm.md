lean-posix: push main and the pin/<sha12> tag of 3pbobp to origin after its integration

The user's decision of 2026-11-28 in item 3pbobp: after it is integrated, `main`
(fast-forward only) and its `pin/<sha12>` tag are pushed to origin once the
checks pass on that head and the outgoing diff is reviewed for secrets. No
force-push. The run of 3pbobp did not do this: rr2 forbids a run to push, and the
head that is pushed exists only after integration. pye4nf is the same for wd54aa;
one push covers both.

Do: on the integrated `main`, run `lake build` and `lake test`, review
`git diff origin/main..main` for secrets, tag the head `pin/<sha12>`, push `main`
as a fast-forward and the tag.

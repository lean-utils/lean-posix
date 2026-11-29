lean-posix: no open item collects the contract breaks for the next publication

Decided by the coordinator and the models 2026-11-29 (round 20261129-141600-d7cf, on the owner's order to decide everything with the models): a publication item run last, after the other items of Next, in order, listing every contract break since pin/8c55362cad3b; rr2's length check (nkz4im) and the consumers' handling of a failed leave (xgprov) are listed for their pin moves; the push needs the owner's go unless a standing approval covers it. Not chosen: publish only when a consumer asks; collect in each consumer's item.

Item c6yafn, which published pin/8c55362cad3b, is finished (`ls issues/c6yafn.md` finds no file; commit e59780d "issues: finish c6yafn ..."), so there is nowhere open to count a later break, although items still ask for that. Two are known: since bohdj3 a read of more than 2^31-1 bytes gives a short result where it gave nothing or EINVAL (see item nkz4im); since enshl2 the size `fstat` gives is only an allocation hint, so `readAt` and `readFileAt` may give more bytes of a regular file than that size said were there, up to `n`, and `FileAt.size` is then raised to cover them (docs/decisions/0017-file-size-hint.md). Other commits after the pin were not examined for breaks. Publication is outward and breaking changes need their consumers verified (AGENTS.md, "Libraries and their consumers"). Checked on the branch of enshl2, whose base is fcb5c6f.

## Merged from item nkz4im: lean-posix: rr2 takes one readFileAt result as a journal's whole tail

Was asked: where is the length check that rr2 needs before it pins the short reads above 2^31-1 recorded?
Offered: an item in rr2's queue now | with rr2's next move of its lean-posix pin

Since item bohdj3 a read of more than 2^31-1 bytes gives a short result where it gave nothing or EINVAL (22); the break was to be counted in item c6yafn, which is already finished (published 8c55362cad3b, without this change), so nothing open records it. In rr2 at 4055b4a, `Rr2/Progress.lean`, `lastIn` calls `Posix.readFileAt file from_ (size - from_)` and takes `g.bytes` as everything up to the file's end. Past 2^31-1 bytes (reached only when the last 1 GiB of a journal holds no whole entry) it threw on EINVAL before; with the short result it would parse a part that stops short of the end and could take an older entry as the last. rr2 pins c5e64269253493a2676bf7d16e348b6eb8bd6cb8 (its `lakefile.lean`), so nothing changes for it until it moves that pin. Seen with `grep -n lastIn -A22 Rr2/Progress.lean` and `grep -n lean-posix lakefile.lean` in rr2's checkout.

## Merged from item xgprov: consumers: rr2-view and lean-tui ignore a failed `termCtl .leave`, which now leaves the terminal in the full screen

Was asked: what should consumers do about a `leave` that fails as they end, once they pin lean-posix with item hvhja4?
Offered: each consumer queues an item in its own repository to call `leave` again on the failure and report the errno, taken with its pin update | lean-posix retries an EINTR inside `leave` (reopens docs/decisions/0011) | change nothing

Seen in item hvhja4 (round 20261129-123036-7bbe, fable). Since docs/decisions/0023 an explicit `leave` whose restore of the mode fails writes nothing, so a caller that ignores the errno and returns ends with the terminal on the alternate screen, its mode not put back (before: main screen, mode not put back). A background `leave` stopped by SIGTTOU fails with EINTR once continued, so no fault of the terminal is needed.

Checked 2026-11-29:
- rr2 checkout at 17b6a70, `git -C rr2 grep -n -E "termCtl|termEnter" -- '*.lean'`: `Rr2/Viewer/Driver.lean:709:    finally discard <| Posix.termCtl .leave`.
- lean-tui checkout at 79d3c88, same command: `Tui/Term.lean:37:def restore : IO Unit := discard <| Posix.termCtl 1000` (an older pin's numeric API).
- The current pins of the consumers were not checked for the change; it reaches them only with a pin update.

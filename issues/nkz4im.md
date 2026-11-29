lean-posix: rr2 takes one readFileAt result as a journal's whole tail

Question: what becomes of this proposal?
Options: drop it here, merged into ho3nw5 | keep it as a proposal

Was asked: where is the length check that rr2 needs before it pins the short reads above 2^31-1 recorded?
Offered: an item in rr2's queue now | with rr2's next move of its lean-posix pin

Since item bohdj3 a read of more than 2^31-1 bytes gives a short result where it gave nothing or EINVAL (22); the break was to be counted in item c6yafn, which is already finished (published 8c55362cad3b, without this change), so nothing open records it. In rr2 at 4055b4a, `Rr2/Progress.lean`, `lastIn` calls `Posix.readFileAt file from_ (size - from_)` and takes `g.bytes` as everything up to the file's end. Past 2^31-1 bytes (reached only when the last 1 GiB of a journal holds no whole entry) it threw on EINVAL before; with the short result it would parse a part that stops short of the end and could take an older entry as the last. rr2 pins c5e64269253493a2676bf7d16e348b6eb8bd6cb8 (its `lakefile.lean`), so nothing changes for it until it moves that pin. Seen with `grep -n lastIn -A22 Rr2/Progress.lean` and `grep -n lean-posix lakefile.lean` in rr2's checkout.

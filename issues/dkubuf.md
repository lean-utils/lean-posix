lean-posix: a read of more than 2^31-1 bytes gives nothing instead of a short result

Question: should the reads ask macOS for at most 2^31-1 bytes and give a short result when more are wanted?
Options: ask for at most 2^31-1 and give the short result | keep the empty result or EINVAL

macOS refuses a longer read with EINVAL (C probe on macOS 27.2: `pread` of INT_MAX+1 bytes gave -1, errno 22). So `readAt big 0 n`, with both the file and `n` above 2^31-1, is empty, which a caller cannot tell from "past the end"; `readFileAt` is EINVAL. Older than bzwy6h, which only stopped allocating for such a file read (`c/fd.c`, `read_from` and `buffer_for`; documented in `Posix/Fd.lean`, checked in `Tests/Main.lean`, `hugeReads`). `read` (`c/fd.c`) and `termRead` (`c/term.c`) still allocate such an `n` and then get the same refusal.

A short result changes what the public reads return, so every consumer is affected: for example rr2's `Progress.lastIn` (`Rr2/Progress.lean`, as read on 2026-11-29) takes what one `readFileAt` gave as the whole tail, and would need to check its length. Seen in diff review round 20261129-015519-05b0 (hydrogen, fable).

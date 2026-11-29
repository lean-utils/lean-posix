lean-posix: appendLine of 2 GiB or more writes nothing

Question: what becomes of this proposal?
Options: drop it here, merged into uyrzdg | keep it as a proposal

Was asked: should appendLine write such bytes in pieces of at most 2^31-1?
Offered: write in pieces and say that such an append is several writes | refuse it with a documented EINVAL before opening anything

Seen in item bohdj3 (not among its audit findings): `c/fd.c`, `lean_posix_append_line`, passes all that is left (`left`, the bytes and the newline put before a cut line) to one `write`. macOS refuses a write of more than INT_MAX bytes with EINVAL (bohdj3's probe on commit 649e4fb: `writeAll` of 2^31+1 bytes to a file gave 22 with nothing written; `appendLine` itself was not probed, its path is by reading). So `appendLine` gives `.error 22` for such bytes, after it may have made the file, against its doc comment in `Posix/Fd.lean` ("past any EINTR and short write"). The doc comment also says the bytes go "as one buffer"; pieces are several appends, which another writer without the caller's lock can come between, as after any short write.

Check: `lake test`.

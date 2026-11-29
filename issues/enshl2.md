lean-posix: the file reads trust a regular file's size, which a file system may understate

Question: should `readAt` and `readFileAt` keep reading no more of a regular file than `fstat` says it holds?
Options: keep the bound, as documented | take the size as an allocation hint only and read until `pread` gives nothing, an error or n bytes

Since bzwy6h `c/fd.c` `most_from` caps a read of a regular file at `st_size - offset`, as the item's decision says ("where that bound is true"). A file system whose regular files report less than they serve (named by a reviewer: macFUSE with direct I/O reporting size 0; not verified on this machine, no such mount was tried) now gives the reported part only, where it gave up to `n` bytes before. `Posix/Fd.lean` documents this. The second option brings the allocation of `n` bytes back for every read past the end. No known consumer reads such a file system. Seen in diff review round 20261129-015519-05b0 (sol).

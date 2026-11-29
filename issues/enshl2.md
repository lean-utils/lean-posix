lean-posix: the file reads trust a regular file's size, which a file system may understate

Decided by coordinator 2026-11-29 (round 20261129-023859-f0fa): take the size as an allocation hint only and read until `pread` gives nothing, an error or n bytes. Not chosen: keeping the bound; a second pass past the bounded part; a separate opt-in call.

Since bzwy6h `c/fd.c` `most_from` caps a read of a regular file at `st_size - offset`, as the item's decision says ("where that bound is true"). A file system whose regular files report less than they serve (named by a reviewer: macFUSE with direct I/O reporting size 0; not verified on this machine, no such mount was tried) now gives the reported part only, where it gave up to `n` bytes before. `Posix/Fd.lean` documents this. The second option brings the allocation of `n` bytes back for every read past the end. No known consumer reads such a file system. Seen in diff review round 20261129-015519-05b0 (sol).

Do (after item bohdj3, whose total of at most 2^31-1 bytes stays), delegated by the owner on 2026-11-29 ("decide, do not lower quality, ask the models"):
- Regular files only: allocate min(n, max(size - offset, 4096)), then one loop of `pread` at offset + got, growing by doubling up to n, until it returns 0, an error other than EINTR, or n bytes are read. A short `pread` is not the end. Devices and other kinds keep one read, since a loop could block.
- An error after some bytes were read gives those bytes; with none read it is the errno (`readAt`: empty).
- `FileAt.size` is the `fstat` size, raised to offset + bytes.size only when bytes were read and reach past it, so offset + bytes.size <= size whenever bytes is not empty, and an offset past the end of a truncated file still shows size < offset.
- Doc comments say: not a snapshot; a file that grows during the read gives up to n bytes.
- Count the change among the breaks of item c6yafn.
- Tests: an interposed `fstat` that understates a size (0, and size - 1), where the whole content is expected; an interposed short `pread` and one EINTR; a truncated file read past its end keeps size < offset. Each new-behaviour test fails against the code before.

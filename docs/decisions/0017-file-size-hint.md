# 0017: a regular file's size is only a hint to the file reads

Date: 2026-11-29 (item enshl2)

## Context

Since item bzwy6h `readAt` and `readFileAt` asked of a regular file, and
allocated, no more than `fstat`'s size left past the offset. A file system whose
regular files report less than they serve (a reviewer named macFUSE with direct
I/O reporting size 0; not verified on this machine) then gives the reported part
only, where it gave up to `n` bytes before.

## Decision

The coordinator's (2026-11-29, round 20261129-023859-f0fa), delegated by the
owner: the size is an allocation hint only. A regular file is read with `pread`
until it gives nothing, an error other than EINTR, or `n` bytes (at most 2^31-1)
are there. The room starts at `min(n, max(size - offset, 4096))` and doubles up
to `n`; from an offset of 2^63-1 or above there is none, and nothing is read. An
error after some bytes gives those bytes. `FileAt.size` is
raised to `offset + bytes.size` when bytes were read and reach past it. Anything
but a regular file keeps one `pread`, since a second could wait.

Within that: when the room is full and more may be wanted, one `pread` into a
buffer of 4096 bytes on the stack looks for more before the room grows, so a
file that ends where its size says is not given a second array of twice the size.

## Alternatives

Keeping the bound; a second pass past the bounded part; a separate opt-in call.

## Consequences

Below an offset of 2^63-1, a read of a regular file whose result holds some
bytes but fewer than `n` ends with a `pread` that found the end or failed, after
at least one that gave bytes, where one `pread` was made before. The read's room
is at least `min(n, 4096)`; before, it was at most what the size left past the
offset (none at or past the end). A file that grows during a read gives up to `n`
bytes, and the result is no snapshot. A caller can no longer take the result as
bounded by the size `fstat` gave: this is a contract break for the next
publication.

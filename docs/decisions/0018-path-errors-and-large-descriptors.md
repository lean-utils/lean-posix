# PATH errors passed by only in a search; a large stream number is a `dup2` failure

## Context

An audit (queue item bntbig, 2026-11-29) found that `trySpawn`'s PATH search
ended at ELOOP and ENAMETOOLONG, where `execvp` goes on, and that a stream's
descriptor in 0x80000000..0xFFFFFFFD was refused only after `/dev/null`, the
working directory and pipes were opened, though the contract says a source that is
not open is refused before anything is made. Each had two fixes. On this Mac
(macOS 27.2, arm64) `execvp` passes both errnos by in a PATH search and ends
with ENOENT when nothing ran, while for a name with a `/` it gives ELOOP or
ENAMETOOLONG itself; the library tries both kinds of name in the same loop.

## Decision

- ELOOP and ENAMETOOLONG are passed by only when the name has no `/` (derived
  from `argv[0]` in `c/spawn.c` and in the helper, as `candidates` does; the
  helper's protocol is unchanged). A name with a `/` keeps its errno.
- `c/spawn.c` refuses a stream number below -2 (as an `int`) at stage `dup2`
  with EBADF, with the other sources that are not open.

Made by a consult round on 2026-11-29 (20261129-094515-b6fd): for each choice
fable voted A and sol voted A (the two above). To undo either, revert the commit
that adds this file.

## Alternatives

- Pass ELOOP and ENAMETOOLONG by in both loops whatever the name: a direct path's
  errno would become ENOENT, a change of the public contract beyond the finding.
- Throw in `trySpawn` for a stream number of 2^31 or more, as for `keep`: a
  failure returned as a value would become an exception, a change of the public
  contract. Both models named this and the previous alternative as the ones that
  would need the owner's approval; neither was taken.

## Consequences

The rule that a name with a `/` is not searched now stands in three places
(`candidates`, `c/spawn.c`, `helper/ctty.c`). A direct path's ENOTDIR is still
said as ENOENT, as before. The protocol stays version 5, so a helper built from
an earlier pin passes the greeting and keeps the old search for `ctty` and
`record` spawns; consumers install the helper from the library's own pin
(`README.md`).

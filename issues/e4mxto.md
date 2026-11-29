lean-posix: the PATH search reports other errnos than execvp in two cases

Question: what becomes of this proposal?
Options: drop it and keep the documented behaviour | keep it as a proposal

Was asked: should trySpawn give execvp's errno in both cases, where today it differs?
Offered: match execvp in both, changing what the public contract returns | keep both and the doc comment that states them

Both are older than item bntbig, which documented them and left them.
Checked at commit 9c0798b on macOS 27.2 arm64 with throwaway C probes.

1. A name with a `/` through a file (`file/x`, `file` a regular file):
   `execvp("file/x", ...)` fails with errno 20 (ENOTDIR). The loops of
   `c/spawn.c` (`lean_posix_spawn`, "Each path in turn") and `helper/ctty.c`
   (`main`, the execve loop) pass ENOTDIR by whatever the name, so `trySpawn`
   gives ENOENT, with and without `record` or `ctty`.
2. A PATH directory that cannot be searched (mode 000), the name in none:
   `execvp("zzz", ...)` with `PATH=ns` and with `PATH=ns:/nonexistent` fails
   with errno 2 (ENOENT), while `posix_spawn("ns/zzz", ...)` and
   `execv("ns/zzz", ...)` give 13. Both loops then report EACCES. No test pins
   this case.

A change would pass ENOTDIR by only for a name looked up on PATH (as
`docs/decisions/0018-path-errors-and-large-descriptors.md` does for ELOOP and
ENAMETOOLONG) and, after EACCES, count the path only when a file is there; the
second needs a look at Apple's `execvP` source for the exact rule. Tests: both
cases directly and through the helper.

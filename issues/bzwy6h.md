lean-posix: the reads allocate the whole requested size before knowing a byte can be read

Seen in the diff review of qf3j2y (round 20261128-214415-f673, sol), checked by reading, not run: `c/fd.c` `lean_posix_read_at` (`lean_alloc_sarray(1, 0, n)` before the NUL check and the open), `lean_posix_read_file_at_raw` (after `fstat`, before the read), `lean_posix_read`, and `c/term.c` `lean_posix_term_read` allocate capacity `n`. A very large `n` can end the process out of memory where the doc comment promises an empty or short result (a missing file, an offset past the end). Older than qf3j2y for all four. Wanted: either the doc comments say that `n` bytes are allocated, or the allocation is bounded by what can be read.


Decided by the coordinator and the models 2026-11-29 (round 20261129-000501-655d): check arguments and open before allocating, cap the file reads by what the file holds where that bound is true (not for devices), and say in the doc comments of the stream reads that `n` bytes are allocated. Not chosen: chunking a single read.

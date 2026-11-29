lean-posix: readAt and readFileAt of a FIFO with no writer wait for ever

Question: should `readAt` and `readFileAt` open a FIFO without waiting, so that it answers at once?
Options: open with O_NONBLOCK so a FIFO answers at once | keep the wait, as documented

`c/fd.c`, `lean_posix_read_at` and `lean_posix_read_file_at_raw` open with `O_RDONLY | O_CLOEXEC`; such an open of a FIFO waits for a writer (open(2)), and the `pread` that follows can only fail with ESPIPE. A writer whose open that releases then finds the reader gone. Checked by reading, not run. Older than bzwy6h, which documents the wait in `Posix/Fd.lean`. O_NONBLOCK would also reach reads of devices, so the change must say what those give. Seen in diff review round 20261129-015933-4fb9 (fable).

lean-posix: openEvents and watch block for ever on a FIFO without a writer

Audit of 2026-11-29 at commit d5a7c1f (consult round 20261129-065337-71f9, fable). Confirmed by a C probe on macOS 27.2: `open(fifo, O_EVTONLY | O_CLOEXEC)` of a FIFO without a writer did not return and the probe ended by its test deadline.

Where: `c/kqueue.c`, `open_events`, used by `openEvents` and `watch`. Anything able to write the directory can make such a FIFO, and the calling thread then hangs where the doc promises a descriptor or an errno. Same class as item u3tzui, which names only `readAt` and `readFileAt`.

Fix: open without waiting (O_NONBLOCK), measure what a watch of a FIFO then gives, and say it in the doc comments.

Check: a test with `mkfifo` run in a child under the suite's watchdog; `lake test`.

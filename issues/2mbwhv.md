lean-posix: a watch of a FIFO is its reader and can swallow a writer's data

Question: should `openEvents` and `watch` go on opening a FIFO, whose descriptor is then a reader of it?
Options: keep opening it, as documented | refuse a FIFO with an errno after the open

Found in item yn3kcg (macOS 27.2, commit 4dd6f68, whose change stops the open from waiting and documents this). C probes: with only `open(fifo, O_EVTONLY | O_CLOEXEC | O_NONBLOCK)` held, a non-blocking writer's open succeeded (before it: errno 6), and a program writing 512-byte blocks printed `8192 bytes taken, then -1 errno 35`; a reader opened after both descriptors were closed printed `reads 0`. So a program that makes such a FIFO under a watched path, or writes to one, has its writer go on, then wait or lose the data. Before that commit the same held only when a writer was already there at the open; without one the open never returned.

Refusing changes what the two bindings return (a public contract of every consumer), and needs the file's type after the open.

Check: a test of the chosen behaviour through `tests fifo-watch`; `lake test`.

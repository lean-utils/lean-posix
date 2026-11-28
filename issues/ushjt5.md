lean-posix: openPty starts the slave's termios from the pty's own attributes

Requires: none

Found in the audit of 2026-11-28 (round 20261128-164615-371e, fable; checked by reading). `lean_posix_open_pty` (`c/pty.c`) calls `cfmakeraw` on a zeroed `struct termios`: the speeds are 0, CREAD is clear and the control characters but VMIN and VTIME are 0. A child that turns ICANON or ISIG back on gets NUL as its end-of-file, interrupt and erase characters (effect on real programs not run).
Fix: `tcgetattr` the slave first, then `cfmakeraw`, then `tcsetattr`.
Check: `lake test`: VEOF, VINTR and the speeds of a new slave are the system's, and the slave is still raw.

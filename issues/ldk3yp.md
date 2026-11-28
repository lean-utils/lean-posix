lean-posix: entering the full screen twice keeps the terminal as first found

Requires: none

Found in the audit of 2026-11-28 (round 20261128-162911-2f59: sol, and the caller independently; read at 6ed0783, before item wd54aa, which changes `c/term.c`, so check this against its result first). `enter_screen` (`c/term.c`) reads the current attributes into `saved` every time: `enter`, `enter`, `leave` restores raw mode. Its `tcsetattr` and `write` failures also report success. Fix: keep the first snapshot while the screen is on, and report a failed `tcsetattr`.
Check: `lake test`, enter twice on a pty, leave, compare the attributes.

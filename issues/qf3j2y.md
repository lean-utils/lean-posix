lean-posix: refuse strings and offsets that libc would read as something else

Requires: none

Found in the audit of 2026-11-28 (round 20261128-164615-371e: sol, fable; checked by reading). Every `lean_string_cstr` use passes a Lean string with an embedded NUL as its prefix: `lockFile` locks, and `appendLine` appends to, another path than the one named, and a spawn argument or environment entry is cut. `readFileAt` and `readAt` cast a `UInt64` offset to the signed `off_t`: an offset above 2^63 gives EINVAL where the doc promises no bytes (sol).
Fix: refuse an embedded NUL (EINVAL where the binding returns an errno; say what the others do), and answer an offset past the largest `off_t` as past the end. Changes public contracts.
Check: `lake test`, one case per binding family.

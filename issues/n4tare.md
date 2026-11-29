lean-posix: TermMouse.buttons promises drags it does not report

Question: what becomes of this proposal?
Options: drop it here, merged into 4bzo6s | keep it as a proposal

Was asked: should the doc comment of `TermMouse.buttons` stop promising drags, or should `.buttons` start reporting them?
Offered: correct the doc comment: clicks and releases, drags need `.anyMotion` | write `?1002h` for `.buttons` and add `?1002l` to `mouse_off_seq` and `leave_seq`

Owner-gated element: a public contract (AGENTS.md, Human Responsibility). Either option changes it: the first narrows what the doc comment promises, the second changes the bytes every `.buttons` consumer gets. Split from item nqhcol (its finding A3), whose other part (`reenter` turning the mouse reports off) is done.

Finding, checked at 684e072: `Posix/Term.lean:71` says "SGR reports of the buttons: clicks, releases and drags."; `c/term.c:44` (`mouse_seq`) writes `?1000h ?1006h`. The xterm control sequences (https://invisible-island.net/xterm/ctlseqs/ctlseqs.txt, read 2026-11-29): "Normal tracking mode sends an escape sequence on both button press and release"; "Button-event tracking is essentially the same as normal tracking, but xterm also reports button-motion events ... enabled by specifying parameter 1002". No real terminal was driven.

Consumers seen: lean-tui (79d3c88, pinning lean-posix 3cfa092) enters with the buttons mode and its decoder drops motion reports (`Tui/Input.lean`, `mouseInput`: "a motion (32 added) is none"); rr2 (4055b4a) enters with `termEnter (motion := true)`, which is `.anyMotion`. Other consumers were not searched for a use of drags under `.buttons`.

The second option: an older successor's `leave_seq` lacks `?1002l`; xterm-like terminals are expected to clear tracking on `?1000l` too, unproven. Tests pin `?1000h` (`Tests/Main.lean`, `mouseOn`; `Tests/term_job.c`, `ENTER`, `MOUSE_OFF`, `LEAVE`), and `mouse_off_seq` is repeated inside `leave_seq`.

Consult round 20261129-090221-ab79 (advice, not approval): sol, hydrogen and fable each recommend the first option.

Check: `lake test`; for the second option also the new bytes and a manual drag in a real terminal.

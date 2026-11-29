# 0010: takeHanded while this process holds the full screen

Date: 2026-11-29 (item zszqle)

## Context

`take_handed` (`c/term.c`) returned early only for a screen taken already. With
the screen entered by the process's own `enter`, it copied the hand-over over
`saved` while the installed handler may run and read it, so a signal could put
back a torn `struct termios`; a hand-over of another process also replaced the
terminal as found.

## Choices

1. What `takeHanded` does then.
   - Options: refuse and keep the terminal as saved; copy with the ending signals
     blocked; state it in the doc comment only.
   - Choice: refuse, by the coordinator and the models (round
     20261129-000501-655d). A screen taken already stays a no-op.
2. The hand-over held, on refusal.
   - Options: it stays held; it is dropped, as every other call of `takeHanded`
     did.
   - Choice: it stays held, so a refused call changes nothing: `execResume`
     passes it on, `dropHanded` drops it, and a call after `leave` takes it. A
     successor that entered first keeps in it the only record of the terminal as
     its predecessor found it. Votes (diff review round 20261129-005607-2565):
     sol, fable and hydrogen, stays held.

## Undo

Revert the commit that adds this file.

lean-posix: restart the rr2 queue, stopped at the owner's order after wi4gy3

Question: should the queue of "Next, in order" be started again?
Options: start it when the owner asks | keep it stopped

Decided by the user on 2026-11-29: keep it stopped. The question above stays open until the owner asks to start it.

The owner ordered on 2026-11-29 to stop the queue after the item then running. `rr2 queue --agent claude2` ran svv533 and wi4gy3 (the last integrated at dc5d1b6bb9e2) and ended with exit 0: "stop requested (rr2 queue stop), after wi4gy3". 20 items remain in "Next, in order", the first afewcg. No restart rule covers a stop the owner ordered, so a coordinator does not restart it. Local `main` was not pushed by the coordinator.

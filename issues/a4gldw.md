lean-posix: restart the rr2 queue, stopped at the usage limit after hvhja4

Question: who starts the queue again after the usage limit resets at 13:00 on 2026-11-29?
Options: the coordinator, when the owner writes to it after the reset | keep it stopped

`rr2 queue --agent claude2` ran u3tzui through hvhja4 (19 items, the last integrated at 3051d6f3de32) and ended with exit 6: "usage: all profiles at or above 90 percent until 1795953600 (Unix seconds)". No run ended BLOCKED. 13 items remain in "Next, in order", the first svv533. A start before that time ends the same way; the coordinator cannot wait for it (the delay-check hook refused a waiting command earlier that day).

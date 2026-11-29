lean-posix: a stop of Lake's whole process group still gets no verdict from `lake test`

Question: what becomes of this proposal?
Options: drop it and keep the documented behaviour | keep it as a proposal

Was asked: should the suite of `lake test` run in a process group of its own, so that a stop of the group it shares with Lake still ends with a verdict?
Offered: its own group, with the supervisor forwarding SIGINT, SIGTERM, SIGHUP and SIGQUIT to it and the suite ending its group when the supervisor is gone | keep it in Lake's group, as delivered

Left over from zmues3 (commit b85761d25488960bc4908f6466bbb6b4db9bda15; `docs/decisions/0020-test-supervisor.md`). The supervisor (`lean_posix_test_supervise`, `Tests/support.c`) ends a suite it sees stopped. A stop sent to the whole group stops the supervisor too, so one of the causes the merged item 5ozpjw names (a signal to the wrong group, a terminal access from a background group) can still leave the run without a verdict.

Premise, checked at b85761d25488960bc4908f6466bbb6b4db9bda15: `.lake/build/bin/tests supervise waits` was started in a session of its own, its group was sent SIGSTOP (`os.killpg`), `waitpid(WUNTRACED)` reported the supervisor stopped by signal 17, and `ps -o pid=,pgid=,state=,command=` showed:

    17474 17474 Ts   .lake/build/bin/tests supervise waits
    17479 17474 T    .../.lake/build/bin/tests child waits

Consult round 20261129-104502-966b (sol, hydrogen, fable): each recommended a group of the suite's own, and each said it changes which processes a group signal reaches, which makes it the owner's choice (the owner's control; an invariant). Their points, not verified here:

- A SIGSTOP or SIGKILL sent to Lake's group would no longer reach the suite or its children. The suite can end its own group when the supervisor is gone (`kill(0, SIGKILL)`); check how rr2 cancels a run.
- A read of a terminal stdin by the suite or a child of it would raise SIGTTIN, as the group is not the terminal's foreground one, and the run would fail.
- On a stop, `kill(-child, SIGKILL)` before the child is reaped would end the group's other members. zmues3's decision rules out signals to a list of pids and to Lake's group; confirm that a signal to the suite's own group is meant to be allowed.
- `Tests/Main.lean` modes that expect `tests` not to lead its group need a check.

Check, if the first option is chosen: a stand-in that sends SIGSTOP to its own group ends as failed under the supervisor, and `lake test` passes.

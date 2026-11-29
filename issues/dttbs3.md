lean-posix: the test supervisor drops output when its caller accepts nothing for a second

Question: after the suite of `lake test` ended, should the supervisor keep giving up on a caller that accepts no byte for a second, or wait for the caller however long it takes?
Options: keep the bound, so that `lake test` always ends | wait for the caller, so that no output is lost

From zmues3 (commit b85761d25488960bc4908f6466bbb6b4db9bda15). `lean_posix_test_supervise` (`Tests/support.c`, `RELAY_STALL_MS`) relays the suite's output; after the suite's end it exits once a whole interval of 1000 ms passes in which the caller accepted no byte (labelled `delay: external deadline: the caller reading the supervisor's output`). The exit status is kept; the rest of the output, the verdict line included, is lost for a caller that is alive and only slow, such as a paused pager. Without the bound, a caller that never reads and never closes keeps `lake test` from ending. Recorded in `docs/decisions/0020-test-supervisor.md`, "Consequences".

Raised in consult rounds 20261129-104502-966b (fable: remove the bound, or the owner decides; sol: delivery and prompt exit cannot both be guaranteed) and 20261129-105437-1681. The path where the bound ends the supervisor has no test; `supervisorEnds` runs under it with a caller that reads.

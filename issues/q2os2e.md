lean-posix: a failed helper spawn blocks for ever when the caller may no longer signal the helper

Question: what should a failing helper spawn do when SIGKILL of the helper is refused?
Options: close the go pipe only for a helper known not to run the program, otherwise report without reaping | state the limit | let the helper treat a closed go pipe as refusal instead of "go on"

`kill_and_reap` (`c/spawn.c`) ignores the result of `kill` and then waits in `waitpid`. On the failure paths of `await_exec` (the caller's `kqueue`, watch or write fails) the helper still waits for the go byte, and the caller closes the go pipe only after the reap. If `kill` fails with EPERM (for example another thread permanently drops the process's credentials during the spawn of a privileged helper), both wait for ever. Found by reading the code (round 20261128-212318-be8c, sol); not reproduced. The first option needs care: the helper takes the pipe's end as "go on", so closing it lets the program run. The third changes decision 0008's rule that a program whose caller died is still run.

lean-posix: waitUnreaped does not handle a change of SIGCHLD's action during its wait

Question: is it acceptable that `waitUnreaped` may never return, or leave the child unreaped, when SIGCHLD's action changes during the wait?
Options: keep it as the precondition its doc comment states | look for a wait that is safe under such a change and implement it

A limit of item 4xdv4g, at commit ad4d195. After the exit event, `wait_unreaped` (`c/spawn.c`) reads SIGCHLD's action once (`kernel_reaps`): with SA_NOCLDWAIT it returns ECHILD, else it makes a blocking `waitid`. If another thread sets SIGCHLD to be ignored between that read and the kernel's own look as the child exits, the `waitid` may not return while another child lives; if it clears it in between, ECHILD is returned and the child may stay unreaped. Read from the code and from XNU's `proc_exit`; neither interleaving was run. See `docs/decisions/0013-wait-unreaped-kqueue.md`. No such wait was identified during the item.

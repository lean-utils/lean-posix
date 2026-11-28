lean-posix: a successor started in the background with a pending signal dies leaving the full screen entered

Question: should the constructor write the leave sequence when it may not take the terminal and a held signal is pending?
Options: write it with SIGTTOU blocked when a held signal is pending and stdin's terminal is raw | keep the documented limit

Found by fable (round 20261128-170609-8add), from the design; not reproduced.
`take_at_start` in `c/term.c` unblocks the held signals also when `left_raw` says
the process may not take the terminal; a pending SIGTERM then ends it with the
default action, the alternate screen still entered. In the background the modes
are the foreground job's, so only the screen sequence is in question, and writing
it draws into another job's terminal. Stated in `Posix/Term.lean`, "The next
build".

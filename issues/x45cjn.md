lean-posix: a helper spawn now fails with EMFILE for a child with no free descriptor

Question: is it acceptable that the helper needs one free descriptor for its kqueue before the exec?
Options: keep it as a stated limit | free a descriptor the helper no longer needs before making the kqueue

Protocol 4's helper makes a kqueue (to watch its caller's exit and exec while it waits for the go byte). A child whose inherited descriptors fill its table fails at `the result pipe` with EMFILE, where protocol 3 executed the program. Stated in `docs/decisions/0008-exec-acknowledged.md`; no test forces it. The second option needs a check that enough descriptors can be closed in every case (the result and go pipes are both still needed while it waits).

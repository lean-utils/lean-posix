lean-posix: record the owner's accepted limits in DECISIONS.md and state each one where its caller reads it

Decided by the user 2026-11-29: accept the limits below as they are and drop their items. Not chosen: keeping them in Proposed; going through them one by one. ybs2ri was left out and is asked separately.

Do: add one dated entry to `DECISIONS.md` under its own topic, naming each accepted limit in one line. For each, check that the doc comment or decision record a caller would read states it as the code behaves after the items queued before this one, and add the missing statements (comments and docs only, no code or contract change). `rmn3f2` is an interface not added (note it only in `DECISIONS.md`), as are the rejected options of `h3zm2i`, `7oodhl` and `wwkoer`. Also accepted: an exit consumed through the public `ExitWatch.kq` leaves `wait` blocked (what is left of nfixjs), and `enter` and `reenter` do not report a failed write of the screen (what is left of dszbfy).

Each item's full text is in git history: `git log --diff-filter=D -p -- issues/<id>.md`.

Check: `lake test`.

Accepted:
- pms2lm: a ctty spawn near ARG_MAX fails at the helper where the program alone would start
- eqihuw: an ending signal handled on another thread during a terminal change can leave the terminal raw
- 42f4wb: a signal the program once ignored or caught can end it at a later reenter
- 6o3k65: a background program can stay stopped after SIGTERM in the windows reenter does not cover
- a6a5uz: the ending-signal handler blocks for ever in its write when the terminal takes no output
- w67hpa: a successor started in the background with a pending signal dies leaving the full screen entered
- skeuqi: a signal another thread is handling when execResume's execv ends that thread is lost
- rmn3f2: let a successor read or set the handed mouse mode without clearing the screen
- on3gu4: processAuditToken could say EPERM of a live child of the same user that execs
- h3zm2i: an audit token kept across a restart of its holder, bound to the boot
- gow7ql: an audit token kept for 2^32 forks and execs can match a later process
- hrvtk6: killSession may report an execing member as refused and leave it running, after two EPERM in a row
- gujez3: killSession spends rounds without waiting on a member that gives no token or whose token is dead, and can report it left
- h7zhbo: a background enter gives 1 after `fg` instead of entering
- swib6l: installHandlers leaves the terminal unrestored when abort or a fault meets an ignored signal
- 4huuwf: a signal set to ignored on another thread during installHandlers can get the handler
- sqd2aa: `keep` still fails with EBADF for an inherited 0, 1 or 2 that is close-on-fork or a kqueue
- zcab24: the inline expressions left in the tests and Diag write declarations and constants by hand, unchecked
- 7oodhl: kqSetup's errno does not say which watch failed, nor whether SIGWINCH is watched
- acatpe: the helper can wait for a foreign holder of the go pipe when its caller execs or a debugger takes it over
- ndd5tm: a helper that dies before greeting can keep a spawn waiting for a foreign holder of the result pipe
- x45cjn: a helper spawn now fails with EMFILE for a child with no free descriptor
- q2os2e: a failed helper spawn blocks for ever when the caller may no longer signal the helper
- wwkoer: a spawn whose wait for the exec fails reports the same stage as one that ran nothing

Also state what the audit of 2026-11-29 found unclear under the accepted limit skeuqi: an `execResume` that passes no hand-over that takes skips `ending_by`, and the doc sentence reads otherwise (`c/term.c`).

Decided by user 2026-11-29 (round 20261129-021553-b066): also accepted, so record it with the others (item adegyi): a signal a Lean program blocks in `main` still ends it through the first thread after `installHandlers`; point the `installHandlers` doc comment to `catchSignals`.

Decided by coordinator 2026-11-29 (round 20261129-023859-f0fa), under the owner's delegation: record also what item afewcg leaves uncovered in the signal handler's write (EAGAIN of a non-blocking stdout, more than 8 interruptions).

Decided by user 2026-11-29: also accept the limit of dropped item htpm6s, so record it with the others: a change of SIGCHLD's action during `waitUnreaped` breaks the precondition its doc comment states (it may then never return or leave the child unreaped).

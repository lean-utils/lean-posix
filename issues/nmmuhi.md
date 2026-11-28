lean-posix: killSession can end a later session that took the number, in windows its leader check does not cover

Question: is the stated limit of killSession's leader check accepted, or should the check be narrowed further?
Options: accept it as stated, callers that need none keeping their child leader unreaped until the call returns | check the leader again before every round | refuse a leader that is gone unless the caller says the session is still its own

Stated in `killSession`'s doc and docs/decisions/0006-process-identity.md. Each case needs the old session to have emptied, the pid space to go round to its number and a new session to be made under it: after the check and before a round; between two rounds; or before the check, when that later session's leader is gone too, which cannot be told from the session of a gone leader. Not reproduced. Item svjnfu requires that a gone leader with members is cleaned, so the third option changes that requirement; the second narrows the first two windows only. The window between a member's second getsid and its kill is item 4cxhy4's.

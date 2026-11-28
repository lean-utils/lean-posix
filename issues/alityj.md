lean-posix: record the owner's accepted limits in DECISIONS.md and state each one where its caller reads it

Decided by the user 2026-11-29: accept the limits below as they are and drop their items. Not chosen: keeping them in Proposed; going through them one by one. ybs2ri was left out and is asked separately.

Do: add one dated entry to `DECISIONS.md` under its own topic, naming each accepted limit in one line. For each, check that the doc comment or decision record a caller would read states it as the code behaves after the items queued before this one, and add the missing statements (comments and docs only, no code or contract change). `rmn3f2` is an interface not added (note it only in `DECISIONS.md`), as are the rejected options of `h3zm2i`, `7oodhl` and `wwkoer`. Also accepted: an exit consumed through the public `ExitWatch.kq` leaves `wait` blocked (what is left of nfixjs), and `enter` and `reenter` do not report a failed write of the screen (what is left of dszbfy).

Each item's full text is in git history: `git log --diff-filter=D -p -- issues/<id>.md`.

Check: `lake test`.

Accepted:
- pms2lm eqihuw 42f4wb 6o3k65 a6a5uz w67hpa skeuqi rmn3f2 on3gu4 h3zm2i gow7ql hrvtk6 gujez3 h7zhbo swib6l 4huuwf sqd2aa zcab24 7oodhl acatpe ndd5tm x45cjn q2os2e wwkoer: 

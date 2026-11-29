# Decisions

The owner's standing rulings for this repository (AGENTS.md, Rule 5).

## History and pin tags

- 2026-11-09, scope: this repository's history and the `pin/*` tags here that
  rr2 pins. lean-posix is the owner's own repository, so its history may be
  rewritten and rr2's `pin/*` tags here moved to the rewritten commits, an
  exception to AGENTS.md Rule 6 ("`pin/*` tags are never moved or deleted").
  rr2 then rewrites its own history too, so that its old commits pin the new
  lean-posix commits rather than keeping the old ones fetchable. The owner:
  "move them; lean-posix is my repo", and the old rr2 commits "are to be
  rewritten". Done once, in rr2's item j4kuy5. The ruling covers rr2's tags
  only: rr's `pin/*` tags here are not covered, nor are other consumers'
  (lean-tui), and Rule 6 holds for them.

## Publication

- 2026-11-29, scope: this repository; pushing `main` to
  `git@github.com:lean-utils/lean-posix.git` and publishing a `pin/<sha12>` tag
  there. The owner approves both with no per-push go: they consented to push
  and asked for the consent to be recorded permanently, saying so after the
  coordinator reported that item ho3nw5 still needed a go for its push
  (recorded by item wi4gy3). The coordinator applies to this approval the
  conditions of the owner's standing push approval for registry repositories:
  - exactly that URL, checked as the effective push URL;
  - a fast-forward only, with no push options;
  - the repository's checks passing on that exact head;
  - every outgoing commit belonging to approved items;
  - a scan of every outgoing object for secrets, its result reported; a hit
    stops the push;
  - the tag annotated, and never moved or deleted;
  - nothing that starts a release, deployment or paid action;
  - `rr2 publish` where it is configured.

  The approval does not lift the rule that a library's breaking changes need
  their consumers verified (`AGENTS.md`, "Libraries and their consumers").

## C files

- 2026-11-09, scope: where this library's C lives and what building it needs.
  The owner lifted the rule that lean-posix's C lives only in
  `@[extern c inline]` expressions and asked where C outside them is better.
  Consult round 20261109-174150-a3d1 answered: where compiler-checked system
  declarations pay, since every struct layout and constant in an expression is
  written by hand and two such mistakes were found that day. Approved by the
  owner: `termCtl`'s C moves to `c/term.c`, its signal handler a true
  `void handler(int)` instead of `lean_posix_term_ops` cast to one (the
  accepted debt of commit f2abbae), and `c/abi.c` asserts the expressions'
  numbers against the SDK's headers; Odin was rejected as a compiler every
  consumer would need. Decided by the owner the same day: the macOS SDK
  (Xcode or the Command Line Tools) is a build requirement of lean-posix and
  of every consumer (rr, rr2, lean-tui, ffprogress), and `README.md` says so.
  The other bindings stay inline expressions; moving one into `c/` is its own
  change.
- 2026-11-28, a note on the state, no new ruling: since then the other bindings
  moved into `c/` too, and `Posix/` holds no inline expression; `c/abi.c` is
  deleted (item 7jmon7), the errnos the Lean sources write as numbers asserted
  in each module's C file instead.

## Toolchain

- 2026-11-21, scope: the Lean toolchain of this repository. Every Lean
  repository of the owner moves to one toolchain,
  `leanprover/lean4:nightly-2026-11-19`, so that the other toolchains in
  `~/.elan/toolchains` can be removed once all have moved (their removal is
  not part of this repository's work). Relayed that day by the
  gta5-on-macos-aarch64 session as the owner's decision, and approved by the
  owner in the lean-posix session the same day (item ugxmnw). Moving to
  another toolchain is a new decision.

## Trust

- 2026-11-29, scope: `killSession`'s fallback for a member whose audit token
  macOS refuses, and nothing else. The owner trusts `proc_pidinfo`'s flavor 17
  (`PROC_PIDUNIQIDENTIFIERINFO`, which no public header declares) and the place
  of the pid and pid version in an audit token, so that such a member is
  signalled by a token built from them, never by pid
  (`docs/decisions/0015-built-audit-token.md`; item ybs2ri, following the
  owner's choice of 2026-11-28, round 20261129-003440-edfc). Not chosen:
  keeping the member refused, or signalling it by pid.

## Licence

- 2026-11-24, scope: this repository. The owner's Lean libraries and tools use
  the licence the Lean project uses, the Apache License 2.0, instead of MIT
  (or, where there was none, instead of no licence). Ruled from
  grand-persuit's coordinating session; queued here as item ilovqt. The owner
  is the only author in this repository's history, so he may relicense;
  versions already published under MIT stay MIT for whoever took them.
  `LICENSE` holds the licence's full text
  (https://www.apache.org/licenses/LICENSE-2.0.txt) with the appendix's
  copyright line filled in as "Copyright 2026 Roman Frołow".

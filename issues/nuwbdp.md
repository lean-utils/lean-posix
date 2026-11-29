lean-posix: restart the rr2 queue, stopped at the owner's order after wiv7kl

Question: should the queue of "Next, in order" be started again?
Options: start it when the owner asks | keep it stopped

The owner ordered on 2026-11-29 to stop the queue after the item then running. It ended after wiv7kl (exit 0) with 24 items in "Next, in order". No restart rule covers a stop the owner ordered, so a coordinator does not restart it. The profile claude2 had used 75% of its usage limit then.

Asked again on 2026-11-29, after the triage of Proposed: the owner answered "not yet". The question stays open.

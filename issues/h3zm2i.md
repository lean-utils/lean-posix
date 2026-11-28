lean-posix: an audit token kept across a restart of its holder, bound to the boot

Question: should lean-posix give `AuditToken` a serialized form that is restored only in the boot that made it?
Options: add a versioned serialized form carrying `kern.bootsessionuuid`, with a restore that refuses another boot | leave it out: a restarted consumer takes the token by pid and checks the recorded start time and session

From lean-posix item u7ijrz. `AuditToken` (`Posix/Process.lean`) has private bytes, no serialized form, no equality and no accessor. A consumer that restarts (rr2's item 7vebdh) cannot keep a token and has to take it again by pid, then check `processStart` and the session before it signals. In the design round 20261128-174337-eba5 both sol and fable recommended adding persistence; the item listed three functions only, so it was not added (`docs/decisions/0005-audit-token.md`). Pid versions count from the boot on (read in XNU's source, not measured across a reboot); `sysctl kern.bootsessionuuid` was readable on macOS 27.2.

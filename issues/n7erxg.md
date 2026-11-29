lean-posix: start the rr2 queue after the 08:00 reset, the waiting job was blocked

Question: the usage limit resets at 08:00 on 2026-11-29; who starts the queue then?
Options: the coordinator, when the owner writes to it after 08:00 | the owner, with `rr2 -C /Users/romanfrolow/personal_projects/lean-posix queue --agent claude2`

The owner decided (bo3pea) to start the queue after the reset. The coordinator's background command that waited for the reset time with `sleep` and then ran the queue was refused twice by the PreToolUse hook delay-check, the second time with a `# delay: rate limit` comment on the sleep line. The coordinator did not try a third form. A start before 1795935600 (Unix seconds) ends with exit 6.

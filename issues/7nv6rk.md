Defects confirmed by the 2026-12-07 model audit: checks that cannot fail, ignored options, lost records

Requires: none

Verified by reading the source at 1580cef7622e, nothing run (report: the model audit of 2026-12-07, prevention round 20261207-235151-0268). Each fix wants a test or seeded defect that fails first. Worst first:

- Tests/Main.lean:149-154: "run ends once supervisor is gone" passes if the run had already exited or the watch failed
- Tests/Main.lean:2199 can pass with zero token calls
- Tests/Main.lean:3118 closes descriptors twice; 2458, 2474, 2631 leave kqueues open; 2173 and support.c:343 leak on error paths

Approved by the owner 2026-12-08 (translated: "I approve all", about the items from the 2026-12-07/08 model audit).

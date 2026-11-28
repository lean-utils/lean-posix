lean-posix: push main and the pin/<sha12> tag of svjnfu to origin after its integration

Question: may main and the pin/<sha12> tag of the integrated svjnfu commit be pushed to origin?
Options: push both after integration, once rr2 is ready to move its pin | leave them unpushed for now

A consumer pins a commit that carries a tag `pin/<sha12>` (README.md, "Use"). The commit is a breaking change of `killSession` and of the spawn record, so a consumer moves its pin only with its own change.

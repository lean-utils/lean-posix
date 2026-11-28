rr2 runs: the search hook demands fff MCP tools that the run does not have

Question: should rr2 runs get the fff MCP server, or should the search hook allow shell search where fff is not available?
Options: register fff in the runs | the hook only reminds when the session has no fff tool

In the run of item hnqfnr the PreToolUse hook denied a shell `grep` of the repository, naming `mcp__fff__grep`; `ToolSearch "select:mcp__fff__grep,mcp__fff__find_files,mcp__fff__multi_grep"` answered "No matching deferred tools found". After a second denial the run listed definitions with a `python3 -I` regex, which the denial had said is denied the same way: a retry of a denied call in another form, against the run's rules. A later denied search (of `issues/`) was not retried. The hook is agent-kit's `hooks/search_reminder.py`; the fix belongs there or in rr2's session setup.

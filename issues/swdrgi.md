lean-posix: exec and spawn cut an argument, path or env entry at a NUL byte

Question: should exec and spawn refuse a string with a NUL byte with EINVAL instead of passing on its prefix?
Options: refuse with EINVAL before anything runs | document the cut in each doc comment

Seen while doing tuw6vt, by reading the code at commit d1c7a72 (no reproducer was run). A Lean `String` may hold U+0000. `lean_posix_exec` (`c/process.c`) puts `lean_string_cstr` of each `argv` entry into the array it gives `execvp`, and `lean_posix_spawn` (`c/spawn.c`) does the same for the candidate paths, `argv` and the env entries, so the program gets only what precedes the first NUL. Neither function checks for one, and the doc comment of `Posix.exec` does not mention it. `execResume`, `cwd` and the other path-taking bindings were not examined.

The first check is a test that passes such a string to `exec` and to `trySpawn` and shows what the child receives. Refusing changes what public declarations return, a contract change for the consumers.

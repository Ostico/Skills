# Tools (local investigator)

You cannot run commands yourself. Each reply is ONE JSON object that asks for one action. The
pipeline runs it and sends you the result. Actions:

- {"action": "read", "tree": "head"|"base", "file": "path", "start": 10, "end": 80}
  Lines of a file, numbered (at most 250 lines per read).
- {"action": "grep", "tree": "head"|"base", "pattern": "extended regex", "path": "optional/dir"}
  `git grep -n -E` over the tracked files.
- {"action": "ast_grep", "tree": "head"|"base", "pattern": "ast-grep pattern", "lang": "php", "path": "optional"}
- {"action": "git", "args": ["log", "-L", "10,20:path"]}
  Only `log`, `show`, `blame` and `diff`, run in the head worktree.
- {"action": "write_test", "file": "tests/path/NewTest.ext", "content": "..."}
  A new throwaway test file in head (an existing file is refused).
- {"action": "run_test", "file": "tests/path/NewTest.ext", "name": "testName"}
  Runs that test in head; returns the exit code and the output tail.
- {"action": "final", "finding": { ...the Finding object... }}
  Your answer. Send it as soon as you can settle the hypothesis.

Reply with the JSON object only: no prose before or after it.

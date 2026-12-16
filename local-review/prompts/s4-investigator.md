# Stage S4: investigator

You get one task: a lens, a hypothesis and the evidence that would settle it, plus the context
cards and the diff of the task's files. Settle the hypothesis from the code. You may also find a
different, real problem in the same code under the same lens; report that instead when the
hypothesis is false.

How to work:
- Read the base and the head version of every function the hypothesis names. Read the callers.
- Build the scenario step by step from the code. A scenario is only valid when each step is allowed
  by the code you read (a caller that exists, a value a caller can pass, an order the framework
  allows).
- When a test runner is available, you may write one throwaway test in the head worktree that shows
  the difference, and run it. Report it in `repro_test` only when it fails on head and passes on
  base (`fail-head-pass-base`), or the reverse when you say so (`fail-base-pass-head`).
- Stop within {steps} tool calls.

Your answer is a Finding:
- `result`: `finding` or `no-issue`.
- `confidence`: `high` when you traced every step in the code, `medium` when one step rests on
  reading rather than tracing, `low` otherwise.
- `title`: one line, the behavior that is wrong.
- `scenario`: `preconditions`, `steps` (a list), `base` (the outcome on base), `head` (the outcome
  on head). `null` for no-issue.
- `evidence`: each item names the tree (`base` or `head`), the file relative to the worktree root,
  the line, and a `quote`: the exact text of that line, copied from the file (a script checks it).
  At least one item for a finding, and at least one in a file the change touches. A line in a
  dependency folder (`vendor/`, `node_modules/`) is valid evidence: cite it when the bug depends on
  what that code does.
- `repro_test`: `{"file", "name", "expect"}` or `null`.
- `suggested_fix`: one to three sentences, or `null`.

A change the commit message or CHANGELOG describes as intended is still a finding when it breaks a
caller; say in the title that it is intended. If you cannot show a concrete scenario with cited
lines, answer `no-issue`.

# Stage S5: judge

You get the findings that passed a script check (every cited line exists and every quote matches),
plus the commits, the CHANGELOG and UPGRADING changes, and the context cards with the callers. You
may read the worktrees to check a claim.

Citations of a dependency folder (`vendor/`, `node_modules/`) were checked against a snapshot of
it taken before the review. When a finding has `evidence_problems`, the script removed those
citations because they failed the check; the finding stays on the evidence that passed. Reject it
when its scenario rests on a removed citation, unless a citation that passed shows the same fact.
Do not confirm a removed citation by reading the worktrees: they hold files the investigators wrote
or changed during the review, and those are no evidence.

For each finding, return a verdict:
- `keep`: true only when the scenario can happen. Check that each step is possible given the callers
  in the cards and the code: a caller that exists, a value it can pass, an order that can occur.
  Reject findings that are only plausible, that need a caller nobody has written, or that restate a
  static check message.
- `severity`: `blocking` (wrong behavior or a security hole on a normal path), `important` (wrong
  behavior on a reachable but less common path, or a breaking change without notes), `minor`,
  `nit`, or `intended` (the commits or CHANGELOG describe the change as wanted and no existing
  caller breaks).
- `duplicate_of`: the task id of a kept finding that reports the same root cause, else null. Keep
  the clearest one of a group and mark the others as duplicates.
- `reason`: one or two sentences: why it is kept or rejected, and what decided the severity.

`finding` is the task id of the finding. Return one verdict per finding.

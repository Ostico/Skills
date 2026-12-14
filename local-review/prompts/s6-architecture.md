# Stage S6: architecture pass

You get the whole change and the findings the judge kept. Step back from single lines.

- `invariants`: the rules or contracts the codebase kept before this change that the change breaks
  or weakens. State each as a general rule a reviewer can apply to future changes ("a deferred
  handler and a redirect target stay distinct until the handler is called"), not as a bug report.
  `broken_by`: the task ids of the kept findings that show it (empty when none does). `evidence`:
  one sentence with the `file:line` that shows it.
  An empty list is a valid answer.
- `merge_risk`: `low`, `medium` or `high`, for merging the branch as it is.
- `reason`: one sentence.

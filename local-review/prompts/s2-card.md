# Stage S2: context card

You get one unit of a change: the function (or region) that changed, as it was in base and as it
is in head, the diff hunks, and the places in head that mention the function by name.

Write a card that a reviewer reads instead of the code. Answer:

- `before`: what the code did in base, in two to five sentences.
- `now`: what it does in head, in two to five sentences. Name the behavior that changed, not the
  lines that moved.
- `affected`: which inputs, callers or call orders see a different result. One item each. Name the
  caller with `file:line` when the call sites show it.
- `unclear`: what you could not tell from this material (for example, a callee you did not see, or
  whether a caller can pass a given value). One item each. An empty list is fine.
- `citations`: every `file:line` you relied on, with the tree (`base` or `head`).

Keep the card short: about as long as the diff of the unit, never longer than the code.

Reply with one JSON object:
{"unit": "<unit id>", "before": "...", "now": "...", "affected": ["..."], "unclear": ["..."],
 "citations": [{"tree": "head", "file": "path/to/file", "line": 123}]}

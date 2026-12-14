# Lens: side-effects

For each error path in the changed code, list the effects that already happened before the error:
session or cookie writes, database writes, files, headers sent, output buffered or flushed, caches
and static state, registered handlers. Find a path where a later step fails (throws, returns early,
redirects) and one of those effects stays when it should not, or is lost when it should stay.
Compare with base: is the effect new, or is the failure new?

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

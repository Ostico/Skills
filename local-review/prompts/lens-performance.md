# Lens: performance

Find work the change adds per call on a hot path: allocations, closures, reflection, regex compiles,
I/O, repeated lookups that base cached. Estimate the cost per call and how often the path runs
(per request, per route, per item). Report it only when the added cost is per call on a path that
runs often, and say the estimate.

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

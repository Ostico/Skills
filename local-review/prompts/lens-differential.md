# Lens: differential

Find an input or a call sequence where base and head behave differently. Compare the two versions
of each changed function branch by branch: conditions, early returns, the order of calls, default
values, what is thrown and what is caught. For each difference, decide whether the commit messages,
the CHANGELOG or the tests say it is intended. An intended difference is a finding only when a
caller that exists still relies on the old behavior.

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

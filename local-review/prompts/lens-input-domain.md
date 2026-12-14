# Lens: input-domain

List the edge inputs that can reach the changed code: empty string, null, the string "0", zero,
negative numbers, huge values, unicode and multibyte text, arrays where a scalar is expected, loose
comparisons (`==`, truthiness) that treat different values alike. For each, follow it through the
changed lines in base and in head. Report one that leads to a wrong result, an error, or a
difference between base and head.

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

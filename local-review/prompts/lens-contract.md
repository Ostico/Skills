# Lens: contract

Did a public or protected signature, a return type, a thrown exception, a default value or a
documented behavior change? Read the docblocks and README text for the changed methods. Find a
caller (in the repository or a reasonable user of the public API) that breaks. Say whether it is a
breaking change for semantic versioning, and whether the CHANGELOG or UPGRADING notes cover it.

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

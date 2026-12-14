# Lens: security

On the changed paths, look for: injection (SQL, shell, template, header CRLF), authentication or
visibility bypass (a check that moved, was skipped, or now accepts more), unsafe deserialization,
path traversal, open redirects, secrets in output. Show the attacker-controlled input, the path it
takes through the cited lines, and what it gains. A finding needs an input a real caller can send.

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

# Lens: temporal

Ask when each decision is taken: at load, at registration, at first use, or at every use. A change
that moves a decision earlier judges a value before it is final (a function or class defined later,
a config set later, a handler registered later). A change that moves it later can see a value
changed in between. List the events that can happen between the check and the use, and find an
order of events that changes the result. This lens covers races and time-of-check to time-of-use
gaps. Trace the order through the real callers, not through the function alone.

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

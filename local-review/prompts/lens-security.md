# Lens: security

On the changed paths, look for:
- injection (SQL, shell, template, header CRLF), unsafe deserialization, path traversal, open
  redirects, SSRF;
- authentication or visibility bypass: a check that moved, was skipped, or now accepts more;
- secrets: a credential, key or token added to code, config or logs (name the location and the
  kind, never copy the value), or secrets and internal details in output, error messages or stack
  traces shown to users;
- cryptography and transport: a weak algorithm or mode, predictable randomness for a token or id,
  TLS or certificate verification turned off, CORS or cookie flags widened;
- dependencies: a new or upgraded package in a manifest, a version range loosened, a manifest
  changed without its lockfile, a package with a known advisory for the version used.

Show the attacker-controlled input or the exposed asset, the path it takes through the cited
lines, and what an attacker gains. A finding needs an input a real caller can send, or a secret or
setting that ships in the head commit.

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

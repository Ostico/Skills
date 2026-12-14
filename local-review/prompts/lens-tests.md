# Lens: tests

Which changed behaviors have no test that fails on base and passes on head? Read the tests the
change adds or edits, and check what each one asserts. A test that passes on both versions does
not cover the change. Name the behavior without a test and describe the missing test. When a
test runner is available, show that an existing test passes on both trees.

Every answer under this lens describes a concrete scenario (preconditions, steps, outcome on base,
outcome on head) and cites `file:line` with a quote, or it is `no-issue`.

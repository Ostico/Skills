# Runner profile: Python (pytest, unittest). Sourced by run_aider_tests.sh and run_green.sh; the
# patterns run over the added lines of tests.diff and the test output.
# shellcheck shell=bash disable=SC2034
LANG_LABEL='Python (pytest/unittest)'
# The extensions this profile is picked for (testnames.py profile).
LANG_EXT='py'
# Tests are counted by review_stats.py's splitter (functions and methods named test*, new in the
# model's version): a parametrize decorator over several lines would fool a line count.
TEST_RE=''
COUNT_TESTS=splitter
# Skipped, expected-to-fail or always-passing tests.
PLACEHOLDER_RE='pytest\.skip\(|pytest\.mark\.(skip|skipif|xfail)|unittest\.skip|skipTest\(|assert True\s*$|assert 1 == 1|assertTrue\(True\)'
# An error line in the fix command's output: ruff check --output-format concise (path:line:col:
# CODE message).
FIX_ERROR_RE='^[^ :]+\.pyi?:[0-9]+:[0-9]+: [A-Z]+[0-9]+ '
# A test file that does not parse, as pytest reports it. An ImportError at collection is not one:
# in RED a test may import a name the code does not have yet.
PARSE_RE='SyntaxError|IndentationError|TabError'
# Each --write file parsed with ast (no .pyc written): one line per file that does not parse.
lang_parse_check() {
  python3 -I -c '
import ast, sys
try:
    ast.parse(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])
except SyntaxError as e:
    print("%s:%s: %s: %s" % (sys.argv[1], e.lineno, type(e).__name__, e.msg))
' "$1"
}

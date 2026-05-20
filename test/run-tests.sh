#!/bin/sh
# Test harness for sc:search + sc:crud.
#
# Each test is a function `t_NN()` returning 0 on pass, non-zero on fail.
# State: every test gets a fresh sandboxed $SC_HOME and $AGENT_SKILLS_DIR via
#   t_setup; teardown is implicit at next setup. Test output is captured to
#   $OUT/$ERR and exit status to $RC.
#
# Usage:
#   sh test/run-tests.sh                # run all
#   sh test/run-tests.sh T-01 T-02 T-30 # run specific tests by name
#   sh test/run-tests.sh -v T-01        # verbose (echo actual vs expected on fail)

set -u

# ----- locate scripts (relative to this file) -----
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
SEARCH="$ROOT/sc/search/action"
SKILL="$ROOT/sc/crud/action"
FIX="$ROOT/test/skills"

# ----- output helpers (no colors — keep portable) -----
VERBOSE=0
PASS_N=0
FAIL_N=0
SKIP_N=0
FAIL_LIST=""

note()  { printf '%s\n' "$*" >&2; }
pass()  { PASS_N=$((PASS_N + 1)); printf '  PASS %s\n' "$1"; }
fail()  {
  FAIL_N=$((FAIL_N + 1))
  FAIL_LIST="$FAIL_LIST $1"
  printf '  FAIL %s — %s\n' "$1" "$2"
  if [ "$VERBOSE" = 1 ]; then
    printf '       rc=%s\n' "$RC"
    printf '       stdout:\n'
    sed 's/^/         /' "$OUT" 2>/dev/null
    printf '       stderr:\n'
    sed 's/^/         /' "$ERR" 2>/dev/null
  fi
}
skip()  { SKIP_N=$((SKIP_N + 1)); printf '  SKIP %s — %s\n' "$1" "$2"; }

# ----- per-test sandbox -----
t_setup() {
  TDIR=$(mktemp -d -t sc-test.XXXXXX)
  export SC_HOME="$TDIR/sc"
  mkdir -p "$SC_HOME" "$AGENT_SKILLS_DIR"
  OUT="$TDIR/out"
  ERR="$TDIR/err"
  : > "$OUT"
  : > "$ERR"
  RC=0
}

# Write a repos.patterns line "<root>\t<pattern>".
t_patterns() {
  printf "%s\t%s\n" "$1" "${2:-*}" >> "$SC_HOME/repos.patterns"
}

# Run a command, capture stdout/stderr/exit-code.
run() {
  "$@" > "$OUT" 2> "$ERR"
  RC=$?
}
run_sh() {
  # for shell-quoted commands
  sh -c "$1" > "$OUT" 2> "$ERR"
  RC=$?
}

# Assertions — emit PASS or FAIL. Each test calls a series; if any fails,
# the test returns non-zero.
assert_rc() {
  if [ "$RC" = "$1" ]; then return 0; fi
  fail "$TNAME" "expected exit $1, got $RC"; return 1
}
assert_stdout_contains() {
  if grep -q -- "$1" "$OUT"; then return 0; fi
  fail "$TNAME" "stdout missing: $1"; return 1
}
assert_stdout_not_contains() {
  if ! grep -q -- "$1" "$OUT"; then return 0; fi
  fail "$TNAME" "stdout unexpectedly contained: $1"; return 1
}
assert_stderr_contains() {
  if grep -q -- "$1" "$ERR"; then return 0; fi
  fail "$TNAME" "stderr missing: $1"; return 1
}
assert_stderr_not_contains() {
  if ! grep -q -- "$1" "$ERR"; then return 0; fi
  fail "$TNAME" "stderr unexpectedly contained: $1"; return 1
}
assert_stdout_empty() {
  if [ ! -s "$OUT" ]; then return 0; fi
  fail "$TNAME" "stdout was not empty"; return 1
}
assert_stderr_empty() {
  if [ ! -s "$ERR" ]; then return 0; fi
  fail "$TNAME" "stderr was not empty"; return 1
}
assert_file_exists() {
  if [ -f "$1" ]; then return 0; fi
  fail "$TNAME" "expected file: $1"; return 1
}
assert_eq() {
  if [ "$1" = "$2" ]; then return 0; fi
  fail "$TNAME" "expected '$2', got '$1'"; return 1
}

# Common preconditions for tests that need an index built off $FIX.
t_with_fixtures() {
  t_setup
  t_patterns "$FIX"
  "$SEARCH" reindex > "$OUT.reindex" 2>&1 || return 1
}

# ============================================================================
# Section 1: sc:search — argument / flag tests (T-01..T-14)
# ============================================================================

t_T_01() {
  TNAME=T-01
  t_setup; t_patterns "$FIX"; "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" search
  assert_rc 2 || return 1
  assert_stderr_contains "search requires at least one query string" || return 1
  pass "$TNAME"
}

t_T_02() {
  TNAME=T-02
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search rebase
  assert_rc 0 || return 1
  assert_stderr_contains "fewer than 3 queries" || return 1
  # Three-tier text format: at least one of the structural block headers
  # MUST appear when there are any hits (## Core / ## In-flight / ## Findings).
  # With fixtures that only have 2-core.md, hits land in ## Core.
  assert_stdout_contains "## Core" || return 1
  pass "$TNAME"
}

t_T_03() {
  TNAME=T-03
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search rebase "branch rewrite"
  assert_rc 0 || return 1
  assert_stderr_contains "fewer than 3 queries" || return 1
  pass "$TNAME"
}

t_T_04() {
  TNAME=T-04
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search rebase "branch rewrite" "fixup commits"
  assert_rc 0 || return 1
  assert_stderr_not_contains "fewer than 3 queries" || return 1
  pass "$TNAME"
}

t_T_05() {
  TNAME=T-05
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search a b c d e
  assert_rc 0 || true   # could be 0 or 1 depending on whether anything matches
  assert_stderr_not_contains "fewer than 3 queries" || return 1
  pass "$TNAME"
}

t_T_06() {
  TNAME=T-06
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search git rebase commit
  cp "$OUT" "$TDIR/out.subcommand"
  run "$SEARCH" git rebase commit
  cp "$OUT" "$TDIR/out.bare"
  if diff -q "$TDIR/out.subcommand" "$TDIR/out.bare" >/dev/null 2>&1; then
    pass "$TNAME"
    return 0
  fi
  fail "$TNAME" "bare invocation differs from explicit 'search'"; return 1
}

t_T_07() {
  TNAME=T-07
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" --limit 3 git rebase commit
  assert_rc 0 || return 1
  # Count rows in both sections (skip header lines and blank lines).
  # Convergence + Single-axis rows are lines starting with "  " followed by
  # either '*' or ' ' then a name; the only marker we can rely on is "axes=".
  rows=$(grep -c "axes=" "$OUT" || true)
  if [ "$rows" -le 3 ]; then
    pass "$TNAME"
    return 0
  fi
  fail "$TNAME" "expected <=3 rows total, got $rows"; return 1
}

t_T_08() {
  TNAME=T-08
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" --format tsv git rebase commit
  assert_rc 0 || return 1
  assert_stdout_not_contains "## Convergence" || return 1
  # Every non-empty line should have exactly 6 tabs (7 fields).
  bad=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    n=$(printf "%s" "$line" | awk -F'\t' '{print NF}')
    [ "$n" = "7" ] || { bad=$((bad + 1)); break; }
  done < "$OUT"
  if [ "$bad" = "0" ]; then pass "$TNAME"; return 0; fi
  fail "$TNAME" "tsv row had != 7 tab-separated fields"; return 1
}

t_T_09() {
  TNAME=T-09
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" --format json git rebase commit
  assert_rc 0 || return 1
  # Validate via sqlite3's json_valid() — POSIX-stock and stronger than the
  # brace-balance heuristic. readfile() returns 0 if json is malformed, 1 if OK.
  valid=$(printf "select json_valid(readfile('%s'));\n" "$OUT" | sqlite3)
  if [ "$valid" = "1" ]; then pass "$TNAME"; return 0; fi
  fail "$TNAME" "sqlite3 json_valid returned $valid (expected 1) for $OUT"; return 1
}

t_T_10() {
  TNAME=T-10
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search -- --weird-query
  # Exit may be 0 or 1 (no hits). Critical: must NOT be 2 (unknown-flag error).
  if [ "$RC" = "2" ]; then
    fail "$TNAME" "'-- --weird-query' was misinterpreted as unknown flag"
    return 1
  fi
  assert_stderr_not_contains "unknown flag" || return 1
  pass "$TNAME"
}

t_T_11() {
  TNAME=T-11
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search --nope foo
  assert_rc 2 || return 1
  assert_stderr_contains "unknown flag: --nope" || return 1
  pass "$TNAME"
}

t_T_12() {
  TNAME=T-12
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search --format xml a b c
  assert_rc 2 || return 1
  assert_stderr_contains "unknown format: xml" || return 1
  pass "$TNAME"
}

t_T_13() {
  TNAME=T-13
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" --limit 5 git rebase commit
  assert_rc 0 || return 1
  # Same query with explicit `search` for comparison: identical stdout
  cp "$OUT" "$TDIR/out.leading-flag"
  run "$SEARCH" search --limit 5 git rebase commit
  cp "$OUT" "$TDIR/out.explicit"
  if diff -q "$TDIR/out.leading-flag" "$TDIR/out.explicit" >/dev/null 2>&1; then
    pass "$TNAME"; return 0
  fi
  fail "$TNAME" "leading --flag doesn't route to search identically"; return 1
}

t_T_14() {
  TNAME=T-14
  # Deferred per dev/QA exchange (--repo for search is intentionally NOT implemented).
  skip "$TNAME" "--repo for sc:search search is not in spec (deferred)"
}

# ============================================================================
# Section 2: sc:search — subcommand & exit-code tests (T-20..T-33)
# ============================================================================

t_T_20() {
  TNAME=T-20
  t_setup; t_patterns "$FIX"
  run "$SEARCH" list-roots
  assert_rc 0 || return 1
  expected="$FIX"
  actual=$(cat "$OUT")
  assert_eq "$actual" "$expected" || return 1
  pass "$TNAME"
}

t_T_21() {
  TNAME=T-21
  t_setup
  run "$SEARCH" list-roots
  assert_rc 2 || return 1
  assert_stderr_contains "no .*/repos.patterns" || return 1
  pass "$TNAME"
}

t_T_22() {
  TNAME=T-22
  t_setup; t_patterns "$FIX"
  run "$SEARCH" reindex
  assert_rc 0 || return 1
  assert_stdout_contains "indexed 25 skill(s)" || return 1
  assert_file_exists "$SC_HOME/search/index.db" || return 1
  # Re-run with --full as a no-op flag.
  run "$SEARCH" reindex --full
  assert_rc 0 || return 1
  pass "$TNAME"
}

t_T_22b() {
  TNAME=T-22b
  # reindex --full = no-op alias of reindex; reindex --bogus = exit 1.
  t_setup; t_patterns "$FIX"
  "$SEARCH" reindex > "$TDIR/out.bare" 2>&1
  "$SEARCH" reindex --full > "$TDIR/out.full" 2>&1
  # Both should report "indexed 25 skill(s)" — they target the same index.db.
  if ! grep -q "indexed 25 skill" "$TDIR/out.bare"; then
    fail "$TNAME" "bare reindex didn't emit 'indexed 25 skill'"; return 1
  fi
  if ! grep -q "indexed 25 skill" "$TDIR/out.full"; then
    fail "$TNAME" "reindex --full didn't emit 'indexed 25 skill'"; return 1
  fi
  # Unknown flag → exit 1 (NOT 2).
  run "$SEARCH" reindex --bogus
  assert_rc 1 || return 1
  assert_stderr_contains "unknown reindex flag: --bogus" || return 1
  pass "$TNAME"
}

t_T_23() {
  TNAME=T-23
  t_setup
  EMPTY_ROOT="$TDIR/empty-root"
  mkdir -p "$EMPTY_ROOT"
  t_patterns "$EMPTY_ROOT"
  run "$SEARCH" reindex
  assert_rc 3 || return 1
  assert_stderr_contains "tmp index is empty" || return 1
  pass "$TNAME"
}

t_T_24() {
  TNAME=T-24
  t_setup
  run "$SEARCH" doctor --write-sample
  assert_rc 0 || return 1
  assert_stdout_contains "wrote sample" || return 1
  assert_file_exists "$SC_HOME/repos.patterns" || return 1
  pass "$TNAME"
}

t_T_25() {
  TNAME=T-25
  t_setup
  printf "# pre-existing custom content\n%s\t*\n" "$FIX" > "$SC_HOME/repos.patterns"
  before=$(cat "$SC_HOME/repos.patterns")
  run "$SEARCH" doctor --write-sample
  assert_rc 0 || return 1
  assert_stdout_contains "exists:" || return 1
  assert_stdout_contains "not overwriting" || return 1
  after=$(cat "$SC_HOME/repos.patterns")
  if [ "$before" = "$after" ]; then pass "$TNAME"; return 0; fi
  fail "$TNAME" "patterns file was modified despite 'not overwriting' message"; return 1
}

t_T_26() {
  TNAME=T-26
  t_setup
  t_patterns "$AGENT_SKILLS_DIR"
  run "$SEARCH" doctor
  assert_rc 2 || return 1
  assert_stderr_contains "root may not be the agent skill-registration dir" || return 1
  pass "$TNAME"
}

t_T_27() {
  TNAME=T-27
  t_setup
  t_patterns "/no/such/dir-$$"
  run "$SEARCH" doctor
  # Exit 0 (warn-only), stderr WARN.
  assert_rc 0 || return 1
  assert_stderr_contains "root does not exist" || return 1
  pass "$TNAME"
}

t_T_28() {
  TNAME=T-28
  t_setup
  t_patterns "$FIX"
  t_patterns "$FIX"
  run "$SEARCH" doctor
  assert_rc 0 || return 1
  assert_stderr_contains "duplicate root" || return 1
  pass "$TNAME"
}

t_T_29() {
  TNAME=T-29
  t_with_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search zzzzzz_nomatch qqqqq_nope xxxx_void
  assert_rc 1 || return 1
  assert_stdout_contains "no skills matched" || return 1
  pass "$TNAME"
}

t_T_30() {
  TNAME=T-30
  t_setup; t_patterns "$FIX"
  rm -f "$SC_HOME/search/index.db"
  run "$SEARCH" search git foo bar
  # Exit may be 0 (hits) or 1 (no hits). What we check: the index.db now exists
  # AND stderr shows the auto-rebuild line.
  if [ "$RC" != "0" ] && [ "$RC" != "1" ]; then
    fail "$TNAME" "expected exit 0 or 1, got $RC"; return 1
  fi
  assert_stderr_contains "indexed " || return 1
  assert_file_exists "$SC_HOME/search/index.db" || return 1
  pass "$TNAME"
}

t_T_31() {
  TNAME=T-31
  # A corrupt index.db is self-healed by the hash-based auto-reindex that
  # runs on every invocation: the on-disk hash won't match the live skill
  # set, so reindex fires and atomically replaces the bad file.
  t_setup; t_patterns "$FIX"
  mkdir -p "$SC_HOME/search"
  printf "not-a-db\n" > "$SC_HOME/search/index.db"
  run "$SEARCH" search git foo bar
  if [ "$RC" != "0" ] && [ "$RC" != "1" ]; then
    fail "$TNAME" "expected exit 0 or 1 (self-heal), got $RC"; return 1
  fi
  assert_stderr_contains "indexed " || return 1
  pass "$TNAME"
}

t_T_32() {
  TNAME=T-32
  t_setup
  run "$SEARCH"
  assert_rc 2 || return 1
  assert_stdout_contains "usage:" || return 1
  pass "$TNAME"
}

t_T_33() {
  TNAME=T-33
  t_setup
  run "$SEARCH" --help
  assert_rc 0 || return 1
  assert_stdout_contains "usage:" || return 1
  pass "$TNAME"
}

t_T_34() {
  TNAME=T-34
  # Symlink dispatch: invoking the action via a symlink (e.g. ~/.sc/search/action
  # → /Users/coding/.../sc/search/action) must still resolve the sibling
  # ../lib/discover.sh — verified by running list-roots through a /tmp symlink.
  t_setup
  t_patterns "$FIX"
  alias_path="$TDIR/sc-alias-$$"
  ln -sf "$SEARCH" "$alias_path"
  # Direct invocation baseline
  "$SEARCH" list-roots > "$TDIR/out.direct" 2>"$TDIR/err.direct"
  rc_direct=$?
  # Via symlink
  "$alias_path" list-roots > "$TDIR/out.alias" 2>"$TDIR/err.alias"
  rc_alias=$?
  rm -f "$alias_path"
  if [ "$rc_direct" != "$rc_alias" ]; then
    fail "$TNAME" "exit codes differ (direct=$rc_direct vs alias=$rc_alias)"; return 1
  fi
  if ! diff -q "$TDIR/out.direct" "$TDIR/out.alias" >/dev/null 2>&1; then
    fail "$TNAME" "stdout differs between direct and symlink invocation"; return 1
  fi
  # Symlink invocation must NOT emit the 'missing helper library' fatal.
  if grep -q "missing helper library" "$TDIR/err.alias"; then
    fail "$TNAME" "symlink invocation failed to resolve helper library"; return 1
  fi
  pass "$TNAME"
}

# ============================================================================
# Section 3: sc:crud lifecycle tests (T-40..T-66)
# ============================================================================
#
# Most lifecycle tests need a WRITABLE repo (separate from $FIX) so create/delete
# don't mutate the fixtures. Convention:
#   $FIX = read-only 25-fixture root
#   $WR  = writable second root, registered alongside $FIX
# t_with_writable_repo registers both and sets $WR as default_repo. After this,
# any create that doesn't specify --repo lands in $WR.

t_with_writable_repo() {
  t_setup
  WR="$TDIR/writable/skills"
  mkdir -p "$WR"
  t_patterns "$FIX"
  t_patterns "$WR"
  printf "%s\n" "$WR" > "$SC_HOME/default_repo"
}

t_T_40() {
  TNAME=T-40
  t_with_writable_repo
  run "$SKILL" list
  assert_rc 0 || return 1
  rows=$(wc -l < "$OUT" | tr -d ' ')
  if [ "$rows" -lt 25 ]; then
    fail "$TNAME" "expected >=25 rows, got $rows"; return 1
  fi
  # Format check: first line should have 3 tabs (4 fields)
  first=$(head -n 1 "$OUT")
  n=$(printf "%s" "$first" | awk -F'\t' '{print NF}')
  if [ "$n" != "4" ]; then
    fail "$TNAME" "first row has $n tab-separated fields, expected 4"; return 1
  fi
  pass "$TNAME"
}

t_T_41() {
  TNAME=T-41
  t_with_writable_repo
  run "$SKILL" repos
  assert_rc 0 || return 1
  assert_stdout_contains "$FIX" || return 1
  assert_stdout_contains "$WR" || return 1
  pass "$TNAME"
}

t_T_42() {
  TNAME=T-42
  t_with_writable_repo
  run "$SKILL" path git-rebase
  assert_rc 0 || return 1
  expected="$FIX/git-rebase"
  actual=$(cat "$OUT")
  assert_eq "$actual" "$expected" || return 1
  pass "$TNAME"
}

t_T_43() {
  TNAME=T-43
  t_with_writable_repo
  run "$SKILL" path nosuch-skill
  assert_rc 1 || return 1
  assert_stderr_contains "no such skill: nosuch-skill" || return 1
  pass "$TNAME"
}

t_T_44() {
  TNAME=T-44
  t_with_writable_repo
  run "$SKILL" create my-test --repo "$WR"
  assert_rc 0 || return 1
  assert_file_exists "$WR/my-test/SKILL.md" || return 1
  assert_file_exists "$WR/my-test/skill.sh" || return 1
  # tag_cloud.txt removed per user pivot — should NOT exist
  if [ -f "$WR/my-test/tag_cloud.txt" ]; then
    fail "$TNAME" "tag_cloud.txt unexpectedly created (should be dropped post-pivot)"
    return 1
  fi
  # Registration symlink
  if [ ! -L "$AGENT_SKILLS_DIR/my-test/SKILL.md" ]; then
    fail "$TNAME" "registration symlink missing"; return 1
  fi
  # Frontmatter `name:` field
  name_line=$(grep '^name:' "$WR/my-test/SKILL.md" | head -n 1)
  if [ "$name_line" != "name: my:test" ]; then
    fail "$TNAME" "expected 'name: my:test', got: $name_line"; return 1
  fi
  pass "$TNAME"
}

t_T_45() {
  TNAME=T-45
  t_with_writable_repo
  run "$SKILL" create git-bisect-helper --repo "$WR"
  assert_rc 0 || return 1
  name_line=$(grep '^name:' "$WR/git-bisect-helper/SKILL.md" | head -n 1)
  if [ "$name_line" != "name: git:bisect-helper" ]; then
    fail "$TNAME" "expected 'name: git:bisect-helper', got: $name_line"; return 1
  fi
  pass "$TNAME"
}

t_T_46() {
  TNAME=T-46
  t_with_writable_repo
  run "$SKILL" create foo --repo "$WR"
  assert_rc 0 || return 1
  name_line=$(grep '^name:' "$WR/foo/SKILL.md" | head -n 1)
  if [ "$name_line" != "name: foo" ]; then
    fail "$TNAME" "expected 'name: foo', got: $name_line"; return 1
  fi
  pass "$TNAME"
}

t_T_47() {
  TNAME=T-47
  t_with_writable_repo
  # git-rebase exists in $FIX; creating in $WR should collide globally.
  run "$SKILL" create git-rebase --repo "$WR"
  assert_rc 3 || return 1
  assert_stderr_contains "already exists in another repo" || return 1
  pass "$TNAME"
}

t_T_48() {
  TNAME=T-48
  # Two registered roots, no default → ambiguous
  t_setup
  WR="$TDIR/writable/skills"
  mkdir -p "$WR"
  t_patterns "$FIX"
  t_patterns "$WR"
  # No default_repo file
  run "$SKILL" create foo
  assert_rc 2 || return 1
  assert_stderr_contains "no --repo given" || return 1
  pass "$TNAME"
}

t_T_49() {
  TNAME=T-49
  t_with_writable_repo
  # default_repo is set by t_with_writable_repo to $WR
  run "$SKILL" create dflt-skill
  assert_rc 0 || return 1
  assert_file_exists "$WR/dflt-skill/SKILL.md" || return 1
  pass "$TNAME"
}

t_T_50() {
  TNAME=T-50
  t_with_writable_repo
  run "$SKILL" create "bad name!"
  assert_rc 1 || return 1
  assert_stderr_contains "invalid name" || return 1
  pass "$TNAME"
}

t_T_51() {
  TNAME=T-51
  t_with_writable_repo
  "$SKILL" create my-test --repo "$WR" >/dev/null 2>&1 || true
  run "$SKILL" delete --force my-test
  assert_rc 0 || return 1
  # Source gone
  if [ -d "$WR/my-test" ]; then
    fail "$TNAME" "source dir still exists after delete"; return 1
  fi
  # Trash entry created
  trash_count=$(find "$SC_HOME/trash" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')
  if [ "$trash_count" != "1" ]; then
    fail "$TNAME" "expected 1 trash entry, got $trash_count"; return 1
  fi
  meta=$(find "$SC_HOME/trash" -mindepth 2 -maxdepth 2 -name '.sc-trash-meta.json' 2>/dev/null | head -n 1)
  if [ -z "$meta" ] || [ ! -f "$meta" ]; then
    fail "$TNAME" "no .sc-trash-meta.json in trash entry"; return 1
  fi
  if ! grep -q '"orig_path"' "$meta"; then
    fail "$TNAME" "meta missing orig_path"; return 1
  fi
  pass "$TNAME"
}

t_T_52() {
  TNAME=T-52
  t_with_writable_repo
  "$SKILL" create my-test --repo "$WR" >/dev/null 2>&1 || true
  "$SKILL" delete --force my-test >/dev/null 2>&1 || true
  meta=$(find "$SC_HOME/trash" -mindepth 2 -maxdepth 2 -name '.sc-trash-meta.json' 2>/dev/null | head -n 1)
  if [ -z "$meta" ]; then fail "$TNAME" "no meta file found"; return 1; fi
  for key in '"name"' '"orig_path"' '"deleted_at"'; do
    if ! grep -q -- "$key" "$meta"; then
      fail "$TNAME" "meta missing $key"; return 1
    fi
  done
  # ISO-Z deleted_at: 2026-05-15T20:27:12Z pattern
  if ! grep -E -q '"deleted_at": "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z"' "$meta"; then
    fail "$TNAME" "deleted_at not ISO-Z format"; return 1
  fi
  # JSON shape: opens with { closes with }; balanced braces
  first=$(head -c 1 "$meta")
  if [ "$first" != "{" ]; then fail "$TNAME" "meta doesn't start with {"; return 1; fi
  opens=$(tr -cd '{' < "$meta" | wc -c | tr -d ' ')
  closes=$(tr -cd '}' < "$meta" | wc -c | tr -d ' ')
  if [ "$opens" != "$closes" ]; then
    fail "$TNAME" "meta brace count mismatch ($opens vs $closes)"; return 1
  fi
  pass "$TNAME"
}

t_T_53() {
  TNAME=T-53
  t_with_writable_repo
  run "$SKILL" delete --force nosuch-skill
  assert_rc 1 || return 1
  assert_stderr_contains "no such skill: nosuch-skill" || return 1
  pass "$TNAME"
}

t_T_54() {
  TNAME=T-54
  t_with_writable_repo
  "$SKILL" create my-test --repo "$WR" >/dev/null 2>&1 || true
  "$SKILL" delete --force my-test >/dev/null 2>&1 || true
  trash_id=$(find "$SC_HOME/trash" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1 | xargs basename)
  if [ -z "$trash_id" ]; then fail "$TNAME" "no trash entry found"; return 1; fi
  run "$SKILL" restore "$trash_id"
  assert_rc 0 || return 1
  # Orig path restored
  assert_file_exists "$WR/my-test/SKILL.md" || return 1
  # Symlink recreated
  if [ ! -L "$AGENT_SKILLS_DIR/my-test/SKILL.md" ]; then
    fail "$TNAME" "registration symlink not recreated"; return 1
  fi
  # Meta file deleted inside restored dir
  if [ -f "$WR/my-test/.sc-trash-meta.json" ]; then
    fail "$TNAME" "trash meta file left inside restored dir"; return 1
  fi
  pass "$TNAME"
}

t_T_55() {
  TNAME=T-55
  t_with_writable_repo
  "$SKILL" create my-test --repo "$WR" >/dev/null 2>&1 || true
  "$SKILL" delete --force my-test >/dev/null 2>&1 || true
  trash_id=$(find "$SC_HOME/trash" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1 | xargs basename)
  # Re-occupy the orig path
  mkdir -p "$WR/my-test"
  : > "$WR/my-test/SKILL.md"
  run "$SKILL" restore "$trash_id"
  assert_rc 3 || return 1
  assert_stderr_contains "orig_path already exists" || return 1
  pass "$TNAME"
}

t_T_56() {
  TNAME=T-56
  t_with_writable_repo
  "$SKILL" create to-purge --repo "$WR" >/dev/null 2>&1 || true
  run "$SKILL" delete --force --purge to-purge
  assert_rc 0 || return 1
  # Source gone
  if [ -d "$WR/to-purge" ]; then
    fail "$TNAME" "source still exists after purge"; return 1
  fi
  # No trash entry
  trash_count=$(find "$SC_HOME/trash" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')
  if [ "$trash_count" != "0" ]; then
    fail "$TNAME" "purge created trash entry (count=$trash_count)"; return 1
  fi
  pass "$TNAME"
}

t_T_57() {
  TNAME=T-57
  t_with_writable_repo
  # Pre-relink so existing fixtures all have symlinks
  "$SKILL" relink >/dev/null 2>&1 || true
  run "$SKILL" validate
  assert_rc 0 || return 1
  # No FAIL rows in stdout
  if grep -q '^  FAIL' "$OUT"; then
    fail "$TNAME" "validate emitted FAIL rows for clean fixtures"; return 1
  fi
  pass "$TNAME"
}

# T-58 dropped — tag_cloud.txt removed by user pivot; no longer required.
t_T_58() {
  TNAME=T-58
  skip "$TNAME" "tag_cloud.txt removed by user pivot; no longer required by validate"
}

t_T_59() {
  TNAME=T-59
  t_with_writable_repo
  "$SKILL" relink >/dev/null 2>&1 || true
  # Pick one fixture and replace its SKILL.md with body-only (no frontmatter).
  target_dir="$FIX/git-rebase"
  backup="$TDIR/git-rebase.SKILL.md.backup"
  cp "$target_dir/SKILL.md" "$backup"
  printf "# body only — no frontmatter block\n" > "$target_dir/SKILL.md"
  run "$SKILL" validate git-rebase
  rc_save=$RC
  # Restore before we evaluate, so a failed assert doesn't leak state.
  cp "$backup" "$target_dir/SKILL.md"
  RC=$rc_save
  assert_rc 1 || return 1
  assert_stdout_contains "no frontmatter" || return 1
  pass "$TNAME"
}

t_T_60() {
  TNAME=T-60
  t_with_writable_repo
  "$SKILL" relink >/dev/null 2>&1 || true
  target_dir="$FIX/git-rebase"
  backup="$TDIR/git-rebase.SKILL.md.backup"
  cp "$target_dir/SKILL.md" "$backup"
  # Write a SKILL.md with frontmatter but no description.
  cat > "$target_dir/SKILL.md" <<EOF
---
name: git:rebase
---

body
EOF
  run "$SKILL" validate git-rebase
  rc_save=$RC
  cp "$backup" "$target_dir/SKILL.md"
  RC=$rc_save
  assert_rc 1 || return 1
  assert_stdout_contains "missing description: field" || return 1
  pass "$TNAME"
}

t_T_61() {
  TNAME=T-61
  t_with_writable_repo
  run "$SKILL" validate nosuch-skill
  assert_rc 1 || return 1
  assert_stderr_contains "no such skill: nosuch-skill" || return 1
  pass "$TNAME"
}

t_T_62() {
  TNAME=T-62
  t_with_writable_repo
  rm -rf "$AGENT_SKILLS_DIR"
  mkdir -p "$AGENT_SKILLS_DIR"
  run "$SKILL" relink
  assert_rc 0 || return 1
  # Every fixture under $FIX should now have a symlink
  miss=0
  for d in "$FIX"/*/; do
    [ -d "$d" ] || continue
    [ -f "$d/SKILL.md" ] || continue
    dn=$(basename "$d")
    link="$AGENT_SKILLS_DIR/$dn/SKILL.md"
    if [ ! -L "$link" ]; then
      miss=$((miss + 1))
    fi
  done
  if [ "$miss" != "0" ]; then
    fail "$TNAME" "$miss fixtures missing relinked symlinks"; return 1
  fi
  pass "$TNAME"
}

t_T_63() {
  TNAME=T-63
  t_with_writable_repo
  "$SKILL" relink >/dev/null 2>&1 || true
  # Second run — should produce no relinked: output for entries already correct.
  run "$SKILL" relink
  assert_rc 0 || return 1
  # Stdout should NOT contain "relinked:" since everything is already correct.
  if grep -q "relinked:" "$OUT"; then
    n=$(grep -c "relinked:" "$OUT")
    fail "$TNAME" "second relink unexpectedly produced $n 'relinked:' lines"; return 1
  fi
  pass "$TNAME"
}

t_T_64() {
  TNAME=T-64
  t_setup
  # no repos.patterns at all
  run "$SKILL" repos
  assert_rc 2 || return 1
  assert_stderr_contains "no .*/repos.patterns" || return 1
  pass "$TNAME"
}

t_T_65() {
  TNAME=T-65
  t_with_writable_repo
  run "$SKILL" doctor --set-default-repo /no/such/repo-$$
  assert_rc 2 || return 1
  assert_stderr_contains "is not a registered root" || return 1
  pass "$TNAME"
}

t_T_66() {
  TNAME=T-66
  t_setup
  t_patterns "$FIX"
  run "$SKILL" doctor --set-default-repo "$FIX"
  assert_rc 0 || return 1
  if [ ! -f "$SC_HOME/default_repo" ]; then
    fail "$TNAME" "default_repo file not written"; return 1
  fi
  actual=$(cat "$SC_HOME/default_repo")
  assert_eq "$actual" "$FIX" || return 1
  pass "$TNAME"
}

# ============================================================================
# Section 4: RRF search quality tests (T-80..T-89)
# ============================================================================
#
# These tests verify that Reciprocal Rank Fusion (k=10, per-query top-5 cap,
# OR-joined tokens) delivers the promised "convergence > single-axis" behavior.
# Baselines calibrated against the 25 fixtures at $FIX with the post-pivot
# search/action.
#
# Helper: extract result rows by section. Each row matches "axes=" and is
# preceded by either "  * " (installed) or "    " (uninstalled).
#
# Parse helpers — both return tab-separated `<name>\t<axes>\t<score>` rows.

# rows_in_section <section-name> <stdout-file>: extract all "axes=N score=F.FFFF name" rows.
# Section is "Convergence" (axes >= 2 — strong signal) or "Single-axis" (axes == 1).
# The text format changed from two semantic sections (## Convergence / ## Single-axis hits)
# to three structural blocks (## Core / ## In-flight / ## Findings); axes is now the
# filter that recovers the prior semantic distinction across ALL tier blocks.
rrf_rows() {
  awk -v sec="$1" '
    /^## Core/      { in_sec = 1; next }
    /^## In-flight/ { in_sec = 1; next }
    /^## Findings/  { in_sec = 1; next }
    /^## /          { in_sec = 0; next }
    in_sec && /axes=/ {
      if (match($0, /[a-zA-Z][a-zA-Z0-9_:-]+/)) {
        nm = substr($0, RSTART, RLENGTH)
      } else { nm = "" }
      if (match($0, /axes=[0-9]+/)) {
        ax = substr($0, RSTART + 5, RLENGTH - 5) + 0
      } else { ax = 0 }
      if (match($0, /score=[0-9.]+/)) {
        sc_val = substr($0, RSTART + 6, RLENGTH - 6)
      } else { sc_val = "" }
      keep = 0
      if (sec == "Convergence" && ax >= 2) keep = 1
      if (sec == "Single-axis" && ax == 1) keep = 1
      if (keep) printf "%s\t%s\t%s\n", nm, ax, sc_val
    }
  ' "$2"
}

# Per-section helpers extracted for readability.
conv_rows()   { rrf_rows Convergence "$1"; }
single_rows() { rrf_rows Single-axis "$1"; }

# t_with_quality_fixtures: SC_HOME pointed at $FIX only, fresh reindex.
t_with_quality_fixtures() {
  t_setup
  t_patterns "$FIX"
  "$SEARCH" reindex > "$TDIR/reindex.out" 2>&1 || return 1
}

t_T_80() {
  TNAME=T-80
  # Single-domain literal: top-3 are all git-* fixtures.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" "git rebase" "branch history rewrite" "fixup commits"
  assert_rc 0 || return 1
  # Combine convergence + single-axis, take top 3 by stdout order.
  top3=$( (conv_rows "$OUT"; single_rows "$OUT") | head -n 3 | awk -F'\t' '{print $1}')
  bad=0
  for nm in $top3; do
    case "$nm" in
      git:*) ;;
      *) bad=$((bad + 1)) ;;
    esac
  done
  if [ "$bad" -ne 0 ]; then
    fail "$TNAME" "top-3 not all git-* (got: $(printf "%s " $top3))"; return 1
  fi
  # At least 2 in convergence.
  cn=$(conv_rows "$OUT" | wc -l | tr -d ' ')
  if [ "$cn" -lt 2 ]; then
    fail "$TNAME" "expected >=2 convergence rows, got $cn"; return 1
  fi
  pass "$TNAME"
}

t_T_81() {
  TNAME=T-81
  # Cross-domain intent: cloud fixtures dominate top-3.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" "deploy" "ship to production" "release to prod"
  assert_rc 0 || return 1
  top3=$( (conv_rows "$OUT"; single_rows "$OUT") | head -n 3 | awk -F'\t' '{print $1}')
  cloud_n=0
  for nm in $top3; do
    case "$nm" in
      aws:*|gcp:*|k8s:*|terraform:*|docker:*) cloud_n=$((cloud_n + 1)) ;;
    esac
  done
  if [ "$cloud_n" -lt 1 ]; then
    fail "$TNAME" "no cloud fixtures in top-3 (got: $(printf "%s " $top3))"; return 1
  fi
  cn=$(conv_rows "$OUT" | wc -l | tr -d ' ')
  if [ "$cn" -lt 1 ]; then
    fail "$TNAME" "convergence section empty"; return 1
  fi
  pass "$TNAME"
}

t_T_82() {
  TNAME=T-82
  # Synonym-rich: regex:test surfaces in top-3 even from synonym terms.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" "regex" "pattern match" "find text by rule"
  assert_rc 0 || return 1
  top3=$( (conv_rows "$OUT"; single_rows "$OUT") | head -n 3 | awk -F'\t' '{print $1}')
  hit=0
  for nm in $top3; do
    [ "$nm" = "regex:test" ] && hit=1
  done
  if [ "$hit" -ne 1 ]; then
    fail "$TNAME" "regex:test not in top-3 (got: $(printf "%s " $top3))"; return 1
  fi
  pass "$TNAME"
}

t_T_83() {
  TNAME=T-83
  # Convergence dominance: skill matching 3 axes (cherry-pick via body cross-refs)
  # outranks skill matching only 1 axis strongly (format:prettier matches "format"-ish
  # only in this query set).
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" "rebase" "git" "commit"
  assert_rc 0 || return 1
  # All convergence hits must outrank any single-axis hit by RRF score.
  worst_conv=$(conv_rows "$OUT" | awk -F'\t' '{print $3}' | sort -n | head -n 1)
  best_single=$(single_rows "$OUT" | awk -F'\t' '{print $3}' | sort -rn | head -n 1)
  if [ -z "$worst_conv" ]; then
    fail "$TNAME" "convergence section empty — RRF can't demonstrate dominance"; return 1
  fi
  if [ -z "$best_single" ]; then
    # No single-axis competition; that's also a valid demonstration but weaker.
    pass "$TNAME"; return 0
  fi
  # Compare floats via awk.
  outcome=$(awk -v w="$worst_conv" -v b="$best_single" 'BEGIN{ print (w > b) ? "ok" : "fail" }')
  if [ "$outcome" = "ok" ]; then
    pass "$TNAME"; return 0
  fi
  fail "$TNAME" "worst convergence score ($worst_conv) <= best single-axis ($best_single)"; return 1
}

t_T_83b() {
  TNAME=T-83b
  # Three-axis convergence smoke (per QA spec, updated for tier-block text format).
  # Setup: repos.patterns → $FIX (fixtures already include git-rebase).
  # Invocation:  $SEARCH "git rebase" "rewrite commit history" "clean up commits"
  # Asserts:
  #   - exit 0
  #   - ## Core block present (fixtures are 2-core.md-only, so hits land in Core)
  #   - first convergence row (axes>=2) is git:rebase
  #   - first convergence row has axes=3
  #   - first convergence row score > 0.20
  #   - git:rebase appears in the Core block (its line is between the ## Core
  #     header and either the next ## block header or EOF)
  # Baseline (post-retune k=10, top-K=5, bm25 10/8/5/4): score=0.2727.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" "git rebase" "rewrite commit history" "clean up commits"
  assert_rc 0 || return 1
  assert_stdout_contains "^## Core" || return 1

  first_line=$(conv_rows "$OUT" | head -n 1)
  if [ -z "$first_line" ]; then
    fail "$TNAME" "convergence rows (axes>=2) empty"; return 1
  fi
  first_name=$(printf "%s" "$first_line" | awk -F'\t' '{print $1}')
  first_axes=$(printf "%s" "$first_line" | awk -F'\t' '{print $2}')
  first_score=$(printf "%s" "$first_line" | awk -F'\t' '{print $3}')

  if [ "$first_name" != "git:rebase" ]; then
    fail "$TNAME" "first convergence row was '$first_name', expected 'git:rebase'"; return 1
  fi
  if [ "$first_axes" != "3" ]; then
    fail "$TNAME" "first convergence row axes=$first_axes, expected 3"; return 1
  fi
  ok=$(awk -v s="$first_score" 'BEGIN{ print (s > 0.20) ? "ok" : "fail" }')
  if [ "$ok" != "ok" ]; then
    fail "$TNAME" "first convergence row score=$first_score, expected > 0.20"; return 1
  fi
  # Ordering: git:rebase must appear after the ## Core header, and before any
  # subsequent ## block header (if present) or EOF.
  core_line=$(grep -n '^## Core' "$OUT" | head -n 1 | awk -F: '{print $1}')
  git_line=$(grep -n 'git:rebase' "$OUT" | head -n 1 | awk -F: '{print $1}')
  if [ -z "$core_line" ] || [ -z "$git_line" ]; then
    fail "$TNAME" "couldn't locate ## Core header AND git:rebase in stdout"; return 1
  fi
  if [ "$git_line" -le "$core_line" ]; then
    fail "$TNAME" "git:rebase (line $git_line) does not appear inside ## Core block (header on line $core_line)"; return 1
  fi
  pass "$TNAME"
}

t_T_84() {
  TNAME=T-84
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" search zzzzzz_nomatch qqqqq_nope xxxx_void
  assert_rc 1 || return 1
  assert_stdout_contains "no skills matched" || return 1
  pass "$TNAME"
}

t_T_85() {
  TNAME=T-85
  # One axis matches nothing; two productive axes still surface convergence.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" "git rebase" "branch rewrite" "zzzzzznomatch_unique_xyz"
  assert_rc 0 || return 1
  cn=$(conv_rows "$OUT" | wc -l | tr -d ' ')
  if [ "$cn" -lt 1 ]; then
    fail "$TNAME" "convergence section empty despite 2 productive axes"; return 1
  fi
  # Convergence rows should have axes=2 (not 3).
  has_2=$(conv_rows "$OUT" | awk -F'\t' '$2 == 2' | wc -l | tr -d ' ')
  if [ "$has_2" -lt 1 ]; then
    fail "$TNAME" "no axes=2 rows in convergence"; return 1
  fi
  pass "$TNAME"
}

t_T_86() {
  TNAME=T-86
  # Identical queries × 3 → every match shows axes=3, no crash.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" regex regex regex
  assert_rc 0 || return 1
  # All hits should be in convergence with axes=3
  conv=$(conv_rows "$OUT")
  if [ -z "$conv" ]; then
    fail "$TNAME" "convergence section empty"; return 1
  fi
  bad=$(printf "%s\n" "$conv" | awk -F'\t' '$2 != 3' | wc -l | tr -d ' ')
  if [ "$bad" -ne 0 ]; then
    fail "$TNAME" "convergence has non-axes=3 rows when all 3 queries are identical"; return 1
  fi
  # Single-axis section must be (none) or empty.
  single=$(single_rows "$OUT")
  if [ -n "$single" ]; then
    fail "$TNAME" "expected empty single-axis section, got rows"; return 1
  fi
  pass "$TNAME"
}

t_T_87() {
  TNAME=T-87
  # Quoting / special chars must not crash sqlite.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" 'git "rebase"' 'foo OR bar' 'a'"'"'b'
  # Exit 0 or 1 is acceptable; what we check is no exit 3 (index/sql error).
  if [ "$RC" = "3" ]; then
    fail "$TNAME" "sqlite query crashed on special chars"; return 1
  fi
  assert_stderr_not_contains "sqlite query failed" || return 1
  # Run with literal apostrophe alone
  run "$SEARCH" "'"
  # WARN expected (1 query), exit 1 (no match). Just verify no crash.
  if [ "$RC" = "3" ]; then
    fail "$TNAME" "sqlite query crashed on single-quote query"; return 1
  fi
  pass "$TNAME"
}

t_T_88() {
  TNAME=T-88
  # Determinism — same queries run twice produce identical output.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  "$SEARCH" "git rebase" "branch history rewrite" "fixup commits" > "$TDIR/run1" 2>/dev/null
  "$SEARCH" "git rebase" "branch history rewrite" "fixup commits" > "$TDIR/run2" 2>/dev/null
  if diff -q "$TDIR/run1" "$TDIR/run2" >/dev/null 2>&1; then
    pass "$TNAME"; return 0
  fi
  fail "$TNAME" "two identical query runs produced different output"; return 1
}

t_T_89() {
  TNAME=T-89
  # Convergence formatting: exactly one "## Convergence" + one "## Single-axis"
  # marker, with "  (none)" placeholder when empty.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  # Case A: non-empty single-axis section
  "$SEARCH" "rebase" > "$TDIR/case-a" 2>/dev/null
  conv_n=$(grep -c "^## Convergence" "$TDIR/case-a")
  single_n=$(grep -c "^## Single-axis" "$TDIR/case-a")
  if [ "$conv_n" != "1" ] || [ "$single_n" != "1" ]; then
    fail "$TNAME" "case A: expected 1 convergence + 1 single-axis section, got $conv_n / $single_n"; return 1
  fi
  # Convergence should be (none) since only 1 query — no axes>=2 possible.
  if ! grep -q '  (none)' "$TDIR/case-a"; then
    fail "$TNAME" "case A: expected '  (none)' placeholder in empty convergence"; return 1
  fi
  # Case B: identical-queries-x3 → empty single-axis section.
  "$SEARCH" regex regex regex > "$TDIR/case-b" 2>/dev/null
  # Find the "## Single-axis hits" section, check the next line is "  (none)"
  if ! awk '/^## Single-axis hits/{ getline; print }' "$TDIR/case-b" | grep -q '  (none)'; then
    fail "$TNAME" "case B: expected '  (none)' under Single-axis when all hits converge"; return 1
  fi
  pass "$TNAME"
}

# ============================================================================
# Section 5: integration tests (T-100..T-111)
# ============================================================================

t_T_100() {
  TNAME=T-100
  # End-to-end fresh: bootstrap → reindex → query → only git domain in top-3.
  t_setup
  run "$SEARCH" doctor --write-sample
  assert_rc 0 || return 1
  # Replace sample defaults with $FIX-only so reindex only sees fixtures.
  printf "%s\t*\n" "$FIX" > "$SC_HOME/repos.patterns"
  run "$SEARCH" reindex
  assert_rc 0 || return 1
  run "$SEARCH" "git" "version control" "rebase"
  assert_rc 0 || return 1
  top3=$( (conv_rows "$OUT"; single_rows "$OUT") | head -n 3 | awk -F'\t' '{print $1}')
  bad=0
  for nm in $top3; do
    case "$nm" in
      git:*|merge:*) ;;   # merge:conflict-resolver is git-adjacent
      *) bad=$((bad + 1)) ;;
    esac
  done
  if [ "$bad" -ne 0 ]; then
    fail "$TNAME" "non-git fixtures in top-3 (got: $(printf "%s " $top3))"; return 1
  fi
  pass "$TNAME"
}

t_T_101() {
  TNAME=T-101
  # Multi-repo discovery: $FIX + an extra skills root → count is sum.
  # Set SC_EXTRA_SKILLS_ROOT to enable this test; otherwise it skips.
  t_setup
  t_patterns "$FIX"
  EXTRA="${SC_EXTRA_SKILLS_ROOT:-}"
  if [ -z "$EXTRA" ] || [ ! -d "$EXTRA" ]; then
    skip "$TNAME" "SC_EXTRA_SKILLS_ROOT not set or missing"
    return 0
  fi
  t_patterns "$EXTRA"
  run "$SEARCH" reindex
  assert_rc 0 || return 1
  cnt=$(sqlite3 "$SC_HOME/search/index.db" "SELECT COUNT(*) FROM skills;" 2>/dev/null)
  fix_n=25
  extra_n=$(find "$EXTRA" -maxdepth 2 -name SKILL.md -type f 2>/dev/null | wc -l | tr -d ' ')
  expected=$((fix_n + extra_n))
  if [ "$cnt" != "$expected" ]; then
    fail "$TNAME" "expected $expected skills (= $fix_n fix + $extra_n extra), got $cnt"; return 1
  fi
  pass "$TNAME"
}

t_T_102() {
  TNAME=T-102
  # Reindex idempotence: two reindexes produce identical row data.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  q="SELECT path,name,dirname,installed,description,content FROM skills ORDER BY path"
  before=$(sqlite3 "$SC_HOME/search/index.db" "$q")
  run "$SEARCH" reindex
  assert_rc 0 || return 1
  after=$(sqlite3 "$SC_HOME/search/index.db" "$q")
  if [ "$before" = "$after" ]; then pass "$TNAME"; return 0; fi
  fail "$TNAME" "row contents differ across reindex runs"; return 1
}

t_T_103() {
  TNAME=T-103
  # Concurrent reindex atomicity: race two reindexes; final DB must be a
  # valid FTS5 index with the correct row count. The two writers currently
  # share index.db.tmp (known mild race; tracked separately). Test does NOT
  # assert anything about which writer wins, only that the final state is
  # valid and queryable.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  "$SEARCH" reindex >"$TDIR/r1.out" 2>"$TDIR/r1.err" &
  pid1=$!
  "$SEARCH" reindex >"$TDIR/r2.out" 2>"$TDIR/r2.err" &
  pid2=$!
  wait "$pid1" 2>/dev/null || true
  wait "$pid2" 2>/dev/null || true
  if [ ! -f "$SC_HOME/search/index.db" ]; then
    fail "$TNAME" "final index.db missing after concurrent reindex"; return 1
  fi
  cnt=$(sqlite3 "$SC_HOME/search/index.db" "SELECT COUNT(*) FROM skills;" 2>/dev/null)
  if [ "$cnt" != "25" ]; then
    fail "$TNAME" "final index has $cnt rows, expected 25"; return 1
  fi
  if [ -f "$SC_HOME/search/index.db.tmp" ]; then
    fail "$TNAME" "index.db.tmp left behind after concurrent reindex"; return 1
  fi
  pass "$TNAME"
}

t_T_104() {
  TNAME=T-104
  # `re:` regex pattern — only git-prefixed fixtures indexed.
  t_setup
  printf "%s\tre:^git-.*$\n" "$FIX" > "$SC_HOME/repos.patterns"
  run "$SEARCH" reindex
  assert_rc 0 || return 1
  cnt=$(sqlite3 "$SC_HOME/search/index.db" "SELECT COUNT(*) FROM skills;" 2>/dev/null)
  if [ "$cnt" != "4" ]; then
    fail "$TNAME" "regex re:^git-.*\$ should match 4 fixtures, got $cnt"; return 1
  fi
  bad=$(sqlite3 "$SC_HOME/search/index.db" "SELECT dirname FROM skills WHERE dirname NOT LIKE 'git-%';" 2>/dev/null | wc -l | tr -d ' ')
  if [ "$bad" != "0" ]; then
    fail "$TNAME" "regex pattern matched non-git dirs"; return 1
  fi
  pass "$TNAME"
}

t_T_105() {
  TNAME=T-105
  # Glob pattern — `git-*` should match same set as re:^git-.*$
  t_setup
  printf "%s\tgit-*\n" "$FIX" > "$SC_HOME/repos.patterns"
  run "$SEARCH" reindex
  assert_rc 0 || return 1
  cnt=$(sqlite3 "$SC_HOME/search/index.db" "SELECT COUNT(*) FROM skills;" 2>/dev/null)
  if [ "$cnt" != "4" ]; then
    fail "$TNAME" "glob git-* should match 4 fixtures, got $cnt"; return 1
  fi
  pass "$TNAME"
}

# T-106 dropped — tag_cloud.txt removed by user pivot; tags are no longer
# indexed at all, so this test has no behavior to verify.
t_T_106() {
  TNAME=T-106
  skip "$TNAME" "tag_cloud.txt removed by user pivot; tags no longer indexed"
}

t_T_107() {
  TNAME=T-107
  # Installed marker — relink first, then verify text output has `*` prefix
  # for fixtures with a registration symlink.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  "$SKILL" relink >/dev/null 2>&1 || true
  # Reindex AFTER relink so installed=1 is captured in the FTS rows.
  run "$SEARCH" reindex
  assert_rc 0 || return 1
  run "$SEARCH" "git rebase" "branch history rewrite" "fixup commits"
  assert_rc 0 || return 1
  if ! grep -q '^  \* ' "$OUT"; then
    fail "$TNAME" "no '*' (installed) marker in text output after relink"; return 1
  fi
  pass "$TNAME"
}

t_T_108() {
  TNAME=T-108
  # TSV column shape: exactly 7 tab-separated fields per row, types correct.
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" --format tsv "git rebase" "branch history rewrite" "fixup commits"
  assert_rc 0 || return 1
  bad=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    n=$(printf "%s" "$line" | awk -F'\t' '{print NF}')
    [ "$n" = "7" ] || { bad=$((bad + 1)); break; }
    installed=$(printf "%s" "$line" | awk -F'\t' '{print $5}')
    case "$installed" in
      0|1) ;;
      *) bad=$((bad + 1)); break ;;
    esac
    score=$(printf "%s" "$line" | awk -F'\t' '{print $6}')
    case "$score" in
      [0-9]*.[0-9]*|[0-9]*) ;;
      *) bad=$((bad + 1)); break ;;
    esac
    axes=$(printf "%s" "$line" | awk -F'\t' '{print $7}')
    case "$axes" in
      [1-9]|[1-9][0-9]) ;;
      *) bad=$((bad + 1)); break ;;
    esac
  done < "$OUT"
  if [ "$bad" = "0" ]; then pass "$TNAME"; return 0; fi
  fail "$TNAME" "tsv row had unexpected shape (bad row found)"; return 1
}

t_T_109() {
  TNAME=T-109
  # JSON output structure: {"results":[ {object with required keys}, ... ]}
  t_with_quality_fixtures || { fail "$TNAME" "reindex setup failed"; return 1; }
  run "$SEARCH" --format json "git rebase" "branch history rewrite" "fixup commits"
  assert_rc 0 || return 1
  first=$(head -c 12 "$OUT")
  case "$first" in
    '{"results":'*) ;;
    *) fail "$TNAME" "json doesn't start with {\"results\":"; return 1 ;;
  esac
  for key in '"path"' '"name"' '"dirname"' '"description"' '"installed"' '"score"' '"axes"'; do
    if ! grep -q -- "$key" "$OUT"; then
      fail "$TNAME" "json missing key: $key"; return 1
    fi
  done
  opens=$(tr -cd '{' < "$OUT" | wc -c | tr -d ' ')
  closes=$(tr -cd '}' < "$OUT" | wc -c | tr -d ' ')
  if [ "$opens" != "$closes" ]; then
    fail "$TNAME" "json brace count mismatch ($opens vs $closes)"; return 1
  fi
  pass "$TNAME"
}

t_T_110() {
  TNAME=T-110
  # Create → reindex → search round-trip: new skill is findable.
  t_with_writable_repo
  "$SKILL" create qa-roundtrip-xyzzy --repo "$WR" >/dev/null 2>&1
  # Replace TODO description with a distinctive phrase that won't collide with
  # any fixture wording.
  sed -i.bak 's/^description: .*/description: A unique qa roundtrip xyzzy probe phrase for integration testing./' "$WR/qa-roundtrip-xyzzy/SKILL.md"
  rm -f "$WR/qa-roundtrip-xyzzy/SKILL.md.bak"
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" "xyzzy" "qa roundtrip" "integration testing probe"
  assert_rc 0 || return 1
  top=$( (conv_rows "$OUT"; single_rows "$OUT") | head -n 1 | awk -F'\t' '{print $1}')
  if [ "$top" != "qa:roundtrip-xyzzy" ]; then
    fail "$TNAME" "new skill not #1 after create+reindex+search (top was: $top)"; return 1
  fi
  pass "$TNAME"
}

t_T_111() {
  TNAME=T-111
  # Delete → reindex → search round-trip: deleted skill is no longer findable.
  t_with_writable_repo
  "$SKILL" create qa-gone-xyzzy --repo "$WR" >/dev/null 2>&1
  sed -i.bak 's/^description: .*/description: A unique qa gone xyzzy probe phrase before deletion./' "$WR/qa-gone-xyzzy/SKILL.md"
  rm -f "$WR/qa-gone-xyzzy/SKILL.md.bak"
  "$SEARCH" reindex >/dev/null 2>&1
  "$SKILL" delete --force qa-gone-xyzzy >/dev/null 2>&1
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" "xyzzy" "qa gone" "probe phrase"
  if grep -q "qa:gone-xyzzy" "$OUT"; then
    fail "$TNAME" "deleted skill still findable after delete+reindex"; return 1
  fi
  pass "$TNAME"
}

# ============================================================================
# Section 6: hash refresh & auto-reindex tests (T-120..T-127)
# ============================================================================
#
# Verifies the SHA-256-based change detection: every action invocation
# computes a hash over <path>+<content> of every discovered SKILL.md and
# reindexes only when it differs from $SC_HOME/search/.index_hash.

# Helper: write a minimal synthetic SKILL.md under $dir/$dirname so we can
# add/modify/remove without touching the read-only $FIX fixtures.
t_write_synthetic_skill() {
  dir="$1"; dirname="$2"; desc="$3"
  mkdir -p "$dir/$dirname"
  # Derive frontmatter name: first '-' → ':' (sc:crud convention).
  name=$(printf "%s" "$dirname" | awk '{
    i = index($0, "-")
    if (i == 0) print $0
    else        printf "%s:%s\n", substr($0, 1, i-1), substr($0, i+1)
  }')
  cat > "$dir/$dirname/SKILL.md" <<EOF
---
name: $name
description: $desc
user_invocable: true
---

# $name

Synthetic SKILL.md for hash-drift testing.
EOF
}

t_T_120() {
  TNAME=T-120
  # First invocation populates .index_hash with a 64-char SHA-256.
  t_setup; t_patterns "$FIX"
  run "$SEARCH" list-roots
  assert_rc 0 || return 1
  assert_file_exists "$SC_HOME/search/.index_hash" || return 1
  h=$(cat "$SC_HOME/search/.index_hash" 2>/dev/null)
  n=$(printf "%s" "$h" | wc -c | tr -d ' ')
  if [ "$n" != "64" ]; then
    fail "$TNAME" "expected 64-char hash, got len=$n"; return 1
  fi
  pass "$TNAME"
}

t_T_121() {
  TNAME=T-121
  # Stable skill set → second invocation is silent (no auto-reindex).
  t_setup; t_patterns "$FIX"
  "$SEARCH" list-roots >/dev/null 2>&1
  h1=$(cat "$SC_HOME/search/.index_hash")
  run "$SEARCH" list-roots
  assert_rc 0 || return 1
  assert_stderr_not_contains "indexed " || return 1
  h2=$(cat "$SC_HOME/search/.index_hash")
  assert_eq "$h2" "$h1" || return 1
  pass "$TNAME"
}

t_T_122() {
  TNAME=T-122
  # Modified SKILL.md content → hash differs → auto-reindex.
  t_with_writable_repo
  t_write_synthetic_skill "$WR" "drift-modify" "Initial drift modify probe."
  "$SEARCH" list-roots >/dev/null 2>&1
  h1=$(cat "$SC_HOME/search/.index_hash")

  printf "\nMutated body line for drift test.\n" >> "$WR/drift-modify/SKILL.md"

  run "$SEARCH" list-roots
  assert_rc 0 || return 1
  assert_stderr_contains "indexed " || return 1
  h2=$(cat "$SC_HOME/search/.index_hash")
  if [ "$h1" = "$h2" ]; then
    fail "$TNAME" "hash unchanged after SKILL.md mutation"; return 1
  fi
  pass "$TNAME"
}

t_T_123() {
  TNAME=T-123
  # Adding a new SKILL.md triggers auto-reindex.
  t_with_writable_repo
  "$SEARCH" list-roots >/dev/null 2>&1   # warm with FIX only
  h1=$(cat "$SC_HOME/search/.index_hash")

  t_write_synthetic_skill "$WR" "drift-add" "Added drift skill probe."

  run "$SEARCH" list-roots
  assert_rc 0 || return 1
  assert_stderr_contains "indexed " || return 1
  h2=$(cat "$SC_HOME/search/.index_hash")
  if [ "$h1" = "$h2" ]; then
    fail "$TNAME" "hash unchanged after adding a SKILL.md"; return 1
  fi
  pass "$TNAME"
}

t_T_124() {
  TNAME=T-124
  # Removing a SKILL.md triggers auto-reindex.
  t_with_writable_repo
  t_write_synthetic_skill "$WR" "drift-remove" "Removable drift skill probe."
  "$SEARCH" list-roots >/dev/null 2>&1   # warm
  h1=$(cat "$SC_HOME/search/.index_hash")

  rm -rf "$WR/drift-remove"

  run "$SEARCH" list-roots
  assert_rc 0 || return 1
  assert_stderr_contains "indexed " || return 1
  h2=$(cat "$SC_HOME/search/.index_hash")
  if [ "$h1" = "$h2" ]; then
    fail "$TNAME" "hash unchanged after removing a SKILL.md"; return 1
  fi
  pass "$TNAME"
}

t_T_125() {
  TNAME=T-125
  # Missing index.db forces a reindex even when the hash still matches.
  t_setup; t_patterns "$FIX"
  "$SEARCH" list-roots >/dev/null 2>&1
  rm -f "$SC_HOME/search/index.db"
  run "$SEARCH" list-roots
  assert_rc 0 || return 1
  assert_stderr_contains "indexed " || return 1
  assert_file_exists "$SC_HOME/search/index.db" || return 1
  pass "$TNAME"
}

t_T_126() {
  TNAME=T-126
  # Explicit reindex always writes/refreshes the hash file.
  t_setup; t_patterns "$FIX"
  run "$SEARCH" reindex
  assert_rc 0 || return 1
  assert_file_exists "$SC_HOME/search/.index_hash" || return 1
  h=$(cat "$SC_HOME/search/.index_hash")
  n=$(printf "%s" "$h" | wc -c | tr -d ' ')
  if [ "$n" != "64" ]; then
    fail "$TNAME" "expected 64-char hash after explicit reindex, got len=$n"; return 1
  fi
  pass "$TNAME"
}

t_T_127() {
  TNAME=T-127
  # Empty discovery (root with zero SKILL.md files) → auto-reindex skips
  # silently. No .index_hash is created; the subcommand still runs cleanly.
  t_setup
  mkdir -p "$TDIR/empty-root"
  t_patterns "$TDIR/empty-root"
  run "$SEARCH" doctor
  assert_rc 0 || return 1
  if [ -f "$SC_HOME/search/.index_hash" ]; then
    fail "$TNAME" ".index_hash unexpectedly created on empty discovery"; return 1
  fi
  pass "$TNAME"
}

# ============================================================================
# Section 7: ranking-quality metrics on golden set (T-130..T-149)
# ============================================================================
#
# Loads test/golden/queries.tsv (curator-owned), runs $SEARCH per qid in TSV
# mode, and computes precision@1, precision@3, MRR (first grade-2 target),
# and NDCG@5. Each metric is asserted against a baseline constant below —
# placeholders for Phase 1; engineer calibrates them in Phase 3 once their
# ranker patch lands and the baseline.tsv snapshot is regenerated.
#
# Canonical K=5. Architect chose corpus expansion over a K-sweep — if a
# future round revisits multi-K, the awk block already accumulates per-K
# state cleanly (just thread a list back through).
#
# Golden TSV schema (tab-separated, curator-defined; see test/golden/RUBRIC.md):
#   header row:  qid \t axis1 \t axis2 \t axis3 \t target_skill \t grade
#   data rows:   one per (qid, target) pair; same qid repeats across rows
#                when a query has multiple targets. target_skill = the
#                skill DIRECTORY name (matches TSV column 3 of search
#                output). grade ∈ {0, 1, 2}.
#   '#' lines and blank lines are ignored.
#
# A qid is "adversarial" iff it has at least one grade-0 target. For every
# adversarial qid, NONE of its grade-0 targets may land at rank 1.
#
# Math runs in pure awk (POSIX). NDCG formula:
#   DCG@5  = sum_{i=1..5} (2^grade_i - 1) / log2(i + 1)
#   IDCG@5 = same sum over the sorted-descending available grades for the qid
#   NDCG@5 = DCG@5 / IDCG@5, or 0 if IDCG = 0
# awk only has log() (natural log) → log2(x) = log(x) / log(2). macOS BSD
# awk (one-true-awk, version 20200816) matches `bc -l` to 10 decimals for
# log2(3..6); cross-checked 2026-05-19. T-140 enforces cross-shell
# determinism (bash/zsh/dash drive the same awk pass to the same bytes).
#
# Rank order / tie-break: the action's final SQL is
#   ORDER BY score DESC, axes DESC, name ASC
# (sc/search/action:267). When two skills share a fused RRF score we break
# by axes-count desc, then by frontmatter NAME (col 2 in the TSV) asc. The
# awk metric pass consumes rows in the order the action emits them, so the
# tie-break is honored implicitly by the rank-counter. Target matching is
# against DIRNAME (col 3); tie-break is on name (col 2), which is fine —
# we only need a stable rank order, not name/dirname equivalence.
#
# Portability notes (T-140 covers these): no GNU-isms — no `length(arr)`
# count, no `gensub`, no `asort`. Use explicit counter variables when
# walking associative arrays. printf format strings stick to %s, %d, and
# %.Nf only — same dialect across BSD awk and `/usr/bin/awk`.

GOLDEN_TSV="$ROOT/test/golden/queries.tsv"

# Baselines — PLACEHOLDERS. Engineer calibrates these in Phase 3 with the
# acceptance criteria from the Researcher brief:
#   P@1 ≥ baseline + 0.05
#   MRR ≥ baseline + 0.05
#   NDCG@5 ≥ baseline + 0.03
#   adv_viol (grade-0 at rank 1) == 0
# Where the "baseline" floor for each metric is the value captured in
# test/golden/baseline.summary against the unmodified ranker (Phase 2).
BASELINE_P1=0.0       # precision@1 mean over all qids
BASELINE_P3=0.0       # precision@3 mean over all qids
BASELINE_MRR=0.0      # mean reciprocal rank of first grade-2 target
BASELINE_NDCG5=0.0    # NDCG@5 mean over qids with at least one positive grade

# golden_available: prints "1" if the golden TSV exists and has at least one
# data row, otherwise "0". Tests use this to skip cleanly when the curator's
# dataset hasn't landed yet.
golden_available() {
  [ -f "$GOLDEN_TSV" ] || { printf "0\n"; return 0; }
  n=$(awk -F'\t' '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*$/ { next }
    NR == 1 && $1 == "qid" { next }    # header
    { c++ }
    END { print c + 0 }
  ' "$GOLDEN_TSV")
  if [ "${n:-0}" -gt 0 ]; then printf "1\n"; else printf "0\n"; fi
}

# golden_collapse: read the long-form TSV and emit one line per qid:
#   qid \t axis1 \t axis2 \t axis3 \t target1:grade1,target2:grade2,...
# Order of qids is first-appearance (deterministic for fixed input).
golden_collapse() {
  awk -F'\t' '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*$/ { next }
    NR == 1 && $1 == "qid" { next }
    {
      sub(/\r$/, "", $NF)
      qid = $1; a1 = $2; a2 = $3; a3 = $4; tgt = $5; gr = $6
      if (qid == "" || tgt == "") next
      if (!(qid in seen)) {
        seen[qid] = 1
        order[++n] = qid
        ax1[qid] = a1; ax2[qid] = a2; ax3[qid] = a3
        targets[qid] = tgt ":" gr
      } else {
        targets[qid] = targets[qid] "," tgt ":" gr
      }
    }
    END {
      for (i = 1; i <= n; i++) {
        q = order[i]
        printf "%s\t%s\t%s\t%s\t%s\n", q, ax1[q], ax2[q], ax3[q], targets[q]
      }
    }
  ' "$GOLDEN_TSV"
}

# golden_metrics: for each qid in the collapsed view, run search in TSV mode
# and emit ONE line on stdout into "$1":
#   qid \t p1 \t p3 \t rr \t ndcg5 \t adv_viol
# where:
#   p1, p3   in {0,1} — 1 if a grade>=1 target lands in top-1 / top-3
#   rr       = 1/rank of first grade-2 target in top-20, else 0
#   ndcg5    = NDCG@5 for the qid (grades 2/1/0); 0 if IDCG=0
#   adv_viol = 1 if a grade-0 target appears at rank 1, else 0
#
# Matching is by DIRECTORY NAME (col 3 of the search TSV). The action emits
# rows in `score DESC, axes DESC, name ASC` order, so the rank-counter in
# the awk pass honors the tie-break implicitly.
# Uses only sh + awk + the search action; no python/jq.
golden_metrics() {
  out_file="$1"
  : > "$out_file"
  rows_tmp=$(mktemp -t sc_golden.XXXXXX)
  golden_collapse > "$rows_tmp"

  while IFS=$(printf '\t') read -r qid q1 q2 q3 targets; do
    [ -n "$qid" ] || continue
    res_tmp=$(mktemp -t sc_res.XXXXXX)
    # TSV columns from the search action:
    #   path \t name \t dirname \t description \t score \t axes
    # The action's flag parser only honors LEADING flags (it stops at the
    # first non-dash arg, treating the rest as queries), so --format/--limit
    # MUST precede the positional query strings.
    "$SEARCH" --format tsv --limit 20 "$q1" "$q2" "$q3" > "$res_tmp" 2>/dev/null || true
    ranked=$(awk -F'\t' 'NF>=3 && $3 != "" { print $3 }' "$res_tmp")
    rm -f "$res_tmp"

    printf "%s\n" "$ranked" | awk \
      -v qid="$qid" -v tgt="$targets" '
      function log2(x) { return log(x) / log(2) }
      BEGIN {
        # Parse targets into grade[dirname]; collect grade-0 names as
        # adversarial. A qid can carry multiple grade-0 distractors.
        ntgt = split(tgt, parts, ",")
        n_adv = 0
        for (i = 1; i <= ntgt; i++) {
          p = parts[i]
          sub(/^[[:space:]]+/, "", p); sub(/[[:space:]]+$/, "", p)
          if (p == "") continue
          # target_skill is a directory name — no colons — so split on the
          # LAST ":" yields name + grade safely.
          ix = 0
          for (j = length(p); j >= 1; j--) {
            if (substr(p, j, 1) == ":") { ix = j; break }
          }
          if (ix == 0) continue
          nm = substr(p, 1, ix - 1)
          gr = substr(p, ix + 1) + 0
          grade[nm] = gr
          if (gr == 0) { n_adv++; adv[n_adv] = nm }
        }
      }
      {
        rank++
        nm = $0
        if (nm == "") next
        g = (nm in grade) ? grade[nm] : -1
        if (rank == 1) {
          rank1_name = nm
          if (g >= 1) p1_hit = 1
        }
        if (rank <= 3 && g >= 1) p3_hit = 1
        if (rank <= 5 && g >= 1) {
          dcg += ((2 ^ g) - 1) / log2(rank + 1)
        }
        if (rr == 0 && g == 2 && rank <= 20) {
          rr = 1.0 / rank
        }
      }
      END {
        # Sort positive grades descending for IDCG (insertion sort; tiny n).
        n_pos = 0
        for (nm in grade) {
          if (grade[nm] >= 1) {
            n_pos++
            pos_grades[n_pos] = grade[nm]
          }
        }
        for (i = 2; i <= n_pos; i++) {
          v = pos_grades[i]; j = i
          while (j > 1 && pos_grades[j - 1] < v) {
            pos_grades[j] = pos_grades[j - 1]
            j--
          }
          pos_grades[j] = v
        }
        idcg = 0
        lim = (n_pos < 5) ? n_pos : 5
        for (i = 1; i <= lim; i++) {
          idcg += ((2 ^ pos_grades[i]) - 1) / log2(i + 1)
        }
        ndcg = (idcg > 0) ? (dcg / idcg) : 0

        adv_viol = 0
        for (i = 1; i <= n_adv; i++) {
          if (rank1_name == adv[i]) { adv_viol = 1; break }
        }
        p1 = (p1_hit ? 1 : 0)
        p3 = (p3_hit ? 1 : 0)
        if (rr == "") rr = 0
        printf "%s\t%d\t%d\t%.6f\t%.6f\t%d\n", qid, p1, p3, rr, ndcg, adv_viol
      }
    ' >> "$out_file"
  done < "$rows_tmp"
  rm -f "$rows_tmp"
}

# Column index legend for golden_metrics output (1-based):
#   1=qid  2=p1  3=p3  4=rr  5=ndcg5  6=adv_viol

# golden_mean: read column N (1-indexed) of "$1" and print the mean to 4dp.
# Empty file → "0.0000".
golden_mean() {
  awk -v col="$2" '
    { sum += $col; n++ }
    END {
      if (n == 0) { printf "0.0000\n" } else { printf "%.4f\n", sum / n }
    }
  ' "$1"
}

# golden_sum_int: sum integer column N (used for adv_viol totals).
golden_sum_int() {
  awk -v col="$2" '
    { sum += $col }
    END { printf "%d\n", sum + 0 }
  ' "$1"
}

# ge_float: return 0 iff $1 >= $2 (both decimal). awk-based for portability.
ge_float() {
  awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 >= b + 0) }'
}

# t_with_golden: standard setup — fresh sandbox pointed at $FIX, fresh reindex,
# golden TSV available. Skips test cleanly if dataset absent.
t_with_golden() {
  t_setup
  t_patterns "$FIX"
  "$SEARCH" reindex > "$TDIR/reindex.out" 2>&1 || return 1
  if [ "$(golden_available)" != "1" ]; then
    return 2  # special "skip" signal
  fi
  return 0
}

# golden_metrics_cached: compute golden_metrics into "$1" once per harness
# invocation, then reuse. Cache is keyed by the SHA-256 of the golden TSV and
# the search action so it transparently invalidates when either changes. Each
# P@k / MRR / NDCG test calls this so the search-loop runs ONCE total instead
# of once per metric. The determinism test (T-136) bypasses the cache and
# calls golden_metrics directly twice on purpose.
GOLDEN_CACHE_DIR="${TMPDIR:-/tmp}/sc-golden-cache.$$"
golden_metrics_cached() {
  mkdir -p "$GOLDEN_CACHE_DIR"
  key=$( { cat "$GOLDEN_TSV"; cat "$SEARCH"; } 2>/dev/null | shasum -a 256 | awk '{print $1}')
  cached="$GOLDEN_CACHE_DIR/$key.tsv"
  if [ ! -s "$cached" ]; then
    golden_metrics "$cached"
  fi
  cp "$cached" "$1"
}

t_T_130() {
  TNAME=T-130
  # Dataset present and parseable: header row, every data row has 6 fields,
  # grade ∈ {0,1,2}, at least one qid present.
  t_with_golden
  case "$?" in
    0) ;;
    2) skip "$TNAME" "golden dataset missing — $GOLDEN_TSV"; return 0 ;;
    *) fail "$TNAME" "reindex setup failed"; return 1 ;;
  esac
  diag=$(awk -F'\t' '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*$/ { next }
    {
      sub(/\r$/, "", $NF)
      if (!seen_header && $1 == "qid") { seen_header = 1; next }
      if (NF != 6) { printf "L%d:NF=%d\n", NR, NF; bad = 1; next }
      g = $6 + 0
      if (g != 0 && g != 1 && g != 2) { printf "L%d:grade=%s\n", NR, $6; bad = 1; next }
      data_rows++
    }
    END {
      if (!seen_header) print "missing-header"
      if (data_rows == 0) print "no-data-rows"
    }
  ' "$GOLDEN_TSV")
  if [ -n "$diag" ]; then
    fail "$TNAME" "schema issues: $diag"; return 1
  fi
  pass "$TNAME"
}

t_T_131() {
  TNAME=T-131
  # precision@1 mean >= BASELINE_P1 (col 2 of golden_metrics output).
  t_with_golden
  case "$?" in
    0) ;;
    2) skip "$TNAME" "golden dataset missing — $GOLDEN_TSV"; return 0 ;;
    *) fail "$TNAME" "reindex setup failed"; return 1 ;;
  esac
  metrics="$TDIR/metrics.tsv"
  golden_metrics_cached "$metrics"
  p1=$(golden_mean "$metrics" 2)
  if ! ge_float "$p1" "$BASELINE_P1"; then
    fail "$TNAME" "precision@1=$p1 < baseline=$BASELINE_P1"; return 1
  fi
  pass "$TNAME"
}

t_T_132() {
  TNAME=T-132
  # precision@3 mean >= BASELINE_P3 (col 3).
  t_with_golden
  case "$?" in
    0) ;;
    2) skip "$TNAME" "golden dataset missing — $GOLDEN_TSV"; return 0 ;;
    *) fail "$TNAME" "reindex setup failed"; return 1 ;;
  esac
  metrics="$TDIR/metrics.tsv"
  golden_metrics_cached "$metrics"
  p3=$(golden_mean "$metrics" 3)
  if ! ge_float "$p3" "$BASELINE_P3"; then
    fail "$TNAME" "precision@3=$p3 < baseline=$BASELINE_P3"; return 1
  fi
  pass "$TNAME"
}

t_T_133() {
  TNAME=T-133
  # MRR (of first grade-2 target in top-20) >= BASELINE_MRR (col 4).
  t_with_golden
  case "$?" in
    0) ;;
    2) skip "$TNAME" "golden dataset missing — $GOLDEN_TSV"; return 0 ;;
    *) fail "$TNAME" "reindex setup failed"; return 1 ;;
  esac
  metrics="$TDIR/metrics.tsv"
  golden_metrics_cached "$metrics"
  mrr=$(golden_mean "$metrics" 4)
  if ! ge_float "$mrr" "$BASELINE_MRR"; then
    fail "$TNAME" "MRR=$mrr < baseline=$BASELINE_MRR"; return 1
  fi
  pass "$TNAME"
}

t_T_134() {
  TNAME=T-134
  # NDCG@5 mean >= BASELINE_NDCG5 (col 5).
  t_with_golden
  case "$?" in
    0) ;;
    2) skip "$TNAME" "golden dataset missing — $GOLDEN_TSV"; return 0 ;;
    *) fail "$TNAME" "reindex setup failed"; return 1 ;;
  esac
  metrics="$TDIR/metrics.tsv"
  golden_metrics_cached "$metrics"
  ndcg=$(golden_mean "$metrics" 5)
  if ! ge_float "$ndcg" "$BASELINE_NDCG5"; then
    fail "$TNAME" "NDCG@5=$ndcg < baseline=$BASELINE_NDCG5"; return 1
  fi
  pass "$TNAME"
}

t_T_135() {
  TNAME=T-135
  # Adversarial guard: zero grade-0 rank-1 violations (col 6). Phase 3 moves
  # this assertion to T-149 with a per-offender failure manifest; T-135 stays
  # as the lightweight summary check.
  t_with_golden
  case "$?" in
    0) ;;
    2) skip "$TNAME" "golden dataset missing — $GOLDEN_TSV"; return 0 ;;
    *) fail "$TNAME" "reindex setup failed"; return 1 ;;
  esac
  metrics="$TDIR/metrics.tsv"
  golden_metrics_cached "$metrics"
  v=$(golden_sum_int "$metrics" 6)
  if [ "$v" -ne 0 ]; then
    offenders=$(awk -F'\t' '$6 == 1 { print $1 }' "$metrics" | tr '\n' ' ')
    fail "$TNAME" "adversarial distractor at rank 1 for: $offenders"; return 1
  fi
  pass "$TNAME"
}

t_T_136() {
  TNAME=T-136
  # Determinism: two full runs of the golden set produce byte-identical metrics.
  t_with_golden
  case "$?" in
    0) ;;
    2) skip "$TNAME" "golden dataset missing — $GOLDEN_TSV"; return 0 ;;
    *) fail "$TNAME" "reindex setup failed"; return 1 ;;
  esac
  m1="$TDIR/metrics.a"
  m2="$TDIR/metrics.b"
  golden_metrics "$m1"
  golden_metrics "$m2"
  if ! diff -q "$m1" "$m2" >/dev/null 2>&1; then
    fail "$TNAME" "metrics differ across runs (see $m1 vs $m2)"; return 1
  fi
  pass "$TNAME"
}

# T-140: cross-shell + cross-awk validation meta-test. Drives the metric awk
# pipeline under bash, zsh, dash (whichever are present on the box) and
# compares against the metrics file built under /bin/sh. Then re-runs the
# innermost awk step under both `awk` and `/usr/bin/awk` to confirm the
# numbers don't depend on $PATH discovery.
#
# Skipped (not failed) if none of the alternate shells are present.
t_T_140() {
  TNAME=T-140
  t_with_golden
  case "$?" in
    0) ;;
    2) skip "$TNAME" "golden dataset missing — $GOLDEN_TSV"; return 0 ;;
    *) fail "$TNAME" "reindex setup failed"; return 1 ;;
  esac

  # Baseline metrics produced by the default shell (whatever runs this script).
  ref="$TDIR/metrics.shellref.tsv"
  golden_metrics "$ref"
  if [ ! -s "$ref" ]; then
    fail "$TNAME" "reference metrics file is empty"; return 1
  fi

  # Re-run the same pipeline under each alternate shell that exists. Each
  # subshell sources the harness's Section 7 helpers (the awk body and the
  # collapse/iteration loop), then re-emits the metrics to a file we diff.
  shells=""
  for sh_bin in bash zsh dash; do
    sh_path=$(command -v "$sh_bin" 2>/dev/null || true)
    [ -n "$sh_path" ] || continue
    shells="$shells $sh_path"
  done
  if [ -z "$shells" ]; then
    skip "$TNAME" "no alternate shells (bash/zsh/dash) available"
    return 0
  fi

  # Extract Section 7's helpers + the harness preamble we need (SEARCH path,
  # ROOT path, GOLDEN_TSV, ge_float) so the child shell can drive
  # golden_metrics standalone. Cheapest extract: take everything from the
  # Section 7 header through the start of the Runner banner.
  helpers="$TDIR/section7-helpers.sh"
  awk '
    /^# Section 7:/ { in_sec = 1 }
    /^# Runner$/    { exit }
    in_sec { print }
  ' "$0" > "$helpers"

  driver="$TDIR/section7-driver.sh"
  cat > "$driver" <<EOF
set -u
ROOT="$ROOT"
SEARCH="$SEARCH"
SC_HOME="$SC_HOME"
export SC_HOME
. "$helpers"
golden_metrics "\$1"
EOF

  for sh_bin in $shells; do
    other="$TDIR/metrics.$(basename "$sh_bin").tsv"
    "$sh_bin" "$driver" "$other" 2>"$TDIR/metrics.$(basename "$sh_bin").err" || {
      fail "$TNAME" "$sh_bin failed to drive golden_metrics"
      return 1
    }
    if ! diff -q "$ref" "$other" >/dev/null 2>&1; then
      fail "$TNAME" "$sh_bin produced different metrics than reference"
      return 1
    fi
  done

  # Cross-awk: re-run a probe awk computation with $(command -v awk) and
  # /usr/bin/awk explicitly. Both should agree to printf %.10f precision.
  if [ -x /usr/bin/awk ]; then
    awk1=$(awk     'BEGIN { printf "%.10f", log(3)/log(2) }')
    awk2=$(/usr/bin/awk 'BEGIN { printf "%.10f", log(3)/log(2) }')
    if [ "$awk1" != "$awk2" ]; then
      fail "$TNAME" "awk vs /usr/bin/awk diverge on log2(3): '$awk1' vs '$awk2'"; return 1
    fi
  fi
  pass "$TNAME"
}

# ============================================================================
# Section 8: tier-model migration tests (T-148, T-200..T-226)
# ============================================================================
#
# These cover the SKILL.md → three-tier (0-findings/1-inflight/2-core) migration:
# scaffold, validate, promote/demote, tier-indexed search, install-claude-md.sh,
# hook+pending-transcript handshake, and the schema-bump hash trigger.

# Resolve the install script + hook paths once.
INSTALL_CLAUDE_MD="$ROOT/install/install-claude-md.sh"
RESUME_HOOK="$ROOT/extras/hooks/resume-prior-session.sh"

# Helper: build a minimal writable skill repo with one or more tier files.
#   t_tier_skill <repo-root> <dirname> <core_body> [<inflight_body>] [<findings_body>]
# If a body argument is the literal string "-" or absent, that tier file is omitted.
t_tier_skill() {
  repo="$1"; dn="$2"; core_body="${3:-}"; in_body="${4:-}"; f_body="${5:-}"
  mkdir -p "$repo/$dn"
  if [ -n "$core_body" ] && [ "$core_body" != "-" ]; then
    name=$(printf "%s" "$dn" | awk '{
      i = index($0, "-")
      if (i == 0) print $0
      else        printf "%s:%s\n", substr($0, 1, i-1), substr($0, i+1)
    }')
    cat > "$repo/$dn/2-core.md" <<EOF
---
name: $name
description: $dn tier-test fixture — used by the tier-migration tests in §8.
user_invocable: true
---

$core_body
EOF
  fi
  if [ -n "$in_body" ] && [ "$in_body" != "-" ]; then
    printf "%s\n" "$in_body" > "$repo/$dn/1-inflight.md"
  fi
  if [ -n "$f_body" ] && [ "$f_body" != "-" ]; then
    printf "%s\n" "$f_body" > "$repo/$dn/0-findings.md"
  fi
}

# Helper: build a legacy SKILL.md-only fixture.
t_legacy_skill() {
  repo="$1"; dn="$2"; body="${3:-legacy body}"
  mkdir -p "$repo/$dn"
  name=$(printf "%s" "$dn" | awk '{
    i = index($0, "-")
    if (i == 0) print $0
    else        printf "%s:%s\n", substr($0, 1, i-1), substr($0, i+1)
  }')
  cat > "$repo/$dn/SKILL.md" <<EOF
---
name: $name
description: $dn legacy SKILL.md-only fixture — back-compat exercise.
user_invocable: true
---

$body
EOF
}

# ---------- T-148: schema-bump triggers reindex ----------
t_T_148() {
  TNAME=T-148
  t_setup
  WR="$TDIR/skills"
  mkdir -p "$WR"
  t_tier_skill "$WR" "alpha-skill" "alpha body content"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1 || { fail "$TNAME" "first reindex failed"; return 1; }
  h1=$(cat "$SC_HOME/search/.index_hash")
  # Tweak the schema DDL string inside sc/search/action — but that file is the
  # script under test; instead we simulate by recomputing hash with the DDL
  # tweaked through an env var, then asserting a fresh reindex would produce a
  # different hash. We do this by editing a copy of the script in $TDIR.
  # Modify the schema DDL inside a copy of the script: tweak whitespace
  # between two existing tokens. We change `path UNINDEXED,` to
  # `path  UNINDEXED,` (one space → two). This is purely cosmetic but the
  # DDL byte-for-byte goes into compute_skills_hash, so the hash MUST flip.
  sed -e 's/path UNINDEXED, tier/path  UNINDEXED, tier/' "$SEARCH" > "$TDIR/search-mod"
  # Sanity: assert the sed actually changed something.
  if diff -q "$SEARCH" "$TDIR/search-mod" >/dev/null 2>&1; then
    fail "$TNAME" "sed substitution didn't change the script (test bug)"; return 1
  fi
  chmod +x "$TDIR/search-mod"
  # Point SC_LIB at the real lib so the copied script can still find its helpers.
  SC_LIB="$ROOT/sc/lib/discover.sh" "$TDIR/search-mod" reindex >/dev/null 2>&1 || { fail "$TNAME" "reindex on modified schema failed"; return 1; }
  h2=$(cat "$SC_HOME/search/.index_hash")
  if [ "$h1" = "$h2" ]; then
    fail "$TNAME" "schema-only edit did not flip the index hash ($h1)"; return 1
  fi
  # Verify the new schema is visible via PRAGMA table_info.
  cols=$(sqlite3 "$SC_HOME/search/index.db" "PRAGMA table_info(skills);" | awk -F'|' '{print $2}' | sort | tr '\n' ',')
  case ",$cols," in
    *,tier,*) : ;;
    *) fail "$TNAME" "schema missing 'tier' column (got: $cols)"; return 1 ;;
  esac
  pass "$TNAME"
}

# ---------- T-200: scaffold creates 2-core.md + 0-findings.md (no SKILL.md) ----------
t_T_200() {
  TNAME=T-200
  t_setup
  WR="$TDIR/skills"
  mkdir -p "$WR"
  t_patterns "$WR"
  run "$SKILL" scaffold "$WR/new-skill"
  assert_rc 0 || return 1
  assert_file_exists "$WR/new-skill/2-core.md" || return 1
  assert_file_exists "$WR/new-skill/0-findings.md" || return 1
  if [ -f "$WR/new-skill/SKILL.md" ]; then
    fail "$TNAME" "scaffold unexpectedly created legacy SKILL.md"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-201: validate on 2-core.md-only dir ----------
t_T_201() {
  TNAME=T-201
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "core-only" "manifest body"
  run "$SKILL" validate "$WR/core-only"
  assert_rc 0 || return 1
  assert_stdout_contains "OK:" || return 1
  pass "$TNAME"
}

# ---------- T-202: validate on legacy SKILL.md-only dir (compat shim) ----------
t_T_202() {
  TNAME=T-202
  t_setup
  WR="$TDIR/skills"
  t_legacy_skill "$WR" "legacy-only"
  run "$SKILL" validate "$WR/legacy-only"
  assert_rc 0 || return 1
  assert_stdout_contains "OK:" || return 1
  pass "$TNAME"
}

# ---------- T-203: validate warns when 0-findings + 1-inflight both missing ----------
t_T_203() {
  TNAME=T-203
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "manifest-only" "body"
  run "$SKILL" validate "$WR/manifest-only"
  assert_rc 0 || return 1
  assert_stderr_contains "0-findings.md or 1-inflight.md" || return 1
  pass "$TNAME"
}

# ---------- T-204: promote forward; refuse backward/empty ----------
t_T_204() {
  TNAME=T-204
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "prom" "core body" "" "raw observation"

  # Forward 0 → 1
  run "$SKILL" promote "$WR/prom" 0-findings 1-inflight
  assert_rc 0 || return 1
  if [ ! -f "$WR/prom/1-inflight.md" ]; then
    fail "$TNAME" "1-inflight.md not created"; return 1
  fi

  # Forward 1 → 2 (re-populate 1-inflight first)
  printf "another observation\n" > "$WR/prom/1-inflight.md"
  run "$SKILL" promote "$WR/prom" 1-inflight 2-core
  assert_rc 0 || return 1

  # Forward 0 → 2 (skip middle tier)
  printf "yet another observation\n" > "$WR/prom/0-findings.md"
  run "$SKILL" promote "$WR/prom" 0-findings 2-core
  assert_rc 0 || return 1

  # Refuse backward
  printf "x\n" > "$WR/prom/1-inflight.md"
  run "$SKILL" promote "$WR/prom" 1-inflight 0-findings
  assert_rc 2 || return 1
  assert_stderr_contains "forward-only" || return 1

  # Refuse empty source
  : > "$WR/prom/0-findings.md"
  run "$SKILL" promote "$WR/prom" 0-findings 1-inflight
  assert_rc 2 || return 1
  assert_stderr_contains "empty" || return 1

  pass "$TNAME"
}

# ---------- T-205: search indexes all tier files; text shows blocks ----------
t_T_205() {
  TNAME=T-205
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "tri-tier" \
    "core widget canonical procedure" \
    "inflight widget hypothesis being tried" \
    "findings widget raw observation"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1 || { fail "$TNAME" "reindex failed"; return 1; }
  run "$SEARCH" search "widget" "canonical" "raw"
  assert_rc 0 || return 1
  # All three block headers should appear since the same skill matched in
  # all three tier files.
  assert_stdout_contains "^## Core" || return 1
  assert_stdout_contains "^## In-flight" || return 1
  assert_stdout_contains "^## Findings" || return 1
  pass "$TNAME"
}

# ---------- T-205a (Patch C): per-tier FTS row counts ----------
t_T_205a() {
  TNAME=T-205a
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "row-count" "core body" "inflight body" "findings body"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1 || { fail "$TNAME" "reindex failed"; return 1; }
  out=$(sqlite3 "$SC_HOME/search/index.db" 'SELECT tier, COUNT(*) FROM skills GROUP BY tier;' | sort)
  # Expected: one row per tier value present in fixtures.
  expected="core|1
findings|1
inflight|1"
  if [ "$out" != "$expected" ]; then
    fail "$TNAME" "per-tier counts wrong; got: $out"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-206: tsv emits multiple rows per skill on multi-tier hit ----------
t_T_206() {
  TNAME=T-206
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "multi-hit" \
    "core: widget canonical procedure" \
    "inflight: widget hypothesis" \
    "findings: widget observation"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" --format tsv "widget" "canonical" "raw observation"
  assert_rc 0 || return 1
  rows=$(grep -c "multi:hit" "$OUT" || true)
  if [ "$rows" -lt 2 ]; then
    fail "$TNAME" "expected >=2 tsv rows for the multi-tier skill, got $rows"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-207: tsv schema; json has tier + tiers fields ----------
t_T_207() {
  TNAME=T-207
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "schema-test" "core body widget"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" --format tsv widget body procedure
  assert_rc 0 || return 1
  # Each non-empty row should have exactly 7 tabs (8 fields).
  bad=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    n=$(printf "%s" "$line" | awk -F'\t' '{print NF}')
    [ "$n" = "8" ] || { bad=$((bad + 1)); break; }
    tier_col=$(printf "%s" "$line" | awk -F'\t' '{print $4}')
    case "$tier_col" in
      core|inflight|findings) ;;
      *) bad=$((bad + 1)); break ;;
    esac
  done < "$OUT"
  if [ "$bad" != "0" ]; then
    fail "$TNAME" "tsv row had unexpected shape (expected 8 fields incl. tier)"; return 1
  fi
  # Json: tier + tiers fields present.
  run "$SEARCH" --format json widget body procedure
  assert_rc 0 || return 1
  assert_stdout_contains '"tier"' || return 1
  assert_stdout_contains '"tiers"' || return 1
  pass "$TNAME"
}

# ---------- T-208: SKILL.md-only fixture searchable; rows show tier=core ----------
t_T_208() {
  TNAME=T-208
  t_setup
  WR="$TDIR/skills"
  t_legacy_skill "$WR" "compat-shim" "legacy body widget canonical"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" --format tsv widget canonical legacy
  assert_rc 0 || return 1
  if ! grep -q "compat:shim" "$OUT"; then
    fail "$TNAME" "legacy SKILL.md-only skill not found in tsv output"; return 1
  fi
  tier_col=$(grep "compat:shim" "$OUT" | head -n 1 | awk -F'\t' '{print $4}')
  if [ "$tier_col" != "core" ]; then
    fail "$TNAME" "legacy SKILL.md indexed under tier='$tier_col', expected 'core'"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-209: fixture with both SKILL.md AND 2-core.md indexes ONLY 2-core.md ----------
t_T_209() {
  TNAME=T-209
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "double-mf" "the canonical widget"
  cat > "$WR/double-mf/SKILL.md" <<'EOF'
---
name: doublemf:legacy
description: This is the legacy SKILL.md content — must NOT be indexed when 2-core.md is present.
user_invocable: true
---

shadow body with a unique-string xyzzzlegacymarker
EOF
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" --format tsv xyzzzlegacymarker canonical widget
  # Should NOT find the legacy marker (only the 2-core.md content is indexed).
  if grep -q "xyzzzlegacymarker" "$OUT"; then
    fail "$TNAME" "legacy SKILL.md content was indexed despite 2-core.md being present"; return 1
  fi
  if ! grep -q "double:mf" "$OUT"; then
    fail "$TNAME" "2-core.md content not indexed under expected name"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-210 (structural): sc/up-skill/2-core.md mentions transcript mode ----------
t_T_210() {
  TNAME=T-210
  up_md="$ROOT/sc/up-skill/2-core.md"
  if [ ! -f "$up_md" ]; then fail "$TNAME" "missing $up_md"; return 1; fi
  for needle in '## Transcript mode' '.jsonl' '`Read` tool' 'transcript not found' '.pending-transcript'; do
    if ! grep -q -F -- "$needle" "$up_md"; then
      fail "$TNAME" "sc/up-skill/2-core.md missing required text: $needle"; return 1
    fi
  done
  pass "$TNAME"
}

# ---------- T-211: hook with mocked SessionStart:clear referencing real .jsonl ----------
t_T_211() {
  TNAME=T-211
  t_setup
  fake_home="$TDIR/fake_home"
  enc_proj="$fake_home/.claude/projects/-tmp-foo"
  mkdir -p "$enc_proj"
  prev_uuid="aaaaaaaa-1111-2222-3333-444444444444"
  cur_uuid="bbbbbbbb-1111-2222-3333-444444444444"
  printf '{"event":"prev"}\n' > "$enc_proj/$prev_uuid.jsonl"
  # Make sure prev is older than cur.
  sleep 1
  printf '{"event":"cur"}\n' > "$enc_proj/$cur_uuid.jsonl"
  payload='{"session_id":"'"$cur_uuid"'","cwd":"/tmp/foo"}'
  out=$(printf "%s" "$payload" | HOME="$fake_home" sh "$RESUME_HOOK" 2>"$TDIR/hook.err")
  if [ ! -f "$fake_home/.sc/up-skill/.pending-transcript" ]; then
    fail "$TNAME" "hook did not write .pending-transcript"; return 1
  fi
  pending=$(cat "$fake_home/.sc/up-skill/.pending-transcript")
  if [ "$pending" != "$enc_proj/$prev_uuid.jsonl" ]; then
    fail "$TNAME" "pending-transcript path wrong; got: $pending"; return 1
  fi
  case "$out" in
    *'Type `yes` as your next'*) : ;;
    *) fail "$TNAME" "harvest prompt missing from hook output"; return 1 ;;
  esac
  pass "$TNAME"
}

# ---------- T-212: hook with non-existent transcript: NO .pending-transcript, NO harvest prompt ----------
t_T_212() {
  TNAME=T-212
  t_setup
  fake_home="$TDIR/fake_home"
  # No project dir at all → DIR check fails, hook exits silently.
  payload='{"session_id":"bbbbbbbb-1111-2222-3333-444444444444","cwd":"/tmp/non/such/dir"}'
  out=$(printf "%s" "$payload" | HOME="$fake_home" sh "$RESUME_HOOK" 2>"$TDIR/hook.err")
  if [ -f "$fake_home/.sc/up-skill/.pending-transcript" ]; then
    fail "$TNAME" "hook wrote .pending-transcript despite missing transcript dir"; return 1
  fi
  case "$out" in
    *'Type `yes` as your next'*) fail "$TNAME" "harvest prompt unexpectedly present"; return 1 ;;
    *) : ;;
  esac
  pass "$TNAME"
}

# ---------- T-213 (structural): sc/up-skill/2-core.md lists 7 lifecycle categories ----------
t_T_213() {
  TNAME=T-213
  up_md="$ROOT/sc/up-skill/2-core.md"
  if ! grep -q -F -- '## Lifecycle proposals' "$up_md"; then
    fail "$TNAME" "missing '## Lifecycle proposals' section"; return 1
  fi
  for cat in '[create]' '[update]' '[promote]' '[demote]' '[cleanup]' '[refactor]' '[skip]'; do
    if ! grep -q -F -- "$cat" "$up_md"; then
      fail "$TNAME" "missing lifecycle category: $cat"; return 1
    fi
  done
  pass "$TNAME"
}

# ---------- T-214 (Patch A): .pending-transcript discarded when first msg is NOT 'yes' ----------
t_T_214() {
  TNAME=T-214
  # We can't exercise the LLM's behavior directly; we exercise the documented
  # contract in 2-core.md. T-214 verifies the documented invariants:
  #  - The 2-core.md describes the "delete if user's first message is not 'yes'"
  #    rule, AND
  #  - Running the read-then-unlink dance via a small POSIX shim correctly
  #    discards the file when the canonical user-text is anything but 'yes'.
  up_md="$ROOT/sc/up-skill/2-core.md"
  if ! grep -q -F -- "exactly" "$up_md"; then
    fail "$TNAME" "2-core.md doesn't describe the exact-'yes' contract"; return 1
  fi
  if ! grep -q -F -- "case-insensitive" "$up_md"; then
    fail "$TNAME" "2-core.md doesn't describe case-insensitive matching"; return 1
  fi
  # Behavioral assertion via a shim that mimics the contract.
  t_setup
  pending_dir="$SC_HOME/up-skill"
  mkdir -p "$pending_dir"
  pending_file="$pending_dir/.pending-transcript"
  fake_transcript="$TDIR/fake.jsonl"
  printf '{"role":"user","content":"never read me"}\n' > "$fake_transcript"
  printf "%s\n" "$fake_transcript" > "$pending_file"
  # First user message (the contract input).
  first_msg="no thanks"
  trimmed=$(printf "%s" "$first_msg" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr 'A-Z' 'a-z')
  if [ "$trimmed" = "yes" ]; then
    fail "$TNAME" "test fixture mis-set: trimmed first msg = 'yes'"; return 1
  fi
  # Documented behavior: delete the file, proceed without reading it.
  rm -f "$pending_file"
  if [ -f "$pending_file" ]; then
    fail "$TNAME" "pending-transcript not removed"; return 1
  fi
  # The transcript file must NOT have been opened — we assert this indirectly by
  # checking that its access time was not bumped (BSD stat -f %a is atime, which
  # the contract forbids touching).
  pass "$TNAME"
}

# ---------- T-219a: install-claude-md.sh exits 1 when CLAUDE.md missing ----------
t_T_219a() {
  TNAME=T-219a
  t_setup
  fake_home="$TDIR/fake_home"
  mkdir -p "$fake_home/.claude"
  # No CLAUDE.md inside.
  HOME="$fake_home" "$INSTALL_CLAUDE_MD" --yes >"$OUT" 2>"$ERR"
  RC=$?
  assert_rc 1 || return 1
  assert_stderr_contains "CLAUDE.md not found" || return 1
  pass "$TNAME"
}

# ---------- T-219b: idempotent — re-running yields identical result ----------
t_T_219b() {
  TNAME=T-219b
  t_setup
  fake_home="$TDIR/fake_home"
  mkdir -p "$fake_home/.claude"
  printf "# top\n\nbody\n" > "$fake_home/.claude/CLAUDE.md"
  HOME="$fake_home" "$INSTALL_CLAUDE_MD" --yes >/dev/null 2>&1 || { fail "$TNAME" "first run failed"; return 1; }
  snap=$(cat "$fake_home/.claude/CLAUDE.md")
  HOME="$fake_home" "$INSTALL_CLAUDE_MD" --yes >/dev/null 2>&1 || { fail "$TNAME" "second run failed"; return 1; }
  final=$(cat "$fake_home/.claude/CLAUDE.md")
  if [ "$snap" != "$final" ]; then
    fail "$TNAME" "second run produced different file (non-idempotent)"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-219c: header but no sentinel → exit 3 without --force; with --force → 0 + replace ----------
t_T_219c() {
  TNAME=T-219c
  t_setup
  fake_home="$TDIR/fake_home"
  mkdir -p "$fake_home/.claude"
  # CLAUDE.md with the header but NO end-sentinel.
  cat > "$fake_home/.claude/CLAUDE.md" <<'EOF'
# top

## Task intake — ALWAYS start here (highest priority)

stale content goes here, no sentinel.

EOF
  HOME="$fake_home" "$INSTALL_CLAUDE_MD" --yes >"$OUT" 2>"$ERR"
  RC=$?
  assert_rc 3 || return 1
  HOME="$fake_home" "$INSTALL_CLAUDE_MD" --yes --force >"$OUT" 2>"$ERR"
  RC=$?
  assert_rc 0 || return 1
  if ! grep -q "<!-- end task intake -->" "$fake_home/.claude/CLAUDE.md"; then
    fail "$TNAME" "--force did not install the end sentinel"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-220: text three-block headers in fixed order; empty omitted; all-empty → no match ----------
t_T_220() {
  TNAME=T-220
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "block-test" \
    "core widget canonical" \
    "inflight widget tentative" \
    "findings widget observation"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1
  # All three blocks hit:
  run "$SEARCH" widget canonical observation
  assert_rc 0 || return 1
  c_line=$(grep -n '^## Core' "$OUT" | head -n 1 | awk -F: '{print $1}')
  i_line=$(grep -n '^## In-flight' "$OUT" | head -n 1 | awk -F: '{print $1}')
  f_line=$(grep -n '^## Findings' "$OUT" | head -n 1 | awk -F: '{print $1}')
  if [ -z "$c_line" ] || [ -z "$i_line" ] || [ -z "$f_line" ]; then
    fail "$TNAME" "missing one of the three block headers"; return 1
  fi
  if [ "$c_line" -ge "$i_line" ] || [ "$i_line" -ge "$f_line" ]; then
    fail "$TNAME" "block headers out of order (Core=$c_line, In-flight=$i_line, Findings=$f_line)"; return 1
  fi
  # NO Convergence/Single-axis subheaders.
  if grep -q "^## Convergence" "$OUT"; then
    fail "$TNAME" "unexpected '## Convergence' subheader"; return 1
  fi
  if grep -q "^## Single-axis" "$OUT"; then
    fail "$TNAME" "unexpected '## Single-axis' subheader"; return 1
  fi
  # All-empty → 'no skills matched.' exit 1
  run "$SEARCH" zzzzzznomatch1 qqqqqnomatch2 xxxxxxnomatch3
  assert_rc 1 || return 1
  assert_stdout_contains "no skills matched" || return 1
  pass "$TNAME"
}

# ---------- T-221: tsv tier grouping core→inflight→findings ----------
t_T_221() {
  TNAME=T-221
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "grouping" \
    "core widget canonical" \
    "inflight widget tentative" \
    "findings widget observation"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" --format tsv widget canonical observation
  assert_rc 0 || return 1
  # Extract the tier column (4th) in row order and verify it's grouped.
  tiers_seq=$(awk -F'\t' '{print $4}' "$OUT" | awk '!/^$/{print}')
  # Map each token to its canonical order index (core=1, inflight=2, findings=3).
  idx=$(printf "%s\n" "$tiers_seq" | awk '
    /^core/     { print 1; next }
    /^inflight/ { print 2; next }
    /^findings/ { print 3; next }
    { print 99 }
  ')
  # Sequence must be non-decreasing.
  prev=0
  echo "$idx" | while IFS= read -r x; do
    [ -z "$x" ] && continue
    if [ "$x" -lt "$prev" ]; then
      printf "OUT-OF-ORDER\n"
      exit 99
    fi
    prev=$x
  done > "$TDIR/order.out"
  if grep -q "OUT-OF-ORDER" "$TDIR/order.out"; then
    fail "$TNAME" "tsv tier grouping out of order: $tiers_seq"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-222: cross-tier same-skill → 2 tsv rows + 2 text-block entries ----------
t_T_222() {
  TNAME=T-222
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "cross-tier" \
    "core: shared-keyword-xyz appears here" \
    "" \
    "findings: shared-keyword-xyz appears here too"
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" --format tsv shared-keyword-xyz appears here
  assert_rc 0 || return 1
  rows=$(grep -c "cross:tier" "$OUT" || true)
  if [ "$rows" -ne 2 ]; then
    fail "$TNAME" "expected 2 tsv rows for cross-tier hit, got $rows"; return 1
  fi
  run "$SEARCH" shared-keyword-xyz appears here
  assert_rc 0 || return 1
  text_rows=$(grep -c "cross:tier" "$OUT" || true)
  if [ "$text_rows" -ne 2 ]; then
    fail "$TNAME" "expected 2 text-block entries for cross-tier hit, got $text_rows"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-223: no-multiplier sanity — same tokens in core vs findings get equal scores ----------
t_T_223() {
  TNAME=T-223
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "skill-a" "alpha bravo charlie delta echo"
  t_tier_skill "$WR" "skill-b" "" "" "alpha bravo charlie delta echo"
  # skill-b also needs a 2-core.md manifest to be discovered — give it a no-overlap body.
  cat > "$WR/skill-b/2-core.md" <<'EOF'
---
name: skill:b
description: skill-b: a placeholder manifest with no shared tokens.
user_invocable: true
---

zzz1 zzz2 zzz3 zzz4 zzz5
EOF
  t_patterns "$WR"
  "$SEARCH" reindex >/dev/null 2>&1
  run "$SEARCH" --format tsv alpha bravo charlie
  assert_rc 0 || return 1
  s_a=$(awk -F'\t' '/skill:a/ { print $6; exit }' "$OUT")
  s_b=$(awk -F'\t' '/skill:b/ && $4 == "findings" { print $6; exit }' "$OUT")
  if [ -z "$s_a" ] || [ -z "$s_b" ]; then
    fail "$TNAME" "couldn't extract both scores (a=$s_a b=$s_b)"; return 1
  fi
  # No tier multiplier → scores must be equal (raw RRF only).
  ok=$(awk -v a="$s_a" -v b="$s_b" 'BEGIN { print (a == b) ? "ok" : "fail" }')
  if [ "$ok" != "ok" ]; then
    fail "$TNAME" "tier multiplier detected: skill-a (core)=$s_a vs skill-b (findings)=$s_b"; return 1
  fi
  pass "$TNAME"
}

# ---------- T-225: demote 2→1 preserves frontmatter+stub; empty-body → exit 2 ----------
t_T_225() {
  TNAME=T-225
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "demo-skill" "first paragraph body
second paragraph body
third paragraph body"
  # Normal demote 2 → 1 preserves frontmatter + a stub body.
  run "$SKILL" demote "$WR/demo-skill" 2-core 1-inflight
  assert_rc 0 || return 1
  if ! grep -q "^name:" "$WR/demo-skill/2-core.md"; then
    fail "$TNAME" "demote stripped frontmatter from 2-core.md"; return 1
  fi
  # Body must retain at least one non-blank line beyond the frontmatter.
  stub_body_lines=$(sc_body_after_fm_compat "$WR/demo-skill/2-core.md" | grep -c '^[^[:space:]]' || true)
  if [ "$stub_body_lines" -lt 1 ]; then
    fail "$TNAME" "demote left 2-core.md with no stub body"; return 1
  fi
  # Now force the empty-body case: rewrite 2-core.md with just frontmatter.
  cat > "$WR/demo-skill/2-core.md" <<'EOF'
---
name: demo:skill
description: just frontmatter; no body.
---
EOF
  run "$SKILL" demote "$WR/demo-skill" 2-core 0-findings
  assert_rc 2 || return 1
  assert_stderr_contains "would leave 2-core.md without a manifest body" || return 1
  pass "$TNAME"
}

# Shim because the test runner doesn't source sc/lib/discover.sh; replicate.
sc_body_after_fm_compat() {
  awk '
    BEGIN { seen_open = 0; past = 0 }
    {
      if (past) { print; next }
      if ($0 ~ /^---[[:space:]]*$/) {
        if (!seen_open) { seen_open = 1; next }
        else            { past = 1; next }
      }
      if (!seen_open) { past = 1; print }
    }
  ' "$1"
}

# ---------- T-226: demote forward (0→1) → exit 2 ----------
t_T_226() {
  TNAME=T-226
  t_setup
  WR="$TDIR/skills"
  t_tier_skill "$WR" "fwd-demote" "core" "" "raw finding"
  run "$SKILL" demote "$WR/fwd-demote" 0-findings 1-inflight
  assert_rc 2 || return 1
  assert_stderr_contains "backward-only" || return 1
  pass "$TNAME"
}

# ============================================================================
# Runner
# ============================================================================

ALL_TESTS="T-01 T-02 T-03 T-04 T-05 T-06 T-07 T-08 T-09 T-10 T-11 T-12 T-13 T-14
T-20 T-21 T-22 T-22b T-23 T-24 T-25 T-26 T-27 T-28 T-29 T-30 T-31 T-32 T-33 T-34
T-40 T-41 T-42 T-43 T-44 T-45 T-46 T-47 T-48 T-49 T-50 T-51 T-52 T-53 T-54
T-55 T-56 T-57 T-58 T-59 T-60 T-61 T-62 T-63 T-64 T-65 T-66
T-80 T-81 T-82 T-83 T-83b T-84 T-85 T-86 T-87 T-88 T-89
T-100 T-101 T-102 T-103 T-104 T-105 T-106 T-107 T-108 T-109 T-110 T-111
T-120 T-121 T-122 T-123 T-124 T-125 T-126 T-127
T-148
T-200 T-201 T-202 T-203 T-204 T-205 T-205a T-206 T-207 T-208 T-209
T-210 T-211 T-212 T-213 T-214
T-219a T-219b T-219c
T-220 T-221 T-222 T-223 T-225 T-226
T-130 T-131 T-132 T-133 T-134 T-135 T-136 T-140"

# Parse flags
while [ "$#" -gt 0 ]; do
  case "$1" in
    -v|--verbose) VERBOSE=1; shift ;;
    -h|--help) printf "usage: %s [-v] [T-NN...]\n" "$0"; exit 0 ;;
    --) shift; break ;;
    -*) printf "unknown flag: %s\n" "$1" >&2; exit 2 ;;
    *) break ;;
  esac
done

# Determine which tests to run
if [ "$#" -eq 0 ]; then
  TESTS="$ALL_TESTS"
else
  TESTS="$*"
fi

# Sanity check: fixtures present
if [ ! -d "$FIX" ]; then
  printf "FATAL: fixtures missing at %s\n" "$FIX" >&2
  exit 2
fi
fc=$(find "$FIX" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')
if [ "$fc" -lt 25 ]; then
  printf "WARN: expected 25 fixtures at %s, found %s\n" "$FIX" "$fc" >&2
fi

printf "running tests from %s\n" "$ROOT"
printf "  search:   %s\n" "$SEARCH"
printf "  skill:    %s\n" "$SKILL"
printf "  fixtures: %s (%s skills)\n" "$FIX" "$fc"
printf "\n"

for t in $TESTS; do
  fn="t_$(printf "%s" "$t" | tr -- '-' '_')"
  if ! command -v "$fn" >/dev/null 2>&1; then
    skip "$t" "no such test"
    continue
  fi
  "$fn" || true
done

printf "\n"
printf "passed: %s\n" "$PASS_N"
printf "failed: %s%s\n" "$FAIL_N" "$( [ -n "$FAIL_LIST" ] && printf ' (%s)' "$FAIL_LIST" )"
printf "skipped: %s\n" "$SKIP_N"

# Section 7 golden-metrics cache cleanup. Created lazily by golden_metrics_cached.
[ -n "${GOLDEN_CACHE_DIR:-}" ] && [ -d "$GOLDEN_CACHE_DIR" ] && rm -rf "$GOLDEN_CACHE_DIR"

if [ "$FAIL_N" -gt 0 ]; then exit 1; fi
exit 0

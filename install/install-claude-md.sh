#!/bin/sh
# install-claude-md.sh — install (or refresh) the skill-core task-intake block
# into ~/.claude/CLAUDE.md. POSIX sh + awk/sed + macOS-stock binaries only.
#
# Exit codes:
#   0  success
#   1  ~/.claude/CLAUDE.md missing
#   2  write/move error
#   3  existing block found without end sentinel (use --force to overwrite)
#
# Flags:
#   --yes       skip the "Apply this change?" prompt
#   --dry-run   print the diff but do not modify anything
#   --force     when an existing header is found without `<!-- end task intake -->`,
#               replace from the header to the next `^## ` or EOF
#   -h --help   show usage and exit 0

set -eu

USAGE='usage: install-claude-md.sh [--yes] [--dry-run] [--force]

Install or refresh the skill-core task-intake block in ~/.claude/CLAUDE.md.

Behavior:
  - If no task-intake header is present, append the block at EOF (with a
    leading blank line).
  - If the header is present AND ends with `<!-- end task intake -->`,
    replace the inclusive range.
  - If the header is present but the sentinel is missing, exit 3 unless
    --force is given — in which case replace from the header to the next
    `^## ` line or EOF.

Backups are written to ~/.claude/CLAUDE.md.bak-<YYYYMMDD-HHMMSS>.
Re-running is safe (idempotent).'

YES=0
DRY=0
FORCE=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --yes|-y)    YES=1; shift ;;
    --dry-run)   DRY=1; shift ;;
    --force)     FORCE=1; shift ;;
    -h|--help)   printf "%s\n" "$USAGE"; exit 0 ;;
    *) printf "unknown flag: %s\n" "$1" >&2; printf "%s\n" "$USAGE" >&2; exit 2 ;;
  esac
done

CLAUDE_MD="$HOME/.claude/CLAUDE.md"

if [ ! -f "$CLAUDE_MD" ]; then
  printf "CLAUDE.md not found at ~/.claude/CLAUDE.md — create the file first\n" >&2
  exit 1
fi

# ----- The task-intake block (verbatim from v3.1 migration brief §6). -----
# Final line is the `<!-- end task intake -->` sentinel — DO NOT REMOVE.
BLOCK=$(cat <<'BLOCK_EOF'
## Task intake — ALWAYS start here (highest priority)

Before doing anything else on any new task — before planning, reading files,
spawning agents, writing code, or answering — do these steps in order:

1. **Identify the task's aspects.** Some tasks are one aspect ("rename this
   function"); others are several ("rename a function, update the changelog,
   add a deprecation warning"). For each aspect, you'll do the search block
   in step 2 separately.

   When uncertain whether something is 1 aspect or N, prefer 1 and let
   convergence/divergence in step 3 tell you. If `sc:search` returns highly
   mixed results across unrelated skills, that's the signal the task is
   genuinely multi-aspect — split it then. If the task scope is unclear
   before any search — you can't tell what the user even wants — ask the
   user to narrow before invoking `sc:search` at all.

2. **Per aspect, run `sc:search` with three rephrasings.** Use each
   rephrasing as one of the three positional axes (literal / synonym /
   intent) in a single `sc:search` call — **that's one search per aspect,
   not three.** For closely-related aspects you can combine into one block
   if the rephrasings cover them; for distinct aspects, use separate blocks.
   Don't mechanically multiply: 3 aspects ≠ "must run 3 searches" if one
   well-chosen search covers them.

   Each rephrasing should emphasize a genuinely different angle (intent,
   scope, mechanism, outcome) — not three paraphrases of the same sentence.

3. **Compare results within each block.** Look for convergence (same skill
   ranked highly across multiple framings → strong signal, prefer it) and
   divergence (different framings surfacing different skills → ambiguity;
   pick the best-fit or ask user to disambiguate). If no rephrasing
   surfaces a relevant skill, note that explicitly and proceed without one.

4. **Search on-the-fly when new questions arise mid-task.** `sc:search` is
   a normal tool, not a ritual gated to task start. When you hit a
   sub-question ("now I need to validate a JWT — do we have a skill for
   that?"), run a fresh 3-axis `sc:search` for it, then continue. Don't
   pre-batch all conceivable searches up front, **and don't skip mid-task
   searches to avoid extra calls — a relevant skill found at minute 20
   saves more time than the search costs.**

### Worked examples

**One-aspect task:** "rename this function across the repo."
One search block, three axes:
- literal: "rename function across repo"
- synonym: "refactor identifier project-wide"
- intent: "safely change a name everywhere it's referenced"

**Multi-aspect task:** "rename `fetchUser` to `getUser`, update the
changelog, and add a deprecation warning."
Three search blocks, each with three genuinely different axes:
- Block A (rename): "rename function" / "refactor identifier project-wide"
  / "safely change a name everywhere it's referenced"
- Block B (changelog): "changelog entry for renamed API" / "CHANGELOG.md
  format" / "document a public-API change for users"
- Block C (deprecation): "deprecation warning shim" / "soft-deprecate
  function with alias" / "let old callers keep working while warning them"

**On-the-fly:** mid-task, you discover you need to validate JWTs. Pause,
run:
- "JWT validation" / "verify signed token" / "check token integrity
  before trusting claims"
…then resume the original work with whatever skill (if any) the search
returned.

This rule overrides every other rule when they conflict on ordering. The
only exception is a direct, urgent override from the user ("skip intake,
just do X"). **Step 4's on-the-fly searches are scoped to genuinely new
sub-questions — questions you couldn't have known at intake, not
questions you could have batched at step 2 but skipped.**
<!-- end task intake -->
BLOCK_EOF
)

HEADER='## Task intake — ALWAYS start here (highest priority)'
SENTINEL='<!-- end task intake -->'

# Find line number of the header, or 0 if absent.
header_line=$(awk -v h="$HEADER" '$0 == h { print NR; exit }' "$CLAUDE_MD")
header_line=${header_line:-0}

# If header present, find sentinel after it (or "next ## line" for --force fallback).
sentinel_line=0
next_h2_line=0
if [ "$header_line" -gt 0 ]; then
  sentinel_line=$(awk -v start="$header_line" -v s="$SENTINEL" '
    NR > start && $0 == s { print NR; exit }
  ' "$CLAUDE_MD")
  sentinel_line=${sentinel_line:-0}
  next_h2_line=$(awk -v start="$header_line" '
    NR > start && /^## / { print NR; exit }
  ' "$CLAUDE_MD")
  next_h2_line=${next_h2_line:-0}
fi

# Decide replace mode.
mode="append"
replace_start=0
replace_end=0
if [ "$header_line" -gt 0 ]; then
  if [ "$sentinel_line" -gt 0 ]; then
    mode="replace"
    replace_start=$header_line
    replace_end=$sentinel_line
  else
    if [ "$FORCE" -eq 1 ]; then
      mode="replace"
      replace_start=$header_line
      if [ "$next_h2_line" -gt 0 ]; then
        replace_end=$((next_h2_line - 1))
      else
        replace_end=$(awk 'END { print NR }' "$CLAUDE_MD")
      fi
    else
      printf "existing task-intake block found without end sentinel — possibly hand-edited. Re-run with --force to overwrite up to next '## ' header or EOF, or edit manually.\n" >&2
      exit 3
    fi
  fi
fi

STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP="$CLAUDE_MD.bak-$STAMP"
TMP=$(mktemp -t claude_md.XXXXXX)

# Always create the backup before writing tmp content (so a crash mid-flight
# leaves a recoverable state).
cp "$CLAUDE_MD" "$BACKUP" || { printf "failed to write backup: %s\n" "$BACKUP" >&2; exit 2; }

# Build the new file content.
if [ "$mode" = "append" ]; then
  # Append the block at EOF with a leading blank line if the file doesn't
  # already end with one.
  cp "$CLAUDE_MD" "$TMP"
  last_line=$(awk 'END { print NR }' "$TMP")
  last_char=$(tail -c 1 "$TMP" 2>/dev/null || true)
  if [ "$last_line" -gt 0 ]; then
    # Ensure there's a trailing newline before appending blank line + block.
    [ "$last_char" != "
" ] && printf "\n" >> "$TMP"
    printf "\n" >> "$TMP"
  fi
  printf "%s\n" "$BLOCK" >> "$TMP"
else
  # Replace lines $replace_start..$replace_end with $BLOCK.
  # awk -v doesn't accept multi-line values reliably across awk implementations,
  # so we splice via head/tail and a block tmpfile instead.
  block_tmp=$(mktemp -t claude_md_blk.XXXXXX)
  printf "%s\n" "$BLOCK" > "$block_tmp"
  total_lines=$(awk 'END { print NR }' "$CLAUDE_MD")
  before_n=$((replace_start - 1))
  : > "$TMP"
  if [ "$before_n" -gt 0 ]; then
    head -n "$before_n" "$CLAUDE_MD" >> "$TMP"
  fi
  cat "$block_tmp" >> "$TMP"
  if [ "$replace_end" -lt "$total_lines" ]; then
    after_skip=$replace_end
    tail -n +$((after_skip + 1)) "$CLAUDE_MD" >> "$TMP"
  fi
  rm -f "$block_tmp"
fi

# Show the diff.
if diff -u "$CLAUDE_MD" "$TMP"; then
  printf "no changes — task-intake block already up to date.\n"
  rm -f "$TMP" "$BACKUP"
  exit 0
fi

if [ "$DRY" -eq 1 ]; then
  rm -f "$TMP" "$BACKUP"
  exit 0
fi

if [ "$YES" -ne 1 ]; then
  printf "Apply this change? [y/N] "
  read ANS || ANS=""
  case "$ANS" in
    y|Y|yes|YES) : ;;
    *) printf "skipped.\n"; rm -f "$TMP" "$BACKUP"; exit 0 ;;
  esac
fi

mv "$TMP" "$CLAUDE_MD" || { printf "failed to install: %s\n" "$CLAUDE_MD" >&2; exit 2; }
printf "Updated ~/.claude/CLAUDE.md. Backup at %s\n" "$BACKUP"

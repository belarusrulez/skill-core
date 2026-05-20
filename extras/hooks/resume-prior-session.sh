#!/bin/sh
# SessionStart:clear hook — emits the PRIOR session's UUID so the user can
# resume it, and (optionally) primes sc:up-skill to harvest reusable techniques
# from that prior session's transcript.
#
# Strategy: the hook payload's `session_id` is the NEW (post-clear) session,
# not what the user wants. So we scan the Claude Code transcript directory for
# the encoded project path and pick the most recently modified .jsonl whose
# basename is NOT the current session.
#
# POSIX sh only — no jq, no Python. Field names in the JSON payload are
# extracted with awk (`session_id`, `cwd` — verified empirically against
# Claude Code's SessionStart hook payload shape, May 2026).

set -eu

# ----- Read the JSON payload from stdin (line-buffered, all of it) -----
INPUT=$(cat)

# ----- POSIX json string extract: pull "<key>":"<value>" out of INPUT -----
# Handles \" and \\ inside the value. Returns empty if key not found.
json_str() {
  key="$1"
  printf "%s" "$INPUT" | awk -v key="$key" '
    BEGIN { needle = "\"" key "\"" }
    {
      s = $0
      i = index(s, needle)
      if (i == 0) next
      rest = substr(s, i + length(needle))
      m = index(rest, ":")
      if (m == 0) next
      rest = substr(rest, m + 1)
      # Skip leading whitespace
      sub(/^[[:space:]]+/, "", rest)
      # Expect leading quote.
      if (substr(rest, 1, 1) != "\"") next
      rest = substr(rest, 2)
      out = ""
      j = 1
      while (j <= length(rest)) {
        c = substr(rest, j, 1)
        if (c == "\\" && j < length(rest)) {
          nx = substr(rest, j + 1, 1)
          if (nx == "\"" || nx == "\\") { out = out nx; j += 2; continue }
        }
        if (c == "\"") break
        out = out c
        j += 1
      }
      print out
      exit
    }
  '
}

CUR=$(json_str session_id)
CWD=$(json_str cwd)

# Without a current session id we can't tell which jsonl to skip; bail silently.
[ -n "$CUR" ] || exit 0

# Derive the project-encoded dir name from the cwd. Claude Code stores
# transcripts under ~/.claude/projects/<cwd-encoded>/<session_uuid>.jsonl
# where <cwd-encoded> is the absolute path with '/' replaced by '-'.
# Verified empirically: `/Users/coding/Projects/skill-core` →
# `-Users-coding-Projects-skill-core` (one leading '-').
if [ -n "$CWD" ]; then
  enc=$(printf "%s" "$CWD" | sed 's|/|-|g')
  DIR="$HOME/.claude/projects/$enc"
else
  # Fallback: also try the payload's transcript_path (older format).
  TP=$(json_str transcript_path)
  if [ -n "$TP" ]; then
    DIR=$(dirname "$TP")
  else
    exit 0
  fi
fi

[ -d "$DIR" ] || exit 0

# Pick the most-recently-modified .jsonl that ISN'T the current session.
PREV=""
PREV_PATH=""
# Using ls -t (mtime desc) is portable enough; macOS BSD ls supports it.
for f in $(ls -t "$DIR"/*.jsonl 2>/dev/null); do
  bn=$(basename "$f" .jsonl)
  if [ "$bn" != "$CUR" ]; then
    PREV="$bn"
    PREV_PATH="$f"
    break
  fi
done

# POSIX json-string escape for emitting a systemMessage body.
# Escapes backslash, double-quote, and embedded newlines as \\, \", and \n.
json_esc() {
  printf "%s" "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | awk '
    BEGIN { first = 1 }
    {
      if (first) { printf "%s", $0; first = 0 } else { printf "\\n%s", $0 }
    }
  '
}

if [ -n "$PREV" ] && [ -n "$PREV_PATH" ] && [ -f "$PREV_PATH" ]; then
  # Prior session transcript exists → prime sc:up-skill, emit detailed message.
  mkdir -p "$HOME/.sc/up-skill"
  # Unconditional overwrite — existing content discarded by design.
  printf "%s\n" "$PREV_PATH" > "$HOME/.sc/up-skill/.pending-transcript"

  msg="Cleared. Resume prior session with:
  claude --resume $PREV

The prior session's transcript is saved at:
  $PREV_PATH

Run \`sc:up-skill\` against that transcript? Type \`yes\` as your next
message to harvest reusable techniques into new or updated skills.
Anything else (or just start your next task) skips harvesting."
  printf '{"systemMessage":"%s"}\n' "$(json_esc "$msg")"
elif [ -n "$PREV" ]; then
  # We have a prior UUID but no readable transcript — basic resume hint only.
  msg="Cleared. Resume prior session with:
  claude --resume $PREV"
  printf '{"systemMessage":"%s"}\n' "$(json_esc "$msg")"
fi

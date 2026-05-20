#!/bin/sh
# Stop hook — nudges the agent to consider running sc:up-skill after the
# session has accumulated substantial activity. Fires at most once per
# session, tracked via a marker file under ~/.sc/up-skill/nudged/.
#
# Heuristic: tool-use count >= SC_UPSKILL_NUDGE_AT (default 20).

set -eu

THRESHOLD="${SC_UPSKILL_NUDGE_AT:-20}"

INPUT=$(cat)
SID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty')
TP=$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty')

if [ -z "$SID" ] || [ -z "$TP" ] || [ ! -f "$TP" ]; then
  exit 0
fi

MARK_DIR="${SC_HOME:-$HOME/.sc}/up-skill/nudged"
mkdir -p "$MARK_DIR"
MARK="$MARK_DIR/$SID"
[ -f "$MARK" ] && exit 0

TOOLS=$(jq -r '
  select(.type=="assistant")
  | .message.content[]?
  | select(.type=="tool_use")
  | .name
' "$TP" 2>/dev/null | wc -l | tr -d ' ')

[ "${TOOLS:-0}" -ge "$THRESHOLD" ] || exit 0

touch "$MARK"

jq -nc --arg n "$TOOLS" '{
  systemMessage: ("Session has accumulated " + $n + " tool calls. Before /clear, consider running sc:up-skill to harvest any reusable techniques into new or updated skills. Skip if nothing felt reusable.")
}'

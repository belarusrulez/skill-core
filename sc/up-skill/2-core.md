---
name: sc:up-skill
description: Reflect on the current session and propose new skills (or updates to existing ones) for techniques worth keeping. Use when the user says "/sc:up-skill", "harvest skills", "did anything reusable come up", "make a skill from what we did", or when a Stop-hook system reminder suggests it after substantial session activity. The procedure inspects the agent's own active context — what the user asked for, what tools/commands were used, what novel recipes or fixes emerged — runs `sc:search` 3-axis against each candidate to detect overlap, then classifies each as `create`, `update`, or `skip`. Writes are delegated to `sc:crud` and never happen without explicit user approval. Must run in the same live session whose work it's reflecting on — once `/clear` wipes context the skill has nothing to look at.
user_invocable: true
---

# sc:up-skill — turn this session's work into skills

## Trigger

- User invokes the skill explicitly: `/sc:up-skill`, "harvest skills", "did anything reusable come up", "make a skill from what we did".
- A Stop-hook system reminder nudges you after the session crosses an activity threshold (many tool calls) and `/clear` is plausibly imminent. Run the skill **before** `/clear` is invoked — afterward the context is gone.

If the user invokes the skill in a session that's been trivial (a single question, a one-line edit, conversation-only Q&A), say so and stop. Don't fabricate candidates.

## What you analyze

Your own active context in this session. No file reads, no transcript paths — you already have everything the user has said, every tool call you made, every command output you saw. Walk back through the conversation in your head and pull the signal out.

Look for:

- **Tools or CLI binaries you invoked that no existing skill documents.** Example: the user pulled out a tool called `screwdriver` to inspect remote configs, no skill mentions it → strong candidate.
- **Multi-step shell pipelines that solved a generic problem.** Three or more commands chained to reach one outcome that wasn't obvious upfront.
- **Workflows combining two or more tools** to achieve a non-obvious result.
- **File-pattern recipes.** "For each Foo, do X then Y" — the kind of thing you'd want a manifest (`2-core.md`) to remind you of.
- **Hard-won fixes.** An error that took several attempts to resolve — the resolution itself is reusable knowledge.

Skip:

- Trivial edits, one-shot answers, conversation-specific debugging.
- Anything tightly coupled to a single project path or one user's secret.
- Refactors of code the skill author would never touch again.

## Procedure

1. **Enumerate candidates** from your own context. Aim for a short list (2–6). Don't pad.

2. **For each candidate, run `sc:search` 3-axis** to detect overlap with existing skills:

   ```sh
   sh ~/.sc/search/action "<literal phrase>" "<synonym/jargon>" "<intent/goal>"
   ```

   The same three-rephrasing rule as the global task-intake rule applies: different framings surface different skills.

3. **Classify each candidate** with one of the 7 Lifecycle proposals below.

4. **Present proposals as a flat list** to the user. One bullet each, marked with the bracketed category. Ask which to act on. **Never write or modify anything without explicit user confirmation.**

5. **On approval, delegate to `sc:crud`:**

   - `[create]` → `sh ~/.sc/crud/action collision-check <dirname>` → if clear, `sh ~/.sc/crud/action scaffold <target-root>/<dirname>` → edit the generated `2-core.md` (and `0-findings.md`) to capture the technique.
   - `[update]` → open the existing manifest (`2-core.md` or legacy `SKILL.md`), append/refine the relevant section.
   - `[promote]` / `[demote]` → `sh ~/.sc/crud/action promote <skill-dir> <from> <to>` / `sh ~/.sc/crud/action demote <skill-dir> <from> <to>`.
   - `[cleanup]` / `[refactor]` → apply your `Edit` tool calls directly to the affected tier files. List every Edit operation explicitly (old/new strings) in the proposal **before** applying.
   - Always finish each with `sh ~/.sc/crud/action validate <skill-dir>`, then `sh ~/.sc/search/action reindex --full` (the search action also auto-reindexes on next invocation).

## Lifecycle proposals

For each candidate, pick exactly one category. The bracketed token is the literal prefix for the proposal line.

- **`[create]`** — no existing skill covers this. Propose a new skill: `name`, `description`, target root.
- **`[update]`** — an existing skill exists and the candidate adds new technique/wording. Propose a delta to that skill's manifest.
- **`[promote]`** — an existing skill already has an `0-findings.md` or `1-inflight.md` entry on this topic that has matured; propose promoting it forward (0→1, 1→2, 0→2).
- **`[demote]`** — an existing skill's `2-core.md` body contains a passage that's actually still hypothesis-grade; propose demoting it back to inflight or findings.
- **`[cleanup]`** — a small, targeted change inside one tier file (typo fix, broken link, outdated path). LLM-driven inline `Edit` calls; NOT a new `sc:crud` subcommand. The proposal MUST list every Edit operation explicitly (old_string / new_string pairs) before any change is applied.
- **`[refactor]`** — a larger restructure inside one or more tier files (reorder sections, merge headings, split a section). Same as `[cleanup]`: inline `Edit` calls, list every operation explicitly first.
- **`[skip]`** — the candidate is already fully covered, was one-shot, or is project-specific. Mention briefly, no action.

### Skip — sessions that look like one-off multi-aspect work

Sessions where the agent ran multiple `sc:search` blocks across distinct aspects — that's intended usage, not a meta-skill candidate. A session is not "skill-worthy" just because it used the search tool a lot.

### Note on `0-findings.md` semantics

`0-findings.md` is conceptually **append-only with no temporal ordering**. Future tools (and prompts) MUST NOT rely on time headers, dates, or "most recent" ordering — readers should treat it as an unordered set of observations.

## Transcript mode

The skill can be invoked with a transcript-path argument:

```sh
/sc:up-skill /path/to/some-session.jsonl
```

If the first argument looks like a path to a `.jsonl` file:

1. Use the `Read` tool to load that file.
2. Extract every `user`, `assistant`, and `tool_use` block from the JSON events.
3. Treat the extracted content as the "session context" you'd otherwise have from the live conversation.
4. Continue with the standard proposal flow (steps 1–5 above).

If the path doesn't exist, stop and emit `transcript not found at <path>`.

### `.pending-transcript` consumption

The optional Claude Code `SessionStart:clear` hook (see `extras/hooks/resume-prior-session.sh`) writes the prior session's transcript path to `~/.sc/up-skill/.pending-transcript` after `/clear`. When `/sc:up-skill` is invoked next:

- If `~/.sc/up-skill/.pending-transcript` exists AND the user's first message is **exactly** `yes` (case-insensitive, whitespace-trimmed):
  1. **Read the file contents into a variable FIRST.**
  2. **Unlink the file IMMEDIATELY** after the read (`rm -f ~/.sc/up-skill/.pending-transcript`).
  3. Then process the transcript content from the variable.

  This read-then-unlink ordering matters: if processing fails mid-way, we don't want to leave the file behind to trigger spurious harvests on the next session.

- If `~/.sc/up-skill/.pending-transcript` exists AND the user's first message is **anything else** (including "no", "skip", or an actual task request):
  - Delete the file (`rm -f ~/.sc/up-skill/.pending-transcript`).
  - Proceed with the user's actual request. **Do NOT read the transcript file at all**, and do not perform any harvest.

## Output contract

End with a one-line-per-proposal summary marked with final status:

```
[created]   ops:screwdriver-inspect → /Users/me/skills/ops-screwdriver-inspect
[updated]   sc:search                → added doctor-mode finding
[promoted]  s:commit                 → 0-findings → 2-core (squash-then-amend recipe)
[cleaned]   merge:conflict-resolver  → fixed broken link
[skipped]   bash xargs find          → already covered
```

## Anti-patterns

- Reading the session's `.jsonl` from a guessed path — only do this when **explicitly** invoked with a path argument or via the `.pending-transcript` mechanism above.
- Auto-creating a skill without user confirmation.
- Proposing a skill for a workflow that ran only once and looked one-off.
- Capturing project-specific paths or secrets in a skill.
- Skipping `sc:search` before proposing a `[create]` — leads to duplicates.
- Treating `0-findings.md` as ordered or time-indexed — it isn't.

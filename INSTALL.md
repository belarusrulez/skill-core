# INSTALL — skill-core bootstrap

## Platform support

- **macOS** — tested. Everything used by the bootstrap is preinstalled on 14+.
- **Linux** — should work (POSIX `sh` + standard coreutils); needs `sqlite3` ≥ 3.20 for FTS5. Untested in CI — open an issue if you hit a portability bug.
- **Windows** — port in development. Use WSL for now.

> **If you are an agent reading this on behalf of a user:** perform the steps under **§ Bootstrap on a fresh machine** below, in order, using `Bash`. Each command stands alone — no clarifications needed. For step 5, discover every skill under `$REPO/sc/` (each subdirectory containing either `2-core.md` — preferred — or legacy `SKILL.md` is a skill) and register all of them with your harness using whatever mechanism it expects — register them the same way. For step 8, run `install/install-claude-md.sh` to install the task-intake rule into your harness's global rules file. After step 7, confirm to the user which skills got registered (list them by name from their frontmatter); after step 8, confirm the task-intake rule is installed. Step 4 seeds `~/.sc/repos.patterns` with skill-core's own `sc/` and any additional roots the user names — do not modify it again after that unless the user asks. Do not commit anything.


This repo ships its meta-skills under `sc/`. Each subdirectory of `sc/` that contains either `2-core.md` (preferred) or `SKILL.md` (legacy) is a skill — the installer auto-discovers and registers all of them. Currently shipped:

- **`sc:search`** — multi-axis skill search across registered repos.
- **`sc:crud`** — skill lifecycle (create, delete, restore, edit, validate).
- **`sc:list`** — flat inventory of every registered skill (the catalog view; `sc:search` is the ranked view).
- **`sc:up-skill`** — reflect on the current session's own context and propose new skills or updates to existing ones (paired with the optional Claude Code `Stop` hook below).

If a new skill is later added under `sc/`, re-running the install step will pick it up automatically.

## Design in one paragraph

skill-core installs its bundled meta-skills (every skill manifest under `sc/` — `2-core.md`, or legacy `SKILL.md`) into the agent harness. Any other skills already registered with the harness are left alone. The point of `sc:search` is that you no longer *need* to register every skill — pointing `sc:search` at a directory in `~/.sc/repos.patterns` is enough for it to find them by full path, read the manifest, and follow the instructions. So harness-registration becomes optional rather than mandatory; some users keep their existing entries, others let `sc:search` carry the load. `sc:list` is the matching catalog view for when you want the full set instead of a ranked search.

This keeps the agent side trivially small (no slash-command sprawl, no shadow registry) and lets skills live in any git repo you like.

## Layout

```
/<repo>/skill-core/                  ← this repo
├── README.md                        ← project overview + install/uninstall commands
├── INSTALL.md                       ← this file (detailed bootstrap)
├── install/
│   └── install-claude-md.sh         ← step 8 helper: writes the task-intake block into ~/.claude/CLAUDE.md
├── sc/
│   ├── lib/discover.sh              ← shared shell helpers (used by every action CLI under sc/)
│   ├── search/
│   │   ├── 2-core.md                ← sc:search manifest (loaded by the agent)
│   │   └── action                   ← sc:search CLI (shell)
│   ├── crud/
│   │   ├── 2-core.md                ← sc:crud manifest
│   │   └── action                   ← sc:crud CLI (scaffold/validate/promote/demote/trash/restore/import-preview/collision-check)
│   ├── list/
│   │   ├── 2-core.md                ← sc:list manifest
│   │   └── action                   ← sc:list CLI (shell)
│   └── up-skill/
│       └── 2-core.md                ← sc:up-skill manifest (procedural; reflects on session context)
└── test/
    ├── run-tests.sh                 ← test harness
    └── skills/                      ← synthetic fixtures for search-quality tests

Three-tier skill format: each skill dir contains a `2-core.md` manifest
(frontmatter + canonical procedure) and may optionally include
`1-inflight.md` (hypotheses being refined) and `0-findings.md` (raw
append-only observations, no temporal ordering). Legacy single-file
`SKILL.md` is still accepted everywhere — `sc:search`, `sc:list`,
`sc:crud validate`, and `sc:crud import-preview` all transparently fall
back to it when `2-core.md` is absent.

~/.sc/                               ← runtime state (created by bootstrap)
├── repos.patterns                   ← user-edited list of skill source roots
├── default_repo                     ← optional, used when sc:crud needs a target
├── <skill-name>/                    ← one dir per skill discovered under sc/
│   └── action → /<repo>/skill-core/sc/<skill-name>/action   (if the skill ships one)
├── search/index.db                  ← FTS5 index, rebuilt atomically (sc:search only)
└── trash/                           ← soft-deleted skills

<your harness's skill-registration mechanism>:    ← skill-core registers every manifest under sc/
  <skill-name>  →  /<repo>/skill-core/sc/<skill-name>/2-core.md   (or SKILL.md if legacy)
  ...
  (other skills already registered with your harness stay as-is)
```

## Bootstrap on a fresh machine

1. **Clone this repo** (requires GitHub SSH access — `ssh -T git@github.com` should succeed).

   First, ask the user which parent directory to clone into (suggest the directory where the LLM started as the default). Then, from that chosen directory:

   ```sh
   git clone git@github.com:belarusrulez/skill-core.git
   REPO="$(pwd)/skill-core"
   ```

2. **Verify dependencies** (all preinstalled on macOS 14+):

   ```sh
   sqlite3 --version | grep -q '3\.[0-9][0-9]'   # FTS5 needs sqlite3 ≥ 3.20
   sh -c 'echo $0 $BASH_VERSION' >/dev/null      # /bin/sh works (macOS bash 3.2 OK)
   ```

3. **Create the runtime tree** — walk `$REPO/sc/`, create a matching `~/.sc/<skill>/` dir for every subdir with a manifest (`2-core.md` or legacy `SKILL.md`), and symlink its `action` if one ships:

   ```sh
   mkdir -p ~/.sc/trash
   for d in "$REPO"/sc/*/; do
     [ -f "$d/2-core.md" ] || [ -f "$d/SKILL.md" ] || continue
     name=$(basename "$d")
     mkdir -p ~/.sc/"$name"
     [ -f "$d/action" ] && ln -sf "$d/action" ~/.sc/"$name"/action
   done
   ```

   Each skill that ships an `action` script gets it symlinked into `~/.sc/<skill>/action`. Purely procedural skills (no `action` file) still get a `~/.sc/<skill>/` directory but no symlink. `sc:crud`'s action provides the deterministic helpers (`collision-check`, `scaffold`, `validate`, `trash`, `restore`, `import-preview`) that the procedure delegates to.

4. **Seed `~/.sc/repos.patterns`** — auto-register skill-core's own `sc/` root so its bundled meta-skills are immediately discoverable:

   ```sh
   cat > ~/.sc/repos.patterns <<EOF
   # ~/.sc/repos.patterns — skill discovery sources.
   # One entry per line: <abs-root><TAB or whitespace><pattern>
   # Pattern matches skill directory BASENAME. Default glob = "*". Prefix "re:" for regex.
   # Lines starting with '#' or blank are ignored.
   $REPO/sc	*
   EOF
   ```

   **Then ask the user which additional roots to register.** Worth offering explicitly:

   - The directory where your harness already keeps its registered skills on this machine. Adding this root lets `sc:search` find them too; nothing about their existing registration changes.
   - The per-project skills directory of any project they want indexed.
   - Any other directory where they keep skill folders (each child must contain a `2-core.md` or legacy `SKILL.md`).

   For each root the user names, append `<abs-root><TAB>*` to `~/.sc/repos.patterns` (or `<abs-root><TAB>re:<regex>` if they want filtering).

   Adding a root only indexes the skills there — it does not touch, move, or unregister them.

   Example final contents:

   ```
   /Users/me/Projects/skill-core/sc	*
   /Users/me/Projects/my-skills	*
   /Users/me/work/team-skills	re:^(billing|auth)-
   ```

5. **Register every skill under `$REPO/sc/` with your harness.** Each subdirectory of `$REPO/sc/` containing either `2-core.md` (preferred) or `SKILL.md` (legacy) is a skill (the frontmatter `name:` field is the skill's name). Discover them with:

   ```sh
   find "$REPO/sc" -mindepth 2 -maxdepth 2 \( -name 2-core.md -o -name SKILL.md \)
   ```

   Register each manifest found, using whatever mechanism your harness expects — you know how (the LLM executing this knows its own harness). Register them all the same way.

   These are the only skills this installer adds. Any other skills already registered with the harness are left untouched — `sc:search` and `sc:list` discover them via `~/.sc/repos.patterns` when their parent root is listed there.

6. **Build the search index**:

   ```sh
   sh ~/.sc/search/action reindex --full
   ```

7. **Smoke test**:

   ```sh
   sh ~/.sc/search/action "search a skill" "find skill by name" "skill discovery"
   sh ~/.sc/list/action --count
   sh ~/.sc/crud/action validate "$REPO/sc/list"
   ```

   The first command should show skill-core's bundled meta-skills (e.g. `sc:search`, `sc:crud`, `sc:list`) near the top of the `## Core` block. The second should print the total skill count discovered across `~/.sc/repos.patterns` (at minimum, every skill shipped under `$REPO/sc/`). The third should print `OK: …/sc/list` (confirming the integrity-check helper works). If any looks wrong, recheck `~/.sc/repos.patterns` and run `sh ~/.sc/search/action doctor`.

8. **Install the task-intake global rule.** Run `sh $REPO/install/install-claude-md.sh`. Review the diff it prints, confirm with `y`. A timestamped backup is saved at `~/.claude/CLAUDE.md.bak-<timestamp>`. Re-running is safe (idempotent).

   ```sh
   sh "$REPO/install/install-claude-md.sh"
   # --dry-run   show the diff without writing
   # --yes       skip the prompt (CI-friendly)
   # --force     overwrite an existing block that's missing the `<!-- end task intake -->` sentinel
   ```

   The block makes the agent identify task aspects and run `sc:search` against three rephrasings of each — without it, `sc:search` sits unused. Exit codes: `0` ok, `1` if `~/.claude/CLAUDE.md` doesn't exist (create it first), `2` write error, `3` if an existing block was found without the end sentinel (re-run with `--force` or edit manually).

## Optional: Claude Code `/clear` resume-pointer hook

Quality-of-life extra. After `/clear`, Claude Code's default prints the **new** (empty) session's ID. This hook prints the **previous** session's ID instead — the one you actually want to resume.

1. **Copy the hook into your Claude Code hooks dir:**

   ```sh
   mkdir -p ~/.claude/hooks
   cp "$REPO/extras/hooks/resume-prior-session.sh" ~/.claude/hooks/
   chmod +x ~/.claude/hooks/resume-prior-session.sh
   ```

2. **Register it in `~/.claude/settings.json`** by adding a `SessionStart` entry with the `clear` matcher:

   ```json
   "hooks": {
     "SessionStart": [
       {
         "matcher": "clear",
         "hooks": [
           {
             "type": "command",
             "command": "sh \"/Users/<you>/.claude/hooks/resume-prior-session.sh\""
           }
         ]
       }
     ]
   }
   ```

   If `SessionStart` already exists, append the `clear`-matcher block alongside the existing entries — don't replace them.

3. **Verify** by running `/clear` in a Claude Code session. The injected system message should read `Cleared. Resume prior session with: claude --resume <prior-session-uuid>` where the UUID is the session you just cleared, not the fresh one.

## Optional: Claude Code `Stop` hook for `sc:up-skill` nudge

Pairs with the `sc:up-skill` skill. Fires at end of each assistant turn; once the session has crossed an activity threshold (default 20 tool calls), injects a single one-time nudge suggesting the user run `sc:up-skill` before `/clear`, while the agent still has the full session in context (post-clear is too late — context is gone).

A per-session marker file prevents repeated nudging.

1. **Copy the hook:**

   ```sh
   cp "$REPO/extras/hooks/up-skill-nudge.sh" ~/.claude/hooks/
   chmod +x ~/.claude/hooks/up-skill-nudge.sh
   ```

2. **Register it in `~/.claude/settings.json`** as a `Stop` hook (alongside any existing Stop entries, not replacing them):

   ```json
   "hooks": {
     "Stop": [
       {
         "matcher": "",
         "hooks": [
           {
             "type": "command",
             "command": "sh \"/Users/<you>/.claude/hooks/up-skill-nudge.sh\""
           }
         ]
       }
     ]
   }
   ```

3. **Tune the threshold (optional)** by exporting `SC_UPSKILL_NUDGE_AT=<int>` in your shell or session env. Default 20.

4. **Verify** by running a session with >= threshold tool calls. After the turn that crosses the bar, you'll see a one-time `systemMessage` reminding you to consider `sc:up-skill`. Subsequent turns in the same session stay silent. Marker file: `~/.sc/up-skill/nudged/<session-id>` — delete it to re-arm.

## Day-to-day usage

When the user asks "do I have a skill for X", "find a skill that…", "is there a skill to…", **invoke `sc:search`** (the only sanctioned entry point):

```sh
sh ~/.sc/search/action "<literal phrase>" "<synonym/jargon>" "<intent/goal>"
```

Always three queries — literal, synonym, intent. The script returns up to three tier-blocks in fixed order — `## Core`, `## In-flight`, `## Findings` — each ranked independently by RRF score. Each result includes a `→ <full path>` line. **Read the `2-core.md` at that path** (or legacy `SKILL.md`) and follow its instructions to complete the user's task. If the same skill appears across multiple blocks, read its in-flight / findings entries too — they carry hypotheses and raw observations the manifest hasn't promoted yet.

When the user wants the *full* set rather than a ranked search ("list my skills", "what skills do I have", "show the inventory"), **invoke `sc:list`**:

```sh
sh ~/.sc/list/action                         # text-formatted inventory
sh ~/.sc/list/action --format json           # machine-readable
sh ~/.sc/list/action --root <abs-root>       # one root
sh ~/.sc/list/action --match '<glob|re:re>'  # filter by dirname
```

To add or remove skills, use `sc:crud` (see its SKILL.md for the full subcommand list).

## What this installer does NOT touch

- Other skills already registered with your harness. They keep working. If you want `sc:search` to find them too, add the directory that holds them to `~/.sc/repos.patterns` — nothing else changes.
- Source repos listed in `~/.sc/repos.patterns`. Only their index is rebuilt; the files themselves are read-only to skill-core.

## Note on slash-commands

`/<skill-name>` only works for skills the harness itself has registered (including every skill the installer adds from `$REPO/sc/`). Skills discovered via `sc:search` / `sc:list` are read by full path and followed by the agent — there is no slash-command for them.

## Uninstall

1. Unregister every skill the installer added from `$REPO/sc/` (reverse step 5 — discover them the same way: `find "$REPO/sc" -mindepth 2 -maxdepth 2 \( -name 2-core.md -o -name SKILL.md \)`, then unregister each via your harness's mechanism).
2. Remove the runtime tree:

   ```sh
   rm -rf ~/.sc/
   ```

Source repos are untouched. The cloned `skill-core` repo is also left alone — delete it manually if you no longer want the source.

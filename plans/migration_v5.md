# Green-field build — sc:format-v5 (skill-core)

Status: awaiting user read + approval. Migration Engineer halted.

---

## 1. Goal

Build a parallel v5 skill system in **`sc-v4/`** next to the existing `sc/`. Old code stays running. New code is tested independently. When v5 passes acceptance + smoke test, do a **cutover commit** that swaps the directories:

```
sc/        → sc-legacy/      (preserved as reference; removed next cycle)
sc-v4/     → sc/             (becomes the live system)
test/skills/   → test/skills-legacy/   (preserved one cycle)
test/skills-v4/ → test/skills/         (becomes the live fixture corpus)
```

The v5 system implements the 10-tier chunked model with `~/.sc/<skill>/` overlay and the promote-only-canonical invariant, as designed in v4.2. The build is net-new file creation — no `SKILL.md` files are touched, no existing tests change.

Sequence:
- **Build commit:** lands all v5 code + a hand-authored fixture set + v5 tests under a new harness section. ~600-800 lines.
- **Cutover commit:** mechanical `git mv` rename of directories + harness path updates + INSTALL.md/README.md path updates. ~30-50 lines.

## 2. Hard constraints

(Same as v4: POSIX sh, sqlite3+awk+macOS-stock binaries, no daemons, CLI surface freeze. The constraints apply to the v5 codebase; the v3 codebase remains as-is.)

One new constraint: **build commit must not break any existing test.** `test/run-tests.sh` (the v3 harness) keeps passing throughout the build phase because the v5 code lives at different paths. The v5 tests live in a new harness section (`test/run-tests-v4.sh` OR a new `§9` section in the same harness — see §3.10 below).

## 3. File-level deliverables

Note: paths here are PRE-cutover. After the cutover commit, `sc-v4/` becomes `sc/` and `test/skills-v4/` becomes `test/skills/`.

### 3.1 `sc-v4/lib/discover.sh` (NEW)

Walks BOTH:
1. **Registered roots** from `~/.sc/repos.patterns`. A directory in a registered root is a skill iff it contains `meta.md` at its root. (NO legacy `SKILL.md` support in v5's indexer — see §3.0 decision below.)
2. **Overlay root** `~/.sc/`. A directory under `~/.sc/<name>/` is a skill iff it contains `meta.md`, AND `<name>` is not in the reserved set `{trash, search, up-skill, crud, list, repos.patterns, default_repo}`.

```sh
sc_v4_discover_skills() {
  # Registered roots
  for root_e in $(parse_patterns | ...); do
    find "$root_e" -type f -name meta.md 2>/dev/null \
      | while read p; do dirname "$p"; done
  done
  # Overlay root
  if [ -d "$HOME/.sc" ]; then
    find "$HOME/.sc" -maxdepth 2 -type f -name meta.md 2>/dev/null \
      | while read p; do
          d=$(dirname "$p")
          name=$(basename "$d")
          case "$name" in
            trash|search|up-skill|crud|list|repos.patterns|default_repo) continue ;;
            *) printf "%s\n" "$d" ;;
          esac
        done
  fi
}
```

Dedupe at directory level.

### 3.2 `sc-v4/search/action` (NEW)

#### Schema

```sql
CREATE VIRTUAL TABLE chunks USING fts5(
  skill_name, skill_dir UNINDEXED,
  tier UNINDEXED,
  chunk_path UNINDEXED,
  description, content,
  tokenize='unicode61'
);
```

- `skill_name` (indexed) = frontmatter `name:` field.
- `skill_dir` (unindexed) = absolute path to the skill's directory.
- `tier` (unindexed) = `'0'`..`'9'` as TEXT; cast to REAL for averaging.
- `chunk_path` (unindexed) = absolute path to the chunk file.
- `description` (indexed) = skill-level description from frontmatter; replicated on every chunk row from the skill.
- `content` (indexed) = the chunk file body.

**Origin signal derived from `chunk_path`:** `LIKE '$HOME/.sc/%'` → overlay; else → registered.

**bm25 weight tuple:** verify empirically. With 3 indexed columns (`skill_name`, `description`, `content`), the call is `bm25(chunks, 10, 5, 4)` — if FTS5 requires N weights for N indexed columns. Test on a small fixture before locking. If FTS5 wants 4 weights instead (legacy 4-tuple convention), use `(10, 0, 5, 4)` with a placeholder. Document the choice in a code comment.

#### `compute_skills_hash`

Hash inputs:
1. Schema DDL byte-for-byte (incl. tokenize clause).
2. Per skill (both registered + overlay): `meta.md` path + content.
3. Per chunk: chunk path + content for every chunk file under each skill's `0/`..`9/` subdirs (both registered + overlay).

Any change to schema, any chunk content, any `meta.md` content, OR addition/removal of an overlay skill triggers reindex.

#### `cmd_search` — aggregation by `skill_name`

Per-axis FTS5 MATCH, top-K=5 cap per axis, RRF k=10 (unchanged from v3 semantics at the chunk level).

Aggregation:
```sql
SELECT
  skill_name,
  -- prefer registered skill_dir for the → path display
  COALESCE(
    MIN(CASE WHEN chunk_path NOT LIKE '$HOME/.sc/%' THEN skill_dir END),
    MIN(skill_dir)
  ) AS skill_dir,
  MIN(description) AS description,
  AVG(CAST(tier AS REAL)) AS avg_tier,
  GROUP_CONCAT(tier || ':' || CASE WHEN chunk_path LIKE '$HOME/.sc/%' THEN 'ovl' ELSE 'reg' END, ',') AS tier_origin_list,
  COUNT(*) AS chunk_hits
FROM (... per-axis matched rows ...)
GROUP BY skill_name
ORDER BY score DESC, avg_tier ASC, skill_name ASC;
```

`avg_tier` = unweighted mean across matched chunks. `hits=[N:k, ...]` distribution. `score` = RRF sum across axes (raw, no tier multiplier).

#### `--format=text` output

Single ranked list, one row per `skill_name`:

```
  <skill-name>   avg_tier=<F.F>  hits=[<tier>:<count>, ...]  axes=<N> score=<F.FFFF>  origin=<reg|ovl|mix>
                 "<description-truncated-to-70>"
                 → <skill_dir>   (overlay: ~/.sc/<skill-name>/)
```

The `(overlay: ...)` line appears only when `origin=ovl` or `mix` AND `overlay_dir != skill_dir`. Empty result → `no skills matched.` + exit 1.

Sort: score DESC, avg_tier ASC, skill_name ASC.

#### `--format=tsv`

Schema: `skill_dir\tskill_name\tdescription\tavg_tier\thits\torigin\toverlay_dir\taxes\tscore`

One row per skill_name. `overlay_dir` is empty for `reg`-only skills.

#### `--format=json`

```json
{"results": [
  {"skill_dir":"…", "skill_name":"git:rebase", "description":"…",
   "avg_tier":2.3333,
   "hits":[{"tier":0,"count":2,"origin":"reg"},{"tier":9,"count":1,"origin":"ovl"}],
   "origin":"mix", "overlay_dir":"/Users/coding/.sc/git-rebase",
   "axes":3, "score":0.27},
  ...
]}
```

### 3.3 `sc-v4/crud/action` (NEW)

Subcommands: `scaffold, validate, trash, restore, import-preview, collision-check`. NO `promote`/`demote` (those live in sc:up-skill).

#### `scaffold [<target-dir>]`

Path resolution:
- Omitted OR bare-name (no `/`) → `~/.sc/<name>/`.
- Absolute path → that path.

Creates `<root>/meta.md` (frontmatter + body stub) + empty `<root>/9/`. **Does NOT create `0/`** (promote-only-canonical: tier 0 dirs created on demand when chunks promote there).

`meta.md` template:
```markdown
---
name: <skill-name>
description: <one-line description>
user_invocable: false
---

# <skill-name>

<one-line description repeated as prose>
```

#### `validate <skill-dir>`

Passes if `meta.md` exists with valid frontmatter (must have `name:` and `description:`). Warns (NOT fails) on:
- chunk files in subdirs that aren't `0`..`9`.
- empty chunk files.

#### `trash <skill-name>` / `restore <skill-name>`

By skill-name, NOT by skill-dir. Looks up `~/.sc/<skill-name>/` and moves it to `~/.sc/trash/<skill-name>-<timestamp>/`. Refuses on registered-only skills with diagnostic `"<skill-name> has no overlay content; registered location is not trashable from sc:crud"`.

#### `import-preview <root>`

Walks `<root>` for `meta.md` files. TSV output: `path\tname\tdescription\tchunks\ttiers\torigin`.

#### `collision-check <name>`

Checks if any other registered or overlay skill already uses `<name>`. Exit 0 if unique; non-zero if collision detected.

### 3.4 `sc-v4/list/action` (NEW)

Output (TSV by default): `skill_name\tdirname\tdescription\tskill_dir\tchunks\ttiers\torigin\toverlay_dir`.

One row per skill. Existing fields plus `chunks` (total count across tier dirs), `tiers` (comma-separated tiers present), `origin` (`reg`/`ovl`/`mix`), `overlay_dir` (`~/.sc/<name>/` if overlay exists, else empty).

### 3.5 `sc-v4/up-skill/meta.md` + `sc-v4/up-skill/0/procedure.md` (NEW)

`meta.md` carries frontmatter (name=`sc:up-skill`, description, user_invocable=true).

`0/procedure.md` contains the full procedure body. Sections (full content per v4.2 §3.5):

- `## Trigger` — when sc:up-skill is invoked.
- `## What you analyze` — live context analysis.
- `## Skip:` — what NOT to harvest (incl. multi-aspect search sessions).
- `## Transcript mode` — `.pending-transcript` consumption + read-then-unlink ordering.
- `## Overlay-write semantics` — promote-only-canonical invariant; all writes go to `~/.sc/<skill>/`; never touch registered chunks.
- `## Lifecycle proposals` — 7-category procedure (`[create]/[update]/[promote]/[demote]/[cleanup]/[refactor]/[skip]`) with tier-9-only landing for `[create]` and `[update]`.
- `## Auditable surgery for [cleanup] and [refactor]` — show explicit edits before applying.
- `## Chunk filename conventions` — descriptive names, no numeric prefixes.
- `## Chunks are append-only sets, no temporal ordering` — framing.

### 3.6 `sc-v4/search/0/skill.md` (NEW)

`meta.md` + `0/skill.md`. The `0/skill.md` chunk explains:
- How to invoke sc:search with 3 axes.
- The `### When and how often to search` section (per-aspect + on-the-fly + worked examples).
- The `### How to read search output` section (`origin=` field + `avg_tier` semantics).

### 3.7 `sc-v4/crud/meta.md` + `sc-v4/crud/0/skill.md` (NEW)

Document the subcommands. No promote/demote.

### 3.8 `sc-v4/list/meta.md` + `sc-v4/list/0/skill.md` (NEW)

Document the columns including `origin` and `overlay_dir`.

### 3.9 `test/skills-v4/` (NEW — hand-authored fixture set)

**Decision: hand-author 10-12 v4-format fixtures, NOT copy-migrate all 78.** Reason: we don't need 78 to validate the v5 system; we need representative coverage.

Hand-authored fixtures should cover:
- A single-chunk-at-tier-0 skill.
- A multi-chunk-at-tier-0 skill (e.g. 3 chunks).
- A skill with chunks at multiple tiers (e.g. tiers 0, 3, 9).
- A skill with ONLY tier-9 chunks (simulates a brand-new overlay skill).
- A skill with `tier=findings` content overlapping a `tier=core` skill's topic.
- 2-3 "neighbor" skills for adversarial-type discrimination tests.
- Coverage across plausible domains: git, dev tools, data, infra.

Total: ~10-12 fixture skills, ~20-30 chunk files.

(The 78-fixture corpus from the old `test/skills/` stays in place during build. Not migrated. After cutover, deleted in the next-cycle cleanup commit.)

### 3.10 Test harness

**Recommend Option A:** Add new section `§9` to existing `test/run-tests.sh`. v3 tests in §1-§8 keep passing against v3 code at `sc/`; new tests in §9 run against v5 code at `sc-v4/` and fixtures at `test/skills-v4/`.

Test list for `§9` (the v5 section):

#### Discovery / format
- **T-200**: scaffold (bare-name) creates `meta.md` + empty `9/` under `~/.sc/<name>/`. NO `0/` created. NO `SKILL.md` created. NO file written outside `~/.sc/`.
- **T-201**: scaffold (absolute path) creates `meta.md` + empty `9/` at that path. NO `0/`.
- **T-202**: validate passes on `meta.md`-only skill (no chunks yet).
- **T-203**: validate warns on out-of-range tier subdir (e.g. `<skill>/12/foo.md`).
- **T-205**: search indexes chunks across all tier dirs (0..9); output aggregates by skill_name.
- **T-206**: search emits ONE row per skill_name in text mode AND tsv mode (multi-chunk skill = one output row).
- **T-207**: tsv schema columns match §3.2 spec exactly. json schema matches §3.2 spec exactly.

#### Two-storage-roots semantics
- **T-208**: skill with chunks in registered root only → `origin=reg`, `overlay_dir` empty.
- **T-209**: skill with chunks in overlay only → `origin=ovl`, `skill_dir` = overlay path.
- **T-210**: skill with chunks in both → `origin=mix`, `skill_dir` = registered path, `overlay_dir` populated. `hits` array shows per-origin tier counts.

#### avg_tier + hits
- **T-215**: skill with chunks in tiers 0, 3, 9 (1 each) → `avg_tier=4.0` (= (0+3+9)/3), `hits=[0:1, 3:1, 9:1]`.
- **T-216**: `avg_tier` is unweighted by RRF score — 2 tier-0 chunks + 1 tier-9 chunk matching → `avg_tier=3.0` regardless of which scored higher.
- **T-217**: tie-break — equal `score` → lower `avg_tier` sorts first.
- **T-218**: empty result → `no skills matched.` + exit 1.

#### Lifecycle (structural — sc:up-skill is procedural, no behavioral tests)
- **T-213** (structural): `sc-v4/up-skill/0/procedure.md` contains all 7 lifecycle categories AND the promote-only-canonical invariant statement.
- **T-214** (structural): `sc-v4/up-skill/0/procedure.md` documents the `.pending-transcript` consumption rules (path-arg detection + read-then-unlink ordering + delete-if-not-yes branch).

#### Schema fingerprint
- **T-148**: schema-bump forces rebuild. Edit DDL string, invoke; assert hash differs, reindex triggered, new schema visible via `PRAGMA table_info(chunks)`.

#### Reserved
- T-219..T-239: reserved for follow-up cycles.

#### Harness performance
- Total runtime including §1-§8 (old) + §9 (new) < 60s.

### 3.11 `extras/hooks/resume-prior-session.sh`

UNCHANGED from v3.1 work-in-flight. Already exists in the working tree.

### 3.12 `install/install-claude-md.sh`

UNCHANGED from v3.1 (v2 user-approved HEREDOC). Lands in the build commit, not the cutover commit.

### 3.13 `INSTALL.md` updates (in the BUILD commit)

Add a new section `## v4 system (build phase)` BEFORE the existing install instructions noting the parallel build.

### 3.14 `README.md` (in the BUILD commit)

Add a one-paragraph note about the parallel build. Bulk update happens in the cutover commit.

## 4. Frozen surface (for v5 code)

Same as v4.2: subcommands, flags, exit codes, tsv/json/text schemas. Applies to the new code in `sc-v4/`; the old code's surface is unchanged.

## 5. Falsifiable acceptance

Build commit accepted iff ALL hold:

1. **No regression in old tests:** every test in T-01..T-127 (existing harness §1-§8) still passes — because the old code at `sc/` is untouched.
2. **New tests pass:** T-148, T-200..T-218 in the new §9 all pass.
3. `sh sc-v4/crud/action validate <skill-dir>` exits 0 on every fixture in `test/skills-v4/`.
4. `sh sc-v4/crud/action validate sc-v4/search`, `sc-v4/crud`, `sc-v4/list`, `sc-v4/up-skill` all exit 0.
5. Total harness runtime < 60s.
6. No new package dependencies; POSIX sh + sqlite3 + awk + macOS-stock binaries only.
7. **Old code byte-identical:** `git diff sc/ test/skills/ test/run-tests.sh` shows ONLY additions of the new `--section` flag (if Option A) — no semantic changes to existing assertions or fixture files.

## 6. Cutover spec (separate commit)

After build commit lands + smoke test passes + (optionally) user acceptance:

1. `git tag pre-v5-cutover` — preserves the pre-cutover state for rollback.
2. `git mv sc sc-legacy`
3. `git mv sc-v4 sc`
4. `git mv test/skills test/skills-legacy`
5. `git mv test/skills-v4 test/skills`
6. Update `test/run-tests.sh`: remove the §9 distinction.
7. Update `INSTALL.md`: remove the "v4 system (build phase)" section.
8. Update `README.md`: reflect v4 as the live system.

Commit message:
```
feat: cutover to v4 chunked skill format

- sc/ → sc-legacy/ (preserved one cycle for reference + rollback)
- sc-v4/ → sc/ (v4 becomes live)
- test/skills/ → test/skills-legacy/
- test/skills-v4/ → test/skills/
```

### Cutover acceptance

1. After `git mv` swaps, ALL tests in `test/run-tests.sh` still pass.
2. `sh sc/crud/action validate <skill-dir>` exits 0 on every fixture.
3. Install script + basic search smoke test succeeds.

## 7. Legacy support strategy (DECISION LOCKED)

**v5 indexer does NOT support legacy `SKILL.md` files.** Reasoning:

- Building the new indexer with legacy support woven in means every indexing code path has a "but what if it's SKILL.md?" branch from day one. Cleaner to ship a focused v5 and add the shim later as one explicit feature.
- During build phase, the old system at `sc/` handles `SKILL.md` indexing for its own world.
- After cutover, external user repos with `SKILL.md`-only skills WILL stop being indexed by the new `sc/search/action`. **This is a known regression for external users; flagged.**

**Follow-up cycle (NOT v5):** add legacy `SKILL.md` reading to the new indexer as a single explicit feature, with its own tests.

**For this v5 brief:** scope is intentionally narrowed. External users get a one-cycle gap. Document in INSTALL.md + README.md.

## 8. Legacy-dirs disposition (DECISION LOCKED)

`sc-legacy/` and `test/skills-legacy/` STAY for one cycle after cutover. Reasons:
- Rollback path if v5 has a real-world bug.
- Reference value — the old code IS the de facto spec of "how it used to work".
- Cost is tiny.

Add `# REMOVE NEXT CYCLE` markers. Next cycle's cleanup commit: `git rm -r sc-legacy test/skills-legacy`.

## 9. Commit shape — TWO commits

**Commit 1 (build):** all of §3 + §5 acceptance. Subject ≤72 chars: `feat: build v4 chunked skill system parallel to existing sc/`. Body lists the 14 file-level additions in §3. Footer: "Lands new code at sc-v4/ and test/skills-v4/. No changes to existing sc/ or test/skills/."

**Commit 2 (cutover):** §6 swap. Subject ≤72 chars: `feat: cutover to v4 chunked skill format; legacy preserved as -legacy`. Body per §6.

Cutover commit runs AFTER user smoke-tests the build and approves.

## 10. Open implementation details

a. **bm25 weight tuple size** — verify empirically before locking the indexer code.
b. **SessionStart:clear payload field** — verify empirically before locking the hook code.
c. **`user_invocable` preservation** — scaffold template's default + sc-v4/* skills carry their existing `user_invocable: true` values where applicable.
d. **`meta.md` body stub** — minimal: one heading + one-line description. Substance lives in chunks.
e. **avg_tier formatting** — text mode 1 decimal; tsv 4 decimals; json native float.
f. **`hits` ordering** — tiers ascending; within tier, registered before overlay.
g. **Overlay reserved-names list** — verify against live `~/.sc/` runtime tree.
h. **Path-var for §9 tests** — decide build-time: literal `sc-v4` patched in cutover, OR a `SC_ROOT` env var.

---

## What changed from v4.2 → v5

| # | Change | Section |
|---|---|---|
| 1 | Parallel build at `sc-v4/`, not in-place migration | §1, §3 |
| 2 | Old code/fixtures byte-identical during build | §5 condition 7 |
| 3 | Two commits: build + cutover, not one atomic | §9 |
| 4 | Legacy `SKILL.md` support dropped from v5 indexer; deferred to follow-up cycle | §7 |
| 5 | Fixture migration replaced with hand-authored ~10-12 v4-format fixtures | §3.9 |
| 6 | No mechanical-rename test-update clause | §5 condition 1 |
| 7 | No "scaffold migration exception" — scaffold always creates `9/` only | §3.3 |
| 8 | `sc-legacy/` + `test/skills-legacy/` stay one cycle after cutover, then removed | §8 |
| 9 | Test list reduced to T-148, T-200..T-218 (no migration tests needed) | §3.10 |
| 10 | Net file count: ~14 new files in sc-v4/, ~25-30 fixture files in test/skills-v4/ | §3 |

## Net effect on engineer's work

v5 is materially smaller than v4.2:
- **No mechanical fixture migration** (gone: 78-file rename pressure).
- **No tests-to-update-in-same-patch** (gone: T-80..T-89 format-dependent assertions).
- **No legacy shim during build** (gone: ~50 lines of `# REMOVE NEXT CYCLE` decoration).
- **No "atomic patch must not break old tests"** constraint (replaced with "don't touch old paths" which is easier to enforce).

Estimated build commit: ~600 lines of new shell + ~30 hand-authored markdown fixture files. Cutover commit: ~30 lines of path updates + `git mv` operations.

## Three design decisions locked in v5

| Q | Decision | Reason |
|---|---|---|
| Legacy SKILL.md support in v5 indexer? | NO — deferred to follow-up cycle | Cleaner to add as one explicit feature later than weave through new code |
| `sc-legacy/` + `test/skills-legacy/` lifetime? | Stay one cycle | Rollback + reference value > tiny cost |
| Cutover: one commit or two? | Two (build, then swap) | Bisect-friendly; obvious cutover; easier rollback; review-friendly |

## Spawn sequence

1. ✓ Architect ships v5 brief (this file).
2. Critic verdicts v5 for coherence. **← currently in progress**
3. Team-lead saves to `plans/migration_v5.md` (done).
4. Team-lead tells user the plan file is ready.
5. User reads + approves OR redirects.
6. On user approval: spawn build engineer with v5 brief.
7. After build commit lands + smoke test + user OK: spawn cutover engineer (or extension of same).

# AGENTS.md — ForeverCore (fork)

`blairham/ForeverCore` is a long-lived fork of [Karrz1/ForeverCore](https://github.com/Karrz1/ForeverCore). **Fixes go upstream first.** Each fix is a PR to `Karrz1/ForeverCore` that follows its `CONTRIBUTING.md`, and `release` gets it back by syncing. This file covers keeping the two in step. Everything else follows the shared working agreements in the parent directory's `AGENTS.md`.

## Branches

| Branch | What it is | Who writes to it |
|---|---|---|
| `forever` | An exact mirror of upstream's `forever` (core). | Fast-forward from upstream only. Never a commit of ours. |
| `forever-bots` | An exact mirror of upstream's `forever-bots` (core plus PlayerbotV2). | Fast-forward from upstream only. Never a commit of ours. |
| `release` (default) | What the realms run: upstream `forever-bots`, plus our fork-only changes, plus `up-*` fixes we need live before upstream merges them. The release workflow builds the server images from it, so a fix is live only once it is in `release`. | PRs. |
| `up-<topic>` | One fix on its way upstream, cut from upstream. | You, then upstream review. |

The mirrors exist so that `git diff forever-bots release` shows everything that is ours, and so that a branch cut from them carries nothing of ours. If a mirror is ever not a fast-forward of upstream, something committed to it by mistake: move that commit to a branch off `release` and reset the mirror to upstream.

## Remotes

- `origin`: `git@github.com:blairham/ForeverCore.git`, our fork.
- `upstream`: `https://github.com/Karrz1/ForeverCore.git`, fetch only (its push URL is `DISABLED`).

```sh
git remote add upstream https://github.com/Karrz1/ForeverCore.git
git remote set-url --push upstream DISABLED
gh repo set-default blairham/ForeverCore
```

Pass `--repo` to every `gh pr`/`gh issue` call anyway. In a fork with no default set, `gh` resolves to the **parent**, so `gh pr view 7` reads Karrz1's #7 and `gh issue list` lists Karrz1's issues.

## Syncing from upstream

First fast-forward both mirrors. GitHub does it server-side, and refuses if a mirror has commits upstream does not:

```sh
gh api -X POST repos/blairham/ForeverCore/merge-upstream -f branch=forever
gh api -X POST repos/blairham/ForeverCore/merge-upstream -f branch=forever-bots
```

Then merge upstream's `forever-bots` (which carries `forever`) into `release` through a PR:

```sh
git fetch upstream --no-tags
git worktree add ../ForeverCore-sync-<version> -b sync-<version> origin/release
cd ../ForeverCore-sync-<version>
git merge --no-ff upstream/forever-bots -m "Merge upstream Karrz1/ForeverCore forever-bots (<version>)"
git push -u origin sync-<version>
gh pr create --repo blairham/ForeverCore --base release --title "feat(sync): upstream forever-bots <version>"
```

- **Merge, don't rebase.** Rebasing our changes onto each upstream release would force-push `release` every time. That breaks every open branch, drops the commit SHAs behind deployed images, and makes us re-resolve the same conflicts on every sync. A merge resolves each conflict once and keeps it.
- **A sync is a real merge commit. It is the one exception to "squash-merge, always".** Land it with `gh pr merge --merge`, never `--squash`: a squashed sync loses the link to upstream's commits, so the next sync conflicts over everything again.
- **In a conflict, upstream's version wins for anything upstream has shipped.** Keep ours only for fork-only changes and for `up-*` fixes still in review upstream.
- After a sync, confirm nothing is still behind:
  `gh api repos/blairham/ForeverCore/compare/Karrz1:forever-bots...release -q '"ahead=\(.ahead_by) behind=\(.behind_by)"'`
  must report `behind=0`.
- `git log --first-parent release` shows our history; upstream's releases show up there as merge commits.

## Making a fix: upstream first

Cut the branch from upstream, not from `release`, so the PR carries none of our other changes. Core fixes start from `forever` and go to upstream's `forever`. **Anything that touches PlayerbotV2 (`src/modules/PlayerbotV2`, `sql/playerbot_v2`) starts from `forever-bots` and goes to upstream's `forever-bots`**, because upstream keeps the bots off `forever`. Follow upstream's `CONTRIBUTING.md`: Blizzlike only, cite the source, one fix per PR, and SQL that is safe to run twice with no `REPLACE INTO` and no database names.

```sh
git fetch upstream --no-tags
base=forever          # or forever-bots for a bot fix
git worktree add ../ForeverCore-up-<topic> -b up-<topic> upstream/$base
# ...fix, commit...
git push -u origin up-<topic>
gh pr create --repo Karrz1/ForeverCore --base $base --head blairham:up-<topic>
```

- **Need it live before upstream merges?** Merge the same `up-<topic>` branch into `release`, through a PR landed with `gh pr merge --merge` (like a sync, never `--squash`). **Do not squash it, cherry-pick it, or open a separate fork branch with a copy of the change.** A merge keeps the commit identity, so the next sync sees the change as already present, while a copy conflicts with it. Barrens chat and the bot bridge's SIGTERM fix were squashed into `release` as copies (#5, #11, #13, #14) and had to be unpicked in the 0.1.43 sync. If upstream review changes the branch, merge it into `release` again.
- **Once upstream merges it**, the next sync brings it in. Close the upstream PR yourself if the maintainer folded it into a release commit rather than merging it: compare the release's files with the branch first.
- **Fork-only changes** (deployment, `docker/`, CI, release tooling, things upstream declines) are ordinary PRs to `release`, squash-merged, with a conventional-commit title (`feat(docker): ...`, `fix(release): ...`); the PR-title check enforces it.

## SQL update files and hotfix_data Ids

Both sides add updates as `sql/custom/<db>/YYYY_MM_DD_NN_<db>_<name>.sql`, and upstream uses sequence numbers up to the 80s within a single day. Two files with the same name would hide each other in the DB updater. So **a fork-only update puts `fork` where upstream puts `forever`**:

```
sql/custom/hotfixes/2026_12_14_00_hotfixes_fork_<topic>.sql
```

An update going upstream uses upstream's own `forever` naming instead, and picks the next unused `hotfix_data` Id block. Upstream hands these out in order, one block per file, and records the block in the file's header comment; it may renumber yours when it ships it, which is fine, since its file replaces ours at the next sync. Check `git grep -E 'block 21[0-9]{5}' upstream/forever -- sql/custom/hotfixes` before choosing one.

Never rename an update that has already been applied anywhere. The updater tracks applied files by name, so a renamed file runs a second time.

## PlayerbotV2 migrations: numbers are shared with upstream

`sql/playerbot_v2/NNNN_<name>.sql` is tracked **by number**, not by name, in `playerbot_v2_schema_version`, and a migration that writes to only one database records its number in **both** ledgers. So a number our realms have applied is spent on them, whatever file upstream later ships under it, and upstream's file of that number is silently skipped.

- **Never give a fork-only or not-yet-merged bot migration a number in upstream's sequence.** A bot migration going upstream takes its number in the `up-*` PR; do not ship it in `release` ahead of upstream unless you are sure of the number upstream will keep.
- **A fork-only migration uses the 9000s** (`9083_fork_<name>.sql`), far past where upstream will be for a long time.
- This already happened once: our `0083_barrens_chat_more` ran on the realms, and upstream shipped the same lines as `0084` and used 0083 for companion formation spacing. `9083_fork_companion_formation_spacing.sql` re-adds those columns; without it, the first query naming them aborts the worldserver (`ER_BAD_FIELD_ERROR`).

## Build before a PR

The three build workflows (Ubuntu, macOS, Windows) run in our fork, so push and let them build rather than building locally. **A push runs the workflow files of the branch pushed**, and there are two sets:

- `release`'s copies build PRs and pushes to `release` only.
- Upstream's copies, on the mirrors and on every branch cut from upstream (`up-*`, `ci-*`), build **every push to any branch**. So pushing a `ci-*` branch is all it takes to build it: no PR is needed, and opening one only builds it twice.

That also means a mirror sync (`merge-upstream`) builds the mirror, which fails without the fixes below. Cancel those runs (`gh run list --branch forever`, `gh run cancel`); they only take runners from real work. Stopping them would mean renaming our workflows and disabling upstream's, which would also stop the `ci-*` builds.

Upstream does not run the workflows on our PRs until a maintainer approves the run, so put links to the fork's green runs in the upstream PR body.

Until Karrz1/ForeverCore#593 and #597 merge, every branch of upstream `forever` fails those workflows (warnings as errors, and the Windows job's MySQL path), and the first error hides any later one. So build a scratch branch that merges your `up-<topic>` with `up-werror-build` and `up-windows-mysql`, push it as `ci-<pr>`, and link its runs (`https://github.com/blairham/ForeverCore/actions?query=branch%3Aci-<pr>`). Delete the `ci-*` branch once the upstream PR closes.

If you must build locally, do it niced and one build at a time: the builds share the colima disk with the live MySQL, so check there is about 30 GB free first.

# AGENTS.md — ForeverCore (fork)

`blairham/ForeverCore` is a long-lived fork of [Karrz1/ForeverCore](https://github.com/Karrz1/ForeverCore). **Fixes go upstream first.** Each fix is a PR to `Karrz1/ForeverCore` that follows its `CONTRIBUTING.md`, and our `forever` gets it back by syncing. `forever` is upstream's `forever` plus whatever is still waiting for upstream review, or is fork-only (deployment, `docker`/`eks`, things upstream declines). This file covers keeping the two in step. Everything else follows the shared working agreements in the parent directory's `AGENTS.md`.

## Branches

- `release` is what the realms run: the release workflow builds the server images from it. It is built on upstream's `forever-bots` (which carries `forever`), plus our fork-only changes. A fix is live only once it is in `release`.
- `forever` tracks upstream's `forever` and is where this file lives. It does not feed `release`, so a change merged only into `forever` never ships (the transmog fix sat there unshipped until #40).

## Remotes

- `origin`: `git@github.com:blairham/ForeverCore.git`, our fork.
- `upstream`: `https://github.com/Karrz1/ForeverCore.git`, fetch only (its push URL is `DISABLED`).

```sh
git remote add upstream https://github.com/Karrz1/ForeverCore.git
git remote set-url --push upstream DISABLED
gh repo set-default blairham/ForeverCore
```

Pass `--repo` to every `gh pr`/`gh issue` call anyway. In a fork with no default set, `gh` resolves to the **parent**, so `gh pr view 7` reads Karrz1's #7 and `gh issue list` lists Karrz1's issues.

## Syncing from upstream: merge, never rebase

```sh
git fetch upstream --no-tags
git worktree add ../ForeverCore-sync-<version> -b sync-<version> origin/forever
cd ../ForeverCore-sync-<version>
git merge --no-ff upstream/forever -m "Merge upstream Karrz1/ForeverCore forever (<version>)"
git push origin HEAD:forever     # a fast-forward of forever; never --force
```

- **Merge, don't rebase.** Rebasing our fixes onto each upstream release would force-push `forever` every time. That breaks every open branch, drops the commit SHAs behind deployed images, and makes us re-resolve the same conflicts on every sync. A merge resolves each conflict once and keeps it.
- **A sync is a real merge commit. It is the one exception to "squash-merge, always".** A squashed sync loses the link to upstream's commits, so the next sync conflicts over everything again. If a sync goes through a PR, land it with `gh pr merge --merge`, never `--squash`. Our own fix PRs are still squash-merged.
- After a sync, confirm nothing is still behind:
  `gh api repos/blairham/ForeverCore/compare/Karrz1:forever...forever -q '"ahead=\(.ahead_by) behind=\(.behind_by)"'`
  must report `behind=0`.
- `git log --first-parent forever` shows our history; upstream's releases show up there as merge commits.

## Making a fix: upstream first

Cut the branch from upstream, not from our `forever`, so the PR carries none of our other changes. Follow upstream's `CONTRIBUTING.md`: Blizzlike only, cite the source, one fix per PR against `forever` (`forever-bots` for bots), and SQL that is safe to run twice with no `REPLACE INTO` and no database names.

```sh
git fetch upstream --no-tags
git worktree add ../ForeverCore-up-<topic> -b up-<topic> upstream/forever
# ...fix, build locally, commit...
git push -u origin up-<topic>
gh pr create --repo Karrz1/ForeverCore --base forever --head blairham:up-<topic>
```

- **Need it live before upstream merges?** Merge the same `up-<topic>` branch into `release`, through a PR landed with `gh pr merge --merge` (like a sync, never `--squash`). Do not cherry-pick it or open a separate fork branch with a copy of the change: a merge keeps the commit identity, so the next sync sees the change as already present, while a copy conflicts with it. If upstream review changes the branch, merge it again. #42 adopted five fixes that had been copied this way.
- **Once upstream merges it**, the next sync brings it in. If upstream squashed or edited it, git usually sees that both sides made the same change and merges it cleanly.
- **Fork-only changes** (deployment, things upstream declines) are ordinary PRs to `blairham/ForeverCore`, squash-merged.

## SQL update files and hotfix_data Ids

Both sides add updates as `sql/custom/<db>/YYYY_MM_DD_NN_<db>_<name>.sql`, and upstream uses sequence numbers up to the 80s within a single day. Two files with the same name would hide each other in the DB updater. So **a fork-only update puts `fork` where upstream puts `forever`**:

```
sql/custom/hotfixes/2026_12_14_00_hotfixes_fork_<topic>.sql
```

An update going upstream uses upstream's own `forever` naming instead, and picks the next unused `hotfix_data` Id block. Upstream hands these out in order, one block per file (`2124000-2124099`, `2126000-2126099`, …), and records the block in the file's header comment. Check `git grep -E 'block 21[0-9]{5}' upstream/forever -- sql/custom/hotfixes` before choosing one.

Never rename an update that has already been applied anywhere. The updater tracks applied files by name, so a renamed file runs a second time. (`2026_12_13_00_hotfixes_forever_weapon_transmog_search_names.sql` predates this rule and keeps its name.)

## Build before a PR

Upstream's three build workflows (Ubuntu, macOS, Windows) run in our fork on every push, so push the `up-<topic>` branch and let them build it rather than building locally. Upstream does not run them on our PRs until a maintainer approves the run, so put links to the fork's green runs in the PR body; that and the template's checklist are what a reviewer sees.

Until Karrz1/ForeverCore#593 and #597 merge, every branch of upstream `forever` fails those workflows (warnings as errors in `Timezone.cpp`, and the Windows job's MySQL path), and the first error hides any later one. So build a scratch branch that merges your `up-<topic>` with `up-werror-build` and `up-windows-mysql`, push it as `ci-<pr>`, and link its runs.

If you must build locally, do it niced and one build at a time: the builds share the colima disk with the live MySQL, so check there is about 30 GB free first.

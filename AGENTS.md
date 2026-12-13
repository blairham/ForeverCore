# AGENTS.md — ForeverCore (fork)

`blairham/ForeverCore` is a long-lived fork of [Karrz1/ForeverCore](https://github.com/Karrz1/ForeverCore). The default branch, `forever`, is **upstream's `forever` with our local fixes on top**. Some of those fixes go back upstream; many never will. This file covers keeping the two in step. Everything else follows the shared working agreements in the parent directory's `AGENTS.md`.

## Remotes

- `origin`: `git@github.com:blairham/ForeverCore.git`, our fork.
- `upstream`: `https://github.com/Karrz1/ForeverCore.git`, fetch only (its push URL is `DISABLED`).

```sh
git remote add upstream https://github.com/Karrz1/ForeverCore.git
git remote set-url --push upstream DISABLED
```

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

## Sending a fix upstream

Branch from upstream, not from our `forever`, so the PR carries none of our other changes:

```sh
git worktree add ../ForeverCore-up-<topic> -b up-<topic> upstream/forever
git cherry-pick <our squashed commit>
git push origin up-<topic>
gh pr create --repo Karrz1/ForeverCore --base forever --head blairham:up-<topic>
```

Once upstream merges it, the next sync brings the change back. Git usually sees that both sides made the same change and merges it cleanly.

## SQL update files: keep our names apart from upstream's

Both sides add updates as `sql/custom/<db>/YYYY_MM_DD_NN_<db>_<name>.sql`, and upstream uses sequence numbers up to the 80s within a single day. Two files with the same name would hide each other in the DB updater. So **our files put `fork` where upstream puts `forever`**:

```
sql/custom/hotfixes/2026_12_14_00_hotfixes_fork_<topic>.sql
```

Never rename an update that has already been applied anywhere. The updater tracks applied files by name, so a renamed file runs a second time. (`2026_12_13_00_hotfixes_forever_weapon_transmog_search_names.sql` predates this rule and keeps its name.)

## Build before a PR

Nothing in CI builds this repo, so "push and let CI run it" doesn't apply here. Build locally, niced and one build at a time, before opening a PR. The builds share the colima disk with the live MySQL, so check there is about 30 GB free first.

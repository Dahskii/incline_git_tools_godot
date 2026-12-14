# Changelog

## 1.0.1

- Discover remote-only branches after Fetch or Pull and check them out with upstream tracking.
- Exclude symbolic remote HEAD and already-tracked refs; keep deletion local-only.
- Add Fetch Remote Branches in the branch section.
- Add Stash & Switch (including untracked files) and mandatory-confirmation Force Switch for local and remote branches; retain stashes after checkout failures and guard in-progress operations. Editor regression testing pending.

## 1.0.0 — 2026-12-03

Initial Godot edition, MIT licensed. Includes native editor UI, existing/empty remote initialization, GitHub device authorization and repository creation, commit/amend, push/pull/rebase/fetch, tags, branches, selected stashes, live phase progress, Windows network cancellation, confirmed destructive actions, project settings and PDF user guide.

Author-reported Windows / Godot 4.7.2 Mono tests passed through RC1, including all ten RC regression checks. Other platforms and editor versions remain unverified. No automatic plugin self-reload, non-Windows cancellation or cancellation of working-tree operations.

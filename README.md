# Incline GitTools for Godot

Independent MIT-licensed editor add-on written in GDScript. Version 1.0.1 — remote branch discovery and tracking checkout update. The Unity edition is separate.

## Install and use

- Install Git 2.28+ and configure Git Credential Manager or SSH.
- Copy only `addons/incline_git_tools` into the root of a Godot project, preserving the folder structure and UID sidecars.
- Open Project > Project Settings > Plugins, enable Incline GitTools, and open its bottom panel.
- Enter a repository URL to connect an empty or existing remote, or create a GitHub repository from a fresh project. Review the destination and files before uploading.
- Save open scenes and scripts before working-tree changes; Godot may request reload of externally modified scenes.

## Compatibility and verification

Windows / Godot 4.7.2 Mono: author-reported successful development tests through v0.7.0 (existing and new repository setup, device authorization, commit/push/pull, branch and stash operations, tag push, transfer progress and cancellation, Danger Zone and settings). All ten RC1 regression checks were reported successful by the author; v1.0.0 changes only version and distribution files. Other platforms, non-Mono editions and older editors are not yet verified. Designed for Godot 4.4+, with the blocking Git fallback on 4.4/4.5 and streamed transfer output on 4.6+. Windows fetch/push cancellation uses process-tree termination. Pull, local mutations and non-Windows transfers cannot be interrupted in this version; editor shutdown may wait. Percentages and speeds are per Git transfer phase and not estimates of total completion.

## Features and safeguards

Fetch Remote Branches in the Branches section, select a Remote entry and use Track & Switch to create a local tracking branch. If its local name already exists, Git refuses to overwrite it. Remote entries cannot be deleted through the local branch deletion button.

Use **Stash & Switch** to save staged, unstaged and non-ignored untracked changes before switching; the stash is kept until manually applied or popped. **Force Switch** always asks for confirmation and discards tracked edits and may remove obstructing untracked or ignored files. It does not reset an existing branch or run a global clean. Normal and stash-assisted switching refuse to overwrite ignored files.

Repository initialization preserves existing history and offers keep-local confirmation for differing overlapping files. It refuses unsupported remote links/submodules and path collisions; interrupted imports may leave files behind. GitHub device authorization uses a public client ID, temporary in-memory tokens and confirmation of account, repository name, visibility and upload. Git transport authentication is separate. Private repositories request repo scope, public repositories public_repo (GitHub Apps use configured permissions). Do not enter secrets in URLs or commit them.

Commit staging options, optional amend with mandatory confirmation, repository-local identity setup, normal push, pull/rebase, fetch, tag push, local and remote branch management and selected stash apply/pop are available. Force push uses an explicit lease and a single matching origin push/fetch destination. Force pull fetches before resetting and skips reset on failed/cancelled fetch. Destructive operations require confirmation. Untracked cleanup previews the deletion list; ignored files and nested repositories are excluded by Git's normal rules. Force pull may remove obstructing untracked files. Avoid concurrent external Git actions and edits during operations.

Ordinary project changes request a filesystem scan. GitTools self-updates require reopening the project; automatic script recompilation is deliberately disabled after a reported crash. Close Godot before updating its own add-on files with Git. The editor is never automatically restarted.

Settings are project-local (user://incline_git_tools_ui.cfg). Ignore-rule supplementation preserves existing rule order, encoding and line endings and does not untrack already tracked files. Reset settings does not modify Git configuration or repository contents.

## Release preparation

The add-on includes Documentation/UserGuide.pdf and LICENSE.txt. See RELEASE_CHECKLIST.md for test coverage and remaining compatibility checks. Version 1.0.1 editor regression testing remains pending.


The previous 1.0.0 standalone package is archived at [dist/InclineGitTools-Godot-1.0.0.zip](dist/InclineGitTools-Godot-1.0.0.zip). Extract at your Godot project root. The archive contains only the add-on folder, source, UID sidecars, PDF guide and MIT license.

### Godot Asset Store export
The root .gitattributes limits Git source archives to addons/ only. Development files and dist/ (including the standalone ZIP) remain in the repository but are excluded from exported archives. To build a fresh store upload from the repository root after pulling main, run:

```sh
git archive --format=zip --output=../InclineGitTools-Godot-1.0.1-Store.zip HEAD
```

Upload that archive itself, not a ZIP of the repository or a ZIP containing another ZIP. The separate dist package remains available for other distribution channels.

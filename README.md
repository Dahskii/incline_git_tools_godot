# Incline GitTools for Godot

Independent MIT-licensed editor add-on written in GDScript. Version 0.9.0-rc1 is a release candidate, not a published stable release. The Unity edition is separate.

## Install and use

- Install Git 2.28+ and configure Git Credential Manager or SSH.
- Copy only `addons/incline_git_tools` into the root of a Godot project, preserving the folder structure and UID sidecars.
- Open Project > Project Settings > Plugins, enable Incline GitTools, and open its bottom panel.
- Enter a repository URL to connect an empty or existing remote, or create a GitHub repository from a fresh project. Review the destination and files before uploading.
- Save open scenes and scripts before working-tree changes; Godot may request reload of externally modified scenes.

## Compatibility and verification

Windows / Godot 4.7.2 Mono: author-reported successful development tests through v0.7.0 (existing and new repository setup, device authorization, commit/push/pull, branch and stash operations, tag push, transfer progress and cancellation, Danger Zone and settings). RC1 changes need runtime regression testing. Other platforms, non-Mono editions and older editors are not yet verified. Designed for Godot 4.4+, with the blocking Git fallback on 4.4/4.5 and streamed transfer output on 4.6+. Windows fetch/push cancellation uses process-tree termination. Pull, local mutations and non-Windows transfers cannot be interrupted in this version; editor shutdown may wait. Percentages and speeds are per Git transfer phase and not estimates of total completion.

## Features and safeguards

Repository initialization preserves existing history and offers keep-local confirmation for differing overlapping files. It refuses unsupported remote links/submodules and path collisions; interrupted imports may leave files behind. GitHub device authorization uses a public client ID, temporary in-memory tokens and confirmation of account, repository name, visibility and upload. Git transport authentication is separate. Private repositories request repo scope, public repositories public_repo (GitHub Apps use configured permissions). Do not enter secrets in URLs or commit them.

Commit staging options, optional amend with mandatory confirmation, repository-local identity setup, normal push, pull/rebase, fetch, tag push, local branch management and selected stash apply/pop are available. Force push uses an explicit lease and a single matching origin push/fetch destination. Force pull fetches before resetting and skips reset on failed/cancelled fetch. Destructive operations require confirmation. Untracked cleanup previews the deletion list; ignored files and nested repositories are excluded by Git's normal rules. Force pull may remove obstructing untracked files. Avoid concurrent external Git actions and edits during operations.

Ordinary project changes request a filesystem scan. GitTools self-updates require reopening the project; automatic script recompilation is deliberately disabled after a reported crash. Close Godot before updating its own add-on files with Git. The editor is never automatically restarted.

Settings are project-local (user://incline_git_tools_ui.cfg). Ignore-rule supplementation preserves existing rule order, encoding and line endings and does not untrack already tracked files. Reset settings does not modify Git configuration or repository contents.

## Release preparation

See RELEASE_CHECKLIST.md for verified development coverage, RC regression tests and remaining distribution steps. MIT license is included in the add-on. Do not publish as stable until RC testing is complete.


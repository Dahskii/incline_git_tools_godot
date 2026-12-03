# Incline GitTools for Godot — 1.0.0 release checklist

## Author-reported tests completed
- [x] Godot 4.7.2 Mono on Windows: load and editor UI
- [x] Existing remote and empty/new GitHub repository setup, first push and pull
- [x] Device authorization and repository creation
- [x] Branch create/switch/delete and stash round trip
- [x] Transfer progress, live output, Windows cancellation/retry and failed exit code
- [x] v0.7.0 all ten checks: tracked restoration, preview/cancel/clean, force pull and lease push, history length, ignore supplementation, persistence and settings reset

## RC1 regression (author-reported ten checks passed; additional edge cases not individually confirmed)
- [x] Load without script errors, status refresh and basic commit/push/pull
- [x] Repository-local author identity configuration
- [x] Amend with blank message, amend with new message, cancel amend
- [x] Push-after-commit preference
- [ ] Specific ordinary push rejection after published amend
- [ ] Pull with merge mode and rebase mode; normal Pull explicitly overrides pull.rebase config
- [ ] Force push rejects mismatched push URL or stale lease; ordinary single-origin force push still succeeds
- [ ] Force pull cancellation leaves current HEAD unchanged; check remote tracking refs separately
- [x] Previous branch, stash and Danger Zone functionality; ignore supplementation and filesystem refresh previously tested
- [x] Settings persistence and reset
- [ ] Specific amend non-persistence check
- [x] Fresh project install; authorization and existing history connection passed earlier tests
- [ ] Self-update: restart notice, no automatic in-place recompilation

## Compatibility (not yet verified)
- [ ] Windows standard non-Mono editor
- [ ] Godot 4.4/4.5 fallback
- [ ] Linux and macOS: basic Git operations, streaming and credential helper
- [ ] Large projects, Unicode paths and commit messages, conflicts and network failure
- [ ] Clean distribution ZIP import (only addons/incline_git_tools)
- [x] PDF user guide and MIT license included
- [x] Version 1.0.0 and release notes after RC approval
- [ ] Publish manually to selected distribution channels

Scope: cancellation is limited to Windows network fetch/push. Other platforms and editor versions are unverified, not certified. No automatic plugin hot reload. Source review is not equivalent to runtime verification.

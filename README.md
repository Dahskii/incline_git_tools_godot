# Incline GitTools for Godot

Independent MIT-licensed Godot 4 editor add-on, written in GDScript. First development milestone (0.1.0), not a release. The Unity edition is separate.

## Test
Open project.godot in Godot 4.4 or newer (standard or .NET editor). Install Git 2.28+ and configure Git Credential Manager or SSH. In Project > Project Settings > Plugins, enable Incline GitTools, then open the Incline GitTools bottom panel. For installation elsewhere, copy only addons/incline_git_tools.

Use a disposable Godot project and empty remote. The first build includes status, commit history, staging, commit/push, pull/rebase, fetch, automatic filesystem scan and connection to an empty remote with generated Godot ignore rules. Existing local Git repos with commits work through the normal controls. Existing non-empty remote initialization is deliberately refused until the history-preserving implementation is ready.

Git runs on a worker thread using argument arrays (no shell). The editor stays responsive while operations run, but disabling the plugin or closing the editor can wait for the worker; no cancellation/live transfer progress yet. Git's configured credential helper may prompt. Do not enter secrets in remote URLs. Save open scenes before pulling; Godot may request reload of externally modified scenes. This version has not been compiled or runtime tested in Godot.

Next milestones: existing-history setup, GitHub device authorization and creation, branch/stash controls, cancellation/progress, destructive controls with confirmations, docs and packaging. Do not distribute as v1.0.0 yet.

License: MIT. See LICENSE.txt inside the addon.

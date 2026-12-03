# Incline GitTools for Godot

Independent MIT-licensed Godot 4 editor add-on, written in GDScript. Development milestone 0.3.1, not a release. The Unity edition is separate.

## Test
Open project.godot in Godot 4.4 or newer (standard or .NET editor). Install Git 2.28+ and configure Git Credential Manager or SSH. In Project > Project Settings > Plugins, enable Incline GitTools, then open the Incline GitTools bottom panel. For installation elsewhere, copy only addons/incline_git_tools.

Use a disposable Godot project and test remote. The first build includes status, commit history, staging, commit/push, pull/rebase, fetch, automatic filesystem scan and connection to an empty remote with generated Godot ignore rules. Existing local Git repos with commits work through the normal controls. Existing remote setup now fetches the default branch, checks path collisions, preserves local overlapping files after confirmation, imports missing files without forced overwrite, attaches existing history and performs a normal push. Cancellation before import leaves project files and index unchanged (local Git metadata and fetched objects remain). Unsupported links, submodules, pre-staged unborn indexes and generated paths stop setup. If import fails, imported files may remain; back up projects before connecting.

Git runs on a worker thread using argument arrays (no shell). The editor stays responsive while operations run, but disabling the plugin or closing the editor can wait for the worker; no cancellation/live transfer progress yet. Git's configured credential helper may prompt. Do not enter secrets in remote URLs. Save open scenes before pulling; Godot may request reload of externally modified scenes. The author successfully loaded v0.1.0 in Godot 4.7.2 Mono and inspected a non-empty remote. The author reports v0.2.0 connected successfully to the existing remote in Godot 4.7.2 Mono. v0.3.0 adds Unity-style collapsible sections, themed action buttons, a scrolling layout, status summaries, project-local UI preferences and an indeterminate progress bar. Unimplemented actions remain disabled. UI preferences are stored in user://incline_git_tools_ui.cfg. True transfer percentages and cancellation are still pending. The Git backend is unchanged. v0.3.0 requires runtime verification.

Next milestones: GitHub device authorization and creation, branch/stash controls, cancellation/progress, destructive controls with confirmations, docs and packaging. Do not distribute as v1.0.0 yet.

License: MIT. See LICENSE.txt inside the addon.

### Filesystem refresh and plugin updates
After setup/pull/rebase, GitTools queues a filesystem scan, waits for any current scan to finish, displays refresh progress and blocks Git actions until the new scan completes. If GitTools panel/backend scripts changed, it attempts to rebuild the panel after the scan and preserves its log and pending commit message. Project > Tools > Reload Incline GitTools also requests a rebuild. Changes to the entry-point plugin.gd itself require disabling/re-enabling the plugin or reloading the project; the bootstrap is intentionally kept stable. Install v0.3.1 once by re-enabling the plugin or reopening the project. The new reload path has not been runtime tested. It does not restart Godot, save scenes, or change global editor settings.

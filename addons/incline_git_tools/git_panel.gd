@tool
extends VBoxContainer

#Adding a change

signal files_changed
const Git = preload("res://addons/incline_git_tools/git_runner.gd")
const VERSION = "1.0.1"
var amend_commit: CheckButton
var push_after_commit: CheckButton
var identity_box: VBoxContainer
var identity_name: LineEdit
var identity_email: LineEdit
var commit_button: Button
var commit_push_button: Button
var default_branch_field: LineEdit
var history_count_field: SpinBox
var refresh_on_open: CheckButton
var force_push_button: Button
var force_pull_button: Button
var discard_button: Button
var clean_button: Button
var ignore_button: Button
var job_runner: RefCounted
var cancel_transfer: Button
var live_streamed := false
var progress_phase := ""
const WORKTREE_ACTIONS = ["setup", "pull", "rebase", "branch_switch", "branch_stash_switch", "branch_force_switch", "branch_create", "stash", "stash_pop", "stash_apply", "force_pull", "discard_tracked", "clean_untracked", "ignore_apply"]
var branch_picker: OptionButton
var branch_current: Label
var new_branch: LineEdit
var switch_button: Button
var stash_switch_button: Button
var force_switch_button: Button
var create_branch_button: Button
var delete_branch_button: Button
var stash_picker: OptionButton
var stash_message: LineEdit
var stash_untracked: CheckButton
var stash_pop_button: Button
var stash_apply_button: Button
var push_tags_button: Button
var operation_confirm: ConfirmationDialog
var confirmed_action := ""
var confirmed_data: Dictionary = {}
var addon_update_pending := false
# Public application identifier shared with the Unity edition, not a secret.
const GITHUB_CLIENT_ID = "Ov23liZHzKmFErLWmrm2"
const GITHUB_DEVICE_URL = "https://github.com/login/device"
const GITHUB_API_VERSION = "2026-03-10"
var github_box: VBoxContainer
var github_name: LineEdit
var github_description: LineEdit
var github_private: CheckButton
var github_begin: Button
var github_form: VBoxContainer
var github_auth_box: VBoxContainer
var github_status: Label
var github_code: LineEdit
var github_expiry: Label
var github_open: Button
var github_copy: Button
var github_cancel: Button
var github_confirm: ConfirmationDialog
var github_timer: Timer
var github_http: HTTPRequest
var github_phase := ""
var github_device_code := ""
var github_user_code := ""
var github_token := ""
var github_account := ""
var github_requested: Dictionary = {}
var github_expires_at := 0
var github_next_poll := 0
var github_interval := 5
var github_opened := false
var filesystem_refreshing := false
const PREFS_PATH = "user://incline_git_tools_ui.cfg"
const ACCENT = Color("#355c76")
const DANGER = Color("#703535")
var prefs := ConfigFile.new()
var progress: ProgressBar
var progress_label: Label
var progress_box: VBoxContainer
var connected_remote: LineEdit
var summary_label: Label
var status_display: OptionButton
var log_section: VBoxContainer
var log_visible: CheckButton
var section_buttons: Dictionary = {}
var root: String
var worker: Thread
var current_action := ""
var state: Dictionary = {}
var controls: Array[Button] = []
var status_label: Label
var remote: LineEdit
var author: LineEdit
var email: LineEdit
var message: LineEdit
var stage_mode: OptionButton
var status_text: TextEdit
var history_text: TextEdit
var log_text: TextEdit
var setup_box: VBoxContainer
var sync_box: VBoxContainer
var confirm: ConfirmationDialog
var pending_setup: Dictionary = {}
var review_dialog: ConfirmationDialog
var pending_review: Dictionary = {}
var started_at: int
var shutting_down := false

func _ready() -> void:
	root = ProjectSettings.globalize_path("res://").simplify_path()
	prefs.load(PREFS_PATH)
	custom_minimum_size = Vector2(0, 260)
	add_theme_constant_override("separation", 4)
	var heading := HBoxContainer.new()
	add_child(heading)
	var title := Label.new()
	title.text = "Incline GitTools"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(title)
	var version := Label.new()
	version.text = "v" + VERSION
	version.modulate.a = 0.75
	heading.add_child(version)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status_label)
	progress_box = VBoxContainer.new()
	add_child(progress_box)
	progress_label = Label.new()
	progress_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	progress_box.add_child(progress_label)
	progress = ProgressBar.new()
	progress.custom_minimum_size.y = 18
	progress.show_percentage = false
	progress.indeterminate = true
	progress_box.add_child(progress)
	cancel_transfer = Button.new()
	cancel_transfer.text = "Cancel Transfer"
	cancel_transfer.tooltip_text = "Interrupt the active fetch or push. Remote changes may already have been accepted."
	_style_button(cancel_transfer, "danger")
	cancel_transfer.pressed.connect(_cancel_transfer)
	progress_box.add_child(cancel_transfer)
	cancel_transfer.hide()
	progress_box.hide()
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 4)
	scroll.add_child(content)
	setup_box = VBoxContainer.new()
	content.add_child(setup_box)
	remote = _field(setup_box, "Repo URL", "https://github.com/owner/project.git")
	author = _field(setup_box, "Git author name", "If needed")
	email = _field(setup_box, "Git author email", "If needed")
	_button(setup_box, "Connect Repository & First Push", _confirm_setup, "accent", 32)
	_build_github_section(setup_box)
	remote.text_changed.connect(_github_remote_changed)
	var saved_url: String = str(prefs.get_value("setup", "created_url", ""))
	if Git.valid_remote(saved_url):
		remote.text = saved_url
	sync_box = VBoxContainer.new()
	sync_box.add_theme_constant_override("separation", 4)
	content.add_child(sync_box)
	connected_remote = _field(sync_box, "Repo URL", "")
	connected_remote.editable = false
	connected_remote.tooltip_text = "The configured origin. Change it with Git outside the plugin."
	var status_section := _section(sync_box, "status", "Status", true)
	summary_label = Label.new()
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_section.add_child(summary_label)
	status_text = _text_pane(status_section, "", 100)
	var commit_section := _section(sync_box, "commit", "Commit", true)
	identity_box = VBoxContainer.new()
	commit_section.add_child(identity_box)
	_note(identity_box, "Git requires an author name and email. These are saved only to this repository.")
	identity_name = _field(identity_box, "Author name", "")
	identity_email = _field(identity_box, "Author email", "")
	_button(identity_box, "Save Git identity", _save_identity)
	message = _field(commit_section, "Commit message", "")
	stage_mode = OptionButton.new()
	stage_mode.add_item("Stage all (add -A)")
	stage_mode.add_item("Stage tracked only (add -u)")
	stage_mode.add_item("Commit staged only")
	stage_mode.select(clampi(int(prefs.get_value("ui", "stage_mode", 0)), 0, 2))
	stage_mode.item_selected.connect(func(index: int): _save_pref("stage_mode", index))
	commit_section.add_child(stage_mode)
	amend_commit = CheckButton.new()
	amend_commit.text = "Amend last commit"
	# Do not persist an opt-in that rewrites history.
	commit_section.add_child(amend_commit)
	push_after_commit = CheckButton.new()
	push_after_commit.text = "Push after commit"
	push_after_commit.button_pressed = bool(prefs.get_value("ui", "push_after_commit", false))
	commit_section.add_child(push_after_commit)
	var commits := _row(commit_section)
	commit_button = _button(commits, "Commit", func(): _commit(push_after_commit.button_pressed), "normal", 30)
	commit_push_button = _button(commits, "Commit & Push", func(): _commit(true), "accent", 30)
	push_after_commit.toggled.connect(func(value: bool):
		_save_pref("push_after_commit", value)
		_update_commit_controls()
	)
	amend_commit.toggled.connect(func(_value: bool): _update_commit_controls())
	message.text_changed.connect(func(_value: String): _update_commit_controls())
	var sync_section := _section(sync_box, "sync", "Push / Pull", true)
	var sync := _row(sync_section)
	_button(sync, "Pull", func(): _start("pull"), "normal", 32)
	_button(sync, "Push", func(): _start("push"), "accent", 32)
	var secondary := _row(sync_section)
	_button(secondary, "Pull (rebase)", func(): _start("rebase"))
	_button(secondary, "Fetch", func(): _start("fetch"))
	push_tags_button = _button(secondary, "Push tags", _confirm_push_tags)
	force_push_button = _button(sync_section, "Force Push (lease)", func(): _confirm_danger("force_push"), "danger")
	var branch_section := _section(sync_box, "branches", "Branches", false)
	branch_current = Label.new()
	branch_section.add_child(branch_current)
	branch_picker = _dropdown(branch_section, "Switch to")
	branch_picker.item_selected.connect(func(_index: int): _update_branch_stash_controls())
	switch_button = _button(branch_section, "Switch Branch", _switch_branch)
	stash_switch_button = _button(branch_section, "Stash & Switch", _stash_switch)
	force_switch_button = _button(branch_section, "Force Switch", _force_switch, "danger")
	_note(branch_section, "Stash & Switch saves tracked and untracked changes. Force Switch discards local edits and obstructing files.")
	_button(branch_section, "Fetch Remote Branches", func(): _start("fetch"))
	new_branch = _field(branch_section, "New branch", "feature/my-feature")
	new_branch.text_changed.connect(func(_value: String): _update_branch_stash_controls())
	create_branch_button = _button(branch_section, "Create & Switch", _create_branch, "accent")
	delete_branch_button = _button(branch_section, "Delete selected branch", _confirm_delete_branch, "danger")
	var stash_section := _section(sync_box, "stash", "Stash", false)
	stash_message = _field(stash_section, "Stash message", "Optional")
	stash_untracked = CheckButton.new()
	stash_untracked.text = "Include untracked files"
	stash_untracked.button_pressed = bool(prefs.get_value("ui", "stash_untracked", false))
	stash_untracked.toggled.connect(func(value: bool): _save_pref("stash_untracked", value))
	stash_section.add_child(stash_untracked)
	_button(stash_section, "Stash", _stash_changes, "accent")
	stash_picker = _dropdown(stash_section, "Stashes")
	stash_picker.item_selected.connect(func(_index: int): _update_branch_stash_controls())
	var stash_row := _row(stash_section)
	stash_apply_button = _button(stash_row, "Stash Apply", func(): _restore_stash(false))
	stash_pop_button = _button(stash_row, "Stash Pop", func(): _restore_stash(true), "accent")
	_note(stash_section, "Apply keeps the stash. Pop removes it only after a successful restore.")
	var history_section := _section(sync_box, "history", "History", true)
	history_text = _text_pane(history_section, "", 130)
	var danger_section := _section(sync_box, "danger", "Danger Zone", false, true)
	_note(danger_section, "Warning: these commands discard work. There is no undo for uncommitted files. Save editor changes and review Git status first.")
	force_pull_button = _button(danger_section, "Force Pull (discard local changes)", func(): _confirm_danger("force_pull"), "danger", 30)
	discard_button = _button(danger_section, "Discard all tracked changes", func(): _confirm_danger("discard_tracked"), "danger")
	clean_button = _button(danger_section, "Delete all untracked files", _preview_clean, "danger")
	var settings_section := _section(content, "settings", "Settings", false)
	default_branch_field = _field(settings_section, "Default branch (for Init)", "main")
	default_branch_field.text = str(prefs.get_value("ui", "default_branch", "main"))
	default_branch_field.text_changed.connect(func(value: String): _save_pref("default_branch", value.strip_edges()))
	var history_row := _row(settings_section)
	var history_label := Label.new()
	history_label.text = "History entries shown"
	history_row.add_child(history_label)
	history_count_field = SpinBox.new()
	history_count_field.min_value = 1
	history_count_field.max_value = 200
	history_count_field.step = 1
	history_count_field.value = clampi(int(prefs.get_value("ui", "history_count", 12)), 1, 200)
	history_count_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	history_count_field.value_changed.connect(func(value: float): _save_pref("history_count", int(value)))
	history_row.add_child(history_count_field)
	refresh_on_open = CheckButton.new()
	refresh_on_open.text = "Refresh Git status on open"
	refresh_on_open.button_pressed = bool(prefs.get_value("ui", "refresh_on_open", true))
	refresh_on_open.toggled.connect(func(value: bool): _save_pref("refresh_on_open", value))
	settings_section.add_child(refresh_on_open)
	_note(settings_section, "Destructive operations always require confirmation. History count applies on the next Git status refresh.")
	var settings_row := _row(settings_section)
	var settings_label := Label.new()
	settings_label.text = "Status display"
	settings_row.add_child(settings_label)
	status_display = OptionButton.new()
	status_display.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_display.add_item("Summary and changed files")
	status_display.add_item("Summary only")
	status_display.select(clampi(int(prefs.get_value("ui", "status_display", 0)), 0, 1))
	status_display.item_selected.connect(_status_display_changed)
	settings_row.add_child(status_display)
	log_visible = CheckButton.new()
	log_visible.text = "Show command log"
	log_visible.button_pressed = bool(prefs.get_value("ui", "show_log", true))
	log_visible.toggled.connect(_log_visibility_changed)
	settings_section.add_child(log_visible)
	ignore_button = _button(settings_section, "Review / Add Standard Godot Ignore Rules", func(): _start("ignore_preview"))
	_button(settings_section, "Open Incline Studio Website", func(): OS.shell_open("https://www.inclinestudio.us.ci/"))
	_button(settings_section, "Reset all Incline GitTools settings", _confirm_reset_settings)
	_button(content, "Refresh Git Status", func(): _start("refresh"))
	var scan_button := _button(content, "Refresh Godot Files", func():
		set_filesystem_refreshing(true)
		files_changed.emit()
	)
	scan_button.tooltip_text = "Ask Godot to rescan project files."
	log_section = VBoxContainer.new()
	content.add_child(log_section)
	var log_heading := _row(log_section)
	var log_label := Label.new()
	log_label.text = "Log"
	log_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_heading.add_child(log_label)
	var clear := _button(log_heading, "Clear Log", func(): log_text.clear())
	clear.size_flags_horizontal = Control.SIZE_SHRINK_END
	log_text = _text_pane(log_section, "", 130)
	log_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	log_section.visible = log_visible.button_pressed
	confirm = ConfirmationDialog.new()
	confirm.title = "Connect and upload project?"
	confirm.dialog_text = "Connect this project to the entered remote and upload local files? Existing remote history will be preserved. Review files for secrets, licenses and unwanted assets first."
	confirm.confirmed.connect(func(): _start("setup", pending_setup))
	add_child(confirm)
	review_dialog = ConfirmationDialog.new()
	review_dialog.title = "Local and Remote Files Differ"
	review_dialog.ok_button_text = "Keep Local & Connect"
	review_dialog.confirmed.connect(func(): _start("setup", pending_review))
	review_dialog.canceled.connect(func(): _log("Setup cancelled before importing files or changing the index."))
	add_child(review_dialog)
	operation_confirm = ConfirmationDialog.new()
	operation_confirm.confirmed.connect(_run_confirmed_operation)
	operation_confirm.canceled.connect(func():
		confirmed_action = ""
		confirmed_data.clear()
	)
	add_child(operation_confirm)
	_apply_state()
	if refresh_on_open.button_pressed:
		_start("refresh")
	else:
		status_label.text = "Automatic refresh disabled. Click Refresh Git Status."

# Shared layout helpers for all current and future Unity-style sections.
func _row(parent: Container) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	parent.add_child(row)
	return row

func _section(parent: Container, key: String, title: String, default_open: bool, danger: bool = false) -> VBoxContainer:
	var heading := Button.new()
	heading.flat = true
	heading.alignment = HORIZONTAL_ALIGNMENT_LEFT
	heading.toggle_mode = true
	heading.button_pressed = bool(prefs.get_value("ui", "fold_" + key, default_open))
	heading.text = ("▼ " if heading.button_pressed else "▶ ") + title
	if danger:
		heading.add_theme_color_override("font_color", Color("#e3a0a0"))
	parent.add_child(heading)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 4)
	parent.add_child(body)
	body.visible = heading.button_pressed
	section_buttons[key] = heading
	heading.toggled.connect(func(opened: bool):
		body.visible = opened
		heading.text = ("▼ " if opened else "▶ ") + title
		_save_pref("fold_" + key, opened)
	)
	return body

func _save_pref(key: String, value: Variant) -> void:
	prefs.set_value("ui", key, value)
	prefs.save(PREFS_PATH)

func _note(parent: Container, value: String) -> void:
	var label := Label.new()
	label.text = value
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)

func _status_display_changed(index: int) -> void:
	_save_pref("status_display", index)
	status_text.visible = index == 0

func _log_visibility_changed(visible_now: bool) -> void:
	_save_pref("show_log", visible_now)
	log_section.visible = visible_now

func _style_button(button: Button, role: String) -> void:
	if role == "normal":
		return
	var tint := DANGER if role == "danger" else ACCENT
	for style_name in ["normal", "hover", "pressed", "disabled"]:
		var style := StyleBoxFlat.new()
		style.bg_color = tint
		if style_name == "hover":
			style.bg_color = tint.lightened(0.14)
		elif style_name == "pressed":
			style.bg_color = tint.darkened(0.18)
		elif style_name == "disabled":
			style.bg_color = tint.darkened(0.40)
		style.set_corner_radius_all(3)
		style.content_margin_left = 8
		style.content_margin_right = 8
		style.content_margin_top = 4
		style.content_margin_bottom = 4
		button.add_theme_stylebox_override(style_name, style)
	for color_name in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(color_name, Color("#eeeeee"))
	button.add_theme_color_override("font_disabled_color", Color("#a8a8a8"))

func _pending_button(parent: Container, title: String, role: String = "normal") -> void:
	var button := Button.new()
	button.text = title
	button.disabled = true
	button.tooltip_text = "Not implemented yet."
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_button(button, role)
	parent.add_child(button)

func _field(parent: Container, title: String, placeholder: String) -> LineEdit:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = title
	row.add_child(label)
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	return field

func _button(parent: Container, title: String, callback: Callable, role: String = "normal", height: float = 26) -> Button:
	var button := Button.new()
	button.text = title
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size.y = height
	_style_button(button, role)
	button.pressed.connect(callback)
	parent.add_child(button)
	controls.append(button)
	return button

func _text_pane(parent: Container, title: String, height: float) -> TextEdit:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
	if not title.is_empty():
		var label := Label.new()
		label.text = title
		column.add_child(label)
	var edit := TextEdit.new()
	edit.editable = false
	edit.custom_minimum_size.y = height
	column.add_child(edit)
	return edit

# ---------- GitHub device authorization ----------
# HTTP requests use the editor's normal asynchronous HTTPRequest node.
# No token is persisted, passed to Git, printed, or put in a URL.
func _build_github_section(parent: Container) -> void:
	github_box = VBoxContainer.new()
	parent.add_child(github_box)
	var section := _section(github_box, "github_create", "Create New GitHub Repository", false)
	github_form = VBoxContainer.new()
	section.add_child(github_form)
	github_name = _field(github_form, "Repository name", "MyGodotProject")
	github_name.text = root.trim_suffix("/").get_file().replace(" ", "-")
	github_description = _field(github_form, "Description", "Optional")
	github_description.max_length = 350
	github_private = CheckButton.new()
	github_private.text = "Private repository"
	github_private.button_pressed = true
	github_form.add_child(github_private)
	_note(github_form, "Creates an empty repository in your authorized personal GitHub account. Review the project before uploading.")
	github_begin = _button(github_form, "Create Repository & Push", _begin_github, "accent", 32)
	github_auth_box = VBoxContainer.new()
	# Keep the active authorization visible even if its settings foldout closes.
	github_box.add_child(github_auth_box)
	github_status = Label.new()
	github_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	github_auth_box.add_child(github_status)
	_note(github_auth_box, "1. Copy your one-time code and open GitHub.\n2. Sign in if prompted, paste the code and review permissions.\n3. Authorize Incline GitTools and return to Godot.")
	github_code = LineEdit.new()
	github_code.editable = false
	github_code.alignment = HORIZONTAL_ALIGNMENT_CENTER
	github_code.add_theme_font_size_override("font_size", 24)
	github_code.custom_minimum_size.y = 38
	github_auth_box.add_child(github_code)
	github_expiry = Label.new()
	github_expiry.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	github_auth_box.add_child(github_expiry)
	github_open = Button.new()
	github_open.text = "Copy Code & Open GitHub"
	github_open.custom_minimum_size.y = 34
	_style_button(github_open, "accent")
	github_open.pressed.connect(_github_open_browser)
	github_auth_box.add_child(github_open)
	github_copy = Button.new()
	github_copy.text = "Copy Code Only"
	github_copy.pressed.connect(func(): DisplayServer.clipboard_set(github_user_code))
	github_auth_box.add_child(github_copy)
	_note(github_auth_box, "The code appears here, not in email. Only enter a code from your own editor session at github.com/login/device.")
	github_cancel = Button.new()
	github_cancel.text = "Cancel GitHub Setup"
	github_cancel.pressed.connect(_cancel_github)
	github_auth_box.add_child(github_cancel)
	github_auth_box.hide()
	github_timer = Timer.new()
	github_timer.wait_time = 0.25
	github_timer.timeout.connect(_github_tick)
	add_child(github_timer)
	github_confirm = ConfirmationDialog.new()
	github_confirm.title = "Create GitHub repository?"
	github_confirm.ok_button_text = "Create & Push"
	github_confirm.confirmed.connect(_create_github_repository)
	github_confirm.canceled.connect(_cancel_github)
	add_child(github_confirm)

func _github_remote_changed(_value: String) -> void:
	if github_phase.is_empty():
		# Do not restore an old saved destination after the user edits it.
		prefs.erase_section_key("setup", "created_url")
		prefs.save(PREFS_PATH)
		_update_github_controls()

func _update_github_controls() -> void:
	if not is_instance_valid(github_box):
		return
	var busy := not github_phase.is_empty()
	var eligible: bool = state.get("available", false) and not state.get("repo", false) and remote.text.strip_edges().is_empty()
	github_box.visible = busy or eligible
	github_begin.disabled = not eligible or busy or worker != null or filesystem_refreshing
	github_name.editable = not busy and worker == null and not filesystem_refreshing
	github_description.editable = github_name.editable
	github_private.disabled = not github_name.editable
	github_auth_box.visible = busy
	var code_ready := github_phase == "poll" and not github_user_code.is_empty()
	github_code.visible = code_ready
	github_expiry.visible = code_ready
	github_open.visible = code_ready
	github_copy.visible = code_ready
	github_open.disabled = not code_ready
	github_copy.disabled = not code_ready
	github_cancel.text = "Stop waiting (check GitHub afterward)" if github_phase == "create" else "Cancel GitHub Setup"

func _begin_github() -> void:
	if worker != null or shutting_down or filesystem_refreshing or addon_update_pending or not github_phase.is_empty():
		return
	if not state.get("available", false) or state.get("repo", false) or not remote.text.strip_edges().is_empty():
		_log("Repository creation requires a fresh project with no existing local repository or remote URL.")
		return
	var repo_name := github_name.text.strip_edges()
	var pattern := RegEx.new()
	pattern.compile("^[A-Za-z0-9_.-]{1,100}$")
	if pattern.search(repo_name) == null or repo_name in [".", ".."]:
		_log("Use 1–100 letters, numbers, periods, hyphens or underscores for the repository name.")
		return
	github_requested = {"name": repo_name, "description": github_description.text.strip_edges(), "private": github_private.button_pressed,
		"author": author.text.strip_edges(), "email": email.text.strip_edges()}
	github_phase = "device"
	github_opened = false
	github_open.text = "Copy Code & Open GitHub"
	github_status.text = "Requesting a GitHub device authorization code…"
	for button in controls:
		button.disabled = true
	for field in [remote, author, email, message]:
		field.editable = false
	stage_mode.disabled = true
	status_display.disabled = true
	_update_branch_stash_controls()
	_update_danger_settings()
	_update_commit_controls()
	_update_github_controls()
	github_timer.start()
	var scope := "repo" if github_requested["private"] else "public_repo"
	_github_request("https://github.com/login/device/code", HTTPClient.METHOD_POST,
		"client_id=" + GITHUB_CLIENT_ID.uri_encode() + "&scope=" + scope.uri_encode(), false)

func _github_request(url: String, method: HTTPClient.Method, body: String, api: bool) -> void:
	if github_http != null:
		_fail_github("A GitHub request is already active.")
		return
	var request := HTTPRequest.new()
	github_http = request
	request.timeout = 30.0
	request.max_redirects = 0
	request.body_size_limit = 1024 * 1024
	add_child(request)
	request.request_completed.connect(_github_response)
	var headers := PackedStringArray(["Accept: application/json", "User-Agent: Incline-GitTools-Godot"])
	if api:
		headers = PackedStringArray(["Accept: application/vnd.github+json", "User-Agent: Incline-GitTools-Godot",
			"Authorization: Bearer " + github_token, "X-GitHub-Api-Version: " + GITHUB_API_VERSION])
	if method == HTTPClient.METHOD_POST:
		headers.append("Content-Type: application/json" if api else "Content-Type: application/x-www-form-urlencoded")
	if request.request(url, headers, method, body) != OK:
		_fail_github("Could not start the GitHub request.")

func _github_response(result: int, status: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var request := github_http
	github_http = null
	if is_instance_valid(request):
		request.queue_free()
	if shutting_down or github_phase.is_empty():
		return
	if result != HTTPRequest.RESULT_SUCCESS:
		_fail_github("GitHub network request failed (result %d)." % result)
		return
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not parsed is Dictionary:
		_fail_github("GitHub returned an unexpected response (HTTP %d)." % status)
		return
	var payload: Dictionary = parsed
	match github_phase:
		"device":
			var expires := int(payload.get("expires_in", 0))
			github_device_code = str(payload.get("device_code", ""))
			github_user_code = str(payload.get("user_code", ""))
			if status != 200 or github_device_code.is_empty() or github_user_code.is_empty() or expires <= 0 or str(payload.get("verification_uri", "")) != GITHUB_DEVICE_URL:
				_fail_github("Could not start device authorization. Check GitHub application configuration.")
				return
			github_interval = maxi(5, int(payload.get("interval", 5)))
			github_expires_at = Time.get_ticks_msec() + expires * 1000
			github_next_poll = Time.get_ticks_msec() + github_interval * 1000
			github_phase = "poll"
			github_code.text = github_user_code
			github_status.text = "Your authorization code is ready. Follow the instructions below."
			_update_github_controls()
			_github_tick()
		"poll":
			var token: String = str(payload.get("access_token", ""))
			var error_code: String = str(payload.get("error", ""))
			if status == 200 and not token.is_empty():
				github_token = token
				github_device_code = ""
				github_user_code = ""
				github_code.clear()
				github_phase = "account"
				github_status.text = "Checking the authorized GitHub account…"
				_update_github_controls()
				_github_request("https://api.github.com/user", HTTPClient.METHOD_GET, "", true)
			elif error_code in ["authorization_pending", "slow_down"]:
				if error_code == "slow_down":
					github_interval += 5
				github_next_poll = Time.get_ticks_msec() + github_interval * 1000
			else:
				_fail_github("GitHub authorization was declined, expired or failed. Start again.")
		"account":
			github_account = str(payload.get("login", ""))
			var login_pattern := RegEx.new()
			login_pattern.compile("^[A-Za-z0-9-]{1,100}$")
			if status != 200 or login_pattern.search(github_account) == null:
				_fail_github("Could not verify the authorized GitHub account.")
				return
			github_phase = "confirm"
			github_status.text = "GitHub authorized. Confirm your repository and upload."
			var visibility := "private" if github_requested["private"] else "PUBLIC"
			github_confirm.dialog_text = "Create %s repository %s/%s and commit and upload this Godot project?\n\nReview the project for secrets, licensed content and unwanted files. Git ignore rules do not exclude every sensitive file." % [visibility, github_account, github_requested["name"]]
			github_confirm.popup_centered(Vector2i(600, 250))
		"create":
			var expected := github_account + "/" + str(github_requested["name"])
			var full_name: String = str(payload.get("full_name", ""))
			var url: String = str(payload.get("clone_url", ""))
			if status != 201 or full_name.to_lower() != expected.to_lower() or url.to_lower() != ("https://github.com/" + expected + ".git").to_lower() or payload.get("private", null) != github_requested["private"]:
				_fail_github("Repository creation did not return the expected result (HTTP %d)." % status)
				return
			var setup_data := {"url": url, "name": github_requested["author"], "email": github_requested["email"]}
			# Store only the non-secret destination for recovery if first push fails.
			remote.text = url
			prefs.set_value("setup", "created_url", url)
			prefs.save(PREFS_PATH)
			_clear_github()
			_log("Created GitHub repository: " + full_name + ". Connecting with your configured Git credentials.")
			_apply_state()
			_start("setup", setup_data)

func _github_tick() -> void:
	if github_phase != "poll":
		return
	var remaining := maxi(0, int(ceil(float(github_expires_at - Time.get_ticks_msec()) / 1000.0)))
	github_expiry.text = "Code expires in %d:%02d" % [int(float(remaining) / 60.0), remaining % 60]
	if remaining == 0:
		_fail_github("Authorization code expired. Start again.")
		return
	if github_http != null or Time.get_ticks_msec() < github_next_poll:
		return
	_github_request("https://github.com/login/oauth/access_token", HTTPClient.METHOD_POST,
		"client_id=" + GITHUB_CLIENT_ID.uri_encode() + "&device_code=" + github_device_code.uri_encode() +
		"&grant_type=" + "urn:ietf:params:oauth:grant-type:device_code".uri_encode(), false)

func _github_open_browser() -> void:
	if github_phase != "poll" or github_user_code.is_empty():
		return
	DisplayServer.clipboard_set(github_user_code)
	github_opened = true
	github_open.text = "Copy Code & Reopen GitHub"
	github_status.text = "Waiting for authorization. Paste the copied code on GitHub, then return to Godot."
	if OS.shell_open(GITHUB_DEVICE_URL) != OK:
		github_status.text = "Could not open the browser. Open https://github.com/login/device manually and paste your code."

func _create_github_repository() -> void:
	if github_phase != "confirm" or github_token.is_empty():
		return
	if worker != null or shutting_down or filesystem_refreshing or DirAccess.dir_exists_absolute(root.path_join(".git")) or FileAccess.file_exists(root.path_join(".git")):
		_fail_github("Local repository state changed. No remote creation request was sent.")
		return
	github_phase = "create"
	github_status.text = "Creating " + github_account + "/" + str(github_requested["name"]) + "…"
	_update_github_controls()
	_github_request("https://api.github.com/user/repos", HTTPClient.METHOD_POST,
		JSON.stringify({"name": github_requested["name"], "description": github_requested["description"], "private": github_requested["private"], "auto_init": false}), true)

func _cancel_github() -> void:
	if github_phase.is_empty():
		return
	var message_text := "GitHub setup cancelled."
	if github_phase == "create":
		message_text = "Creation request interrupted. Check your GitHub account before retrying; the repository may already exist."
	_clear_github()
	_log(message_text)
	_apply_state()

func _fail_github(reason: String) -> void:
	if github_phase == "create":
		reason += " Check your GitHub account before retrying; creation may already have succeeded."
	_clear_github()
	_log(reason)
	_apply_state()

func _clear_github() -> void:
	github_phase = ""
	if is_instance_valid(github_timer):
		github_timer.stop()
	if is_instance_valid(github_http):
		github_http.cancel_request()
		github_http.queue_free()
	github_http = null
	github_device_code = ""
	github_user_code = ""
	github_token = ""
	github_account = ""
	github_requested.clear()
	if is_instance_valid(github_code):
		github_code.clear()
	if is_instance_valid(github_confirm):
		github_confirm.hide()
	if is_instance_valid(github_auth_box):
		github_auth_box.hide()

# ---------- Branches, stashes and tags ----------
func _dropdown(parent: Container, title: String) -> OptionButton:
	var row := _row(parent)
	var label := Label.new()
	label.text = title
	row.add_child(label)
	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.fit_to_longest_item = false
	row.add_child(picker)
	return picker

func _selected_branch() -> Dictionary:
	if branch_picker.selected < 0 or branch_picker.item_count == 0:
		return {}
	var value: Variant = branch_picker.get_item_metadata(branch_picker.selected)
	return value if value is Dictionary else {}

func _selected_stash() -> Dictionary:
	if stash_picker.selected < 0 or stash_picker.item_count == 0:
		return {}
	var value: Variant = stash_picker.get_item_metadata(stash_picker.selected)
	return value if value is Dictionary else {}

func _refresh_branch_stash_lists() -> void:
	var previous_branch := _selected_branch()
	var previous_stash := _selected_stash()
	branch_picker.clear()
	var selected_branch_index := -1
	var current_index := -1
	var branch: String = str(state.get("branch", ""))
	branch_current.text = "Current: " + (branch if not branch.is_empty() else "(none)")
	for name in state.get("branches", PackedStringArray()):
		var index := branch_picker.item_count
		branch_picker.add_item(str(name))
		var entry := {"branch": str(name), "remote": false}
		branch_picker.set_item_metadata(index, entry)
		if entry == previous_branch:
			selected_branch_index = index
		if name == branch:
			current_index = index
	for ref in state.get("remote_branches", PackedStringArray()):
		var index := branch_picker.item_count
		var entry := {"branch": str(ref), "remote": true}
		branch_picker.add_item("Remote: " + str(ref).trim_prefix("refs/remotes/"))
		branch_picker.set_item_metadata(index, entry)
		if entry == previous_branch:
			selected_branch_index = index
	if branch_picker.item_count == 0:
		branch_picker.add_item("No branches — fetch remote branches")
		branch_picker.set_item_metadata(0, {})
		branch_picker.select(0)
	else:
		branch_picker.select(selected_branch_index if selected_branch_index >= 0 else maxi(current_index, 0))
	stash_picker.clear()
	var selected_stash_index := 0
	for entry in state.get("stashes", []):
		var index := stash_picker.item_count
		stash_picker.add_item(str(entry["label"]))
		stash_picker.set_item_metadata(index, entry)
		if entry["oid"] == previous_stash.get("oid", ""):
			selected_stash_index = index
	if stash_picker.item_count == 0:
		stash_picker.add_item("No stashes")
		stash_picker.set_item_metadata(0, {})
	stash_picker.select(selected_stash_index)

func _update_branch_stash_controls() -> void:
	if not is_instance_valid(branch_picker):
		return
	var ready: bool = state.get("available", false) and state.get("head", false)
	var locked := not ready or worker != null or filesystem_refreshing or addon_update_pending or shutting_down or not github_phase.is_empty()
	var selected := _selected_branch()
	var remote_only: bool = selected.get("remote", false)
	var different: bool = not selected.is_empty() and (remote_only or selected.get("branch", "") != str(state.get("branch", "")))
	branch_picker.disabled = locked or selected.is_empty()
	switch_button.text = "Track & Switch" if remote_only else "Switch Branch"
	switch_button.disabled = locked or not different
	stash_switch_button.disabled = locked or not different
	force_switch_button.disabled = locked or not different or state.get("status", "Status unavailable.") == "Status unavailable."
	delete_branch_button.disabled = locked or not different or remote_only
	new_branch.editable = not locked
	create_branch_button.disabled = locked or new_branch.text.strip_edges().is_empty()
	stash_message.editable = not locked
	stash_untracked.disabled = locked
	var has_stash := not _selected_stash().is_empty()
	stash_picker.disabled = locked or not has_stash
	stash_pop_button.disabled = locked or not has_stash
	stash_apply_button.disabled = locked or not has_stash
	push_tags_button.disabled = locked or str(state.get("origin", "")).is_empty()

func _switch_branch() -> void:
	var selected := _selected_branch()
	if not selected.is_empty():
		_start("branch_switch", selected)

func _stash_switch() -> void:
	var selected := _selected_branch()
	if not selected.is_empty():
		_start("branch_stash_switch", selected)

func _force_switch() -> void:
	var selected := _selected_branch().duplicate(true)
	if selected.is_empty() or state.get("status", "Status unavailable.") == "Status unavailable.":
		return
	var name: String = str(selected["branch"])
	var label: String = name.trim_prefix("refs/remotes/") if selected.get("remote", false) else name
	selected["confirmed"] = true
	selected["source_branch"] = state.get("branch", "")
	selected["source_head"] = state.get("head_oid", "")
	selected["source_status"] = state.get("status", "")
	_confirm_operation("Force Switch Branch?", "Switch from %s to %s?\n\nThis permanently discards staged and unstaged changes and may overwrite/delete obstructing untracked or ignored files. Existing commits and stashes are not intentionally removed. Save open editor files first.\n\nThis cannot be undone for uncommitted files." % [selected["source_branch"], label], "branch_force_switch", selected)

func _create_branch() -> void:
	var name := new_branch.text.strip_edges()
	if not name.is_empty():
		_start("branch_create", {"branch": name})

func _confirm_operation(title: String, description: String, action: String, data: Dictionary) -> void:
	if worker != null or filesystem_refreshing or addon_update_pending or not github_phase.is_empty():
		return
	confirmed_action = action
	confirmed_data = data.duplicate(true)
	operation_confirm.title = title
	operation_confirm.dialog_text = description
	operation_confirm.popup_centered(Vector2i(540, 200))

func _run_confirmed_operation() -> void:
	var action := confirmed_action
	var data := confirmed_data.duplicate(true)
	confirmed_action = ""
	confirmed_data.clear()
	if action == "reset_settings":
		_reset_settings()
	elif not action.is_empty():
		_start(action, data)

func _confirm_delete_branch() -> void:
	var selected := _selected_branch()
	var name: String = str(selected.get("branch", ""))
	if selected.get("remote", false) or name.is_empty() or name == state.get("branch", ""):
		return
	_confirm_operation("Delete Local Branch?", "Delete local branch %s?\nGit will refuse if it is not fully merged according to its normal safe-delete rules. No remote branch will be deleted." % name, "branch_delete", {"branch": name})

func _stash_changes() -> void:
	_start("stash", {"message": stash_message.text.strip_edges(), "untracked": stash_untracked.button_pressed})

func _restore_stash(pop: bool) -> void:
	var entry := _selected_stash()
	if not entry.is_empty():
		_start("stash_pop" if pop else "stash_apply", {"ref": entry["ref"], "oid": entry["oid"]})

func _confirm_push_tags() -> void:
	_confirm_operation("Push Tags?", "Push all local Git tags to origin? Existing remote tags will not be force-updated.", "push_tags", {})

# ---------- Danger Zone and settings ----------
func _danger_context() -> Dictionary:
	return {"branch": state.get("branch", ""), "head_oid": state.get("head_oid", ""), "origin": state.get("origin", ""),
		"origin_oid": state.get("origin_oid", ""), "push_urls": state.get("push_urls", ""), "status": state.get("status", "")}

func _confirm_danger(action: String) -> void:
	var context := _danger_context()
	var branch: String = str(context["branch"])
	match action:
		"force_push":
			_confirm_operation("Force Push (lease)?", "Rewrite origin/%s to your local commit %s?\nExpected remote commit: %s\nThis can replace remote history. Git will reject if the expected remote commit changed." % [branch, str(context["head_oid"]).left(12), str(context["origin_oid"]).left(12)], action, context)
		"force_pull":
			_confirm_operation("Force Pull?", "Fetch origin/%s and hard-reset the current branch to it?\nLocal commits and tracked edits may be lost. Obstructing untracked files may also be removed. This cannot be undone for uncommitted files." % branch, action, context)
		"discard_tracked":
			_confirm_operation("Discard Tracked Changes?", "Restore staged and unstaged tracked changes to HEAD? Newly staged files may be removed. Uncommitted changes cannot be recovered by Git.", action, context)

func _preview_clean() -> void:
	_start("clean_preview", _danger_context())

func _show_clean_review(review: Dictionary) -> void:
	var preview: String = str(review["preview"])
	# Show a bounded preview in the dialog; the complete returned list is in the log.
	var display := preview.left(1800)
	if preview.length() > 1800:
		display += "\n… See command log for the full preview."
	_confirm_operation("Delete Untracked Files?", "Permanently remove the following non-ignored untracked files and directories?\n\n%s\n\nIgnored files and nested repositories are excluded by Git. Save your work first." % display, "clean_untracked", review)

func _show_ignore_review(review: Dictionary) -> void:
	var missing: PackedStringArray = review["missing"]
	_confirm_operation("Add Godot Ignore Rules?", "Prepend these missing rules to .gitignore?\n\n%s\n\nExisting custom rules and negations are preserved; already tracked files are not removed from Git." % "\n".join(missing), "ignore_apply", review)

func _confirm_reset_settings() -> void:
	_confirm_operation("Reset GitTools Settings?", "Restore interface and GitTools preferences to their defaults? Repository files, Git configuration and saved connection recovery URL are not changed.", "reset_settings", {})

func _reset_settings() -> void:
	if prefs.has_section("ui"):
		prefs.erase_section("ui")
	default_branch_field.text = "main"
	history_count_field.value = 12
	refresh_on_open.set_pressed_no_signal(true)
	stage_mode.select(0)
	status_display.select(0)
	status_text.show()
	log_visible.set_pressed_no_signal(true)
	log_section.show()
	stash_untracked.set_pressed_no_signal(false)
	amend_commit.set_pressed_no_signal(false)
	push_after_commit.set_pressed_no_signal(false)
	var open_defaults := ["status", "commit", "sync", "history"]
	for key in section_buttons:
		var heading: Button = section_buttons[key]
		heading.button_pressed = key in open_defaults
	prefs.save(PREFS_PATH)
	_log("GitTools preferences reset. History count updates on the next refresh.")
	_apply_state()

func _update_danger_settings() -> void:
	if not is_instance_valid(force_push_button):
		return
	var busy := worker != null or filesystem_refreshing or addon_update_pending or shutting_down or not github_phase.is_empty()
	var ready: bool = state.get("available", false) and state.get("head", false) and not busy
	var branch: String = str(state.get("branch", "HEAD"))
	var origin_ready: bool = ready and branch != "HEAD" and Git.valid_remote(str(state.get("origin", "")))
	force_push_button.disabled = not origin_ready or str(state.get("origin_oid", "")).is_empty() or state.get("push_urls", "") != state.get("origin", "")
	force_pull_button.disabled = not origin_ready or state.get("status", "") == "Status unavailable."
	discard_button.disabled = not ready or state.get("status", "") == "Status unavailable."
	clean_button.disabled = not ready
	ignore_button.disabled = busy or not state.get("available", false)
	default_branch_field.editable = not busy
	history_count_field.editable = not busy
	refresh_on_open.disabled = busy

func _confirm_setup() -> void:
	if not Git.valid_remote(remote.text.strip_edges()):
		_log("Enter an HTTPS or SSH URL without embedded credentials.")
		return
	pending_setup = {"url": remote.text.strip_edges(), "name": author.text.strip_edges(), "email": email.text.strip_edges()}
	confirm.popup_centered(Vector2i(520, 180))

func _save_identity() -> void:
	var name := identity_name.text.strip_edges()
	var email_address := identity_email.text.strip_edges()
	if name.is_empty() or email_address.is_empty():
		_log("Enter both Git author name and email.")
		return
	_start("identity", {"name": name, "email": email_address})

func _update_commit_controls() -> void:
	if not is_instance_valid(commit_button):
		return
	var busy := worker != null or filesystem_refreshing or addon_update_pending or shutting_down or not github_phase.is_empty()
	var ready: bool = state.get("head", false) and state.get("available", false)
	var identity_ok: bool = state.get("identity", false)
	identity_box.visible = ready and not identity_ok
	identity_name.editable = not busy
	identity_email.editable = not busy
	amend_commit.disabled = busy or not ready or state.get("branch", "") == "HEAD"
	push_after_commit.disabled = busy or not ready
	commit_button.text = "Commit & Push" if push_after_commit.button_pressed else "Commit"
	commit_push_button.visible = not push_after_commit.button_pressed
	var allowed := ready and identity_ok and not busy and (amend_commit.button_pressed or not message.text.strip_edges().is_empty())
	commit_button.disabled = not allowed
	commit_push_button.disabled = not allowed

func _commit(push_after: bool) -> void:
	var amend := amend_commit.button_pressed
	if not amend and message.text.strip_edges().is_empty():
		_log("Enter a commit message.")
		return
	var action := "commit_push" if push_after else "commit"
	var data := {"message": message.text.strip_edges(), "stage": stage_mode.selected, "amend": amend,
		"head_oid": state.get("head_oid", ""), "branch": state.get("branch", "")}
	if amend:
		_confirm_operation("Amend Last Commit?", "Rewrite the last commit on %s (%s)?\nLeave the message empty to keep the previous message. If already published, a later ordinary push may be rejected; no force push is automatic." % [data["branch"], str(data["head_oid"]).left(12)], action, data)
	else:
		_start(action, data)

func _start(action: String, data: Dictionary = {}) -> void:
	if worker != null or shutting_down or filesystem_refreshing or addon_update_pending or not github_phase.is_empty():
		return
	current_action = action
	started_at = Time.get_ticks_msec()
	data = data.duplicate(true)
	data["history_count"] = int(history_count_field.value)
	if action == "setup" and not data.has("default_branch"):
		data["default_branch"] = default_branch_field.text.strip_edges()
	job_runner = Git.new()
	live_streamed = false
	progress_phase = ""
	progress.indeterminate = true
	progress.show_percentage = false
	cancel_transfer.hide()
	worker = Thread.new()
	var err := worker.start(job_runner.perform.bind(root, action, data.duplicate(true)))
	if err != OK:
		worker = null
		job_runner = null
		_log("Could not start Git worker: " + str(err))
		return
	for button in controls:
		button.disabled = true
	for field in [remote, author, email, message]:
		field.editable = false
	stage_mode.disabled = true
	status_display.disabled = true
	progress_box.show()
	progress_label.text = _action_label(action) + "…"
	_update_branch_stash_controls()
	_update_danger_settings()
	_update_commit_controls()
	_update_github_controls()
	set_process(true)

func _cancel_transfer() -> void:
	if worker == null or job_runner == null:
		return
	job_runner.request_cancel()
	cancel_transfer.disabled = true

func _render_transfer_progress() -> void:
	if job_runner == null:
		return
	var live: Dictionary = job_runner.progress_snapshot()
	var phase: String = str(live.get("phase", ""))
	var percent: int = int(live.get("percent", -1))
	var speed: String = str(live.get("speed", ""))
	var elapsed := float(Time.get_ticks_msec() - started_at) / 1000.0
	progress_phase = phase
	progress.indeterminate = percent < 0
	progress.show_percentage = percent >= 0
	if percent >= 0:
		progress.value = percent
	var details := _action_label(current_action)
	if not phase.is_empty():
		details += " — " + phase
	if not speed.is_empty():
		details += " — " + speed
	progress_label.text = "%s   %.1fs" % [details, elapsed]
	var requested: bool = live.get("cancel_requested", false)
	cancel_transfer.visible = bool(live.get("can_cancel", false)) or requested
	cancel_transfer.disabled = requested or not bool(live.get("can_cancel", false))
	cancel_transfer.text = "Cancellation requested…" if requested else "Cancel Transfer"
	var lines: Array = live.get("lines", [])
	if not lines.is_empty():
		live_streamed = true
		_log("\n".join(PackedStringArray(lines)))

func _result_summary(value: String) -> String:
	# Git emits hundreds of carriage-return progress updates. Keep the
	# actual command outcome without reprinting every progress frame.
	var regex := RegEx.new()
	regex.compile("(?i)^(?:remote:\\s*)?[^:]+:\\s*\\d{1,3}%")
	var kept := PackedStringArray()
	for line in value.replace("\r", "\n").split("\n", false):
		if regex.search(line.strip_edges()) == null:
			kept.append(line)
	return "\n".join(kept).right(16000)

func _process(_delta: float) -> void:
	if worker == null:
		set_process(false)
		return
	_render_transfer_progress()
	if worker.is_alive():
		return
	var response: Dictionary = worker.wait_to_finish()
	_render_transfer_progress()
	worker = null
	job_runner = null
	cancel_transfer.hide()
	progress_box.hide()
	var action := current_action
	current_action = ""
	state = response["state"]
	var result: Dictionary = response["result"]
	if action != "refresh":
		_log(("%s — exit %s\n%s" % [action, result["code"], _result_summary(str(result["text"]))]).strip_edges())
	elif not state.get("available", false):
		_log(str(state.get("message", "Git status unavailable.")))
	if action in ["commit", "commit_push"] and (int(result["code"]) == 0 or result.get("commit_completed", false)):
		message.clear()
		amend_commit.set_pressed_no_signal(false)
	if int(result["code"]) == 0:
		if action == "identity":
			identity_name.clear()
			identity_email.clear()
		elif action == "branch_create":
			new_branch.clear()
		elif action == "stash":
			stash_message.clear()
	_apply_state()
	if result.has("clean_review"):
		_show_clean_review(result["clean_review"])
	elif result.has("ignore_review"):
		_show_ignore_review(result["ignore_review"])
	if action == "setup" and state.get("head", false):
		prefs.erase_section_key("setup", "created_url")
		prefs.save(PREFS_PATH)
	if result.has("review"):
		pending_review = result["review"]
		var conflicts: Array = pending_review["conflicts"]
		var preview := ""
		for i in range(mini(12, conflicts.size())):
			preview += str(conflicts[i]) + "\n"
		if conflicts.size() > 12:
			preview += "... and %d more\n" % (conflicts.size() - 12)
		review_dialog.dialog_text = "%d overlapping file(s) differ:\n\n%s\nKeep local versions and import %d missing remote file(s)? Remote versions remain in Git history. Cancel leaves project files untouched." % [conflicts.size(), preview, pending_review["missing"].size()]
		review_dialog.popup_centered(Vector2i(620, 340))
		set_process(false)
		return
	if action in WORKTREE_ACTIONS:
		set_filesystem_refreshing(true)
		files_changed.emit()
	set_process(false)

# The editor plugin owns filesystem scanning; Git buttons remain blocked
# until the scan finishes. This is separate from network progress.
func set_filesystem_refreshing(value: bool) -> void:
	if addon_update_pending:
		return
	if value and not github_phase.is_empty():
		_cancel_github()
	filesystem_refreshing = value
	if value:
		for button in controls:
			button.disabled = true
		for field in [remote, author, email, message]:
			field.editable = false
		stage_mode.disabled = true
		status_display.disabled = true
		progress.indeterminate = true
		progress.show_percentage = false
		cancel_transfer.hide()
		progress_label.text = "Refreshing Godot project files…"
		progress_box.show()
		_update_branch_stash_controls()
		_update_danger_settings()
		_update_commit_controls()
		_update_github_controls()
	else:
		progress_box.hide()
		_apply_state()

func mark_update_pending() -> void:
	addon_update_pending = true
	set_filesystem_refreshing(true)
	# Keep the existing panel intact and locked until the project reopens.
	filesystem_refreshing = true
	for button in controls:
		button.disabled = true
	for field in [remote, author, email, message]:
		field.editable = false
	stage_mode.disabled = true
	status_display.disabled = true
	progress_box.hide()
	status_label.text = "GitTools updated. Save your work and reopen the project to activate the new version."
	_log("Git operation finished. GitTools scripts changed on disk; automatic self-reload skipped. Reopen the project before using GitTools again.")
	_update_branch_stash_controls()
	_update_danger_settings()
	_update_commit_controls()
	_update_github_controls()

func _action_label(action: String) -> String:
	match action:
		"setup": return "Connecting repository"
		"refresh": return "Reading Git status"
		"identity": return "Saving repository Git identity"
		"commit": return "Committing changes"
		"commit_push": return "Committing and pushing"
		"push": return "Pushing commits"
		"pull": return "Pulling changes"
		"rebase": return "Pulling with rebase"
		"fetch": return "Fetching remote refs"
		"branch_switch": return "Switching branch"
		"branch_stash_switch": return "Stashing and switching branch"
		"branch_force_switch": return "Force switching branch"
		"branch_create": return "Creating and switching branch"
		"branch_delete": return "Deleting local branch"
		"stash": return "Stashing changes"
		"stash_pop": return "Restoring and popping stash"
		"stash_apply": return "Applying stash"
		"push_tags": return "Pushing tags"
		"force_push": return "Force pushing with lease"
		"force_pull": return "Fetching before hard reset"
		"discard_tracked": return "Restoring tracked files"
		"clean_preview": return "Previewing untracked files"
		"clean_untracked": return "Deleting non-ignored untracked files"
		"ignore_preview": return "Reviewing ignore rules"
		"ignore_apply": return "Adding Godot ignore rules"
		_: return "Running Git"

func _update_summary() -> void:
	var raw: String = state.get("status", "")
	var staged := 0
	var unstaged := 0
	var untracked := 0
	var head_line := ""
	for line in raw.split("\n", false):
		if line.begins_with("##"):
			head_line = line.trim_prefix("## ")
		elif line.begins_with("??"):
			untracked += 1
		elif line.length() >= 2 and not line.begins_with("!!"):
			if line[0] != " ":
				staged += 1
			if line[1] != " ":
				unstaged += 1
	summary_label.text = "%s\nStaged: %d   |   Unstaged: %d   |   Untracked: %d" % [head_line, staged, unstaged, untracked]
	if raw == "Status unavailable.":
		summary_label.text = raw

func _apply_state() -> void:
	var available: bool = state.get("available", false)
	var ready: bool = state.get("repo", false) and state.get("head", false)
	setup_box.visible = not ready
	sync_box.visible = ready
	status_label.text = str(state.get("message", "Checking Git…"))
	if ready:
		status_label.text += "   |   Branch: " + str(state.get("branch", "?")) + "   |   Upstream: " + str(state.get("upstream", ""))
	var origin: String = state.get("origin", "")
	if Git.valid_remote(origin):
		remote.text = origin
		connected_remote.text = origin
	else:
		connected_remote.text = "(not configured or contains unsupported credentials)"
	status_text.text = str(state.get("status", ""))
	status_text.set_caret_line(0)
	status_text.scroll_vertical = 0
	history_text.text = str(state.get("history", ""))
	history_text.set_caret_line(0)
	history_text.scroll_vertical = 0
	_update_summary()
	status_text.visible = status_display.selected == 0
	for button in controls:
		button.disabled = not available and button.text not in ["Refresh Git Status", "Refresh Godot Files", "Clear Log", "Open Incline Studio Website", "Reset all Incline GitTools settings"]
	for field in [remote, author, email, message]:
		field.editable = true
	stage_mode.disabled = false
	status_display.disabled = false
	_refresh_branch_stash_lists()
	_update_branch_stash_controls()
	_update_danger_settings()
	_update_commit_controls()
	_update_github_controls()

func _log(value: String) -> void:
	# Redact common URL userinfo before showing command results.
	var regex := RegEx.new()
	regex.compile("(?i)(https?://)[^/\\s]+@")
	var clean := regex.sub(value, "$1[redacted]@", true)
	log_text.text = (log_text.text + "[" + Time.get_time_string_from_system() + "] " + clean + "\n").right(60000)
	log_text.set_caret_line(maxi(0, log_text.get_line_count() - 1))
	log_text.scroll_vertical = log_text.get_line_count()

func shutdown() -> void:
	shutting_down = true
	_clear_github()
	# Join before freeing any script. If a cancellable transfer is active,
	# ask the worker to interrupt its process tree first.
	if worker != null:
		if job_runner != null:
			job_runner.request_cancel()
		worker.wait_to_finish()
		worker = null
		job_runner = null
		if current_action in WORKTREE_ACTIONS:
			files_changed.emit()

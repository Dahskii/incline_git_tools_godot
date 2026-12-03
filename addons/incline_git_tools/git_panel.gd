@tool
extends VBoxContainer

signal files_changed
const Git = preload("res://addons/incline_git_tools/git_runner.gd")
const VERSION = "0.3.1"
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
	message = _field(commit_section, "Commit message", "")
	stage_mode = OptionButton.new()
	stage_mode.add_item("Stage all (add -A)")
	stage_mode.add_item("Stage tracked only (add -u)")
	stage_mode.add_item("Commit staged only")
	stage_mode.select(clampi(int(prefs.get_value("ui", "stage_mode", 0)), 0, 2))
	stage_mode.item_selected.connect(func(index: int): _save_pref("stage_mode", index))
	commit_section.add_child(stage_mode)
	var commits := _row(commit_section)
	_button(commits, "Commit", func(): _commit(false), "normal", 30)
	_button(commits, "Commit & Push", func(): _commit(true), "accent", 30)
	var sync_section := _section(sync_box, "sync", "Push / Pull", true)
	var sync := _row(sync_section)
	_button(sync, "Pull", func(): _start("pull"), "normal", 32)
	_button(sync, "Push", func(): _start("push"), "accent", 32)
	var secondary := _row(sync_section)
	_button(secondary, "Pull (rebase)", func(): _start("rebase"))
	_button(secondary, "Fetch", func(): _start("fetch"))
	_pending_button(secondary, "Push tags")
	_pending_button(sync_section, "Force Push (lease)", "danger")
	var branch_section := _section(sync_box, "branches", "Branches", false)
	_note(branch_section, "Branch switching, creation and deletion will be added in the branch milestone.")
	var stash_section := _section(sync_box, "stash", "Stash", false)
	_note(stash_section, "Stash controls will be added in the stash milestone.")
	var history_section := _section(sync_box, "history", "History", true)
	history_text = _text_pane(history_section, "", 130)
	var danger_section := _section(sync_box, "danger", "Danger Zone", false, true)
	_note(danger_section, "Warning: these commands discard work. There is no undo. Not available in this build.")
	_pending_button(danger_section, "Force Pull (discard local changes)", "danger")
	_pending_button(danger_section, "Discard all tracked changes", "danger")
	_pending_button(danger_section, "Delete all untracked files", "danger")
	var settings_section := _section(sync_box, "settings", "Settings", false)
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
	_apply_state()
	_start("refresh")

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

func _confirm_setup() -> void:
	if not Git.valid_remote(remote.text.strip_edges()):
		_log("Enter an HTTPS or SSH URL without embedded credentials.")
		return
	pending_setup = {"url": remote.text.strip_edges(), "name": author.text.strip_edges(), "email": email.text.strip_edges()}
	confirm.popup_centered(Vector2i(520, 180))

func _commit(push_after: bool) -> void:
	if message.text.strip_edges().is_empty():
		_log("Enter a commit message.")
		return
	_start("commit_push" if push_after else "commit", {"message": message.text.strip_edges(), "stage": stage_mode.selected})

func _start(action: String, data: Dictionary = {}) -> void:
	if worker != null or shutting_down or filesystem_refreshing:
		return
	current_action = action
	started_at = Time.get_ticks_msec()
	worker = Thread.new()
	var err := worker.start(Git.perform.bind(root, action, data.duplicate(true)))
	if err != OK:
		worker = null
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
	set_process(true)

func _process(_delta: float) -> void:
	if worker == null:
		set_process(false)
		return
	if worker.is_alive():
		progress_label.text = "%s…  %.1fs" % [_action_label(current_action), (Time.get_ticks_msec() - started_at) / 1000.0]
		return
	var response: Dictionary = worker.wait_to_finish()
	worker = null
	progress_box.hide()
	var action := current_action
	current_action = ""
	state = response["state"]
	var result: Dictionary = response["result"]
	if action != "refresh":
		_log(("%s — exit %s\n%s" % [action, result["code"], result["text"]]).strip_edges())
	if int(result["code"]) == 0 and (action == "commit" or action == "commit_push"):
		message.clear()
	_apply_state()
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
	if action in ["setup", "pull", "rebase"]:
		set_filesystem_refreshing(true)
		files_changed.emit()
	set_process(false)

# The editor plugin owns filesystem scanning; Git buttons remain blocked
# until the scan finishes. This is separate from network progress.
func set_filesystem_refreshing(value: bool) -> void:
	filesystem_refreshing = value
	if value:
		for button in controls:
			button.disabled = true
		for field in [remote, author, email, message]:
			field.editable = false
		stage_mode.disabled = true
		status_display.disabled = true
		progress.indeterminate = true
		progress_label.text = "Refreshing Godot project files…"
		progress_box.show()
	else:
		progress_box.hide()
		_apply_state()

func _action_label(action: String) -> String:
	match action:
		"setup": return "Connecting repository"
		"refresh": return "Reading Git status"
		"commit": return "Committing changes"
		"commit_push": return "Committing and pushing"
		"push": return "Pushing commits"
		"pull": return "Pulling changes"
		"rebase": return "Pulling with rebase"
		"fetch": return "Fetching remote refs"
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
		button.disabled = not available and button.text not in ["Refresh Git Status", "Refresh Godot Files", "Clear Log"]
	for field in [remote, author, email, message]:
		field.editable = true
	stage_mode.disabled = false
	status_display.disabled = false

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
	# OS.execute is blocking inside the worker, not in the editor frame.
	# This milestone does not expose cancellation; wait before freeing its script.
	if worker != null:
		worker.wait_to_finish()
		worker = null
		if current_action in ["setup", "pull", "rebase"]:
			files_changed.emit()

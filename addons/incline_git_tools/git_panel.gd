@tool
extends VBoxContainer

signal files_changed
const Git = preload("res://addons/incline_git_tools/git_runner.gd")
const VERSION = "0.2.0"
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
	custom_minimum_size = Vector2(0, 260)
	var heading := HBoxContainer.new()
	add_child(heading)
	var title := Label.new()
	title.text = "Incline GitTools  •  Godot  •  v" + VERSION
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(title)
	_button(heading, "Refresh Git Status", func(): _start("refresh"))
	var scan_button := _button(heading, "Refresh Files", func(): files_changed.emit())
	scan_button.tooltip_text = "Ask Godot to rescan project files."
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status_label)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(content)
	setup_box = VBoxContainer.new()
	content.add_child(setup_box)
	remote = _field(setup_box, "Remote URL", "https://github.com/owner/project.git")
	author = _field(setup_box, "Git author name (if needed)", "")
	email = _field(setup_box, "Git author email (if needed)", "")
	_button(setup_box, "Connect Repository & First Push", _confirm_setup)
	sync_box = VBoxContainer.new()
	content.add_child(sync_box)
	message = _field(sync_box, "Commit message", "")
	stage_mode = OptionButton.new()
	stage_mode.add_item("Stage all (add -A)")
	stage_mode.add_item("Stage tracked only (add -u)")
	stage_mode.add_item("Commit staged only")
	sync_box.add_child(stage_mode)
	var commits := HBoxContainer.new()
	sync_box.add_child(commits)
	_button(commits, "Commit", func(): _commit(false))
	_button(commits, "Commit & Push", func(): _commit(true))
	var sync := HBoxContainer.new()
	sync_box.add_child(sync)
	_button(sync, "Pull", func(): _start("pull"))
	_button(sync, "Push", func(): _start("push"))
	_button(sync, "Pull (rebase)", func(): _start("rebase"))
	_button(sync, "Fetch", func(): _start("fetch"))
	var panes := HBoxContainer.new()
	sync_box.add_child(panes)
	status_text = _text_pane(panes, "Status", 130)
	history_text = _text_pane(panes, "History", 130)
	log_text = _text_pane(content, "Command log", 100)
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

func _button(parent: Container, title: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = title
	button.pressed.connect(callback)
	parent.add_child(button)
	controls.append(button)
	return button

func _text_pane(parent: Container, title: String, height: float) -> TextEdit:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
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
	if worker != null or shutting_down:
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
	set_process(true)

func _process(_delta: float) -> void:
	if worker == null:
		set_process(false)
		return
	if worker.is_alive():
		status_label.text = "Running %s…  %.1fs" % [current_action, (Time.get_ticks_msec() - started_at) / 1000.0]
		return
	var response: Dictionary = worker.wait_to_finish()
	worker = null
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
		files_changed.emit()
	set_process(false)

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
	status_text.text = str(state.get("status", ""))
	history_text.text = str(state.get("history", ""))
	for button in controls:
		button.disabled = not available and button.text not in ["Refresh Git Status", "Refresh Files"]
	for field in [remote, author, email, message]:
		field.editable = true
	stage_mode.disabled = false

func _log(value: String) -> void:
	# Redact common URL userinfo before showing command results.
	var regex := RegEx.new()
	regex.compile("(?i)(https?://)[^/\\s]+@")
	var clean := regex.sub(value, "$1[redacted]@", true)
	log_text.text = (log_text.text + "[" + Time.get_time_string_from_system() + "] " + clean + "\n").right(60000)

func shutdown() -> void:
	shutting_down = true
	# OS.execute is blocking inside the worker, not in the editor frame.
	# This milestone does not expose cancellation; wait before freeing its script.
	if worker != null:
		worker.wait_to_finish()
		worker = null
		if current_action in ["setup", "pull", "rebase"]:
			files_changed.emit()

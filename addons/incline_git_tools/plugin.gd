@tool
extends EditorPlugin

# Never recompile our own running @tool scripts or recreate the panel
# after a Git operation. The editor owns plugin activation and teardown.
const ADDON = "res://addons/incline_git_tools/"
const PANEL_PATH = ADDON + "git_panel.gd"
const WATCHED_FILES = ["plugin.gd", "git_panel.gd", "git_runner.gd", "plugin.cfg"]
var panel: Control
var loaded_hashes: Dictionary = {}
var scan_requested := false
var scan_started := false
var active := false
var update_pending := false

func _enter_tree() -> void:
	active = true
	update_pending = false
	scan_requested = false
	scan_started = false
	loaded_hashes = _hashes()
	var script := load(PANEL_PATH) as GDScript
	if script == null or not script.can_instantiate():
		push_error("[Incline GitTools] Cannot load editor panel. Check script errors.")
		return
	panel = script.new()
	panel.files_changed.connect(_scan_files)
	add_control_to_bottom_panel(panel, "Incline GitTools")
	set_process(false)

func _exit_tree() -> void:
	active = false
	set_process(false)
	if is_instance_valid(panel):
		panel.shutdown()
		remove_control_from_bottom_panel(panel)
		panel.queue_free()
		panel = null

func _hashes() -> Dictionary:
	var values: Dictionary = {}
	for name in WATCHED_FILES:
		var path: String = ADDON + name
		values[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	return values

func _scan_files() -> void:
	if not active or update_pending:
		return
	# A later editor frame handles the scan after Git's callback returns.
	scan_requested = true
	set_process(true)

func _mark_update_pending() -> void:
	update_pending = true
	scan_requested = false
	scan_started = false
	set_process(false)
	if is_instance_valid(panel):
		panel.mark_update_pending()
	push_warning("[Incline GitTools] Add-on files changed. Save your work and reopen the project to activate the update. Automatic self-reload is disabled.")

func _process(_delta: float) -> void:
	if not active or update_pending:
		return
	if not is_instance_valid(panel):
		set_process(false)
		return
	if panel.worker != null:
		return
	# Check before asking the editor to scan. A self-update must not
	# initiate a scan/recompile of our own live tool scripts.
	if _hashes() != loaded_hashes:
		_mark_update_pending()
		return
	var fs := get_editor_interface().get_resource_filesystem()
	if fs == null:
		scan_requested = false
		scan_started = false
		panel.set_filesystem_refreshing(false)
		set_process(false)
		return
	if scan_requested:
		if fs.is_scanning():
			return
		scan_requested = false
		scan_started = true
		panel.set_filesystem_refreshing(true)
		print("[Incline GitTools] Scanning project files...")
		fs.scan()
		return
	if scan_started:
		if fs.is_scanning():
			return
		scan_started = false
		panel.set_filesystem_refreshing(false)
		panel._log("Godot filesystem scan finished.")
		print("[Incline GitTools] Filesystem scan finished.")
		set_process(false)

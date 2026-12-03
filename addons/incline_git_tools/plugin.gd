@tool
extends EditorPlugin

# Keep the entry point small and stable. The panel and backend can be
# reloaded independently after their files change on disk.
const ADDON = "res://addons/incline_git_tools/"
const PANEL_PATH = ADDON + "git_panel.gd"
const RUNNER_PATH = ADDON + "git_runner.gd"
const ENTRY_PATH = ADDON + "plugin.gd"
const CONFIG_PATH = ADDON + "plugin.cfg"
var panel: Control
var loaded_hashes: Dictionary = {}
var scan_requested := false
var scan_started := false
var force_panel_reload := false
var active := false

func _enter_tree() -> void:
	active = true
	add_tool_menu_item("Reload Incline GitTools", _request_panel_reload)
	_create_panel()
	loaded_hashes = _hashes()
	set_process(false)

func _exit_tree() -> void:
	active = false
	set_process(false)
	remove_tool_menu_item("Reload Incline GitTools")
	_remove_panel()

func _hashes() -> Dictionary:
	var values: Dictionary = {}
	for path in [PANEL_PATH, RUNNER_PATH, ENTRY_PATH, CONFIG_PATH]:
		values[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	return values

func _create_panel(script: GDScript = null) -> bool:
	if script == null:
		script = load(PANEL_PATH) as GDScript
	if script == null or not script.can_instantiate():
		push_error("[Incline GitTools] Cannot load panel script. Fix the script and use Project > Tools > Reload Incline GitTools.")
		return false
	var instance: Variant = script.new()
	if not instance is Control:
		push_error("[Incline GitTools] Panel script is not a Control.")
		if instance is Node:
			instance.free()
		return false
	panel = instance
	panel.files_changed.connect(_scan_files)
	add_control_to_bottom_panel(panel, "Incline GitTools")
	return true

func _remove_panel() -> void:
	if is_instance_valid(panel):
		panel.shutdown()
		remove_control_from_bottom_panel(panel)
		# Called outside the panel's own callback, after the worker has joined.
		panel.free()
		panel = null

func _scan_files() -> void:
	if not active:
		return
	# Defer so the Git completion callback has fully unwound.
	scan_requested = true
	set_process(true)

func _request_panel_reload() -> void:
	if is_instance_valid(panel) and panel.worker != null:
		push_warning("[Incline GitTools] Finish the current Git operation before reloading.")
		return
	force_panel_reload = true
	_scan_files()

func _process(_delta: float) -> void:
	if not active:
		return
	var fs := get_editor_interface().get_resource_filesystem()
	if fs == null:
		return
	if is_instance_valid(panel) and panel.worker != null:
		return
	if scan_requested:
		# scan() can be ignored if another filesystem scan is active.
		if fs.is_scanning():
			return
		scan_requested = false
		scan_started = true
		if is_instance_valid(panel):
			panel.set_filesystem_refreshing(true)
		print("[Incline GitTools] Scanning project files...")
		fs.scan()
		return
	if scan_started:
		if fs.is_scanning():
			return
		scan_started = false
		if is_instance_valid(panel):
			panel.set_filesystem_refreshing(false)
			panel._log("Godot filesystem scan finished.")
		print("[Incline GitTools] Filesystem scan finished.")
		var hashes := _hashes()
		if force_panel_reload or hashes[PANEL_PATH] != loaded_hashes.get(PANEL_PATH, "") or hashes[RUNNER_PATH] != loaded_hashes.get(RUNNER_PATH, ""):
			force_panel_reload = false
			# Do not tear down UI in a filesystem signal or worker callback.
			_reload_panel.call_deferred()
			set_process(false)
			return
		if hashes[ENTRY_PATH] != loaded_hashes.get(ENTRY_PATH, ""):
			_warn_entry_changed()
		set_process(false)

func _warn_entry_changed() -> void:
	var text := "GitTools entry-point script changed. Disable and re-enable the plugin (or reload the project) to activate the new entry point."
	push_warning("[Incline GitTools] " + text)
	if is_instance_valid(panel):
		panel._log(text)

func _reload_panel() -> void:
	if not active:
		return
	if is_instance_valid(panel) and panel.worker != null:
		force_panel_reload = true
		_scan_files()
		return
	var hashes := _hashes()
	if hashes[PANEL_PATH].is_empty() or hashes[RUNNER_PATH].is_empty():
		push_warning("[Incline GitTools] Panel or backend script missing; reload skipped.")
		return
	var previous_log := ""
	var previous_message := ""
	var was_visible := false
	if is_instance_valid(panel):
		previous_log = panel.log_text.text
		previous_message = panel.message.text
		was_visible = panel.is_visible_in_tree()
	_remove_panel()
	# Refresh the cached script objects in dependency order. No running
	# panel instance or Git worker may exist while the scripts are recompiled.
	var backend := load(RUNNER_PATH) as GDScript
	var script := load(PANEL_PATH) as GDScript
	if backend == null or script == null:
		push_error("[Incline GitTools] Script load failed. Correct errors, then use Reload Incline GitTools.")
		return
	backend.source_code = FileAccess.get_file_as_string(RUNNER_PATH)
	if backend.reload() != OK:
		push_error("[Incline GitTools] Backend reload failed. Correct errors and retry from the Tools menu.")
		return
	script.source_code = FileAccess.get_file_as_string(PANEL_PATH)
	if script.reload() != OK or not _create_panel(script):
		push_error("[Incline GitTools] Panel reload failed. Correct errors and retry from the Tools menu.")
		return
	loaded_hashes[PANEL_PATH] = hashes[PANEL_PATH]
	loaded_hashes[RUNNER_PATH] = hashes[RUNNER_PATH]
	loaded_hashes[CONFIG_PATH] = hashes[CONFIG_PATH]
	panel.log_text.text = previous_log
	panel.message.text = previous_message
	panel._log("Incline GitTools reloaded after script changes.")
	if was_visible:
		make_bottom_panel_item_visible(panel)
	print("[Incline GitTools] Editor panel reloaded.")
	if hashes[ENTRY_PATH] != loaded_hashes.get(ENTRY_PATH, ""):
		_warn_entry_changed()

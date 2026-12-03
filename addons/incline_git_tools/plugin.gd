@tool
extends EditorPlugin

const PanelScript = preload("res://addons/incline_git_tools/git_panel.gd")
var panel: Control

func _enter_tree() -> void:
	panel = PanelScript.new()
	panel.files_changed.connect(_scan_files)
	add_control_to_bottom_panel(panel, "Incline GitTools")

func _exit_tree() -> void:
	if is_instance_valid(panel):
		panel.shutdown()
		remove_control_from_bottom_panel(panel)
		panel.queue_free()
		panel = null

func _scan_files() -> void:
	var fs := get_editor_interface().get_resource_filesystem()
	if fs != null:
		fs.scan()

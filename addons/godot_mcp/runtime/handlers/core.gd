extends RefCounted
## Basic runtime methods: liveness and identity.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")

var rt: McpRuntimeCore


func methods() -> Dictionary:
	return {"ping": ping}


func ping(_p: Dictionary) -> Variant:
	return {
		"pong": true,
		"scene": rt.get_tree().current_scene.scene_file_path if rt.get_tree().current_scene else "",
		# The editor's Game view sizes an embedded game's window; the game cannot resize it.
		"embedded": Engine.is_embedded_in_editor(),
	}

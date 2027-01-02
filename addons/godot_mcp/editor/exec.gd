@tool
extends RefCounted
## godot_exec in the editor: runs a GDScript snippet (or a script file's run()) as a @tool script
## with `editor` (EditorInterface), `scene` (edited scene root) and `tree` bound.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Snippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")

const TYPES := {"editor": "EditorInterface", "scene": "Node", "tree": "SceneTree"}

var ctx: McpContext


func setup() -> void:
	# Start capturing now so godot_editor errors sees what happened since the editor started.
	Snippet.logger()


func teardown() -> void:
	Snippet.release_logger()


func methods() -> Dictionary:
	return {"exec.run": run, "exec.sources": sources}


func run(p: Dictionary) -> Variant:
	var bindings: Dictionary = {
		"editor": EditorInterface,
		"scene": EditorInterface.get_edited_scene_root(),
		"tree": ctx.plugin.get_tree(),
	}
	var result: Dictionary = await Snippet.run(p, bindings, TYPES)
	if result.has("_error") and "Nonexistent function" in result._error:
		# 4.8 omits the placeholder hint. Check the method really exists before suggesting headless.
		var pattern: RegEx = RegEx.create_from_string(
			"Nonexistent function '([^']+)' in base '[^']+ [(]([^')]+)[)]'"
		)
		var hit: RegExMatch = pattern.search(result._error)
		if hit != null and _placeholder_method(hit.get_string(2), hit.get_string(1)):
			result._error += " (placeholder)"
	return result


func _placeholder_method(type: String, method: String) -> bool:
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if entry.class == type:
			var script: Script = ResourceLoader.get_cached_ref(entry.path) as Script
			if script == null or script.is_tool():
				return false
			for info: Dictionary in script.get_script_method_list():
				if info.name == method:
					return true
	return false


func sources(p: Dictionary) -> Variant:
	return {"sources": Snippet.sources(str(p.code), TYPES)}

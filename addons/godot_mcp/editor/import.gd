@tool
extends RefCounted
## Reimport barrier: reimports files and waits until the editor filesystem is idle again.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

var ctx: McpContext


func methods() -> Dictionary:
	return {"import.reimport": reimport}


func reimport(p: Dictionary) -> Variant:
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	await _idle(fs)
	var errors: Callable = ctx.server.methods["editor.errors"]
	var before: Dictionary = errors.call({"limit": 1})
	var completed: Array[String] = []
	var collect: Callable = func(files: PackedStringArray) -> void: completed.append_array(files)
	fs.resources_reimported.connect(collect)
	# The scan finds new files and imports those that have an importer, which get a .import file.
	for path: String in p.paths:
		if not FileAccess.file_exists(path + ".import"):
			await ctx.server.methods["editor.rescan"].call({})
			break
	var paths: PackedStringArray = PackedStringArray()
	for path: String in p.paths:
		if FileAccess.file_exists(path + ".import") and not completed.has(path):
			paths.append(path)
	if not paths.is_empty():
		fs.reimport_files(paths)
		await _idle(fs)
	fs.resources_reimported.disconnect(collect)
	var after: Dictionary = errors.call({"since": before.get("cursor", 0), "limit": 200})
	return {"completed": completed, "errors": after.get("lines", [])}


func _idle(fs: EditorFileSystem) -> void:
	var tree: SceneTree = ctx.plugin.get_tree()
	await tree.process_frame
	while fs.is_scanning() or (fs.has_method("is_importing") and fs.call("is_importing")):
		await tree.process_frame

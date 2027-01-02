@tool
extends RefCounted

const McpDialogs := preload("res://addons/godot_mcp/core/dialogs.gd")
const McpContext := preload("res://addons/godot_mcp/core/context.gd")

var ctx: McpContext


func methods() -> Dictionary:
	return {"editor.dialog": dialog}


func dialog(p: Dictionary) -> Variant:
	if not p.has("button"):
		return {"dialogs": McpDialogs.list()}
	var shown: Array = McpDialogs.visible().filter(
		func(w: Window) -> bool: return not p.has("title") or p.title == w.title
	)
	if shown.size() != 1:
		return ctx.err("Select one open dialog by its exact title; list dialogs first.")
	var window: Window = shown[0]
	var button: String = str(p.button)
	var b: Button = McpDialogs.buttons(window).get(button)
	if not b or not b.is_visible_in_tree() or b.disabled:
		return ctx.err("This button is not available; answer the dialog in Godot.")
	var discard: bool = bool(p.get("discard", false))
	if not discard and button == "discard":
		return ctx.err("This drops unsaved edits; pass discard: true to proceed.")
	if not discard and button == "resave":
		return ctx.err("This overwrites outside changes on disk; pass discard: true to proceed.")
	if button == "ok" and McpDialogs.script_reload(window) and not discard:
		return ctx.err("Reloading scripts can drop unsaved edits; pass discard: true to proceed.")
	if button == "ok" and McpDialogs.buttons(window).has("resave") and not discard:
		var state: Dictionary = ctx.server.methods["editor.state"].call({})
		var scripts: Array = ctx.server.methods["files.unsaved_scripts"].call({})
		if (
			not state.dirty.is_empty()
			or state.has("unsaved_resources")
			or not scripts.is_empty()
			or not EditorInterface.has_method("get_unsaved_scenes")
		):
			return ctx.err(
				"Reloading can drop unsaved edits; save them first or pass discard: true."
			)
	if button == "resave":
		# Godot resaves the current root to each listed path. Never let it write
		# one tab's contents into another, even for an explicit discard.
		var files: Array = []
		var current: String = ctx.current_scene_path()
		var description: Dictionary = McpDialogs.describe(window)
		if description.get("truncated", false):
			return ctx.err("Too many files to check; save each scene explicitly.")
		var items: Array = description.get("items", [])
		if items.is_empty():
			return ctx.err("No files listed; check the dialog in Godot.")
		for item: String in items:
			if item == "project.godot":
				files.append("res://project.godot")
			elif item == current.get_file() and ctx.open_scene_paths().count(current) == 1:
				for path: String in ctx.open_scene_paths():
					if path != current and path.get_file() == item:
						return ctx.err("Multiple scenes share this name; save each one explicitly.")
				files.append(current)
			else:
				return ctx.err("A different tab would be overwritten; save each scene explicitly.")
		if files.has(current):
			var conflict: Dictionary = ctx.check_scene_save([current], {"overwrite": true})
			if ctx.is_err(conflict):
				return conflict
		var check: Dictionary = ctx.check_saves(files)
		if ctx.is_err(check):
			return check
	var tree: SceneTree = ctx.plugin.get_tree()
	b.pressed.emit()
	await tree.process_frame
	if not is_instance_valid(ctx.plugin) or not ctx.plugin.is_inside_tree():
		return {"pressed": button}
	return {"pressed": button, "dialogs": McpDialogs.list(), "current": ctx.current_scene_path()}

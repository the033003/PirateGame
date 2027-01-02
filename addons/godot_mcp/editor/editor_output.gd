@tool
extends RefCounted
## Editor screenshots, Output panel and logged errors.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const McpDialogs := preload("res://addons/godot_mcp/core/dialogs.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")
const Snippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")
const OUT_DIR := "res://.godot/mcp/out"

var ctx: McpContext


func methods() -> Dictionary:
	return {"editor.screenshot": screenshot, "editor.output": output, "editor.errors": errors}


func screenshot(p: Dictionary) -> Variant:
	if DisplayServer.get_name() == "headless":
		return ctx.err(
			(
				"This editor runs headless and renders nothing; start a visible one with"
				+ ' godot_editor {action: "start"} for screenshots.'
			)
		)
	var target: String = str(p.get("target", "window"))
	var viewport: Viewport
	match target:
		"window":
			viewport = EditorInterface.get_base_control().get_viewport()
		"2d", "3d":
			var want: String = "2D" if target == "2d" else "3D"
			if Common.current_screen() != want:
				EditorInterface.set_main_screen_editor(want)
				await ctx.plugin.get_tree().process_frame
			viewport = (
				EditorInterface.get_editor_viewport_2d()
				if target == "2d"
				else EditorInterface.get_editor_viewport_3d(0)
			)
		_:
			return ctx.err('Unknown target "%s"; use window, 2d or 3d.' % target)
	await ctx.drawn_frame()
	var image: Image = viewport.get_texture().get_image()
	if image == null or image.is_empty():
		return ctx.err("The editor returned an empty image; make sure its window is not minimized.")
	var size: Vector2i = image.get_size()
	var limit: int = int(p.get("max_size", 1280))
	if limit > 0 and maxi(size.x, size.y) > limit:
		var scale: float = float(limit) / maxi(size.x, size.y)
		image.resize(
			maxi(1, roundi(size.x * scale)),
			maxi(1, roundi(size.y * scale)),
			Image.INTERPOLATE_LANCZOS
		)
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var unnamed: String = "%s/editor-%s-%d.png" % [OUT_DIR, target, Time.get_ticks_msec()]
	var file: String = str(p.get("output", unnamed))
	var error: Error = image.save_png(file)
	if error != OK:
		return ctx.err("Could not write %s (%s)." % [file, error_string(error)])
	var out: Dictionary = {
		"path": ProjectSettings.globalize_path(file),
		"width": image.get_width(),
		"height": image.get_height(),
		"source": "%dx%d" % [size.x, size.y],
	}
	var dialogs: int = McpDialogs.visible().size()
	if dialogs:
		out.note = "%d open dialog(s) may be in separate windows; use godot_editor dialog." % dialogs
	return out


## Lines of the Output panel after `since` (a line cursor from an earlier call).
func output(p: Dictionary) -> Variant:
	var label: RichTextLabel = _output_label()
	if label == null:
		return ctx.err("The editor's Output panel was not found.")
	var lines: PackedStringArray = label.get_parsed_text().split("\n")
	if not lines.is_empty() and lines[lines.size() - 1].is_empty():
		lines.resize(lines.size() - 1)
	var since: int = int(p.get("since", 0))
	if since > lines.size():
		since = 0  # The developer cleared the panel.
	return _page(Array(lines.slice(since)), lines.size(), int(p.get("limit", 100)))


## Errors and warnings logged in the editor process after `since` (a cursor from an earlier call).
func errors(p: Dictionary) -> Variant:
	var log: Object = Snippet.logger()
	if log == null:
		var message: String = (
			"Reading editor errors requires Godot 4.5+;"
			+ " read the Output panel with godot_editor output."
		)
		return ctx.err(message)
	var out: Array = []
	var times: Array = []
	for entry: Dictionary in log.call("since", int(p.get("since", 0))):
		if entry.kind in ["out", "stderr"]:
			continue
		var line: String = "%s: %s" % [str(entry.kind).to_upper(), entry.text]
		if not str(entry.file).is_empty():
			line += " (%s:%d)" % [entry.file, entry.line]
		out.append(line)
		times.append(entry.t)
	var page: Dictionary = _page(out, log.call("cursor"), int(p.get("limit", 50)))
	# Times in ms, for the server to work out how often a repeated error was logged.
	page.times = times.slice(times.size() - (page.lines as Array).size())
	return page


## Newest `limit` items with the cursor for the next call.
func _page(items: Array, cursor: int, limit: int) -> Dictionary:
	var result: Dictionary = {"cursor": cursor}
	if limit > 0 and items.size() > limit:
		result.skipped = items.size() - limit
		items = items.slice(items.size() - limit)
	result.lines = items
	return result


func _output_label() -> RichTextLabel:
	var logs: Array[Node] = EditorInterface.get_base_control().find_children("*", "EditorLog", true, false)
	if logs.is_empty():
		return null
	var labels: Array[Node] = logs[0].find_children("*", "RichTextLabel", true, false)
	return labels[0] if not labels.is_empty() else null

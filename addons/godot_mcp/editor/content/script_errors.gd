@tool
extends RefCounted

const McpSnippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")


static func cursor() -> int:
	var log: Object = McpSnippet.logger()
	return log.call("cursor") if log != null else 0


static func first_errors(start: int, paths: Array) -> Array:
	var log: Object = McpSnippet.logger()
	var errors: Array = []
	if log == null:
		return errors
	var seen: Dictionary = {}
	for entry: Dictionary in log.call("since", start):
		var path: String = str(entry.get("file", ""))
		if path in paths and not seen.has(path) and entry.kind in ["error", "script"]:
			errors.append("%s:%d: %s" % [path, entry.line, entry.text])
			seen[path] = true
	return errors


static func invalid_base(path: String, start: int) -> String:
	var errors: Array = first_errors(start, [path])
	if not errors.is_empty():
		return errors[0]
	return "Cannot resolve the base of %s; run godot_validate scripts and fix its errors." % path

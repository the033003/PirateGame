extends RefCounted
## godot_game reload: hot-reloads changed shaders and resources into the running game. A changed
## script the game already uses needs a new run.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Snippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")
const RELOADABLE := [".gd", ".gdshader", ".gdshaderinc", ".tres", ".res", ".tscn", ".scn"]

var rt: McpRuntimeCore
## Files changed after this time are what reload picks up without paths.
var _reloaded_at: int = 0


func setup() -> void:
	_reloaded_at = int(Time.get_unix_time_from_system())


func methods() -> Dictionary:
	return {"game.reload": reload}


## Hot-reloads changed shaders and resources into the running game: `paths`, or every such project
## file changed since the game started or the last reload. Reloads nothing if the game already uses
## an old version of one of the scripts among them.
func reload(p: Dictionary) -> Variant:
	var paths: Array = p.get("paths", [])
	var since: int = _reloaded_at
	var now: int = int(Time.get_unix_time_from_system())
	if paths.is_empty():
		paths = _changed_since("res://", since)
	paths = paths.map(
		func(raw: Variant) -> String:
			var path: String = str(raw)
			return path if path.begins_with("res://") else "res://" + path.trim_prefix("/")
	)
	var old: Array = paths.filter(_is_outdated)
	if not old.is_empty():
		return rt.err(
			(
				"The game already runs the old version of %s, so nothing was reloaded; restart the"
				+ " run, or pass only shaders and resources in paths."
			)
			% ", ".join(PackedStringArray(old.slice(0, 5)))
		)
	_reloaded_at = now
	var reloaded: Array = []
	var failed: Array = []
	var unused: Array = []
	for path: String in paths:
		if not FileAccess.file_exists(path):
			failed.append("%s: no such file" % path)
		elif not ResourceLoader.has_cached(path):
			unused.append(path)
		elif path.get_extension().to_lower() == "gd":
			continue
		elif path.ends_with(".gdshader") or path.ends_with(".gdshaderinc"):
			var res: Resource = load(path)
			if res is Shader or res is ShaderInclude:
				res.set("code", FileAccess.get_file_as_string(path))
			reloaded.append(path)
		else:
			var problem: String = _reload_resource(path)
			if problem.is_empty():
				reloaded.append(path)
			else:
				failed.append("%s: %s" % [path, problem])
	var out: Dictionary = {"reloaded": reloaded}
	if not failed.is_empty():
		out.failed = failed
	if not unused.is_empty():
		out.not_loaded = unused.slice(0, 20)
	if reloaded.is_empty() and failed.is_empty() and unused.is_empty():
		out.note = "No loaded shaders or resources changed since the game started or the last reload."
	return out


## Whether the game runs an older version of this script. A new text in a loaded script would leave
## scripts that extend it and objects that use it with the old layout of variables: wrong values,
## crashes. Only a new run loads it safely.
func _is_outdated(path: String) -> bool:
	if path.get_extension().to_lower() != "gd" or not ResourceLoader.has_cached(path):
		return false
	var script: Script = load(path) as Script
	return (
		script != null
		and (
			script.source_code.replace("\r\n", "\n")
			!= FileAccess.get_file_as_string(path).replace("\r\n", "\n")
		)
	)


## Loads a resource again from disk into the loaded copy, so everything using it sees the new data.
## A failed CACHE_MODE_REPLACE load still returns the loaded copy, so the file is loaded on its own
## first; if that fails, the loaded copy stays as it was.
func _reload_resource(path: String) -> String:
	var log: Object = Snippet.logger()
	var start: int = log.call("cursor") if log != null else 0
	if ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) == null:
		if log != null:
			for entry: Dictionary in log.call("since", start):
				if entry.kind == "error":
					# Text resources report "<path>:<line> - <message>".
					var text: String = str(entry.text)
					var at: PackedStringArray = text.trim_prefix(path + ":").split(" - ", true, 1)
					if text.begins_with(path + ":") and at.size() == 2:
						return "line %s: %s" % [at[0], at[1].trim_prefix("Parse Error: ")]
					return text
		return "does not load; check it with godot_validate"
	ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	return ""


## Project files of reloadable kinds modified at or after `since` (unix seconds).
func _changed_since(dir: String, since: int) -> Array:
	var out: Array = []
	if dir == "res://addons/godot_mcp" or FileAccess.file_exists(dir.path_join(".gdignore")):
		return out
	for sub: String in DirAccess.get_directories_at(dir):
		if not sub.begins_with("."):
			out.append_array(_changed_since(dir.path_join(sub), since))
	for file: String in DirAccess.get_files_at(dir):
		var path: String = dir.path_join(file)
		if (
			"." + file.get_extension().to_lower() in RELOADABLE
			and FileAccess.get_modified_time(path) >= since
		):
			out.append(path)
	return out

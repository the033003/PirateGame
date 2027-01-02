@tool
extends RefCounted
## Project commands: functions in res://mcp/commands.gd, called inside the running game.
## The script is instantiated per call; a Node script is added under the runtime node so that
## get_tree() and absolute node paths work, then freed. @tool because editor/ext.gd uses invoke().

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Snippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const COMMANDS := "res://mcp/commands.gd"
const CALLV_ERROR := "Error calling method from 'callv': "

var rt: McpRuntimeCore


func methods() -> Dictionary:
	return {"ext.call": call_command}


## Loads the script fresh (so edits apply without restarting the game) and calls `name`.
func call_command(p: Dictionary) -> Variant:
	var name: String = str(p.get("name", ""))
	var raw_args: Variant = p.get("args", [])
	if not ResourceLoader.exists(COMMANDS):
		return {"_error": "%s does not exist; create it with functions to call." % COMMANDS}
	var script: Script = ResourceLoader.load(COMMANDS, "", ResourceLoader.CACHE_MODE_IGNORE)
	if script == null or not script.can_instantiate():
		return {"_error": "%s failed to load; check it with godot_validate." % COMMANDS}
	var args: Array = []
	if typeof(raw_args) != TYPE_ARRAY:
		return {"_error": "args must be an array of values."}
	for item: Variant in raw_args:
		var parsed: Dictionary = Value.from_json(item)
		if parsed.has("_error"):
			return parsed
		args.append(parsed.value)
	var instance: Object = script.new()
	if not instance.has_method(name) or name.begins_with("_"):
		_free(instance)
		return {
			"_error":
			'%s has no command "%s"; godot_ext {action: "list"} shows them.' % [COMMANDS, name],
		}
	if instance is Node:
		rt.add_child(instance)
	var result: Dictionary = await invoke(instance, name, args)
	_free(instance)
	return result


## Calls a command and says when it failed. Godot only logs wrong arguments and script errors, and
## returns null for both, like a command that returns nothing.
static func invoke(instance: Object, name: String, args: Array) -> Dictionary:
	var log: Object = Snippet.logger()
	var start: int = log.call("cursor") if log != null else 0
	var value: Variant = await instance.callv(name, args)
	var out: Dictionary = {"result": Value.to_data(value)}
	if log == null:
		out.note = "A null result can also be an error in the command; telling them apart needs Godot 4.5+."
		return out
	var entries: Array = log.call("since", start)
	for entry: Dictionary in entries:
		var text: String = str(entry.text)
		if text.begins_with(CALLV_ERROR + "'") and text.contains("::%s'" % name):
			return {"_error": "%s was not called: %s" % [name, text.trim_prefix(CALLV_ERROR)]}
		if entry.kind == "script" and str(entry.file) == COMMANDS:
			return {"_error": "%s failed at %s:%d: %s" % [name, COMMANDS, int(entry.line), text]}
	var errors: Array = Snippet._errors(entries, {"path": COMMANDS, "file": COMMANDS})
	if not errors.is_empty():
		out.errors = errors.slice(0, 10)
		if errors.size() > 10:
			out.errors_omitted = errors.size() - 10
	return out


func _free(instance: Object) -> void:
	if instance is Node:
		(instance as Node).queue_free()
	elif not instance is RefCounted:
		instance.free()

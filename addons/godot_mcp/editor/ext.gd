@tool
extends RefCounted
## Project commands (res://mcp/commands.gd) run inside the editor. The script needs @tool here.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const McpCommands := preload("res://addons/godot_mcp/runtime/handlers/ext.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const COMMANDS := "res://mcp/commands.gd"

var ctx: McpContext


func methods() -> Dictionary:
	return {"ext.call": call_command}


func call_command(p: Dictionary) -> Variant:
	var loaded: Variant = _load_commands()
	if ctx.is_err(loaded):
		return loaded
	var script: Script = loaded
	var name: String = str(p.get("name", ""))
	var args: Array = []
	for item: Variant in p.get("args", []):
		var parsed: Dictionary = Value.from_json(item)
		if parsed.has("_error"):
			return parsed
		args.append(parsed.value)
	var instance: Object = script.new()
	if name.begins_with("_") or not instance.has_method(name):
		_free(instance)
		return ctx.err(
			'%s has no command "%s"; godot_ext {action: "list"} shows them.' % [COMMANDS, name]
		)
	if instance is Node:
		EditorInterface.get_base_control().add_child(instance)
	var result: Dictionary = await McpCommands.invoke(instance, name, args)
	_free(instance)
	return result


## The commands script, freshly loaded and ready to run in the editor, or an error.
func _load_commands() -> Variant:
	if not ResourceLoader.exists(COMMANDS):
		return ctx.err("%s does not exist; create it with functions to call." % COMMANDS)
	var script: Script = ResourceLoader.load(COMMANDS, "", ResourceLoader.CACHE_MODE_IGNORE)
	if script == null:
		return ctx.err("%s failed to load; check it with godot_validate." % COMMANDS)
	if not script.is_tool():
		return ctx.err(
			(
				"%s needs @tool at the top to run in the editor; or call it in the running game."
				% COMMANDS
			)
		)
	if not script.can_instantiate():
		return ctx.err("%s has errors; check it with godot_validate." % COMMANDS)
	return script


func _free(instance: Object) -> void:
	if instance is Node:
		(instance as Node).queue_free()
	elif not instance is RefCounted:
		instance.free()

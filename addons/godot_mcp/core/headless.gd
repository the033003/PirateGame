extends SceneTree
## godot_resource create with no editor running: one headless Godot runs the code the editor's
## resource.create uses (editor/resource.gd make, content/common.gd save) and prints the result.
## godot --headless --path <project> -s res://addons/godot_mcp/core/headless.gd -- <params.json>

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const ResourceOps := preload("res://addons/godot_mcp/editor/resource.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var p: Variant = (
		JSON.parse_string(FileAccess.get_file_as_string(args[0])) if not args.is_empty() else null
	)
	var out: Dictionary = {"_error": "Pass the parameters file after --."}
	if typeof(p) == TYPE_DICTIONARY:
		out = _create(McpContext.new(), p)
	print("@@MCP-RESULT " + JSON.stringify(out))
	quit()


func _create(ctx: McpContext, p: Dictionary) -> Dictionary:
	var path: String = ctx.normalize_path(str(p.get("path", "")))
	var replace: bool = FileAccess.file_exists(path)
	var refused: Variant = ResourceOps.refuse_existing(ctx, path, bool(p.get("replace", false)))
	if ctx.is_err(refused):
		return refused
	# A save outside the editor drops the uid; Common.save puts it back.
	var uid: int = Common.file_uid(path) if replace else ResourceUID.INVALID_ID
	var can_store: bool = Common.is_text(path) or ResourceSaver.has_method("set_uid")
	if uid != ResourceUID.INVALID_ID and not can_store:
		return ctx.err(
			"Replacing %s without an editor loses its uid; that needs Godot 4.6+." % path
		)
	if uid == ResourceUID.INVALID_ID and can_store:
		uid = ResourceUID.create_id()
	var made: Variant = ResourceOps.make(ctx, str(p.get("type", "")), p.get("values", {}))
	if ctx.is_err(made):
		return made
	var e: Variant = Common.save(ctx, made, path, uid)
	if ctx.is_err(e):
		return e
	return ResourceOps.created(
		ctx, made, path, str(p.type), replace, bool(p.get("verbose", false))
	)

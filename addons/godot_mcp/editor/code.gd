@tool
extends RefCounted
## Tells the server where this editor's GDScript language server and debug adapter listen.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

var ctx: McpContext


func methods() -> Dictionary:
	return {"code.ports": ports}


## {lsp, dap}: the ports godot_editor start passed (--lsp-port/--dap-port, which Godot hides from
## OS.get_cmdline_args(), so they come through the environment), else the editor settings.
func ports(_p: Dictionary) -> Variant:
	var settings: EditorSettings = EditorInterface.get_editor_settings()
	var lsp: int = int(settings.get_setting("network/language_server/remote_port"))
	var dap: int = int(settings.get_setting("network/debug_adapter/remote_port"))
	if OS.get_environment("GODOT_MCP_LSP_PORT").is_valid_int():
		lsp = OS.get_environment("GODOT_MCP_LSP_PORT").to_int()
	if OS.get_environment("GODOT_MCP_DAP_PORT").is_valid_int():
		dap = OS.get_environment("GODOT_MCP_DAP_PORT").to_int()
	return {"lsp": lsp, "dap": dap}

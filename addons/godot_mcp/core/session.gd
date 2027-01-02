@tool
extends RefCounted
## Agent sessions as the developer sees them: a small toolbar indicator while agents work
## ("● Agent working (claude) — Stop") and a toast when an agent finishes.

const McpServer := preload("res://addons/godot_mcp/core/server.gd")

## Requests that only look and must not show the agent as working.
const PASSIVE_METHODS := ["session.state", "ping"]

var server: McpServer
## The last finish message shown, for godot_session status.
var last_toast: String = ""
var _bar: HBoxContainer
var _label: Label
var _button: Button
var _update_toast: PanelContainer
var _update_tag: String = ""
var _sessions: Dictionary = {}  # peer_id -> {agent, edits, files: {path: true}}


func setup(plugin: EditorPlugin, mcp_server: McpServer) -> void:
	server = mcp_server
	_bar = HBoxContainer.new()
	_bar.name = "McpIndicator"
	_label = Label.new()
	_button = Button.new()
	_button.flat = true
	_button.pressed.connect(_on_button)
	_bar.add_child(_label)
	_bar.add_child(_button)
	plugin.add_control_to_container(EditorPlugin.CONTAINER_TOOLBAR, _bar)
	# Methods, not lambdas: a lambda keeps this RefCounted alive, and with `server` pointing back
	# the pair would leak at editor exit.
	server.agent_disconnected.connect(_on_agent_disconnected)
	server.request_started.connect(_on_request_started)
	server.notified.connect(_on_notified)
	_refresh()


func teardown(plugin: EditorPlugin) -> void:
	if is_instance_valid(_update_toast):
		_update_toast.queue_free()
	if _bar != null:
		plugin.remove_control_from_container(EditorPlugin.CONTAINER_TOOLBAR, _bar)
		_bar.queue_free()
		_bar = null


func begin(peer_id: int) -> void:
	if _sessions.has(peer_id):
		return
	var agent: String = "agent"
	for name: String in server.agents():
		agent = name
	if server._peers.has(peer_id):
		agent = server._peers[peer_id].agent
	_sessions[peer_id] = {"agent": agent, "edits": 0, "files": {}}
	_refresh()


## Counts one undoable edit; `file` is the scene/resource it changed.
func count_edit(file: String) -> void:
	var peer_id: int = server._in_flight.get("peer", -1)
	if not _sessions.has(peer_id):
		begin(peer_id)
	_sessions[peer_id].edits += 1
	if not file.is_empty():
		_sessions[peer_id].files[file] = true


func end(peer_id: int, server_files: Array, reason: String) -> void:
	if not _sessions.has(peer_id):
		return
	var s: Dictionary = _sessions[peer_id]
	_sessions.erase(peer_id)
	for f: String in server_files:
		s.files[str(f)] = true
	var message: String = "Agent finished (%s) — %d edits in %d files" % [s.agent, s.edits, s.files.size()]
	if s.edits == 0 and s.files.is_empty():
		message = "Agent finished (%s) — no changes" % s.agent
	if reason == "disconnect":
		message += " (disconnected)"
	_toast(message)
	_refresh()


## What the developer currently sees: indicator text, pause state, last finish toast.
func state(_p: Dictionary = {}) -> Dictionary:
	return {
		"indicator": _label.text if _bar != null and _bar.visible else "",
		"paused": server.paused,
		"agents": _sessions.size(),
		"last_toast": last_toast,
	}


func _on_agent_disconnected(peer_id: int) -> void:
	end(peer_id, [], "disconnect")


func _on_request_started(peer_id: int, method: String) -> void:
	if method not in PASSIVE_METHODS:
		begin(peer_id)


func _on_notified(peer_id: int, method: String, params: Dictionary) -> void:
	match method:
		"update.available":
			_show_update(params)
		"session.begin":
			begin(peer_id)
		"session.end":
			end(peer_id, params.get("files", []), str(params.get("reason", "explicit")))


func _on_button() -> void:
	if server.paused:
		server.resume()
	else:
		server.pause()
	_refresh()


func _refresh() -> void:
	if _bar == null:
		return
	var names: PackedStringArray = []
	for s: Dictionary in _sessions.values():
		if not names.has(s.agent):
			names.append(s.agent)
	_bar.visible = not names.is_empty() or server.paused
	if server.paused:
		_label.text = "‖ Agent paused (%s)" % ", ".join(names)
		_label.modulate = Color(1, 0.75, 0.3)
		_button.text = "Resume"
	else:
		_label.text = "● Agent working (%s)" % ", ".join(names)
		_label.modulate = Color(0.45, 0.85, 0.5)
		_button.text = "Stop"


func _toast(message: String) -> void:
	last_toast = message
	EditorInterface.get_editor_toaster().push_toast(message)


func _show_update(params: Dictionary) -> void:
	var tag: String = str(params.get("tag", ""))
	var pattern: RegEx = RegEx.create_from_string("^v[0-9]+[.][0-9]+[.][0-9]+$")
	if tag == _update_tag or pattern.search(tag) == null:
		return
	_update_tag = tag

	# A headless editor can log the update without hiding it from the next visible editor.
	var cache_dir: String = EditorInterface.get_editor_paths().get_cache_dir()
	var marker_path: String = cache_dir.path_join("godot-mcp-update.txt")
	if FileAccess.file_exists(marker_path) and FileAccess.get_file_as_string(marker_path) == tag:
		return
	print(params.output)
	if DisplayServer.get_name() == "headless":
		return

	var message: String = str(params.get("message", "Godot MCP %s is available." % tag))
	_show_update_toast(tag, message + "\n" + str(params.components))
	var marker: FileAccess = FileAccess.open(marker_path, FileAccess.WRITE)
	if marker:
		marker.store_string(tag)


## EditorToaster only accepts text. Use a temporary panel so the link is a native control.
func _show_update_toast(tag: String, tooltip: String) -> void:
	if is_instance_valid(_update_toast):
		_update_toast.queue_free()
	_update_toast = PanelContainer.new()
	_update_toast.name = "McpUpdateToast"
	var scale: float = EditorInterface.get_editor_scale()
	var margin: MarginContainer = MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, int(8 * scale))
	_update_toast.add_child(margin)
	margin.add_child(_update_controls(tag, tooltip, scale))

	EditorInterface.get_base_control().add_child(_update_toast)
	_update_toast.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_update_toast.position += Vector2(-16, 56) * scale
	_update_toast.get_tree().create_timer(15.0).timeout.connect(_update_toast.queue_free)


func _update_controls(tag: String, tooltip: String, scale: float) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", int(12 * scale))
	var label: Label = Label.new()
	label.text = "Godot MCP %s is available" % tag
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.tooltip_text = tooltip
	row.add_child(label)

	var link: LinkButton = LinkButton.new()
	link.name = "McpReleaseLink"
	link.text = "View release"
	link.uri = "https://github.com/Rui-Duarte-Oliveira/GodotMCP/releases/tag/" + tag
	link.tooltip_text = link.uri
	row.add_child(link)

	var dismiss: Button = Button.new()
	dismiss.name = "McpDismissUpdate"
	dismiss.text = "×"
	dismiss.tooltip_text = "Dismiss"
	dismiss.flat = true
	dismiss.pressed.connect(_update_toast.queue_free)
	row.add_child(dismiss)
	return row

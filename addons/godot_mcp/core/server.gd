@tool
extends RefCounted
## WebSocket server on 127.0.0.1 for MCP server processes (one connection per agent).
## Requests run one at a time on the main thread, in arrival order across all agents.
## Wire format: request {id, method, params}; reply {id, result} or {id, error}; push {event, data}.

## Emitted with (peer_id, agent) after a successful hello, and (peer_id) on disconnect.
signal agent_connected(peer_id: int, agent: String)
signal agent_disconnected(peer_id: int)
## Emitted for fire-and-forget messages (no id) after hello: (peer_id, method, params).
signal notified(peer_id: int, method: String, params: Dictionary)
## Emitted before each request runs: (peer_id, method).
signal request_started(peer_id: int, method: String)

const McpDialogs := preload("res://addons/godot_mcp/core/dialogs.gd")
const BUFFER_SIZE := 64 * 1024 * 1024
const PAUSED_MESSAGE := (
	"Paused by the developer in the Godot editor; " + "wait until they press Resume, then retry."
)

## Calls that still work while loaded scripts are outdated (editor/content/loaded_scripts.gd): none
## of them loads or saves scenes and resources, and the rest is needed to finish and restart.
const WHILE_OUTDATED: Array[String] = [
	"code.ports",
	"editor.dialog",
	"editor.errors",
	"editor.open_scenes",
	"editor.output",
	"editor.quit",
	"editor.save_scripts",
	"editor.script",
	"editor.state",
	"files.changed",
	"files.changed_on_disk",
	"files.check_script_write",
	"files.outdated",
	"files.refresh",
	"files.settle",
	"files.unsaved_scripts",
	"game.call",
	"resource.unsaved",
	"resource.unsaved_action",
	"run.break",
	"run.continue",
	"run.list",
	"run.log",
	"run.stop",
	"run.wait",
	"session.state",
]

var token: String = ""
var port: int = 0
var paused: bool = false
## method name -> Callable(params: Dictionary) -> Variant (may be a coroutine).
var methods: Dictionary = {}
## Returns why loaded scripts keep the editor from loading or saving project files, or "".
var outdated: Callable = Callable()

var _tcp: TCPServer = TCPServer.new()
var _peers: Dictionary = {}  # peer_id -> {ws: WebSocketPeer, agent: String, authed: bool}
var _next_peer: int = 1
var _queue: Array[Dictionary] = []
var _running: bool = false
var _in_flight: Dictionary = {}  # {peer, id, cancelled}


func start() -> Error:
	var crypto: Crypto = Crypto.new()
	token = crypto.generate_random_bytes(24).hex_encode()
	var err: Error = _tcp.listen(0, "127.0.0.1")
	if err != OK:
		return err
	port = _tcp.get_local_port()
	return OK


func stop() -> void:
	for peer_id: int in _peers:
		_peers[peer_id].ws.close()
	_peers.clear()
	_tcp.stop()


func poll() -> void:
	while _tcp.is_connection_available():
		var ws: WebSocketPeer = WebSocketPeer.new()
		ws.inbound_buffer_size = BUFFER_SIZE
		ws.outbound_buffer_size = BUFFER_SIZE
		ws.max_queued_packets = 4096
		if ws.accept_stream(_tcp.take_connection()) == OK:
			_peers[_next_peer] = {"ws": ws, "agent": "", "authed": false}
			_next_peer += 1
	for peer_id: int in _peers.keys():
		var peer: Dictionary = _peers[peer_id]
		var ws: WebSocketPeer = peer.ws
		ws.poll()
		var state: WebSocketPeer.State = ws.get_ready_state()
		if state == WebSocketPeer.STATE_CLOSED:
			_peers.erase(peer_id)
			if peer.authed:
				agent_disconnected.emit(peer_id)
			continue
		if state != WebSocketPeer.STATE_OPEN:
			continue
		while ws.get_available_packet_count() > 0:
			_receive(peer_id, ws.get_packet().get_string_from_utf8())
	if not _running and not _queue.is_empty():
		_run_next()


func agents() -> PackedStringArray:
	var names: PackedStringArray = []
	for peer_id: int in _peers:
		if _peers[peer_id].authed and not names.has(_peers[peer_id].agent):
			names.append(_peers[peer_id].agent)
	return names


func send_event(event: String, data: Dictionary = {}, peer_id: int = -1) -> void:
	var text: String = JSON.stringify({"event": event, "data": data}, "", false, true)
	for id: int in _peers:
		if (peer_id == -1 or id == peer_id) and _peers[id].authed:
			_peers[id].ws.send_text(text)


## Developer pressed Stop: the in-flight request is answered at once, later ones are refused.
func pause() -> void:
	paused = true
	if not _in_flight.is_empty() and not _in_flight.cancelled:
		_in_flight.cancelled = true
		_reply(_in_flight.peer, _in_flight.id, null, PAUSED_MESSAGE)
	for request: Dictionary in _queue:
		_reply(request.peer, request.id, null, PAUSED_MESSAGE)
	_queue.clear()
	send_event("paused")


func resume() -> void:
	paused = false
	send_event("resumed")


func _receive(peer_id: int, text: String) -> void:
	var msg: Variant = JSON.parse_string(text)
	if typeof(msg) != TYPE_DICTIONARY:
		return
	var peer: Dictionary = _peers[peer_id]
	var method: String = str(msg.get("method", ""))
	var params: Dictionary = (
		msg.get("params", {}) if typeof(msg.get("params")) == TYPE_DICTIONARY else {}
	)
	if not peer.authed:
		_hello(peer_id, peer, msg.get("id"), method, params)
		return
	if not msg.has("id"):
		if method == "request.cancel":
			_cancel(peer_id, params.get("id"))
			return
		notified.emit(peer_id, method, params)
		return
	# Answered right away, outside the queue: a reply means the main thread runs, whatever is queued.
	if method == "ping":
		_reply(peer_id, msg.id, _ping(bool(params.get("dialogs", false))))
		return
	if paused:
		_reply(peer_id, msg.id, null, PAUSED_MESSAGE)
		return
	_queue.append({"peer": peer_id, "id": msg.id, "method": method, "params": params})


## A connection's first message must be a hello with the token; anything else closes it.
func _hello(
	peer_id: int, peer: Dictionary, id: Variant, method: String, params: Dictionary
) -> void:
	if method != "hello" or str(params.get("token", "")) != token:
		peer.ws.close(4001, "bad token")
		return
	peer.authed = true
	peer.agent = str(params.get("agent", "agent"))
	_reply(
		peer_id,
		id,
		{
			"godot_version": Engine.get_version_info().string,
			"project": ProjectSettings.globalize_path("res://"),
			"pid": OS.get_process_id(),
			"paused": paused,
		}
	)
	agent_connected.emit(peer_id, peer.agent)


## Liveness, what the editor is busy with and a pending change made outside MCP, which stopping the
## editor must see even while the queue is stuck or paused; `dialogs` adds the text of visible
## editor dialogs.
func _ping(dialogs: bool) -> Dictionary:
	var out: Dictionary = {
		"pong": true,
		"queued": _queue.size(),
		"scanning": EditorInterface.get_resource_filesystem().is_scanning(),
	}
	# A module that failed to load must not make a working editor look frozen, or force would kill it.
	if methods.has("resource.unsaved_action"):
		var action: String = methods["resource.unsaved_action"].call({})
		if not action.is_empty():
			out.unsaved_action = action
	if not _in_flight.is_empty():
		out.running = _in_flight.method
		out.running_ms = Time.get_ticks_msec() - int(_in_flight.since)
	if dialogs:
		out.dialogs = McpDialogs.list()
	return out


func _run_next() -> void:
	_running = true
	var request: Dictionary = _queue.pop_front()
	_in_flight = {
		"peer": request.peer,
		"id": request.id,
		"cancelled": false,
		"method": request.method,
		"since": Time.get_ticks_msec(),
	}
	var flight: Dictionary = _in_flight
	request_started.emit(request.peer, request.method)
	var result: Variant = null
	var error: String = ""
	var data: Dictionary = {}
	if not methods.has(request.method):
		error = (
			"The editor plugin has no method %s; update the addon with `godot-mcp install`."
			% request.method
		)
	elif not request.method in WHILE_OUTDATED and outdated.is_valid():
		error = outdated.call()
	if error.is_empty():
		result = await methods[request.method].call(request.params)
		# Handlers never return null on purpose; null means the handler hit a script error.
		if result == null:
			error = (
				"The editor hit a script error in %s; the Godot Output panel has the details."
				% request.method
			)
		elif typeof(result) == TYPE_DICTIONARY and result.has("_error"):
			error = str(result._error)
			data = result.duplicate()
			data.erase("_error")
			result = null
	if not flight.cancelled:
		_reply(request.peer, request.id, result, error, data)
	if is_same(_in_flight, flight):
		_in_flight = {}
		_running = false


## The MCP server gave up waiting for request `id`: drop it from the queue, or stop waiting for it
## if it is running so later requests are not blocked behind a handler that never returns.
func _cancel(peer_id: int, id: Variant) -> void:
	for i: int in range(_queue.size() - 1, -1, -1):
		if _queue[i].peer == peer_id and _queue[i].id == id:
			_queue.remove_at(i)
	if not _in_flight.is_empty() and _in_flight.peer == peer_id and _in_flight.id == id:
		push_warning("Godot MCP: a request did not finish in time and was abandoned.")
		_in_flight.cancelled = true
		_in_flight = {}
		_running = false


func _reply(
	peer_id: int, id: Variant, result: Variant, error: String = "", data: Dictionary = {}
) -> void:
	if not _peers.has(peer_id):
		return
	var msg: Dictionary = {"id": id}
	if error.is_empty():
		msg.result = result
	else:
		msg.error = error
		if not data.is_empty():
			msg.data = data
	_peers[peer_id].ws.send_text(JSON.stringify(msg, "", false, true))

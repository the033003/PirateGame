@tool
extends RefCounted
## Playing scenes from the editor, and which debugger session belongs to the game. Lifecycle and
## runtime events of editor-started games are forwarded to agents as `game {session, event, data}`.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

const RUN_ARGS := "editor/run/main_run_args"
const MAX_LOG := 5000

var ctx: McpContext
## session_id -> output entries the game forwarded, kept for agents that connect later.
var _logs: Dictionary = {}


func methods() -> Dictionary:
	return {
		"run.play": play,
		"run.wait": wait_for_game,
		"run.stop": stop,
		"run.list": list,
		"run.break": break_state,
		"run.continue": resume,
		"run.log": log,
	}


func setup() -> void:
	if ctx.debugger != null:
		ctx.debugger.game_event.connect(_on_game_event)


func teardown() -> void:
	if ctx.debugger != null and ctx.debugger.game_event.is_connected(_on_game_event):
		ctx.debugger.game_event.disconnect(_on_game_event)


## Plays the main scene or `scene` and returns the scenes the editor saved for it. The server waits
## for the game with run.wait, so it can tell these saves from later ones.
func play(p: Dictionary) -> Variant:
	if EditorInterface.is_playing_scene():
		return ctx.err(
			(
				(
					"The editor is already playing %s; stop that run first,"
					+ ' or use mode "process" for another instance.'
				)
				% EditorInterface.get_playing_scene()
			)
		)
	var scene: String = str(p.get("scene", ""))
	if scene.is_empty():
		if str(ProjectSettings.get_setting("application/run/main_scene", "")).is_empty():
			return ctx.err('The project has no main scene; pass scene: "res://….tscn".')
	else:
		scene = ctx.normalize_path(scene)
		if not ResourceLoader.exists(scene):
			return ctx.err("Scene %s does not exist." % scene)
	# Extra arguments go through the run-args setting only for this launch, restored right after.
	var args: Array = p.get("args", [])
	var old_args: String = ProjectSettings.get_setting(RUN_ARGS, "")
	if not args.is_empty():
		var joined: String = " ".join(PackedStringArray(args))
		# Only a standalone "--" separates user args; "--server=…" is an ordinary argument.
		var has_separator: bool = old_args.split(" ", false).has("--")
		var combined: String = (
			"%s %s" % [old_args, joined] if has_separator else "%s -- %s" % [old_args, joined]
		)
		ProjectSettings.set_setting(RUN_ARGS, combined.strip_edges())
		# The editor caches project settings and refreshes them on a deferred signal.
		await (Engine.get_main_loop() as SceneTree).process_frame
		await (Engine.get_main_loop() as SceneTree).process_frame
	var paths: Array = ctx.server.methods["files.may_save"].call({"play": true})
	var conflict: Dictionary = await ctx.server.methods["files.check_play"].call({"paths": paths})
	if ctx.is_err(conflict):
		ProjectSettings.set_setting(RUN_ARGS, old_args)
		return conflict
	var others: Array = ctx.server.methods["files.edited_by_others"].call({"paths": paths})
	if scene.is_empty():
		EditorInterface.play_main_scene()
	else:
		EditorInterface.play_custom_scene(scene)
	if not args.is_empty():
		ProjectSettings.set_setting(RUN_ARGS, old_args)
	var saved: Array = ctx.server.methods["files.saved"].call({})
	return {
		"saved": saved,
		"others": saved.filter(func(path: String) -> bool: return others.has(path)),
	}


## Waits until the runtime helper of the game just played has said hello.
func wait_for_game(p: Dictionary) -> Variant:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var deadline: int = Time.get_ticks_msec() + int(p.get("timeout_ms", 30000))
	var session: int = -1
	while Time.get_ticks_msec() < deadline:
		if not EditorInterface.is_playing_scene():
			var message: String = (
				"The game stopped right after starting; check godot_logs"
				+ " and the editor's Output panel."
			)
			return ctx.err(message)
		var ids: Array[int] = ctx.debugger.active_sessions()
		if not ids.is_empty():
			session = ids[-1]
			if ctx.debugger.is_ready(session):
				return {"session": session, "ready": true}
		await tree.process_frame
	return {"session": session, "ready": false}


func stop(p: Dictionary) -> Variant:
	var session: int = int(p.get("session", -1))
	if (
		not EditorInterface.is_playing_scene()
		or (session >= 0 and ctx.debugger.state(session) == "stopped")
	):
		return {"stopped": false}
	EditorInterface.stop_playing_scene()
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var deadline: int = Time.get_ticks_msec() + 10000
	while EditorInterface.is_playing_scene() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	return {"stopped": not EditorInterface.is_playing_scene()}


func list(_p: Dictionary) -> Variant:
	var sessions: Array = ctx.debugger.active_sessions().map(
		func(id: int) -> Dictionary:
			return {
				"session": id,
				"state": ctx.debugger.state(id),
				"ready": ctx.debugger.is_ready(id),
				"pid": ctx.debugger.pid(id),
			}
	)
	return {
		"playing":
		EditorInterface.get_playing_scene() if EditorInterface.is_playing_scene() else "",
		"sessions": sessions,
	}


## Whether a session (default the newest) is stopped, and why: {session, stopped, reason, stack, …}.
func break_state(p: Dictionary) -> Variant:
	var session: int = int(p.get("session", -1))
	if session < 0:
		session = ctx.debugger.newest_session()
	if session < 0:
		return ctx.err("No game started from the editor is running.")
	var out: Dictionary = {"session": session, "stopped": ctx.debugger.state(session) == "breaked"}
	if out.stopped:
		await ctx.debugger.wait_stack(session)
		out.merge(ctx.debugger.break_info(session))
	return out


## Continues a stopped game through the editor's debugger (works without a godot_debug session).
func resume(p: Dictionary) -> Variant:
	var session: int = int(p.get("session", -1))
	if session < 0:
		session = ctx.debugger.newest_session()
	if session < 0 or ctx.debugger.state(session) != "breaked":
		return ctx.err("No game started from the editor is stopped at a breakpoint or error.")
	if not await ctx.debugger.continue_game(session):
		return ctx.err("The game did not resume; press Continue in the editor's Debugger panel.")
	return {"session": session, "running": true}


## Output a game started from the editor printed so far (for a run the agent did not see start).
func log(p: Dictionary) -> Variant:
	return {"entries": _logs.get(int(p.get("session", -1)), [])}


func _on_game_event(session_id: int, event: String, data: Dictionary) -> void:
	if event == "started":
		_logs[session_id] = []
	elif event == "log":
		var kept: Array = _logs.get(session_id, [])
		kept.append_array(data.get("entries", []))
		if kept.size() > MAX_LOG:
			kept = kept.slice(kept.size() - MAX_LOG)
		_logs[session_id] = kept
	if ctx.server != null:
		ctx.server.send_event("game", {"session": session_id, "event": event, "data": data})

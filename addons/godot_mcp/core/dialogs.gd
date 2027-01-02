@tool
extends RefCounted


## The editor's open dialogs. Other windows, such as a floating script editor, wait for no answer,
## and a dialog in the edited scene belongs to the game.
static func visible() -> Array[Node]:
	var root: Window = EditorInterface.get_base_control().get_tree().root
	var scene: Node = EditorInterface.get_edited_scene_root()
	return root.find_children("*", "AcceptDialog", true, false).filter(
		func(d: AcceptDialog) -> bool:
			return d.visible and not (scene != null and (d == scene or scene.is_ancestor_of(d)))
	)


## Script reloads use a separate dialog. Its "resave" action can overwrite several files.
static func script_reload(d: Window) -> bool:
	if d.get_class() != "ConfirmationDialog":
		return false
	for connection: Dictionary in (d as ConfirmationDialog).custom_action.get_connections():
		var callback: Callable = connection.callable
		# As of 4.8 a child of ScriptEditor owns the confirmation and its callbacks.
		var owner: Node = callback.get_object() as Node
		var editor: ScriptEditor = EditorInterface.get_script_editor()
		if owner != editor and (owner != d.get_parent() or not editor.is_ancestor_of(owner)):
			continue
		for child: Node in (d as ConfirmationDialog).get_ok_button().get_parent().get_children():
			if child is Button:
				for pressed: Dictionary in child.pressed.get_connections():
					var action: Callable = pressed.callable
					if action.get_object() == d and action.get_bound_arguments() == ["resave"]:
						return true
	return false


static func buttons(d: Window) -> Dictionary:
	if not d is AcceptDialog:
		return {}
	var dialog: AcceptDialog = d as AcceptDialog
	var result: Dictionary = {"ok": dialog.get_ok_button()}
	if d is ConfirmationDialog:
		result.cancel = (d as ConfirmationDialog).get_cancel_button()
	# Only identify the editor's own confirmations by their bound action, never translated text.
	if d.is_class("DependencyErrorDialog") or script_reload(d):
		return result
	if d.get_class() != "ConfirmationDialog":
		return {}
	# The save prompt moves to the last exclusive window when shown.
	var editor: Node = EditorInterface.get_base_control().get_parent()
	var owned: bool = false
	for connection: Dictionary in dialog.custom_action.get_connections():
		var callback: Callable = connection.callable
		if callback.get_object() == editor:
			owned = true
			break
	if not owned:
		return {}
	for child: Node in dialog.get_ok_button().get_parent().get_children():
		var b: Button = child as Button
		if b == null or not b.is_visible_in_tree() or b.disabled:
			continue
		for connection: Dictionary in b.pressed.get_connections():
			var callback: Callable = connection.callable
			var args: Array = callback.get_bound_arguments()
			if callback.get_object() == d and args.size() == 1 and args[0] in ["resave", "discard"]:
				result[args[0]] = b
	if result.has("discard"):
		# A Save button can also quit the editor or close the project.
		result.erase("ok")
	return result if result.has("resave") or result.has("discard") else {}


static func describe(d: Window) -> Dictionary:
	var out: Dictionary = {"title": d.title}
	if not d is AcceptDialog or d is FileDialog:
		return out
	var message: String = (d as AcceptDialog).dialog_text.strip_edges()
	if not message.is_empty():
		out.text = message.left(400)
	var choices: Dictionary = buttons(d)
	if choices.is_empty():
		return out
	out.buttons = {}
	for key: String in choices:
		var b: Button = choices[key]
		if b.is_visible_in_tree() and not b.disabled:
			out.buttons[key] = b.atr(b.text)
	var items: Array = []
	for tree: Tree in d.find_children("*", "Tree", true, false):
		if not tree.is_visible_in_tree() or not tree.get_root():
			continue
		var item: TreeItem = tree.get_root().get_first_child()
		while item and items.size() < 50:
			items.append(item.get_text(0))
			item = item.get_next()
		if item:
			out.truncated = true
	if not items.is_empty():
		out.items = items
	elif script_reload(d):
		out.text = "Scripts changed on disk. Check unsaved_scripts in godot_editor state before reloading."
	return out


static func list() -> Array:
	return visible().map(describe)

@tool
extends RefCounted
## Localization overflow audit: lays scenes out per locale off-screen and reports text that does
## not fit. Translations are looked up in the project's Translation resources directly, so the
## editor's own UI language is never touched.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

const TEXT_CLASSES := ["Label", "Button", "RichTextLabel"]
const MAX_ROWS := 200

var ctx: McpContext


func methods() -> Dictionary:
	return {"l10n.audit": audit}


func audit(p: Dictionary) -> Variant:
	var by_locale: Dictionary = _translations()
	if by_locale.is_empty():
		return ctx.err(
			(
				"The project has no translations in internationalization/locale/translations;"
				+ " add a CSV and register it with add_locale."
			)
		)
	var locales: Array = p.get("locales", by_locale.keys())
	for loc: String in locales:
		if not by_locale.has(str(loc)):
			return ctx.err(
				(
					"No translation for locale %s; the project has %s."
					% [loc, ", ".join(by_locale.keys())]
				)
			)
	var size: Vector2 = Vector2(
		float(ProjectSettings.get_setting("display/window/size/viewport_width", 1152)),
		float(ProjectSettings.get_setting("display/window/size/viewport_height", 648))
	)
	if p.has("size"):
		var parsed: Dictionary = ctx.parse(p.size, TYPE_VECTOR2)
		if parsed.has("_error"):
			return ctx.err("size: %s" % parsed._error)
		size = parsed.value
	var rows: Array = []
	var checked: int = 0
	var vp: SubViewport = SubViewport.new()
	vp.size = Vector2i(size)
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	# Under the 2D editor viewport the scene gets the project's theme, not the editor's.
	EditorInterface.get_editor_viewport_2d().add_child(vp)
	for scene: String in p.get("scenes", []):
		var path: String = ctx.normalize_path(str(scene))
		var packed: PackedScene = load(path) if ResourceLoader.exists(path) else null
		if packed == null:
			vp.queue_free()
			return ctx.err("Scene %s does not load." % path)
		for loc: String in locales:
			var inst: Node = packed.instantiate(PackedScene.GEN_EDIT_STATE_DISABLED)
			var texts: int = _apply(inst, by_locale[str(loc)])
			checked += texts
			vp.add_child(inst)
			await ctx.plugin.get_tree().process_frame
			await ctx.plugin.get_tree().process_frame
			for row: Dictionary in _measure(inst, Rect2(Vector2.ZERO, size)):
				if rows.size() < MAX_ROWS:
					row["scene"] = path
					row["locale"] = str(loc)
					rows.append(row)
			vp.remove_child(inst)
			inst.free()
	vp.queue_free()
	return {
		"checked": checked, "size": "%dx%d" % [size.x, size.y], "problems": _merge_locales(rows),
	}


## One row per problem: a layout problem that every locale shares (e.g. a bar authored a few
## pixels off-screen) is listed once with all its locales instead of once per locale.
func _merge_locales(rows: Array) -> Array:
	var merged: Array = []
	var by_key: Dictionary = {}
	for row: Dictionary in rows:
		var key_row: Dictionary = row.duplicate()
		key_row.erase("locale")
		key_row.erase("text")
		var key: String = JSON.stringify(key_row, "", true)
		if by_key.has(key):
			var first: Dictionary = by_key[key]
			if first.has("locale"):
				first["locales"] = [first.locale]
				first.erase("locale")
				first.erase("text")
			first.locales.append(row.locale)
		else:
			by_key[key] = row
			merged.append(row)
	return merged


## locale -> [Translation] from the project setting.
func _translations() -> Dictionary:
	var out: Dictionary = {}
	for path: String in ProjectSettings.get_setting(
		"internationalization/locale/translations", PackedStringArray()
	):
		if not ResourceLoader.exists(path):
			continue
		# Fresh from disk: right after a reimport the cached copy can be stale (Godot 4.4).
		var t: Translation = (
			ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as Translation
		)
		if t == null:
			continue
		if not out.has(t.locale):
			out[t.locale] = []
		out[t.locale].append(t)
	return out


## Replaces translatable texts with their translation; returns how many texts were set.
func _apply(root: Node, translations: Array) -> int:
	# Pick every node first: turning off a parent's auto-translation would stop the children that
	# inherit it.
	var targets: Array[Node] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if _is_text(n) and not str(n.get("text")).is_empty() and _auto_translates(n, root):
			targets.append(n)
	for n: Node in targets:
		var key: StringName = StringName(str(n.get("text")))
		for t: Translation in translations:
			var msg: StringName = t.get_message(key)
			if not String(msg).is_empty():
				n.set("text", String(msg))
				break
		n.set("auto_translate_mode", Node.AUTO_TRANSLATE_MODE_DISABLED)
	return targets.size()


## Resolves inherited auto_translate_mode inside the instance (the root inherits "always").
## Node.can_auto_translate() cannot be used: the instance is not in the tree yet, and Godot 4.4
## answers it only for nodes in the tree.
func _auto_translates(n: Node, root: Node) -> bool:
	var at: Node = n
	while at != null:
		var mode: Node.AutoTranslateMode = at.auto_translate_mode
		if mode != Node.AUTO_TRANSLATE_MODE_INHERIT:
			return mode == Node.AUTO_TRANSLATE_MODE_ALWAYS
		if at == root:
			return true
		at = at.get_parent()
	return true


func _is_text(n: Node) -> bool:
	return TEXT_CLASSES.any(func(cls: String) -> bool: return n.is_class(cls))


func _measure(root: Node, screen: Rect2) -> Array:
	var rows: Array = []
	var with_text: Dictionary = _text_holders(root)
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_front()
		stack.append_array(n.get_children())
		# Controls without text (backgrounds, touch areas) cannot have a localization problem.
		if not with_text.has(n) or not (n as Control).is_visible_in_tree():
			continue
		var c: Control = n
		var row: Dictionary = {}
		var managed: bool = c.get_parent() is Container
		if _is_text(c) and not str(c.get("text")).is_empty():
			row = _text_fit(c)
		if row.is_empty() and not managed:
			var designed: Vector2 = _designed_size(c, screen.size)
			if c.size.x > designed.x + 0.5 or c.size.y > designed.y + 0.5:
				row = {"kind": "grows", "size": _vec(designed), "need": _vec(c.size)}
		if (
			row.is_empty()
			and c.size != Vector2.ZERO
			and not screen.encloses(c.get_global_rect().grow(-0.5))
		):
			var r: Rect2 = c.get_global_rect()
			row = {
				"kind": "offscreen",
				"rect": "Rect2(%d, %d, %d, %d)" % [r.position.x, r.position.y, r.size.x, r.size.y],
			}
		if not row.is_empty():
			row["node"] = str(root.get_path_to(c)) if c != root else "."
			if _is_text(c):
				row["text"] = str(c.get("text")).left(60)
			rows.append(row)
	return rows


## Controls that show text, and the controls containing them.
func _text_holders(root: Node) -> Dictionary:
	var out: Dictionary = {}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not _is_text(n) or str(n.get("text")).is_empty():
			continue
		var at: Node = n
		while at is Control and not out.has(at):
			out[at] = true
			if at == root:
				break
			at = at.get_parent()
	return out


## Size the anchors and offsets ask for, before the minimum size makes the control grow.
func _designed_size(c: Control, screen: Vector2) -> Vector2:
	var parent_size: Vector2 = screen
	if c.get_parent() is Control:
		parent_size = (c.get_parent() as Control).size
	return Vector2(
		(c.anchor_right - c.anchor_left) * parent_size.x + c.offset_right - c.offset_left,
		(c.anchor_bottom - c.anchor_top) * parent_size.y + c.offset_bottom - c.offset_top
	)


## Text that is cut off (clip, ellipsis, too many lines) or drawn outside its control.
func _text_fit(c: Control) -> Dictionary:
	if c is RichTextLabel:
		return _rich_text_fit(c as RichTextLabel)
	var style: StyleBox = c.get_theme_stylebox("normal")
	var avail: Vector2 = c.size - (style.get_minimum_size() if style != null else Vector2.ZERO)
	var clip: bool = (
		bool(c.get("clip_text"))
		or int(c.get("text_overrun_behavior")) != TextServer.OVERRUN_NO_TRIMMING
	)
	var wraps: bool = "autowrap_mode" in c and int(c.get("autowrap_mode")) != TextServer.AUTOWRAP_OFF
	if c is Label and wraps:
		var label: Label = c
		if label.get_line_count() > label.get_visible_line_count():
			return {
				"kind": "truncated" if clip or label.max_lines_visible >= 0 else "overflow",
				"lines": label.get_line_count(),
				"visible_lines": label.get_visible_line_count(),
			}
		return {}
	if not clip:
		return {}
	var font: Font = c.get_theme_font("font")
	var font_size: int = c.get_theme_font_size("font_size")
	var text: String = str(c.get("text"))
	if c is Label and (c as Label).uppercase:
		text = text.to_upper()
	var width: float = 0.0
	for line: String in text.split("\n"):
		width = maxf(width, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	if c is Button and (c as Button).icon != null:
		width += (c as Button).icon.get_width() + c.get_theme_constant("h_separation")
	if width > avail.x + 0.5:
		return {
			"kind": "truncated",
			"size": _vec(c.size),
			"need": _vec(Vector2(width + c.size.x - avail.x, c.size.y)),
		}
	return {}


func _rich_text_fit(rtl: RichTextLabel) -> Dictionary:
	if rtl.fit_content or rtl.scroll_active:
		return {}
	var need: Vector2 = Vector2(rtl.get_content_width(), rtl.get_content_height())
	if need.y > rtl.size.y + 0.5:
		return {"kind": "truncated", "size": _vec(rtl.size), "need": _vec(need)}
	return {}


func _vec(v: Vector2) -> String:
	return "%dx%d" % [ceili(v.x - 0.01), ceili(v.y - 0.01)]

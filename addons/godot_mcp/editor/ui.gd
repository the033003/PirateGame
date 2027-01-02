@tool
extends RefCounted
## godot_ui: Control layout presets, container sizing, theme overrides, focus neighbours and a
## layout audit (off-screen and overlapping Controls) at a given resolution.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const Controls := preload("res://addons/godot_mcp/runtime/handlers/input/controls.gd")

const PRESETS := [
	"top_left",
	"top_right",
	"bottom_left",
	"bottom_right",
	"center_left",
	"center_top",
	"center_right",
	"center_bottom",
	"center",
	"left_wide",
	"top_wide",
	"right_wide",
	"bottom_wide",
	"vcenter_wide",
	"hcenter_wide",
	"full_rect",
]
const MODES := ["minsize", "keep_width", "keep_height", "keep_size"]
const LAYOUT_PROPS := [
	"layout_mode",
	"anchor_left",
	"anchor_top",
	"anchor_right",
	"anchor_bottom",
	"offset_left",
	"offset_top",
	"offset_right",
	"offset_bottom",
	"grow_horizontal",
	"grow_vertical",
]
const THEME_KINDS := {
	"color": ["colors", TYPE_COLOR],
	"constant": ["constants", TYPE_INT],
	"font": ["fonts", TYPE_OBJECT],
	"font_size": ["font_sizes", TYPE_INT],
	"stylebox": ["styles", TYPE_OBJECT],
	"icon": ["icons", TYPE_OBJECT],
}
const THEME_CLASSES := {"font": "Font", "stylebox": "StyleBox", "icon": "Texture2D"}
const DIRECTIONS := {
	"left": "focus_neighbor_left",
	"top": "focus_neighbor_top",
	"right": "focus_neighbor_right",
	"bottom": "focus_neighbor_bottom",
	"next": "focus_next",
	"previous": "focus_previous",
}
const MAX_REPORT := 40

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"ui.preset": preset,
		"ui.sizing": sizing,
		"ui.theme": theme,
		"ui.focus": focus,
		"ui.focus_list": focus_list,
		"ui.audit": audit,
	}


func preset(p: Dictionary) -> Variant:
	var target: Variant = _control(p)
	if ctx.is_err(target):
		return target
	var root: Node = target[0]
	var c: Control = target[1]
	var name: String = str(p.get("preset", "")).to_lower().trim_prefix("preset_")
	var index: int = PRESETS.find(name)
	if index == -1:
		return ctx.err(
			'Unknown preset "%s"; use one of %s.' % [name, ", ".join(PackedStringArray(PRESETS))]
		)
	var mode: int = MODES.find(str(p.get("mode", "keep_size")).to_lower().trim_prefix("preset_mode_"))
	if mode == -1:
		return ctx.err("Unknown mode; use one of %s." % ", ".join(PackedStringArray(MODES)))
	if c.get_parent() is Container:
		return ctx.err(
			(
				"%s is inside a %s, which places it; use godot_ui sizing instead of a preset."
				% [ctx.rel(root, c), c.get_parent().get_class()]
			)
		)
	var margin: int = int(p.get("margin", 0))
	return _edit(
		root,
		c,
		"layout preset %s on %s" % [name, ctx.rel(root, c)],
		LAYOUT_PROPS,
		func() -> void:
			c.set("layout_mode", 1)
			c.set_anchors_and_offsets_preset(index, mode, margin)
			c.grow_horizontal = _grow(index, true)
			c.grow_vertical = _grow(index, false)
	)


func sizing(p: Dictionary) -> Variant:
	var target: Variant = _control(p)
	if ctx.is_err(target):
		return target
	var root: Node = target[0]
	var c: Control = target[1]
	var values: Dictionary = {}
	for key: String in ["horizontal", "vertical"]:
		if p.get(key) == null:
			continue
		var prop: String = "size_flags_" + key
		var flags: int = _size_flags(p[key])
		if flags < 0:
			var message: String = (
				"Bad %s flags %s; use fill, expand, shrink_center, shrink_end, shrink_begin or fill|expand."
				% [key, JSON.stringify(p[key])]
			)
			return ctx.err(message)
		values[prop] = flags
	if p.get("stretch") != null:
		values["size_flags_stretch_ratio"] = float(p.stretch)
	if p.get("min_size") != null:
		var parsed: Dictionary = ctx.parse_for(c, "custom_minimum_size", p.min_size)
		if parsed.has("_error"):
			return parsed
		values["custom_minimum_size"] = parsed.value
	if values.is_empty():
		return ctx.err("Pass horizontal, vertical, stretch or min_size.")
	var what: String = "sizing of %s" % ctx.rel(root, c)
	return _edit(root, c, what, values.keys(), func() -> void: _set_props(c, values))


func theme(p: Dictionary) -> Variant:
	var target: Variant = _control(p)
	if ctx.is_err(target):
		return target
	var root: Node = target[0]
	var c: Control = target[1]
	var kind: String = str(p.get("kind", ""))
	if not THEME_KINDS.has(kind):
		return ctx.err(
			(
				'Unknown kind "%s"; use one of %s.'
				% [kind, ", ".join(PackedStringArray(THEME_KINDS.keys()))]
			)
		)
	var name: String = str(p.get("name", ""))
	var prop: String = "theme_override_%s/%s" % [THEME_KINDS[kind][0], name]
	if Value.property_info(c, prop).is_empty():
		var known: PackedStringArray = []
		var prefix: String = "theme_override_%s/" % THEME_KINDS[kind][0]
		for info: Dictionary in c.get_property_list():
			if str(info.name).begins_with(prefix):
				known.append(str(info.name).trim_prefix(prefix))
		return ctx.err(
			'%s has no theme %s "%s"; known: %s.' % [c.get_class(), kind, name, ", ".join(known)]
		)
	var value: Variant = null
	if p.get("value") != null:
		var parsed: Dictionary = ctx.parse(p.value, THEME_KINDS[kind][1])
		if parsed.has("_error"):
			return parsed
		value = parsed.value
		if (
			THEME_CLASSES.has(kind)
			and not (value is Object and (value as Object).is_class(THEME_CLASSES[kind]))
		):
			return ctx.err(
				(
					'A %s override needs a %s resource like preload("res://….tres").'
					% [kind, THEME_CLASSES[kind]]
				)
			)
	var what: String = ("remove %s override %s" if value == null else "%s override %s") % [kind, name]
	return _edit(
		root, c, "%s on %s" % [what, ctx.rel(root, c)], [prop], func() -> void: c.set(prop, value)
	)


func focus(p: Dictionary) -> Variant:
	var target: Variant = _control(p)
	if ctx.is_err(target):
		return target
	var root: Node = target[0]
	var c: Control = target[1]
	var wanted: Dictionary = {}
	if bool(p.get("auto", false)):
		var suggested: Dictionary = _suggest(c, _focusables(root, root))
		for dir: String in suggested:
			if str(c.get(DIRECTIONS[dir])).is_empty():
				wanted[dir] = suggested[dir]
	var given: Dictionary = (
		p.get("neighbors", {}) if typeof(p.get("neighbors")) == TYPE_DICTIONARY else {}
	)
	for dir: String in given:
		if not DIRECTIONS.has(dir):
			return ctx.err(
				(
					'Unknown direction "%s"; use %s.'
					% [dir, ", ".join(PackedStringArray(DIRECTIONS.keys()))]
				)
			)
		wanted[dir] = str(given[dir])
	if wanted.is_empty():
		return ctx.err(
			'Pass neighbors: {left: "Path", …} or auto: true (no free direction had a suggestion).'
		)
	var values: Dictionary = {}
	for dir: String in wanted:
		var path: String = wanted[dir]
		if path.is_empty():
			values[DIRECTIONS[dir]] = NodePath()
			continue
		var other: Variant = ctx.node(root, path)
		if ctx.is_err(other):
			return other
		if not other is Control:
			return ctx.err("Focus neighbour %s is not a Control." % path)
		values[DIRECTIONS[dir]] = c.get_path_to(other)
	var what: String = "focus neighbours of %s" % ctx.rel(root, c)
	return _edit(root, c, what, values.keys(), func() -> void: _set_props(c, values))


## Focusable Controls under `node` with their neighbours and geometric suggestions for unset ones.
func focus_list(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var under: Node = t[1]
	var all: Array[Control] = _focusables(root, root)
	var out: Array = []
	for c: Control in _focusables(root, under):
		var entry: Dictionary = {"node": ctx.rel(root, c)}
		var suggested: Dictionary = _suggest(c, all)
		var missing: Dictionary = {}
		for dir: String in DIRECTIONS:
			var path: NodePath = c.get(DIRECTIONS[dir])
			if not path.is_empty():
				var other: Node = c.get_node_or_null(path)
				entry[dir] = ctx.rel(root, other) if other != null else "missing: " + str(path)
			elif suggested.has(dir):
				missing[dir] = suggested[dir]
		if not missing.is_empty():
			entry.suggested = missing
		out.append(entry)
	return {"controls": out}


## Lays the scene out at `size` (as the project's stretch settings would) in an offscreen
## viewport and reports visible Controls outside it and partially overlapping siblings.
func audit(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var under: Node = t[1]
	var size: String = "%dx%d" % [
		ProjectSettings.get_setting("display/window/size/viewport_width", 1152),
		ProjectSettings.get_setting("display/window/size/viewport_height", 648),
	]
	var parts: PackedStringArray = str(p.get("size", size)).to_lower().split("x")
	if (
		parts.size() != 2
		or not parts[0].is_valid_int()
		or not parts[1].is_valid_int()
		or int(parts[0]) <= 0
		or int(parts[1]) <= 0
	):
		return ctx.err('Pass size as "WIDTHxHEIGHT", e.g. "1920x3240".')
	var layout: Vector2 = _layout_size(Vector2(int(parts[0]), int(parts[1])))
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(roundi(layout.x), roundi(layout.y))
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var copy: Node = (root as Node).duplicate()
	viewport.add_child(copy)
	# In the plugin's branch the copy inherits the editor theme, which changes minimum sizes.
	root.add_child(viewport, false, Node.INTERNAL_MODE_BACK)
	var tree: SceneTree = ctx.plugin.get_tree()
	for i: int in 3:
		await tree.process_frame
	if not is_instance_valid(copy) or not is_instance_valid(under):
		if is_instance_valid(viewport):
			viewport.queue_free()
		return ctx.err("The scene changed during layout; open it again and retry the audit.")
	var start: Node = copy if under == root else copy.get_node_or_null(root.get_path_to(under))
	var screen: Rect2 = Rect2(Vector2.ZERO, layout)
	var offscreen: Array = []
	var overlaps: Array = []
	var visited: Array[Control] = []
	var stack: Array[Node] = []
	if start != null:
		stack.append(start)
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is CanvasItem and not (n as CanvasItem).is_visible_in_tree():
			continue
		var siblings: Array[Control] = []
		for child: Node in n.get_children():
			stack.append(child)
			if (
				child is Control
				and (child as Control).is_visible_in_tree()
				and _area(child.get_global_rect()) > 0.0
			):
				siblings.append(child)
		if not n is Container:
			_overlaps(copy, siblings, screen, overlaps)
		if n is Control and _area((n as Control).get_global_rect()) > 0.0:
			visited.append(n)
			var rect: Rect2 = (n as Control).get_global_rect()
			if not screen.encloses(rect):
				offscreen.append(
					{
						"node": ctx.rel(copy, n),
						"rect": _rect(rect),
						"outside": _outside(rect, screen),
					}
				)
	var covered: Array = _covered(copy, visited)
	viewport.queue_free()
	var result: Dictionary = {
		"layout": "%dx%d" % [roundi(layout.x), roundi(layout.y)],
		"offscreen": offscreen.slice(0, MAX_REPORT),
		"overlaps": overlaps.slice(0, MAX_REPORT),
		"covered": covered.slice(0, MAX_REPORT),
	}
	if maxi(offscreen.size(), maxi(overlaps.size(), covered.size())) > MAX_REPORT:
		result.total = {
			"offscreen": offscreen.size(), "overlaps": overlaps.size(), "covered": covered.size(),
		}
	return result


## Applies `change` to `c`, records the before/after values of `props` as one undo action and
## returns the properties that changed.
func _edit(root: Node, c: Control, what: String, props: Array, change: Callable) -> Variant:
	var before: Dictionary = {}
	for prop: String in props:
		before[prop] = c.get(prop)
	change.call()
	var after: Dictionary = {}
	var changed: Array = []
	for prop: String in props:
		after[prop] = c.get(prop)
		if after[prop] != before[prop] or typeof(after[prop]) != typeof(before[prop]):
			changed.append("%s:%s" % [ctx.rel(root, c), prop])
	_set_props(c, before)
	if changed.is_empty():
		return {"changed": []}
	var ur: EditorUndoRedoManager = ctx.begin(what, root)
	# One method call per direction: anchors must be set before offsets, in both directions.
	ur.add_do_method(self, "_set_props", c, after)
	ur.add_undo_method(self, "_set_props", c, before)
	ctx.commit(root.scene_file_path)
	return {"changed": changed}


func _set_props(c: Object, values: Dictionary) -> void:
	for prop: String in values:
		c.set(prop, values[prop])


func _control(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	if not t[1] is Control:
		return ctx.err(
			"%s is a %s, not a Control." % [ctx.rel(t[0], t[1]), (t[1] as Node).get_class()]
		)
	return t


## Size flags from names like "fill|expand" (or an int); -1 if a name is unknown.
func _size_flags(raw: Variant) -> int:
	if typeof(raw) in [TYPE_INT, TYPE_FLOAT] or str(raw).is_valid_int():
		return int(raw)
	var names: Dictionary = {
		"shrink_begin": 0,
		"begin": 0,
		"fill": 1,
		"expand": 2,
		"expand_fill": 3,
		"shrink_center": 4,
		"shrink_end": 8,
	}
	var total: int = 0
	for part: String in str(raw).to_lower().split("|"):
		var name: String = part.strip_edges().trim_prefix("size_")
		if not names.has(name):
			return -1
		total |= int(names[name])
	return total


## Grow direction Godot's own anchor presets use (Control::set_grow_direction_preset).
func _grow(index: int, horizontal: bool) -> int:
	var name: String = PRESETS[index]
	var begin: Array = (
		["top_right", "bottom_right", "center_right", "right_wide"]
		if horizontal
		else ["bottom_left", "bottom_right", "center_bottom", "bottom_wide"]
	)
	var end: Array = (
		["top_left", "bottom_left", "center_left", "left_wide"]
		if horizontal
		else ["top_left", "top_right", "center_top", "top_wide"]
	)
	if name in begin:
		return Control.GROW_DIRECTION_BEGIN
	if name in end:
		return Control.GROW_DIRECTION_END
	return Control.GROW_DIRECTION_BOTH


func _focusables(_root: Node, under: Node) -> Array[Control]:
	var out: Array[Control] = []
	var stack: Array[Node] = [under]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is CanvasItem and not (n as CanvasItem).visible:
			continue
		if n is Control and (n as Control).focus_mode != Control.FOCUS_NONE:
			out.append(n)
		for i: int in range(n.get_child_count() - 1, -1, -1):
			stack.append(n.get_child(i))
	return out


## Nearest focusable Control in each direction (scene-relative paths); next/previous follow
## reading order (top to bottom, then left to right).
func _suggest(c: Control, all: Array[Control]) -> Dictionary:
	var root: Node = EditorInterface.get_edited_scene_root()
	var center: Vector2 = c.get_global_rect().get_center()
	var best: Dictionary = {}
	var score: Dictionary = {}
	for other: Control in all:
		if other == c:
			continue
		var d: Vector2 = other.get_global_rect().get_center() - center
		var candidates: Dictionary = {}
		if d.x < -1.0:
			candidates.left = -d.x + 2.0 * absf(d.y)
		if d.x > 1.0:
			candidates.right = d.x + 2.0 * absf(d.y)
		if d.y < -1.0:
			candidates.top = -d.y + 2.0 * absf(d.x)
		if d.y > 1.0:
			candidates.bottom = d.y + 2.0 * absf(d.x)
		for dir: String in candidates:
			if not score.has(dir) or candidates[dir] < score[dir]:
				score[dir] = candidates[dir]
				best[dir] = ctx.rel(root, other)
	var order: Array = all.duplicate()
	order.sort_custom(
		func(a: Control, b: Control) -> bool:
			var ra: Vector2 = a.get_global_rect().get_center()
			var rb: Vector2 = b.get_global_rect().get_center()
			return ra.y < rb.y - 1.0 or (absf(ra.y - rb.y) <= 1.0 and ra.x < rb.x)
	)
	var i: int = order.find(c)
	if order.size() > 1:
		best.next = ctx.rel(root, order[(i + 1) % order.size()])
		best.previous = ctx.rel(root, order[(i - 1 + order.size()) % order.size()])
	return best


## Viewport size the project's stretch settings give for a window of `window` pixels.
func _layout_size(window: Vector2) -> Vector2:
	var mode: String = str(ProjectSettings.get_setting("display/window/stretch/mode", "disabled"))
	if mode == "disabled":
		return window
	var base: Vector2 = Vector2(
		float(ProjectSettings.get_setting("display/window/size/viewport_width", 1152)),
		float(ProjectSettings.get_setting("display/window/size/viewport_height", 648))
	)
	var aspect: String = str(ProjectSettings.get_setting("display/window/stretch/aspect", "keep"))
	var base_ratio: float = base.x / base.y
	var window_ratio: float = window.x / window.y
	if aspect == "ignore" or is_equal_approx(base_ratio, window_ratio):
		return base
	if base_ratio < window_ratio:
		if aspect in ["keep_height", "expand"]:
			return Vector2(base.y * window_ratio, base.y)
	elif aspect in ["keep_width", "expand"]:
		return Vector2(base.x, base.x / window_ratio)
	return base


## Overlaps of the on-screen parts of sibling rects.
func _overlaps(copy: Node, siblings: Array[Control], screen: Rect2, out: Array) -> void:
	for i: int in siblings.size():
		var a: Rect2 = siblings[i].get_global_rect().intersection(screen)
		for j: int in range(i + 1, siblings.size()):
			var b: Rect2 = siblings[j].get_global_rect().intersection(screen)
			var hit: Rect2 = a.intersection(b)
			# Enclosure (a background behind content) is a deliberate layering, not a clash.
			if _area(hit) > 0.0 and not a.encloses(b) and not b.encloses(a):
				out.append(
					{
						"nodes": [ctx.rel(copy, siblings[i]), ctx.rel(copy, siblings[j])],
						"overlap": _rect(hit),
					}
				)


## Buttons whose visible part lies under a Control that takes the mouse instead. `visited` holds the
## last drawn first. MOUSE_FILTER_PASS hands a click to the Control's parents, not to what it covers.
func _covered(copy: Node, visited: Array[Control]) -> Array:
	var out: Array = []
	for i: int in visited.size():
		var button: BaseButton = visited[i] as BaseButton
		if button == null:
			continue
		var rect: Rect2 = Controls.visible_rect(button)
		if not rect.has_area():
			continue
		for j: int in visited.size():
			var cover: Control = visited[j]
			var above: int = _layer(cover) - _layer(button)
			if (
				(above > 0 or (above == 0 and j < i))
				and cover.mouse_filter != Control.MOUSE_FILTER_IGNORE
				and cover.get_viewport() == button.get_viewport()
				and not cover.is_ancestor_of(button)
				and Controls.visible_rect(cover).encloses(rect)
			):
				out.append({"node": ctx.rel(copy, button), "by": ctx.rel(copy, cover)})
				break
	return out


func _layer(c: Control) -> int:
	var canvas: CanvasLayer = c.get_canvas_layer_node()
	return canvas.layer if canvas != null else 0


func _outside(rect: Rect2, screen: Rect2) -> String:
	var parts: PackedStringArray = []
	if rect.position.x < screen.position.x:
		parts.append("left %d" % roundi(screen.position.x - rect.position.x))
	if rect.end.x > screen.end.x:
		parts.append("right %d" % roundi(rect.end.x - screen.end.x))
	if rect.position.y < screen.position.y:
		parts.append("top %d" % roundi(screen.position.y - rect.position.y))
	if rect.end.y > screen.end.y:
		parts.append("bottom %d" % roundi(rect.end.y - screen.end.y))
	return ", ".join(parts)


func _area(rect: Rect2) -> float:
	return rect.size.x * rect.size.y


func _rect(rect: Rect2) -> String:
	return (
		"Rect2(%d, %d, %d, %d)"
		% [
			roundi(rect.position.x),
			roundi(rect.position.y),
			roundi(rect.size.x),
			roundi(rect.size.y),
		]
	)

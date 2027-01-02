@tool
extends RefCounted
## Theme items, StyleBox/LabelSettings/Font properties, applying themes, scene theme overrides.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")

## Theme.DataType order.
const KINDS := ["color", "constant", "font", "font_size", "icon", "stylebox"]
const KIND_LISTS := ["colors", "constants", "fonts", "font_sizes", "icons", "styles"]
const KIND_CLASS := ["", "", "Font", "", "Texture2D", "StyleBox"]

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"theme.read": read,
		"theme.set": set_item,
		"theme.edit": edit,
		"theme.apply": apply,
		"theme.overrides": overrides,
	}


func read(p: Dictionary) -> Variant:
	var t: Variant = Common.target(ctx, p)
	if ctx.is_err(t):
		return t
	if not t.res is Theme:
		return {
			"type": t.res.get_class(),
			"properties": Common.props(ctx, t.res, bool(p.get("verbose", false))),
		}
	var theme: Theme = t.res
	var types: Dictionary = {}
	for type: String in theme.get_type_list():
		if p.has("type") and str(p.type) != type:
			continue
		var entry: Dictionary = {}
		for kind: int in KINDS.size():
			var items: Dictionary = {}
			for name: String in theme.get_theme_item_list(kind, type):
				var value: Variant = theme.get_theme_item(kind, name, type)
				items[name] = (
					Common.summary(value)
					if (
						value is Resource
						and (value.resource_path.is_empty() or value.resource_path.contains("::"))
					)
					else ctx.out(value)
				)
			if not items.is_empty():
				entry[KIND_LISTS[kind]] = items
		var base: StringName = theme.get_type_variation_base(type)
		if not str(base).is_empty():
			entry.variation_of = str(base)
		types[type] = entry
	var out: Dictionary = {"types": types}
	if theme.default_font != null:
		out.default_font = ctx.out(theme.default_font)
	if theme.default_font_size > 0:
		out.default_font_size = theme.default_font_size
	return out


## Sets (or with value null clears) one theme item; kind "variation" sets the base type.
func set_item(p: Dictionary) -> Variant:
	var t: Variant = _theme(p)
	if ctx.is_err(t):
		return t
	var theme: Theme = t.res
	var type: String = str(p.get("type", ""))
	var raw: Variant = p.get("value")
	if type.is_empty():
		return ctx.err('Pass type: the theme type, like "Button".')
	if str(p.get("kind", "")) == "variation":
		var ur: EditorUndoRedoManager = ctx.begin("theme %s variation" % type, theme)
		ur.add_do_method(theme, "set_type_variation", type, str(raw) if raw != null else "")
		ur.add_undo_method(theme, "set_type_variation", type, theme.get_type_variation_base(type))
		ctx.commit(ctx.file_of(theme))
		return {"changed": ["%s:%s variation" % [t.label, type]], "saved": false}
	return _set_theme_item(t, type, p)


## Sets properties of a StyleBox/LabelSettings/Font: the target itself, or with type and name the
## stylebox, font or icon item inside a Theme.
func edit(p: Dictionary) -> Variant:
	var t: Variant = Common.target(ctx, p)
	if ctx.is_err(t):
		return t
	var res: Resource = t.res
	# An item inside a theme is undone with the theme: one made this session has no path yet, and
	# as its own context it would land in the open scene's history.
	var holder: Resource = t.res
	var label: String = t.label
	if res is Theme and p.has("name"):
		var theme: Theme = res
		var found: Resource = null
		for kind: Theme.DataType in [Theme.DATA_TYPE_STYLEBOX, Theme.DATA_TYPE_FONT, Theme.DATA_TYPE_ICON]:
			if theme.has_theme_item(kind, str(p.name), str(p.get("type", ""))):
				found = theme.get_theme_item(kind, str(p.name), str(p.get("type", "")))
				break
		if found == null:
			var message: String = (
				'%s has no stylebox, font or icon "%s" for type "%s"; add one with action "set".'
				% [label, p.name, p.get("type", "")]
			)
			return ctx.err(message)
		res = found
		label = "%s:%s/%s" % [label, p.get("type", ""), p.name]
	var parsed: Variant = Common.parse_values(ctx, res, p.get("values", {}), label)
	if ctx.is_err(parsed):
		return parsed
	if parsed.is_empty():
		return ctx.err("Pass values: {property: value} to change.")
	var ur: EditorUndoRedoManager = ctx.begin(
		"edit %s" % label,
		EditorInterface.get_edited_scene_root() if p.has("node") and not p.has("path") else holder
	)
	Common.add_props(ur, res, parsed)
	ctx.commit(ctx.file_of(holder))
	var changed: Array = parsed.keys().map(
		func(prop: String) -> String: return "%s:%s" % [label, prop]
	)
	return {"changed": changed, "saved": false}


## Theme → theme; LabelSettings → label_settings; with name a StyleBox/Font/Texture/size override.
func apply(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var parsed: Dictionary = ctx.parse(str(p.get("path", "")), TYPE_OBJECT)
	if ctx.is_err(parsed):
		return parsed
	var value: Variant = parsed.value
	var prop: String = ""
	var name: String = str(p.get("name", ""))
	if not name.is_empty():
		if value is StyleBox:
			prop = "theme_override_styles/" + name
		elif value is Font:
			prop = "theme_override_fonts/" + name
		elif value is Texture2D:
			prop = "theme_override_icons/" + name
		else:
			return ctx.err(
				(
					"An override by name needs path: a StyleBox, Font or Texture2D;"
					+ " use godot_node set for colors and constants."
				)
			)
	elif value is Theme:
		prop = "theme"
	elif value is LabelSettings:
		prop = "label_settings"
	else:
		return ctx.err(
			"Pass path: a Theme or LabelSettings, or name with a StyleBox/Font/Texture2D."
		)
	if not Common.has_property(n, prop):
		return ctx.err(
			"%s (%s) has no %s%s." % [p.node, n.get_class(), prop, Common.did_you_mean(n, prop)]
		)
	var ur: EditorUndoRedoManager = ctx.begin("apply %s to %s" % [prop, p.node], root)
	ur.add_do_property(n, prop, value)
	ur.add_undo_property(n, prop, n.get(prop))
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s:%s" % [ctx.rel(root, n), prop]], "saved": false}


## Every node with theme overrides, a theme, or a type variation.
func overrides(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var out: Dictionary = {}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_front()
		stack.append_array(n.get_children())
		if n != root and n.owner != root:
			continue
		var found: Dictionary = {}
		for info: Dictionary in n.get_property_list():
			var name: String = str(info.name)
			var is_override: bool = name.begins_with("theme_override_")
			if not (is_override or name in ["theme", "theme_type_variation", "label_settings"]):
				continue
			var value: Variant = n.get(name)
			if (
				value == null
				or (typeof(value) in [TYPE_STRING, TYPE_STRING_NAME] and str(value).is_empty())
			):
				continue
			if (
				is_override
				and not n.call(
					"has_theme_%s_override" % _override_kind(name), name.get_slice("/", 1)
				)
			):
				continue
			found[name] = (
				Common.summary(value)
				if value is Resource and value.resource_path.is_empty()
				else ctx.out(value)
			)
		if not found.is_empty():
			out[ctx.rel(root, n)] = found
	return out


## Sets or clears one item (kind is not "variation") of the theme `t` from _theme().
func _set_theme_item(t: Dictionary, type: String, p: Dictionary) -> Variant:
	var theme: Theme = t.res
	var name: String = str(p.get("name", ""))
	var raw: Variant = p.get("value")
	var kind: int = Common.enum_value(KINDS, p.get("kind", ""))
	if kind < 0:
		return ctx.err("kind must be one of %s or variation." % ", ".join(KINDS))
	if name.is_empty():
		return ctx.err('Pass name: the item name, like "font_color" or "normal".')
	var had: bool = theme.has_theme_item(kind, name, type)
	var old: Variant = theme.get_theme_item(kind, name, type) if had else null
	var value: Variant = null
	if raw == null and not had:
		return ctx.err('%s has no %s "%s" for %s.' % [t.label, KINDS[kind], name, type])
	if raw != null:
		value = _item_value(kind, raw)
		if ctx.is_err(value):
			return value
	var ur: EditorUndoRedoManager = ctx.begin("theme %s/%s/%s" % [type, KIND_LISTS[kind], name], theme)
	if value == null:
		ur.add_do_method(theme, "clear_theme_item", kind, name, type)
	else:
		ur.add_do_method(theme, "set_theme_item", kind, name, type, value.value)
		if value.value is Resource:
			ur.add_do_reference(value.value)
	if had:
		ur.add_undo_method(theme, "set_theme_item", kind, name, type, old)
	else:
		ur.add_undo_method(theme, "clear_theme_item", kind, name, type)
	ctx.commit(ctx.file_of(theme))
	return {"changed": ["%s:%s/%s/%s" % [t.label, type, KIND_LISTS[kind], name]], "saved": false}


func _item_value(kind: int, raw: Variant) -> Variant:
	match kind:
		Theme.DATA_TYPE_COLOR:
			return ctx.parse(raw, TYPE_COLOR)
		Theme.DATA_TYPE_CONSTANT, Theme.DATA_TYPE_FONT_SIZE:
			return ctx.parse(raw, TYPE_INT)
	var made: Variant
	if typeof(raw) == TYPE_DICTIONARY and raw.has("type"):
		made = Common.build(ctx, raw)
	else:
		var parsed: Dictionary = ctx.parse(raw, TYPE_OBJECT)
		if ctx.is_err(parsed):
			return parsed
		made = parsed.value
	if ctx.is_err(made):
		return made
	if not made is Object or not made.is_class(KIND_CLASS[kind]):
		return ctx.err(
			(
				'A %s item needs a %s, like {"type": "StyleBoxFlat", …} or preload("res://….tres").'
				% [KINDS[kind], KIND_CLASS[kind]]
			)
		)
	return {"value": made}


func _override_kind(prop: String) -> String:
	match prop.get_slice("/", 0):
		"theme_override_colors":
			return "color"
		"theme_override_constants":
			return "constant"
		"theme_override_fonts":
			return "font"
		"theme_override_font_sizes":
			return "font_size"
		"theme_override_icons":
			return "icon"
	return "stylebox"


func _theme(p: Dictionary) -> Variant:
	var t: Variant = Common.target(ctx, p)
	if ctx.is_err(t):
		return t
	if not t.res is Theme:
		return ctx.err("%s is a %s, not a Theme." % [t.label, t.res.get_class()])
	return t

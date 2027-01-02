@tool
extends RefCounted
## Converts between Godot values and the wire format: JSON for null, bools, numbers and strings,
## GDScript literal text ("Vector2(1, 2)", "preload(\"res://x.tres\")") for everything else.
## Shared by the editor plugin and the runtime autoload.

const Enums := preload("res://addons/godot_mcp/core/value/enums.gd")

const MAX_TEXT := 20000
const MAX_ITEMS := 500
## Literals that error messages suggest for a type.
const EXAMPLES := {
	TYPE_INT: "1",
	TYPE_VECTOR2: "Vector2(1, 2)",
	TYPE_VECTOR2I: "Vector2i(1, 2)",
	TYPE_VECTOR3: "Vector3(1, 2, 3)",
	TYPE_COLOR: "Color(1, 0, 0, 1)",
	TYPE_RECT2: "Rect2(0, 0, 10, 10)",
	TYPE_DICTIONARY: '{1: preload("res://a.tres"), "key": Vector2(1, 2)}',
	TYPE_ARRAY: '[1, preload("res://a.tres")]',
	TYPE_OBJECT: 'preload("res://x.tres")',
}


## Godot writes vertical tabs as \v but only reads \u000b. Leave escaped backslashes intact.
static func parse_message(text: String) -> Variant:
	if text.contains("\\v"):
		var parts: PackedStringArray = text.split("\\\\")
		for i: int in parts.size():
			parts[i] = parts[i].replace("\\v", "\\u000b")
		text = "\\\\".join(parts)
	return JSON.parse_string(text)


## Wire value for any Variant.
static func to_json(value: Variant) -> Variant:
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return value
		TYPE_FLOAT:
			if is_nan(value) or is_inf(value):
				return var_to_str(value)
			return value
		TYPE_STRING_NAME:
			return str(value)
		TYPE_OBJECT:
			return object_text(value)
	return to_text(value)


## Structured wire value for results (godot_exec, godot_game call): arrays and dictionaries as
## JSON arrays and objects, StringNames and keys as strings, everything else as in to_json.
static func to_data(value: Variant, depth: int = 0) -> Variant:
	var t: int = typeof(value)
	if depth > 8 or t == TYPE_PACKED_BYTE_ARRAY:
		return to_json(value)
	if t == TYPE_ARRAY or (t >= TYPE_PACKED_INT32_ARRAY and t < TYPE_MAX):
		var out: Array = []
		for item: Variant in value:
			if out.size() >= MAX_ITEMS:
				out.append("… %d more" % (value.size() - MAX_ITEMS))
				break
			out.append(to_data(item, depth + 1))
		return out
	if t == TYPE_DICTIONARY:
		var out: Dictionary = {}
		for key: Variant in value:
			if out.size() >= MAX_ITEMS:
				out["…"] = "%d more" % (value.size() - MAX_ITEMS)
				break
			var name: String = (
				str(key) if typeof(key) in [TYPE_STRING, TYPE_STRING_NAME] else to_text(key)
			)
			out[name] = to_data(value[key], depth + 1)
		return out
	return to_json(value)


## GDScript literal text for any Variant.
static func to_text(value: Variant) -> String:
	match typeof(value):
		TYPE_OBJECT:
			var text: String = object_text(value)
			return text if text.begins_with("preload(") or text == "null" else JSON.stringify(text)
		TYPE_ARRAY:
			if _contains_object(value):
				var parts: PackedStringArray = []
				for item: Variant in value:
					parts.append(to_text(item))
				return "[" + ", ".join(parts) + "]"
		TYPE_DICTIONARY:
			var dict: Dictionary = value
			if not dict.is_typed():
				var parts: PackedStringArray = []
				for key: Variant in dict:
					parts.append(to_text(key) + ": " + to_text(dict[key]))
				return "{" + ", ".join(parts) + "}"
	var text: String = var_to_str(value)
	if text.length() > MAX_TEXT:
		return text.substr(0, MAX_TEXT) + "…"
	return text


## Short text for an object: preload("res://…") for saved resources, "<Class:path>" for nodes,
## "<Class>" for built-in resources, "null" for freed objects.
static func object_text(obj: Object) -> String:
	if obj == null or not is_instance_valid(obj):
		return "null"
	if obj is Resource:
		var path: String = obj.resource_path
		if not path.is_empty() and not path.contains("::"):
			return "preload(%s)" % JSON.stringify(path)
		return "<%s>" % obj.get_class()
	if obj is Node:
		var node: Node = obj
		var label: String = str(node.get_path()) if node.is_inside_tree() else str(node.name)
		var scene_root: Node = null
		# By name: EditorInterface does not exist in export templates, where this file also runs.
		if (
			Engine.is_editor_hint()
			and node.is_inside_tree()
			and Engine.has_singleton("EditorInterface")
		):
			scene_root = Engine.get_singleton("EditorInterface").call("get_edited_scene_root")
		if scene_root != null and (scene_root == node or scene_root.is_ancestor_of(node)):
			label = "." if node == scene_root else str(scene_root.get_path_to(node))
		return "<%s:%s>" % [node.get_class(), label]
	return "<%s>" % obj.get_class()


## Parses a wire value. Returns {"value": v} or {"_error": message}. `hint_type` is the expected
## Variant type (TYPE_NIL when unknown); `current` is the present value, used for typed arrays.
static func from_json(
	raw: Variant, hint_type: int = TYPE_NIL, current: Variant = null
) -> Dictionary:
	var value: Variant = raw
	if typeof(raw) == TYPE_ARRAY:
		var items: Array = []
		var resources: bool = current is Array and current.get_typed_builtin() == TYPE_OBJECT
		for item: Variant in raw:
			var parsed: Dictionary = from_json(item, TYPE_OBJECT if resources else TYPE_NIL)
			if parsed.has("_error"):
				return parsed
			items.append(parsed.value)
		value = items
	elif typeof(raw) == TYPE_DICTIONARY:
		var dict: Dictionary = {}
		var key_type: int = current.get_typed_key_builtin() if current is Dictionary else TYPE_NIL
		var value_type: int = current.get_typed_value_builtin() if current is Dictionary else TYPE_NIL
		var text_type: bool = value_type in [TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH]
		for key: String in raw:
			var parsed_key: Dictionary = _parse_key(key, key_type)
			if parsed_key.has("_error"):
				return parsed_key
			if dict.has(parsed_key.value):
				return {"_error": "Key %s repeats another key; keep one." % JSON.stringify(key)}
			var hint: int = value_type if text_type and raw[key] is String else TYPE_NIL
			var parsed: Dictionary = from_json(raw[key], hint)
			if parsed.has("_error"):
				return parsed
			dict[parsed_key.value] = parsed.value
		value = dict
	elif typeof(raw) == TYPE_STRING:
		var text: String = raw
		if hint_type in [TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH]:
			value = unwrap_text(text)
		else:
			var parsed: Dictionary = parse_literal(text, current is Dictionary and current.is_typed())
			if parsed.has("_error"):
				if parsed.has("_resource") and hint_type != TYPE_NIL:
					return parsed
				if hint_type == TYPE_NIL:
					value = text
				elif parsed._error.ends_with("Godot types it on assignment."):
					return parsed
				else:
					return {
						"_error":
						(
							"Cannot read %s as %s; write a GDScript literal like %s."
							% [JSON.stringify(text), type_string(hint_type), _example(hint_type)]
						),
					}
			else:
				value = parsed.value
	return convert_to(value, hint_type, current)


## Parses a key of a JSON object, which is always a string, as a key of type `type`. An untyped
## dictionary may hold any text as data, so there only preload("…") and load("…") mean a resource.
static func _parse_key(key: String, type: int) -> Dictionary:
	if type in [TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH]:
		return {"value": key}
	var loaded: Dictionary = _preloaded(key)
	if not loaded.is_empty():
		return loaded
	if type == TYPE_NIL:
		return {"value": key}
	var parsed: Dictionary = from_json(key, type)
	if parsed.has("_error"):
		parsed._error = (
			"Cannot read key %s as %s; write the dictionary as one string like {%s: …}."
			% [JSON.stringify(key), type_string(type), _example(type)]
		)
	return parsed


## Text for a String, StringName or NodePath target: a value that is itself one literal of those
## (&"x", ^"x", "x", StringName("x"), NodePath("x"), String("x")) gives its content; anything
## else is the text as written.
static func unwrap_text(text: String) -> String:
	var s: String = text.strip_edges()
	if s.begins_with('&"') or s.begins_with('^"'):
		s = s.substr(1)
	else:
		for ctor: String in ["StringName(", "NodePath(", "String("]:
			if s.begins_with(ctor) and s.ends_with(")"):
				s = s.substr(ctor.length(), s.length() - ctor.length() - 1).strip_edges()
				break
	if s.length() < 2 or not s.begins_with('"') or not s.ends_with('"'):
		return text
	# One string token only: "a" + "b" stays as written.
	var i: int = 1
	while i < s.length() - 1:
		if s[i] == "\\":
			i += 1
		elif s[i] == '"':
			return text
		i += 1
	var inner: Variant = str_to_var(s)
	return inner if typeof(inner) == TYPE_STRING else text


## Parses GDScript literal text: constructors, constants, arrays, dictionaries, numbers,
## preload("res://…")/load("res://…") and bare res:// or uid:// paths.
static func parse_literal(text: String, typed_dictionary: bool = false) -> Dictionary:
	var stripped: String = text.strip_edges()
	var loaded: Dictionary = _preloaded(stripped)
	if not loaded.is_empty():
		return loaded
	if stripped.begins_with("res://") or stripped.begins_with("uid://"):
		return _load_resource(stripped)
	if stripped == "null":
		return {"value": null}
	if stripped.begins_with('&"') or stripped.begins_with('^"'):
		var v: Variant = str_to_var(stripped)
		if v == null:
			return {"_error": "Cannot parse %s." % stripped}
		return {"value": v}
	var collection: bool = (
		stripped.begins_with("Array[")
		or stripped.begins_with("Dictionary[")
		or stripped.begins_with("Packed")
	)
	if collection:
		# Let _typed_dictionary check each entry before Godot can silently drop them all.
		if not (typed_dictionary and stripped.begins_with("Dictionary[")):
			var v: Variant = str_to_var(stripped)
			if v != null:
				return {"value": v}
		# Array[T]([preload(…)]): the target property types the plain list on assignment.
		var inner: RegExMatch = RegEx.create_from_string(
			"^(?:Array|Dictionary)\\[[^\\]]*\\]\\(([\\s\\S]*)\\)$"
		).search(stripped)
		if inner != null:
			stripped = inner.get_string(1).strip_edges()
	var parsed: Dictionary = _evaluate(stripped)
	if collection and parsed.has("_error") and not parsed.has("_resource"):
		parsed["_error"] = (
			str(parsed._error).trim_suffix(".")
			+ '; for a typed array write a plain list such as [preload("res://a.tres")],'
			+ " Godot types it on assignment."
		)
	return parsed


## Evaluates literal text with Expression, which knows constructors (Packed*Array([…]) too) but
## not preload()/load().
static func _evaluate(stripped: String) -> Dictionary:
	# preload()/load() inside a dictionary or array literal: Expression knows neither, so each
	# resource is loaded here and passed in as an input variable.
	var names: PackedStringArray = PackedStringArray()
	var inputs: Array = []
	var source: String = ""
	var last: int = 0
	for found: RegExMatch in RegEx.create_from_string('\\b(?:pre)?load\\(\\s*"([^"]+)"\\s*\\)').search_all(
		stripped
	):
		var loaded: Dictionary = _load_resource(found.get_string(1))
		if loaded.has("_error"):
			return loaded
		names.append("__mcp_res_%d" % inputs.size())
		inputs.append(loaded.value)
		source += stripped.substr(last, found.get_start() - last) + names[-1]
		last = found.get_end()
	source += stripped.substr(last)
	source = _spell_out_prefixes(source)
	var expr: Expression = Expression.new()
	if expr.parse(source, names) != OK:
		return {"_error": "Cannot parse %s: %s." % [stripped, expr.get_error_text()]}
	var result: Variant = expr.execute(inputs, null, false)
	if expr.has_execute_failed():
		return {"_error": "Cannot evaluate %s: %s." % [stripped, expr.get_error_text()]}
	return {"value": result}


## Converts a parsed value to the expected type where Godot can do so losslessly enough.
static func convert_to(value: Variant, hint_type: int, current: Variant = null) -> Dictionary:
	if hint_type == TYPE_NIL or typeof(value) == hint_type:
		if (
			typeof(value) == TYPE_ARRAY
			and typeof(current) == TYPE_ARRAY
			and current.is_typed()
			and not value.is_typed()
		):
			return typed_array(value, current)
		if (
			typeof(value) == TYPE_DICTIONARY
			and typeof(current) == TYPE_DICTIONARY
			and current.is_typed()
		):
			return _typed_dictionary(value, current)
		return {"value": value}
	if hint_type == TYPE_OBJECT:
		if value == null or typeof(value) == TYPE_OBJECT:
			return {"value": value}
		return {
			"_error": 'Expected a resource like preload("res://x.tres"), got %s.' % to_text(value),
		}
	if hint_type == TYPE_ARRAY and typeof(value) == TYPE_ARRAY:
		return convert_to(value, TYPE_NIL, current)
	var numeric: Array = [TYPE_INT, TYPE_FLOAT, TYPE_BOOL]
	if hint_type in numeric and not typeof(value) in numeric:
		return {"_error": "Expected %s, got %s." % [type_string(hint_type), to_text(value)]}
	var converted: Variant = type_convert(value, hint_type)
	if (
		converted == null
		or (
			typeof(converted) == hint_type
			and _is_empty_default(converted)
			and not _is_empty_default(value)
		)
	):
		return {
			"_error":
			(
				"Cannot convert %s to %s; write a literal like %s."
				% [to_text(value), type_string(hint_type), _example(hint_type)]
			),
		}
	return {"value": converted}


## `items` as an array typed like `like`. Godot turns a mismatch into an empty array (and logs an
## error), so every element is checked first and the first that does not fit is named.
static func typed_array(items: Array, like: Array) -> Dictionary:
	var builtin: int = like.get_typed_builtin()
	var cls: StringName = like.get_typed_class_name()
	var script: Variant = like.get_typed_script()
	for i: int in items.size():
		var item: Variant = items[i]
		if not _fits(item, builtin, cls, script):
			return {
				"_error":
				"Element %d (%s) does not fit Array[%s]."
				% [i, to_text(item), _type_text(builtin, cls, script)],
			}
	return {"value": Array(items, builtin, cls, script)}


static func _fits(item: Variant, builtin: int, cls: StringName, script: Variant) -> bool:
	if builtin == TYPE_OBJECT:
		if item == null:
			return true
		return (
			typeof(item) == TYPE_OBJECT
			and (cls.is_empty() or (item as Object).is_class(cls))
			and (not script is Script or _extends_script(item, script))
		)
	var numeric: Array = [TYPE_INT, TYPE_FLOAT]
	var texts: Array = [TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH]
	return (
		builtin == TYPE_NIL or typeof(item) == builtin
		or (builtin in numeric and typeof(item) in numeric)
		or (builtin in texts and typeof(item) in texts)
	)


static func _typed_dictionary(items: Dictionary, like: Dictionary) -> Dictionary:
	var kt: int = like.get_typed_key_builtin()
	var kc: StringName = like.get_typed_key_class_name()
	var ks: Variant = like.get_typed_key_script()
	var vt: int = like.get_typed_value_builtin()
	var vc: StringName = like.get_typed_value_class_name()
	var vs: Variant = like.get_typed_value_script()
	for key: Variant in items:
		if not _fits(key, kt, kc, ks):
			return {"_error": "Key %s does not fit %s." % [to_text(key), _type_text(kt, kc, ks)]}
		if not _fits(items[key], vt, vc, vs):
			return {
				"_error": "Value %s for key %s does not fit %s."
				% [to_text(items[key]).trim_suffix(".0"), to_text(key), _type_text(vt, vc, vs)],
			}
	var typed: Dictionary = Dictionary(items, kt, kc, ks, vt, vc, vs)
	if typed.size() != items.size():
		return {"_error": "Check dictionary key and value types; conversion would lose entries."}
	return {"value": typed}


## Parses a value for a property of `obj`, using the property's type, enum names and current value.
static func for_property(obj: Object, property: String, raw: Variant) -> Dictionary:
	var info: Dictionary = property_info(obj, property)
	if info.is_empty():
		return from_json(raw)
	var hint_type: int = info.type
	if typeof(raw) != TYPE_STRING or hint_type != TYPE_INT:
		return from_json(raw, hint_type, obj.get(property))
	var flags: bool = (
		info.hint == PROPERTY_HINT_FLAGS or int(info.usage) & PROPERTY_USAGE_CLASS_IS_BITFIELD
	)
	var constant: Variant = Enums.constant_value(obj, info, raw, flags)
	if constant != null:
		return {"value": constant}
	var named: Variant = null
	if info.hint in [PROPERTY_HINT_ENUM, PROPERTY_HINT_FLAGS]:
		named = Enums.enum_value(info.hint_string, raw, flags)
	if named != null:
		return {"value": named}
	var parsed: Dictionary = from_json(raw, hint_type)
	var names: PackedStringArray = Enums.enum_names(info)
	if parsed.has("_error") and not names.is_empty():
		var kind: String = "" if not Enums.enum_class(info).is_empty() else " (or their constant names)"
		return {
			"_error":
			(
				"%s is not a value of %s; use one of %s%s, or a number."
				% [JSON.stringify(raw), property, ", ".join(names), kind]
			),
		}
	return parsed


static func property_info(obj: Object, property: String) -> Dictionary:
	for info: Dictionary in obj.get_property_list():
		if info.name == property:
			return info
	return {}


static func _contains_object(arr: Array) -> bool:
	return arr.any(
		func(item: Variant) -> bool:
			return typeof(item) in [TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY]
	)


## Expression knows neither &"…" nor ^"…": they become StringName("…") and NodePath("…").
static func _spell_out_prefixes(source: String) -> String:
	var out: String = ""
	var i: int = 0
	var in_string: bool = false
	var closes: String = ""
	while i < source.length():
		var c: String = source[i]
		if in_string:
			out += c
			if c == "\\" and i + 1 < source.length():
				out += source[i + 1]
				i += 1
			elif c == '"':
				in_string = false
				out += closes
				closes = ""
		elif c in ["&", "^"] and i + 1 < source.length() and source[i + 1] == '"':
			out += ("StringName(" if c == "&" else "NodePath(") + '"'
			closes = ")"
			in_string = true
			i += 1
		else:
			out += c
			in_string = c == '"'
		i += 1
	return out


## The resource of text that is one preload("…") or load("…"), or {} for any other text.
static func _preloaded(text: String) -> Dictionary:
	var load_re: RegEx = RegEx.create_from_string('^(?:pre)?load\\(\\s*"([^"]+)"\\s*\\)$')
	var m: RegExMatch = load_re.search(text)
	return {} if m == null else _load_resource(m.get_string(1))


static func _load_resource(path: String) -> Dictionary:
	if not ResourceLoader.exists(path):
		return {"_error": "Resource %s does not exist." % path, "_resource": path}
	var res: Resource = load(path)
	if res == null:
		return {"_error": "Resource %s failed to load." % path, "_resource": path}
	return {"value": res}


static func _extends_script(obj: Object, script: Script) -> bool:
	var s: Variant = obj.get_script()
	while s is Script:
		if s == script:
			return true
		s = (s as Script).get_base_script()
	return false


static func _type_text(builtin: int, cls: StringName, script: Variant) -> String:
	if builtin != TYPE_OBJECT:
		return type_string(builtin)
	var name: StringName = (script as Script).get_global_name() if script is Script else &""
	return cls if name.is_empty() else name


static func _is_empty_default(v: Variant) -> bool:
	return v == type_convert(null, typeof(v))


static func _example(hint_type: int) -> String:
	return EXAMPLES.get(hint_type, type_string(hint_type) + "(…)")

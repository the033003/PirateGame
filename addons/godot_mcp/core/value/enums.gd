@tool
extends RefCounted
## Enum and flag parsing for property values.


## Value of a class constant: bare (GROW_DIRECTION_BEGIN) or qualified
## (Control.GROW_DIRECTION_BEGIN), from the property's enum when it names one, else from the
## object's class and its parents.
## Flags accept "A|B". null when a name is unknown.
static func constant_value(obj: Object, info: Dictionary, text: String, flags: bool) -> Variant:
	var enum_type: Array = enum_class(info)
	var total: int = 0
	for part: String in text.split("|") if flags else PackedStringArray([text]):
		var name: String = part.strip_edges()
		var cls: String = ""
		if name.contains("."):
			cls = name.get_slice(".", 0)
			name = name.get_slice(".", name.get_slice_count(".") - 1)
		if name.is_empty() or not name.is_valid_ascii_identifier():
			return null
		var value: Variant = null
		if not enum_type.is_empty():
			if (
				name in ClassDB.class_get_enum_constants(enum_type[0], enum_type[1])
				and (cls.is_empty() or cls == enum_type[0] or cls == enum_type[1])
			):
				value = ClassDB.class_get_integer_constant(enum_type[0], name)
		else:
			var anywhere: bool = (
				cls.is_empty()
				and int(info.get("hint", 0)) in [PROPERTY_HINT_ENUM, PROPERTY_HINT_FLAGS]
			)
			value = _class_constant(
				cls if not cls.is_empty() else obj.get_class(), name, _hint_values(info), anywhere
			)
		if value == null:
			return null
		if not flags:
			return value
		total |= int(value)
	return total


## [class, enum] of a property typed as a class enum ("Control.GrowDirection"), else [].
static func enum_class(info: Dictionary) -> Array:
	var usage: int = int(info.get("usage", 0))
	var name: String = str(info.get("class_name", ""))
	if (
		not usage & (PROPERTY_USAGE_CLASS_IS_ENUM | PROPERTY_USAGE_CLASS_IS_BITFIELD)
		or name.get_slice_count(".") != 2
	):
		return []
	var parts: PackedStringArray = name.split(".")
	if not ClassDB.class_exists(parts[0]) or not ClassDB.class_has_enum(parts[0], parts[1]):
		return []
	return [parts[0], parts[1]]


## Names an enum property accepts, for error messages.
static func enum_names(info: Dictionary) -> PackedStringArray:
	var enum_type: Array = enum_class(info)
	if not enum_type.is_empty():
		return ClassDB.class_get_enum_constants(enum_type[0], enum_type[1])
	var out: PackedStringArray = PackedStringArray()
	if info.hint in [PROPERTY_HINT_ENUM, PROPERTY_HINT_FLAGS]:
		for item: String in str(info.hint_string).split(","):
			out.append(item.get_slice(":", 0).strip_edges())
	return out


## Value of a name in an enum hint string like "Left,Center:1,Right"; flags accept "A|B".
## Matches labels case-insensitively, also as the tail of a constant name (PRESET_FULL_RECT).
static func enum_value(hint_string: String, name: String, flags: bool) -> Variant:
	var values: Dictionary = {}
	var index: int = 0
	var next: int = 0
	for item: String in hint_string.split(","):
		var parts: PackedStringArray = item.split(":")
		var label: String = parts[0].strip_edges().to_lower()
		var val: int = 0
		if parts.size() > 1:
			val = int(parts[1])
		elif flags:
			val = 1 << index
		else:
			val = next
		next = val + 1
		index += 1
		values[label] = val
		values[label.replace(" ", "_")] = val
	var total: int = 0
	for want: String in name.split("|") if flags else PackedStringArray([name]):
		var key: String = want.strip_edges().to_lower()
		var found: Variant = values.get(key)
		if found == null:
			for label: String in values:
				if key.ends_with("_" + label):
					found = values[label]
					break
		if found == null:
			return null
		if not flags:
			return found
		total |= int(found)
	return total


## Integer constant `name` of `owner` (or a parent). Some enum properties do not say which class
## their enum is in (Label.text_overrun_behavior uses TextServer's), so with `anywhere` every class
## is tried, keeping a value the property's hint lists (`allowed`; empty: any).
static func _class_constant(owner: String, name: String, allowed: Array, anywhere: bool) -> Variant:
	if ClassDB.class_exists(owner) and ClassDB.class_has_integer_constant(owner, name):
		return ClassDB.class_get_integer_constant(owner, name)
	if not anywhere:
		return null
	for cls: String in ClassDB.get_class_list():
		if ClassDB.class_has_integer_constant(cls, name):
			var value: int = ClassDB.class_get_integer_constant(cls, name)
			if allowed.is_empty() or allowed.has(value):
				return value
	return null


## Values an enum hint string ("Left,Center:1,Right") allows; [] for other properties.
static func _hint_values(info: Dictionary) -> Array:
	var out: Array = []
	if int(info.get("hint", 0)) != PROPERTY_HINT_ENUM:
		return out
	var next: int = 0
	for item: String in str(info.hint_string).split(","):
		next = int(item.get_slice(":", 1)) if item.contains(":") else next
		out.append(next)
		next += 1
	return out

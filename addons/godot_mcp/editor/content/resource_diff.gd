@tool
extends RefCounted
## Compare stored Variants before any formatting. A summary or a truncated literal cannot
## establish that it is safe to acknowledge the file on disk.

var changes: Dictionary = {}
# A binary file keeps the order of dictionary entries. A text file has them sorted by key, so there a
# new order alone is nothing a save would keep.
var _ordered: bool = false
# Shared subresources must stay shared in both directions. Also stops cycles.
var _left: Dictionary = {}
var _right: Dictionary = {}


## To compare a resource with its file at `path`.
static func for_file(path: String) -> RefCounted:
	var diff: RefCounted = new()
	diff._ordered = path.get_extension().to_lower() == "res"
	return diff


func matches(a: Resource, b: Resource, prefix: String = "", depth: int = 0) -> bool:
	if a == null or b == null:
		return false
	if _left.has(a) or _right.has(b):
		return _left.get(a) == b and _right.get(b) == a
	_left[a] = b
	_right[b] = a
	var same: bool = a.get_class() == b.get_class()
	var first: Dictionary = _stored(a)
	var second: Dictionary = _stored(b)
	var names: Array = first.keys()
	for name: String in second:
		if not first.has(name):
			names.append(name)
	for name: String in names:
		var path: String = prefix + name
		var va: Variant = first.get(name)
		var vb: Variant = second.get(name)
		var before: int = changes.size()
		if first.has(name) and second.has(name) and _equal(va, vb, path, depth + 1):
			continue
		same = false
		if changes.size() == before:
			changes[path] = [va, vb]
	return same


func _stored(res: Resource) -> Dictionary:
	var values: Dictionary = {"script": res.get_script()}
	for info: Dictionary in res.get_property_list():
		if int(info.usage) & PROPERTY_USAGE_STORAGE:
			values[str(info.name)] = res.get(info.name)
	return values


func _equal(a: Variant, b: Variant, path: String, depth: int) -> bool:
	# Never count an incomplete traversal as a match.
	if depth > 128 or typeof(a) != typeof(b):
		return false
	if a is Resource and b is Resource:
		if not builtin(a) or not builtin(b):
			return a.resource_path == b.resource_path
		return matches(a, b, path + "/", depth)
	if a is Array:
		if a.size() != b.size() or not a.is_same_typed(b):
			return false
		for i: int in a.size():
			if not _equal(a[i], b[i], path + "/" + str(i), depth + 1):
				return false
		return true
	if a is Dictionary:
		if a.size() != b.size() or not a.is_same_typed(b):
			return false
		if _ordered:
			return _equal(a.keys(), b.keys(), path, depth) and _equal(a.values(), b.values(), path, depth)
		# Dictionary lookup treats String and StringName as the same key.
		var keys: Dictionary = {}
		for key: Variant in b:
			keys[key] = key
		for key: Variant in a:
			if not keys.has(key) or not _equal(key, keys[key], path, depth + 1):
				return false
			if not _equal(a[key], b[key], path + "/" + str(key), depth + 1):
				return false
		return true
	return a == b


static func builtin(v: Variant) -> bool:
	return v is Resource and (v.resource_path.is_empty() or v.resource_path.contains("::"))

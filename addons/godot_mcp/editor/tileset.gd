@tool
extends RefCounted
## TileSet content: atlas sources, tiles, physics/navigation/terrain/custom-data layers and
## per-tile data. Every edit is one undo step.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")

const TERRAIN_MODES := ["match_corners_and_sides", "match_corners", "match_sides"]
const LAYER_KINDS := ["physics", "navigation", "terrain_set", "terrain", "custom_data"]

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"tilemap.tileset": tileset,
		"tilemap.add_source": add_source,
		"tilemap.add_tiles": add_tiles,
		"tilemap.add_layer": add_layer,
		"tilemap.tile": tile,
	}


func tileset(p: Dictionary) -> Variant:
	var t: Variant = _tileset(p)
	if ctx.is_err(t):
		return t
	var ts: TileSet = t.res
	if p.has("source"):
		var src: Variant = _source(ts, p)
		if ctx.is_err(src):
			return src
		if p.has("tile"):
			var data: Variant = _tile_data(src, p)
			if ctx.is_err(data):
				return data
			return {"tile": ctx.out(ctx.vec2i(p.tile)), "data": _data_props(data)}
		var tiles: Array = []
		for i: int in src.get_tiles_count():
			var c: Vector2i = src.get_tile_id(i)
			tiles.append([c.x, c.y])
		return _with_atlas({"source": int(p.source), "tiles": tiles}, src)
	var sources: Dictionary = {}
	for i: int in ts.get_source_count():
		var id: int = ts.get_source_id(i)
		var src: TileSetSource = ts.get_source(id)
		var entry: Dictionary = {
			"type": src.get_class().trim_prefix("TileSet"), "tiles": src.get_tiles_count(),
		}
		sources[str(id)] = _with_atlas(entry, src)
	var terrain_sets: Array = []
	for s: int in ts.get_terrain_sets_count():
		var terrains: Array = []
		for i: int in ts.get_terrains_count(s):
			terrains.append(
				{"name": ts.get_terrain_name(s, i), "color": ctx.out(ts.get_terrain_color(s, i))}
			)
		terrain_sets.append(
			{"mode": TERRAIN_MODES[ts.get_terrain_set_mode(s)], "terrains": terrains}
		)
	var custom: Array = []
	for i: int in ts.get_custom_data_layers_count():
		custom.append(
			{
				"name": ts.get_custom_data_layer_name(i),
				"type": type_string(ts.get_custom_data_layer_type(i)),
			}
		)
	return {
		"tile_size": ctx.out(ts.tile_size),
		"sources": sources,
		"physics_layers": ts.get_physics_layers_count(),
		"navigation_layers": ts.get_navigation_layers_count(),
		"terrain_sets": terrain_sets,
		"custom_data": custom,
		"patterns": ts.get_patterns_count(),
	}


## Adds an atlas source for `texture` with tiles in every grid cell that has visible pixels.
func add_source(p: Dictionary) -> Variant:
	var t: Variant = _tileset(p)
	if ctx.is_err(t):
		return t
	var ts: TileSet = t.res
	var parsed: Dictionary = ctx.parse(str(p.get("texture", "")), TYPE_OBJECT)
	if ctx.is_err(parsed):
		return parsed
	if not parsed.value is Texture2D:
		return ctx.err("Pass texture: a res:// image for the atlas.")
	var tex: Texture2D = parsed.value
	var size: Vector2i = ts.tile_size
	if p.has("size"):
		var s: Variant = ctx.vec2i(p.size)
		if ctx.is_err(s):
			return s
		size = s
	var src: TileSetAtlasSource = TileSetAtlasSource.new()
	src.texture = tex
	src.texture_region_size = size
	var image: Image = tex.get_image()
	if image.is_compressed():
		image.decompress()
	var grid: Vector2i = Vector2i(tex.get_size()) / size
	for y: int in grid.y:
		for x: int in grid.x:
			if not image.get_region(Rect2i(Vector2i(x, y) * size, size)).is_invisible():
				src.create_tile(Vector2i(x, y))
	var id: int = int(p.get("source", ts.get_next_source_id()))
	if ts.has_source(id):
		return ctx.err("Source %d already exists; omit source to use the next free id." % id)
	var ur: EditorUndoRedoManager = ctx.begin("add atlas source %s" % tex.resource_path.get_file(), _context(p, ts))
	ur.add_do_method(ts, "add_source", src, id)
	ur.add_undo_method(ts, "remove_source", id)
	ur.add_do_reference(src)
	ctx.commit(ctx.file_of(ts))
	return {"source": id, "tiles": src.get_tiles_count(), "saved": false}


## Creates tiles at atlas coords `cells` (optional size in cells) in an atlas source.
func add_tiles(p: Dictionary) -> Variant:
	var t: Variant = _tileset(p)
	if ctx.is_err(t):
		return t
	var src: Variant = _source(t.res, p)
	if ctx.is_err(src):
		return src
	var cells: Variant = _cells(p.get("cells", []))
	if ctx.is_err(cells):
		return cells
	var size: Vector2i = Vector2i.ONE
	if p.has("size"):
		var s: Variant = ctx.vec2i(p.size)
		if ctx.is_err(s):
			return s
		size = s
	for c: Vector2i in cells:
		if src.has_tile(c) or not src.has_room_for_tile(c, size, 1, Vector2i.ZERO, 1):
			return ctx.err(
				(
					"No room for a %s tile at %s; it exists, overlaps or is outside the texture."
					% [size, c]
				)
			)
	var ur: EditorUndoRedoManager = ctx.begin("add %d tiles" % cells.size(), _context(p, t.res))
	ur.add_do_method(self, "_tiles", src, cells, size, true)
	ur.add_undo_method(self, "_tiles", src, cells, size, false)
	ctx.commit(ctx.file_of(t.res))
	return {"added": cells.size(), "saved": false}


## Adds a physics, navigation, custom data or terrain layer, or a terrain to set `terrain_set`.
func add_layer(p: Dictionary) -> Variant:
	var t: Variant = _tileset(p)
	if ctx.is_err(t):
		return t
	var ts: TileSet = t.res
	var kind: int = Common.enum_value(LAYER_KINDS, p.get("kind", ""))
	if kind < 0:
		return ctx.err("kind must be one of %s." % ", ".join(LAYER_KINDS))
	var name: String = str(p.get("name", ""))
	var index: int = 0
	var setup: Dictionary = {}
	match LAYER_KINDS[kind]:
		"physics":
			index = ts.get_physics_layers_count()
		"navigation":
			index = ts.get_navigation_layers_count()
		"custom_data":
			index = ts.get_custom_data_layers_count()
			var type_name: String = str(p.get("value", "Variant"))
			var type: int = TYPE_NIL
			for i: int in TYPE_MAX:
				if type_string(i) == type_name:
					type = i
			setup = {"name": name, "type": type}
		"terrain_set":
			index = ts.get_terrain_sets_count()
			var mode: int = Common.enum_value(TERRAIN_MODES, p.get("value", "match_corners_and_sides"))
			if mode < 0:
				return ctx.err("A terrain_set value is one of %s." % ", ".join(TERRAIN_MODES))
			setup = {"mode": mode}
		"terrain":
			var set_i: int = int(p.get("terrain_set", 0))
			if set_i < 0 or set_i >= ts.get_terrain_sets_count():
				return ctx.err(
					"Terrain set %d does not exist; add one with kind terrain_set first." % set_i
				)
			index = ts.get_terrains_count(set_i)
			var color: Dictionary = ctx.parse(p.get("color", "Color(1, 0, 0, 1)"), TYPE_COLOR)
			if ctx.is_err(color):
				return color
			setup = {
				"set": set_i,
				"name": name if not name.is_empty() else "Terrain %d" % index,
				"color": color.value,
			}
	var ur: EditorUndoRedoManager = ctx.begin("add %s layer" % LAYER_KINDS[kind], _context(p, ts))
	ur.add_do_method(self, "_layer_op", ts, LAYER_KINDS[kind], index, setup, true)
	ur.add_undo_method(self, "_layer_op", ts, LAYER_KINDS[kind], index, setup, false)
	ctx.commit(ctx.file_of(ts))
	return {"added": LAYER_KINDS[kind], "index": index, "saved": false}


## Sets TileData properties of one tile ("terrain_set", "terrain",
## "terrains_peering_bit/right_side", "custom_data_0", "physics_layer_0/polygon_0/points", …).
## Shortcuts: "physics_layer_N/polygon" (points: one collision polygon) and
## "navigation_layer_N/polygon" (points: a NavigationPolygon).
func tile(p: Dictionary) -> Variant:
	var t: Variant = _tileset(p)
	if ctx.is_err(t):
		return t
	var src: Variant = _source(t.res, p)
	if ctx.is_err(src):
		return src
	var data: Variant = _tile_data(src, p)
	if ctx.is_err(data):
		return data
	var made: Variant = _tile_pairs(t.res, p.get("values", {}))
	if ctx.is_err(made):
		return made
	var pairs: Array = made
	# Some properties appear only after others are set (peering bits need terrain_set, polygon
	# points need polygons_count), so validate by applying in order, then revert.
	var parsed: Array = []
	var before: Array = []
	var failure: Variant = null
	for pair: Array in pairs:
		var exists: bool = Common.has_property(data, pair[0])
		if not exists and not pair[2]:
			failure = (ctx.err(
				(
					(
						'Tile data has no "%s"%s; set terrain_set first or add the'
						+ " physics/navigation/terrain/custom layer."
					)
					% [pair[0], Common.did_you_mean(data, pair[0])]
				)
			))
			break
		var v: Variant = pair[1]
		if not pair[2]:
			var r: Dictionary = ctx.parse_for(data, pair[0], v)
			if ctx.is_err(r):
				failure = r
				break
			v = r.value
		parsed.append([pair[0], v])
		if exists:
			before.push_front([pair[0], data.get(pair[0])])
		data.set(pair[0], v)
	_set_props(data, before)
	if failure != null:
		return failure
	var ur: EditorUndoRedoManager = ctx.begin("tile data %s" % p.get("tile", ""), _context(p, t.res))
	ur.add_do_method(self, "_set_props", data, parsed)
	ur.add_undo_method(self, "_set_props", data, before)
	ctx.commit(ctx.file_of(t.res))
	var changed: Array = parsed.map(
		func(pair: Array) -> String: return "%s:%s" % [p.get("tile", ""), pair[0]]
	)
	return {"changed": changed, "saved": false}


## `out` plus the texture and region size of an atlas source.
func _with_atlas(out: Dictionary, src: TileSetSource) -> Dictionary:
	if src is TileSetAtlasSource:
		out.texture = ctx.out((src as TileSetAtlasSource).texture)
		out.region_size = ctx.out((src as TileSetAtlasSource).texture_region_size)
	return out


func _tiles(src: TileSetAtlasSource, cells: Array, size: Vector2i, create: bool) -> void:
	for c: Vector2i in cells:
		if create:
			src.create_tile(c, size)
		else:
			src.remove_tile(c)


func _layer_op(ts: TileSet, kind: String, index: int, setup: Dictionary, add: bool) -> void:
	match kind:
		"physics":
			if add:
				ts.add_physics_layer(index)
			else:
				ts.remove_physics_layer(index)
		"navigation":
			if add:
				ts.add_navigation_layer(index)
			else:
				ts.remove_navigation_layer(index)
		"custom_data":
			if add:
				ts.add_custom_data_layer(index)
				ts.set_custom_data_layer_name(index, setup.name)
				ts.set_custom_data_layer_type(index, setup.type)
			else:
				ts.remove_custom_data_layer(index)
		"terrain_set":
			if add:
				ts.add_terrain_set(index)
				ts.set_terrain_set_mode(index, setup.mode)
			else:
				ts.remove_terrain_set(index)
		"terrain":
			if add:
				ts.add_terrain(setup.set, index)
				ts.set_terrain_name(setup.set, index, setup.name)
				ts.set_terrain_color(setup.set, index, setup.color)
			else:
				ts.remove_terrain(setup.set, index)


## [property, value, prebuilt] for each of `values`, with the polygon shortcuts expanded into
## prebuilt TileData values, or an error.
func _tile_pairs(ts: TileSet, values: Dictionary) -> Variant:
	var pairs: Array = []
	for key: String in values:
		var prop: String = str(key)
		var m: RegExMatch = RegEx.create_from_string("^(physics|navigation)_layer_(\\d+)/polygon$").search(
			prop
		)
		if m != null:
			var pts: Dictionary = ctx.parse(values[key], TYPE_PACKED_VECTOR2_ARRAY)
			if ctx.is_err(pts):
				return pts
			var layer: String = m.get_string(2)
			var count: int = (
				ts.get_physics_layers_count()
				if m.get_string(1) == "physics"
				else ts.get_navigation_layers_count()
			)
			if int(layer) >= count:
				return ctx.err(
					(
						'The TileSet has %d %s layers; add one with action "add_layer".'
						% [count, m.get_string(1)]
					)
				)
			if m.get_string(1) == "physics":
				pairs.append(["physics_layer_%s/polygons_count" % layer, 1, true])
				pairs.append(["physics_layer_%s/polygon_0/points" % layer, pts.value, true])
			else:
				var nav: NavigationPolygon = NavigationPolygon.new()
				nav.vertices = pts.value
				nav.add_polygon(PackedInt32Array(range(pts.value.size())))
				pairs.append(["navigation_layer_%s/polygon" % layer, nav, true])
			continue
		pairs.append([prop, values[key], false])
	return pairs


func _set_props(obj: Object, pairs: Array) -> void:
	for pair: Array in pairs:
		obj.set(pair[0], pair[1])


func _data_props(data: TileData) -> Dictionary:
	var out: Dictionary = {}
	for name: String in Common.props(ctx, data):
		var value: Variant = data.get(name)
		if name.contains("/") and (value == null or value == type_convert(null, typeof(value))):
			continue
		out[name] = ctx.out(value) if not value is Resource else Common.summary(value)
	return out


func _tileset(p: Dictionary) -> Variant:
	var q: Dictionary = p.duplicate()
	if not q.has("path") and q.has("node") and not q.has("property"):
		q.property = "tile_set"
	var t: Variant = Common.target(ctx, q)
	if ctx.is_err(t):
		return t
	if not t.res is TileSet:
		return ctx.err("%s is a %s, not a TileSet." % [t.label, t.res.get_class()])
	return t


func _source(ts: TileSet, p: Dictionary) -> Variant:
	var id: int = int(p.get("source", 0))
	if not ts.has_source(id):
		return ctx.err('TileSet has no source %d; see action "tileset".' % id)
	var src: TileSetSource = ts.get_source(id)
	if not src is TileSetAtlasSource:
		return ctx.err(
			"Source %d is a scenes collection; tiles and tile data need an atlas source." % id
		)
	return src


func _tile_data(src: TileSetAtlasSource, p: Dictionary) -> Variant:
	var coords: Variant = ctx.vec2i(p.get("tile"))
	if ctx.is_err(coords):
		return ctx.err('Pass tile: the atlas coords, like "Vector2i(0, 0)".')
	var alt: int = int(p.get("alt", 0))
	if not src.has_tile(coords) or not src.has_alternative_tile(coords, alt):
		return ctx.err(
			'The source has no tile %s (alt %d); add it with action "add_tiles".' % [coords, alt]
		)
	return src.get_tile_data(coords, alt)


func _context(p: Dictionary, res: Resource) -> Object:
	if p.has("node") and not p.has("path"):
		return EditorInterface.get_edited_scene_root()
	return res


func _cells(raw: Variant) -> Variant:
	if typeof(raw) != TYPE_ARRAY or raw.is_empty():
		return ctx.err('Pass cells: a list like ["Vector2i(0, 0)", [1, 0]].')
	var out: Array = []
	for item: Variant in raw:
		var v: Variant = ctx.vec2i(item)
		if ctx.is_err(v):
			return v
		out.append(v)
	return out

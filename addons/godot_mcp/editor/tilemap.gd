@tool
extends RefCounted
## TileMapLayer cells: get/set/erase/fill, patterns and terrain painting
## (TileSet edits: tileset.gd).

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"tilemap.get": get_cells,
		"tilemap.set": set_cells,
		"tilemap.erase": erase,
		"tilemap.fill": fill,
		"tilemap.pattern": pattern,
		"tilemap.terrain": terrain,
	}


func get_cells(p: Dictionary) -> Variant:
	var layer: Variant = _layer(p)
	if ctx.is_err(layer):
		return layer
	var area: Variant = _rect(p) if p.has("rect") else null
	if ctx.is_err(area):
		return area
	var cells: Array = []
	for c: Vector2i in layer.get_used_cells():
		if area == null or area.has_point(c):
			cells.append(c)
	cells.sort_custom(
		func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or a.y == b.y and a.x < b.x
	)
	var offset: int = int(p.get("offset", 0))
	var limit: int = int(p.get("limit", 500))
	var out: Array = []
	for c: Vector2i in cells.slice(offset, offset + limit):
		var ac: Vector2i = layer.get_cell_atlas_coords(c)
		out.append(
			[c.x, c.y, layer.get_cell_source_id(c), ac.x, ac.y, layer.get_cell_alternative_tile(c)]
		)
	return {"total": cells.size(), "cells": out, "format": "[x, y, source, atlas_x, atlas_y, alt]"}


func set_cells(p: Dictionary) -> Variant:
	var layer: Variant = _layer(p)
	if ctx.is_err(layer):
		return layer
	var raw: Array = p.get("cells", [])
	if raw.any(func(c: Variant) -> bool: return c is Array and c.size() > 2):
		return _set_rows(layer, raw)
	var cells: Variant = _cells(raw)
	if ctx.is_err(cells):
		return cells
	var t: Variant = _tile_ref(layer, p)
	if ctx.is_err(t):
		return t
	return _edit_cells(
		layer,
		"set %d cells" % cells.size(),
		func() -> void:
			for c: Vector2i in cells:
				layer.set_cell(c, t.source, t.tile, t.alt)
	)


## The same rows get_cells returns. Validate them all before touching the layer.
func _set_rows(layer: TileMapLayer, rows: Array) -> Variant:
	var tiles: Dictionary = {}
	for row: Variant in rows:
		if not row is Array or row.size() != 6 or not row.all(_integer):
			return ctx.err("Pass [x, y, source, atlas_x, atlas_y, alt] integers for every cell.")
		var key: Vector4i = Vector4i(row[2], row[3], row[4], row[5])
		if not tiles.has(key):
			var tile: Dictionary = {"source": key.x, "tile": [key.y, key.z], "alt": key.w}
			var ref: Variant = _tile_ref(layer, tile)
			if ctx.is_err(ref):
				return ref
			tiles[key] = true
	return _edit_cells(
		layer,
		"set %d cells" % rows.size(),
		func() -> void:
			for row: Array in rows:
				var at: Vector2i = Vector2i(row[0], row[1])
				layer.set_cell(at, int(row[2]), Vector2i(row[3], row[4]), int(row[5]))
	)


func _integer(value: Variant) -> bool:
	return value is int or (value is float and value == floorf(value))


func erase(p: Dictionary) -> Variant:
	var layer: Variant = _layer(p)
	if ctx.is_err(layer):
		return layer
	var cells: Array = []
	if p.has("rect"):
		var area: Variant = _rect(p)
		if ctx.is_err(area):
			return area
		for c: Vector2i in layer.get_used_cells():
			if area.has_point(c):
				cells.append(c)
	else:
		var parsed: Variant = _cells(p.get("cells", []))
		if ctx.is_err(parsed):
			return parsed
		cells = parsed
	return _edit_cells(
		layer,
		"erase %d cells" % cells.size(),
		func() -> void:
			for c: Vector2i in cells:
				layer.erase_cell(c)
	)


func fill(p: Dictionary) -> Variant:
	var layer: Variant = _layer(p)
	if ctx.is_err(layer):
		return layer
	var area: Variant = _rect(p)
	if ctx.is_err(area):
		return area
	if area.get_area() > 250000:
		return ctx.err("Fill at most 250000 cells per call; split the rect.")
	var t: Variant = _tile_ref(layer, p)
	if ctx.is_err(t):
		return t
	return _edit_cells(
		layer,
		"fill %s" % area,
		func() -> void:
			for y: int in range(area.position.y, area.end.y):
				for x: int in range(area.position.x, area.end.x):
					layer.set_cell(Vector2i(x, y), t.source, t.tile, t.alt)
	)


## Paints a pattern at `coords`: cells copied from `rect` of this layer, or TileSet pattern `index`.
func pattern(p: Dictionary) -> Variant:
	var layer: Variant = _layer(p)
	if ctx.is_err(layer):
		return layer
	var at: Variant = ctx.vec2i(p.get("coords"))
	if ctx.is_err(at):
		return ctx.err('Pass coords: where the pattern\'s top-left goes, like "Vector2i(4, 0)".')
	var pat: TileMapPattern = null
	if p.has("index"):
		var ts: TileSet = layer.tile_set
		if int(p.index) < 0 or int(p.index) >= ts.get_patterns_count():
			return ctx.err(
				(
					"The TileSet has %d patterns; pass index 0..%d or rect."
					% [ts.get_patterns_count(), ts.get_patterns_count() - 1]
				)
			)
		pat = ts.get_pattern(int(p.index))
	else:
		var area: Variant = _rect(p)
		if ctx.is_err(area):
			return area
		var coords: Array[Vector2i] = []
		for y: int in range(area.position.y, area.end.y):
			for x: int in range(area.position.x, area.end.x):
				coords.append(Vector2i(x, y))
		pat = layer.get_pattern(coords)
	if pat.is_empty():
		return ctx.err("The pattern is empty; copy a rect that has cells.")
	return _edit_cells(
		layer, "paint pattern at %s" % at, func() -> void: layer.set_pattern(at, pat)
	)


func terrain(p: Dictionary) -> Variant:
	var layer: Variant = _layer(p)
	if ctx.is_err(layer):
		return layer
	var cells: Variant = _cells(p.get("cells", []))
	if ctx.is_err(cells):
		return cells
	var ts: TileSet = layer.tile_set
	var set_i: int = int(p.get("terrain_set", 0))
	var ter: int = int(p.get("terrain", 0))
	if (
		set_i < 0
		or set_i >= ts.get_terrain_sets_count()
		or ter < 0
		or ter >= ts.get_terrains_count(set_i)
	):
		return ctx.err(
			(
				(
					'Terrain %d in set %d does not exist; add it with action "add_layer"'
					+ " (kind terrain_set/terrain)."
				)
				% [ter, set_i]
			)
		)
	var typed: Array[Vector2i] = []
	typed.assign(cells)
	return _edit_cells(
		layer,
		"paint terrain %d" % ter,
		func() -> void: layer.set_cells_terrain_connect(typed, set_i, ter)
	)


## Applies `change` to the layer as one undo step (its tile_map_data before/after).
func _edit_cells(layer: TileMapLayer, what: String, change: Callable) -> Variant:
	var before: PackedByteArray = layer.tile_map_data
	change.call()
	var after: PackedByteArray = layer.tile_map_data
	layer.tile_map_data = before
	var ur: EditorUndoRedoManager = ctx.begin("%s on %s" % [what, layer.name], layer)
	ur.add_do_property(layer, "tile_map_data", after)
	ur.add_undo_property(layer, "tile_map_data", before)
	ctx.commit(ctx.current_scene_path())
	var root: Node = EditorInterface.get_edited_scene_root()
	return {
		"changed": ["%s:cells" % ctx.rel(root, layer)],
		"cells": layer.get_used_cells().size(),
		"saved": false,
	}


func _layer(p: Dictionary) -> Variant:
	var n: Variant = ctx.target_node(p)
	if ctx.is_err(n):
		return n
	if not n is TileMapLayer:
		var message: String = (
			"%s is a %s; cells are edited on TileMapLayer nodes (convert old TileMap nodes in the editor)."
			% [p.get("node", ""), n.get_class()]
		)
		return ctx.err(message)
	if n.tile_set == null:
		return ctx.err("%s has no TileSet; set tile_set first." % p.node)
	return n


## {source, tile, alt} checked against the layer's TileSet.
func _tile_ref(layer: TileMapLayer, p: Dictionary) -> Variant:
	var source: int = int(p.get("source", 0))
	var coords: Variant = ctx.vec2i(p.get("tile", "Vector2i(0, 0)"))
	if ctx.is_err(coords):
		return coords
	var alt: int = int(p.get("alt", 0))
	var ts: TileSet = layer.tile_set
	if not ts.has_source(source):
		return ctx.err('TileSet has no source %d; see action "tileset".' % source)
	var src: TileSetSource = ts.get_source(source)
	if not src.has_tile(coords) or not src.has_alternative_tile(coords, alt):
		return ctx.err(
			(
				'Source %d has no tile %s (alt %d); see action "tileset" with source.'
				% [source, coords, alt]
			)
		)
	return {"source": source, "tile": coords, "alt": alt}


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


func _rect(p: Dictionary) -> Variant:
	var parsed: Dictionary = ctx.parse(p.get("rect", ""), TYPE_RECT2I)
	if ctx.is_err(parsed):
		return ctx.err('Pass rect: like "Rect2i(0, 0, 8, 4)" (x, y, width, height in cells).')
	return parsed.value

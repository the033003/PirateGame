@tool
extends RefCounted
## SpriteFrames from images, sprite-sheet grids or atlas regions, and AtlasTexture batches.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"sprites.read": read,
		"sprites.frames": frames,
		"sprites.atlas": atlas,
	}


func read(p: Dictionary) -> Variant:
	var t: Variant = Common.target(ctx, p)
	if ctx.is_err(t):
		return t
	if not t.res is SpriteFrames:
		return ctx.err("%s is a %s, not SpriteFrames." % [t.label, t.res.get_class()])
	var sf: SpriteFrames = t.res
	var out: Dictionary = {}
	for name: String in sf.get_animation_names():
		var textures: Array = []
		for i: int in sf.get_frame_count(name):
			var tex: Texture2D = sf.get_frame_texture(name, i)
			textures.append(
				(
					Common.summary(tex)
					if tex != null and tex.resource_path.is_empty()
					else ctx.out(tex)
				)
			)
		out[str(name)] = {
			"frames": sf.get_frame_count(name),
			"fps": sf.get_animation_speed(name),
			"loop": sf.get_animation_loop(name),
		}
		if bool(p.get("verbose", false)):
			out[str(name)].textures = textures
	return {"animations": out}


## Adds or replaces one animation of the SpriteFrames at `path` (created if missing) and saves it.
func frames(p: Dictionary) -> Variant:
	var path: String = ctx.normalize_path(str(p.path))
	var textures: Variant = _textures(p)
	if ctx.is_err(textures):
		return textures
	if textures.is_empty():
		return ctx.err("No frames found; check the folder, grid or regions.")
	var name: StringName = StringName(str(p.get("animation", "default")))
	var exists: bool = ResourceLoader.exists(path)
	var sf: SpriteFrames = load(path) if exists else SpriteFrames.new()
	if not sf is SpriteFrames:
		return ctx.err("%s is not a SpriteFrames resource." % path)
	var before: Array = sf.get("animations")
	var after: Array = []
	for entry: Dictionary in before:
		if (
			entry.name == name
			or not exists and entry.name == &"default" and entry.frames.is_empty()
		):
			continue
		after.append(entry)
	var list: Array = textures.map(
		func(tex: Variant) -> Dictionary: return {"texture": tex, "duration": 1.0}
	)
	after.append(
		{
			"name": name,
			"speed": float(p.get("fps", 10.0)),
			"loop": bool(p.get("loop", true)),
			"frames": list,
		}
	)
	if exists:
		var ur: EditorUndoRedoManager = ctx.begin("sprite frames %s:%s" % [path, name], sf)
		ur.add_do_property(sf, "animations", after)
		ur.add_undo_property(sf, "animations", before)
		ctx.commit(path)
	else:
		sf.set("animations", after)
		ctx.session.count_edit(path)
	var e: Variant = _save(sf, path)
	if ctx.is_err(e):
		return e
	return {"path": path, "animation": str(name), "frames": list.size(), "saved": true}


## Saves the file and clears its unsaved mark, or the next scene save would take it for an edit in
## conflict with the disk.
func _save(res: Resource, path: String) -> Variant:
	var e: Variant = Common.save(ctx, res, path)
	if not ctx.is_err(e):
		ctx.server.methods["resource.mark_saved"].call({"path": path})
	return e


## Creates or updates one AtlasTexture file per item {path, region, margin?} on `sheet`.
func atlas(p: Dictionary) -> Variant:
	var sheet: Variant = _texture(str(p.get("sheet", "")))
	if ctx.is_err(sheet):
		return sheet
	var created: int = 0
	var updated: int = 0
	for item: Dictionary in p.get("items", []):
		var path: String = ctx.normalize_path(str(item.path))
		var at: AtlasTexture = null
		if ResourceLoader.exists(path):
			var existing: Resource = load(path)
			if not existing is AtlasTexture:
				return ctx.err(
					(
						"%s exists and is a %s, not an AtlasTexture; pick another folder."
						% [path, existing.get_class()]
					)
				)
			at = existing
			updated += 1
		else:
			at = AtlasTexture.new()
			at.resource_name = path.get_file().get_basename()
			created += 1
		var made: Variant = _atlas_texture(sheet, item)
		if ctx.is_err(made):
			return made
		at.atlas = sheet
		at.region = made.region
		at.margin = made.margin
		var e: Variant = _save(at, path)
		if ctx.is_err(e):
			return e
		ctx.session.count_edit(path)
	return {"created": created, "updated": updated}


## Frame textures from `textures` (paths), a `sheet` grid (hframes × vframes inside `region`,
## optionally picking `frames` indices) or `sheet` + `cells` [{region, margin}].
func _textures(p: Dictionary) -> Variant:
	var out: Array = []
	if p.has("textures"):
		for tp: String in p.textures:
			var tex: Variant = _texture(str(tp))
			if ctx.is_err(tex):
				return tex
			out.append(tex)
		return out
	var sheet: Variant = _texture(str(p.get("sheet", "")))
	if ctx.is_err(sheet):
		return sheet
	if p.has("cells"):
		for cell: Dictionary in p.cells:
			var made: Variant = _atlas_texture(sheet, cell)
			if ctx.is_err(made):
				return made
			out.append(made)
		return out
	return _grid_textures(sheet, p)


## Frames cut from a grid of hframes × vframes cells inside `region` of the sheet.
func _grid_textures(sheet: Texture2D, p: Dictionary) -> Variant:
	var out: Array = []
	var area: Rect2 = Rect2(Vector2.ZERO, sheet.get_size())
	if p.has("region"):
		var parsed: Dictionary = ctx.parse(p.region, TYPE_RECT2)
		if ctx.is_err(parsed):
			return parsed
		area = parsed.value
	var h: int = maxi(1, int(p.get("hframes", 1)))
	var v: int = maxi(1, int(p.get("vframes", 1)))
	var size: Vector2 = Vector2(area.size.x / h, area.size.y / v)
	var picks: Array = p.get("frames", range(h * v))
	for index: int in picks:
		var i: int = int(index)
		if i < 0 or i >= h * v:
			return ctx.err("Frame %d is outside the %d×%d grid." % [i, h, v])
		var at: AtlasTexture = AtlasTexture.new()
		at.atlas = sheet
		at.region = Rect2(area.position + Vector2(i % h, i / h) * size, size)
		out.append(at)
	return out


func _texture(path: String) -> Variant:
	if path.is_empty():
		return ctx.err("Pass folder, textures, or sheet (a res:// image) for the frames.")
	path = ctx.normalize_path(path)
	if not ResourceLoader.exists(path):
		return ctx.err(
			"Image %s does not exist or is not imported yet; run godot_editor rescan." % path
		)
	var tex: Variant = load(path)
	if not tex is Texture2D:
		return ctx.err("%s is not a texture." % path)
	return tex


func _atlas_texture(sheet: Texture2D, cell: Dictionary) -> Variant:
	var at: AtlasTexture = AtlasTexture.new()
	at.atlas = sheet
	for key: String in ["region", "margin"]:
		if cell.has(key):
			var parsed: Dictionary = ctx.parse(cell[key], TYPE_RECT2)
			if ctx.is_err(parsed):
				return parsed
			at.set(key, parsed.value)
	return at

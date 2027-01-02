extends RefCounted
## Screenshots of the game viewport (fitted, node rect, native resolution, tiles) and live MJPEG
## AVI recording. The server passes absolute output paths under .godot/mcp/out/; files are written
## here so large images never travel over the connection.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Avi := preload("res://addons/godot_mcp/runtime/handlers/capture/avi.gd")
const McpFrame := preload("res://addons/godot_mcp/runtime/handlers/capture/frame.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const MAX_RECORD_FRAMES := 1800
## Root viewport settings a staged shot copies, so it renders like the game (shadow atlas, AA, LOD).
const VIEWPORT_SETTINGS := [
	"msaa_2d",
	"msaa_3d",
	"screen_space_aa",
	"use_taa",
	"use_debanding",
	"use_occlusion_culling",
	"mesh_lod_threshold",
	"scaling_3d_mode",
	"scaling_3d_scale",
	"fsr_sharpness",
	"texture_mipmap_bias",
	"positional_shadow_atlas_size",
	"positional_shadow_atlas_16_bits",
	"positional_shadow_atlas_quad_0",
	"positional_shadow_atlas_quad_1",
	"positional_shadow_atlas_quad_2",
	"positional_shadow_atlas_quad_3",
	"use_hdr_2d",
	"canvas_item_default_texture_filter",
]

const DRAW := {
	"normal": Viewport.DEBUG_DRAW_DISABLED,
	"unshaded": Viewport.DEBUG_DRAW_UNSHADED,
	"lighting": Viewport.DEBUG_DRAW_LIGHTING,
	"wireframe": Viewport.DEBUG_DRAW_WIREFRAME,
	"overdraw": Viewport.DEBUG_DRAW_OVERDRAW,
	"normal_buffer": Viewport.DEBUG_DRAW_NORMAL_BUFFER,
}

var rt: McpRuntimeCore


func methods() -> Dictionary:
	return {
		"capture.screenshot": screenshot,
		"capture.tiles": tiles,
		"capture.record": record,
		"capture.frames": frames,
	}


## {path, max?, native?, node?, jpeg?} -> PNG at path (and a JPEG at `jpeg`, the cheaper copy an
## agent sees inline); {width, height, source}.
func screenshot(p: Dictionary) -> Variant:
	var check: Dictionary = _can_render()
	if not check.is_empty():
		return check
	var mode: String = str(p.get("debug_draw", ""))
	var renderer: String = RenderingServer.get_current_rendering_method()
	if mode == "wireframe" and renderer == "gl_compatibility":
		return rt.err("The Compatibility renderer draws no wireframe; run with Forward+ or Mobile.")
	# The others accept this mode but draw the ordinary picture.
	if mode == "normal_buffer" and renderer != "forward_plus":
		return rt.err("Only the Forward+ renderer draws normal_buffer; run the game with it.")
	var stage: Variant = _stage(p)
	if typeof(stage) == TYPE_DICTIONARY and stage.has("_error"):
		return stage
	var view: Viewport = stage.get("viewport", rt.get_tree().root)
	var previous: Viewport.DebugDraw = view.debug_draw
	if not mode.is_empty():
		if mode == "wireframe":
			RenderingServer.set_debug_generate_wireframes(true)
		view.debug_draw = DRAW[mode]
	var grabbed: Variant
	if stage.has("viewport"):
		grabbed = await _grab_staged(stage)
	else:
		grabbed = await _grab(bool(p.get("native", false)))
	if not mode.is_empty():
		view.debug_draw = previous
		if mode == "wireframe" and previous != Viewport.DEBUG_DRAW_WIREFRAME:
			RenderingServer.set_debug_generate_wireframes(false)
	_unstage(stage)
	if typeof(grabbed) == TYPE_DICTIONARY:
		return grabbed
	var shot: Image = grabbed
	var source: Vector2i = shot.get_size()
	var cropped: Variant = _crop(shot, p, stage.has("viewport"))
	if typeof(cropped) == TYPE_DICTIONARY:
		return cropped
	var img: Image = cropped
	var png_size: Vector2i = img.get_size()
	var saved: Dictionary = _save_png(img, str(p.path))
	if not saved.is_empty():
		return saved
	_fit(img, int(p.get("max", 960)))
	if p.has("jpeg"):
		var rgb: Image = img.duplicate() as Image
		rgb.convert(Image.FORMAT_RGB8)
		rgb.save_jpg(str(p.jpeg), 0.85)
	var out: Dictionary = {
		"width": img.get_width(),
		"height": img.get_height(),
		"source": "%dx%d" % [source.x, source.y],
	}
	if img.get_size() != png_size:
		out.png = {"width": png_size.x, "height": png_size.y}
	if stage.has("camera"):
		out.camera = stage.camera
	var real: String = rt.real_input_note(3.0)
	if not real.is_empty():
		out.real_input = real
	return out


## {prefix, tile?, max?} -> native-resolution tiles <prefix>_r<row>c<col>.png plus
## <prefix>_overview.png.
func tiles(p: Dictionary) -> Variant:
	var check: Dictionary = _can_render()
	if not check.is_empty():
		return check
	var grabbed: Variant = await _grab(true)
	if typeof(grabbed) == TYPE_DICTIONARY:
		return grabbed
	var img: Image = grabbed
	var prefix: String = str(p.prefix)
	var tile: int = clampi(int(p.get("tile", 1280)), 64, 8192)
	var w: int = img.get_width()
	var h: int = img.get_height()
	var cols: int = ceili(float(w) / tile)
	var rows: int = ceili(float(h) / tile)
	var tw: int = ceili(float(w) / cols)
	var th: int = ceili(float(h) / rows)
	var out: Array = []
	for r: int in rows:
		for c: int in cols:
			var rect: Rect2i = Rect2i(c * tw, r * th, mini(tw, w - c * tw), mini(th, h - r * th))
			var path: String = "%s_r%dc%d.png" % [prefix, r, c]
			var saved: Dictionary = _save_png(img.get_region(rect), path)
			if not saved.is_empty():
				return saved
			out.append(
				{"path": path, "rect": [rect.position.x, rect.position.y, rect.size.x, rect.size.y]}
			)
	var overview: Image = img.duplicate() as Image
	_fit(overview, int(p.get("max", 1280)))
	var overview_path: String = prefix + "_overview.png"
	var saved_overview: Dictionary = _save_png(overview, overview_path)
	if not saved_overview.is_empty():
		return saved_overview
	return {
		"native": [w, h],
		"grid": [cols, rows],
		"tiles": out,
		"overview": overview_path,
		"overview_size": [overview.get_width(), overview.get_height()],
	}


## {prefix, count, interval?, max?} -> <prefix>_<i>.png every `interval` seconds plus a contact
## sheet <prefix>_sheet.png with all frames in a grid (at most 1280 px wide).
func frames(p: Dictionary) -> Variant:
	var check: Dictionary = _can_render()
	if not check.is_empty():
		return check
	var count: int = clampi(int(p.get("count", 4)), 1, 200)
	var interval: float = maxf(float(p.get("interval", 0.5)), 0.0)
	var prefix: String = str(p.prefix)
	var images: Array[Image] = []
	var files: Array = []
	var times: Array = []
	var stage: Variant = _stage(p)
	if typeof(stage) == TYPE_DICTIONARY and stage.has("_error"):
		return stage
	var source: Viewport = stage.get("viewport", rt.get_tree().root)
	if stage.has("viewport"):
		await rt.drawn_frame()
	var start: int = Time.get_ticks_msec()
	for i: int in count:
		while Time.get_ticks_msec() < start + int(i * interval * 1000.0):
			await rt.get_tree().process_frame
		await rt.drawn_frame()
		var img: Image = source.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		_fit(img, int(p.get("max", 640)))
		var path: String = "%s_%03d.png" % [prefix, i]
		var saved: Dictionary = _save_png(img, path)
		if not saved.is_empty():
			_unstage(stage)
			return saved
		images.append(img)
		files.append(path.get_file())
		times.append(snappedf((Time.get_ticks_msec() - start) / 1000.0, 0.01))
	var cols: int = ceili(sqrt(count))
	var rows: int = ceili(float(count) / cols)
	var gap: int = 4
	var tw: int = mini(images[0].get_width(), (1280 - gap * (cols + 1)) / cols)
	var th: int = maxi(1, roundi(images[0].get_height() * float(tw) / images[0].get_width()))
	var sheet: Image = Image.create(
		cols * tw + gap * (cols + 1), rows * th + gap * (rows + 1), false, Image.FORMAT_RGBA8
	)
	sheet.fill(Color(0.1, 0.1, 0.1))
	for i: int in images.size():
		var thumb: Image = images[i].duplicate() as Image
		thumb.resize(tw, th, Image.INTERPOLATE_BILINEAR)
		sheet.blit_rect(
			thumb,
			Rect2i(0, 0, tw, th),
			Vector2i(gap + (i % cols) * (tw + gap), gap + (i / cols) * (th + gap))
		)
	_unstage(stage)
	var sheet_path: String = prefix + "_sheet.png"
	var saved_sheet: Dictionary = _save_png(sheet, sheet_path)
	if not saved_sheet.is_empty():
		return saved_sheet
	var out: Dictionary = {
		"files": files,
		"times": times,
		"size": [images[0].get_width(), images[0].get_height()],
		"sheet": sheet_path,
		"grid": [cols, rows],
	}
	var real: String = rt.real_input_note(count * interval + 2.0)
	if not real.is_empty():
		out.real_input = real
	return out


## {path, seconds, fps?, max?} -> Motion-JPEG AVI of the rendered frames, sampled at wall-clock fps.
func record(p: Dictionary) -> Variant:
	var check: Dictionary = _can_render()
	if not check.is_empty():
		return check
	var fps: int = clampi(int(p.get("fps", 10)), 1, 60)
	var count: int = clampi(roundi(float(p.get("seconds", 3.0)) * fps), 1, MAX_RECORD_FRAMES)
	var max_edge: int = int(p.get("max", 640))
	var jpegs: Array[PackedByteArray] = []
	var size: Vector2i = Vector2i.ZERO
	var start: int = Time.get_ticks_usec()
	var interval: int = 1000000 / fps
	for i: int in count:
		while Time.get_ticks_usec() < start + i * interval:
			await rt.get_tree().process_frame
		await rt.drawn_frame()
		var img: Image = rt.get_tree().root.get_texture().get_image()
		if size == Vector2i.ZERO:
			_fit(img, max_edge)
			# MJPEG decoders expect even dimensions.
			size = Vector2i(img.get_width() & ~1, img.get_height() & ~1)
		img.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
		img.convert(Image.FORMAT_RGB8)
		jpegs.append(img.save_jpg_to_buffer(0.75))
	var seconds: float = (Time.get_ticks_usec() - start) / 1000000.0
	var avi: PackedByteArray = Avi.encode(jpegs, fps, size)
	var path: String = str(p.path)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return rt.err("Cannot write %s (%s)." % [path, error_string(FileAccess.get_open_error())])
	file.store_buffer(avi)
	file.close()
	return {
		"frames": count,
		"fps": fps,
		"size": [size.x, size.y],
		"seconds": snappedf(seconds, 0.01),
		"bytes": avi.size(),
	}


## The part of `img` that shows p.node (all of it without one), or an error.
func _crop(img: Image, p: Dictionary, staged: bool) -> Variant:
	if not p.has("node"):
		return img
	if staged:
		return rt.err("node crops the game's own view; leave it out when shooting from a camera.")
	var rect: Variant = _node_rect(str(p.node), img.get_size())
	if typeof(rect) == TYPE_DICTIONARY:
		return rect
	return img.get_region(rect)


## Sets up a staged shot: `hide` nodes, and with `from` (a Node3D/Node2D, e.g. a Marker3D),
## `position` (+ `look_at`, `fov`) or `frame` (see frame.gd) a temporary camera in a SubViewport
## that shares the game's world, so the game's own camera and HUD are untouched. Returns the stage
## (see _unstage).
func _stage(p: Dictionary) -> Variant:
	var stage: Dictionary = {"hidden": []}
	var hidden: Dictionary = _hide(p, stage)
	if not hidden.is_empty():
		_unstage(stage)
		return hidden
	if not p.has("from") and not p.has("position") and not p.has("frame"):
		return stage
	var aim: Dictionary = McpFrame.aim(rt, p) if p.has("frame") else _aim(p)
	if aim.has("_error"):
		_unstage(stage)
		return aim
	var place: Variant = aim.place
	var model: Node = aim.model
	var root: Window = rt.get_tree().root
	var vp: SubViewport = SubViewport.new()
	vp.name = "McpShot"
	for prop: String in VIEWPORT_SETTINGS:
		if prop in root and prop in vp:
			vp.set(prop, root.get(prop))
	vp.size = Vector2i(root.get_visible_rect().size)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var described: Dictionary = {}
	if typeof(place) == TYPE_TRANSFORM3D:
		vp.world_3d = root.find_world_3d()
		var cam: Camera3D = Camera3D.new()
		if model is Camera3D:
			for prop: String in [
				"fov",
				"near",
				"far",
				"projection",
				"size",
				"keep_aspect",
				"cull_mask",
				"environment",
				"attributes",
				"h_offset",
				"v_offset",
			]:
				cam.set(prop, model.get(prop))
		if p.has("fov"):
			cam.fov = float(p.fov)
		vp.add_child(cam)
		rt.add_child(vp)
		cam.global_transform = place
		cam.make_current()
		described = {
			"position": Value.to_json(place.origin.snappedf(0.01)),
			"forward": Value.to_json((-place.basis.z).snappedf(0.01)),
			"fov": cam.fov,
		}
	else:
		vp.world_2d = root.world_2d
		var cam2: Camera2D = Camera2D.new()
		if model is Camera2D:
			cam2.zoom = (model as Camera2D).zoom
		cam2.zoom = aim.get("zoom", cam2.zoom)
		vp.add_child(cam2)
		rt.add_child(vp)
		cam2.global_position = place
		cam2.make_current()
		described = {"position": Value.to_json(place)}
	stage.viewport = vp
	stage.camera = described
	return stage


## Hides the `hide` nodes, keeping each one's visibility in stage.hidden. {} or an error.
func _hide(p: Dictionary, stage: Dictionary) -> Dictionary:
	for path: Variant in p.get("hide", []):
		var n: Variant = rt.find_node(str(path))
		if typeof(n) == TYPE_DICTIONARY:
			return n
		if not "visible" in n:
			return rt.err("%s has no visible property to hide." % path)
		stage.hidden.append([n, n.get("visible")])
		n.set("visible", false)
	return {}


## Where the staged camera goes, from `from` or `position` (+ `look_at`): {place, model}, where
## place is a Transform3D (3D) or Vector2 (2D) and model the node it copies (or null); or an error.
func _aim(p: Dictionary) -> Dictionary:
	var place: Variant = null
	var model: Node = null
	if p.has("from"):
		var n: Variant = rt.find_node(str(p.from))
		if typeof(n) == TYPE_DICTIONARY:
			return n
		if not (n is Node3D or n is Node2D):
			return rt.err(
				(
					"%s is a %s; shoot from a Node3D (Marker3D, Camera3D) or a Node2D."
					% [p.from, (n as Node).get_class()]
				)
			)
		model = n
		place = (n as Node3D).global_transform if n is Node3D else (n as Node2D).global_position
	else:
		var parsed: Dictionary = Value.from_json(p.position)
		if parsed.has("_error") or not typeof(parsed.value) in [TYPE_VECTOR3, TYPE_VECTOR2]:
			return rt.err("position must be a Vector3 (3D) or Vector2 (2D) literal.")
		place = parsed.value
		if typeof(place) == TYPE_VECTOR3:
			place = Transform3D(Basis(), place)
			if p.has("look_at"):
				var target: Dictionary = Value.from_json(p.look_at)
				if target.has("_error") or typeof(target.value) != TYPE_VECTOR3:
					return rt.err("look_at must be a Vector3 literal.")
				if (target.value as Vector3).is_equal_approx(place.origin):
					return rt.err("look_at must differ from position.")
				var dir: Vector3 = (target.value as Vector3) - place.origin
				place = place.looking_at(
					target.value, Vector3.UP if absf(dir.normalized().y) < 0.99 else Vector3.FORWARD
				)
	return {"place": place, "model": model}


func _unstage(stage: Dictionary) -> void:
	var hidden: Array = stage.get("hidden", [])
	hidden.reverse()
	for pair: Array in hidden:
		if is_instance_valid(pair[0]):
			pair[0].set("visible", pair[1])
	if stage.has("viewport") and is_instance_valid(stage.viewport):
		(stage.viewport as Node).queue_free()


## The staged viewport's image once it has rendered (a fresh viewport's first frames can be empty).
func _grab_staged(stage: Dictionary) -> Variant:
	var vp: SubViewport = stage.viewport
	var img: Image = null
	for attempt: int in 4:
		await rt.drawn_frame()
		img = vp.get_texture().get_image()
		if attempt > 0 and img != null and not img.is_empty() and not _is_black(img):
			break
	if img == null or img.is_empty():
		return rt.err("The staged camera rendered no image.")
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img


func _can_render() -> Dictionary:
	if (
		DisplayServer.get_name() == "headless"
		or RenderingServer.get_current_rendering_driver_name() in ["", "dummy"]
	):
		return rt.err(
			(
				"The game runs headless, so nothing is rendered; "
				+ "run it visibly (godot_run without headless) to capture."
			)
		)
	return {}


## The root viewport's rendered image after the next drawn frame. `native` renders at the
## project's design resolution (content_scale_size) even when the window is smaller, by switching
## canvas_items stretch to viewport stretch for one frame.
func _grab(native: bool) -> Variant:
	var win: Window = rt.get_tree().root
	var switched: bool = false
	if (
		native
		and win.content_scale_mode == Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
		and win.content_scale_size != Vector2i.ZERO
	):
		win.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
		switched = true
	var img: Image = null
	for attempt: int in 3:
		await rt.drawn_frame()
		if switched and attempt == 0:
			await rt.drawn_frame()
		img = win.get_texture().get_image()
		if img != null and not img.is_empty() and not _is_black(img):
			break
	if switched:
		win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	if img == null or img.is_empty():
		return rt.err("The viewport returned no image; the window may be minimized.")
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img


## A node's on-screen rectangle in image pixels, clipped to the image.
func _node_rect(path: String, image_size: Vector2i) -> Variant:
	var n: Variant = rt.find_node(path)
	if typeof(n) == TYPE_DICTIONARY:
		return n
	var rect: Rect2 = Rect2()
	if n is Control:
		var c: Control = n
		rect = c.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, c.size)
	elif n is CanvasItem and n.has_method("get_rect"):
		var item: CanvasItem = n
		rect = item.get_global_transform_with_canvas() * (n.call("get_rect") as Rect2)
	else:
		return rt.err("%s has no screen rectangle; pass a Control or a Sprite2D-like node." % path)
	var visible: Rect2 = rt.get_tree().root.get_visible_rect()
	var scale: Vector2 = Vector2(image_size) / visible.size
	var px: Rect2i = Rect2i(Rect2((rect.position - visible.position) * scale, rect.size * scale).abs())
	px = px.intersection(Rect2i(Vector2i.ZERO, image_size))
	if px.size.x < 1 or px.size.y < 1:
		return rt.err("%s is outside the visible screen." % path)
	return px


func _fit(img: Image, max_edge: int) -> void:
	var longest: int = maxi(img.get_width(), img.get_height())
	if max_edge <= 0 or longest <= max_edge:
		return
	var s: float = float(max_edge) / longest
	img.resize(
		maxi(1, roundi(img.get_width() * s)),
		maxi(1, roundi(img.get_height() * s)),
		Image.INTERPOLATE_LANCZOS
	)


func _save_png(img: Image, path: String) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var e: Error = img.save_png(path)
	if e != OK:
		return rt.err("Cannot write %s (%s)." % [path, error_string(e)])
	return {}


func _is_black(img: Image) -> bool:
	var sx: int = maxi(1, img.get_width() / 16)
	var sy: int = maxi(1, img.get_height() / 16)
	for y: int in range(0, img.get_height(), sy):
		for x: int in range(0, img.get_width(), sx):
			var c: Color = img.get_pixel(x, y)
			if c.a > 0.01 and maxf(c.r, maxf(c.g, c.b)) > 0.01:
				return false
	return true

@tool
extends RefCounted
## 3D content: meshes, materials, lights, environments, cameras, CSG, GridMap and bakes.

const McpDialogs := preload("res://addons/godot_mcp/core/dialogs.gd")
const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Props := preload("res://addons/godot_mcp/editor/content/props.gd")

const MAX_CELLS := 200

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"3d.get": get_props,
		"3d.set": set_props,
		"3d.create": create,
		"3d.gridmap": gridmap,
		"3d.meshlib": meshlib,
		"3d.bake": bake,
	}


func get_props(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var n: Node = t[1]
	var out: Dictionary = {"class": n.get_class()}
	out.merge(Props.compact(n, 2))
	if n is GridMap:
		var grid: GridMap = n
		var cells: Array = []
		for c: Vector3i in grid.get_used_cells():
			if cells.size() >= MAX_CELLS:
				break
			cells.append([c.x, c.y, c.z, grid.get_cell_item(c), grid.get_cell_item_orientation(c)])
		out["cells"] = cells
		out["cell_count"] = grid.get_used_cells().size()
		if grid.mesh_library != null:
			var items: Dictionary = {}
			for id: int in grid.mesh_library.get_item_list():
				items[str(id)] = grid.mesh_library.get_item_name(id)
			out["items"] = items
	return out


func set_props(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	return Props.apply(
		ctx, t[1], p.get("values", {}), ctx.rel(t[0], t[1]), t[0], t[0].scene_file_path
	)


## Adds a 3D node with useful defaults (a mesh, an environment with sky, a shadowed sun, …),
## then applies `values`.
func create(p: Dictionary) -> Variant:
	var cls: String = str(p.get("type", ""))
	if not ClassDB.is_parent_class(cls, "Node3D") and cls != "WorldEnvironment":
		return ctx.err(
			(
				"type must be a 3D node class like MeshInstance3D, OmniLight3D, Camera3D, CSGBox3D"
				+ " or WorldEnvironment."
			)
		)
	var values: Dictionary = p.get("values", {})
	var setup: Callable = func(n: Node) -> Variant:
		_defaults(n, values)
		return Props.assign(ctx, n, values, cls)
	var n: Variant = Props.add_node(ctx, p, cls, setup)
	if ctx.is_err(n):
		return n
	return {"added": ctx.rel(EditorInterface.get_edited_scene_root(), n)}


## Sets GridMap cells [[x, y, z, item, orientation?], …] (item -1 erases) as one undo action.
func gridmap(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	if not t[1] is GridMap:
		return ctx.err("%s is not a GridMap." % p.get("node", ""))
	var grid: GridMap = t[1]
	var library: MeshLibrary
	if p.has("library"):
		var parsed: Dictionary = ctx.parse(str(p.library))
		if parsed.has("_error") or not parsed.value is MeshLibrary:
			return ctx.err(
				"library must be a MeshLibrary resource path; create one with the meshlib action."
			)
		library = parsed.value
	var lib: MeshLibrary = library if library != null else grid.mesh_library
	var cells: Array = p.get("cells", [])
	var bad: Variant = _check_cells(lib, cells)
	if ctx.is_err(bad):
		return bad
	var ur: EditorUndoRedoManager = ctx.begin("GridMap %s cells" % ctx.rel(t[0], grid), t[0])
	if library != null:
		ur.add_do_property(grid, "mesh_library", library)
		ur.add_undo_property(grid, "mesh_library", grid.mesh_library)
	for cell: Array in cells:
		var pos: Vector3i = Vector3i(int(cell[0]), int(cell[1]), int(cell[2]))
		var orient: int = int(cell[4]) if cell.size() > 4 else 0
		ur.add_do_method(grid, "set_cell_item", pos, int(cell[3]), orient)
		ur.add_undo_method(
			grid, "set_cell_item", pos, grid.get_cell_item(pos), grid.get_cell_item_orientation(pos)
		)
	ctx.commit(t[0].scene_file_path)
	return {
		"changed": ["%s:cells (%d)" % [ctx.rel(t[0], grid), cells.size()]],
		"cell_count": grid.get_used_cells().size(),
	}


## Builds a MeshLibrary from the MeshInstance3D children of a scene's root (like the editor's
## Export As MeshLibrary): mesh, transform, collision shapes of StaticBody3D children, navmesh.
func meshlib(p: Dictionary) -> Variant:
	var source: String = ctx.normalize_path(str(p.get("scene", "")))
	var out: String = ctx.normalize_path(str(p.get("path", "")))
	if not out.get_extension().to_lower() in ["tres", "res", "meshlib"]:
		return ctx.err("path must end in .tres, .res or .meshlib.")
	if not ResourceLoader.exists(source):
		return ctx.err("Scene %s does not exist." % source)
	var pending: Array = ctx.server.methods["resource.unsaved"].call({"paths": [out]})
	if pending.has(out):
		return ctx.err("%s has unsaved changes; save or undo them before rebuilding it." % out)
	var packed: PackedScene = load(source)
	var root: Node = packed.instantiate()
	var lib: MeshLibrary = MeshLibrary.new()
	if ResourceLoader.exists(out):
		var existing: Variant = load(out)
		if existing is MeshLibrary:
			lib = existing
		else:
			root.free()
			return ctx.err("%s exists and is not a MeshLibrary; pick another path." % out)
	var names: Array = []
	for child: Node in root.get_children():
		if not child is MeshInstance3D or (child as MeshInstance3D).mesh == null:
			continue
		var mi: MeshInstance3D = child
		var id: int = -1
		for existing_id: int in lib.get_item_list():
			if lib.get_item_name(existing_id) == mi.name:
				id = existing_id
		if id == -1:
			id = lib.get_last_unused_item_id()
			lib.create_item(id)
		lib.set_item_name(id, mi.name)
		lib.set_item_mesh(id, mi.mesh)
		lib.set_item_mesh_transform(id, mi.transform)
		var shapes: Array = []
		for body: Node in mi.get_children():
			if body is StaticBody3D:
				for cs: Node in body.get_children():
					if cs is CollisionShape3D and (cs as CollisionShape3D).shape != null:
						shapes.append(cs.shape)
						shapes.append((body as Node3D).transform * (cs as Node3D).transform)
			if body is NavigationRegion3D and (body as NavigationRegion3D).navigation_mesh != null:
				lib.set_item_navigation_mesh(id, body.navigation_mesh)
		lib.set_item_shapes(id, shapes)
		names.append(str(mi.name))
	root.free()
	if names.is_empty():
		return ctx.err("%s has no MeshInstance3D children with a mesh under its root." % source)
	var err: Error = ResourceSaver.save(lib, out)
	if err != OK:
		return ctx.err("Could not save %s: %s." % [out, error_string(err)])
	EditorInterface.get_resource_filesystem().update_file(out)
	return {"saved": [out], "items": names}


## Bakes a NavigationRegion2D/3D, OccluderInstance3D or LightmapGI.
func bake(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	if n is NavigationRegion3D or n is NavigationRegion2D:
		return _bake_navigation(root, n)
	if n is OccluderInstance3D:
		return await _bake_with_button(root, n, "Bake Occluders", "occluder")
	if n is LightmapGI:
		if DisplayServer.get_name() == "headless":
			var message: String = (
				"Lightmap baking needs a GPU;"
				+ " start a visible editor (godot_editor start) and retry."
			)
			return ctx.err(message)
		return await _bake_with_button(root, n, "Bake Lightmaps", "light_data")
	return ctx.err(
		(
			"%s cannot be baked; bake a NavigationRegion2D/3D, OccluderInstance3D or LightmapGI."
			% n.get_class()
		)
	)


func _defaults(n: Node, values: Dictionary) -> void:
	if n is MeshInstance3D and not values.has("mesh"):
		(n as MeshInstance3D).mesh = BoxMesh.new()
	elif n is WorldEnvironment and not values.has("environment"):
		var env: Environment = Environment.new()
		env.background_mode = Environment.BG_SKY
		env.sky = Sky.new()
		env.sky.sky_material = ProceduralSkyMaterial.new()
		env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
		(n as WorldEnvironment).environment = env
	elif n is DirectionalLight3D:
		var sun: DirectionalLight3D = n
		sun.shadow_enabled = true
		sun.rotation_degrees = Vector3(-50, 30, 0)
	elif n is NavigationRegion3D and not values.has("navigation_mesh"):
		(n as NavigationRegion3D).navigation_mesh = NavigationMesh.new()


## Checks that each cell is well formed and names an item of `lib`. Returns null or an error.
func _check_cells(lib: MeshLibrary, cells: Array) -> Variant:
	if lib == null and not cells.is_empty():
		return ctx.err('The GridMap has no MeshLibrary; pass library: "res://….tres".')
	for cell: Variant in cells:
		if typeof(cell) != TYPE_ARRAY or cell.size() < 4:
			return ctx.err("Each cell is [x, y, z, item] or [x, y, z, item, orientation].")
		if int(cell[3]) >= 0 and not lib.get_item_list().has(int(cell[3])):
			return ctx.err(
				"MeshLibrary has no item %d; items: %s." % [int(cell[3]), lib.get_item_list()]
			)
	return null


func _bake_navigation(root: Node, region: Node) -> Variant:
	var prop: String = "navigation_mesh" if region is NavigationRegion3D else "navigation_polygon"
	var res: Resource = region.get(prop)
	if res == null:
		return ctx.err(
			"%s has no %s; set one with the set action first." % [ctx.rel(root, region), prop]
		)
	var before: Resource = res.duplicate()
	if region is NavigationRegion3D:
		(region as NavigationRegion3D).bake_navigation_mesh(false)
	else:
		(region as NavigationRegion2D).bake_navigation_polygon(false)
	var count: int = res.get_polygon_count()
	var ur: EditorUndoRedoManager = ctx.begin("bake %s" % ctx.rel(root, region), root)
	ur.add_do_property(region, prop, res)
	ur.add_undo_property(region, prop, before)
	ctx.commit(root.scene_file_path)
	if count == 0:
		return ctx.err(
			(
				(
					"Baking %s produced no polygons; give it source geometry (meshes or static"
					+ " colliders as children, matching parsed_geometry_type)."
				)
				% ctx.rel(root, region)
			)
		)
	return {"changed": ["%s:%s" % [ctx.rel(root, region), prop]], "polygons": count}


## Occluder and lightmap baking are editor-only tools; press the editor's own bake button.
## The result goes next to the scene (the button would otherwise ask for a path in a dialog).
func _bake_with_button(root: Node, n: Node, label: String, result_prop: String) -> Variant:
	if root.scene_file_path.is_empty():
		return ctx.err("Save the scene first; the bake is written next to the scene file.")
	var data: Resource = n.get(result_prop)
	if data == null or data.resource_path.is_empty() or data.resource_path.contains("::"):
		var path: String = root.scene_file_path.get_basename() + ".lmbake"
		var fresh: Resource = LightmapGIData.new()
		if n is OccluderInstance3D:
			path = "%s_%s.occ" % [root.scene_file_path.get_basename(), str(n.name).to_snake_case()]
			fresh = ArrayOccluder3D.new()
		var err: Error = ResourceSaver.save(fresh, path)
		if err != OK:
			return ctx.err("Could not create %s: %s." % [path, error_string(err)])
		fresh.take_over_path(path)
		var ur: EditorUndoRedoManager = ctx.begin("%s for %s" % [result_prop, ctx.rel(root, n)], root)
		ur.add_do_property(n, result_prop, fresh)
		ur.add_undo_property(n, result_prop, data)
		ctx.commit(root.scene_file_path)
	EditorInterface.edit_node(n)
	await ctx.plugin.get_tree().process_frame
	var button: Button = null
	var localized: StringName = TranslationServer.get_or_add_domain(&"godot.editor").translate(label)
	for b: Button in EditorInterface.get_base_control().find_children("*", "Button", true, false):
		if b.text in [label, localized] and b.is_visible_in_tree():
			button = b
			break
	if button == null:
		var message: String = (
			"The editor's %s button is not available; select the node in a visible editor and retry."
			% label
		)
		return ctx.err(message)
	var before: String = _bake_signature(n, result_prop)
	var open_dialogs: Array = _dialogs()
	button.pressed.emit()
	for i: int in 600:
		await ctx.plugin.get_tree().process_frame
		if _bake_signature(n, result_prop) != before:
			break
		# The editor reports a failed bake in a dialog; pass its text on and close it.
		for d: AcceptDialog in _dialogs():
			if not open_dialogs.has(d):
				var text: String = d.dialog_text.replace("\n", " ").strip_edges()
				d.hide()
				return ctx.err("The %s failed: %s" % [label.to_lower(), text])
	if _bake_signature(n, result_prop) == before:
		return ctx.err("The %s did not produce data; check the editor Output." % label.to_lower())
	data = n.get(result_prop)
	var out: Dictionary = {
		"changed": ["%s:%s" % [ctx.rel(root, n), result_prop]], "saved": [data.resource_path],
	}
	if data is ArrayOccluder3D:
		out["vertices"] = (data as ArrayOccluder3D).vertices.size()
	return out


func _dialogs() -> Array:
	return McpDialogs.visible().filter(
		func(d: AcceptDialog) -> bool: return not d.dialog_text.is_empty()
	)


func _bake_signature(n: Node, prop: String) -> String:
	var data: Variant = n.get(prop)
	if data == null:
		return ""
	if data is ArrayOccluder3D:
		return "%d:%d" % [data.get_instance_id(), (data as ArrayOccluder3D).vertices.size()]
	if data is LightmapGIData:
		return "%d:%d" % [data.get_instance_id(), (data as LightmapGIData).get_user_count()]
	return str(data.get_instance_id())

extends SceneTree
# Capture deterministic frames at the default beach. --video saves 264 frames.
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var world := preload("res://main.tscn").instantiate()
	root.add_child(world)
	for i in 1200:
		await physics_frame
		if world.spawned and world.jobs.is_empty() and world.pending.is_empty():
			break
	if not world.spawned:
		quit(1)
		return
	var ocean = world.get_node("Ocean")
	var player = world.get_node("Player")
	player.set_process_unhandled_input(false)
	player.set_flying(true)
	world.banner.hide()
	world.crew.info.hide()
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current=true
	camera.position=Vector3(99,1.35,111.8)
	camera.look_at(Vector3(93,.02,115.1))
	player.position=camera.position
	ocean.set_process(false)
	if not await compare_surface(ocean):
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://build/surf"))
	for frame in 20:
		await RenderingServer.frame_post_draw
	var video := OS.get_cmdline_user_args().has("--video")
	var first := 0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--from="):
			first=clampi(arg.trim_prefix("--from=").to_int(),0,263)
	var start := Time.get_ticks_usec()
	for frame in range(first,264):
		ocean.wave_clock=frame/30.
		ocean._process(0.)
		await RenderingServer.frame_post_draw
		if video or frame in [0,18,30,42,54,66,78,96,120,162,180,210,240,263]:
			var img := root.get_texture().get_image()
			if img.save_png("res://build/surf/%03d.png"%frame)!=OK:
				quit(1)
				return
	print("Surf cycle complete, mean frame ms including captures ",(Time.get_ticks_usec()-start)/(1000.*(264-first)))
	quit()

# Render the actual height function into an unlit 8-bit buffer. Compare with
# the swimmer sampler at 16 depths over two complete swash cycles.
func compare_surface(ocean: Node) -> bool:
	var viewport := SubViewport.new()
	viewport.size=Vector2i(256,16)
	viewport.disable_3d=true
	viewport.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var rect := ColorRect.new()
	rect.size=viewport.size
	var shader := Shader.new()
	shader.code="""
shader_type canvas_item;
#include "res://scenes/ocean/surf.gdshaderinc"
uniform float scale;
void fragment(){
	vec2 sample_id=floor(UV*vec2(256.,16.));
	float h=shore_surface(vec2(99.,112.),.2-sample_id.y*.15,sample_id.x*.06875,scale);
	COLOR=vec4(vec3(h+.3),1.);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader=shader
	mat.set_shader_parameter("scale",ocean.wave_height_scale)
	mat.set_shader_parameter("breaker_height",ocean.breaker_height)
	rect.material=mat
	viewport.add_child(rect)
	for frame in 4:
		await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	var error := 0.
	for y in 16:
		for x in 256:
			var expected: float=ocean.shore_surface(Vector2(99,112),.2-y*.15,x*.06875)
			error=maxf(error,absf(expected-(image.get_pixel(x,y).r-.3)))
	viewport.queue_free()
	print("4096 CPU/GPU surface samples, maximum error in metres ",error)
	return error<.004

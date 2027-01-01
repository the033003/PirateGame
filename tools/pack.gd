extends SceneTree

func _initialize() -> void:
	for preset in ["coast_sand_01","grass_ground","rock_face","bark_willow","forest_leaves_03"]:
		var path: String = "res://build/bake/"+preset+"_%s_512.png"
		var color := Image.load_from_file(path%"diff")
		var normal := Image.load_from_file(path%"nor_gl")
		var rough := Image.load_from_file(path%"rough")
		if not color or not normal or not rough:
			quit(1)
			return
		normal.convert(Image.FORMAT_RGB8)
		for y in 512:
			for x in 512:
				var pixel := normal.get_pixel(x,y)
				pixel.b = rough.get_pixel(x,y).r
				normal.set_pixel(x,y,pixel)
		if preset=="forest_leaves_03":
			color.resize(256,256,Image.INTERPOLATE_LANCZOS)
			normal.resize(256,256,Image.INTERPOLATE_LANCZOS)
		var dest: String = "res://textures/"+preset
		if color.save_png(dest+".png")!=OK or normal.save_png(dest+"_surface.png")!=OK:
			quit(1)
			return
	quit()

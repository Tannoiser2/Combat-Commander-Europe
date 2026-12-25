extends Node3D
## Prova a vista dei soldati animati: una fila con posture e animazioni diverse.
## Uso: godot --path godot res://tests/Soldati.tscn -- <file.png>

func _ready() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0, 1.0, 3.2)
	cam.rotation_degrees.x = -12
	cam.fov = 40
	add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.light_energy = 0.9
	add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.25, 0.27, 0.22)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.7, 0.7, 0.65)
	env.environment.ambient_light_energy = 0.6
	add_child(env)
	var specs := [["de", "kar98k", "piedi", Color(1, 1, 1)], ["de", "mg", "acc", Color(1, 1, 1)], ["de", "mp40", "prono", Color(0.8, 0.9, 0.74)],
		["us", "garand", "piedi", Color(1, 1, 1)], ["us", "bar", "acc", Color(0.86, 0.74, 0.52)], ["us", "garand", "piedi", Color(0.9, 0.82, 0.58)]]
	var all: Array = []
	for i in specs.size():
		var holder := Node3D.new()
		holder.scale = Vector3.ONE * 2.4
		holder.position = Vector3(-2.5 + i * 1.0, 0, 0)
		add_child(holder)
		var sd := Soldato3D.new()
		holder.add_child(sd)
		sd.prepara(specs[i][0], specs[i][1])
		if specs[i][3] != Color(1, 1, 1):
			sd.tinta(specs[i][3])
		all.append([sd, specs[i][2]])
	var tris := 0
	var m: Mesh = (all[0][0] as Soldato3D).corpo.mesh
	for s in m.get_surface_count():
		tris += m.surface_get_array_index_len(s) / 3
	print("TRIANGOLI per soldato: ", tris)
	var t0 := Time.get_ticks_msec() / 1000.0
	for f in 50:
		var now := Time.get_ticks_msec() / 1000.0
		for k in all.size():
			(all[k][0] as Soldato3D).aggiorna({ "ora": now, "nuovo": f == 0, "postura": all[k][1], "muove": k == 3 and f > 5, "sparo": (t0 + 0.6) if k == 0 else -1.0 })
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(OS.get_cmdline_user_args()[0])
	get_tree().quit(0)

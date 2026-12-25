extends Node
## Apre una scena e ne salva una schermata. Con «tutorial» avvia la partita
## guidata; con «regole» apre il regolamento alla pagina indicata.
## Uso: godot --path godot --resolution WxH res://tests/Shot.tscn -- <scena> <file.png> [tutorial|regole[:cap[:pag]]|pagine]

func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	var extra := String(a[2]) if a.size() > 2 else ""
	if extra == "tutorial":
		Game.start_tutorial()
	elif a[0].contains("Partita"):
		Game.start_new_game(Flow.AX, 1, 2, Game.Mode.VS_AI, 4242)
	var sc: Node = (load(String(a[0])) as PackedScene).instantiate()
	add_child(sc)
	await get_tree().create_timer(1.2).timeout
	if extra.begins_with("regole") and sc.get("rules") != null:
		var parts := extra.split(":")
		sc.rules.visible = true
		sc.rules.go(int(parts[1]) if parts.size() > 1 else 0, int(parts[2]) if parts.size() > 2 else 0)
		await get_tree().create_timer(0.4).timeout
	if extra == "pagine" and sc.get("rules") != null:
		# Controlla che ogni pagina del regolamento entri senza scorrere.
		sc.rules.visible = true
		var bad := 0
		for ci in sc.rules._chapters.size():
			for pi in (sc.rules._chapters[ci]["p"] as Array).size():
				sc.rules.go(ci, pi)
				for _k in 9:
					await get_tree().process_frame
				var over: float = sc.rules._text.get_content_height() - sc.rules._text.size.y
				var fs: int = sc.rules._text.get_theme_font_size("normal_font_size")
				if over > 2.0:
					bad += 1
					print("PAGINA TROPPO LUNGA: cap %d pag %d (+%d px, corpo %d)" % [ci, pi + 1, int(over), fs])
		print("PAGINE_RESULT: %s (%d fuori misura)" % ["PASS" if bad == 0 else "FAIL", bad])
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(String(a[1]))
	get_tree().quit(0)

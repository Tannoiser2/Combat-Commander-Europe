extends Node
## Misura la nuova IA (engine/Bot.gd) contro quella della v0.51 (tests/BotV1.gd):
## ogni scenario si gioca due volte con lo stesso seme, scambiando i lati, così
## il vantaggio dello scenario si compensa.
## Uso: godot --headless --path godot res://tests/Duello.tscn -- [scenari|all] [semi per scenario]

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var scen: Array = []
	if args.size() > 0 and args[0] != "all":
		for x in String(args[0]).split(","):
			scen.append(int(x))
	else:
		for i in range(1, 25):
			scen.append(i)
	var seeds := int(args[1]) if args.size() > 1 else 1
	var new_w := 0
	var old_w := 0
	var bad := 0
	var by_side := { Flow.AX: [0, 0], Flow.AL: [0, 0] }
	var by_role := { "difensore": [0, 0], "attaccante": [0, 0], "alla pari": [0, 0] }
	var t0 := Time.get_ticks_msec()
	for n in scen:
		var line := "Scenario %2d:" % n
		for g in seeds:
			for new_side: int in [Flow.AX, Flow.AL]:
				var w := _play(n, 5000 + n * 31 + g * 7, new_side)
				var role := "alla pari"
				if _def == new_side:
					role = "difensore"
				elif _def >= 0:
					role = "attaccante"
				if w >= 0:
					by_role[role][0 if w == new_side else 1] += 1
				if w == -2:
					bad += 1
					line += " ?"
				elif w == new_side:
					new_w += 1
					by_side[new_side][0] += 1
					line += " N"
				else:
					old_w += 1
					by_side[new_side][1] += 1
					line += " v"
		print(line)
	var tot := new_w + old_w
	print("Con l'Asse: nuova %d, vecchia %d · con gli Alleati: nuova %d, vecchia %d" % [
		by_side[Flow.AX][0], by_side[Flow.AX][1], by_side[Flow.AL][0], by_side[Flow.AL][1]])
	for k in by_role:
		print("Nuova IA da %s: vinte %d, perse %d" % [k, by_role[k][0], by_role[k][1]])
	print("DUELLO_RESULT: nuova IA %d, vecchia IA %d su %d partite (%.0f%%), %d non finite, %.0f s" % [
		new_w, old_w, tot, 100.0 * new_w / maxf(1.0, tot), bad, (Time.get_ticks_msec() - t0) / 1000.0])
	get_tree().quit(0)


var _def := -1

func _play(n: int, sd: int, new_side: int) -> int:
	var flow := Flow.new_game(n, Flow.AX, sd)
	_def = flow.s.defender_faction
	var bots := {}
	bots[new_side] = Bot.new(flow, 2, sd + 1)
	bots[flow.opp(new_side)] = BotV1.new(flow, 2, sd + 2)
	flow.start()
	var steps := 0
	while not flow.over and steps < 60000:
		if flow.pending.is_empty():
			return -2
		var i: int = bots[flow.pending["who"]].pick()
		flow.answer(i)
		flow.events.clear()
		steps += 1
	return flow.winner if flow.over else -2

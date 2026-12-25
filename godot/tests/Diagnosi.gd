extends Node
## Radiografia di una partita IA contro IA: che Ordini gioca ciascun lato, quanto
## scarta, quante unità perde, come finisce. Serve a capire dove l'IA sbaglia.
## Uso: godot --headless --path godot res://tests/Diagnosi.tscn -- <scenario> <seme> <asse:n|v> <alleati:n|v>

func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	var n := int(a[0]) if a.size() > 0 else 1
	var sd := int(a[1]) if a.size() > 1 else 1
	var kinds := [String(a[2]) if a.size() > 2 else "n", String(a[3]) if a.size() > 3 else "v"]
	var flow := Flow.new_game(n, Flow.AX, sd)
	var bots := {}
	for i in 2:
		var side: int = [Flow.AX, Flow.AL][i]
		bots[side] = Bot.new(flow, 2, sd + 1 + i) if kinds[i] == "n" else BotV1.new(flow, 2, sd + 1 + i)
	var st := { Flow.AX: {}, Flow.AL: {} }
	flow.start()
	var steps := 0
	var vp_log: Array = []
	var last_time := -1
	print("Scenario %d · Asse=%s (%s) Alleati=%s (%s) · difensore: %s · Tempo %d, Morte Subitanea %d" % [n,
		flow.side_name(Flow.AX), kinds[0], flow.side_name(Flow.AL), kinds[1],
		flow.side_name(flow.s.defender_faction) if flow.s.defender_faction >= 0 else "nessuno", flow.s.time_marker, flow.s.sudden_death_space])
	while not flow.over and steps < 60000 and not flow.pending.is_empty():
		var p := flow.pending
		var who: int = p["who"]
		var i: int = bots[who].pick()
		var o: Dictionary = p["options"][i]
		var key := String(p["kind"]) + ":" + String(o.get("id", ""))
		if p["kind"] == "turn" and o.get("id") == "order":
			key = "ORD " + String(Domain.ORDER_LABELS.get(flow.hand(who)[int(o["card"])].order, "?"))
		st[who][key] = int(st[who].get(key, 0)) + 1
		flow.answer(i)
		for ev in flow.events:
			var k := String(ev.get("kind", ""))
			if k in ["kill", "bad", "vp"]:
				pass
		flow.events.clear()
		if flow.s.time_marker != last_time:
			last_time = flow.s.time_marker
			vp_log.append("T%d:%+d" % [last_time, flow.s.vp_tracker])
		steps += 1
	for side: int in [Flow.AX, Flow.AL]:
		var keys: Array = st[side].keys()
		keys.sort()
		var parts: Array = []
		for k in keys:
			if String(k).begins_with("ORD") or k in ["turn:discard", "turn:end", "react:opfire_card", "react:opfire", "react:pass", "move:step", "move:stop", "move:smoke", "advance:hex", "advance:stay", "reroll:reroll", "fire_mods:plus2", "fire_mods:sustained"]:
				parts.append("%s=%d" % [k, int(st[side][k])])
		print("%s: %s" % [flow.side_name(side), "  ".join(parts)])
		print("   rimaste %d unità, perdite %d" % [flow.men(side).size(), int(flow.s.casualties[side])])
	print("PV nel tempo (positivo = Asse): ", " ".join(vp_log))
	var objs: Array = []
	for ob in flow.s.objectives:
		objs.append("Ob%d(%dPV)=%s" % [ob.id, ob.vp, flow.side_name(ob.controller) if ob.controller >= 0 else "-"])
	print("Obiettivi: ", " ".join(objs))
	print("FINE: vincono i %s al turno %d — %s" % [flow.side_name(flow.winner) if flow.over else "?", flow.turn_count, flow.end_reason])
	get_tree().quit(0)

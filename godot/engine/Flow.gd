## Motore di flusso di Combat Commander: Europe — «a decisioni».
##
## Tutta la partita è una sequenza di DECISIONI: ogni volta che un giocatore
## (umano o IA, non fa differenza) deve scegliere qualcosa, il motore si ferma
## con `pending` valorizzato:
##   { "who": lato, "kind": tipo, "title": testo-guida, "options": [ ... ] }
## e riparte quando qualcuno chiama `answer(indice)`. Le opzioni elencate sono
## SEMPRE e SOLO le mosse legali in quel momento: l'interfaccia le mostra
## (pedine, esagoni, carte, pulsanti) e l'IA sceglie fra le stesse identiche
## opzioni. Così nessuno dei due può fare una mossa fuori regolamento.
##
## Quello che succede (tiri, spostamenti, esiti) viene accodato in `events`,
## che l'interfaccia svuota per la cronaca e le animazioni.
##
## NOTA per chi pilota il motore: dopo `start()` e dopo ogni `answer()` il
## motore ha già corso fino alla decisione successiva (o alla fine partita);
## basta rileggere `pending`/`over`. Non rispondere MAI dall'interno di una
## callback del motore.
class_name Flow
extends RefCounted

const AX := Domain.Faction.GERMAN   ## lato Asse (slot «german» dello stato)
const AL := Domain.Faction.RUSSIAN  ## lato Alleati (slot «russian» dello stato)

signal _answered
signal _never

var s: GameState
var pending: Dictionary = {}
var events: Array = []
var over: bool = false
var winner: int = -1
var end_reason: String = ""

var orders_max: Dictionary = { AX: 2, AL: 2 }
var orders_done: int = 0
var gave_order: bool = false
var turn_count: int = 1

## Contesto dell'Ordine in corso, per le viste: quale Ordine, chi è stato attivato
## (e da quale comandante), chi ha già eseguito, chi sta agendo adesso.
var cur_order: int = -1
var cur_side: int = -1
var cur_leader: String = ""
var cur_group: Array = []
var cur_done: Array = []
var cur_unit: String = ""
var op_group: Array = []            ## unità attivate per il Fuoco di Opportunità in questa Mossa

var _answer: Dictionary = {}
var _pending_time: Array = []       ## lati che hanno innescato un avanzamento del Tempo
var _rng := RandomNumberGenerator.new()
var _moving_ids: Array = []         ## unità attualmente «attivate a Muovere»
var _opfire_ids: Array = []         ## unità attivate per il Fuoco di Opportunità in questa Mossa
var _team_seq: int = 0
var _cover_zero: bool = false       ## 11.6: l'attacco in corso azzera la copertura (Lanciafiamme, Molotov)
var _fire_from := Vector2i(-1, -1)  ## da dove parte il fuoco diretto in corso (per Muri e Siepi)
var setup_zone: Array = []          ## zona di schieramento del giocatore umano (se prevista)
var manual_setup: bool = false

## Limite di scarto per nazione (scheda riassuntiva del giocatore).
const DISCARD_LIMIT := {
	"german": 5, "russian": 3, "american": 6, "british": 4, "italian": 2, "french": 1,
}
const NATION_PLURAL := {
	"german": "Tedeschi", "russian": "Sovietici", "american": "Americani",
	"british": "Britannici", "italian": "Italiani", "french": "Francesi",
	"romanian": "Rumeni", "canadian": "Canadesi", "anzac": "ANZAC",
	"brazilian": "Brasiliani", "polish": "Polacchi", "yugoslav": "Jugoslavi",
}


# ═══ Avvio ═══════════════════════════════════════════════════════════════════

## Prepara una nuova partita sullo scenario indicato. `human` = lato del
## giocatore umano (AX/AL), usato solo per orientare lo schieramento automatico.
static func new_game(scenario_num: int, human: int = AX, seed_value: int = 0) -> Flow:
	var f := Flow.new()
	if seed_value != 0:
		f._rng.seed = seed_value
		seed(seed_value)
	else:
		f._rng.randomize()
	var st := GameState.new()
	st.human_faction = human
	if scenario_num <= 1 or not ScenarioLoader.setup(st, scenario_num):
		st.edge_mode = 1
		Scenario1.setup(st)
		st.scenario_number = 1
		st.scenario_name = "Fat Lipki"
		f.orders_max[AX] = int(Scenario1.SETUP["german_orders"])
		f.orders_max[AL] = int(Scenario1.SETUP["russian_orders"])
		st.defender_faction = -1
		st.active_faction = st.initiative_holder
	else:
		var e := ScenarioLoader.entry(scenario_num)
		f.orders_max[AX] = int(e.get("ordini_axis", 2))
		f.orders_max[AL] = int(e.get("ordini_allies", 2))
	f.setup_zone = st.setup_zone.duplicate()
	st.setup_zone = []
	f.s = st
	f._assign_carriers()
	for u in st.units.values():
		UnitChart.apply_broken_side(u, UnitChart.nation_code(f.nation(u.faction)))
	st.german_deck = Cards.build_deck(st.axis_nation)
	st.russian_deck = Cards.build_deck(st.allied_nation)
	f._shuffle(st.german_deck)
	f._shuffle(st.russian_deck)
	for side in [AX, AL]:
		for _i in st.hand_size_of(side):
			f.hand(side).append(f.deck(side).pop_back())
	f._opening_cards()
	f.update_objectives()
	return f


## Avvia (o riprende) il ciclo dei turni. Ritorna appena c'è la prima decisione.
func start() -> void:
	say("[b]Scenario %d — %s[/b]" % [s.scenario_number, s.scenario_name], "turn")
	_run()


func _run() -> void:
	if manual_setup and not setup_zone.is_empty():
		await _setup(s.human_faction)
	while not over:
		await _turn(s.active_faction)
		if over:
			return
		s.active_faction = opp(s.active_faction)
		turn_count += 1
		s.turn_number = turn_count


## Schieramento iniziale del giocatore: può spostare le sue unità dentro la
## zona prevista dalla scheda, farle ridisporre in automatico, o confermare.
func _setup(f: int) -> void:
	say("Schieramento dei %s: disponi le tue unità nella zona evidenziata." % side_name(f), "turn", { "who": f })
	while not over:
		var opts: Array = []
		for u in men(f):
			opts.append({ "id": "unit", "unit": u.id, "label": "Sposta %s" % uname(u) })
		opts.append({ "id": "auto", "label": "Ridisponi tutto in automatico" })
		opts.append({ "id": "confirm", "label": "Pronto: inizia la partita" })
		var a := await ask(f, "setup", "SCHIERAMENTO · tocca una tua unità per spostarla dentro la zona, oppure conferma lo schieramento proposto.", opts, {})
		match String(a.get("id", "confirm")):
			"auto":
				s.setup_zone = setup_zone.duplicate()
				ScenarioLoader.auto_deploy_human(s)
				s.setup_zone = []
				_refit_weapons(f)
			"unit":
				var u: Unit = s.unit_by_id(String(a["unit"]))
				var o2: Array = []
				for h: Vector2i in setup_zone:
					var hd: GameState.HexData = s.hex_at(h.x, h.y)
					if hd == null or int(Domain.TERRAIN_MOVE_COST.get(hd.terrain, 1)) >= 99 or h == u.pos():
						continue
					if s.soldier_icons_at(h.x, h.y) + u.soldier_icons() <= 7 and not enemy_in(h, f):
						o2.append({ "id": "hex", "hex": h, "label": lbl(h) })
				o2.append({ "id": "no", "label": "Lascia %s dov'è" % u.unit_name })
				var b := await ask(f, "setup_place", "SCHIERAMENTO · tocca l'esagono della zona in cui mettere %s." % u.unit_name, o2, { "unit": u.id })
				if b.get("id") == "hex":
					s.set_unit_pos(u, b["hex"].x, b["hex"].y)
			_:
				break
	update_objectives()
	events.clear()
	say("[b]Scenario %d — %s[/b]: schieramento completato." % [s.scenario_number, s.scenario_name], "turn")


func _refit_weapons(f: int) -> void:
	for w in s.units.values():
		if w.is_weapon() and w.faction == f and w.carrier_id != "":
			var c: Unit = s.unit_by_id(w.carrier_id)
			if c != null:
				w.q = c.q
				w.r = c.r


## Risponde alla decisione in sospeso scegliendo l'opzione `index`.
func answer(index: int) -> void:
	if pending.is_empty():
		return
	var opts: Array = pending["options"]
	if index < 0 or index >= opts.size():
		return
	_answer = opts[index]
	pending = {}
	_answered.emit()


## Chiede una decisione a `who`. Se la partita è finita il flusso resta sospeso
## per sempre (niente più regole da eseguire).
func ask(who: int, kind: String, title: String, options: Array, extra: Dictionary = {}) -> Dictionary:
	if over:
		await _never
	for o in options:
		if o.has("label"):
			o["label"] = Glossario.vista(String(o["label"]))
	pending = { "who": who, "kind": kind, "title": Glossario.vista(title), "options": options }
	pending.merge(extra)
	await _answered
	if over:
		await _never
	return _answer


# ═══ Utilità di base ═════════════════════════════════════════════════════════

func opp(f: int) -> int:
	return AL if f == AX else AX

func nation(f: int) -> String:
	return s.axis_nation if f == AX else s.allied_nation

func side_name(f: int) -> String:
	return String(NATION_PLURAL.get(nation(f), "Asse" if f == AX else "Alleati"))

func hand(f: int) -> Array[Card]:
	return s.german_hand if f == AX else s.russian_hand

func deck(f: int) -> Array[Card]:
	return s.german_deck if f == AX else s.russian_deck

func pile(f: int) -> Array[Card]:
	return s.german_discard if f == AX else s.russian_discard

func discard_limit(f: int) -> int:
	return int(DISCARD_LIMIT.get(Cards.DECK_FILE.get(nation(f), "german"), 4))

func is_defender(f: int) -> bool:
	return s.defender_faction == f

func lbl(h: Vector2i) -> String:
	return Domain.qr_to_label(h.x, h.y)

func uname(u: Unit) -> String:
	return "%s (%s)" % [u.unit_name, Domain.qr_to_label(u.q, u.r)]

func in_map(h: Vector2i) -> bool:
	return h.x >= 0 and h.x < s.map_cols and h.y >= 0 and h.y < s.map_rows

## Il bordo amico di `f` è in alto?
func _top(f: int) -> bool:
	return (f == AL) == (s.edge_mode == 1)


## Distanza (in mezze righe o colonne) dell'esagono dal bordo amico di `f`.
func edge_dist(f: int, h: Vector2i) -> int:
	if s.edge_mode == 0:
		return (s.map_cols - 1 - h.x) if f == AX else h.x
	var y2 := 2 * h.y + (h.x & 1)
	return y2 if _top(f) else (2 * (s.map_rows - 1) + 1) - y2


## L'esagono tocca il bordo amico di `f`?
func at_edge(f: int, h: Vector2i) -> bool:
	if s.edge_mode == 0:
		return h.x == (s.map_cols - 1 if f == AX else 0)
	return h.y == (0 if _top(f) else s.map_rows - 1)


func edge_hexes(f: int) -> Array:
	var out: Array = []
	for q in s.map_cols:
		for r in s.map_rows:
			if at_edge(f, Vector2i(q, r)):
				out.append(Vector2i(q, r))
	return out


func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var t: Variant = arr[i]
		arr[i] = arr[j]
		arr[j] = t


## Accoda un evento di cronaca. `kind` colora la riga; `data` porta i dettagli
## utili alle animazioni (es. from/to di un fuoco).
func say(text: String, kind: String = "", data: Dictionary = {}) -> void:
	text = Glossario.vista(text)
	var ev := { "text": text, "kind": kind }
	ev.merge(data)
	events.append(ev)
	s.add_log(text, "", kind)


func add_vp(f: int, n: int, why: String = "") -> void:
	if n == 0:
		return
	s.bonus_vp += n if f == AX else -n
	update_objectives()
	say("%s: %+d PV%s." % [side_name(f), n, (" (" + why + ")") if why != "" else ""], "vp")


## Bilancia PV dal punto di vista del lato `f` (positiva = `f` è avanti).
func vp_for(f: int) -> int:
	return s.vp_tracker if f == AX else -s.vp_tracker


func men(f: int) -> Array[Unit]:
	return s.men_of(f)


func radio_of(f: int) -> Unit:
	for u in s.units.values():
		if u.faction == f and u.is_weapon() and u.unit_name.contains("Radio"):
			return u
	return null


func is_radio(u: Unit) -> bool:
	return u.is_weapon() and u.unit_name.contains("Radio")


func _assign_carriers() -> void:
	for w in s.units.values():
		if not w.is_weapon() or w.carrier_id != "" or is_radio(w):
			continue
		var best: Unit = null
		var best_d := 1 << 30
		for m in s.units.values():
			if not m.is_man() or m.faction != w.faction or s.weapon_carried_by(m.id) != null:
				continue
			var d := HexGrid.distance(w.q, w.r, m.q, m.r) * 2 + (1 if m.is_leader() else 0)
			if d < best_d:
				best_d = d
				best = m
		if best != null:
			w.q = best.q
			w.r = best.r
			w.carrier_id = best.id


func _opening_cards() -> void:
	for pair in [[AX, "axis"], [AL, "allies"]]:
		var f: int = pair[0]
		for code in ScenarioEffects.opening_cards(s.scenario_number, String(pair[1])):
			var parts := String(code).split("-")
			var num := int(parts[parts.size() - 1])
			var d := deck(f)
			for i in d.size():
				if int(d[i].number) == num:
					hand(f).append(d[i])
					d.remove_at(i)
					break


# ═══ Carte e dadi ════════════════════════════════════════════════════════════

## Pesca la carta in cima al mazzo di `f` (va negli scarti). Se era l'ultima,
## scatta un avanzamento del Tempo (6.1.2), elaborato al primo punto sicuro.
func draw_card(f: int) -> Card:
	var d := deck(f)
	if d.is_empty():
		_reshuffle(f)
	if d.is_empty():
		return null
	var c: Card = d.pop_back()
	pile(f).append(c)
	if d.is_empty() and not _pending_time.has(f):
		_pending_time.append(f)
		say("%s: mazzo esaurito — il Tempo avanzerà." % side_name(f), "time")
	return c


func _reshuffle(f: int) -> void:
	var d := deck(f)
	d.append_array(pile(f))
	pile(f).clear()
	_shuffle(d)


func _discard_from_hand(f: int, card: Card) -> void:
	hand(f).erase(card)
	pile(f).append(card)


func find_action(f: int, action_name: String) -> Card:
	for c in hand(f):
		if c.action_name == action_name:
			return c
	return null


func find_order(f: int, order: int) -> Card:
	for c in hand(f):
		if c.order == order:
			return c
	return null


## Tiro di dadi di `f` (= carta pescata dal suo mazzo). `judge` riceve la somma
## (o il prodotto se `product`) e restituisce il lato SFAVORITO da quel risultato
## (-1 se a nessuno importa): se quel lato ha la carta Iniziativa può far
## ripetere il tiro cedendola (9.1). Gli inneschi della carta (Tempo!, Cecchino,
## Evento, Inceppamento) si applicano solo al tiro definitivo.
## Restituisce { "a": dado bianco, "b": dado rosso, "sum": totale, "card": Card }.
func roll(f: int, what: String, judge: Callable = Callable(), ctx: Dictionary = {}) -> Dictionary:
	var product: bool = ctx.get("product", false)
	var res := {}
	while true:
		var c := draw_card(f)
		var a := c.dice_white if c != null else _rng.randi_range(1, 6)
		var b := c.dice_red if c != null else _rng.randi_range(1, 6)
		var total := a * b if product else a + b
		res = { "a": a, "b": b, "sum": total, "card": c }
		say("%s tira per %s: [b]%d%s%d = %d[/b]%s" % [
			side_name(f), what, a, "×" if product else "+", b, total, _trigger_tag(c, ctx)],
			"roll", { "dice": [a, b], "who": f })
		if over:
			return res
		var holder := s.initiative_holder
		var unhappy: int = judge.call(total) if judge.is_valid() else -1
		if unhappy != holder:
			break
		var okc := 0
		for da in range(1, 7):
			for db in range(1, 7):
				if int(judge.call(da * db if product else da + db)) != holder:
					okc += 1
		var ans := await ask(holder, "reroll",
			"Hai la carta Iniziativa: vuoi far RIPETERE questo tiro (%s: %d)? La carta passa all'avversario." % [what, total],
			[{ "id": "keep", "label": "Tieni il tiro" }, { "id": "reroll", "label": "Ripeti il tiro (cedi l'Iniziativa)" }],
			{ "roll": res, "what": what, "p_ok": okc / 36.0, "stake": float(ctx.get("stake", 1.0)) })
		if ans.get("id", "keep") != "reroll":
			break
		s.initiative_holder = opp(holder)
		say("[b]%s usa l'Iniziativa[/b]: il tiro è annullato e si ripete. L'Iniziativa passa a %s." % [
			side_name(holder), side_name(opp(holder))], "init")
	if not ctx.get("no_trigger", false):
		await _apply_trigger(res["card"], f, ctx)
	return res


func _trigger_tag(c: Card, ctx: Dictionary) -> String:
	if c == null or ctx.get("no_trigger", false):
		return ""
	match String(c.consequence):
		"time": return "  [color=#e0b040]TEMPO![/color]"
		"sniper": return "  [color=#e06060]CECCHINO![/color]"
		"event": return "  [color=#70b0e0]EVENTO![/color]"
		"jam":
			return "  [color=#e08040]INCEPPAMENTO![/color]" if ctx.get("fire_weapons", null) != null else ""
	return ""


func _apply_trigger(c: Card, f: int, ctx: Dictionary) -> void:
	if c == null or over:
		return
	match String(c.consequence):
		"time":
			if not _pending_time.has(f):
				_pending_time.append(f)
		"sniper":
			await _sniper(f)
		"event":
			await _event(f)
		"jam":
			if ctx.has("fire_weapons"):
				for w: Unit in ctx["fire_weapons"]:
					_break_weapon(w, "Inceppamento")
	await _process_time()


func _break_weapon(w: Unit, why: String) -> void:
	if w == null or not s.units.has(w.id):
		return
	if w.efficient:
		w.efficient = false
		say("%s: %s si guasta." % [why, w.unit_name], "bad")
	else:
		s.units.erase(w.id)
		say("%s: %s, già guasta, è eliminata." % [why, w.unit_name], "bad")


## Esagono Casuale: si rivela la carta successiva e si legge il suo esagono.
func random_hex(f: int) -> Vector2i:
	var c := draw_card(f)
	if c == null:
		return Vector2i(_rng.randi_range(0, s.map_cols - 1), _rng.randi_range(0, s.map_rows - 1))
	var h := Domain.label_to_qr(c.random_hex_label)
	if not in_map(h):
		h = Vector2i(clampi(h.x, 0, s.map_cols - 1), clampi(h.y, 0, s.map_rows - 1))
	_check_broken_weapons(c.random_hex_label)
	return h


## 11.4: a ogni Esagono Casuale il suo NUMERO si confronta con ogni arma guasta:
## nei valori bassi (campo «Fix») torna efficiente, in quelli alti («Elim») è
## eliminata, altrimenti resta guasta.
func _check_broken_weapons(label: String) -> void:
	var n := int(label.substr(1)) if label.length() >= 2 else 0
	if n <= 0:
		return
	for w in s.units.values().duplicate():
		if not w.is_weapon() or w.efficient or is_radio(w):
			continue
		if n <= w.fix_n:
			w.efficient = true
			say("Esagono casuale %s: %s viene [b]riparata[/b]." % [label, w.unit_name], "good", { "unit": w.carrier_id })
		elif n > 10 - w.elim_n:
			s.units.erase(w.id)
			s.graves.append(w)
			say("Esagono casuale %s: %s, guasta, è [b]eliminata[/b]." % [label, w.unit_name], "bad", { "unit": w.carrier_id })


## Tipo di arma speciale (11.6): "flame", "satchel", "molotov" oppure "".
func special_kind(p: Unit) -> String:
	if p == null or not p.is_weapon():
		return ""
	var n := p.unit_name
	if n.contains("Flame") or n.contains("Lanciafiamme"):
		return "flame"
	if n.contains("Satchel") or n.contains("Carica"):
		return "satchel"
	if n.contains("Molotov"):
		return "molotov"
	return ""


const SMOKE_CUP := [1, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 5, 6, 6, 7, 7, 8, 9, 10]

## Mette un segnalino Fumo pescato a caso (T94); se c'è già fumo resta il valore
## più alto (8.1.4). Ritorna il valore pescato.
func place_smoke(h: Vector2i) -> int:
	var hd: GameState.HexData = s.hex_at(h.x, h.y)
	if hd == null:
		return 0
	var v := int(SMOKE_CUP[_rng.randi_range(0, SMOKE_CUP.size() - 1)])
	hd.smoke = maxi(HexGrid.smoke_of(hd), v)
	hd.has_smoke = true
	return v


## Valore «a spanne» di ciò che c'è in gioco in un esagono (per chi decide se
## spendere la carta Iniziativa).
func stake_at(h: Vector2i, side: int = -1) -> float:
	var v := 0.0
	for m in s.men_at(h.x, h.y):
		if side == -1 or m.faction == side:
			v += stake_of(m)
	return v


func stake_of(m: Unit) -> float:
	var v := 3.0 if m.is_leader() else (1.0 if m.type == Domain.UnitType.TEAM else 2.0)
	return v * (1.5 if not m.efficient else 1.0)


func _sniper(f: int) -> void:
	var h := random_hex(f)
	var cands: Array = []
	for u in s.units.values():
		if u.is_man() and u.faction != f and HexGrid.distance(h.x, h.y, u.q, u.r) <= 1:
			cands.append(u)
	if cands.is_empty():
		say("Cecchino in %s: nessun nemico a tiro." % lbl(h), "fate", { "hex": h })
		return
	var opts: Array = []
	for u: Unit in cands:
		opts.append({ "id": "unit", "unit": u.id, "label": uname(u) })
	opts.append({ "id": "none", "label": "Non colpire nessuno" })
	var a := await ask(f, "sniper", "CECCHINO in %s: scegli un'unità nemica nell'esagono o adiacente da ROMPERE." % lbl(h), opts, { "hex": h })
	if a.get("id") == "unit":
		var v: Unit = s.unit_by_id(a["unit"])
		say("[b]Cecchino![/b] %s viene colpita." % uname(v), "fate", { "hex": h })
		await hit(v, "Cecchino")
		check_end()


func _event(f: int) -> void:
	var c := draw_card(f)
	if c == null:
		return
	say("[b]Evento — %s[/b] (per %s)" % [c.event_name.capitalize(), side_name(f)], "fate")
	if await _event_native(c, f):
		check_end()
		return
	var before := s.units.size()
	if c.event_name in ["SUPPORTO AEREO", "MACERIE", "SHOCK DA COMBATTIMENTO", "MALFUNZIONAMENTO", "COMMISSARIO", "POLVERE", "INCENDIO"]:
		_check_broken_weapons(c.random_hex_label)
	for line in Events.fire(s, c, f):
		say("   " + String(line), "fate")
	# Unità create dagli eventi (Eroe, Soldato semplice): dotale del lato rotto.
	if s.units.size() != before:
		for u in s.units.values():
			UnitChart.apply_broken_side(u, UnitChart.nation_code(nation(u.faction)))
	update_objectives()
	check_end()


# ═══ Unità: colpi, eliminazioni, vittoria ════════════════════════════════════

## Morale corrente ai fini di un tiro di difesa / recupero / rotta: lato
## corrente + Comando del leader nello stesso esagono − soppressione − filo.
func morale_of(u: Unit) -> int:
	return u.morale + Rules.unit_command_bonus(s, u) - (1 if u.suppressed else 0) - Rules.wire_penalty(s, u) + (1 if u.veteran else 0)


## L'unità «si rompe» (3.2): efficiente → rotta; già rotta → eliminata.
## Una Squadra può salvarsi con Ferite Leggere (A36).
func hit(u: Unit, why: String = "") -> void:
	if u == null or not s.units.has(u.id):
		return
	if u.type == Domain.UnitType.SQUAD:
		var c := find_action(u.faction, "FERITE LEGGERE")
		if c != null:
			var a := await ask(u.faction, "light_wounds",
				"%s sta per %s: giochi FERITE LEGGERE? (perdi 1 PV; la Squadra diventa un Team %s)" % [
					uname(u), "rompersi" if u.efficient else "essere ELIMINATA",
					"efficiente" if u.efficient else "rotto"],
				[{ "id": "play", "card": hand(u.faction).find(c), "label": "Gioca Ferite Leggere" },
				 { "id": "no", "label": "No" }], { "unit": u.id })
			if a.get("id") == "play":
				_discard_from_hand(u.faction, c)
				_light_wounds(u)
				return
	if u.efficient:
		u.efficient = false
		say("%s è [b]rotta[/b]%s." % [uname(u), (" — " + why) if why != "" else ""], "bad", { "unit": u.id, "fx": "break" })
	else:
		kill(u, why)


func _light_wounds(sq: Unit) -> void:
	add_vp(sq.faction, -1, "Ferite Leggere")
	var t := make_team(sq.faction, "Elite" if sq.unit_class == Domain.UnitClass.ELITE else "Line", sq.q, sq.r)
	t.activated = sq.activated
	t.suppressed = sq.suppressed
	t.veteran = sq.veteran
	if not sq.efficient:
		t.efficient = false
	var w := s.weapon_carried_by(sq.id)
	if w != null:
		w.carrier_id = t.id
	s.units.erase(sq.id)
	if _moving_ids.has(sq.id):
		_moving_ids.append(t.id)
	say("Ferite Leggere: %s si riduce a un Team." % uname(sq), "good", { "unit": t.id })


func make_team(f: int, quality: String, q: int, r: int) -> Unit:
	_team_seq += 1
	var nat := UnitChart.nation_code(nation(f))
	var id := "T-%s-%d" % [Domain.FACTION_SHORT.get(f, "U"), _team_seq]
	var t := UnitChart.build_unit(id, f, "%s Team" % quality, q, r, nat)
	var chart: Dictionary = UnitChart._data().get("units", {}).get(nat, {})
	var st: Dictionary = chart.get("Team " + quality, {})
	if not st.is_empty():
		t.fp = int(st.get("fp", t.fp)); t.fp_boxed = bool(st.get("fp_boxed", false))
		t.range = int(st.get("range", t.range)); t.range_boxed = bool(st.get("range_boxed", false))
		t.move = int(st.get("move", t.move)); t.morale = int(st.get("morale", t.morale))
	t.type = Domain.UnitType.TEAM
	t.q = q
	t.r = r
	UnitChart.apply_broken_side(t, nat)
	s.units[id] = t
	return t


func kill(u: Unit, why: String = "") -> void:
	if u == null or not s.units.has(u.id):
		return
	var v := GameState.elimination_vp(u) * (2 if s.chit_double_elim else 1)
	say("%s è [b]ELIMINATA[/b]%s%s." % [uname(u), (" — " + why) if why != "" else "",
		(" (+%d PV a %s)" % [v, side_name(opp(u.faction))]) if v > 0 else ""],
		"kill", { "unit": u.id, "fx": "kill", "hex": u.pos() })
	s.eliminate_unit(u.id)
	update_objectives()


## Controllo «appiccicoso» degli obiettivi (7.3.1) e bilancia PV pubblica.
func update_objectives() -> void:
	var bal := 0
	for obj in s.objectives:
		var ax := 0
		var al := 0
		for u in s.men_at(obj.q, obj.r):
			if u.faction == AX:
				ax += 1
			else:
				al += 1
		var before := obj.controller
		if ax > 0 and al == 0:
			obj.controller = AX
		elif al > 0 and ax == 0:
			obj.controller = AL
		if obj.controller != before and not events.is_empty():
			say("Obiettivo %d: ora controllato da %s." % [obj.id, side_name(obj.controller)], "vp", { "hex": Vector2i(obj.q, obj.r) })
		if obj.controller == AX:
			bal += obj.vp
		elif obj.controller == AL:
			bal -= obj.vp
	s.vp_tracker = bal + s.bonus_vp


## Resa e annientamento (6.3.1). Da chiamare dopo ogni perdita.
func check_end() -> void:
	if over:
		return
	var ax_lost := s.has_surrendered(AX) or s.men_of(AX).is_empty()
	var al_lost := s.has_surrendered(AL) or s.men_of(AL).is_empty()
	if not (ax_lost or al_lost):
		return
	if ax_lost and al_lost:
		_finish(s.initiative_holder, "Entrambi i lati sono crollati: decide la carta Iniziativa.")
	elif ax_lost:
		_finish(AL, "%s: %s." % [side_name(AX), "resa (troppe perdite)" if s.has_surrendered(AX) else "nessuna unità rimasta"])
	else:
		_finish(AX, "%s: %s." % [side_name(AL), "resa (troppe perdite)" if s.has_surrendered(AL) else "nessuna unità rimasta"])


func _finish_on_points(why: String) -> void:
	update_objectives()
	for line in ObjectiveChits.reveal_all(s):
		say(String(line), "vp")
	update_objectives()
	var w := s.initiative_holder
	if s.vp_tracker > 0:
		w = AX
	elif s.vp_tracker < 0:
		w = AL
	_finish(w, "%s Punti Vittoria finali: %d a favore di %s%s." % [why, absi(s.vp_tracker), side_name(w),
		" (parità: decide l'Iniziativa)" if s.vp_tracker == 0 else ""])


func _finish(w: int, why: String) -> void:
	if over:
		return
	over = true
	winner = w
	end_reason = why
	pending = {}
	s.phase = Domain.Phase.GAME_OVER
	say("[b]FINE PARTITA — vincono i %s.[/b] %s" % [side_name(w), why], "end")


# ═══ Turno ═══════════════════════════════════════════════════════════════════

func _turn(f: int) -> void:
	for u in s.units.values():
		u.activated = false
	s.rally_used.clear()
	_opfire_ids.clear()
	_moving_ids.clear()
	orders_done = 0
	say("[b]Turno %d — tocca ai %s[/b] (fino a %d Ordini)" % [turn_count, side_name(f), int(orders_max[f])], "turn", { "who": f })
	while not over:
		var opts: Array = []
		var blocked := {}
		var h := hand(f)
		for i in h.size():
			var why := "Hai già dato tutti gli Ordini del turno." if orders_done >= int(orders_max[f]) else order_block(f, h[i])
			if why == "":
				opts.append({ "id": "order", "card": i, "label": "Ordine: %s" % Domain.ORDER_LABELS.get(h[i].order, "?") })
			else:
				blocked[i] = why
		if orders_done == 0:
			opts.append({ "id": "discard", "label": "Scarta carte (al posto degli Ordini)" })
		opts.append({ "id": "end", "label": "Fine turno" if orders_done > 0 else "Passa senza scartare" })
		var a := await ask(f, "turn",
			"Gioca una carta come ORDINE (%d di %d usati), oppure termina il turno." % [orders_done, int(orders_max[f])]
			if orders_done > 0 else
			"Il tuo turno: gioca una carta come ORDINE (fino a %d), oppure scarta." % int(orders_max[f]),
			opts, { "blocked": blocked })
		match String(a.get("id", "end")):
			"order":
				var c: Card = hand(f)[int(a["card"])]
				await _play_order(f, c)
				orders_done += 1
			"discard":
				await _discard_turn(f)
				break
			_:
				break
	if over:
		return
	await _overstack(f)
	await _overstack(opp(f))
	check_end()
	await _refill(f)


## Motivo per cui la carta NON può essere giocata come Ordine ora ("" = può).
func order_block(f: int, c: Card) -> String:
	match c.order:
		Domain.OrderType.PASS:
			return "Ordini Contraddittori: questa carta non vale come Ordine."
		Domain.OrderType.MOVE, Domain.OrderType.FIRE, Domain.OrderType.ADVANCE:
			if activation_options(f, c.order).is_empty():
				match c.order:
					Domain.OrderType.FIRE: return "Nessuna tua unità non ancora attivata ha un nemico in vista e a tiro."
					Domain.OrderType.MOVE: return "Nessuna tua unità non ancora attivata può muovere."
					_: return "Nessuna tua unità non ancora attivata può avanzare."
		Domain.OrderType.RECOVER:
			if s.rally_used.has(f):
				return "Sei già stato attivato per un Recupero o una Ritirata in questo turno."
			if s.broken_men_of(f).is_empty() and s.suppressed_men_of(f).is_empty():
				return "Non hai unità rotte o soppresse."
		Domain.OrderType.ROUT:
			if _rout_targets(f).is_empty():
				return "Nessun giocatore con unità rotte può essere bersaglio della Ritirata."
		Domain.OrderType.ARTY:
			var r := radio_of(f)
			if r == null:
				return "Non hai una Radio in gioco."
			if r.efficient and _spotters(f).is_empty():
				return "Serve un comandante efficiente non ancora attivato che faccia da osservatore."
		Domain.OrderType.ARTY_DENIED:
			if radio_of(opp(f)) == null:
				return "Il nemico non ha una Radio in gioco."
	return ""


func _play_order(f: int, c: Card) -> void:
	_discard_from_hand(f, c)
	say("[b]%s: ordine di %s[/b]" % [side_name(f), String(Domain.ORDER_LABELS.get(c.order, "?")).to_upper()], "order", { "card": c, "who": f })
	cur_order = c.order
	cur_side = f
	cur_leader = ""
	cur_group = []
	cur_done = []
	cur_unit = ""
	op_group = []
	match c.order:
		Domain.OrderType.MOVE: await _order_move(f)
		Domain.OrderType.FIRE: await _order_fire(f)
		Domain.OrderType.ADVANCE: await _order_advance(f)
		Domain.OrderType.RECOVER: await _order_recover(f)
		Domain.OrderType.ROUT: await _order_rout(f)
		Domain.OrderType.ARTY: await _order_artillery(f)
		Domain.OrderType.ARTY_DENIED: _order_arty_denied(f)
	if over:
		return
	await _melees(f)
	for hu in s.units.values():
		if hu.hero:
			hu.activated = false   # E58.1: un Eroe può essere attivato più volte nel turno
	cur_order = -1
	cur_group = []
	cur_done = []
	cur_unit = ""
	cur_leader = ""
	op_group = []
	update_objectives()
	check_end()
	await _process_time()


func _discard_turn(f: int) -> void:
	var limit := discard_limit(f)
	var sel: Array = []
	while true:
		var opts: Array = []
		var h := hand(f)
		for i in h.size():
			if sel.has(i) or sel.size() < limit:
				opts.append({ "id": "toggle", "card": i, "on": sel.has(i), "label": "%s carta %d" % ["Tieni" if sel.has(i) else "Scarta", i + 1] })
		opts.append({ "id": "confirm", "label": "Conferma: scarta %d carte" % sel.size() })
		var a := await ask(f, "discard", "Scegli le carte da scartare (massimo %d per i %s), poi conferma." % [limit, side_name(f)],
			opts, { "selected_cards": sel.duplicate() })
		if a.get("id") == "toggle":
			var i := int(a["card"])
			if sel.has(i):
				sel.erase(i)
			else:
				sel.append(i)
		else:
			break
	var cards: Array = []
	for i in sel:
		cards.append(hand(f)[i])
	for c: Card in cards:
		_discard_from_hand(f, c)
	say("%s passano e scartano %d carte." % [side_name(f), cards.size()], "order", { "who": f })
	if cards.is_empty():
		return
	# Reazioni dell'avversario allo scarto: Unità Nascosta (A35.4), Demolizioni (A31).
	var d := opp(f)
	await _hidden_unit(d)
	var dc := find_action(d, "DEMOLIZIONI")
	if dc != null:
		var hexes: Array = []
		for u in men(d):
			var hd: GameState.HexData = s.hex_at(u.q, u.r)
			if hd != null and (hd.has_foxhole or hd.fortification != Domain.Fort.NONE) and not hexes.has(u.pos()):
				hexes.append(u.pos())
		if not hexes.is_empty():
			var opts: Array = []
			for hx: Vector2i in hexes:
				opts.append({ "id": "hex", "hex": hx, "label": "Demolisci la fortificazione in %s" % lbl(hx) })
			opts.append({ "id": "no", "label": "Non giocare Demolizioni" })
			var a := await ask(d, "demolitions", "L'avversario ha scartato: puoi giocare DEMOLIZIONI su una fortificazione in un esagono con una tua unità.", opts, { "card": hand(d).find(dc) })
			if a.get("id") == "hex":
				_discard_from_hand(d, dc)
				var hd2: GameState.HexData = s.hex_at(a["hex"].x, a["hex"].y)
				hd2.has_foxhole = false
				hd2.fortification = Domain.Fort.NONE
				say("Demolizioni: fortificazione in %s eliminata." % lbl(a["hex"]), "order", { "hex": a["hex"] })


# ═══ Tabelle di Supporto ═════════════════════════════════════════════════════

const SUPPORT_PATH := "res://assets/scenarios/support_tables.json"
static var _support: Dictionary = {}


static func support_data() -> Dictionary:
	if _support.is_empty():
		var fa := FileAccess.open(SUPPORT_PATH, FileAccess.READ)
		if fa != null:
			var d: Variant = JSON.parse_string(fa.get_as_text())
			if d is Dictionary:
				_support = d
	return _support


func scenario_year() -> int:
	return int(ScenarioLoader.entry(s.scenario_number).get("anno", 1943))


## Voci della Tabella di Supporto della nazione di `f` nella colonna `roll`,
## disponibili nell'anno dello scenario.
func support_items(f: int, roll_sum: int, with_radio: bool) -> Array:
	var out: Array = []
	var year := scenario_year()
	for it: Dictionary in support_data().get(UnitChart.nation_code(nation(f)), []):
		if String(it.get("tipo", "")) == "radio" and not with_radio:
			continue
		for span in (it.get("col", {}) as Dictionary).get(str(roll_sum), []):
			if year >= int(span[0]) and year <= int(span[1]):
				out.append(it)
				break
	return out


## Tira sulla Tabella di Supporto e fa scegliere una voce. {} se non c'è nulla.
func _support_roll(f: int, why: String, with_radio: bool) -> Dictionary:
	var r := await roll(f, "la Tabella di Supporto (%s)" % why, Callable(), { "no_trigger": true })
	if over:
		return {}
	var items := support_items(f, int(r["sum"]), with_radio)
	if items.is_empty():
		say("   Tabella di Supporto, colonna %d: niente di disponibile nel %d." % [int(r["sum"]), scenario_year()], "fate")
		return {}
	if items.size() == 1:
		return items[0]
	var o: Array = []
	for it: Dictionary in items:
		o.append({ "id": "item", "item": it, "label": String(it["nome"]) })
	var a := await ask(f, "support", "TABELLA DI SUPPORTO · colonna %d, anno %d: scegli che cosa ricevere." % [int(r["sum"]), scenario_year()], o, {})
	return a.get("item", items[0])


## Crea in `h` l'unità (con la sua arma) descritta da una voce di supporto.
func _spawn_support(f: int, it: Dictionary, h: Vector2i) -> Unit:
	var nat := UnitChart.nation_code(nation(f))
	_team_seq += 1
	var id := "S-%s-%d" % [Domain.FACTION_SHORT.get(f, "U"), _team_seq]
	var u: Unit
	if String(it["tipo"]) == "team" and String(it["unita"]) != "Weapon Team":
		u = make_team(f, "Elite", h.x, h.y)
	else:
		u = UnitChart.build_unit(id, f, String(it["unita"]), h.x, h.y, nat)
		s.units[id] = u
		UnitChart.apply_broken_side(u, nat)
	var wl := String(it.get("arma", ""))
	if wl != "":
		var w: Unit
		if wl == "Flamethrower" or wl == "Satchel Charge":
			w = UnitChart._mk(id + "-W", f, Domain.UnitType.WEAPON, Domain.UnitClass.MG,
				"Lanciafiamme" if wl == "Flamethrower" else "Carica esplosiva")
			w.fp = 11 if wl == "Flamethrower" else 12
			w.range = 1
			w.q = h.x
			w.r = h.y
		else:
			w = UnitChart.build_unit(id + "-W", f, wl, h.x, h.y, nat)
		w.carrier_id = u.id
		s.units[w.id] = w
	return u


## Zona di schieramento originale del lato `f` (dalla scheda scenario).
func setup_area(f: int) -> Array:
	var e := ScenarioLoader.entry(s.scenario_number)
	if e.is_empty():
		return []
	return ScenarioLoader._setup_hexes(s, e, "axis" if f == AX else "allies")


## Unità Nascosta (A35.4): solo il Difensore, quando l'avversario scarta.
func _hidden_unit(d: int) -> void:
	if over or not is_defender(d):
		return
	var c := find_action(d, "UNITA' NASCOSTA")
	if c == null:
		return
	var spots: Array = []
	for h: Vector2i in setup_area(d):
		if s.units_at(h.x, h.y).is_empty() and Rules.cover_at(s, h.x, h.y, false) >= 1 \
				and int(Domain.TERRAIN_MOVE_COST.get(s.hex_at(h.x, h.y).terrain, 1)) < 99:
			spots.append(h)
	if spots.is_empty():
		return
	var a := await ask(d, "hidden_unit", "L'avversario ha scartato: giochi UNITA' NASCOSTA? Tiri sulla Tabella di Supporto e fai comparire un'unità nella tua zona di schieramento, in un esagono vuoto con copertura.",
		[{ "id": "play", "card": hand(d).find(c), "label": "Gioca Unità Nascosta" }, { "id": "no", "label": "No" }], {})
	if a.get("id") != "play":
		return
	_discard_from_hand(d, c)
	say("[b]%s: Unità Nascosta![/b]" % side_name(d), "order", { "card": c, "who": d })
	var it := await _support_roll(d, "Unità Nascosta", false)
	if it.is_empty() or over:
		return
	var o: Array = []
	for h: Vector2i in spots:
		o.append({ "id": "hex", "hex": h, "label": lbl(h) })
	var b := await ask(d, "place_unit", "UNITA' NASCOSTA · %s: scegli l'esagono (vuoto, con copertura, nella tua zona) in cui farla comparire." % String(it["nome"]), o, {})
	var h2: Vector2i = b.get("hex", spots[0])
	_spawn_support(d, it, h2)
	say("Compare %s in %s." % [String(it["nome"]), lbl(h2)], "good", { "hex": h2, "who": d })
	update_objectives()


## Esagoni dentro/adiacenti a `c` dove un'unità di `icons` figure può stare.
func _placeable_around(c: Vector2i, f: int, icons: int) -> Array:
	var out: Array = []
	var area: Array = [c]
	area.append_array(HexGrid.neighbors(c.x, c.y))
	for h: Vector2i in area:
		if not in_map(h):
			continue
		var hd: GameState.HexData = s.hex_at(h.x, h.y)
		if hd == null or hd.has_blaze or int(Domain.TERRAIN_MOVE_COST.get(hd.terrain, 1)) >= 99:
			continue
		var n := 0
		for m in s.men_at(h.x, h.y):
			if m.faction == f:
				n += m.soldier_icons()
		if n + icons <= 7:
			out.append(h)
	return out


func _refill(f: int) -> void:
	while not over and hand(f).size() < s.hand_size_of(f):
		var d := deck(f)
		if d.is_empty():
			_reshuffle(f)
			if d.is_empty():
				break
		hand(f).append(d.pop_back())
		if d.is_empty() and not _pending_time.has(f):
			_pending_time.append(f)
			say("%s: mazzo esaurito — il Tempo avanza." % side_name(f), "time")
			await _process_time()


## Sovraccarico (8.2): a fine turno, in ogni esagono con più di 7 figure il
## proprietario elimina unità a sua scelta finché rientra nel limite; prima può
## fare una (sola) Divisione gratuita di una Squadra in due Team.
func _overstack(f: int) -> void:
	var seen := {}
	for u0 in men(f):
		if seen.has(u0.hex_key()):
			continue
		seen[u0.hex_key()] = true
		var h := u0.pos()
		var deployed := false
		while not over:
			var stack := _side_at(f, h)
			var total := 0
			for u: Unit in stack:
				total += u.soldier_icons()
			if total <= 7:
				break
			var opts: Array = []
			for u: Unit in stack:
				opts.append({ "id": "kill", "unit": u.id, "icons": u.soldier_icons(), "label": "Elimina %s (%d figure)" % [u.unit_name, u.soldier_icons()] })
			if not deployed:
				for u: Unit in stack:
					if u.type == Domain.UnitType.SQUAD:
						opts.append({ "id": "split", "split": u.id, "label": "Prima dividi %s in due Team" % u.unit_name })
			var a := await ask(f, "overstack",
				"SOVRACCARICO in %s · %d figure, il limite è 7 (ne avanzano %d). Scegli quale tua unità eliminare%s." % [
					lbl(h), total, total - 7, "" if deployed else ", oppure prima dividi una Squadra in due Team"],
				opts, { "hex": h, "excess": total - 7 })
			if a.get("id") == "split":
				deployed = true
				_deploy(s.unit_by_id(String(a["split"])))
			else:
				kill(s.unit_by_id(String(a.get("unit", stack[0].id))), "sovraccarico: più di 7 figure nell'esagono a fine turno")


# ═══ Attivazione (O14.1) ═════════════════════════════════════════════════════

## Seguaci che un comandante può attivare: uomini non-leader, non ancora
## attivati, entro il suo raggio di Comando.
func followers_of(L: Unit) -> Array[Unit]:
	var out: Array[Unit] = []
	if not L.is_leader():
		return out
	for u in men(L.faction):
		if u.id != L.id and not u.is_leader() and not u.activated \
				and HexGrid.distance(L.q, L.r, u.q, u.r) <= maxi(L.command, 0):
			out.append(u)
	return out


## L'unità può fare qualcosa di utile con quell'ordine? (`th` = esagono
## bersaglio obbligato per il Fuoco di Opportunità, altrimenti (-1,-1).)
func useful(u: Unit, order: int, th: Vector2i = Vector2i(-1, -1)) -> bool:
	match order:
		Domain.OrderType.MOVE:
			var left := Rules.move_allowance(s, u)
			for nb in HexGrid.neighbors(u.q, u.r):
				if step_cost(u, nb, left, 0) >= 0:
					return true
			return left >= 1 and at_edge(opp(u.faction), u.pos())
		Domain.OrderType.ADVANCE:
			for nb in HexGrid.neighbors(u.q, u.r):
				if can_advance(u, nb):
					return true
			return at_edge(opp(u.faction), u.pos())
		Domain.OrderType.FIRE:
			for p in pieces_of(u):
				if th.x >= 0:
					if _can_opfire(p) and can_hit(p, th):
						return true
				elif not targets_of(p).is_empty():
					return true
	return false


func activation_options(f: int, order: int, th: Vector2i = Vector2i(-1, -1)) -> Array[Unit]:
	var out: Array[Unit] = []
	for u in men(f):
		if u.activated:
			continue
		if useful(u, order, th):
			out.append(u)
		elif u.is_leader():
			for fo in followers_of(u):
				if useful(fo, order, th):
					out.append(u)
					break
	return out


func _choose_activation(f: int, order: int, th: Vector2i = Vector2i(-1, -1)) -> Array[Unit]:
	var cands := activation_options(f, order, th)
	var group: Array[Unit] = []
	if cands.is_empty():
		return group
	var oname := String(Domain.ORDER_LABELS.get(order, "?")).to_upper()
	if th.x >= 0:
		oname = "FUOCO DI OPPORTUNITÀ"
	var opts: Array = []
	for u in cands:
		var n := followers_of(u).size()
		opts.append({ "id": "unit", "unit": u.id,
			"label": ("%s — COMANDANTE: può attivare altre %d unità" % [uname(u), n]) if n > 0 else uname(u) })
	var a := await ask(f, "activate",
		"%s · passo 1: scegli CHI ATTIVARE. Un comandante (bordo dorato) attiva anche gli uomini entro il suo raggio di Comando; ogni altra unità si attiva da sola." % oname,
		opts, { "order": order })
	var lead: Unit = s.unit_by_id(String(a.get("unit", "")))
	if lead == null:
		return group
	group.append(lead)
	var fol := followers_of(lead)
	if not fol.is_empty():
		var sel: Array = []
		for u in fol:
			if useful(u, order, th):
				sel.append(u.id)
		while true:
			var o2: Array = []
			for u in fol:
				o2.append({ "id": "toggle", "unit": u.id, "on": sel.has(u.id),
					"label": "%s %s" % ["Escludi" if sel.has(u.id) else "Includi", uname(u)] })
			o2.append({ "id": "confirm", "label": "Conferma: %s + %d unità" % [lead.unit_name, sel.size()] })
			var b := await ask(f, "group",
				"%s · passo 2: %s comanda entro un raggio di %d. Tocca gli uomini per includerli o escluderli, poi CONFERMA." % [oname, lead.unit_name, lead.command],
				o2, { "leader": lead.id, "radius": lead.command, "selected": sel.duplicate(), "order": order })
			if b.get("id") == "toggle":
				var id := String(b["unit"])
				if sel.has(id):
					sel.erase(id)
				else:
					sel.append(id)
			else:
				break
		for u in fol:
			if sel.has(u.id):
				group.append(u)
	var names: Array = []
	for u in group:
		u.activated = true
		names.append(u.unit_name)
		if th.x >= 0:
			op_group.append(u.id)
		else:
			cur_group.append(u.id)
	if th.x < 0 and lead.is_leader() and group.size() > 1:
		cur_leader = lead.id
	say("Attivati: %s." % ", ".join(names), "order", { "units": group.map(func(x: Unit) -> String: return x.id), "who": f })
	return group


# ═══ MOSSA (O21) ═════════════════════════════════════════════════════════════

## Costo in PM per entrare in `to` (−1 se non si può). `left` = PM rimasti,
## `spent` = PM già spesi in questa Mossa.
func step_cost(u: Unit, to: Vector2i, left: int, spent: int) -> int:
	if not in_map(to):
		return -1
	var c := HexGrid.step_cost(s, u.q, u.r, to.x, to.y)
	if c < 0:
		return -1
	for m in s.men_at(to.x, to.y):
		if m.faction != u.faction:
			return -1
	var here: GameState.HexData = s.hex_at(u.q, u.r)
	if here != null and here.fortification == Domain.Fort.WIRE:
		# F106: uscire dal Filo costa TUTTI i PM (quindi solo come primo passo).
		if spent > 0 or left < c:
			return -1
		return left
	return c if c <= left else -1


func _order_move(f: int) -> void:
	_opfire_ids.clear()
	var group := await _choose_activation(f, Domain.OrderType.MOVE)
	_moving_ids.clear()
	for u in group:
		_moving_ids.append(u.id)
	var todo: Array = _moving_ids.duplicate()
	var moved_any := false
	while not over and not todo.is_empty():
		var opts: Array = []
		for id in todo:
			var u: Unit = s.unit_by_id(id)
			if u != null and useful(u, Domain.OrderType.MOVE):
				opts.append({ "id": "unit", "unit": id, "label": "Muovi %s (%d PM)" % [uname(u), Rules.move_allowance(s, u)] })
		if opts.is_empty():
			break
		var u2: Unit = null
		if opts.size() == 1 and not moved_any:
			u2 = s.unit_by_id(String(opts[0]["unit"]))
		else:
			if moved_any:
				opts.append({ "id": "end", "label": "Termina la Mossa" })
			var a := await ask(f, "pick_mover", "MOSSA · scegli quale unità attivata muove adesso.", opts, { "order": Domain.OrderType.MOVE })
			if a.get("id") != "unit":
				break
			u2 = s.unit_by_id(String(a["unit"]))
		todo.erase(u2.id)
		# O21.2: le unità attivate che partono dallo stesso esagono possono
		# muovere insieme, restando unite per tutta la Mossa.
		var stack: Array = [u2]
		var mates: Array = []
		for id in todo:
			var m: Unit = s.unit_by_id(id)
			if m != null and m.pos() == u2.pos():
				mates.append(m)
		if not mates.is_empty():
			var sel: Array = mates.map(func(x: Unit) -> String: return x.id)
			while true:
				var o2: Array = []
				for m: Unit in mates:
					o2.append({ "id": "toggle", "unit": m.id, "on": sel.has(m.id),
						"label": "%s %s" % ["Lascia indietro" if sel.has(m.id) else "Porta anche", uname(m)] })
				o2.append({ "id": "confirm", "label": ("Muovi %s da sola" % u2.unit_name) if sel.is_empty() else ("Muovi insieme: %s + %d" % [u2.unit_name, sel.size()]) })
				var b := await ask(f, "move_together",
					"MOSSA · nello stesso esagono ci sono altre unità attivate: possono MUOVERE INSIEME a %s (restano unite e vanno al passo della più lenta)." % u2.unit_name,
					o2, { "unit": u2.id, "selected": sel.duplicate() })
				if b.get("id") == "toggle":
					var id2 := String(b["unit"])
					if sel.has(id2):
						sel.erase(id2)
					else:
						sel.append(id2)
				else:
					break
			for m: Unit in mates:
				if sel.has(m.id):
					stack.append(m)
					todo.erase(m.id)
		var others := false
		for id3 in todo:
			var o3: Unit = s.unit_by_id(id3)
			if o3 != null and useful(o3, Domain.OrderType.MOVE):
				others = true
		cur_unit = u2.id
		var ids_now: Array = stack.map(func(x: Unit) -> String: return x.id)
		if await _move_stack(f, stack, not moved_any and not others):
			moved_any = true
		cur_done.append_array(ids_now)
		cur_unit = ""
	_moving_ids.clear()
	_opfire_ids.clear()


## Muove un'unità (o un gruppo che resta unito) un esagono alla volta.
## Ritorna true se ha attraversato almeno un lato.
## `must_move` (O14.4): se nessun'altra unità può ancora eseguire l'Ordine,
## questa deve attraversare almeno un lato di esagono.
func _move_stack(f: int, stack: Array, must_move: bool = false) -> bool:
	var spent := 0
	var moved := false
	var road_bonus := 0
	while not over:
		stack = stack.filter(func(x: Unit) -> bool: return s.units.has(x.id))
		if stack.is_empty():
			break
		var u: Unit = stack[0]
		# Il gruppo va al passo dell'unità più lenta.
		var left := 99
		for m: Unit in stack:
			left = mini(left, Rules.move_allowance(s, m) + road_bonus - spent)
		var opts: Array = []
		for nb in HexGrid.neighbors(u.q, u.r):
			var c := -1
			for m: Unit in stack:
				var cm := step_cost(m, nb, left, spent)
				if cm < 0:
					c = -1
					break
				c = maxi(c, cm)
			if c >= 0:
				opts.append({ "id": "step", "hex": nb, "cost": c, "label": "%s (%d PM)" % [lbl(nb), c] })
		if left >= 1 and at_edge(opp(f), u.pos()):
			var v := 0
			for m: Unit in stack:
				v += GameState.elimination_vp(m) * (2 if s.chit_double_exit else 1)
			opts.append({ "id": "exit", "label": "Esci dalla mappa (+%d PV)" % v })
		var can_go := not opts.is_empty()
		# O21.1.1: passare l'arma a un'unità amica nello stesso esagono costa 1 PM.
		if left >= 1:
			for m: Unit in stack:
				var tw := s.weapon_carried_by(m.id)
				if tw == null or is_radio(tw):
					continue
				for rc in _side_at(f, m.pos()):
					if rc.id != m.id and s.weapon_carried_by(rc.id) == null:
						opts.append({ "id": "transfer", "weapon": tw.id, "to": rc.id,
							"label": "Passa %s a %s (1 PM)" % [tw.unit_name, rc.unit_name] })
		var sg := find_action(f, "GRANATE FUMOGENE")
		if sg != null:
			for m: Unit in stack:
				if m.move_boxed:
					opts.append({ "id": "smoke", "card": hand(f).find(sg), "by": m.id, "label": "Azione: Granate Fumogene" })
					break
		var af := find_action(f, "FUOCO D'ASSALTO")
		if af != null and not _assault_pieces(u).is_empty():
			opts.append({ "id": "assault", "card": hand(f).find(af), "label": "Azione: Fuoco d'Assalto" })
		if opts.is_empty():
			break
		var who := u.unit_name
		if stack.size() == 2:
			who = "%s con %s" % [u.unit_name, (stack[1] as Unit).unit_name]
		elif stack.size() > 2:
			who = "%s con altre %d unità" % [u.unit_name, stack.size() - 1]
		if not (must_move and not moved and can_go):
			opts.append({ "id": "stop", "label": "Ferma qui %s" % who })
		var a := await ask(f, "move", "MOSSA · %s: %d PM rimasti. Tocca un esagono adiacente evidenziato per avanzare di un passo." % [who, maxi(left, 0)],
			opts, { "unit": u.id, "left": left, "selected": stack.map(func(x: Unit) -> String: return x.id) })
		match String(a.get("id", "stop")):
			"step":
				var to: Vector2i = a["hex"]
				var from := u.pos()
				spent += int(a["cost"])
				for m: Unit in stack:
					s.set_unit_pos(m, to.x, to.y)
				moved = true
				# T93: +1 al Movimento da quando si entra in un esagono con Strada.
				if road_bonus == 0 and s.hex_at(to.x, to.y).has_road:
					road_bonus = 1
				say("%s muove in %s (%d PM spesi)." % [who, lbl(to), spent], "move", { "unit": u.id, "from": from, "to": to, "who": f })
				update_objectives()
				for m: Unit in stack:
					if s.units.has(m.id):
						await _mines_on(m, from, to)
				var alive: Array = stack.filter(func(x: Unit) -> bool: return s.units.has(x.id))
				if not alive.is_empty():
					await _react_to_entry(f, alive, to, "move")
				check_end()
				await _process_time()
			"exit":
				var back := await _ask_exit_space(f, who)
				for m: Unit in stack:
					if s.units.has(m.id):
						_exit_unit(f, m, back)
				return true
			"transfer":
				var tw2: Unit = s.unit_by_id(String(a["weapon"]))
				var rc2: Unit = s.unit_by_id(String(a["to"]))
				if tw2 != null and rc2 != null:
					tw2.carrier_id = rc2.id
					spent += 1
					say("%s passa a %s (1 PM)." % [tw2.unit_name, rc2.unit_name], "move", { "unit": rc2.id, "who": f })
			"smoke":
				await _smoke_grenades(f, s.unit_by_id(String(a.get("by", u.id))), hand(f)[int(a["card"])])
			"assault":
				await _assault_fire(f, u, hand(f)[int(a["card"])])
			_:
				break
	return moved


## 7.2.1: chi esce va su una casella della Traccia del Tempo scelta dal
## proprietario. Ritorna la casella di rientro (99 = non rientra).
func _ask_exit_space(f: int, who: String) -> int:
	var o: Array = []
	for k in range(1, 4):
		var sp := s.time_marker + k
		if sp <= 12:
			o.append({ "id": "space", "space": sp, "label": "Rientra al Tempo %d" % sp })
	o.append({ "id": "space", "space": 99, "label": "Non rientra più" })
	if o.size() == 1:
		return 99
	var a := await ask(f, "exit_space", "USCITA · %s lascia la mappa e incassa i PV. Scegli su quale casella del Tempo aspetta di rientrare come rinforzo." % who, o, {})
	return int(a.get("space", s.time_marker + 1))


func _exit_unit(f: int, u: Unit, back_space: int = -1) -> void:
	var from := u.pos()
	var nm := u.unit_name
	var v := s.exit_unit_for_vp(u.id)
	if back_space >= 0 and not s.exited_units.is_empty():
		s.exited_units[s.exited_units.size() - 1]["space"] = back_space
	_moving_ids.erase(u.id)
	say("%s esce dalla mappa: +%d PV ai %s. %s" % [nm, v, side_name(f),
		"Non rientrerà." if back_space == 99 else "Rientrerà come rinforzo."], "vp", { "hex": from, "who": f })
	update_objectives()
	if s.men_of(f).is_empty():
		_finish_on_points("L'ultima unità dei %s ha lasciato la mappa." % side_name(f))


func _smoke_grenades(f: int, u: Unit, c: Card) -> void:
	var opts: Array = []
	var around: Array = [u.pos()]
	around.append_array(HexGrid.neighbors(u.q, u.r))
	for h: Vector2i in around:
		var hd: GameState.HexData = s.hex_at(h.x, h.y)
		if hd != null and not hd.has_blaze and not Rules.is_water_hex(s, h.x, h.y):
			opts.append({ "id": "hex", "hex": h, "label": "Fumo in %s" % lbl(h) })
	opts.append({ "id": "no", "label": "Annulla" })
	var a := await ask(f, "smoke", "GRANATE FUMOGENE: scegli dove mettere il fumo (esagono dell'unità o adiacente).", opts, { "unit": u.id })
	if a.get("id") != "hex":
		return
	_discard_from_hand(f, c)
	var sv := place_smoke(a["hex"])
	say("%s lancia Granate Fumogene in %s: Fumo %d." % [u.unit_name, lbl(a["hex"]), sv], "order", { "hex": a["hex"], "fx": "smoke", "who": f })


func _assault_pieces(u: Unit) -> Array[Unit]:
	var out: Array[Unit] = []
	for id in _moving_ids:
		var m: Unit = s.unit_by_id(id)
		if m == null:
			continue
		for p in pieces_of(m):
			if p.fp_boxed and not targets_of(p).is_empty():
				out.append(p)
	return out


func _assault_fire(f: int, _u: Unit, c: Card) -> void:
	var pool := _assault_pieces(_u)
	if pool.is_empty():
		return
	_discard_from_hand(f, c)
	say("%s giocano Fuoco d'Assalto." % side_name(f), "order", { "who": f })
	await _fire_once(f, pool, Vector2i(-1, -1), {})


## Attacco delle Mine (F103): 6 FP contro Morale, copertura 0, a chi entra o esce.
func _mines_on(u: Unit, from: Vector2i, to: Vector2i) -> void:
	for h: Vector2i in [from, to]:
		var hd: GameState.HexData = s.hex_at(h.x, h.y)
		if hd == null or hd.fortification != Domain.Fort.MINES or not s.units.has(u.id):
			continue
		await _mine_attack(u, h)


func _mine_attack(u: Unit, h: Vector2i) -> void:
	var own := u.faction
	var atk := await roll(opp(own), "l'attacco delle Mine in %s" % lbl(h), func(t: int) -> int: return own if t >= 8 else -1, { "stake": stake_of(u) })
	if not s.units.has(u.id):
		return
	var total: int = 6 + int(atk["sum"])
	var m := morale_of(u)
	var dr := await roll(own, "la difesa di %s dalle Mine" % u.unit_name,
		func(t: int) -> int: return own if m + t <= total else opp(own))
	if not s.units.has(u.id):
		return
	var dt: int = m + int(dr["sum"])
	if dt < total:
		await hit(u, "Mine (%d contro %d)" % [total, dt])
	elif dt == total:
		await hit(u, "Mine (pari, in movimento)")
	else:
		say("%s supera le Mine (%d contro %d)." % [u.unit_name, dt, total], "good")


## Finestra di reazione dell'avversario dopo che `units` sono entrate in `h`.
func _react_to_entry(f: int, units: Array, h: Vector2i, kind: String) -> void:
	var d := opp(f)
	var fired := false
	while not over:
		var alive: Array = units.filter(func(x: Unit) -> bool: return s.units.has(x.id) and x.pos() == h)
		if alive.is_empty():
			return
		var hd: GameState.HexData = s.hex_at(h.x, h.y)
		var opts: Array = []
		if is_defender(d) and not hd.has_foxhole and hd.fortification == Domain.Fort.NONE and not Rules.is_water_hex(s, h.x, h.y):
			var mc := find_action(d, "MINE NASCOSTE")
			if mc != null:
				opts.append({ "id": "mines", "card": hand(d).find(mc), "label": "Azione: Mine Nascoste in %s" % lbl(h) })
			var wc := find_action(d, "FILO SPINATO NASCOSTO")
			if wc != null:
				opts.append({ "id": "wire", "card": hand(d).find(wc), "label": "Azione: Filo Spinato Nascosto in %s" % lbl(h) })
		if kind == "move" and not fired:
			if not _opfire_ready(d, h).is_empty():
				opts.append({ "id": "opfire", "label": "Fuoco di Opportunità (unità già attivate, gratis)" })
			var fc := find_order(d, Domain.OrderType.FIRE)
			if fc != null and not activation_options(d, Domain.OrderType.FIRE, h).is_empty():
				opts.append({ "id": "opfire_card", "card": hand(d).find(fc), "label": "Gioca FUOCO: Fuoco di Opportunità" })
		if opts.is_empty():
			return
		opts.append({ "id": "pass", "label": "Lascia passare" })
		var a := await ask(d, "react", "REAZIONE · %s entra in %s. Vuoi reagire?" % [alive[0].unit_name, lbl(h)],
			opts, { "hex": h, "unit": alive[0].id })
		match String(a.get("id", "pass")):
			"mines":
				_discard_from_hand(d, hand(d)[int(a["card"])])
				hd.fortification = Domain.Fort.MINES
				say("[b]Mine Nascoste![/b] Campo minato in %s." % lbl(h), "bad", { "hex": h, "who": d })
				for u: Unit in alive:
					if s.units.has(u.id):
						await _mine_attack(u, h)
			"wire":
				_discard_from_hand(d, hand(d)[int(a["card"])])
				hd.fortification = Domain.Fort.WIRE
				say("[b]Filo Spinato Nascosto![/b] Reticolati in %s." % lbl(h), "bad", { "hex": h, "who": d })
			"opfire_card":
				_discard_from_hand(d, hand(d)[int(a["card"])])
				say("[b]%s: Fuoco di Opportunità![/b]" % side_name(d), "order", { "who": d })
				var g := await _choose_activation(d, Domain.OrderType.FIRE, h)
				for u in g:
					_opfire_ids.append(u.id)
				await _fire_once(d, _opfire_ready(d, h), h, { "opfire": true })
				fired = true
			"opfire":
				await _fire_once(d, _opfire_ready(d, h), h, { "opfire": true })
				fired = true
			_:
				return
		check_end()


## Pezzi (unità/armi non ordnance) già attivati per l'Op Fire che vedono `h`.
func _opfire_ready(d: int, h: Vector2i) -> Array[Unit]:
	var out: Array[Unit] = []
	for id in _opfire_ids:
		var u: Unit = s.unit_by_id(id)
		if u == null or u.faction != d:
			continue
		for p in pieces_of(u):
			if _can_opfire(p) and can_hit(p, h):
				out.append(p)
	return out


## A33.3 e 11.6: niente Fuoco di Opportunità per le armi a tiro curvo né per
## Lanciafiamme, Cariche esplosive e Molotov.
func _can_opfire(p: Unit) -> bool:
	return not p.ordnance and special_kind(p) == ""


# ═══ FUOCO (O20) ═════════════════════════════════════════════════════════════

## «Pezzi» con cui un'unità può sparare: sé stessa (se ha FP) e la sua arma.
func pieces_of(u: Unit) -> Array[Unit]:
	var out: Array[Unit] = []
	if u == null or not s.units.has(u.id):
		return out
	if u.is_man() and u.fp > 0:
		out.append(u)
	var w := s.weapon_carried_by(u.id)
	if w != null and not is_radio(w) and w.efficient and Rules.weapon_usable(s, w):
		out.append(w)
	return out


func hindrance(p: Unit, h: Vector2i) -> int:
	return HexGrid.los_hindrance(p.q, p.r, h.x, h.y, s) + maxi(0, s.global_hindrance)


func enemy_in(h: Vector2i, f: int) -> bool:
	for m in s.men_at(h.x, h.y):
		if m.faction != f:
			return true
	return false


## Il pezzo può sparare all'esagono `h`? (gittata, linea di vista, nemici, FP≥1)
func can_hit(p: Unit, h: Vector2i) -> bool:
	if p == null or not s.units.has(p.id) or not in_map(h):
		return false
	var d := HexGrid.distance(p.q, p.r, h.x, h.y)
	if d < 1 or d < p.min_range or d > Rules.range_with_command(s, p):
		return false
	if not enemy_in(h, p.faction):
		return false
	if p.is_weapon():
		if not p.efficient or not Rules.weapon_usable(s, p):
			return false
	elif p.fp <= 0:
		return false
	if not HexGrid.has_los(p.q, p.r, h.x, h.y, s):
		return false
	if not p.ordnance and Rules.fp_with_command(s, p) - hindrance(p, h) < 1:
		return false
	return true


func targets_of(p: Unit) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var seen := {}
	for e in s.units.values():
		if e.faction == p.faction or not e.is_man() or seen.has(e.hex_key()):
			continue
		seen[e.hex_key()] = true
		if can_hit(p, e.pos()):
			out.append(e.pos())
	return out


## FP di un gruppo di fuoco contro `h` (O20.3.1.2): il pezzo migliore + 1 per
## ogni altro pezzo, meno l'ostacolo più grande lungo le linee di vista.
func group_fp(pieces: Array, h: Vector2i) -> int:
	if pieces.is_empty():
		return 0
	var best := -99
	var hind := 0
	for p: Unit in pieces:
		best = maxi(best, Rules.fp_with_command(s, p))
		if not p.ordnance:
			hind = maxi(hind, hindrance(p, h))
	return best + pieces.size() - 1 - hind + height_mod(pieces, h)


## Vantaggio d'altura (T88.2): −1 FP se il bersaglio è più in alto di un pezzo
## che spara, +1 se è più in basso di un pezzo che spara.
func height_mod(pieces: Array, h: Vector2i) -> int:
	var te := HexGrid.elev_of(s, h.x, h.y)
	var mod := 0
	for p: Unit in pieces:
		var pe := HexGrid.elev_of(s, p.q, p.r)
		if te > pe:
			return -1
		if te < pe:
			mod = 1
	return mod


## Tiene solo i pezzi i cui esagoni formano una catena di adiacenza col pezzo
## più forte (O20.3.1).
func _chain(pieces: Array) -> Array:
	if pieces.size() <= 1:
		return pieces
	var best: Unit = pieces[0]
	for p: Unit in pieces:
		if Rules.fp_with_command(s, p) > Rules.fp_with_command(s, best):
			best = p
	var hexes := { best.hex_key(): best.pos() }
	var grown := true
	while grown:
		grown = false
		for p: Unit in pieces:
			if hexes.has(p.hex_key()):
				continue
			for k in hexes.keys():
				var hx: Vector2i = hexes[k]
				if HexGrid.distance(hx.x, hx.y, p.q, p.r) <= 1:
					hexes[p.hex_key()] = p.pos()
					grown = true
					break
	return pieces.filter(func(p: Unit) -> bool: return hexes.has(p.hex_key()))


func piece_label(p: Unit) -> String:
	if p.is_weapon():
		var c := s.unit_by_id(p.carrier_id)
		return "%s di %s (FP %d)" % [p.unit_name, c.unit_name if c != null else "?", Rules.fp_with_command(s, p)]
	return "%s (FP %d)" % [uname(p), Rules.fp_with_command(s, p)]


func _choose_group(f: int, pool: Array, h: Vector2i) -> Array:
	var norm: Array = []
	var ords: Array = []
	for p: Unit in pool:
		if can_hit(p, h):
			if p.ordnance:
				ords.append(p)
			else:
				norm.append(p)
	if norm.is_empty() and ords.is_empty():
		return []
	if norm.size() + ords.size() == 1:
		return norm if ords.is_empty() else ords
	var sel: Array = _chain(norm).map(func(p: Unit) -> String: return p.id)
	while true:
		var opts: Array = []
		for p: Unit in norm:
			opts.append({ "id": "toggle", "unit": p.id, "piece": true, "on": sel.has(p.id),
				"label": "%s %s" % ["Togli" if sel.has(p.id) else "Aggiungi", piece_label(p)] })
		for p: Unit in ords:
			opts.append({ "id": "ordnance", "unit": p.id, "piece": true, "label": "Spara da solo: %s (deve prima colpire)" % piece_label(p) })
		var cur: Array = _chain(norm.filter(func(p: Unit) -> bool: return sel.has(p.id)))
		var fp := group_fp(cur, h)
		if not cur.is_empty() and fp >= 1:
			opts.append({ "id": "confirm", "label": "FUOCO! %d pezzi, FP %d" % [cur.size(), fp] })
		var a := await ask(f, "fire_group",
			"FUOCO su %s · componi il GRUPPO DI FUOCO: il pezzo più forte dà il suo FP, ogni altro aggiunge +1. Poi conferma." % lbl(h),
			opts, { "hex": h, "selected": sel.duplicate(), "fp": fp })
		match String(a.get("id", "")):
			"toggle":
				var id := String(a["unit"])
				if sel.has(id):
					sel.erase(id)
				else:
					sel.append(id)
			"ordnance":
				return [s.unit_by_id(String(a["unit"]))]
			_:
				return cur
	return []


## Un attacco di fuoco: scelta del bersaglio (se `th` non è fissato), del
## gruppo, poi risoluzione. Ritorna i pezzi che hanno sparato ([] = rinuncia).
func _fire_once(f: int, pool: Array, th: Vector2i, opts: Dictionary) -> Array:
	var h := th
	if h.x < 0:
		var hexes := {}
		for p: Unit in pool:
			for t in targets_of(p):
				hexes[t] = true
		var smokers: Array = pool.filter(func(p: Unit) -> bool: return p.ordnance and p.smoke_capable and not opts.has("no_smoke"))
		if hexes.is_empty() and smokers.is_empty():
			return []
		var o: Array = []
		for t: Vector2i in hexes.keys():
			var grp: Array = []
			for p: Unit in pool:
				if can_hit(p, t) and not p.ordnance:
					grp.append(p)
			grp = _chain(grp)
			var cov := Rules.cover_at(s, t.x, t.y, false)
			var ofp := group_fp(grp, t)
			if grp.is_empty():
				for p: Unit in pool:
					if p.ordnance and can_hit(p, t):
						ofp = maxi(ofp, p.fp)
			o.append({ "id": "hex", "hex": t, "fp": ofp,
				"label": "%s — %s, copertura %+d" % [lbl(t), ("FP %d" % group_fp(grp, t)) if not grp.is_empty() else "solo armi a tiro curvo", cov] })
		for p: Unit in smokers:
			o.append({ "id": "smoke_round", "piece": p.id, "label": "Tiro FUMOGENO con %s" % p.unit_name })
		if opts.get("can_end", false) or hexes.is_empty():
			o.append({ "id": "end", "label": "Termina il Fuoco" })
		var a := await ask(f, "fire_target", "FUOCO · scegli l'esagono BERSAGLIO fra quelli evidenziati in rosso.", o, {})
		if a.get("id") == "smoke_round":
			var sp: Unit = s.unit_by_id(String(a["piece"]))
			return [sp] if await _smoke_round(f, sp) else []
		if a.get("id") != "hex":
			return []
		h = a["hex"]
	var grp2 := await _choose_group(f, pool, h)
	if grp2.is_empty():
		return []
	await _fire_attack(f, grp2, h, opts)
	return grp2


## O20.2.1: un'arma a tiro curvo con la scritta «Smoke» può mettere Fumo in un
## qualsiasi esagono a tiro e in vista, se colpisce. Ritorna false se si rinuncia.
func _smoke_round(f: int, p: Unit) -> bool:
	var o: Array = []
	var rng_max := Rules.range_with_command(s, p)
	for q in s.map_cols:
		for r in s.map_rows:
			var dd := HexGrid.distance(p.q, p.r, q, r)
			if dd < maxi(1, p.min_range) or dd > rng_max or not HexGrid.has_los(p.q, p.r, q, r, s):
				continue
			var hd: GameState.HexData = s.hex_at(q, r)
			if hd == null or hd.has_blaze:
				continue
			o.append({ "id": "hex", "hex": Vector2i(q, r), "label": lbl(Vector2i(q, r)) })
	if o.is_empty():
		return false
	o.append({ "id": "no", "label": "Annulla" })
	var a := await ask(f, "smoke_target", "TIRO FUMOGENO · %s: tocca l'esagono (a tiro e in vista) dove mettere il Fumo. Prima deve colpire." % p.unit_name, o, { "unit": p.carrier_id })
	if a.get("id") != "hex":
		return false
	var h: Vector2i = a["hex"]
	var need := HexGrid.distance(p.q, p.r, h.x, h.y) + hindrance(p, h)
	say("%s tira un fumogeno su %s." % [p.unit_name, lbl(h)], "fire", { "from": p.pos(), "to": h, "who": f, "fx": "fire" })
	var tr := await roll(f, "colpire %s col fumogeno (serve più di %d)" % [lbl(h), need],
		func(t: int) -> int: return f if t <= need else -1, { "product": true, "stake": 1.0 })
	if over:
		return true
	if int(tr["sum"]) <= need:
		say("%s manca il bersaglio." % p.unit_name, "miss")
	else:
		var sv := place_smoke(h)
		say("Fumo %d in %s." % [sv, lbl(h)], "order", { "hex": h, "fx": "smoke", "who": f })
	return true


func _order_fire(f: int) -> void:
	var group := await _choose_activation(f, Domain.OrderType.FIRE)
	var pool: Array = []
	for u in group:
		pool.append_array(pieces_of(u))
	var first := true
	while not over:
		pool = pool.filter(func(p: Unit) -> bool: return s.units.has(p.id) and (not targets_of(p).is_empty() or (p.ordnance and p.smoke_capable)))
		if pool.is_empty():
			break
		var used := await _fire_once(f, pool, Vector2i(-1, -1), { "can_end": not first })
		if used.is_empty():
			break
		for p in used:
			pool.erase(p)
		first = false
		for u in group:
			var still := false
			for p2: Unit in pool:
				if p2.id == u.id or p2.carrier_id == u.id:
					still = true
			if not still and not cur_done.has(u.id):
				cur_done.append(u.id)


func _fire_mods(f: int, pieces: Array, hexes: Array, opts: Dictionary) -> Array:
	var out: Array = []
	var h: Vector2i = hexes[0]
	var has_mg := false
	var has_squad := false
	var adjacent := false
	var boxed_range := true
	var big_weapon := false
	for p: Unit in pieces:
		if p.is_weapon() and (p.unit_class == Domain.UnitClass.MG or p.unit_class == Domain.UnitClass.MORTAR):
			has_mg = true
		if p.is_weapon() and p.fp >= 5:
			big_weapon = true
		if p.type == Domain.UnitType.SQUAD or p.type == Domain.UnitType.TEAM:
			has_squad = true
		if HexGrid.distance(p.q, p.r, h.x, h.y) == 1:
			adjacent = true
		if not p.range_boxed:
			boxed_range = false
	var moving_target := false
	for m in s.men_at(h.x, h.y):
		if _moving_ids.has(m.id):
			moving_target = true
	var hd := hand(f)
	for i in hd.size():
		var c: Card = hd[i]
		match c.action_name:
			"FUOCO SOSTENUTO":
				if has_mg:
					out.append({ "id": "sustained", "card": i, "label": "Azione: Fuoco Sostenuto (+2; con un doppio l'arma si guasta)" })
			"FUOCO MIRATO":
				if has_squad:
					out.append({ "id": "plus2", "card": i, "label": "Azione: Fuoco Mirato (+2)" })
			"BOMBE A MANO":
				if adjacent:
					out.append({ "id": "plus2", "card": i, "label": "Azione: Bombe a Mano (+2)" })
			"FUOCO INCROCIATO":
				if moving_target:
					out.append({ "id": "plus2", "card": i, "label": "Azione: Fuoco Incrociato (+2 su unità in movimento)" })
			"BUONA MIRA":
				if is_defender(f) and big_weapon:
					out.append({ "id": "plus2", "card": i, "label": "Azione: Buona Mira (+2)" })
			"SVENTAGLIATA DI FUOCO":
				if hexes.size() == 1 and boxed_range:
					for nb in HexGrid.neighbors(h.x, h.y):
						if not in_map(nb) or not enemy_in(nb, f):
							continue
						var all_ok := true
						for p: Unit in pieces:
							if not can_hit(p, nb):
								all_ok = false
						if all_ok:
							out.append({ "id": "spray", "card": i, "hex": nb, "label": "Azione: Sventagliata — colpisci anche %s" % lbl(nb) })
	return out


## Risoluzione completa di un attacco di fuoco (O20.2–O20.3.4).
func _fire_attack(f: int, pieces: Array, h: Vector2i, opts: Dictionary) -> void:
	var d := opp(f)
	var lead: Unit = pieces[0]
	var names: Array = pieces.map(func(p: Unit) -> String: return p.unit_name)
	var from := lead.pos()
	say("%s fa fuoco su %s con %s." % [side_name(f), lbl(h), ", ".join(names)], "fire",
		{ "from": from, "to": h, "who": f, "fx": "fire", "pieces": pieces.map(func(p: Unit) -> String: return p.id) })
	if lead.ordnance:
		var dist := HexGrid.distance(lead.q, lead.r, h.x, h.y)
		var hind := hindrance(lead, h)
		var need := dist + hind
		var tr := await roll(f, "colpire il bersaglio (serve più di %d)" % need,
			func(t: int) -> int: return f if t <= need else d, { "product": true, "stake": stake_at(h, d) * 0.6 })
		if over:
			return
		if int(tr["sum"]) <= need:
			say("%s manca il bersaglio." % lead.unit_name, "miss")
			return
		say("%s è sul bersaglio!" % lead.unit_name, "fire")
	var fp := group_fp(pieces, h)
	var bonus := 0
	var hexes: Array = [h]
	var sustained := false
	while not over:
		var o := _fire_mods(f, pieces, hexes, opts)
		if o.is_empty():
			break
		o.append({ "id": "go", "label": "Tira i dadi (FP %d)" % (fp + bonus) })
		var a := await ask(f, "fire_mods", "FUOCO su %s · FP %d. Puoi rinforzare l'attacco con un'AZIONE dalla mano, poi tira i dadi." % [lbl(h), fp + bonus],
			o, { "hex": h, "fp": fp + bonus })
		if a.get("id", "go") == "go":
			break
		var c: Card = hand(f)[int(a["card"])]
		_discard_from_hand(f, c)
		match String(a["id"]):
			"spray":
				hexes.append(a["hex"])
				say("Azione: Sventagliata di Fuoco — colpito anche %s." % lbl(a["hex"]), "order", { "card": c, "who": f })
			"sustained":
				sustained = true
				bonus += 2
				say("Azione: Fuoco Sostenuto (+2).", "order", { "card": c, "who": f })
			_:
				bonus += 2
				say("Azione: %s (+2)." % c.action_name.capitalize(), "order", { "card": c, "who": f })
	if over:
		return
	if fp + bonus < 1:
		say("Il fuoco è troppo ostacolato: nessun attacco.", "miss")
		return
	var weapons: Array = pieces.filter(func(p: Unit) -> bool: return p.is_weapon())
	var ar := await roll(f, "l'attacco (FP %d)" % (fp + bonus),
		func(t: int) -> int: return d if t >= 9 else (f if t <= 5 else -1), { "fire_weapons": weapons, "stake": stake_at(h, d) * 0.7 })
	if over:
		return
	var total: int = fp + bonus + int(ar["sum"])
	# 11.6: Carica esplosiva e Molotov si usano una volta sola.
	for w: Unit in weapons:
		if special_kind(w) in ["satchel", "molotov"] and s.units.has(w.id):
			s.units.erase(w.id)
			say("%s è usata: si toglie dal gioco." % w.unit_name, "")
	# T99: raffiche sugli alberi — +2 a mortai e artiglieria contro un Bosco.
	if lead.is_weapon() and lead.unit_class == Domain.UnitClass.MORTAR and s.hex_at(h.x, h.y).terrain == Domain.TerrainType.WOODS:
		total += 2
		say("Colpi fra gli alberi: +2 all'attacco del mortaio contro il Bosco.", "fire")
	# 11.6: Lanciafiamme e Molotov azzerano la copertura del bersaglio.
	_cover_zero = false
	for w: Unit in weapons:
		if special_kind(w) in ["flame", "molotov"]:
			_cover_zero = true
	_fire_from = Vector2i(-1, -1) if lead.ordnance else from
	if sustained and int(ar["a"]) == int(ar["b"]):
		for w: Unit in weapons:
			if w.unit_class == Domain.UnitClass.MG or w.unit_class == Domain.UnitClass.MORTAR:
				_break_weapon(w, "Fuoco Sostenuto con un doppio")
				break
	say("Totale d'attacco: [b]%d[/b]." % total, "fire")
	total = await _defense_actions(d, hexes, total, lead.ordnance)
	for hx: Vector2i in hexes:
		await _defend_hex(f, d, hx, total, lead.ordnance, opts.get("opfire", false))
	_cover_zero = false
	_fire_from = Vector2i(-1, -1)
	update_objectives()
	check_end()


## Copertura dell'esagono contro l'attacco in corso (T78.3): la migliore fra
## quella dell'esagono e, per il fuoco diretto che entra attraverso un Muro (2) o
## una Siepe (1), quella del lato attraversato. Non vale contro mortai e artiglieria.
func cover_vs(hx: Vector2i, vs_ord: bool) -> int:
	var cov := Rules.cover_at(s, hx.x, hx.y, vs_ord)
	if vs_ord or _fire_from.x < 0 or _fire_from == hx:
		return cov
	var path := HexGrid.line(_fire_from.x, _fire_from.y, hx.x, hx.y)
	if path.size() >= 2:
		match s.side_feature_between(path[path.size() - 2], hx):
			Domain.HexsideFeature.WALL: cov = maxi(cov, 2)
			Domain.HexsideFeature.HEDGE, Domain.HexsideFeature.BOCAGE: cov = maxi(cov, 1)
	return cov


## Tiri di difesa (O20.3.4) di tutte le unità del lato `d` nell'esagono.
func _defend_hex(f: int, d: int, hx: Vector2i, total: int, vs_ord: bool, vs_movers: bool, both_sides: bool = false) -> void:
	var targets: Array = s.men_at(hx.x, hx.y).filter(func(m: Unit) -> bool: return both_sides or m.faction == d)
	targets.sort_custom(func(a: Unit, b: Unit) -> bool: return (1 if a.is_leader() else 0) < (1 if b.is_leader() else 0))
	for t: Unit in targets:
		if over or not s.units.has(t.id):
			continue
		var own := t.faction
		var cover := 0 if _cover_zero else cover_vs(hx, vs_ord)
		var m := morale_of(t) + cover
		var moving: bool = vs_movers and _moving_ids.has(t.id)
		var dr := await roll(own, "la difesa di %s (Morale %d, copertura %+d)" % [t.unit_name, m - cover, cover],
			func(x: int) -> int: return own if m + x <= total else opp(own), { "stake": stake_of(t) })
		if over or not s.units.has(t.id):
			continue
		var dt: int = m + int(dr["sum"])
		if dt < total:
			await hit(t, "difesa %d contro %d" % [dt, total])
		elif dt == total:
			if moving:
				await hit(t, "pareggio mentre muove (%d)" % dt)
			elif not t.suppressed:
				t.suppressed = true
				say("%s è [b]soppressa[/b] (pareggio %d)." % [uname(t), dt], "bad", { "unit": t.id })
			else:
				say("%s resta soppressa (pareggio %d)." % [uname(t), dt], "")
		else:
			say("%s regge (%d contro %d)." % [uname(t), dt, total], "good", { "unit": t.id })


func _defense_actions(d: int, hexes: Array, total: int, vs_ord: bool) -> int:
	while not over:
		var o: Array = []
		var cov := 0
		for hx: Vector2i in hexes:
			cov = maxi(cov, 0 if _cover_zero else cover_vs(hx, vs_ord))
		var c1 := find_action(d, "MIMETIZZAZIONE")
		if c1 != null and cov > 0:
			o.append({ "id": "conceal", "card": hand(d).find(c1), "label": "Azione: Mimetizzazione (−%d all'attacco)" % cov })
		if is_defender(d):
			for hx: Vector2i in hexes:
				var hd: GameState.HexData = s.hex_at(hx.x, hx.y)
				if hd.has_foxhole or hd.fortification != Domain.Fort.NONE or Rules.is_water_hex(s, hx.x, hx.y):
					continue
				var c2 := find_action(d, "TRINCERAMENTI NASCOSTI")
				if c2 != null and hd.terrain != Domain.TerrainType.BUILDING:
					o.append({ "id": "entrench", "card": hand(d).find(c2), "hex": hx, "label": "Azione: Trinceramenti Nascosti in %s" % lbl(hx) })
				var c3 := find_action(d, "CASAMATTA NASCOSTA")
				if c3 != null and s.objective_at(hx.x, hx.y) != null:
					o.append({ "id": "pillbox", "card": hand(d).find(c3), "hex": hx, "label": "Azione: Casamatta Nascosta in %s" % lbl(hx) })
		if o.is_empty():
			return total
		o.append({ "id": "no", "label": "Nessuna azione: tira la difesa" })
		var a := await ask(d, "defense", "DIFESA · attacco totale %d su %s. Vuoi giocare un'AZIONE prima dei tiri di difesa?" % [total, lbl(hexes[0])],
			o, { "hex": hexes[0], "total": total })
		var id := String(a.get("id", "no"))
		if id == "no":
			return total
		var c: Card = hand(d)[int(a["card"])]
		_discard_from_hand(d, c)
		match id:
			"conceal":
				total -= cov
				say("Azione: Mimetizzazione — l'attacco scende a %d." % total, "order", { "card": c, "who": d })
			"entrench":
				s.hex_at(a["hex"].x, a["hex"].y).has_foxhole = true
				say("Azione: Trinceramenti Nascosti in %s." % lbl(a["hex"]), "order", { "card": c, "who": d, "hex": a["hex"] })
			"pillbox":
				s.hex_at(a["hex"].x, a["hex"].y).fortification = Domain.Fort.PILLBOX
				say("Azione: Casamatta Nascosta in %s." % lbl(a["hex"]), "order", { "card": c, "who": d, "hex": a["hex"] })
	return total


# ═══ AVANZATA e CORPO A CORPO (O16) ══════════════════════════════════════════

func can_advance(u: Unit, to: Vector2i) -> bool:
	if not in_map(to):
		return false
	var hd: GameState.HexData = s.hex_at(to.x, to.y)
	if hd == null or hd.has_blaze or int(Domain.TERRAIN_MOVE_COST.get(hd.terrain, 1)) >= 99:
		return false
	if s.side_feature_between(u.pos(), to) == Domain.HexsideFeature.CLIFF and s.weapon_carried_by(u.id) != null:
		return false
	return true


func _order_advance(f: int) -> void:
	var group := await _choose_activation(f, Domain.OrderType.ADVANCE)
	var todo: Array = group.map(func(u: Unit) -> String: return u.id)
	var any := false
	while not over and not todo.is_empty():
		var opts: Array = []
		for id in todo:
			var u: Unit = s.unit_by_id(id)
			if u != null and useful(u, Domain.OrderType.ADVANCE):
				opts.append({ "id": "unit", "unit": id, "label": "Avanza con %s" % uname(u) })
		if opts.is_empty():
			break
		var u2: Unit = null
		if opts.size() == 1 and not any:
			u2 = s.unit_by_id(String(opts[0]["unit"]))
		else:
			if any:
				opts.append({ "id": "end", "label": "Termina l'Avanzata" })
			var a := await ask(f, "pick_mover", "AVANZATA · scegli quale unità attivata avanza adesso (un solo esagono, anche in mezzo ai nemici).", opts, { "order": Domain.OrderType.ADVANCE })
			if a.get("id") != "unit":
				break
			u2 = s.unit_by_id(String(a["unit"]))
		todo.erase(u2.id)
		cur_unit = u2.id
		cur_done.append(u2.id)
		var o2: Array = []
		for nb in HexGrid.neighbors(u2.q, u2.r):
			if can_advance(u2, nb):
				o2.append({ "id": "hex", "hex": nb, "label": "%s%s" % [lbl(nb), " — CORPO A CORPO" if enemy_in(nb, f) else ""] })
		if at_edge(opp(f), u2.pos()):
			o2.append({ "id": "exit", "label": "Esci dalla mappa (+PV)" })
		var others := false
		for id3 in todo:
			var o3: Unit = s.unit_by_id(id3)
			if o3 != null and useful(o3, Domain.OrderType.ADVANCE):
				others = true
		# O14.4: almeno un'unità attivata deve eseguire l'Ordine.
		if any or others or o2.is_empty():
			o2.append({ "id": "stay", "label": "%s resta ferma" % u2.unit_name })
		var b := await ask(f, "advance", "AVANZATA · %s: tocca l'esagono adiacente in cui avanzare." % u2.unit_name, o2, { "unit": u2.id })
		match String(b.get("id", "stay")):
			"hex":
				var from := u2.pos()
				var to: Vector2i = b["hex"]
				s.set_unit_pos(u2, to.x, to.y)
				any = true
				say("%s avanza in %s." % [u2.unit_name, lbl(to)], "move", { "unit": u2.id, "from": from, "to": to, "who": f })
				update_objectives()
				await _mines_on(u2, from, to)
				if s.units.has(u2.id):
					await _react_to_entry(f, [u2], to, "advance")
				check_end()
			"exit":
				_exit_unit(f, u2, await _ask_exit_space(f, u2.unit_name))
				any = true


func _melee_hex() -> Vector2i:
	var sides := {}
	for u in s.units.values():
		if not u.is_man():
			continue
		var k: String = u.hex_key()
		if not sides.has(k):
			sides[k] = [false, false, u.pos()]
		sides[k][0 if u.faction == AX else 1] = true
	for k in sides:
		if sides[k][0] and sides[k][1]:
			return sides[k][2]
	return Vector2i(-1, -1)


func _melees(active: int) -> void:
	while not over:
		var h := _melee_hex()
		if h.x < 0:
			return
		await _melee(active, h)


func _melee_fp(f: int, h: Vector2i) -> int:
	var t := 0
	for u in s.men_at(h.x, h.y):
		if u.faction == f:
			# O16.4.1: FP CORRENTE (Comando, soppressione, Filo) + 1 se riquadrato.
			t += maxi(0, Rules.fp_with_command(s, u)) + (1 if u.fp_boxed else 0)
	return t


func _side_at(f: int, h: Vector2i) -> Array:
	return s.men_at(h.x, h.y).filter(func(u: Unit) -> bool: return u.faction == f)


func _melee(active: int, h: Vector2i) -> void:
	var inactive := opp(active)
	say("[b]CORPO A CORPO in %s![/b]" % lbl(h), "melee", { "hex": h, "fx": "melee" })
	for side: int in [inactive, active]:
		while not over:
			var c := find_action(side, "IMBOSCATA")
			var foes := _side_at(opp(side), h)
			if c == null or foes.is_empty() or _side_at(side, h).is_empty():
				break
			var a := await ask(side, "ambush", "CORPO A CORPO in %s · giochi IMBOSCATA? L'avversario deve rompere una sua unità prima dei tiri." % lbl(h),
				[{ "id": "play", "card": hand(side).find(c), "label": "Gioca Imboscata" }, { "id": "no", "label": "No" }], { "hex": h })
			if a.get("id") != "play":
				break
			_discard_from_hand(side, c)
			say("%s: [b]Imboscata![/b]" % side_name(side), "order", { "card": c, "who": side })
			var victim: Unit = foes[0]
			if foes.size() > 1:
				var o: Array = []
				for u: Unit in foes:
					o.append({ "id": "unit", "unit": u.id, "label": "%s%s" % [uname(u), "" if u.efficient else " (già rotta: eliminata)"] })
				var b := await ask(opp(side), "ambush_victim", "IMBOSCATA nemica in %s · scegli quale tua unità si rompe." % lbl(h), o, { "hex": h })
				victim = s.unit_by_id(String(b.get("unit", victim.id)))
			await hit(victim, "Imboscata")
	if over:
		return
	if _side_at(active, h).is_empty() or _side_at(inactive, h).is_empty():
		say("Il corpo a corpo finisce senza tiri: un lato non ha più unità.", "melee")
		check_end()
		return
	var ifp := _melee_fp(inactive, h)
	var afp := _melee_fp(active, h)
	var bunker := s.hex_at(h.x, h.y).fortification in [Domain.Fort.BUNKER, Domain.Fort.PILLBOX]
	var ri := await roll(inactive, "il corpo a corpo dei %s (forza %d)" % [side_name(inactive), ifp],
		func(t: int) -> int: return inactive if t <= 5 else (active if t >= 9 else -1), { "stake": stake_at(h) })
	if over:
		return
	var itot: int = _melee_fp(inactive, h) + int(ri["sum"])
	var abase := _melee_fp(active, h)
	var ra := await roll(active, "il corpo a corpo dei %s (forza %d, da battere %d)" % [side_name(active), abase, itot],
		func(t: int) -> int: return active if abase + t <= itot else inactive, { "stake": stake_at(h) })
	if over:
		return
	var atot: int = _melee_fp(active, h) + int(ra["sum"])
	say("Corpo a corpo: %s %d — %s %d." % [side_name(active), atot, side_name(inactive), itot], "melee", { "hex": h })
	var losers: Array = []
	if atot < itot or (atot == itot):
		losers.append_array(_side_at(active, h))
	if itot < atot or (atot == itot and not bunker):
		losers.append_array(_side_at(inactive, h))
	for u: Unit in losers:
		kill(u, "corpo a corpo")
	for side: int in [active, inactive]:
		if over or _side_at(side, h).is_empty():
			continue
		var nq := find_action(side, "LOTTA SENZA QUARTIERE")
		var ok := nation(side) == "russian" or (nation(side) == "german" and nation(opp(side)) == "russian")
		if nq != null and ok:
			var a2 := await ask(side, "no_quarter", "Hai vinto il corpo a corpo: giochi LOTTA SENZA QUARTIERE (+2 PV)?",
				[{ "id": "play", "card": hand(side).find(nq), "label": "Gioca (+2 PV)" }, { "id": "no", "label": "No" }], { "hex": h })
			if a2.get("id") == "play":
				_discard_from_hand(side, nq)
				add_vp(side, 2, "Lotta senza quartiere")
	update_objectives()
	check_end()


# ═══ RECUPERO (O22) e RITIRATA (O23) ═════════════════════════════════════════

func _rally_morale(u: Unit) -> int:
	return morale_of(u) + Rules.cover_at(s, u.q, u.r, false)


func _order_recover(f: int) -> void:
	s.rally_used.append(f)
	var n := 0
	for u in men(f):
		if u.suppressed:
			u.suppressed = false
			n += 1
	if n > 0:
		say("Recupero: tolta la soppressione a %d unità." % n, "good", { "who": f })
	var broken: Array = s.broken_men_of(f)
	broken.sort_custom(func(a: Unit, b: Unit) -> bool: return (0 if a.is_leader() else 1) < (0 if b.is_leader() else 1))
	for u: Unit in broken:
		if over or not s.units.has(u.id) or u.efficient:
			continue
		var m := _rally_morale(u)
		var r := await roll(f, "il recupero di %s (serve meno di %d)" % [u.unit_name, m],
			func(t: int) -> int: return f if t >= m else opp(f), { "stake": stake_of(u) * 0.6 })
		if over or not s.units.has(u.id):
			continue
		if int(r["sum"]) < m:
			u.efficient = true
			say("%s [b]si riprende[/b]." % uname(u), "good", { "unit": u.id })
		elif int(r["sum"]) == m:
			u.suppressed = true
			say("%s resta rotta ed è soppressa." % uname(u), "bad", { "unit": u.id })
		else:
			say("%s resta rotta." % uname(u), "", { "unit": u.id })


func _rout_targets(_f: int) -> Array:
	var out: Array = []
	for p in [AX, AL]:
		if not s.rally_used.has(p) and not s.broken_men_of(p).is_empty():
			out.append(p)
	return out


func _order_rout(f: int) -> void:
	var tg := _rout_targets(f)
	if tg.is_empty():
		return
	var p: int = tg[0]
	if tg.size() > 1:
		var o: Array = []
		for side: int in [opp(f), f]:
			o.append({ "id": "side", "side": side, "label": "Ritirata sulle unità rotte %s (%d)" % [
				"NEMICHE" if side != f else "TUE", s.broken_men_of(side).size()] })
		var a := await ask(f, "rout_who", "RITIRATA · scegli quale giocatore deve tirare per le sue unità rotte.", o, {})
		p = int(a.get("side", opp(f)))
	s.rally_used.append(p)
	say("Ritirata sulle unità rotte dei %s." % side_name(p), "order", { "who": f })
	for u: Unit in s.broken_men_of(p):
		if over or not s.units.has(u.id) or u.efficient:
			continue
		var m := _rally_morale(u)
		var r := await roll(f, "la ritirata di %s (Morale %d)" % [u.unit_name, m],
			func(t: int) -> int: return p if t >= m else opp(p), { "stake": stake_of(u) * 0.5 })
		if over or not s.units.has(u.id):
			continue
		var t: int = int(r["sum"])
		if t > m:
			await _retreat(u, t - m)
		elif t == m:
			if not u.suppressed:
				u.suppressed = true
				say("%s è soppressa." % uname(u), "bad", { "unit": u.id })
		else:
			say("%s tiene la posizione." % uname(u), "good", { "unit": u.id })
	update_objectives()
	check_end()


func _retreat(u: Unit, n: int) -> void:
	say("%s deve ritirarsi di %d esagoni." % [uname(u), n], "bad", { "unit": u.id })
	for i in n:
		if over or not s.units.has(u.id):
			return
		if at_edge(u.faction, u.pos()):
			kill(u, "in rotta fuori dalla mappa")
			return
		var good: Array = []
		for nb in HexGrid.neighbors(u.q, u.r):
			if not in_map(nb) or edge_dist(u.faction, nb) >= edge_dist(u.faction, u.pos()):
				continue
			if HexGrid.step_cost(s, u.q, u.r, nb.x, nb.y) >= 0 and not enemy_in(nb, u.faction):
				good.append(nb)
		if good.is_empty():
			kill(u, "ritirata impossibile")
			return
		var to: Vector2i = good[0]
		if good.size() > 1:
			var o: Array = []
			for g: Vector2i in good:
				o.append({ "id": "hex", "hex": g, "label": lbl(g) })
			var a := await ask(u.faction, "retreat", "RITIRATA · %s deve arretrare ancora di %d esagoni verso il proprio bordo: scegli dove." % [u.unit_name, n - i],
				o, { "unit": u.id })
			to = a.get("hex", to)
		var from := u.pos()
		s.set_unit_pos(u, to.x, to.y)
		say("%s si ritira in %s." % [u.unit_name, lbl(to)], "move", { "unit": u.id, "from": from, "to": to, "who": u.faction })
		await _mines_on(u, from, to)
	update_objectives()


# ═══ ARTIGLIERIA (O17, O18) ══════════════════════════════════════════════════

func _spotters(f: int) -> Array:
	return men(f).filter(func(u: Unit) -> bool: return u.is_leader() and u.efficient and not u.activated)


func _order_arty_denied(f: int) -> void:
	var r := radio_of(opp(f))
	if r == null:
		return
	if r.efficient:
		r.efficient = false
		say("Artiglieria Negata: la Radio dei %s è fuori uso." % side_name(opp(f)), "bad", { "who": f })
	else:
		s.units.erase(r.id)
		say("Artiglieria Negata: la Radio dei %s, già fuori uso, è eliminata." % side_name(opp(f)), "bad", { "who": f })


func _order_artillery(f: int) -> void:
	var radio := radio_of(f)
	if radio == null:
		return
	if not radio.efficient:
		radio.efficient = true
		say("Accesso alla Batteria: la Radio dei %s torna operativa." % side_name(f), "good", { "who": f })
		return
	var sp := _spotters(f)
	if sp.is_empty():
		return
	var L: Unit = sp[0]
	if sp.size() > 1:
		var o: Array = []
		for u: Unit in sp:
			o.append({ "id": "unit", "unit": u.id, "label": "Osservatore: %s" % uname(u) })
		var a := await ask(f, "spotter", "ARTIGLIERIA · scegli il comandante che fa da OSSERVATORE.", o, {})
		L = s.unit_by_id(String(a.get("unit", L.id)))
	L.activated = true
	var o2: Array = []
	for q in s.map_cols:
		for r in s.map_rows:
			if (q != L.q or r != L.r) and HexGrid.has_los(L.q, L.r, q, r, s):
				o2.append({ "id": "hex", "hex": Vector2i(q, r), "label": lbl(Vector2i(q, r)) })
	if o2.is_empty():
		return
	var b := await ask(f, "arty_target", "ARTIGLIERIA · scegli l'esagono su cui chiamare il tiro (in vista di %s). Colpirà anche i 6 esagoni adiacenti." % L.unit_name, o2, { "unit": L.id })
	var th: Vector2i = b.get("hex", L.pos())
	var k := await ask(f, "arty_kind", "ARTIGLIERIA su %s · tiro esplosivo o cortina fumogena?" % lbl(th),
		[{ "id": "he", "label": "Tiro esplosivo (FP %d)" % Rules.radio_fp_for(radio.unit_name) }, { "id": "smoke", "label": "Cortina fumogena (7 esagoni)" }], { "hex": th })
	var smoke: bool = k.get("id") == "smoke"
	var dist := HexGrid.distance(L.q, L.r, th.x, th.y)
	var hind := hindrance(L, th)
	var need := dist + hind
	say("%s chiama l'artiglieria su %s." % [L.unit_name, lbl(th)], "fire", { "from": L.pos(), "to": th, "who": f })
	var tr := await roll(f, "la precisione dell'artiglieria (serve più di %d)" % need,
		func(t: int) -> int: return f if t <= need else opp(f), { "product": true, "stake": 2.5 })
	if over:
		return
	var accurate: bool = int(tr["sum"]) > need
	var dc := draw_card(f)
	var wd := dc.dice_white if dc != null else _rng.randi_range(1, 6)
	var cd := dc.dice_red if dc != null else _rng.randi_range(1, 6)
	var c := Rules.artillery_drift(s, th.x, th.y, accurate, wd, cd)
	if c.x < 0:
		say("Il colpo %s e finisce fuori mappa: nessun effetto." % ("è preciso ma devia" if accurate else "è impreciso"), "miss")
		await _process_time()
		return
	say("Il tiro %s: cade in [b]%s[/b]." % ["è preciso" if accurate else "è impreciso e devia", lbl(c)], "fire", { "hex": c, "fx": "arty" })
	var blast: Array = [c]
	for nb in HexGrid.neighbors(c.x, c.y):
		if in_map(nb):
			blast.append(nb)
	s.last_impact_hexes = blast
	if smoke:
		for hx: Vector2i in blast:
			var hs: GameState.HexData = s.hex_at(hx.x, hx.y)
			if hs != null and not hs.has_blaze:
				place_smoke(hx)
		say("Cortina fumogena su %s e dintorni." % lbl(c), "order", { "hex": c, "fx": "smoke" })
		await _process_time()
		return
	var fp := Rules.radio_fp_for(radio.unit_name)
	for hx: Vector2i in blast:
		if over:
			return
		var hd: GameState.HexData = s.hex_at(hx.x, hx.y)
		var has_fort := hd != null and (hd.has_foxhole or hd.fortification != Domain.Fort.NONE)
		if s.men_at(hx.x, hx.y).is_empty() and not has_fort:
			continue
		var foes_here := not _side_at(opp(f), hx).is_empty()
		var mine_here := not _side_at(f, hx).is_empty()
		var ir := await roll(f, "l'impatto in %s (FP %d)" % [lbl(hx), fp],
			func(t: int) -> int:
				if foes_here and not mine_here:
					return opp(f) if t >= 9 else (f if t <= 5 else -1)
				if mine_here and not foes_here:
					return f if t >= 8 else -1
				return -1,
			{ "stake": stake_at(hx) * 0.7 })
		if over:
			return
		var woods := 2 if (hd != null and hd.terrain == Domain.TerrainType.WOODS) else 0
		if has_fort and int(ir["sum"]) == Rules.artillery_fort_vulnerability(fp):
			hd.has_foxhole = false
			hd.fortification = Domain.Fort.NONE
			say("La fortificazione in %s è distrutta." % lbl(hx), "bad", { "hex": hx })
		await _defend_hex(f, opp(f), hx, fp + int(ir["sum"]) + woods, true, false, true)
	update_objectives()
	check_end()


# ═══ TEMPO (6) ═══════════════════════════════════════════════════════════════

func _process_time() -> void:
	while not over and not _pending_time.is_empty():
		var f: int = _pending_time.pop_front()
		await _advance_time(f)


func _advance_time(f: int) -> void:
	_reshuffle(f)
	s.time_marker += 1
	say("[b]TEMPO![/b] Il segnalino avanza alla casella %d (Morte Subitanea dalla %d). I %s rimescolano il mazzo." % [
		s.time_marker, s.sudden_death_space, side_name(f)], "time", { "fx": "time" })
	if s.time_marker >= s.sudden_death_space:
		update_objectives()
		if s.chit_control_all and not s.objectives.is_empty():
			var first := s.objectives[0].controller
			var all_same := first != -1
			for o in s.objectives:
				if o.controller != first:
					all_same = false
			if all_same:
				_finish(first, "Controllano tutti gli obiettivi (chit V) al momento della Morte Subitanea.")
				return
		var space := s.time_marker
		var fin := s.vp_tracker + ObjectiveChits.secret_balance(s)
		var lead := s.initiative_holder
		if fin > 0:
			lead = AX
		elif fin < 0:
			lead = AL
		var r := await roll(f, "la MORTE SUBITANEA (la partita finisce con meno di %d)" % space,
			func(t: int) -> int: return opp(lead) if t < space else lead, { "no_trigger": true })
		if over:
			return
		if int(r["sum"]) < space:
			_finish_on_points("Morte Subitanea.")
			return
		say("La partita continua.", "time")
	if s.defender_faction == AX or s.defender_faction == AL:
		add_vp(s.defender_faction, 1, "il Difensore guadagna 1 PV a ogni Tempo")
	# Passo 4: chi ha innescato il Tempo toglie UN Fumo a sua scelta.
	var so: Array = []
	for q in s.map_cols:
		for r in s.map_rows:
			var hd: GameState.HexData = s.hex_at(q, r)
			if hd != null and hd.has_smoke:
				so.append({ "id": "hex", "hex": Vector2i(q, r), "label": "Togli il Fumo %d in %s" % [HexGrid.smoke_of(hd), lbl(Vector2i(q, r))] })
	if not so.is_empty():
		var sh: Vector2i = so[0]["hex"]
		if so.size() > 1:
			var sa := await ask(f, "smoke_remove", "TEMPO · devi togliere UN segnalino Fumo dalla mappa: tocca quale.", so, {})
			sh = sa.get("hex", sh)
		var shd: GameState.HexData = s.hex_at(sh.x, sh.y)
		shd.has_smoke = false
		shd.smoke = 0
		say("Tempo: i %s tolgono il Fumo in %s." % [side_name(f), lbl(sh)], "time", { "hex": sh })
	await _reinforcements()
	# Passo 6: entrambi possono giocare Trincerarsi (A32), prima chi non ha innescato.
	for side: int in [opp(f), f]:
		while not over:
			var c := find_action(side, "TRINCERARSI")
			if c == null:
				break
			var o: Array = []
			var seen := {}
			for u in men(side):
				var hd2: GameState.HexData = s.hex_at(u.q, u.r)
				if seen.has(u.hex_key()) or hd2 == null or hd2.has_foxhole or hd2.has_blaze \
						or hd2.fortification != Domain.Fort.NONE or Rules.is_water_hex(s, u.q, u.r):
					continue
				seen[u.hex_key()] = true
				o.append({ "id": "hex", "hex": u.pos(), "label": "Buche in %s" % lbl(u.pos()) })
			if o.is_empty():
				break
			o.append({ "id": "no", "label": "Non trincerarsi" })
			var a := await ask(side, "dig_in", "TEMPO · puoi giocare TRINCERARSI: scegli un esagono con una tua unità dove scavare le Buche.", o, { "card": hand(side).find(c) })
			if a.get("id") != "hex":
				break
			_discard_from_hand(side, c)
			s.hex_at(a["hex"].x, a["hex"].y).has_foxhole = true
			say("%s: Trincerarsi — Buche in %s." % [side_name(side), lbl(a["hex"])], "order", { "card": c, "who": side, "hex": a["hex"] })


func _edge_hex(f: int, need_icons: int) -> Vector2i:
	var cands := edge_hexes(f)
	var best: Vector2i = cands[cands.size() / 2] if not cands.is_empty() else Vector2i(0, 0)
	var best_n := 99
	for h: Vector2i in cands:
		var hd: GameState.HexData = s.hex_at(h.x, h.y)
		if hd == null or hd.has_blaze or int(Domain.TERRAIN_MOVE_COST.get(hd.terrain, 1)) >= 99 or enemy_in(h, f):
			continue
		var n := s.soldier_icons_at(h.x, h.y)
		if n + need_icons <= 7 and n < best_n:
			best_n = n
			best = h
	return best


## Passo 5 del Tempo: il proprietario piazza ogni rinforzo in un esagono del
## proprio bordo (prima il giocatore non attivo).
func _place_arrival(u: Unit) -> void:
	var o: Array = []
	for h: Vector2i in edge_hexes(u.faction):
		var hd: GameState.HexData = s.hex_at(h.x, h.y)
		if hd == null or hd.has_blaze or int(Domain.TERRAIN_MOVE_COST.get(hd.terrain, 1)) >= 99 or enemy_in(h, u.faction):
			continue
		var n := 0
		for m in _side_at(u.faction, h):
			if m.id != u.id:
				n += m.soldier_icons()
		if n + u.soldier_icons() <= 7:
			o.append({ "id": "hex", "hex": h, "label": lbl(h) })
	if o.size() < 2 or over:
		return
	var a := await ask(u.faction, "place_unit", "RINFORZI · %s: tocca l'esagono del tuo bordo in cui entra." % u.unit_name, o, { "unit": u.id })
	var h2: Vector2i = a.get("hex", u.pos())
	s.set_unit_pos(u, h2.x, h2.y)


func _reinforcements() -> void:
	var arrivals: Array = []
	var waiting: Array = []
	for grp in s.reinforcements:
		if int(grp.get("space", 99)) > s.time_marker:
			waiting.append(grp)
			continue
		var f := int(grp.get("faction", AX))
		var n := 0
		for fo in grp.get("forces", []):
			for _k in int(fo.get("n", 1)):
				_team_seq += 1
				var id := "R-%s-%d" % [Domain.FACTION_SHORT.get(f, "U"), _team_seq]
				var pos := _edge_hex(f, 4)
				var nat := String(fo.get("nat", ""))
				var u := UnitChart.build_unit(id, f, String(fo.get("tipo", "")), pos.x, pos.y, nat)
				s.units[id] = u
				UnitChart.apply_broken_side(u, UnitChart.nation_code(nation(f)))
				if u.is_man():
					arrivals.append(u)
				n += 1
		if n > 0:
			say("Rinforzi per i %s: %d unità entrano dal loro bordo." % [side_name(f), n], "good", { "who": f })
	s.reinforcements = waiting
	var out: Array = []
	for e in s.exited_units:
		if int(e.get("space", 99)) > s.time_marker:
			out.append(e)
			continue
		var u: Unit = e["unit"]
		var pos := _edge_hex(u.faction, u.soldier_icons())
		u.q = pos.x
		u.r = pos.y
		u.activated = false
		s.units[u.id] = u
		var w: Unit = e.get("weapon")
		if w != null:
			w.q = pos.x
			w.r = pos.y
			w.carrier_id = u.id
			s.units[w.id] = w
		arrivals.append(u)
		say("%s rientra dal proprio bordo come rinforzo." % u.unit_name, "good", { "unit": u.id })
	s.exited_units = out
	for side: int in [opp(s.active_faction), s.active_faction]:
		for u: Unit in arrivals:
			if u.faction == side and s.units.has(u.id) and not over:
				await _place_arrival(u)
	if not arrivals.is_empty():
		_refit_weapons(AX)
		_refit_weapons(AL)
		_assign_carriers()
		update_objectives()


# ═══ Eventi gestiti qui (gli altri restano in Events.gd) ═════════════════════

## Ritorna true se l'evento è stato risolto da questa funzione.
func _event_native(c: Card, f: int) -> bool:
	match c.event_name:
		"CRATERI", "TRAPPOLA ESPLOSIVA":
			var h := random_hex(f)
			var hd: GameState.HexData = s.hex_at(h.x, h.y)
			if hd == null or hd.has_blaze or hd.has_foxhole or hd.fortification != Domain.Fort.NONE or Rules.is_water_hex(s, h.x, h.y):
				say("   Esagono casuale %s: nessun effetto." % lbl(h), "fate", { "hex": h })
			elif c.event_name == "CRATERI":
				hd.has_foxhole = true
				say("   Crateri: Buche in %s." % lbl(h), "fate", { "hex": h })
			else:
				hd.fortification = Domain.Fort.MINES
				say("   Trappola esplosiva: Mine in %s." % lbl(h), "fate", { "hex": h })
			return true
		"NEBBIA DI GUERRA":
			for side: int in [AX, AL]:
				var hd2 := hand(side)
				if not hd2.is_empty():
					var c2: Card = hd2[_rng.randi_range(0, hd2.size() - 1)]
					_discard_from_hand(side, c2)
			say("   Nebbia di guerra: ogni giocatore perde una carta a caso dalla mano.", "fate")
			return true
		"SPIONAGGIO":
			var foe := opp(f)
			if hand(foe).is_empty():
				return true
			var o: Array = []
			var hf := hand(foe)
			for i in hf.size():
				o.append({ "id": "card", "index": i, "label": "Scarta: %s / %s" % [
					String(Domain.ORDER_LABELS.get(hf[i].order, "?")), hf[i].action_name.capitalize()] })
			o.append({ "id": "no", "label": "Non scartare nulla" })
			var a := await ask(f, "interrogation", "SPIONAGGIO · vedi la mano dell'avversario: puoi fargli scartare una carta.", o, {})
			if a.get("id") == "card":
				_discard_from_hand(foe, hf[int(a["index"])])
				say("   Spionaggio: i %s scartano una carta scelta dall'avversario." % side_name(foe), "fate")
			return true
		"DIVIDERSI":
			var o2: Array = []
			for u in men(f):
				if u.type == Domain.UnitType.SQUAD:
					o2.append({ "id": "unit", "unit": u.id, "label": "Dividi %s in due Team" % uname(u) })
			if o2.is_empty():
				say("   Dividersi: nessuna Squadra da dividere.", "fate")
				return true
			o2.append({ "id": "no", "label": "Non dividere nessuna Squadra" })
			var b := await ask(f, "deploy", "DIVIDERSI · puoi sostituire una tua Squadra con due Team.", o2, {})
			if b.get("id") == "unit":
				_deploy(s.unit_by_id(String(b["unit"])))
			return true
		"RINFORZI":
			var it := await _support_roll(f, "Rinforzi", true)
			if it.is_empty() or over:
				return true
			if String(it["tipo"]) == "radio":
				if radio_of(f) != null:
					say("   Rinforzi: %s, ma hai già una Radio: nessun effetto." % String(it["nome"]), "fate")
				else:
					_team_seq += 1
					var rd := UnitChart.build_unit("S-%s-%d" % [Domain.FACTION_SHORT.get(f, "U"), _team_seq], f, String(it["arma"]), -1, -1,
						UnitChart.nation_code(nation(f)))
					s.units[rd.id] = rd
					_assign_radio(rd)
					say("   Rinforzi: i %s ricevono una %s." % [side_name(f), String(it["nome"])], "fate")
				return true
			var o3: Array = []
			for h: Vector2i in edge_hexes(f):
				var hd3: GameState.HexData = s.hex_at(h.x, h.y)
				if hd3 == null or hd3.has_blaze or int(Domain.TERRAIN_MOVE_COST.get(hd3.terrain, 1)) >= 99 or enemy_in(h, f):
					continue
				if s.soldier_icons_at(h.x, h.y) + 4 <= 7:
					o3.append({ "id": "hex", "hex": h, "label": lbl(h) })
			if o3.is_empty():
				say("   Rinforzi: nessun esagono libero sul bordo amico.", "fate")
				return true
			var c3 := await ask(f, "place_unit", "RINFORZI · %s: scegli l'esagono del tuo bordo in cui entra." % String(it["nome"]), o3, {})
			var h3: Vector2i = c3.get("hex", o3[0]["hex"])
			_spawn_support(f, it, h3)
			say("   Rinforzi: %s entra in %s." % [String(it["nome"]), lbl(h3)], "fate", { "hex": h3 })
			return true
		"SACCHEGGIO":
			var weapons: Array = s.graves.filter(func(x: Unit) -> bool: return x.is_weapon())
			var bare: Array = men(f).filter(func(x: Unit) -> bool: return s.weapon_carried_by(x.id) == null)
			if weapons.is_empty() or bare.is_empty():
				say("   Saccheggio: nessuna arma eliminata da recuperare (o nessuna unità senza arma).", "fate")
				return true
			var o4: Array = []
			for w: Unit in weapons:
				o4.append({ "id": "weapon", "weapon": w, "label": "Recupera %s (FP %d, gittata %d)" % [w.unit_name, w.fp, w.range] })
			o4.append({ "id": "no", "label": "Non recuperare nulla" })
			var a4 := await ask(f, "scrounge", "SACCHEGGIO · puoi rimettere in gioco un'arma eliminata, affidandola a una tua unità senza arma.", o4, {})
			if a4.get("id") != "weapon":
				return true
			var wpn: Unit = a4["weapon"]
			var o5: Array = []
			for m: Unit in bare:
				o5.append({ "id": "unit", "unit": m.id, "label": uname(m) })
			var a5 := await ask(f, "scrounge_to", "SACCHEGGIO · scegli a quale tua unità dare %s." % wpn.unit_name, o5, {})
			var tgt: Unit = s.unit_by_id(String(a5.get("unit", bare[0].id)))
			s.graves.erase(wpn)
			wpn.faction = f
			wpn.efficient = true
			wpn.carrier_id = tgt.id
			wpn.q = tgt.q
			wpn.r = tgt.r
			s.units[wpn.id] = wpn
			say("   Saccheggio: %s recupera %s." % [uname(tgt), wpn.unit_name], "fate", { "hex": tgt.pos() })
			return true
		"PROCEDERE FERITI":
			var dead: Array = s.graves.filter(func(x: Unit) -> bool: return x.is_man())
			if dead.is_empty():
				say("   Procedere Feriti: nessuna unità eliminata da far rientrare.", "fate")
				return true
			var o6: Array = []
			for x: Unit in dead:
				o6.append({ "id": "grave", "grave": x, "label": "%s (%s)" % [x.unit_name, side_name(x.faction)] })
			var a6 := await ask(f, "walking_wounded", "PROCEDERE FERITI · scegli un'unità eliminata (tua o nemica): torna in gioco ROTTA dentro o accanto a un esagono casuale.", o6, {})
			var back: Unit = a6.get("grave", dead[0])
			var rh := random_hex(f)
			var spots2 := _placeable_around(rh, back.faction, back.soldier_icons())
			spots2 = spots2.filter(func(h: Vector2i) -> bool: return not enemy_in(h, back.faction))
			if spots2.is_empty():
				say("   Procedere Feriti: esagono casuale %s, nessun posto dove metterla." % lbl(rh), "fate", { "hex": rh })
				return true
			var o7: Array = []
			for h: Vector2i in spots2:
				o7.append({ "id": "hex", "hex": h, "label": lbl(h) })
			var a7 := await ask(f, "place_unit", "PROCEDERE FERITI · esagono casuale %s: scegli dove rientra %s (dentro o adiacente)." % [lbl(rh), back.unit_name], o7, { "hex": rh })
			var h7: Vector2i = a7.get("hex", spots2[0])
			s.graves.erase(back)
			back.q = h7.x
			back.r = h7.y
			back.activated = false
			back.suppressed = false
			back.efficient = false
			s.units[back.id] = back
			s.casualties[back.faction] = maxi(0, int(s.casualties.get(back.faction, 0)) - 1)
			say("   Procedere Feriti: %s dei %s rientra rotta in %s." % [back.unit_name, side_name(back.faction), lbl(h7)], "fate", { "hex": h7 })
			update_objectives()
			return true
		"White Phosphorus":
			var o8: Array = []
			var seen8 := {}
			for u in men(f):
				if u.type != Domain.UnitType.SQUAD or not u.efficient:
					continue
				for nb in HexGrid.neighbors(u.q, u.r):
					if not in_map(nb) or seen8.has(nb):
						continue
					var hd8: GameState.HexData = s.hex_at(nb.x, nb.y)
					if hd8 == null or hd8.has_blaze or Rules.is_water_hex(s, nb.x, nb.y):
						continue
					seen8[nb] = true
					o8.append({ "id": "hex", "hex": nb, "label": "Fosforo in %s" % lbl(nb) })
			if o8.is_empty():
				say("   Fosforo bianco: nessuna tua Squadra efficiente può lanciarlo.", "fate")
				return true
			o8.append({ "id": "no", "label": "Non usare il fosforo" })
			var a8 := await ask(f, "phosphorus", "FOSFORO BIANCO · puoi mettere Fumo in un esagono adiacente a una tua Squadra efficiente: chi ha unità in quell'esagono deve romperne una.", o8, {})
			if a8.get("id") != "hex":
				return true
			var h8: Vector2i = a8["hex"]
			var sv8 := place_smoke(h8)
			say("   Fosforo bianco in %s: Fumo %d." % [lbl(h8), sv8], "fate", { "hex": h8, "fx": "smoke" })
			for side: int in [opp(f), f]:
				var here := _side_at(side, h8)
				if here.is_empty():
					continue
				var victim: Unit = here[0]
				if here.size() > 1:
					var o9: Array = []
					for x: Unit in here:
						o9.append({ "id": "unit", "unit": x.id, "label": uname(x) })
					var a9 := await ask(side, "ambush_victim", "FOSFORO BIANCO in %s · scegli quale tua unità si rompe." % lbl(h8), o9, { "hex": h8 })
					victim = s.unit_by_id(String(a9.get("unit", victim.id)))
				await hit(victim, "Fosforo bianco")
			return true
	return await _event_more(c, f)


## ── Eventi rifatti nella v0.52 (prima erano approssimati o senza effetto) ──

## Scelta generica legata a un Evento. Ogni opzione porta un «score» (quanto
## conviene a chi sceglie): l'IA prende la più alta. Con una sola opzione
## obbligata non si chiede nulla. Ritorna l'opzione scelta.
func _event_choice(f: int, title: String, o: Array, must: bool, no_label: String = "Non farlo") -> Dictionary:
	if o.is_empty():
		return {}
	if not must:
		o.append({ "id": "no", "label": no_label, "score": 0.0 })
	if o.size() == 1:
		return o[0]
	return await ask(f, "event_choice", title, o, {})


## Quanto vale per `f` un effetto DANNOSO su `u` (positivo se `u` è nemica).
func _harm(u: Unit, f: int) -> float:
	return stake_of(u) * (1.0 if u.faction != f else -1.2)


func _unit_opts(units: Array, f: int, harmful: bool, verb: String) -> Array:
	var o: Array = []
	for u: Unit in units:
		o.append({ "id": "unit", "unit": u.id, "score": _harm(u, f) * (1.0 if harmful else -1.0),
			"label": "%s %s%s" % [verb, uname(u), "" if u.faction == f else " (nemica)"] })
	return o


## Mette un Incendio in `h` (E46/E48): via Fumo e Fortificazioni; chi c'è dentro
## viene spostato dal proprietario in un esagono adiacente, o è eliminato.
func _set_blaze(h: Vector2i) -> void:
	var hd: GameState.HexData = s.hex_at(h.x, h.y)
	if hd == null or hd.has_blaze or Rules.is_water_hex(s, h.x, h.y):
		return
	hd.has_blaze = true
	hd.has_smoke = false
	hd.smoke = 0
	hd.has_foxhole = false
	hd.fortification = Domain.Fort.NONE
	say("   Incendio in %s." % lbl(h), "fate", { "hex": h })
	for side: int in [opp(s.active_faction), s.active_faction]:
		for u: Unit in _side_at(side, h):
			var o: Array = []
			for nb in HexGrid.neighbors(h.x, h.y):
				if not in_map(nb):
					continue
				var nd: GameState.HexData = s.hex_at(nb.x, nb.y)
				if nd == null or nd.has_blaze or int(Domain.TERRAIN_MOVE_COST.get(nd.terrain, 1)) >= 99 or enemy_in(nb, side):
					continue
				o.append({ "id": "hex", "hex": nb, "label": lbl(nb), "score": float(Rules.cover_at(s, nb.x, nb.y, false)) })
			if o.is_empty():
				kill(u, "intrappolata dall'incendio")
				continue
			var a := await _event_choice(side, "INCENDIO in %s · %s deve uscire: tocca l'esagono adiacente in cui si sposta." % [lbl(h), u.unit_name], o, true)
			var to: Vector2i = a.get("hex", o[0]["hex"])
			s.set_unit_pos(u, to.x, to.y)
			say("   %s fugge dall'incendio in %s." % [u.unit_name, lbl(to)], "move", { "unit": u.id, "from": h, "to": to, "who": side })
	update_objectives()


func _event_more(c: Card, f: int) -> bool:
	var d := opp(f)
	match c.event_name:
		"SUPPORTO AEREO":
			var rh := random_hex(f)
			var hexes: Array = []
			var bd := 999
			for u in s.units.values():
				if not u.is_man():
					continue
				var dd := HexGrid.distance(rh.x, rh.y, u.q, u.r)
				if dd < bd:
					bd = dd
					hexes = [u.pos()]
				elif dd == bd and not hexes.has(u.pos()):
					hexes.append(u.pos())
			var o: Array = []
			for h: Vector2i in hexes:
				var sc := 0.0
				var names: Array = []
				for u in s.men_at(h.x, h.y):
					sc += _harm(u, f)
					names.append(u.unit_name)
				o.append({ "id": "hex", "hex": h, "score": sc, "label": "Colpisci %s: %s" % [lbl(h), ", ".join(names)] })
			var a := await _event_choice(f, "SUPPORTO AEREO · esagono casuale %s: puoi ROMPERE tutte le unità nell'esagono occupato più vicino (amiche comprese)." % lbl(rh), o, false, "Non chiamare l'attacco")
			if a.get("id", "no") == "hex":
				var th: Vector2i = a["hex"]
				say("   Supporto aereo su %s!" % lbl(th), "fate", { "hex": th, "fx": "arty" })
				for u in s.men_at(th.x, th.y):
					await hit(u, "Supporto aereo")
			else:
				say("   Supporto aereo (esagono casuale %s): nessun attacco." % lbl(rh), "fate", { "hex": rh })
			return true
		"MACERIE":
			var rh2 := random_hex(f)
			var hd2: GameState.HexData = s.hex_at(rh2.x, rh2.y)
			if hd2 == null or hd2.has_blaze or hd2.has_foxhole or hd2.fortification != Domain.Fort.NONE or Rules.is_water_hex(s, rh2.x, rh2.y):
				say("   Macerie, esagono casuale %s: nessun effetto." % lbl(rh2), "fate", { "hex": rh2 })
			else:
				hd2.fortification = Domain.Fort.WIRE
				say("   Macerie: Filo spinato in %s." % lbl(rh2), "fate", { "hex": rh2 })
			return true
		"SHOCK DA COMBATTIMENTO":
			var rh3 := random_hex(f)
			var near: Array = []
			var bd3 := 999
			for u in s.units.values():
				if not u.is_man():
					continue
				var dd3 := HexGrid.distance(rh3.x, rh3.y, u.q, u.r)
				if dd3 < bd3:
					bd3 = dd3
					near = [u]
				elif dd3 == bd3:
					near.append(u)
			var a3 := await _event_choice(f, "SHOCK DA COMBATTIMENTO · esagono casuale %s: più unità sono alla stessa distanza, scegli quale si rompe." % lbl(rh3), _unit_opts(near, f, true, "Rompi"), true)
			var v3: Unit = s.unit_by_id(String(a3.get("unit", "")))
			if v3 != null:
				await hit(v3, "Shock da combattimento (esagono casuale %s)" % lbl(rh3))
			return true
		"UCCISO IN AZIONE":
			var br: Array = []
			for u in s.units.values():
				if u.is_man() and not u.efficient:
					br.append(u)
			if br.is_empty():
				say("   Ucciso in azione: nessuna unità rotta in gioco.", "fate")
				return true
			var a4 := await _event_choice(f, "UCCISO IN AZIONE · devi scegliere un'unità ROTTA (tua o nemica): è eliminata.", _unit_opts(br, f, true, "Elimina"), true)
			var v4: Unit = s.unit_by_id(String(a4.get("unit", "")))
			if v4 != null:
				kill(v4, "Ucciso in azione")
			return true
		"INFILTRAZIONI":
			var it := await _support_roll(f, "Infiltrazioni", false)
			if it.is_empty() or over:
				return true
			var rh5 := random_hex(f)
			var o5: Array = []
			for h: Vector2i in _placeable_around(rh5, f, 4):
				if not enemy_in(h, f):
					o5.append({ "id": "hex", "hex": h, "label": lbl(h), "score": float(Rules.cover_at(s, h.x, h.y, false)) + (2.0 if s.objective_at(h.x, h.y) != null else 0.0) })
			if o5.is_empty():
				say("   Infiltrazioni: esagono casuale %s, nessun posto dove comparire." % lbl(rh5), "fate", { "hex": rh5 })
				return true
			var a5 := await _event_choice(f, "INFILTRAZIONI · %s compare dentro o accanto all'esagono casuale %s: tocca dove." % [String(it["nome"]), lbl(rh5)], o5, true)
			var h5: Vector2i = a5.get("hex", o5[0]["hex"])
			_spawn_support(f, it, h5)
			say("   Infiltrazioni: %s compare in %s." % [String(it["nome"]), lbl(h5)], "fate", { "hex": h5, "who": f })
			update_objectives()
			return true
		"FUOCO DI SOPPRESSIONE":
			var mgs: Array = []
			for w in s.units.values():
				if w.is_weapon() and w.faction == f and w.efficient and w.unit_class == Domain.UnitClass.MG and not is_radio(w) and special_kind(w) == "":
					var cr: Unit = s.unit_by_id(w.carrier_id)
					if cr != null and cr.efficient and not cr.suppressed:
						mgs.append(w)
			var tg: Array = []
			for e in men(d):
				if e.suppressed:
					continue
				for w: Unit in mgs:
					var dd6 := HexGrid.distance(w.q, w.r, e.q, e.r)
					if dd6 >= 1 and dd6 <= Rules.range_with_command(s, w) and HexGrid.has_los(w.q, w.r, e.q, e.r, s):
						tg.append(e)
						break
			if tg.is_empty():
				say("   Fuoco di soppressione: nessun nemico a tiro di una tua mitragliatrice.", "fate")
				return true
			var a6 := await _event_choice(f, "FUOCO DI SOPPRESSIONE · puoi SOPPRIMERE un'unità nemica a tiro e in vista di una tua mitragliatrice.", _unit_opts(tg, f, true, "Sopprimi"), false)
			var v6: Unit = s.unit_by_id(String(a6.get("unit", "")))
			if v6 != null:
				v6.suppressed = true
				say("   Fuoco di soppressione: %s è soppressa." % uname(v6), "fate", { "unit": v6.id })
			return true
		"ACQUATTARSI":
			var n7 := 0
			for u in men(f):
				if u.type != Domain.UnitType.SQUAD or u.suppressed:
					continue
				var in_cmd := false
				for L in men(f):
					if L.is_leader() and HexGrid.distance(L.q, L.r, u.q, u.r) <= maxi(L.command, 0):
						in_cmd = true
				if not in_cmd:
					u.suppressed = true
					n7 += 1
			say("   Acquattarsi: %d Squadre dei %s fuori dal raggio di un comandante sono soppresse." % [n7, side_name(f)], "fate")
			return true
		"TEMPRATI DALLA GUERRA":
			var c8: Array = men(f).filter(func(x: Unit) -> bool: return not x.veteran)
			if c8.is_empty():
				return true
			var o8: Array = []
			for u: Unit in c8:
				o8.append({ "id": "unit", "unit": u.id, "score": stake_of(u) + (0.5 if s.weapon_carried_by(u.id) != null else 0.0), "label": "Veterana: %s" % uname(u) })
			var a8 := await _event_choice(f, "TEMPRATI DALLA GUERRA · scegli una tua unità: diventa VETERANA (+1 a FP, gittata, movimento e morale).", o8, true)
			var v8: Unit = s.unit_by_id(String(a8.get("unit", "")))
			if v8 != null:
				v8.veteran = true
				say("   Temprati dalla guerra: %s è veterana." % uname(v8), "fate", { "unit": v8.id })
			return true
		"MEDICO":
			var br9: Array = []
			for u in s.units.values():
				if u.is_man() and not u.efficient:
					br9.append(u)
			if br9.is_empty():
				say("   Medico: nessuna unità rotta in gioco.", "fate")
				return true
			var a9 := await _event_choice(f, "MEDICO · devi scegliere un'unità ROTTA (tua o nemica): si riprende.", _unit_opts(br9, f, false, "Riprendi"), true)
			var v9: Unit = s.unit_by_id(String(a9.get("unit", "")))
			if v9 != null:
				v9.efficient = true
				say("   Medico: %s si riprende." % uname(v9), "fate", { "unit": v9.id })
			return true
		"BREZZA":
			var removed := 0
			var blazes: Array = []
			for q in s.map_cols:
				for r in s.map_rows:
					var hd10: GameState.HexData = s.hex_at(q, r)
					if hd10 == null:
						continue
					if hd10.has_smoke:
						hd10.has_smoke = false
						hd10.smoke = 0
						removed += 1
					if hd10.has_blaze:
						blazes.append(Vector2i(q, r))
			say("   Brezza: tolti %d segnalini Fumo; vento in direzione %d." % [removed, c.dice_white], "fate")
			for b: Vector2i in blazes:
				var to10 := Rules.artillery_drift(s, b.x, b.y, false, c.dice_white, 1)
				if to10.x >= 0 and in_map(to10):
					await _set_blaze(to10)
			return true
		"INCENDIO":
			var rh11 := random_hex(f)
			var hd11: GameState.HexData = s.hex_at(rh11.x, rh11.y)
			if hd11 == null or hd11.has_blaze or Rules.is_water_hex(s, rh11.x, rh11.y):
				say("   Incendio, esagono casuale %s: nessun effetto." % lbl(rh11), "fate", { "hex": rh11 })
			else:
				await _set_blaze(rh11)
			return true
		"POLVERE":
			var rh12 := random_hex(f)
			var hd12: GameState.HexData = s.hex_at(rh12.x, rh12.y)
			if hd12 == null or hd12.has_blaze or Rules.is_water_hex(s, rh12.x, rh12.y):
				say("   Polvere, esagono casuale %s: nessun effetto." % lbl(rh12), "fate", { "hex": rh12 })
			else:
				say("   Polvere: Fumo %d in %s." % [place_smoke(rh12), lbl(rh12)], "fate", { "hex": rh12, "fx": "smoke" })
			return true
		"EROE":
			for u in men(f):
				if u.hero:
					say("   Eroe: l'Eroe dei %s è già in gioco." % side_name(f), "fate")
					return true
			var o13: Array = []
			var seen13 := {}
			for u in men(f):
				if seen13.has(u.hex_key()):
					continue
				seen13[u.hex_key()] = true
				var icons := 0
				var brk := 0.0
				for m in _side_at(f, u.pos()):
					icons += m.soldier_icons()
					if not m.efficient:
						brk += stake_of(m)
				if icons + 1 <= 7:
					o13.append({ "id": "hex", "hex": u.pos(), "label": lbl(u.pos()), "score": 1.0 + brk + (1.0 if s.objective_at(u.q, u.r) != null else 0.0) })
			if o13.is_empty():
				return true
			var a13 := await _event_choice(f, "EROE · compare il tuo Eroe: tocca l'esagono, fra quelli con tue unità, in cui metterlo. Potrà far riprendere un'unità rotta lì presente.", o13, true)
			var h13: Vector2i = a13.get("hex", o13[0]["hex"])
			_team_seq += 1
			var hero := UnitChart.build_unit("HERO-%s-%d" % [Domain.FACTION_SHORT.get(f, "U"), _team_seq], f, "Hero", h13.x, h13.y, UnitChart.nation_code(nation(f)))
			hero.hero = true
			hero.unit_name = "Eroe"
			s.units[hero.id] = hero
			UnitChart.apply_broken_side(hero, UnitChart.nation_code(nation(f)))
			say("   Eroe: un Eroe dei %s compare in %s!" % [side_name(f), lbl(h13)], "fate", { "hex": h13, "who": f })
			var br13: Array = _side_at(f, h13).filter(func(x: Unit) -> bool: return not x.efficient)
			if not br13.is_empty():
				var a13b := await _event_choice(f, "EROE · puoi far RIPRENDERE un'unità rotta nell'esagono dell'Eroe.", _unit_opts(br13, f, false, "Riprendi"), false)
				var v13: Unit = s.unit_by_id(String(a13b.get("unit", "")))
				if v13 != null:
					v13.efficient = true
					say("   L'Eroe rincuora %s: si riprende." % uname(v13), "fate", { "unit": v13.id })
			return true
		"INTERDIZIONE":
			var c14: Array = []
			for u in s.units.values():
				if u.is_man() and not u.suppressed and Rules.cover_at(s, u.q, u.r, false) < 1:
					c14.append(u)
			if c14.is_empty():
				say("   Interdizione: nessuna unità allo scoperto.", "fate")
				return true
			var a14 := await _event_choice(f, "INTERDIZIONE · devi SOPPRIMERE un'unità (tua o nemica) che sta in un esagono con copertura inferiore a 1.", _unit_opts(c14, f, true, "Sopprimi"), true)
			var v14: Unit = s.unit_by_id(String(a14.get("unit", "")))
			if v14 != null:
				v14.suppressed = true
				say("   Interdizione: %s è soppressa." % uname(v14), "fate", { "unit": v14.id })
			return true
		"TRINCERAMENTO":
			var o15: Array = []
			var seen15 := {}
			for u in men(f):
				var hd15: GameState.HexData = s.hex_at(u.q, u.r)
				if seen15.has(u.hex_key()) or hd15 == null or hd15.has_foxhole or hd15.has_blaze or hd15.fortification != Domain.Fort.NONE or Rules.is_water_hex(s, u.q, u.r):
					continue
				seen15[u.hex_key()] = true
				o15.append({ "id": "hex", "hex": u.pos(), "label": "Buche in %s" % lbl(u.pos()),
					"score": stake_at(u.pos(), f) + (2.0 if s.objective_at(u.q, u.r) != null else 0.0) - Rules.cover_at(s, u.q, u.r, false) * 0.5 })
			var a15 := await _event_choice(f, "TRINCERAMENTO · puoi mettere delle Buche in un esagono occupato da tue unità.", o15, false)
			if a15.get("id", "no") == "hex":
				s.hex_at(a15["hex"].x, a15["hex"].y).has_foxhole = true
				say("   Trinceramento: Buche in %s." % lbl(a15["hex"]), "fate", { "hex": a15["hex"] })
			return true
		"PROMOZIONE SUL CAMPO":
			for u in men(f):
				if u.unit_name == "Soldato semplice":
					say("   Promozione sul campo: il Soldato semplice è già in gioco.", "fate")
					return true
			var br16: Array = s.broken_men_of(f)
			var o16: Array = []
			var seen16 := {}
			for u: Unit in br16:
				if seen16.has(u.hex_key()):
					continue
				seen16[u.hex_key()] = true
				var ic := 0
				for m in _side_at(f, u.pos()):
					ic += m.soldier_icons()
				if ic + 1 <= 7:
					o16.append({ "id": "hex", "hex": u.pos(), "label": lbl(u.pos()), "score": stake_at(u.pos(), f) })
			var a16 := await _event_choice(f, "PROMOZIONE SUL CAMPO · puoi far comparire il Soldato semplice (Morale 6, Comando 2) nell'esagono di una tua unità rotta.", o16, false)
			if a16.get("id", "no") == "hex":
				var h16: Vector2i = a16["hex"]
				_team_seq += 1
				var pv := UnitChart.build_unit("PVT-%s-%d" % [Domain.FACTION_SHORT.get(f, "U"), _team_seq], f, "Private", h16.x, h16.y, UnitChart.nation_code(nation(f)))
				pv.unit_name = "Soldato semplice"
				s.units[pv.id] = pv
				UnitChart.apply_broken_side(pv, UnitChart.nation_code(nation(f)))
				say("   Promozione sul campo: un Soldato semplice prende il comando in %s." % lbl(h16), "fate", { "hex": h16, "who": f })
			return true
		"PRIGIONIERI DI GUERRA":
			var c17: Array = []
			for u: Unit in s.broken_men_of(f):
				var near17 := enemy_in(u.pos(), f)
				for nb in HexGrid.neighbors(u.q, u.r):
					if in_map(nb) and enemy_in(nb, f):
						near17 = true
				if near17:
					c17.append(u)
			if c17.is_empty():
				say("   Prigionieri di guerra: nessuna unità rotta dei %s a contatto col nemico." % side_name(f), "fate")
				return true
			var o17: Array = []
			for u: Unit in c17:
				o17.append({ "id": "unit", "unit": u.id, "score": -stake_of(u), "label": "Si arrende %s" % uname(u) })
			var a17 := await _event_choice(f, "PRIGIONIERI DI GUERRA · devi scegliere una tua unità rotta a contatto col nemico: è eliminata.", o17, true)
			var v17: Unit = s.unit_by_id(String(a17.get("unit", "")))
			if v17 != null:
				kill(v17, "fatta prigioniera")
			return true
		"COMMISSARIO":
			var rs := AX if nation(AX) == "russian" else (AL if nation(AL) == "russian" else -1)
			if rs < 0 or s.broken_men_of(rs).is_empty():
				say("   Commissario: nessuna unità sovietica rotta.", "fate")
				return true
			var o18: Array = []
			for u: Unit in s.broken_men_of(rs):
				o18.append({ "id": "unit", "unit": u.id, "score": Bot.p_2d6_lt(morale_of(u) + 1) * stake_of(u) - (1.0 - Bot.p_2d6_lt(morale_of(u) + 1)) * stake_of(u), "label": "%s (Morale %d)" % [uname(u), morale_of(u)] })
			var a18 := await _event_choice(rs, "COMMISSARIO · scegli una tua unità rotta: tiri i dadi, se superi il suo Morale è eliminata, altrimenti si riprende.", o18, true)
			var v18: Unit = s.unit_by_id(String(a18.get("unit", "")))
			if v18 != null:
				var m18 := morale_of(v18)
				var r18 := await roll(rs, "il Commissario su %s (Morale %d)" % [v18.unit_name, m18], Callable(), { "no_trigger": true })
				if int(r18["sum"]) > m18:
					kill(v18, "il Commissario")
				else:
					v18.efficient = true
					say("   Commissario: %s si riprende." % uname(v18), "fate", { "unit": v18.id })
			return true
		"ZAPPATORI":
			var o19: Array = []
			for q in s.map_cols:
				for r in s.map_rows:
					var hd19: GameState.HexData = s.hex_at(q, r)
					if hd19 == null or not (hd19.fortification in [Domain.Fort.MINES, Domain.Fort.WIRE]):
						continue
					var h19 := Vector2i(q, r)
					var mine := 99
					var foe := 99
					for u in s.units.values():
						if u.is_man():
							var dd19 := HexGrid.distance(u.q, u.r, q, r)
							if u.faction == f:
								mine = mini(mine, dd19)
							else:
								foe = mini(foe, dd19)
					o19.append({ "id": "hex", "hex": h19, "score": float(foe - mine) * (-1.0 if is_defender(f) else 1.0),
						"label": "Togli %s in %s" % ["le Mine" if hd19.fortification == Domain.Fort.MINES else "il Filo", lbl(h19)] })
			if o19.is_empty():
				say("   Zappatori: nessun campo minato o reticolato sulla mappa.", "fate")
				return true
			var a19 := await _event_choice(f, "ZAPPATORI · puoi togliere dalla mappa un segnalino Mine o Filo spinato.", o19, false)
			if a19.get("id", "no") == "hex":
				s.hex_at(a19["hex"].x, a19["hex"].y).fortification = Domain.Fort.NONE
				say("   Zappatori: sgombrato %s." % lbl(a19["hex"]), "fate", { "hex": a19["hex"] })
			return true
		"SCONTRO SENZA PERDITE":
			var n20 := int(s.casualties.get(d, 0))
			if n20 > 0:
				add_vp(f, n20, "Integrità sul campo: 1 PV per ogni unità nemica fra le perdite")
			else:
				say("   Integrità sul campo: il nemico non ha ancora perdite, nessun PV.", "fate")
			return true
	return false


## Affida una Radio appena ricevuta a un comandante (o a chi capita).
func _assign_radio(rd: Unit) -> void:
	var best: Unit = null
	for m in men(rd.faction):
		if s.weapon_carried_by(m.id) == null and (best == null or (m.is_leader() and not best.is_leader())):
			best = m
	if best == null and not men(rd.faction).is_empty():
		best = men(rd.faction)[0]
	if best != null:
		rd.q = best.q
		rd.r = best.r


func _deploy(sq: Unit) -> void:
	if sq == null:
		return
	var q := "Elite" if sq.unit_class == Domain.UnitClass.ELITE else "Line"
	var w := s.weapon_carried_by(sq.id)
	for i in 2:
		var t := make_team(sq.faction, q, sq.q, sq.r)
		t.activated = sq.activated
		if not sq.efficient:
			t.efficient = false
		if i == 0:
			t.suppressed = sq.suppressed
			t.veteran = sq.veteran
			if w != null:
				w.carrier_id = t.id
	say("   Dividersi: %s diventa due Team." % uname(sq), "fate", { "hex": sq.pos() })
	s.units.erase(sq.id)

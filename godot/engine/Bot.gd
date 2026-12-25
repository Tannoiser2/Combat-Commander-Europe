## Avversario artificiale di Combat Commander: Europe — seconda generazione.
##
## Non ha regole proprie: a ogni decisione del motore (Flow.pending) riceve le
## stesse opzioni LEGALI che vedrebbe un giocatore umano e ne sceglie una. Quindi
## non può barare né fare mosse fuori regolamento, e non guarda la mano
## dell'avversario (ne conta solo le carte).
##
## Rispetto alla prima versione (tests/BotV1.gd):
##  · MAPPA DELLE MINACCE: per ogni esagono sa quanto fuoco nemico può arrivarci;
##  · PERCORSI VERI: cerca la strada meno costosa e meno esposta (non la linea
##    d'aria), girando attorno a ostacoli e campi di tiro;
##  · non finisce il movimento allo scoperto se può evitarlo, usa il fumo;
##  · i comandanti restano con le squadre (il loro Comando vale nell'esagono);
##  · sceglie gli Ordini pesando probabilità vere (recupero, ritirata, mischia
##    con le Imboscate in mano) e il tempo che resta;
##  · tiene in mano le carte che servono alla sua parte e scarta le altre;
##  · usa la carta Iniziativa quando conviene davvero (probabilità × posta).
class_name Bot
extends RefCounted

var flow: Flow
var level: int = 1          ## 0 Recluta (più errori) · 1 Di linea · 2 Veterano
var rng := RandomNumberGenerator.new()

## P(2d6 − 2d6 > k) per k = −11..11 (indice k + 11).
static var _gt: Array = []
static var _eq: Array = []

var _sig: int = 0               ## firma della situazione: se cambia, si svuotano le memorie
var _fire_cache: Dictionary = {}    ## "lato|q|r" → FP che i nemici di `lato` portano sull'esagono
var _path_cache: Dictionary = {}
var _smoke_wish := Vector2i(-1, -1) ## dove voleva andare quando ha chiesto il fumo
var _posts: Dictionary = {}         ## lato → { id unità → obiettivo da presidiare }


func _init(p_flow: Flow, p_level: int = 1, p_seed: int = 0) -> void:
	flow = p_flow
	level = p_level
	if p_seed != 0:
		rng.seed = p_seed
	else:
		rng.randomize()
	if _gt.is_empty():
		var dist := {}
		for a in range(1, 7):
			for b in range(1, 7):
				for c in range(1, 7):
					for d in range(1, 7):
						var x := a + b - c - d
						dist[x] = int(dist.get(x, 0)) + 1
		for k in range(-11, 12):
			var g := 0
			for x in dist:
				if x > k:
					g += dist[x]
			_gt.append(float(g) / 1296.0)
			_eq.append(float(dist.get(k, 0)) / 1296.0)


static func p_gt(k: int) -> float:
	return float(_gt[clampi(k, -11, 11) + 11])

static func p_eq(k: int) -> float:
	return float(_eq[clampi(k, -11, 11) + 11])

## P(2d6 < n)
static func p_2d6_lt(n: int) -> float:
	var ways := 0
	for a in range(1, 7):
		for b in range(1, 7):
			if a + b < n:
				ways += 1
	return ways / 36.0


# ─── Valutazioni di base ─────────────────────────────────────────────────────

func s() -> GameState:
	return flow.s


func unit_value(u: Unit) -> float:
	var v := 2.0
	if u.is_leader():
		v = 2.5 + (u.f_command if u.has_sides else u.command)
	elif u.type == Domain.UnitType.TEAM:
		v = 1.0
	if s().weapon_carried_by(u.id) != null:
		v += 0.7
	return v


func _refresh() -> void:
	var h := flow.turn_count * 31 + flow.orders_done
	for u in s().units.values():
		h = (h * 33 + u.q * 97 + u.r * 13 + (5 if u.efficient else 0) + (3 if u.suppressed else 0) + u.id.hash() % 1000) % 2147483647
	for o in s().objectives:
		h = (h * 7 + o.controller + 2) % 2147483647
	if h != _sig:
		_sig = h
		_fire_cache.clear()
		_path_cache.clear()
		_posts.clear()


func _dist(a: Vector2i, b: Vector2i) -> int:
	return HexGrid.distance(a.x, a.y, b.x, b.y)


func _noise(amount: float) -> float:
	var k := [1.0, 0.3, 0.05][clampi(level, 0, 2)] as float
	return rng.randf_range(-amount, amount) * k


func _idx(opts: Array, id: String) -> int:
	for i in opts.size():
		if String(opts[i].get("id", "")) == id:
			return i
	return -1


## FP che i nemici di `f` possono portare su `h` con un solo attacco: il pezzo
## migliore (tolti ostacoli e quota) più 1 per ogni altro pezzo a tiro.
func fire_on(h: Vector2i, f: int) -> int:
	var key := "%d|%d|%d" % [f, h.x, h.y]
	if _fire_cache.has(key):
		return int(_fire_cache[key])
	var st := s()
	var best := 0
	var n := 0
	var te := HexGrid.elev_of(st, h.x, h.y)
	for e in st.units.values():
		if e.faction == f or not e.is_man():
			continue
		for p in flow.pieces_of(e):
			if p.ordnance:
				continue
			var dd := HexGrid.distance(p.q, p.r, h.x, h.y)
			if dd < 1 or dd > Rules.range_with_command(st, p):
				continue
			if not HexGrid.has_los(p.q, p.r, h.x, h.y, st):
				continue
			var pe := HexGrid.elev_of(st, p.q, p.r)
			var fp := Rules.fp_with_command(st, p) - flow.hindrance(p, h) + (1 if pe > te else (-1 if pe < te else 0))
			if fp < 1:
				continue
			n += 1
			best = maxi(best, fp)
	var total := (best + maxi(0, mini(n, 4) - 1)) if n > 0 else 0
	_fire_cache[key] = total
	return total


## Probabilità che `u` si rompa se in `h` gli arriva il fuoco nemico peggiore.
## `moving` = sotto Fuoco di Opportunità (anche il pareggio rompe).
func p_break_at(u: Unit, h: Vector2i, moving: bool) -> float:
	var fp := fire_on(h, u.faction)
	if fp <= 0:
		return 0.0
	var m := u.morale - (1 if u.suppressed else 0) + Rules.cover_at(s(), h.x, h.y, false)
	return p_gt(m - fp) + (p_eq(m - fp) if moving else 0.0)


## Quanto è probabile che il nemico di `f` risponda a una Mossa col fuoco: ha già
## unità pronte, oppure si stima dalle carte che tiene in mano (senza guardarle).
func opfire_chance(f: int) -> float:
	var d := flow.opp(f)
	for id in flow._opfire_ids:
		var u: Unit = s().unit_by_id(id)
		if u != null and u.faction == d:
			return 1.0
	var n := flow.hand(d).size()
	return 1.0 - pow(0.8, n)


## Valore atteso di un attacco con FP `fp` sull'esagono `h` contro il lato `d`.
func shot_value(fp: int, h: Vector2i, d: int, vs_ord: bool = false, movers: bool = false) -> float:
	var cover := Rules.cover_at(s(), h.x, h.y, vs_ord)
	var on_obj := s().objective_at(h.x, h.y) != null
	var ev := 0.0
	for t in s().men_at(h.x, h.y):
		if t.faction != d:
			continue
		var m := flow.morale_of(t) + cover
		var pb := p_gt(m - fp) + (p_eq(m - fp) if movers else 0.0)
		var worth := unit_value(t)
		if not t.efficient:
			worth = worth * 1.4 + GameState.elimination_vp(t) * 0.5   # eliminarla dà PV
		if on_obj:
			worth *= 1.25
		ev += pb * worth
		if not movers and not t.suppressed:
			ev += p_eq(m - fp) * 0.3
	return ev


## Quanti Tempi mancano (a spanne) alla fine probabile della partita.
func time_left() -> float:
	return maxf(0.0, s().sudden_death_space - s().time_marker) + 1.5


## Obiettivi controllati da `f`.
func _held(f: int) -> int:
	var n := 0
	for o in s().objectives:
		if o.controller == f:
			n += 1
	return n


## Atteggiamento del lato: true = deve andare a prendersi i punti.
func attacking(f: int) -> bool:
	var vp := flow.vp_for(f)
	# Chit «tutti gli obiettivi»: chi li controlla tutti alla Morte Subitanea vince
	# comunque. Senza nemmeno un obiettivo bisogna riprenderne uno; a uno dalla
	# vittoria conviene andare a prenderlo.
	if s().chit_control_all and not s().objectives.is_empty():
		if _held(f) == 0:
			return true
		if _held(f) == s().objectives.size() - 1 and _held(flow.opp(f)) <= 1:
			return true
	if flow.is_defender(f):
		# Il Difensore incassa 1 PV a ogni Tempo: esce dalle buche solo se è sotto
		# e il tempo non basta a rimontare.
		return vp + time_left() < -1.0
	if flow.is_defender(flow.opp(f)):
		# L'Attaccante avanti di molto può smettere di rischiare.
		return vp - time_left() < 4.0
	return vp <= 3


func urgency(f: int) -> float:
	if not attacking(f):
		return 0.0
	var tl := time_left()
	return clampf(1.2 - tl * 0.18, 0.15, 1.0)


func crowded(u: Unit, h: Vector2i) -> bool:
	var n := 0
	for m in s().men_at(h.x, h.y):
		if m.faction == u.faction and m.id != u.id:
			n += m.soldier_icons()
	return n + u.soldier_icons() > 7


func hex_safety(h: Vector2i, f: int) -> float:
	return Rules.cover_at(s(), h.x, h.y, false) * 1.5 - fire_on(h, f) * 0.45


# ─── Mete e percorsi ─────────────────────────────────────────────────────────

## Percorso meno costoso (PM + esposizione al fuoco) da `u` a `goal`.
## Ritorna la lista degli esagoni, partenza inclusa; [] se non c'è strada.
func plan(u: Unit, goal: Vector2i) -> Array:
	var key := "%s|%d|%d|%d|%d" % [u.id, u.q, u.r, goal.x, goal.y]
	if _path_cache.has(key):
		return _path_cache[key]
	var st := s()
	var f := u.faction
	var lam := (1.0 - urgency(f) * 0.6) * 4.0 * opfire_chance(f)
	var start := u.pos()
	var dist := { start: 0.0 }
	var prev := {}
	var open: Array = [start]
	var done := {}
	while not open.is_empty():
		var bi := 0
		for i in range(1, open.size()):
			if float(dist[open[i]]) < float(dist[open[bi]]):
				bi = i
		var cur: Vector2i = open[bi]
		open.remove_at(bi)
		if done.has(cur):
			continue
		done[cur] = true
		if cur == goal:
			break
		for nb: Vector2i in HexGrid.neighbors(cur.x, cur.y):
			if not flow.in_map(nb) or done.has(nb):
				continue
			var c := HexGrid.step_cost(st, cur.x, cur.y, nb.x, nb.y)
			if c < 0:
				continue
			if flow.enemy_in(nb, f) and nb != goal:
				continue
			var hd: GameState.HexData = st.hex_at(nb.x, nb.y)
			var w := float(c)
			if hd.fortification == Domain.Fort.MINES:
				w += 6.0
			elif hd.fortification == Domain.Fort.WIRE:
				w += 4.0
			w += lam * p_break_at(u, nb, true)
			var nd: float = float(dist[cur]) + w
			if not dist.has(nb) or nd < float(dist[nb]):
				dist[nb] = nd
				prev[nb] = cur
				open.append(nb)
	var path: Array = []
	if dist.has(goal):
		var c2 := goal
		while c2 != start:
			path.push_front(c2)
			c2 = prev[c2]
		path.push_front(start)
	_path_cache[key] = path
	return path


func path_cost(u: Unit, goal: Vector2i) -> float:
	var p := plan(u, goal)
	if p.is_empty():
		return 99.0
	var st := s()
	var c := 0.0
	for i in range(1, p.size()):
		c += maxi(1, HexGrid.step_cost(st, p[i - 1].x, p[i - 1].y, p[i].x, p[i].y))
	return c


## Presenza dei nemici di `f` dentro e attorno a `h`.
func _guard_strength(h: Vector2i, f: int) -> float:
	var v := 0.0
	for e in s().units.values():
		if e.faction != f and e.is_man():
			var dd := HexGrid.distance(e.q, e.r, h.x, h.y)
			if dd == 0:
				v += 1.0 if e.efficient else 0.3
			elif dd == 1:
				v += 0.4 if e.efficient else 0.1
	return v


## Dove vuole andare l'unità: esagono-meta, oppure la sua posizione se sta bene.
func goal_for(u: Unit) -> Vector2i:
	var f := u.faction
	var st := s()
	if not u.efficient:
		return _shelter_for(u)
	if u.is_leader():
		var g := _leader_goal(u)
		if g.x >= 0:
			return g
	var best := u.pos()
	var best_sc := -1e9
	if attacking(f):
		for o in st.objectives:
			var oh := Vector2i(o.q, o.r)
			if o.controller == f and not flow.enemy_in(oh, f):
				continue
			var mates := 0
			for m in st.men_of(f):
				if m.id != u.id and not m.is_leader() and m.efficient and HexGrid.distance(m.q, m.r, o.q, o.r) <= 2:
					mates += 1
			var pc := path_cost(u, oh)
			var guard := _guard_strength(oh, f)
			var sc := 6.0 + o.vp * 2.5 - pc * 1.1 - guard * 1.6 + minf(mates, 2) * 1.2 - maxf(0.0, mates - 3) * 2.5
			var gh := oh
			if crowded(u, gh):
				var bs := -1e9
				for nb in HexGrid.neighbors(o.q, o.r):
					if flow.in_map(nb) and not crowded(u, nb) and not flow.enemy_in(nb, f) and HexGrid.step_cost(st, o.q, o.r, nb.x, nb.y) >= 0:
						var sv := hex_safety(nb, f) - _dist(u.pos(), nb) * 0.3
						if sv > bs:
							bs = sv
							gh = nb
				sc -= 3.0
			if sc > best_sc:
				best_sc = sc
				best = gh
		if best_sc > -1e8:
			return best
		# Tutti gli obiettivi in mano: avvicinati al nemico più vicino.
		var bd := 999
		for e in st.units.values():
			if e.faction != f and e.is_man():
				var dd2 := HexGrid.distance(u.q, u.r, e.q, e.r)
				if dd2 < bd:
					bd = dd2
					best = e.pos()
		return best
	# Difesa: un obiettivo si tiene STANDOCI SOPRA (il nemico non può entrarci
	# muovendo: deve avanzare e vincere la mischia). Ogni obiettivo proprio ha la
	# sua unità di presidio; chi non ha un posto cerca un riparo da cui coprire.
	var posts := _defense_posts(f)
	if posts.has(u.id):
		return posts[u.id]
	var here := hex_safety(u.pos(), f)
	if here < 0.0:
		var bv := here + 1.5
		for nb in HexGrid.neighbors(u.q, u.r):
			if flow.in_map(nb) and not crowded(u, nb) and not flow.enemy_in(nb, f) \
					and HexGrid.step_cost(st, u.q, u.r, nb.x, nb.y) >= 0 and st.objective_at(u.q, u.r) == null:
				var v := hex_safety(nb, f)
				if v > bv:
					bv = v
					best = nb
	return best


## Assegna a ogni obiettivo controllato da `f` un'unità di presidio: chi c'è già
## resta; a quelli scoperti va l'unità libera più vicina.
func _defense_posts(f: int) -> Dictionary:
	if _posts.has(f):
		return _posts[f]
	var st := s()
	var out := {}
	var free: Array = []
	for m in st.men_of(f):
		if m.efficient and not m.is_leader():
			free.append(m)
	var objs: Array = []
	for o in st.objectives:
		if o.controller == f:
			objs.append(o)
	objs.sort_custom(func(a: Variant, b: Variant) -> bool: return a.vp > b.vp)
	var open: Array = []
	for o in objs:
		var oh := Vector2i(o.q, o.r)
		var keeper: Unit = null
		for m: Unit in free:
			if m.pos() == oh and (keeper == null or m.type == Domain.UnitType.SQUAD):
				keeper = m
		if keeper != null:
			out[keeper.id] = oh
			free.erase(keeper)
		elif not flow.enemy_in(oh, f):
			open.append(oh)
	for oh: Vector2i in open:
		var best: Unit = null
		var bc := 14.0
		for m: Unit in free:
			var c := path_cost(m, oh)
			if c < bc:
				bc = c
				best = m
		if best != null:
			out[best.id] = oh
			free.erase(best)
	_posts[f] = out
	return out


## Un'unità rotta cerca un comandante amico o un riparo fuori tiro.
func _shelter_for(u: Unit) -> Vector2i:
	var st := s()
	var f := u.faction
	var best := u.pos()
	var bv := hex_safety(best, f) + 0.5
	for m in st.men_of(f):
		if m.is_leader() and m.efficient and m.id != u.id and _dist(m.pos(), u.pos()) <= 3 and not crowded(u, m.pos()):
			var v := hex_safety(m.pos(), f) + 2.0
			if v > bv:
				bv = v
				best = m.pos()
	for nb in HexGrid.neighbors(u.q, u.r):
		if flow.in_map(nb) and not crowded(u, nb) and not flow.enemy_in(nb, f) and HexGrid.step_cost(st, u.q, u.r, nb.x, nb.y) >= 0:
			var v2 := hex_safety(nb, f)
			if v2 > bv:
				bv = v2
				best = nb
	return best


## Un comandante vale per il Comando che dà a chi sta con lui: va dove ci sono
## più squadre amiche (o unità rotte da riprendere), non in prima linea da solo.
func _leader_goal(L: Unit) -> Vector2i:
	var st := s()
	var f := L.faction
	var best := Vector2i(-1, -1)
	var bv := 0.0
	var seen := {}
	for m in st.men_of(f):
		if m.is_leader() or seen.has(m.hex_key()):
			continue
		seen[m.hex_key()] = true
		var h := m.pos()
		if crowded(L, h) and h != L.pos():
			continue
		var v := 0.0
		for x in st.men_at(h.x, h.y):
			if x.faction == f and not x.is_leader():
				v += (1.6 if x.type == Domain.UnitType.SQUAD else 0.8) + (1.2 if not x.efficient else 0.0)
				if st.weapon_carried_by(x.id) != null:
					v += 0.6
		for x in st.men_at(h.x, h.y):
			if x.faction == f and x.is_leader() and x.id != L.id:
				v -= 2.0
		v -= _dist(L.pos(), h) * 0.45
		v += hex_safety(h, f) * 0.25
		if v > bv:
			bv = v
			best = h
	return best


# ─── Scelta ──────────────────────────────────────────────────────────────────

## Indice dell'opzione scelta per la decisione in sospeso.
func pick() -> int:
	_refresh()
	var i := _pick_inner()
	var n: int = (flow.pending["options"] as Array).size()
	return i if i >= 0 and i < n else 0


func _pick_inner() -> int:
	var p := flow.pending
	var opts: Array = p["options"]
	var f: int = p["who"]
	if opts.size() == 1:
		return 0
	match String(p["kind"]):
		"turn": return _pick_turn(f, opts)
		"discard": return _pick_discard(f, opts, p)
		"activate": return _pick_activate(f, opts, p)
		"group": return _pick_group(f, opts, p)
		"fire_group":
			var c := _idx(opts, "confirm")
			if c >= 0:
				return c
			var o := _idx(opts, "ordnance")
			return o if o >= 0 else 0
		"pick_mover": return _pick_mover(f, opts, p)
		"move": return _pick_move(f, opts, p)
		"advance": return _pick_advance(f, opts, p)
		"react": return _pick_react(f, opts, p)
		"fire_target": return _pick_target(f, opts)
		"fire_mods": return _pick_mods(f, opts, p)
		"defense": return _pick_defense(f, opts, p)
		"reroll": return _pick_reroll(f, opts, p)
		"sniper", "ambush_victim":
			return _pick_unit(opts, String(p["kind"]) == "sniper")
		"light_wounds", "ambush", "no_quarter":
			return _idx(opts, "play")
		"rout_who":
			for i in opts.size():
				if int(opts[i].get("side", -1)) != f:
					return i
			return 0
		"smoke":
			if _smoke_wish.x >= 0:
				for i in opts.size():
					if opts[i].get("hex", Vector2i(-9, -9)) == _smoke_wish:
						return i
			return _pick_safe_hex(f, opts)
		"retreat", "dig_in":
			return _pick_safe_hex(f, opts)
		"arty_target": return _pick_arty(f, opts, p)
		"arty_kind": return _idx(opts, "he")
		"interrogation":
			for i in opts.size():
				if String(opts[i].get("label", "")).contains("Fuoco"):
					return i
			return 0
		"setup", "move_together":
			return _idx(opts, "confirm")
		"hidden_unit":
			return _idx(opts, "play")
		"support":
			return _pick_support(opts)
		"place_unit":
			return _pick_entry(f, opts)
		"scrounge", "exit_space":
			return 0
		"scrounge_to":
			return _pick_unit(opts, true)
		"walking_wounded":
			return _pick_grave(f, opts)
		"phosphorus":
			return _pick_phosphorus(f, opts)
		"smoke_remove":
			return _pick_smoke_remove(f, opts)
		"overstack":
			return _pick_overstack(opts, p)
		"event_choice":
			var bi := 0
			var bv := -1e9
			for i in opts.size():
				var v := float(opts[i].get("score", 0.0)) + _noise(0.3)
				if v > bv:
					bv = v
					bi = i
			return bi
		"deploy", "demolitions", "setup_place", "smoke_target":
			return opts.size() - 1
	return 0


func _pick_unit(opts: Array, want_best: bool) -> int:
	var best := 0
	var best_v := -1e9
	for i in opts.size():
		var u: Unit = s().unit_by_id(String(opts[i].get("unit", "")))
		if u == null:
			continue
		var v := unit_value(u) * (1.6 if not u.efficient else 1.0)
		if not want_best:
			v = -unit_value(u) - (3.0 if not u.efficient else 0.0)
		if v > best_v:
			best_v = v
			best = i
	return best


func _pick_overstack(opts: Array, p: Dictionary) -> int:
	var ex := int(p.get("excess", 1))
	# Con due figure di troppo conviene dividere una Squadra e perdere un Team.
	var sp := _idx(opts, "split")
	if sp >= 0 and ex <= 2:
		var has_small := false
		for o in opts:
			if String(o["id"]) == "kill" and int(o["icons"]) <= 2 and int(o["icons"]) >= ex:
				has_small = true
		if not has_small:
			return sp
	var bi := 0
	var bv := 1e9
	for i in opts.size():
		if String(opts[i]["id"]) != "kill":
			continue
		var u: Unit = s().unit_by_id(String(opts[i]["unit"]))
		var v := unit_value(u) * (0.6 if not u.efficient else 1.0) + (0.0 if int(opts[i]["icons"]) >= ex else 5.0)
		if v < bv:
			bv = v
			bi = i
	return bi


## Togli il fumo che serve di più al nemico (quello più vicino ai suoi).
func _pick_smoke_remove(f: int, opts: Array) -> int:
	var bi := 0
	var bv := -1e9
	for i in opts.size():
		var h: Vector2i = opts[i]["hex"]
		var mine := 99
		var theirs := 99
		for u in s().units.values():
			if u.is_man():
				if u.faction == f:
					mine = mini(mine, _dist(u.pos(), h))
				else:
					theirs = mini(theirs, _dist(u.pos(), h))
		var v := float(mine - theirs)
		if v > bv:
			bv = v
			bi = i
	return bi


func _pick_support(opts: Array) -> int:
	var best := 0
	var best_v := -1.0
	for i in opts.size():
		var it: Dictionary = opts[i].get("item", {})
		var v := 1.0
		match String(it.get("tipo", "")):
			"squad": v = 3.0 + (1.5 if String(it.get("arma", "")) != "" else 0.0)
			"team": v = 3.5
			"leader": v = 3.2
			"radio": v = 2.5
		v += rng.randf() * 0.5
		if v > best_v:
			best_v = v
			best = i
	return best


func _pick_grave(f: int, opts: Array) -> int:
	var best := 0
	var best_v := -1e9
	for i in opts.size():
		var u: Unit = opts[i].get("grave")
		if u == null:
			continue
		var v := unit_value(u) * (1.0 if u.faction == f else -0.2)
		if v > best_v:
			best_v = v
			best = i
	return best


func _pick_phosphorus(f: int, opts: Array) -> int:
	for i in opts.size():
		if opts[i].has("hex"):
			var h: Vector2i = opts[i]["hex"]
			if flow.enemy_in(h, f) and flow._side_at(f, h).is_empty():
				return i
	return _idx(opts, "no")


func _pick_safe_hex(f: int, opts: Array) -> int:
	var best := 0
	var best_v := -1e9
	for i in opts.size():
		if not opts[i].has("hex"):
			continue
		var h: Vector2i = opts[i]["hex"]
		var v := hex_safety(h, f) + (2.0 if s().objective_at(h.x, h.y) != null else 0.0) + _noise(0.5)
		if v > best_v:
			best_v = v
			best = i
	return best


## Dove far entrare un rinforzo: riparato e vicino a dove serve.
func _pick_entry(f: int, opts: Array) -> int:
	var best := 0
	var best_v := -1e9
	for i in opts.size():
		if not opts[i].has("hex"):
			continue
		var h: Vector2i = opts[i]["hex"]
		var near := 99
		for o in s().objectives:
			if attacking(f) == (o.controller != f):
				near = mini(near, HexGrid.distance(o.q, o.r, h.x, h.y))
		var v := hex_safety(h, f) - near * 0.6 + _noise(0.4)
		if v > best_v:
			best_v = v
			best = i
	return best


## Carta Iniziativa: si spende quando la probabilità di un tiro migliore per la
## posta in gioco supera quel che vale tenerla (spareggio e tiri futuri).
func _pick_reroll(f: int, opts: Array, p: Dictionary) -> int:
	var what := String(p.get("what", ""))
	var yes := _idx(opts, "reroll")
	var no := _idx(opts, "keep")
	if what.contains("MORTE"):
		return yes
	if level == 0:
		return yes if rng.randf() < 0.3 else no
	var p_ok := float(p.get("p_ok", 0.4))
	var stake := float(p.get("stake", 1.0))
	var keep_value := 1.3
	# Con la partita in bilico verso la fine, la carta decide i pareggi.
	if absi(flow.vp_for(f)) <= 2 and time_left() <= 3.0:
		keep_value = 2.2
	return yes if p_ok * stake >= keep_value + _noise(0.3) else no


# ─── Turno: quale ordine giocare ─────────────────────────────────────────────

func _best_shot(f: int) -> float:
	var st := s()
	var d := flow.opp(f)
	var best := 0.0
	var seen := {}
	for e in st.men_of(d):
		if seen.has(e.hex_key()):
			continue
		seen[e.hex_key()] = true
		var pieces: Array = []
		for u in st.men_of(f):
			if u.activated:
				continue
			for pc in flow.pieces_of(u):
				if not pc.ordnance and flow.can_hit(pc, e.pos()):
					pieces.append(pc)
		if pieces.is_empty():
			continue
		pieces = flow._chain(pieces)
		best = maxf(best, shot_value(flow.group_fp(pieces, e.pos()), e.pos(), d))
	return best


## Carte Imboscata in mano a `f`.
func _ambushes(f: int) -> int:
	var n := 0
	for c in flow.hand(f):
		if c.action_name == "IMBOSCATA":
			n += 1
	return n


## Probabilità di vincere la mischia in `h` aggiungendo `extra_fp`, contando le
## Imboscate che ho in mano (ognuna rompe un'unità nemica prima dei tiri).
func _melee_odds(f: int, extra_fp: int, h: Vector2i) -> float:
	var mine := flow._melee_fp(f, h) + extra_fp
	var foes: Array = flow._side_at(flow.opp(f), h)
	var theirs := 0
	var vals: Array = []
	for e: Unit in foes:
		var v := maxi(0, Rules.fp_with_command(s(), e)) + (1 if e.fp_boxed else 0)
		vals.append([v, e])
		theirs += v
	var amb := _ambushes(f)
	vals.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	for i in mini(amb, vals.size()):
		var e2: Unit = vals[i][1]
		if e2.efficient and e2.has_sides:
			theirs -= maxi(0, int(vals[i][0]) - (e2.b_fp + (1 if e2.fp_boxed else 0)))
		else:
			theirs -= int(vals[i][0])
	# L'avversario ha carte in mano: una sua Imboscata è possibile.
	var risk := 0.12 if flow.hand(flow.opp(f)).size() >= 3 else 0.05
	return p_gt(theirs - mine) * (1.0 - risk)


func _melee_gain(f: int, h: Vector2i) -> float:
	var g := 0.0
	for e: Unit in flow._side_at(flow.opp(f), h):
		g += unit_value(e) + GameState.elimination_vp(e) * 0.6
	var o := s().objective_at(h.x, h.y)
	if o != null and o.controller != f:
		g += 2.0 + o.vp
	return g


func _best_advance(f: int) -> float:
	var best := 0.0
	for u in s().men_of(f):
		if u.activated:
			continue
		for nb in HexGrid.neighbors(u.q, u.r):
			if not flow.can_advance(u, nb):
				continue
			if flow.enemy_in(nb, f):
				var add := maxi(0, Rules.fp_with_command(s(), u)) + (1 if u.fp_boxed else 0)
				var odds := _melee_odds(f, add, nb)
				var need := 0.58 - urgency(f) * 0.1
				if odds >= need:
					best = maxf(best, 12.0 + odds * 8.0 + _melee_gain(f, nb) * 1.5)
			else:
				var o := s().objective_at(nb.x, nb.y)
				if o != null and o.controller != f and u.efficient:
					best = maxf(best, 15.0 + o.vp * 1.5)
	return best


func _recover_value(f: int) -> float:
	var v := 0.0
	for u in s().broken_men_of(f):
		var m := flow._rally_morale(u)
		v += p_2d6_lt(m) * unit_value(u) * 3.2
	v += 1.6 * s().suppressed_men_of(f).size()
	return v


func _rout_value(f: int) -> float:
	var foe := flow.opp(f)
	var st := s()
	if st.rally_used.has(foe) or st.broken_men_of(foe).is_empty():
		return 0.0
	var v := 0.0
	for u in st.broken_men_of(foe):
		var m := flow._rally_morale(u)
		var p_ret := 1.0 - p_2d6_lt(m + 1)
		var gain := 1.0
		if st.objective_at(u.q, u.r) != null:
			gain += 3.5      # lo sloggia da un obiettivo
		if flow.edge_dist(foe, u.pos()) <= 3:
			gain += 2.5 + GameState.elimination_vp(u)   # può finire fuori mappa
		v += p_ret * gain
	return v


func _order_score(f: int, c: Card) -> float:
	var st := s()
	match c.order:
		Domain.OrderType.FIRE:
			var bs := _best_shot(f)
			return (8.5 + 17.0 * bs) if bs > 0.1 else 2.0
		Domain.OrderType.MOVE:
			var n := 0.0
			for u in st.men_of(f):
				if u.activated:
					continue
				var g := goal_for(u)
				if g == u.pos():
					continue
				var p := plan(u, g)
				if p.size() < 2 or flow.enemy_in(p[1], f):
					continue
				var risk := p_break_at(u, p[1], true) * opfire_chance(f)
				if risk <= 0.35 + urgency(f) * 0.3 or not u.efficient:
					n += 1.0 if not u.is_leader() else 0.6
			if n <= 0.0:
				return 0.0
			return ((10.0 + urgency(f) * 4.0) if attacking(f) else 7.5) + minf(n, 5.0) * 1.6
		Domain.OrderType.ADVANCE:
			return _best_advance(f)
		Domain.OrderType.RECOVER:
			var rv := _recover_value(f)
			return (8.0 + rv * 2.2) if rv > 0.6 else 3.0
		Domain.OrderType.ROUT:
			var ro := _rout_value(f)
			return (7.5 + ro * 3.0) if ro > 0.5 else 0.0
		Domain.OrderType.ARTY:
			var r := flow.radio_of(f)
			if r != null and not r.efficient:
				return 12.0
			var ab: float = _arty_best(f)[1]
			return (8.0 + 5.0 * ab) if ab > 0.6 else 0.0
		Domain.OrderType.ARTY_DENIED:
			return 13.0
	return 0.0


func _pick_turn(f: int, opts: Array) -> int:
	var best := -1
	var best_v := 8.4
	var has_move := false
	for c in flow.hand(f):
		if c.order == Domain.OrderType.MOVE:
			has_move = true
	for i in opts.size():
		if String(opts[i]["id"]) != "order":
			continue
		var c: Card = flow.hand(f)[int(opts[i]["card"])]
		var v := _order_score(f, c) + _noise(4.0)
		# Prima si spara (per rompere chi farebbe Fuoco di Opportunità), poi si muove;
		# prima si recupera, poi si agisce con le unità riprese.
		if c.order == Domain.OrderType.FIRE and has_move and attacking(f) and v > 8.4:
			v += 2.0
		if c.order == Domain.OrderType.RECOVER and v > 8.4:
			v += 3.0
		if v > best_v:
			best_v = v
			best = i
	if best >= 0:
		return best
	var d := _idx(opts, "discard")
	if d >= 0 and not flow.hand(f).is_empty():
		return d
	return _idx(opts, "end")


## Quanto vale tenere in mano la carta (ordine nei prossimi turni + azione).
func card_keep_value(f: int, c: Card) -> float:
	var st := s()
	var atk := attacking(f)
	var v := 0.0
	match c.order:
		Domain.OrderType.FIRE: v = 6.5 if not atk else 5.5
		Domain.OrderType.MOVE: v = 5.5 if atk else 2.2
		Domain.OrderType.ADVANCE:
			v = 3.8 if atk else 2.4
			for u in st.men_of(f):
				if v >= 7.0:
					break
				for e in st.men_of(flow.opp(f)):
					if HexGrid.distance(u.q, u.r, e.q, e.r) <= 2:
						v = 7.0
						break
		Domain.OrderType.RECOVER:
			v = 3.2 + minf(4.0, _recover_value(f))
		Domain.OrderType.ROUT:
			v = 2.0 + minf(4.0, st.broken_men_of(flow.opp(f)).size() * 2.0)
		Domain.OrderType.ARTY:
			v = 5.5 if flow.radio_of(f) != null else 0.0
		Domain.OrderType.ARTY_DENIED:
			v = 5.0 if flow.radio_of(flow.opp(f)) != null else 0.0
	var a := 0.0
	match c.action_name:
		"IMBOSCATA": a = 2.5
		"FUOCO SOSTENUTO", "BOMBE A MANO", "FUOCO MIRATO", "FUOCO INCROCIATO", "SVENTAGLIATA DI FUOCO": a = 1.4
		"MIMETIZZAZIONE", "FERITE LEGGERE": a = 1.6
		"TRINCERAMENTI NASCOSTI", "CASAMATTA NASCOSTA", "MINE NASCOSTE", "FILO SPINATO NASCOSTO", "UNITA' NASCOSTA", "BUONA MIRA":
			a = 1.8 if flow.is_defender(f) else 0.0
		"GRANATE FUMOGENE", "FUOCO D'ASSALTO": a = 1.4 if atk else 0.4
		"TRINCERARSI": a = 1.0
	return maxf(v, a) + minf(v, a) * 0.35


func _pick_discard(f: int, opts: Array, p: Dictionary) -> int:
	var sel: Array = p.get("selected_cards", [])
	var h := flow.hand(f)
	var ranked: Array = []
	for i in h.size():
		ranked.append([card_keep_value(f, h[i]), i])
	ranked.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	# Si scartano le carte sotto soglia; almeno una, per far girare il mazzo.
	var want: Array = []
	for r in ranked:
		if float(r[0]) < 4.6 or want.is_empty():
			want.append(int(r[1]))
	for i in opts.size():
		if String(opts[i]["id"]) == "toggle" and not bool(opts[i]["on"]) \
				and want.has(int(opts[i]["card"])) and not sel.has(int(opts[i]["card"])):
			return i
	return _idx(opts, "confirm")


func _pick_activate(f: int, opts: Array, p: Dictionary) -> int:
	var order := int(p.get("order", Domain.OrderType.MOVE))
	var best := 0
	var best_v := -1e9
	for i in opts.size():
		var u: Unit = s().unit_by_id(String(opts[i].get("unit", "")))
		if u == null:
			continue
		var grp: Array = [u]
		for fo in flow.followers_of(u):
			if flow.useful(fo, order):
				grp.append(fo)
		var v := 0.0
		match order:
			Domain.OrderType.FIRE:
				# Valore del miglior attacco che questo gruppo può comporre.
				var pcs: Array = []
				for g: Unit in grp:
					pcs.append_array(flow.pieces_of(g))
				var seen := {}
				for e in s().men_of(flow.opp(f)):
					if seen.has(e.hex_key()):
						continue
					seen[e.hex_key()] = true
					var eh := e.pos()
					var can: Array = pcs.filter(func(pc: Unit) -> bool: return not pc.ordnance and flow.can_hit(pc, eh))
					if can.is_empty():
						continue
					can = flow._chain(can)
					v = maxf(v, shot_value(flow.group_fp(can, eh), eh, flow.opp(f)) * 4.0)
				v += grp.size() * 0.05
			Domain.OrderType.MOVE:
				for g: Unit in grp:
					var gl := goal_for(g)
					if gl != g.pos():
						v += 1.0 + minf(_dist(g.pos(), gl), 6) * 0.1 + (0.8 if not g.efficient else 0.0)
			_:
				for g: Unit in grp:
					for nb in HexGrid.neighbors(g.q, g.r):
						if flow.can_advance(g, nb) and flow.enemy_in(nb, f):
							v += 2.0
					v += 0.5
		v += _noise(0.6)
		if v > best_v:
			best_v = v
			best = i
	return best


## Passo 2 dell'attivazione: tiene nel gruppo solo chi ha davvero da fare.
func _pick_group(_f: int, opts: Array, p: Dictionary) -> int:
	var order := int(p.get("order", Domain.OrderType.MOVE))
	var sel: Array = p.get("selected", [])
	if order == Domain.OrderType.MOVE:
		for i in opts.size():
			if String(opts[i]["id"]) != "toggle":
				continue
			var u: Unit = s().unit_by_id(String(opts[i]["unit"]))
			if u == null:
				continue
			var wants := goal_for(u) != u.pos()
			# Attivare chi non deve muovere lo priverebbe di altri Ordini nel turno.
			if sel.has(u.id) and not wants:
				return i
			if not sel.has(u.id) and wants and flow.useful(u, order):
				return i
	return _idx(opts, "confirm")


## Chi muove per primo: le unità rotte e le squadre; i comandanti per ultimi.
func _pick_mover(_f: int, opts: Array, p: Dictionary) -> int:
	var e := _idx(opts, "end")
	var bi := -1
	var bv := -1e9
	for i in opts.size():
		if String(opts[i]["id"]) != "unit":
			continue
		var u: Unit = s().unit_by_id(String(opts[i]["unit"]))
		if u == null:
			continue
		if int(p.get("order", 0)) == Domain.OrderType.MOVE and goal_for(u) == u.pos() and e >= 0:
			continue
		var v := -(1.5 if u.is_leader() else 0.0) + (1.0 if not u.efficient else 0.0) + _noise(0.3)
		if v > bv:
			bv = v
			bi = i
	if bi >= 0:
		return bi
	return e if e >= 0 else 0


# ─── Movimento ───────────────────────────────────────────────────────────────

func _step_index(opts: Array, h: Vector2i) -> int:
	for i in opts.size():
		if String(opts[i]["id"]) == "step" and opts[i]["hex"] == h:
			return i
	return -1


func _safest_step(f: int, u: Unit, opts: Array) -> int:
	var bi := -1
	var bv := -1e9
	for i in opts.size():
		if String(opts[i]["id"]) != "step":
			continue
		var h: Vector2i = opts[i]["hex"]
		var v := hex_safety(h, f) - p_break_at(u, h, true) * 6.0 - (20.0 if crowded(u, h) else 0.0)
		if v > bv:
			bv = v
			bi = i
	return bi


func _pick_move(f: int, opts: Array, p: Dictionary) -> int:
	var u: Unit = s().unit_by_id(String(p.get("unit", "")))
	var stop := _idx(opts, "stop")
	if u == null:
		return maxi(stop, 0)
	var forced := stop < 0
	var a := _idx(opts, "assault")
	if a >= 0:
		return a
	var ex := _idx(opts, "exit")
	if ex >= 0 and attacking(f) and s().objective_at(u.q, u.r) == null:
		return ex
	var left := int(p.get("left", 0))
	var goal := goal_for(u)
	var here := u.pos()
	# Non fermarsi dove a fine turno ci sarebbero troppe figure.
	var must_leave := crowded(u, here)
	if goal == here and not must_leave:
		if forced:
			return maxi(_safest_step(f, u, opts), 0)
		return stop
	var path: Array = plan(u, goal) if goal != here else []
	var next := Vector2i(-1, -1)
	if path.size() >= 2:
		next = path[1]
	var ni := _step_index(opts, next) if next.x >= 0 else -1
	if ni < 0:
		# Niente strada (o passo troppo caro): il passo legale che avvicina di più.
		var bd := _dist(here, goal)
		for i in opts.size():
			if String(opts[i]["id"]) == "step":
				var dd := _dist(opts[i]["hex"], goal)
				if dd < bd and not flow.enemy_in(opts[i]["hex"], f):
					bd = dd
					ni = i
		if ni < 0:
			if forced or must_leave:
				return maxi(_safest_step(f, u, opts), 0)
			return stop
		next = opts[ni]["hex"]
		path = []
	if not u.efficient:
		return ni
	var cost := int(opts[ni].get("cost", 1))
	var urg := urgency(f)
	var risk := p_break_at(u, next, true) * opfire_chance(f)
	var tol := 0.30 + urg * 0.35
	if flow.s.hex_at(next.x, next.y).fortification in [Domain.Fort.MINES, Domain.Fort.WIRE] and urg < 0.8:
		risk += 0.4
	# Sarà l'ultimo passo? Allora conta dove resto fermo sotto il fuoco nemico.
	var last_step := true
	if path.size() >= 3:
		var c2 := HexGrid.step_cost(s(), next.x, next.y, path[2].x, path[2].y)
		last_step = c2 < 0 or left - cost < c2 or flow.enemy_in(path[2], f)
	if last_step and next != goal:
		var stay_now := p_break_at(u, here, false)
		var stay_next := p_break_at(u, next, false)
		if stay_next - stay_now > 0.22 - urg * 0.1 and not forced and not must_leave:
			return stop
	if crowded(u, next) and last_step:
		if forced:
			return maxi(_safest_step(f, u, opts), ni)
		return stop
	if risk > tol and not forced and not must_leave:
		var sm := _idx(opts, "smoke")
		if sm >= 0 and level >= 1:
			_smoke_wish = next
			return sm
		# Sotto tiro senza fumo: avanza solo chi è già allo scoperto o ha fretta.
		if p_break_at(u, here, false) < p_break_at(u, next, true):
			return stop
	return ni


func _pick_advance(f: int, opts: Array, p: Dictionary) -> int:
	var u: Unit = s().unit_by_id(String(p.get("unit", "")))
	var stay := _idx(opts, "stay")
	if u == null:
		return maxi(stay, 0)
	var best := stay
	var best_v := 0.0
	var goal := goal_for(u)
	var path: Array = plan(u, goal) if goal != u.pos() else []
	var next: Vector2i = path[1] if path.size() >= 2 else Vector2i(-1, -1)
	var here := _dist(u.pos(), goal)
	for i in opts.size():
		var id := String(opts[i]["id"])
		if id == "exit" and attacking(f):
			return i
		if id != "hex":
			continue
		var h: Vector2i = opts[i]["hex"]
		var v := -1.0
		if flow.enemy_in(h, f):
			var add := maxi(0, Rules.fp_with_command(s(), u)) + (1 if u.fp_boxed else 0)
			var odds := _melee_odds(f, add, h)
			if odds >= 0.55 - urgency(f) * 0.1:
				v = 6.0 + odds * 8.0 + _melee_gain(f, h)
		elif u.efficient and not crowded(u, h):
			var o := s().objective_at(h.x, h.y)
			if o != null and o.controller != f:
				v = 10.0 + o.vp
			elif h == next or _dist(h, goal) < here:
				v = 2.0 + hex_safety(h, f) * 0.5 + (1.5 if h == next else 0.0) - p_break_at(u, h, false) * 4.0
		if v > best_v:
			best_v = v
			best = i
	if best < 0:
		# Obbligato ad avanzare (O14.4): il posto meno pericoloso.
		var bv := -1e9
		for i in opts.size():
			if String(opts[i]["id"]) == "hex" and not flow.enemy_in(opts[i]["hex"], f):
				var v2 := hex_safety(opts[i]["hex"], f)
				if v2 > bv:
					bv = v2
					best = i
	return maxi(best, 0)


# ─── Fuoco ───────────────────────────────────────────────────────────────────

func _pick_react(f: int, opts: Array, p: Dictionary) -> int:
	var h: Vector2i = p["hex"]
	var st := s()
	var mi := _idx(opts, "mines")
	if mi >= 0:
		return mi
	var free := _idx(opts, "opfire")
	if free >= 0:
		var pcs: Array = flow._opfire_ready(f, h)
		pcs = flow._chain(pcs)
		if shot_value(flow.group_fp(pcs, h), h, flow.opp(f), false, true) > 0.2:
			return free
	var card := _idx(opts, "opfire_card")
	if card >= 0:
		var pieces: Array = []
		for u in st.men_of(f):
			if u.activated:
				continue
			for pc in flow.pieces_of(u):
				if flow._can_opfire(pc) and flow.can_hit(pc, h):
					pieces.append(pc)
		pieces = flow._chain(pieces)
		var ev := shot_value(flow.group_fp(pieces, h), h, flow.opp(f), false, true)
		var near_obj := false
		for o in st.objectives:
			if HexGrid.distance(o.q, o.r, h.x, h.y) <= 1:
				near_obj = true
		var fires := 0
		for c in flow.hand(f):
			if c.order == Domain.OrderType.FIRE:
				fires += 1
		# Il colpo migliore è su chi è allo scoperto: in buona copertura conviene
		# aspettare il passo dopo, a meno che non stia arrivando sull'obiettivo.
		var need := 0.85 if fires <= 1 else 0.5
		if Rules.cover_at(st, h.x, h.y, false) <= 0:
			need -= 0.15
		if near_obj:
			need -= 0.25
		if ev + _noise(0.2) >= need:
			return card
	var wi := _idx(opts, "wire")
	if wi >= 0 and st.objective_at(h.x, h.y) == null:
		return wi
	return _idx(opts, "pass")


func _pick_target(f: int, opts: Array) -> int:
	var best := -1
	var best_v := 0.1
	var d := flow.opp(f)
	for i in opts.size():
		if String(opts[i]["id"]) != "hex":
			continue
		var h: Vector2i = opts[i]["hex"]
		var fp := int(opts[i].get("fp", 4))
		var v := shot_value(fp, h, d) + _noise(0.15)
		if v > best_v:
			best_v = v
			best = i
	if best >= 0:
		return best
	var e := _idx(opts, "end")
	if e >= 0:
		return e
	for i in opts.size():
		if String(opts[i]["id"]) == "hex":
			return i
	return 0


func _pick_mods(f: int, opts: Array, p: Dictionary) -> int:
	var go := _idx(opts, "go")
	var h: Vector2i = p["hex"]
	var fp := int(p.get("fp", 0))
	var d := flow.opp(f)
	var base := shot_value(fp, h, d)
	var bi := go
	var bg := 0.0
	for i in opts.size():
		var id := String(opts[i]["id"])
		if id == "go":
			continue
		var c: Card = flow.hand(f)[int(opts[i]["card"])]
		# Non bruciare una carta che serve come Ordine per un +2 marginale.
		var keep := card_keep_value(f, c) * 0.075
		var gain := 0.0
		if id == "spray":
			gain = shot_value(fp, opts[i]["hex"], d)
		else:
			gain = shot_value(fp + 2, h, d) - base
			if id == "sustained":
				gain -= 0.08
		if gain - keep > bg:
			bg = gain - keep
			bi = i
	return bi


func _pick_defense(f: int, opts: Array, p: Dictionary) -> int:
	var h: Vector2i = p["hex"]
	var total := int(p.get("total", 0))
	var pb := _idx(opts, "pillbox")
	if pb >= 0:
		return pb
	var danger := 0.0
	var cover := Rules.cover_at(s(), h.x, h.y, false)
	for t in s().men_at(h.x, h.y):
		if t.faction == f:
			var m := flow.morale_of(t) + cover
			danger += p_2d6_lt(total - m + 1) * unit_value(t) * (1.5 if not t.efficient else 1.0)
	if danger < 0.9:
		return _idx(opts, "no")
	var en := _idx(opts, "entrench")
	if en >= 0 and cover < 3:
		return en
	var co := _idx(opts, "conceal")
	if co >= 0:
		return co
	return _idx(opts, "no")


# ─── Artiglieria ─────────────────────────────────────────────────────────────

func _blast_value(f: int, h: Vector2i) -> float:
	var v := 0.0
	var area: Array = [h]
	area.append_array(HexGrid.neighbors(h.x, h.y))
	for hx: Vector2i in area:
		for u in s().men_at(hx.x, hx.y):
			v += unit_value(u) * (0.5 if u.faction != f else -0.9) * (1.3 if (not u.efficient and u.faction != f) else 1.0)
	return v


## Valore di un tiro osservato da `L` su `h`: il colpo preciso cade entro un
## esagono, quello impreciso quasi sempre fuori bersaglio.
func _arty_value(f: int, L: Unit, h: Vector2i) -> float:
	var need := HexGrid.distance(L.q, L.r, h.x, h.y) + flow.hindrance(L, h)
	var ok := 0
	for a in range(1, 7):
		for b in range(1, 7):
			if a * b > need:
				ok += 1
	var p_acc := ok / 36.0
	var around := 0.0
	for nb in HexGrid.neighbors(h.x, h.y):
		if flow.in_map(nb):
			around += _blast_value(f, nb)
	var hit := _blast_value(f, h) * 0.45 + around / 6.0 * 0.55
	# Un tiro impreciso vicino ai miei è un rischio.
	var mine_near := 0.0
	for u in s().men_of(f):
		if _dist(u.pos(), h) <= 3:
			mine_near += 0.25
	return p_acc * hit - (1.0 - p_acc) * mine_near


func _arty_best(f: int) -> Array:
	var st := s()
	var best := Vector2i(-1, -1)
	var best_v := 0.0
	var spot: Array = flow._spotters(f)
	if spot.is_empty():
		return [best, 0.0]
	var seen := {}
	for e in st.men_of(flow.opp(f)):
		if seen.has(e.hex_key()):
			continue
		seen[e.hex_key()] = true
		for L: Unit in spot:
			if HexGrid.has_los(L.q, L.r, e.q, e.r, st):
				var v := _arty_value(f, L, e.pos())
				if v > best_v:
					best_v = v
					best = e.pos()
	return [best, best_v]


func _pick_arty(f: int, opts: Array, p: Dictionary) -> int:
	var L: Unit = s().unit_by_id(String(p.get("unit", "")))
	var best := 0
	var best_v := -1e9
	for i in opts.size():
		var h: Vector2i = opts[i]["hex"]
		# Si guardano solo gli esagoni dove c'è (o è accanto) un nemico.
		var near := false
		for e in s().men_of(flow.opp(f)):
			if _dist(e.pos(), h) <= 1:
				near = true
				break
		if not near:
			continue
		var v := _arty_value(f, L, h) if L != null else _blast_value(f, h)
		if v > best_v:
			best_v = v
			best = i
	return best

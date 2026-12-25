## Schermata di gioco.
##
## È un «lettore di decisioni»: a ogni momento mostra CHI deve fare COSA
## (riquadro Guida e striscia dei passi), evidenzia sulla mappa e nella mano solo
## ciò che è legale toccare e racconta in Cronaca tutto quello che accade.
## Le CARTE sono i comandi: si giocano toccandole; i pulsanti restano solo per
## quello che sulle carte e sulla mappa non c'è (conferme, rinunce).
extends Control

const SIDE_W := 390.0
const CARD_RATIO := 385.0 / 278.0
const CROP := 0.515          ## in mano si vede la metà alta: Ordine e Azione

var board: Board2D
var board_holder: Control
var view3d: SubViewportContainer = null
var track: Control
var steps: Control
var who_lbl: Label
var guide: RichTextLabel
var opts_box: VBoxContainer
var info: RichTextLabel
var log_box: RichTextLabel
var hand_panel: PanelContainer
var hand_box: HBoxContainer
var foe_lbl: Label
var title_lbl: Label
var skip_btn: Button
var hint_btn: Button
var preview: PanelContainer
var preview_card: CardView
var preview_lbl: RichTextLabel
var preview_btns: VBoxContainer
var dice_box: PanelContainer
var dice_a: TextureRect
var dice_b: TextureRect
var dice_lbl: Label
var played_box: PanelContainer
var played_card: CardView
var played_lbl: Label
var overlay: Control
var stack_pop: PopupPanel
var rules: Regolamento
var coach: PanelContainer
var coach_title: Label
var coach_text: RichTextLabel
var coach_ok: Button
var coach_quit: Button
var btn_3d: Button
var btn_speed: Button
var btn_pause: Button
var btn_cards: Button

var _sel_card := -1
var _dice_until := 0
var _played_until := 0
var _steps_data: Array = []     ## [etichette, indice corrente, intestazione, colore]
var _intro_page := 0
var _coach_mode := ""           ## "intro" | "lesson" | "event" | ""
var _last_lesson_key := ""


func _ready() -> void:
	theme = Tema.get_theme()
	if Game.flow == null:
		Game.start_new_game(Flow.AX, 1, 1)
	_build()
	Game.decision_changed.connect(_refresh)
	Game.state_changed.connect(_refresh_status)
	Game.chronicle.connect(_on_event)
	Game.stack_offered.connect(_on_stack)
	Game.game_over.connect(_on_game_over)
	resized.connect(_layout_hand)
	if Game.tutor != null:
		_coach_mode = "intro"
		_show_intro()
	_refresh()
	_refresh_status()


# ═══ Costruzione ═════════════════════════════════════════════════════════════

func _btn(text: String, tip: String = "", min_w: float = 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	if min_w > 0.0:
		b.custom_minimum_size.x = min_w
	return b


func _rich(min_h: float = 0.0, w: float = SIDE_W - 40.0) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = min_h <= 0.0
	r.scroll_active = min_h > 0.0
	r.custom_minimum_size = Vector2(w, min_h)
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.mouse_filter = Control.MOUSE_FILTER_PASS
	return r


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Tema.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 6
	root.offset_top = 6
	root.offset_right = -6
	root.offset_bottom = -6
	root.add_theme_constant_override("separation", 5)
	add_child(root)

	# ── Riga 1: titolo e comandi ────────────────────────────────────────────
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	root.add_child(bar)
	var menu := _btn("MENU", "Torna al menu degli scenari", 70)
	menu.pressed.connect(func() -> void: get_tree().change_scene_to_file("res://scenes/Menu.tscn"))
	bar.add_child(menu)
	title_lbl = Tema.title("", 24)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.clip_text = true
	title_lbl.custom_minimum_size.x = 160
	title_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(title_lbl)
	btn_3d = _btn("Vista 3D", "Passa dalla mappa 2D alla vista 3D e viceversa", 92)
	btn_3d.pressed.connect(_toggle_3d)
	bar.add_child(btn_3d)
	var recenter := _btn("Centra", "Reinquadra la mappa", 70)
	recenter.pressed.connect(func() -> void:
		board.reset_view()
		if view3d != null and view3d.visible:
			var m3 := view3d.get_child(0).get_child(0)
			if m3 != null and m3.has_method("_reset_camera"):
				m3._reset_camera()
				m3._update_camera())
	bar.add_child(recenter)
	btn_cards = _btn("", "Mostra in mano le carte intere, oppure solo Ordine e Azione ma più grandi", 132)
	btn_cards.pressed.connect(func() -> void:
		Game.cards_full = not Game.cards_full
		Game.save_settings()
		_layout_hand())
	bar.add_child(btn_cards)
	btn_speed = _btn("", "Velocità con cui scorrono le azioni", 116)
	btn_speed.pressed.connect(_cycle_speed)
	bar.add_child(btn_speed)
	btn_pause = _btn("Pausa", "Ferma lo scorrere delle azioni dell'avversario", 78)
	btn_pause.pressed.connect(_toggle_pause)
	bar.add_child(btn_pause)
	var help := _btn("Regole", "Il regolamento completo e le regole speciali dello scenario", 78)
	help.pressed.connect(func() -> void: rules.visible = not rules.visible)
	bar.add_child(help)

	# ── Riga 2: plancia (Tempo, PV, Iniziativa, perdite) ─────────────────────
	var tp := PanelContainer.new()
	tp.add_theme_stylebox_override("panel", Tema.box(Tema.PANEL, Tema.EDGE, 2, 4, 3))
	root.add_child(tp)
	track = Control.new()
	track.custom_minimum_size = Vector2(600, 40)
	track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	track.draw.connect(_draw_track)
	tp.add_child(track)

	# ── Centro: mappa + pannello laterale ───────────────────────────────────
	var mid := HBoxContainer.new()
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid.add_theme_constant_override("separation", 6)
	root.add_child(mid)
	board_holder = Control.new()
	board_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	board_holder.custom_minimum_size = Vector2(320, 200)
	board_holder.clip_contents = true
	mid.add_child(board_holder)
	board = Board2D.new()
	board.set_anchors_preset(Control.PRESET_FULL_RECT)
	board_holder.add_child(board)
	board.hex_info.connect(_show_hex_info)
	_build_overlays()

	var side := PanelContainer.new()
	side.custom_minimum_size.x = SIDE_W
	side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid.add_child(side)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 5)
	side.add_child(sv)
	steps = Control.new()
	steps.custom_minimum_size = Vector2(SIDE_W - 20.0, 52)
	steps.draw.connect(_draw_steps)
	sv.add_child(steps)
	var gp := PanelContainer.new()
	gp.add_theme_stylebox_override("panel", Tema.box(Tema.PANEL_HI, Tema.BRASS, 2, 4, 8))
	sv.add_child(gp)
	var gv := VBoxContainer.new()
	gv.add_theme_constant_override("separation", 5)
	gp.add_child(gv)
	who_lbl = Tema.title("", 20)
	who_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	who_lbl.custom_minimum_size.x = SIDE_W - 40.0
	gv.add_child(who_lbl)
	guide = _rich()
	guide.add_theme_font_size_override("normal_font_size", 19)
	guide.add_theme_font_size_override("bold_font_size", 19)
	gv.add_child(guide)
	var gb := HBoxContainer.new()
	gb.add_theme_constant_override("separation", 6)
	gv.add_child(gb)
	skip_btn = _btn("Mostra subito (SPAZIO)", "Salta l'attesa e mostra subito l'esito", 200)
	skip_btn.pressed.connect(func() -> void: Game.skip())
	gb.add_child(skip_btn)
	hint_btn = _btn("Consiglio", "Segna sulla mappa la mossa che farebbe un giocatore esperto", 110)
	hint_btn.pressed.connect(func() -> void: Game.ask_hint())
	gb.add_child(hint_btn)
	var osc := ScrollContainer.new()
	osc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	osc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	osc.custom_minimum_size.y = 40
	osc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	osc.size_flags_stretch_ratio = 1.1
	sv.add_child(osc)
	opts_box = VBoxContainer.new()
	opts_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opts_box.add_theme_constant_override("separation", 5)
	osc.add_child(opts_box)
	info = _rich()
	info.add_theme_font_size_override("normal_font_size", 16)
	info.add_theme_font_size_override("bold_font_size", 16)
	info.add_theme_color_override("default_color", Tema.DIM.lightened(0.2))
	sv.add_child(info)
	sv.add_child(Tema.title("CRONACA", 16))
	log_box = _rich(90)
	log_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_box.scroll_following = true
	log_box.get_v_scroll_bar().modulate = Color(1, 1, 1, 0)
	log_box.add_theme_font_size_override("normal_font_size", 16)
	log_box.add_theme_font_size_override("bold_font_size", 16)
	sv.add_child(log_box)

	# ── In basso: la mano ───────────────────────────────────────────────────
	hand_panel = PanelContainer.new()
	hand_panel.add_theme_stylebox_override("panel", Tema.box(Tema.PANEL, Tema.EDGE, 2, 4, 6))
	root.add_child(hand_panel)
	var hh := HBoxContainer.new()
	hh.add_theme_constant_override("separation", 10)
	hand_panel.add_child(hh)
	foe_lbl = Label.new()
	foe_lbl.custom_minimum_size.x = 196
	foe_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	foe_lbl.add_theme_font_size_override("font_size", 15)
	foe_lbl.add_theme_color_override("font_color", Tema.DIM.lightened(0.15))
	hh.add_child(foe_lbl)
	hand_box = HBoxContainer.new()
	hand_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hand_box.alignment = BoxContainer.ALIGNMENT_CENTER
	hand_box.add_theme_constant_override("separation", 8)
	hh.add_child(hand_box)
	_set_speed_label()
	var name := "PARTITA GUIDATA" if Game.tutor != null else String(Game.state.scenario_name).to_upper()
	title_lbl.text = "%d · %s" % [Game.state.scenario_number, name]


func _dark_box() -> StyleBoxFlat:
	return Tema.box(Color(0.05, 0.05, 0.04, 0.94), Tema.BRASS, 2, 6, 8)


func _build_overlays() -> void:
	# Dadi dell'ultimo tiro.
	dice_box = PanelContainer.new()
	dice_box.add_theme_stylebox_override("panel", _dark_box())
	dice_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	dice_box.offset_top = 8
	dice_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	dice_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dice_box.visible = false
	board_holder.add_child(dice_box)
	var dh := HBoxContainer.new()
	dh.add_theme_constant_override("separation", 8)
	dh.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dice_box.add_child(dh)
	dice_a = TextureRect.new()
	dice_b = TextureRect.new()
	for d: TextureRect in [dice_a, dice_b]:
		d.custom_minimum_size = Vector2(54, 54)
		d.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		d.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		d.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dh.add_child(d)
	dice_lbl = Label.new()
	dice_lbl.custom_minimum_size.x = 250
	dice_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dice_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dice_lbl.add_theme_font_override("font", Tema.bold_font())
	dice_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dh.add_child(dice_lbl)

	# Carta appena giocata.
	played_box = PanelContainer.new()
	played_box.add_theme_stylebox_override("panel", _dark_box())
	played_box.set_anchors_preset(Control.PRESET_TOP_LEFT)
	played_box.offset_left = 8
	played_box.offset_top = 8
	played_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	played_box.visible = false
	board_holder.add_child(played_box)
	var pv := VBoxContainer.new()
	pv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	played_box.add_child(pv)
	played_lbl = Label.new()
	played_lbl.custom_minimum_size.x = 150
	played_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	played_lbl.add_theme_font_override("font", Tema.bold_font())
	played_lbl.add_theme_font_size_override("font_size", 15)
	played_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(played_lbl)
	played_card = CardView.new()
	played_card.custom_minimum_size = Vector2(150, 208)
	played_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	played_card.playable = true
	played_card.selected = true
	pv.add_child(played_card)

	# Anteprima grande della carta scelta in mano, con quello che fa.
	preview = PanelContainer.new()
	preview.add_theme_stylebox_override("panel", Tema.box(Color(0.05, 0.05, 0.04, 0.96), Tema.BRASS, 2, 6, 8))
	preview.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	preview.offset_left = 8
	preview.offset_bottom = -8
	preview.grow_vertical = Control.GROW_DIRECTION_BEGIN
	preview.visible = false
	board_holder.add_child(preview)
	var ph := HBoxContainer.new()
	ph.add_theme_constant_override("separation", 10)
	preview.add_child(ph)
	preview_card = CardView.new()
	preview_card.custom_minimum_size = Vector2(226, 313)
	preview_card.playable = true
	preview_card.selected = true
	preview_card.tapped.connect(func(_v: CardView) -> void: _select_card(-1))
	ph.add_child(preview_card)
	var pvv := VBoxContainer.new()
	pvv.add_theme_constant_override("separation", 6)
	ph.add_child(pvv)
	preview_lbl = _rich(0.0, 300.0)
	preview_lbl.add_theme_font_size_override("normal_font_size", 16)
	preview_lbl.add_theme_font_size_override("bold_font_size", 16)
	pvv.add_child(preview_lbl)
	preview_btns = VBoxContainer.new()
	preview_btns.add_theme_constant_override("separation", 5)
	pvv.add_child(preview_btns)

	# Istruttore della partita guidata: una fascia in basso sulla mappa.
	coach = PanelContainer.new()
	coach.add_theme_stylebox_override("panel", Tema.box(Color(0.10, 0.11, 0.07, 0.97), Tema.BRASS, 3, 6, 10))
	coach.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	coach.offset_left = 8
	coach.offset_right = -8
	coach.offset_bottom = -8
	coach.grow_vertical = Control.GROW_DIRECTION_BEGIN
	coach.visible = false
	board_holder.add_child(coach)
	var ch := HBoxContainer.new()
	ch.add_theme_constant_override("separation", 12)
	coach.add_child(ch)
	var cv := VBoxContainer.new()
	cv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cv.add_theme_constant_override("separation", 4)
	ch.add_child(cv)
	coach_title = Tema.title("", 18)
	coach_title.clip_text = true
	coach_title.custom_minimum_size.x = 200
	cv.add_child(coach_title)
	coach_text = _rich(0.0, 260.0)
	coach_text.add_theme_font_size_override("normal_font_size", 17)
	coach_text.add_theme_font_size_override("bold_font_size", 17)
	cv.add_child(coach_text)
	var cb := VBoxContainer.new()
	cb.add_theme_constant_override("separation", 6)
	cb.alignment = BoxContainer.ALIGNMENT_CENTER
	ch.add_child(cb)
	coach_ok = _btn("Avanti", "", 132)
	coach_ok.add_theme_stylebox_override("normal", Tema.box(Tema.BRASS.darkened(0.5), Tema.BRASS, 2, 4, 8))
	coach_ok.pressed.connect(_coach_next)
	cb.add_child(coach_ok)
	coach_quit = _btn("Senza istruttore", "Continua la partita senza spiegazioni", 132)
	coach_quit.pressed.connect(func() -> void:
		Game.tutor = null
		Game.hint_index = -1
		coach.visible = false
		Game.set_paused(false)
		_refresh())
	cb.add_child(coach_quit)

	# Scelta fra più pedine/opzioni nello stesso esagono.
	stack_pop = PopupPanel.new()
	add_child(stack_pop)

	# Regolamento (con le regole speciali dello scenario in testa).
	rules = Regolamento.new()
	rules.set_anchors_preset(Control.PRESET_FULL_RECT)
	rules.offset_left = 14
	rules.offset_top = 14
	rules.offset_right = -14
	rules.offset_bottom = -14
	rules.visible = false
	add_child(rules)
	var extra: Array = []
	var sr := ScenarioRules.as_bbcode(Game.state.scenario_number)
	if sr != "":
		extra.append({ "t": "Regole dello scenario", "p": ["[b]%d · %s[/b]\n\n%s" % [Game.state.scenario_number, Game.state.scenario_name, sr]] })
	rules.setup(extra)

	# Fine partita.
	overlay = Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.visible = false
	add_child(overlay)


# ═══ Plancia in alto ═════════════════════════════════════════════════════════

func _draw_track() -> void:
	var s := Game.state
	var fl := Game.flow
	if s == null:
		return
	var f := Tema.bold_font()
	var w := track.size.x
	var h := track.size.y
	var n := 13
	var bw := minf(32.0, (w * 0.38) / n)
	var x0 := 62.0
	track.draw_string(f, Vector2(4, h * 0.5 + 6), "TEMPO", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Tema.BRASS)
	for i in n:
		var r := Rect2(x0 + i * bw, 4, bw - 3, h - 8)
		var col := Tema.PANEL_HI
		if i >= s.sudden_death_space:
			col = Color(0.36, 0.14, 0.11)
		if i == s.time_marker:
			col = Tema.BRASS
		track.draw_rect(r, col)
		track.draw_rect(r, Tema.EDGE, false, 1.0)
		var tc := Color(0.1, 0.1, 0.08) if i == s.time_marker else Tema.INK
		var ts := f.get_string_size(str(i), HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		track.draw_string(f, Vector2(r.position.x + (r.size.x - ts) * 0.5, h * 0.5 + 6), str(i), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, tc)
	var x := x0 + n * bw + 14
	var seg: Array = []
	seg.append(["rosso = Morte Subitanea", Color(0.85, 0.45, 0.4)])
	var vp := s.vp_tracker
	if vp == 0:
		seg.append(["PV 0 (parità)", Tema.INK])
	else:
		var lead := Flow.AX if vp > 0 else Flow.AL
		seg.append(["PV %d %s" % [absi(vp), fl.side_name(lead)], Tema.side_color(lead)])
	seg.append(["Iniziativa: %s" % fl.side_name(s.initiative_holder), Tema.side_color(s.initiative_holder)])
	for side: int in [Flow.AX, Flow.AL]:
		var thr := int(s.surrender_threshold.get(side, 0))
		seg.append(["Perdite %s %d/%s" % [fl.side_name(side), int(s.casualties.get(side, 0)), str(thr) if thr > 0 else "-"], Tema.side_color(side)])
	var total := 0.0
	for sg in seg:
		total += f.get_string_size(String(sg[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x + 22
	var fs := 17
	if total > w - x:
		fs = maxi(12, int(17.0 * (w - x) / total))
	for sg in seg:
		track.draw_string(f, Vector2(x, h * 0.5 + 6), String(sg[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, sg[1])
		x += f.get_string_size(String(sg[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 22.0 * fs / 17.0


func _refresh_status() -> void:
	if track != null:
		track.queue_redraw()


# ═══ Striscia dei passi ══════════════════════════════════════════════════════

const STEPS_MOVE := ["CHI ATTIVI", "GRUPPO", "CHI MUOVE", "PASSI"]
const STEPS_FIRE := ["CHI ATTIVI", "GRUPPO", "BERSAGLIO", "PEZZI", "AZIONI", "DADI"]
const STEPS_ADV := ["CHI ATTIVI", "GRUPPO", "CHI AVANZA", "DOVE", "MISCHIA"]


## Dove siamo nella sequenza: [etichette, indice corrente, intestazione, colore].
func _steps_for(p: Dictionary) -> Array:
	var fl := Game.flow
	var kind := String(p.get("kind", ""))
	var me := Game.viewer()
	var order := fl.cur_order
	if kind in ["activate", "group", "pick_mover"] and p.has("order"):
		order = int(p["order"])
	var who := fl.cur_side if fl.cur_order >= 0 else fl.s.active_faction
	var col := Tema.side_color(who)
	if fl.over:
		return [[], -1, "PARTITA FINITA", Tema.BRASS]
	if kind in ["setup", "setup_place"]:
		return [["SCHIERAMENTO", "PRIMO TURNO"], 0, "PRIMA DI COMINCIARE", Tema.BRASS]
	if kind == "react" or (not p.is_empty() and int(p["who"]) == me and fl.s.active_faction != me and kind in ["fire_group", "fire_mods", "activate", "group", "fire_target"]):
		var labels := ["ENTRA", "REAGISCI", "PEZZI", "AZIONI", "DADI"]
		var idx: int = { "react": 1, "activate": 1, "group": 1, "fire_group": 2, "fire_mods": 3 }.get(kind, 1)
		return [labels, idx, "MOSSA NEMICA · PUOI REAGIRE", Tema.RED.lightened(0.3)]
	var labels2: Array = []
	var idx2 := -1
	var name := String(Domain.ORDER_LABELS.get(order, "")).to_upper()
	match order:
		Domain.OrderType.MOVE:
			labels2 = STEPS_MOVE
			idx2 = { "activate": 0, "group": 1, "pick_mover": 2, "move_together": 2, "move": 3, "smoke": 3, "exit_space": 3 }.get(kind, 3 if fl.cur_unit != "" else -1)
		Domain.OrderType.FIRE:
			labels2 = STEPS_FIRE
			idx2 = { "activate": 0, "group": 1, "fire_target": 2, "smoke_target": 2, "fire_group": 3, "fire_mods": 4, "defense": 5, "reroll": 5 }.get(kind, 5 if fl.cur_order >= 0 and p.is_empty() else -1)
		Domain.OrderType.ADVANCE:
			labels2 = STEPS_ADV
			idx2 = { "activate": 0, "group": 1, "pick_mover": 2, "advance": 3, "ambush": 4, "ambush_victim": 4, "no_quarter": 4 }.get(kind, 4 if fl.cur_order >= 0 and p.is_empty() else -1)
	if not labels2.is_empty():
		var n := "ORDINE %d DI %d · %s" % [fl.orders_done + 1, int(fl.orders_max[who]), name]
		return [labels2, idx2, ("%s — " % fl.side_name(who).to_upper()) + n, col]
	if fl.cur_order >= 0:
		return [[], -1, "%s — ORDINE %d DI %d · %s" % [fl.side_name(who).to_upper(), fl.orders_done + 1, int(fl.orders_max[who]), name], col]
	var t := fl.s.active_faction
	var lab := ["ORDINI %d DI %d" % [fl.orders_done, int(fl.orders_max[t])], "OPPURE SCARTO", "PESCA"]
	var i3 := 1 if kind == "discard" else 0
	return [lab, i3, "TURNO %d — %s" % [fl.turn_count, fl.side_name(t).to_upper()], Tema.side_color(t)]


func _draw_steps() -> void:
	if _steps_data.is_empty():
		return
	var labels: Array = _steps_data[0]
	var cur := int(_steps_data[1])
	var head := String(_steps_data[2])
	var col: Color = _steps_data[3]
	var f := Tema.bold_font()
	var w := steps.size.x
	var hs := 16
	while hs > 11 and f.get_string_size(head, HORIZONTAL_ALIGNMENT_LEFT, -1, hs).x > w - 4.0:
		hs -= 1
	steps.draw_string(f, Vector2(2, 17), head, HORIZONTAL_ALIGNMENT_LEFT, -1, hs, col)
	if labels.is_empty():
		return
	var fs := 14
	var gap := 5.0
	var pad := 7.0
	var total := 1e9
	while fs > 9:
		total = 0.0
		for i in labels.size():
			total += f.get_string_size("%d %s" % [i + 1, String(labels[i])], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + pad * 2 + gap
		if total - gap <= w:
			break
		fs -= 1
	var x := 0.0
	for i in labels.size():
		var t := "%d %s" % [i + 1, String(labels[i])]
		var tw := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var r := Rect2(x, 25, tw + pad * 2, 24)
		var on := i == cur
		var done := cur >= 0 and i < cur
		steps.draw_rect(r, Tema.BRASS if on else (Tema.PANEL_HI if done else Tema.PANEL))
		steps.draw_rect(r, Tema.BRASS if (on or done) else Tema.EDGE.darkened(0.3), false, 1.5)
		var tc := Color(0.1, 0.1, 0.07) if on else (Tema.INK if done else Tema.DIM)
		steps.draw_string(f, Vector2(x + pad, 25 + 17), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, tc)
		x += r.size.x + gap


# ═══ Decisione corrente ══════════════════════════════════════════════════════

func _refresh() -> void:
	var fl := Game.flow
	if fl == null:
		return
	var p := Game.pending()
	for c in opts_box.get_children():
		c.queue_free()
	skip_btn.visible = Game.busy and not fl.over
	hint_btn.visible = not p.is_empty() and Game.tutor == null and Game.mode != Game.Mode.DEMO
	if fl.over:
		who_lbl.text = "PARTITA FINITA"
		guide.text = "Vincono i [b]%s[/b].\n%s" % [fl.side_name(fl.winner), fl.end_reason]
	elif p.is_empty():
		var who := int(fl.pending.get("who", fl.s.active_faction))
		who_lbl.text = "%s IN AZIONE" % fl.side_name(who).to_upper()
		who_lbl.add_theme_color_override("font_color", Tema.side_color(who))
		guide.text = "Segui sulla mappa e in Cronaca che cosa succede."
		if fl.cur_order >= 0 and not Game.is_human(fl.cur_side):
			guide.text = "I %s eseguono un Ordine di [b]%s[/b]. %s" % [fl.side_name(fl.cur_side),
				String(Domain.ORDER_LABELS.get(fl.cur_order, "")).to_upper(), "Le unità attivate hanno l'etichetta sotto la pedina."]
		if Game.is_human(who):
			guide.text = "Risoluzione in corso..."
	else:
		var who2 := int(p["who"])
		who_lbl.text = "TOCCA A TE — %s" % fl.side_name(who2).to_upper()
		if fl.s.active_faction != who2 and not String(p["kind"]).begins_with("setup"):
			who_lbl.text = "REAGISCI — %s" % fl.side_name(who2).to_upper()
		who_lbl.add_theme_color_override("font_color", Tema.side_color(who2))
		guide.text = String(p["title"])
		if Game.tutor != null and _coach_mode != "intro":
			_coach_decision(p)
		_build_options(p)
	_steps_data = _steps_for(p)
	steps.queue_redraw()
	_refresh_hand(p)
	_refresh_status()
	board.queue_redraw()


func _build_options(p: Dictionary) -> void:
	var opts: Array = p["options"]
	var kind := String(p["kind"])
	var hint := Game.hint_index
	var hex_n := 0
	var unit_n := 0
	for o: Dictionary in opts:
		if o.has("hex"):
			hex_n += 1
		elif o.has("unit"):
			unit_n += 1
	# Sulla mappa si scelgono esagoni e pedine; in mano le carte. Qui restano
	# solo le scelte che non stanno né sulla mappa né sulle carte.
	var on_map := kind in ["activate", "pick_mover", "group", "move_together", "setup"]
	if hex_n > 0:
		opts_box.add_child(_hint("Tocca sulla mappa uno degli esagoni evidenziati (%d)." % hex_n))
	if unit_n > 0 and on_map:
		var msg := "Tocca sulla mappa una pedina col bordo dorato."
		if kind in ["group", "move_together"]:
			msg = "Tocca le pedine sulla mappa per metterle DENTRO o FUORI, poi conferma."
		opts_box.add_child(_hint(msg))
	for i in opts.size():
		var o: Dictionary = opts[i]
		if o.has("hex") and not o.has("card"):
			continue
		if o.has("card"):
			continue   # le carte si giocano toccandole in mano
		if on_map and o.has("unit"):
			continue
		var label := String(o.get("label", o.get("id", "?")))
		if i == hint:
			label = "CONSIGLIO: " + label
		var b := _btn(label)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(SIDE_W - 44.0, 38)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var id := String(o.get("id", ""))
		if id in ["confirm", "go", "end", "pass", "stop", "no", "stay", "keep"]:
			b.add_theme_stylebox_override("normal", Tema.box(Tema.BRASS.darkened(0.55), Tema.BRASS, 2, 4, 8))
		if i == hint:
			b.add_theme_stylebox_override("normal", Tema.box(Color(0.30, 0.30, 0.22), Color(1, 1, 1), 3, 4, 8))
		if o.has("on") and bool(o["on"]):
			b.add_theme_color_override("font_color", Color(0.5, 1.0, 0.55))
		b.pressed.connect(func() -> void: Game.choose(i))
		opts_box.add_child(b)
	if kind == "turn":
		var blocked: Dictionary = p.get("blocked", {})
		opts_box.add_child(_hint("Le carte col bordo dorato si possono giocare come Ordine: toccane una per leggerla, toccala di nuovo per giocarla. Sulla mappa i fili dorati mostrano chi comanda chi."))
		if not blocked.is_empty() and blocked.size() == Game.flow.hand(int(p["who"])).size():
			opts_box.add_child(_hint("Nessuna carta è giocabile come Ordine in questo momento: scarta per pescarne di nuove."))
	elif kind == "discard":
		opts_box.add_child(_hint("Tocca le carte in mano per segnarle da scartare."))
	else:
		var any := false
		for o: Dictionary in opts:
			if o.has("card"):
				any = true
		if any:
			opts_box.add_child(_hint("Le Azioni che puoi giocare adesso sono le carte col bordo dorato in mano."))


func _hint(t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = SIDE_W - 44.0
	l.add_theme_color_override("font_color", Tema.DIM.lightened(0.25))
	l.add_theme_font_size_override("font_size", 16)
	return l


# ═══ Mano ════════════════════════════════════════════════════════════════════

## Larghezza delle carte in mano: più grandi possibile per lo spazio che c'è.
func _card_w(n: int) -> float:
	var avail := size.x - 12.0 - 196.0 - 40.0
	var w := (avail - 8.0 * maxi(n - 1, 0)) / float(maxi(n, 4))
	var max_w := 190.0
	if Game.cards_full:
		# a carte intere l'altezza non deve mangiarsi la mappa
		max_w = minf(max_w, size.y * 0.27 / CARD_RATIO)
	return clampf(w, 96.0, max_w)


func _layout_hand() -> void:
	if hand_box == null or Game.flow == null:
		return
	btn_cards.text = "Carte: intere" if Game.cards_full else "Carte: grandi"
	_refresh_hand(Game.pending())


func _refresh_hand(p: Dictionary) -> void:
	var fl := Game.flow
	var me := Game.viewer()
	var foe := fl.opp(me)
	for c in hand_box.get_children():
		c.queue_free()
	var h := fl.hand(me)
	var playable := {}
	var marked: Array = p.get("selected_cards", [])
	if not p.is_empty() and int(p["who"]) == me:
		for o: Dictionary in p["options"]:
			if o.has("card"):
				playable[int(o["card"])] = true
	if _sel_card >= h.size():
		_sel_card = -1
	var hint: Dictionary = Game.hint_option()
	var cw := _card_w(h.size())
	var crop := 1.0 if Game.cards_full else CROP
	var chh := cw * CARD_RATIO * crop
	hand_panel.custom_minimum_size.y = chh + 16.0
	btn_cards.text = "Carte: intere" if Game.cards_full else "Carte: grandi"
	for i in h.size():
		var cv := CardView.new()
		cv.crop = crop
		cv.custom_minimum_size = Vector2(cw, chh)
		cv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		cv.setup(h[i], i)
		cv.playable = playable.has(i)
		cv.selected = i == _sel_card
		cv.marked = marked.has(i)
		cv.hinted = hint.has("card") and int(hint["card"]) == i
		cv.face_down = Game.mode == Game.Mode.DEMO
		cv.tapped.connect(_on_card_tapped)
		hand_box.add_child(cv)
	foe_lbl.text = "%s: %d carte in mano\nmazzo %d\n%s (tu): mazzo %d, scarti %d\nOrdini dati: %d di %d" % [
		fl.side_name(foe).to_upper(), fl.hand(foe).size(), fl.deck(foe).size(),
		fl.side_name(me).to_upper(), fl.deck(me).size(), fl.pile(me).size(),
		fl.orders_done if fl.s.active_faction == me else 0, int(fl.orders_max[me])]
	_refresh_preview(p)


func _on_card_tapped(v: CardView) -> void:
	var p := Game.pending()
	if not p.is_empty() and String(p["kind"]) == "discard":
		var opts: Array = p["options"]
		for i in opts.size():
			if String(opts[i].get("id", "")) == "toggle" and int(opts[i].get("card", -1)) == v.index:
				Game.choose(i)
				return
		return
	# Secondo tocco sulla stessa carta: se c'è un solo modo di giocarla, giocala.
	if v.index == _sel_card:
		var mine := _card_options(p, v.index)
		if mine.size() == 1:
			_sel_card = -1
			Game.choose(mine[0])
			return
	_select_card(v.index)


func _card_options(p: Dictionary, card_index: int) -> Array:
	var out: Array = []
	if p.is_empty():
		return out
	var opts: Array = p["options"]
	for i in opts.size():
		if opts[i].has("card") and int(opts[i]["card"]) == card_index:
			out.append(i)
	return out


func _select_card(i: int) -> void:
	_sel_card = -1 if i == _sel_card else i
	_refresh_hand(Game.pending())


func _refresh_preview(p: Dictionary) -> void:
	var h := Game.flow.hand(Game.viewer())
	if _sel_card < 0 or _sel_card >= h.size() or Game.mode == Game.Mode.DEMO:
		preview.visible = false
		return
	preview.visible = true
	preview.offset_bottom = -8.0 - (coach.size.y + 8.0 if coach.visible else 0.0)
	preview_card.setup(h[_sel_card], _sel_card)
	for c in preview_btns.get_children():
		c.queue_free()
	var mine := _card_options(p, _sel_card)
	var t := Glossario.carta(h[_sel_card])
	if mine.is_empty():
		var why := String((p.get("blocked", {}) as Dictionary).get(_sel_card, ""))
		if why == "":
			why = "Ora non c'è modo di giocare questa carta. Le Azioni si giocano quando il gioco te le propone (durante un fuoco, una mossa, una difesa...)."
		t += "\n\n[color=#e0a060]%s[/color]" % why
	preview_lbl.text = t
	for oi: int in mine:
		var b := _btn("GIOCA — %s" % String(p["options"][oi].get("label", "")))
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(300, 42)
		b.add_theme_stylebox_override("normal", Tema.box(Tema.BRASS.darkened(0.55), Tema.BRASS, 2, 4, 8))
		b.pressed.connect(func() -> void:
			_sel_card = -1
			Game.choose(oi))
		preview_btns.add_child(b)
	var close := _btn("Chiudi")
	close.custom_minimum_size = Vector2(300, 34)
	close.pressed.connect(func() -> void: _select_card(-1))
	preview_btns.add_child(close)


# ═══ Istruttore (partita guidata) ════════════════════════════════════════════

func _show_intro() -> void:
	var pages := Tutorial.intro()
	_intro_page = clampi(_intro_page, 0, pages.size() - 1)
	var pg: Dictionary = pages[_intro_page]
	coach_title.text = "%s   (%d di %d)" % [String(pg["t"]), _intro_page + 1, pages.size()]
	coach_text.text = Glossario.vista(String(pg["x"]))
	coach_ok.text = "Avanti" if _intro_page < pages.size() - 1 else "Cominciamo"
	coach.visible = true


func _coach_next() -> void:
	match _coach_mode:
		"intro":
			_intro_page += 1
			if _intro_page >= Tutorial.intro().size():
				_coach_mode = ""
				coach.visible = false
				_last_lesson_key = ""
				_refresh()
			else:
				_show_intro()
		"event":
			_coach_mode = ""
			coach.visible = false
			Game.set_paused(false)
			btn_pause.text = "Pausa"
			_refresh()
		_:
			coach.visible = false


## Spiega la decisione in corso e segna la mossa consigliata.
func _coach_decision(p: Dictionary) -> void:
	if _coach_mode == "event":
		return
	var key := "%s|%s|%d" % [String(p["kind"]), String(p.get("title", "")), (p["options"] as Array).size()]
	if key == _last_lesson_key:
		return
	_last_lesson_key = key
	var L: Dictionary = Game.tutor.lesson(p, Game.flow)
	Game.hint_index = Game.tutor.suggest(Game.flow)
	var hint := Game.hint_option()
	var advice := ""
	if not hint.is_empty():
		advice = "\n[color=#ffffff][b]Consiglio:[/b] %s.[/color]" % _plain(String(hint.get("label", ""))).trim_suffix(".")
	if L.is_empty():
		if advice == "":
			coach.visible = false
			return
		coach_title.text = "L'ISTRUTTORE"
		coach_text.text = advice.strip_edges()
	else:
		coach_title.text = Glossario.vista(String(L["t"]))
		# La spiegazione completa la prima volta; poi basta il consiglio.
		coach_text.text = Glossario.vista((String(L["x"]) + advice) if bool(L.get("first", true)) else advice.strip_edges())
	_coach_mode = "lesson"
	coach_ok.text = "Ho capito"
	coach.visible = true


func _coach_event(ev: Dictionary) -> void:
	if Game.tutor == null or _coach_mode == "intro":
		return
	var L: Dictionary = Game.tutor.event_lesson(ev)
	if L.is_empty():
		return
	_coach_mode = "event"
	coach_title.text = Glossario.vista(String(L["t"]))
	coach_text.text = Glossario.vista(String(L["x"]))
	coach_ok.text = "Continua"
	coach.visible = true
	Game.set_paused(true)
	btn_pause.text = "Riprendi"


# ═══ Cronaca, dadi, carta giocata ════════════════════════════════════════════

const KIND_COL := {
	"turn": "#e0c060", "order": "#f0e8c8", "fire": "#f0a070", "roll": "#b8c8d8",
	"bad": "#f08070", "kill": "#ff6050", "good": "#90d890", "vp": "#f0d040",
	"time": "#e0b040", "fate": "#90c0f0", "melee": "#f09050", "end": "#ffffff",
	"miss": "#a8a8a0", "move": "#c8c8b8", "init": "#d0a0f0",
}


func _on_event(ev: Dictionary) -> void:
	var kind := String(ev.get("kind", ""))
	var col := String(KIND_COL.get(kind, "#c8c8b8"))
	if kind == "turn":
		log_box.append_text("\n")
	log_box.append_text("[color=%s]%s[/color]\n" % [col, String(ev.get("text", ""))])
	if kind == "roll" and ev.has("dice"):
		var d: Array = ev["dice"]
		dice_a.texture = load("res://assets/dice/w%d.png" % clampi(int(d[0]), 1, 6))
		dice_b.texture = load("res://assets/dice/r%d.png" % clampi(int(d[1]), 1, 6))
		dice_lbl.text = _plain(String(ev.get("text", "")))
		dice_box.visible = true
		_dice_until = Time.get_ticks_msec() + 2200
	if ev.has("card") and ev["card"] is Card:
		played_card.setup(ev["card"], -1)
		played_card.queue_redraw()
		var who := int(ev.get("who", -1))
		played_lbl.text = "%s: carta giocata" % (Game.flow.side_name(who) if who >= 0 else "")
		played_box.visible = true
		_played_until = Time.get_ticks_msec() + 2600
	_steps_data = _steps_for(Game.pending())
	steps.queue_redraw()
	_coach_event(ev)


func _plain(bb: String) -> String:
	var re := RegEx.new()
	re.compile("\\[[^\\]]*\\]")
	return re.sub(bb, "", true)


func _process(_d: float) -> void:
	var now := Time.get_ticks_msec()
	if dice_box.visible and now > _dice_until and not Game.paused:
		dice_box.visible = false
	if played_box.visible and now > _played_until and not Game.paused:
		played_box.visible = false
	if skip_btn.visible != (Game.busy and not Game.flow.over):
		skip_btn.visible = Game.busy and not Game.flow.over


# ═══ Informazioni su esagono e pedine ════════════════════════════════════════

func _show_hex_info(q: int, r: int) -> void:
	var s := Game.state
	var hd: GameState.HexData = s.hex_at(q, r)
	if hd == null:
		return
	var t := "[b]%s[/b] · %s · copertura %+d" % [Domain.qr_to_label(q, r),
		String(Domain.TERRAIN_NAMES.get(hd.terrain, "?")), Rules.cover_at(s, q, r, false)]
	if hd.has_road:
		t += " · strada"
	if hd.elevation > 0:
		t += " · quota %d" % hd.elevation
	if hd.has_foxhole:
		t += " · buche"
	if hd.fortification != Domain.Fort.NONE:
		t += " · " + String(Domain.FORT_NAMES.get(hd.fortification, ""))
	if hd.has_smoke:
		t += " · fumo %d" % HexGrid.smoke_of(hd)
	for u in s.units_at(q, r):
		if u.is_weapon():
			continue
		t += "\n[b]%s[/b] — FP %d · gittata %d · mov. %d · morale %d" % [u.unit_name,
			Rules.fp_with_command(s, u), Rules.range_with_command(s, u), Rules.move_allowance(s, u), Game.flow.morale_of(u)]
		if u.is_leader():
			t += " · comando %d" % u.command
		var st: Array = []
		if not u.efficient:
			st.append("rotta")
		if u.suppressed:
			st.append("soppressa")
		if u.veteran:
			st.append("veterana")
		if u.activated:
			st.append("già attivata")
		if Rules.unit_command_bonus(s, u) > 0:
			st.append("col Comando %+d" % Rules.unit_command_bonus(s, u))
		if not st.is_empty():
			t += " (" + ", ".join(st) + ")"
		var w := s.weapon_carried_by(u.id)
		if w != null:
			t += "\n     con %s — FP %d · gittata %d%s" % [w.unit_name, w.fp, w.range, "" if w.efficient else " (guasta)"]
	info.text = t


# ═══ Comandi vari ════════════════════════════════════════════════════════════

func _on_stack(indices: Array) -> void:
	var p := Game.pending()
	if p.is_empty():
		return
	for c in stack_pop.get_children():
		c.queue_free()
	var v := VBoxContainer.new()
	stack_pop.add_child(v)
	var l := Label.new()
	l.text = "Più scelte in questo esagono:"
	v.add_child(l)
	for i: int in indices:
		var b := _btn(String(p["options"][i].get("label", "?")))
		b.custom_minimum_size = Vector2(300, 40)
		b.pressed.connect(func() -> void:
			stack_pop.hide()
			Game.choose(i))
		v.add_child(b)
	stack_pop.popup_centered()


func _toggle_3d() -> void:
	if view3d == null:
		view3d = SubViewportContainer.new()
		view3d.stretch = true
		view3d.set_anchors_preset(Control.PRESET_FULL_RECT)
		var vp := SubViewport.new()
		vp.handle_input_locally = false
		vp.physics_object_picking = false
		view3d.add_child(vp)
		var scene: PackedScene = load("res://scenes/Map3D.tscn")
		vp.add_child(scene.instantiate())
		board_holder.add_child(view3d)
		board_holder.move_child(view3d, 1)
		view3d.visible = false
	view3d.visible = not view3d.visible
	board.visible = not view3d.visible
	btn_3d.text = "Vista 2D" if view3d.visible else "Vista 3D"


func _set_speed_label() -> void:
	var name := "normale"
	if Game.speed < 0.8:
		name = "lento"
	elif Game.speed > 1.5:
		name = "veloce"
	btn_speed.text = "Ritmo: %s" % name


func _cycle_speed() -> void:
	if Game.speed < 0.8:
		Game.speed = 1.0
	elif Game.speed > 1.5:
		Game.speed = 0.55
	else:
		Game.speed = 2.2
	Game.save_settings()
	_set_speed_label()


func _toggle_pause() -> void:
	Game.set_paused(not Game.paused)
	btn_pause.text = "Riprendi" if Game.paused else "Pausa"


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_SPACE:
		if Game.busy:
			Game.skip()
		else:
			for id in ["confirm", "go", "pass", "no", "keep"]:
				if Game.choose_id(id):
					break
	elif k.keycode == KEY_ESCAPE:
		if rules.visible:
			rules.visible = false
		elif _sel_card >= 0:
			_select_card(-1)


func _on_game_over(w: int) -> void:
	coach.visible = false
	overlay.visible = true
	for c in overlay.get_children():
		c.queue_free()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(dim)
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(cc)
	var pn := PanelContainer.new()
	pn.add_theme_stylebox_override("panel", Tema.box(Tema.PANEL, Tema.BRASS, 3, 8, 24))
	cc.add_child(pn)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	pn.add_child(v)
	var fl := Game.flow
	var mine := Game.mode == Game.Mode.VS_AI
	var head := "VITTORIA!" if (mine and w == Game.human) else ("SCONFITTA" if mine else "FINE PARTITA")
	var t := Tema.title(head, 44, Tema.BRASS if (not mine or w == Game.human) else Tema.RED)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var l := Label.new()
	l.text = "Vincono i %s.\n%s" % [fl.side_name(w), fl.end_reason]
	l.custom_minimum_size.x = 460
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(l)
	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 12)
	v.add_child(hb)
	var again := _btn("Rigioca lo scenario", "", 190)
	again.pressed.connect(func() -> void:
		if Game.tutor != null:
			Game.start_tutorial()
		else:
			Game.start_new_game(Game.human, fl.s.scenario_number, Game.difficulty, Game.mode)
		get_tree().reload_current_scene())
	hb.add_child(again)
	var look := _btn("Guarda la mappa", "", 160)
	look.pressed.connect(func() -> void: overlay.visible = false)
	hb.add_child(look)
	var back := _btn("Menu", "", 110)
	back.pressed.connect(func() -> void: get_tree().change_scene_to_file("res://scenes/Menu.tscn"))
	hb.add_child(back)

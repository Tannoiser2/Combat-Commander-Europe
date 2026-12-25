## Lettore del regolamento: capitoli a sinistra, una pagina alla volta a destra
## (si sfoglia con Avanti e Indietro, niente barre di scorrimento).
class_name Regolamento
extends PanelContainer

signal closed

var _chapters: Array = []
var _ci := 0
var _pi := 0
var _list: VBoxContainer
var _title: Label
var _text: RichTextLabel
var _page_lbl: Label
var _prev: Button
var _next: Button
var _buttons: Array = []


## `extra` = capitoli aggiunti in testa (es. le regole speciali dello scenario).
func setup(extra: Array = []) -> void:
	_chapters = extra.duplicate()
	_chapters.append_array(RegoleTesto.CAPITOLI)
	theme = Tema.get_theme()
	add_theme_stylebox_override("panel", Tema.box(Color(0.07, 0.08, 0.06, 0.985), Tema.BRASS, 2, 6, 12))
	var root := HBoxContainer.new()
	root.add_theme_constant_override("separation", 14)
	add_child(root)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 236
	left.add_theme_constant_override("separation", 3)
	root.add_child(left)
	left.add_child(Tema.title("REGOLAMENTO", 22))
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 2)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(_list)
	for i in _chapters.size():
		var b := Button.new()
		b.text = String(_chapters[i]["t"])
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		b.clip_text = true
		b.custom_minimum_size = Vector2(236, 30)
		b.add_theme_font_size_override("font_size", 16)
		b.add_theme_stylebox_override("normal", Tema.box(Tema.PANEL, Tema.EDGE.darkened(0.3), 1, 3, 5))
		b.pressed.connect(func() -> void: go(i, 0))
		_list.add_child(b)
		_buttons.append(b)
	var close := Button.new()
	close.text = "Chiudi"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(236, 38)
	close.pressed.connect(func() -> void:
		visible = false
		closed.emit())
	left.add_child(close)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	root.add_child(right)
	_title = Tema.title("", 24)
	_title.clip_text = true
	_title.custom_minimum_size.x = 200
	right.add_child(_title)
	_text = RichTextLabel.new()
	_text.bbcode_enabled = true
	_text.scroll_active = false
	_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text.custom_minimum_size = Vector2(320, 200)
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.add_theme_font_size_override("normal_font_size", 17)
	_text.add_theme_font_size_override("bold_font_size", 17)
	_text.add_theme_constant_override("line_separation", 2)
	right.add_child(_text)
	var nav := HBoxContainer.new()
	nav.alignment = BoxContainer.ALIGNMENT_CENTER
	nav.add_theme_constant_override("separation", 14)
	right.add_child(nav)
	_prev = Button.new()
	_prev.text = "Indietro"
	_prev.focus_mode = Control.FOCUS_NONE
	_prev.custom_minimum_size = Vector2(130, 38)
	_prev.pressed.connect(func() -> void: turn(-1))
	nav.add_child(_prev)
	_page_lbl = Label.new()
	_page_lbl.custom_minimum_size.x = 190
	_page_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nav.add_child(_page_lbl)
	_next = Button.new()
	_next.text = "Avanti"
	_next.focus_mode = Control.FOCUS_NONE
	_next.custom_minimum_size = Vector2(130, 38)
	_next.pressed.connect(func() -> void: turn(1))
	nav.add_child(_next)
	resized.connect(_fit_text)
	go(0, 0)


func go(ci: int, pi: int) -> void:
	_ci = clampi(ci, 0, _chapters.size() - 1)
	var pages: Array = _chapters[_ci]["p"]
	_pi = clampi(pi, 0, pages.size() - 1)
	_title.text = String(_chapters[_ci]["t"]).to_upper()
	_text.text = Glossario.vista(String(pages[_pi]))
	_page_lbl.text = "pagina %d di %d" % [_pi + 1, pages.size()]
	_prev.disabled = _ci == 0 and _pi == 0
	_next.disabled = _ci == _chapters.size() - 1 and _pi == pages.size() - 1
	for i in _buttons.size():
		var on := i == _ci
		(_buttons[i] as Button).add_theme_stylebox_override("normal",
			Tema.box(Tema.BRASS.darkened(0.5) if on else Tema.PANEL, Tema.BRASS if on else Tema.EDGE.darkened(0.3), 1, 3, 5))
	_fit_text()


func turn(d: int) -> void:
	var pages: Array = _chapters[_ci]["p"]
	var np := _pi + d
	if np < 0:
		if _ci > 0:
			go(_ci - 1, (_chapters[_ci - 1]["p"] as Array).size() - 1)
	elif np >= pages.size():
		if _ci < _chapters.size() - 1:
			go(_ci + 1, 0)
	else:
		go(_ci, np)


## Se la pagina non entra nell'altezza disponibile, rimpicciolisce il carattere
## quanto basta (mai sotto 13): niente scorrimento. Prova una misura per
## fotogramma, perché l'altezza del testo si aggiorna solo dopo il disegno.
var _fit_run := 0

func _fit_text() -> void:
	if _text == null or not is_inside_tree():
		return
	_fit_run += 1
	var run := _fit_run
	var fs := 18
	while fs >= 13:
		_text.add_theme_font_size_override("normal_font_size", fs)
		_text.add_theme_font_size_override("bold_font_size", fs)
		await get_tree().process_frame
		if run != _fit_run or not is_inside_tree():
			return
		if _text.size.y < 40.0 or _text.get_content_height() <= _text.size.y - 4.0:
			return
		fs -= 1

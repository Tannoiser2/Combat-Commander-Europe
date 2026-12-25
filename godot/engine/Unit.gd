## Dati di un'unità in gioco (pedina).
## RefCounted = dati puri, nessun nodo grafico allegato.
class_name Unit
extends RefCounted


var id: String
var faction: int       # Domain.Faction
var type: int          # Domain.UnitType
var unit_class: int    # Domain.UnitClass
var unit_name: String
var art_name: String = ""  ## Nome del file segnalino (senza estensione), es. "Lieutenant Y"
var nation_art: String = ""  ## Cartella arte della nazione reale (es. "Americani"); "" → stand-in

# ─── Statistiche (dalla pedina fisica) ───────────────────────────────────────
var fp: int = 0
var fp_boxed: bool = false
var range: int = 0
var range_boxed: bool = false
## Movimento «in scatola» (A39 Granate Fumogene). Il catalogo unità non porta
## ancora questo dato: default true (permissivo) finché non sarà disponibile.
var move_boxed: bool = true
var move: int = 4
var morale: int = 7
var command: int = 0       # solo leader: valore in cerchio
var move_penalty: int = 0  # solo armi: malus al PM del trasportatore
var ordnance: bool = false # arma a barra bianca (mortaio/cannone): Targeting Roll
var min_range: int = 0     # gittata minima (mortai: non possono sparare troppo vicino)
var smoke_capable: bool = false  ## arma che può tirare fumogeni (O20.2.1)
var fix_n: int = 2      ## 11.4: si ripara se il numero dell'Esagono Casuale è ≤ fix_n
var elim_n: int = 2     ## 11.4: è eliminata se il numero è > 10 − elim_n
var carrier_id: String = "" # solo armi (11.2): id dell'unità che la trasporta ("" = a terra)

# ─── Posizione sulla griglia ─────────────────────────────────────────────────
var q: int = 0
var r: int = 0

# ─── Stato ───────────────────────────────────────────────────────────────────
## true = efficiente, false = rotta (pedina rovesciata). Al cambio di lato le
## statistiche stampate passano da quelle del fronte a quelle del retro (3.2):
## il resto del codice legge sempre fp/range/move/morale/command «correnti».
var efficient: bool = true:
	set(v):
		if v == efficient:
			return
		efficient = v
		_apply_side()

# Statistiche dei due lati (fronte / rotto). Valide solo se has_sides.
var has_sides: bool = false
var f_fp: int = 0
var f_range: int = 0
var f_move: int = 0
var f_morale: int = 0
var f_command: int = 0
var b_fp: int = 0
var b_range: int = 0
var b_move: int = 0
var b_morale: int = 0
var suppressed: bool = false  ## marcatore di soppressione
var activated: bool = false   ## già attivata in questo turno
var veteran: bool = false     ## marcatore veterano
var concealed: bool = false   ## Mimetizzazione A29 armata (one-shot): sul prossimo
                              ## attacco subìto riduce il totale d'attacco della Copertura, poi si consuma
var hero: bool = false        ## Eroe (E58): leader a figura singola, mai sul Casualty Track


func _init(
	p_id: String, p_faction: int, p_type: int,
	p_class: int, p_name: String
) -> void:
	id = p_id
	faction = p_faction
	type = p_type
	unit_class = p_class
	unit_name = p_name


## Registra le statistiche del lato rotto (dal Manifesto delle unità). Va
## chiamata con l'unità sul lato efficiente.
func set_broken_side(bfp: int, brange: int, bmove: int, bmorale: int) -> void:
	f_fp = fp; f_range = range; f_move = move; f_morale = morale; f_command = command
	b_fp = bfp; b_range = brange; b_move = bmove; b_morale = bmorale
	has_sides = true
	_apply_side()


func _apply_side() -> void:
	if not has_sides or type == Domain.UnitType.WEAPON:
		return
	if efficient:
		fp = f_fp; range = f_range; move = f_move; morale = f_morale; command = f_command
	else:
		fp = b_fp; range = b_range; move = b_move; morale = b_morale; command = 0


func is_weapon() -> bool:
	return type == Domain.UnitType.WEAPON


func is_leader() -> bool:
	return type == Domain.UnitType.LEADER


func is_man() -> bool:
	return type != Domain.UnitType.WEAPON


## "Soldier icons" ai fini dell'impilamento (max 7/esagono, regola 8.2):
## squadra = 4, team = 2, leader = 1, arma = 0 (le armi non contano come figure).
func soldier_icons() -> int:
	match type:
		Domain.UnitType.SQUAD:
			return 4
		Domain.UnitType.TEAM:
			return 2
		Domain.UnitType.LEADER:
			return 1
		_:
			return 0


# ─── Stato di rottura (CC:E) ───────────────────────────────────────────────────
# Un'unità è "Rotta" quando `efficient == false` (lato rovesciato della pedina).
# Le unità rotte non possono sparare, devono ritirarsi (Rotta) e si recuperano
# con un tiro di Morale (Recupero). Un colpo su un'unità già rotta la elimina.

func is_broken() -> bool:
	return not efficient


## Potenza di fuoco effettiva: dimezzata (lato rovesciato) se rotta.
func effective_fp() -> int:
	if has_sides:
		return fp  # già quello del lato corrente
	return fp if efficient else int(fp / 2)


## Rompe l'unità (lato rovesciato). Stato distinto dalla soppressione.
func break_unit() -> void:
	efficient = false


## Sopprime l'unità (marcatore; resta sul lato efficiente).
func suppress() -> void:
	suppressed = true


## Recupera l'unità: toglie rottura e soppressione (Recupero O22).
func recover() -> void:
	efficient = true
	suppressed = false


func pos() -> Vector2i:
	return Vector2i(q, r)


func hex_key() -> String:
	return "%d,%d" % [q, r]


func clone() -> Unit:
	var u := Unit.new(id, faction, type, unit_class, unit_name)
	u.art_name = art_name
	u.nation_art = nation_art
	u.fp = fp; u.fp_boxed = fp_boxed
	u.range = range; u.range_boxed = range_boxed
	u.move_boxed = move_boxed
	u.move = move; u.morale = morale
	u.command = command; u.move_penalty = move_penalty
	u.ordnance = ordnance; u.min_range = min_range
	u.carrier_id = carrier_id
	u.q = q; u.r = r
	u.efficient = efficient; u.suppressed = suppressed
	u.activated = activated; u.veteran = veteran
	u.concealed = concealed; u.hero = hero
	u.has_sides = has_sides
	u.f_fp = f_fp; u.f_range = f_range; u.f_move = f_move; u.f_morale = f_morale; u.f_command = f_command
	u.b_fp = b_fp; u.b_range = b_range; u.b_move = b_move; u.b_morale = b_morale
	u._apply_side()
	return u

## Che cosa fa ogni Ordine, Azione ed Evento, detto in una riga. Le carte
## riportano solo il nome: questi testi compaiono quando si guarda una carta in
## grande, nel tutorial e nel regolamento.
class_name Glossario
extends RefCounted

const ORDINI := {
	Domain.OrderType.MOVE: "MOSSA — Attivi un'unità (o un comandante con i suoi uomini). Ognuna muove un esagono alla volta spendendo Punti Movimento. A ogni passo il nemico può rispondere col Fuoco di Opportunità.",
	Domain.OrderType.FIRE: "FUOCO — Attivi un'unità (o un comandante con i suoi uomini). Ogni pezzo attivato spara una volta a un esagono nemico in vista e a tiro, da solo o in un gruppo di fuoco. Fuori dal tuo turno la stessa carta vale come Fuoco di Opportunità.",
	Domain.OrderType.ADVANCE: "AVANZATA — Ogni unità attivata entra in un esagono adiacente senza contare il terreno e senza subire Fuoco di Opportunità. È il solo modo di entrare in un esagono nemico: lì si combatte corpo a corpo.",
	Domain.OrderType.RECOVER: "RECUPERO — Togli tutte le soppressioni alle tue unità, poi tiri per ogni tua unità rotta: sotto il suo Morale si riprende. Una sola volta per turno.",
	Domain.OrderType.ROUT: "RITIRATA — Scegli un giocatore (di solito l'avversario): tiri per ogni sua unità rotta. Sopra il Morale deve arretrare verso il proprio bordo di tanti esagoni quanta è la differenza; fuori mappa è eliminata.",
	Domain.OrderType.ARTY: "RICHIESTA D'ARTIGLIERIA — Con la Radio guasta: la ripari. Con la Radio efficiente: un tuo comandante non ancora attivato chiama il tiro su un esagono che vede; il colpo devia, poi colpisce l'esagono d'arrivo e i sei attorno.",
	Domain.OrderType.ARTY_DENIED: "ARTIGLIERIA NEGATA — La Radio nemica si guasta; se era già guasta è eliminata.",
	Domain.OrderType.PASS: "ORDINI CONTRADDITTORI — Questa carta non vale come Ordine: conta solo per l'Azione o per i dadi. Si può scartare.",
}

const AZIONI := {
	"BOMBE A MANO": "Prima del tiro d'attacco, se almeno un pezzo spara a un esagono adiacente: +2 FP.",
	"BUONA MIRA": "Solo il Difensore, prima del tiro d'attacco, se spara un'arma con FP stampato di almeno 5: +2 FP.",
	"CASAMATTA NASCOSTA": "Solo il Difensore, prima dei tiri di difesa in un esagono Obiettivo senza fortificazioni: compare una Casamatta (copertura 5).",
	"DEMOLIZIONI": "Quando l'avversario passa scartando carte: elimini una fortificazione in un esagono con una tua unità.",
	"FERITE LEGGERE": "Quando una tua Squadra sta per rompersi (o, già rotta, per essere eliminata): perdi 1 PV e al suo posto resta un Team nello stesso stato di prima.",
	"FILO SPINATO NASCOSTO": "Solo il Difensore, appena un'unità nemica entra in un esagono con Mossa o Avanzata: lì compare il Filo spinato. Uscirne costa tutti i Punti Movimento.",
	"FUOCO D'ASSALTO": "Durante una tua Mossa: un attacco di fuoco con le unità e le armi attivate a muovere che hanno il FP riquadrato.",
	"FUOCO INCROCIATO": "Prima del tiro d'attacco, se il bersaglio comprende unità che stanno muovendo: +2 FP.",
	"FUOCO MIRATO": "Prima del tiro d'attacco, se fra chi spara c'è una Squadra o un Team: +2 FP.",
	"FUOCO SOSTENUTO": "Prima del tiro d'attacco, se spara una mitragliatrice o un mortaio: +2 FP; ma se il tiro è un doppio l'arma si guasta.",
	"GRANATE FUMOGENE": "Durante una tua Mossa, con un'unità dal Movimento riquadrato: un segnalino Fumo (valore pescato a caso) nel suo esagono o in uno adiacente.",
	"IMBOSCATA": "Prima dei tiri di un corpo a corpo: l'avversario deve rompere una sua unità coinvolta. Se ne possono giocare più d'una.",
	"LOTTA SENZA QUARTIERE": "Alla fine di un corpo a corpo vinto, per i Sovietici (o per i Tedeschi contro i Sovietici): +2 PV.",
	"MIMETIZZAZIONE": "Prima dei tuoi tiri di difesa: l'attacco totale cala della copertura dell'esagono colpito.",
	"MINE NASCOSTE": "Solo il Difensore, appena un'unità nemica entra in un esagono con Mossa o Avanzata: lì compaiono le Mine, che attaccano subito chi è entrato (6 FP, copertura 0).",
	"ORDINI CONTRADDITTORI": "Questa carta non ha Azione.",
	"SVENTAGLIATA DI FUOCO": "Prima del tiro d'attacco, se tutti i pezzi hanno la gittata riquadrata: l'attacco colpisce anche un secondo esagono adiacente al primo.",
	"TRINCERAMENTI NASCOSTI": "Solo il Difensore, prima dei tiri di difesa in un esagono senza fortificazioni che non sia edificio o acqua: compaiono le Buche (copertura 3).",
	"TRINCERARSI": "Alla fine di un avanzamento del Tempo: Buche in un esagono con una tua unità.",
	"UNITA' NASCOSTA": "Solo il Difensore, quando l'avversario passa scartando: tiri sulla Tabella di Supporto e l'unità compare nella tua zona di schieramento, in un esagono vuoto con copertura.",
}

const EVENTI := {
	"ACQUATTARSI": "Ogni tua Squadra fuori dal raggio di Comando di un tuo comandante viene soppressa.",
	"BREZZA": "Via tutti i segnalini Fumo; gli Incendi si allargano di un esagono sottovento.",
	"COMANDO E CONTROLLO": "Guadagni 1 PV per ogni Obiettivo che controlli.",
	"COMMISSARIO": "Il giocatore sovietico sceglie una sua unità rotta e tira: sopra il Morale è eliminata, altrimenti si riprende.",
	"CRATERI": "Buche nell'esagono casuale (se non è acqua, incendio o già fortificato).",
	"DIVIDERSI": "Puoi sostituire una tua Squadra con due Team.",
	"EROE": "Il tuo Eroe compare in un esagono con tue unità e può far riprendere un'unità rotta lì presente. L'Eroe si può attivare più volte nello stesso turno.",
	"FUOCO DI SOPPRESSIONE": "Puoi sopprimere un'unità nemica a tiro e in vista di una tua mitragliatrice efficiente.",
	"IMPETO": "La tua soglia di resa sale di uno.",
	"INCENDIO": "Incendio nell'esagono casuale: toglie Fumo e fortificazioni, blocca vista e passaggio; chi c'è dentro si sposta in un esagono adiacente o è eliminato.",
	"INFILTRAZIONI": "Tiri sulla Tabella di Supporto: l'unità compare dentro o accanto all'esagono casuale.",
	"INTERDIZIONE": "Devi sopprimere un'unità (tua o nemica) che sta in un esagono con copertura inferiore a 1.",
	"MACERIE": "Filo spinato nell'esagono casuale (se non è acqua, incendio o già fortificato).",
	"MALFUNZIONAMENTO": "L'arma efficiente più vicina all'esagono casuale si guasta.",
	"MEDICO": "Devi scegliere un'unità rotta (tua o nemica): si riprende.",
	"NEBBIA DI GUERRA": "Ogni giocatore perde una carta a caso dalla mano.",
	"OBIETTIVO DELLA MISSIONE": "Peschi un chit Obiettivo segreto in più.",
	"OBIETTIVO STRATEGICO": "Si pesca un chit Obiettivo in più, scoperto per entrambi.",
	"POLVERE": "Fumo (valore pescato a caso) nell'esagono casuale.",
	"PRIGIONIERI DI GUERRA": "Devi eliminare una tua unità rotta che sia nello stesso esagono o accanto a un'unità nemica.",
	"PROCEDERE FERITI": "Scegli un'unità eliminata (tua o nemica): rientra rotta dentro o accanto all'esagono casuale.",
	"PROMOZIONE SUL CAMPO": "Puoi far comparire il Soldato semplice (Morale 6, Comando 2) nell'esagono di una tua unità rotta.",
	"RICOGNIZIONE": "L'avversario deve rivelare uno dei suoi chit Obiettivo segreti.",
	"RINFORZI": "Tiri sulla Tabella di Supporto: l'unità entra dal tuo bordo (una Radio va nella tua casella d'artiglieria).",
	"SACCHEGGIO": "Puoi rimettere in gioco un'arma eliminata, dandola a una tua unità che non ne ha.",
	"SCONTRO SENZA PERDITE": "Guadagni 1 PV per ogni unità nemica fra le perdite.",
	"SHOCK DA COMBATTIMENTO": "L'unità più vicina all'esagono casuale (di chiunque) si rompe.",
	"SPIONAGGIO": "Vedi la mano dell'avversario e puoi fargli scartare una carta.",
	"SUPPORTO AEREO": "Puoi rompere tutte le unità nell'esagono casuale o, se è vuoto, nell'esagono occupato più vicino.",
	"TEMPRATI DALLA GUERRA": "Una tua unità diventa Veterana: +1 a FP, gittata, movimento e morale.",
	"TRAPPOLA ESPLOSIVA": "Mine nell'esagono casuale (se non è acqua, incendio o già fortificato).",
	"TRINCERAMENTO": "Puoi mettere delle Buche in un esagono con tue unità.",
	"UCCISO IN AZIONE": "Devi scegliere un'unità rotta (tua o nemica): è eliminata.",
	"White Phosphorus": "FOSFORO BIANCO — Puoi mettere Fumo accanto a una tua Squadra efficiente: chi ha unità in quell'esagono deve romperne una.",
	"ZAPPATORI": "Puoi togliere dalla mappa un segnalino Mine o Filo spinato.",
}


## I nomi come sono stampati sulle carte italiane. Il motore usa i nomi dei dati;
## tutto ciò che va a schermo passa di qui, così testo e carte dicono lo stesso.
const NOMI := [
	["BUONA MIRA", "MIRA PREDETERMINATA§"], ["Buona Mira", "Mira predeterminata§"], ["Buona mira", "Mira predeterminata§"],
	["FUOCO MIRATO", "BUONA MIRA"], ["Fuoco Mirato", "Buona mira"], ["Fuoco mirato", "Buona mira"],
	["SVENTAGLIATA DI FUOCO", "FUOCO DIFFUSO"], ["Sventagliata Di Fuoco", "Fuoco diffuso"],
	["Sventagliata di Fuoco", "Fuoco diffuso"], ["Sventagliata di fuoco", "Fuoco diffuso"], ["Sventagliata", "Fuoco diffuso"],
	["MIMETIZZAZIONE", "OCCULTAMENTO"], ["Mimetizzazione", "Occultamento"],
	["TRINCERARSI", "SCAVO"], ["Trincerarsi", "Scavo"],
	["LOTTA SENZA QUARTIERE", "NESSUN QUARTIERE"], ["Lotta Senza Quartiere", "Nessun quartiere"], ["Lotta senza quartiere", "Nessun quartiere"],
	["ORDINI CONTRADDITTORI", "PASSARE (SCARTARE)"], ["Ordini Contraddittori", "Passare (scartare)"], ["Ordini contraddittori", "Passare (scartare)"],
	["RITIRATA", "ROTTA"], ["Ritirata", "Rotta"],
	["MOSSA", "MUOVERE"], ["AVANZATA", "AVANZARE"], ["RECUPERO", "RECUPERARE"],
	["RICHIESTA D'ARTIGLIERIA", "RICHIESTA DI ARTIGLIERIA"],
]


static func vista(t: String) -> String:
	for pair in NOMI:
		if t.contains(String(pair[0])):
			t = t.replace(String(pair[0]), String(pair[1]))
	return t.replace("§", "")


static func ordine(order: int) -> String:
	return String(ORDINI.get(order, ""))


static func azione(nome: String) -> String:
	return String(AZIONI.get(nome, ""))


static func evento(nome: String) -> String:
	return String(EVENTI.get(nome, ""))


## Testo completo di una carta, per l'anteprima grande.
static func carta(c: Card) -> String:
	if c == null:
		return ""
	var t := "[b]ORDINE[/b] · " + ordine(c.order)
	if c.action_name != "" and c.action_name != "ORDINI CONTRADDITTORI":
		t += "\n[b]AZIONE · %s[/b] — %s" % [c.action_name.capitalize(), azione(c.action_name)]
	var ev := evento(c.event_name)
	if ev != "":
		t += "\n[b]EVENTO · %s[/b] (solo se pescato da un tiro con innesco) — %s" % [c.event_name.capitalize(), ev]
	return vista(t)

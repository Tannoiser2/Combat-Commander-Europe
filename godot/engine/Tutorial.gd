## Partita guidata: l'istruttore che accompagna passo passo.
##
## Non è un filmato: è una vera partita (scenario 1, sempre con le stesse carte)
## in cui, a ogni decisione, l'istruttore spiega che cosa sta succedendo, quale
## regola si applica e che cosa conviene fare, indicando la mossa consigliata
## sulla mappa. Il giocatore può seguirla o fare di testa sua.
class_name Tutorial
extends RefCounted

const SCENARIO := 1
const SEED := 19410707

var seen: Dictionary = {}        ## lezioni già mostrate
var advisor: Bot = null


## Pagine introduttive, mostrate prima della prima decisione.
static func intro() -> Array:
	return [
		{ "t": "BENVENUTO, COMANDANTE",
		  "x": "Questa è una [b]partita guidata[/b] di Combat Commander: Europe. Giochi davvero lo scenario 1, [b]Fat Lipki[/b] (luglio 1941): i tuoi Tedeschi contro i Sovietici, in uno scontro d'incontro per un villaggio.\n\nA ogni scelta ti spiego [b]che cosa succede[/b], [b]quale regola vale[/b] e [b]che cosa conviene fare[/b]; la mossa che ti consiglio è segnata sulla mappa con un doppio anello bianco e la scritta CONSIGLIO. Puoi sempre fare diversamente." },
		{ "t": "LA MAPPA E GLI OBIETTIVI",
		  "x": "La mappa è fatta di esagoni. Ogni terreno ha un [b]costo[/b] per entrarci, una [b]copertura[/b] che protegge chi c'è dentro e un effetto sulla [b]vista[/b]: boschi ed edifici la bloccano, macchia e frutteti la ostacolano.\n\nI cinque esagoni cerchiati sono gli [b]Obiettivi[/b]: valgono Punti Vittoria per l'ultimo lato che li ha occupati da solo. Tocca un esagono qualsiasi per leggere terreno, copertura e chi c'è." },
		{ "t": "LE PEDINE",
		  "x": "Ogni pedina è una [b]Squadra[/b] (4 figure), un [b]Team[/b] (2) o un [b]Comandante[/b] (1). I numeri sono, nell'ordine: [b]Potenza di Fuoco[/b], [b]Gittata[/b], [b]Movimento[/b] e [b]Morale[/b]. Il numero nell'esagono nero dei comandanti è il [b]Comando[/b]: è il raggio entro cui attivano gli altri, e si somma ai valori di chi sta nel loro stesso esagono.\n\nUn'unità colpita si [b]rompe[/b] (si gira sul retro, più debole); colpita ancora è [b]eliminata[/b]." },
		{ "t": "LE CARTE",
		  "x": "Non ci sono dadi né turni rigidi: tutto passa dalle [b]carte del Fato[/b]. Ogni carta ha quattro fasce: in alto un [b]Ordine[/b] (si gioca nel tuo turno), poi un'[b]Azione[/b] (si gioca quando capita l'occasione, anche nel turno nemico), un [b]Evento[/b] e, in basso, un esagono casuale e [b]due dadi[/b].\n\nOgni tiro di dadi è la carta in cima al tuo mazzo. In mano vedi la metà alta delle carte, Ordine e Azione: toccane una per vederla intera con la spiegazione. Sulle carte gli Ordini sono scritti come verbi: MUOVERE, FUOCO, AVANZARE, RECUPERARE, ROTTA." },
		{ "t": "IL TUO TURNO",
		  "x": "Nel tuo turno fai [b]una[/b] di queste due cose:\n· giochi carte come [b]Ordini[/b], uno alla volta (qui fino a 2 per turno), vedendo l'esito di ciascuno prima del successivo;\n· oppure [b]scarti[/b] le carte che non ti servono (i Tedeschi fino a 5).\nPoi ripeschi fino ad avere la mano piena, e tocca all'avversario.\n\nLe [b]Azioni[/b] invece si giocano in qualunque momento adatto, anche fuori turno: te le propongo io quando si possono usare." },
		{ "t": "COME SI VINCE",
		  "x": "Si vince a [b]Punti Vittoria[/b]: obiettivi, unità nemiche eliminate, tue unità uscite dal bordo avversario. Il segnalino dei PV sta in alto: pende dalla parte di chi è avanti.\n\nLa partita non ha una durata fissa. Il [b]Tempo[/b] avanza quando un tiro mostra TEMPO! o un mazzo finisce; dalla casella rossa in poi, a ogni avanzamento si tira per la [b]Morte Subitanea[/b], che chiude la partita. Chi perde troppe unità si [b]arrende[/b] subito.\n\nCominciamo: tocca a te." },
	]


## Spiegazione della decisione in corso: { "t": titolo, "x": testo } oppure {}.
func lesson(p: Dictionary, flow: Flow) -> Dictionary:
	var kind := String(p.get("kind", ""))
	var key := kind
	if kind == "turn":
		key = "turn2" if flow.orders_done > 0 else "turn"
	if kind == "activate":
		key = "activate_%d" % int(p.get("order", 0))
	if kind == "pick_mover":
		key = "pick_mover_%d" % int(p.get("order", 0))
	var first := not seen.has(key)
	seen[key] = true
	var L := _text(key, p, flow)
	if L.is_empty():
		return {}
	L["first"] = first
	return L


func _text(key: String, p: Dictionary, flow: Flow) -> Dictionary:
	match key:
		"setup":
			return { "t": "SCHIERAMENTO", "x": "Prima di cominciare puoi disporre le tue unità nella zona evidenziata. Regola d'oro: [b]comandanti insieme alle squadre[/b] (danno il loro Comando a chi sta nello stesso esagono e attivano chi è nel raggio) e mai più di [b]7 figure[/b] per esagono. Lo schieramento proposto va bene: conferma." }
		"setup_place":
			return { "t": "SCHIERAMENTO", "x": "Tocca un esagono della zona per mettere lì l'unità. Cerca copertura (boschi, edifici) e resta vicino a un comandante." }
		"turn":
			return { "t": "SCEGLI UN ORDINE", "x": "Guarda la mano: le carte col [b]bordo dorato[/b] si possono giocare adesso come Ordine. Sulla mappa, i [b]fili dorati[/b] uniscono ogni comandante agli uomini che può attivare, e un [b]gallone dorato[/b] segna le unità «in comando».\n\nUna buona apertura è una [b]Mossa[/b] guidata da un comandante: porta più unità verso gli obiettivi con una carta sola. Tocca la carta, leggila, poi GIOCA." }
		"turn2":
			return { "t": "UN ALTRO ORDINE?", "x": "Hai ancora Ordini a disposizione in questo turno. Ricorda: [b]ogni unità si attiva una volta sola per turno[/b] (quelle già usate sono scurite e marcate GIÀ ATTIVATA), quindi il secondo Ordine va a unità diverse. Se non hai niente di utile, [b]Fine turno[/b]: le carte tenute restano tue, e ripeschi solo quelle giocate." }
		"discard":
			return { "t": "SCARTARE", "x": "Scartare è un turno a tutti gli effetti: rinunci agli Ordini per cambiare carte. Tocca le carte da buttare, poi conferma. Tieni sempre almeno un [b]Fuoco[/b] (serve anche a reagire nel turno nemico) e le Azioni adatte al tuo piano; butta gli Ordini che ora non puoi usare." }
		"activate_%d" % Domain.OrderType.MOVE:
			return { "t": "MOSSA · CHI ATTIVI?", "x": "Un Ordine attiva [b]una[/b] pedina. Ma se quella pedina è un [b]comandante[/b], lui attiva anche gli uomini entro il suo raggio di Comando: è il cuore del gioco.\n\nSulla mappa ogni comandante mostra la sua area e i fili verso chi può attivare, con la scritta COMANDA N UNITÀ. Tocca il comandante per muovere tutto il gruppo; tocca una squadra per muovere solo lei." }
		"activate_%d" % Domain.OrderType.FIRE:
			return { "t": "FUOCO · CHI ATTIVI?", "x": "Come per la Mossa: una pedina sola, oppure un comandante con i suoi uomini. Per sparare, almeno uno degli attivati deve avere un nemico [b]in vista[/b] e [b]a tiro[/b] (la Gittata conta gli esagoni fino al bersaglio).\n\nAttivare il comandante conviene quasi sempre: più pezzi fanno un [b]gruppo di fuoco[/b] più forte, e chi è nel suo esagono riceve anche il suo Comando su Potenza di Fuoco e Gittata." }
		"activate_%d" % Domain.OrderType.ADVANCE:
			return { "t": "AVANZATA · CHI ATTIVI?", "x": "L'Avanzata sposta ogni unità attivata di [b]un solo esagono[/b], senza contare il terreno e senza che il nemico possa sparare. È il modo per chiudere le distanze sotto il fuoco e l'[b]unico[/b] per entrare in un esagono nemico e dare l'assalto." }
		"group":
			return { "t": "CHI SEGUE IL COMANDANTE?", "x": "L'area dorata è il raggio di Comando. Le unità marcate [b]DENTRO[/b] (filo pieno) eseguiranno l'Ordine; quelle [b]FUORI[/b] (filo tratteggiato) restano libere per un altro Ordine in questo turno. Tocca una pedina per cambiarla, poi premi [b]CONFERMA[/b].\n\nAttenzione: chi attivi ora non potrà essere attivato di nuovo fino al tuo prossimo turno." }
		"pick_mover_%d" % Domain.OrderType.MOVE:
			return { "t": "CHI MUOVE ADESSO?", "x": "Le unità attivate muovono [b]una alla volta[/b]: finisci il movimento di una prima di cominciare l'altra. Quelle che devono ancora muovere hanno l'etichetta [b]DEVE MUOVERE[/b] e l'anello dorato: tocca quella con cui vuoi cominciare. Chi ha già finito è marcato HA MOSSO.\n\nConsiglio pratico: muovi prima chi rischia meno e vedi come reagisce il nemico." }
		"pick_mover_%d" % Domain.OrderType.ADVANCE:
			return { "t": "CHI AVANZA ADESSO?", "x": "Tocca l'unità (etichetta PUÒ AVANZARE) da spostare di un esagono. Puoi anche lasciarne ferma qualcuna, ma almeno una deve avanzare." }
		"move_together":
			return { "t": "MUOVERE INSIEME", "x": "Unità attivate che partono dallo stesso esagono possono muovere [b]in gruppo[/b]: restano unite per tutta la Mossa e vanno al passo della più lenta. È comodo per tenere un comandante con le sue squadre (il suo Comando aumenta anche il loro Movimento), ma un solo colpo nemico le prende tutte." }
		"move":
			return { "t": "UN PASSO ALLA VOLTA", "x": "Gli esagoni [b]verdi[/b] sono quelli in cui puoi entrare, con il costo in Punti Movimento (PM). In alto nella guida leggi quanti PM restano. Entrare in un bosco o in un edificio costa 2, salire di quota +1, scavalcare una siepe o un muro +1; chi entra su una strada guadagna 1 PM.\n\n[b]A ogni passo[/b] il nemico può sparare (Fuoco di Opportunità): finisci il movimento [b]al coperto[/b] e fuori vista se puoi. Quando hai finito premi FERMA QUI." }
		"react":
			return { "t": "REAGIRE ALLA MOSSA NEMICA", "x": "Un'unità nemica è appena entrata nell'esagono segnato in rosso. Se hai in mano una carta [b]Fuoco[/b] puoi giocarla come [b]Fuoco di Opportunità[/b]: attivi chi vede quell'esagono e spari subito. Contro chi muove vale doppio: col [b]pareggio[/b] il bersaglio si rompe invece di restare soltanto soppresso.\n\nLe unità attivate così possono sparare di nuovo a ogni passo successivo di questa Mossa, [b]gratis[/b]. Ma giocare la carta ti lascia senza: decidi se questo bersaglio vale la spesa." }
		"fire_target":
			return { "t": "SCEGLI IL BERSAGLIO", "x": "Gli esagoni [b]rossi[/b] sono i bersagli possibili. L'etichetta dice con quale Potenza di Fuoco (FP) colpiresti e che copertura ha il nemico.\n\nIl conto è: [b]FP + 2 dadi[/b] contro [b]Morale + copertura + 2 dadi[/b] di ciascuna unità nell'esagono. Scegli il bersaglio dove il tuo FP supera di più il loro Morale coperto: allo scoperto, o già rotto (un secondo colpo lo elimina)." }
		"fire_group":
			return { "t": "IL GRUPPO DI FUOCO", "x": "Più pezzi che vedono lo stesso bersaglio possono sparare insieme: il [b]più forte[/b] mette il suo FP, [b]ogni altro aggiunge +1[/b]. Devono stare nello stesso esagono o in esagoni adiacenti a catena. Un'arma (mitragliatrice) è un pezzo a sé, distinto da chi la porta.\n\nTogli dal gruppo chi vuoi tenere per un secondo attacco nello stesso Ordine, poi premi FUOCO. Mortai e cannoni sparano sempre da soli e prima devono [b]colpire[/b]: il prodotto dei due dadi deve superare la distanza." }
		"fire_mods":
			return { "t": "RINFORZARE L'ATTACCO", "x": "Prima di tirare puoi aggiungere [b]Azioni[/b] dalla mano: sono le carte col bordo dorato. Ognuna dà [b]+2 FP[/b] se la sua condizione è vera (Bombe a mano: bersaglio adiacente; Fuoco sostenuto: spara una mitragliatrice; Fuoco mirato: spara una squadra...).\n\nRicorda che una carta giocata come Azione non potrà più servirti come Ordine: usala se sposta davvero le probabilità." }
		"defense":
			return { "t": "DIFENDERSI", "x": "Il nemico ha tirato: in guida vedi il suo [b]totale d'attacco[/b]. Ora ogni tua unità nell'esagono tira Morale + copertura + 2 dadi. Prima, però, puoi giocare un'Azione difensiva: [b]Mimetizzazione[/b] abbassa l'attacco della copertura dell'esagono; al Difensore dello scenario, Trinceramenti e Casamatta nascosti danno copertura sul momento." }
		"reroll":
			return { "t": "LA CARTA INIZIATIVA", "x": "Hai la carta [b]Iniziativa[/b]: puoi far [b]ripetere[/b] un tiro appena fatto, tuo o del nemico. Il prezzo: la carta passa all'avversario, che potrà usarla contro di te.\n\nL'Iniziativa decide anche i [b]pareggi[/b] a fine partita. Spendila per i tiri che contano: un comandante che sta per rompersi, un corpo a corpo, la Morte Subitanea." }
		"sniper":
			return { "t": "CECCHINO!", "x": "Il tiro portava l'innesco [b]CECCHINO![/b]: si scopre una carta, si legge il suo esagono casuale, e puoi [b]rompere[/b] un'unità in quell'esagono o in uno adiacente. Scegli la più preziosa: un comandante, o un'unità già rotta (così è eliminata)." }
		"light_wounds":
			return { "t": "FERITE LEGGERE", "x": "Una tua Squadra sta per rompersi. Con questa Azione la salvi a metà: paghi 1 PV e la Squadra diventa un [b]Team[/b] nello stesso stato di prima (efficiente se lo era). Conviene quasi sempre se la squadra era integra." }
		"ambush":
			return { "t": "IMBOSCATA", "x": "Sta per cominciare un [b]corpo a corpo[/b]. Con l'Imboscata, prima dei tiri l'avversario deve [b]rompere[/b] una sua unità: un'unità rotta ha meno Potenza di Fuoco, e una già rotta è eliminata. Nelle mischie è la carta più forte: giocala." }
		"ambush_victim":
			return { "t": "QUALE UNITÀ SUBISCE?", "x": "Devi scegliere quale tua unità si rompe. Sacrifica quella che pesa meno sul totale della mischia, o una già rotta se vale poco." }
		"no_quarter":
			return { "t": "LOTTA SENZA QUARTIERE", "x": "Hai vinto la mischia: questa Azione ti dà 2 PV in più." }
		"advance":
			return { "t": "AVANZARE", "x": "Tocca l'esagono adiacente in cui entrare. Gli esagoni [b]rossi[/b] contengono nemici: entrandoci scatta il [b]corpo a corpo[/b] alla fine dell'Ordine. Lì ogni lato somma la Potenza di Fuoco delle sue unità (+1 per ogni FP riquadrato) e tira due dadi: [b]chi fa meno perde tutto[/b]; in parità cadono entrambi.\n\nEntra solo se sei nettamente più forte o hai un'Imboscata in mano." }
		"rout_who":
			return { "t": "RITIRATA · SU CHI?", "x": "La Ritirata si gioca quasi sempre sul [b]nemico[/b]: per ogni sua unità rotta tiri due dadi; se superi il suo Morale (copertura compresa) arretra verso il suo bordo di tanti esagoni quanta è la differenza. Serve a sloggiare unità rotte dagli obiettivi o a spingerle fuori mappa." }
		"retreat":
			return { "t": "DOVE RIPIEGA?", "x": "La tua unità rotta deve arretrare verso il tuo bordo. Scegli l'esagono con più copertura, meglio se vicino a un comandante che potrà aiutarla a riprendersi." }
		"spotter":
			return { "t": "ARTIGLIERIA · L'OSSERVATORE", "x": "Scegli il comandante efficiente che chiama il tiro: deve [b]vedere[/b] l'esagono bersaglio, e verrà attivato." }
		"arty_target":
			return { "t": "ARTIGLIERIA · DOVE?", "x": "Tocca un esagono in vista dell'osservatore. Il colpo [b]devia[/b]: se il tiro per colpire riesce (prodotto dei dadi maggiore della distanza) si sposta di un esagono due volte; se fallisce può finire lontano. Poi colpisce l'esagono d'arrivo e i sei attorno, [b]amici compresi[/b]: non chiamarlo vicino ai tuoi." }
		"arty_kind":
			return { "t": "ESPLOSIVO O FUMO?", "x": "Il tiro esplosivo attacca ogni esagono occupato dell'area. La cortina fumogena mette Fumo in tutti e sette gli esagoni: serve a coprire un'avanzata allo scoperto." }
		"smoke":
			return { "t": "GRANATE FUMOGENE", "x": "Scegli dove mettere il Fumo: nell'esagono dell'unità o in uno adiacente. Il Fumo toglie Potenza di Fuoco a ogni tiro che lo attraversa, vi entra o ne esce, quanto il valore pescato (da 1 a 10). Mettilo fra te e chi ti sparerebbe, o direttamente dove stai per entrare." }
		"dig_in":
			return { "t": "TRINCERARSI", "x": "Il Tempo è avanzato: puoi scavare delle [b]Buche[/b] (copertura 3) in un esagono con una tua unità. Scegli quello più esposto o un obiettivo." }
		"overstack":
			return { "t": "TROPPE FIGURE", "x": "A fine turno in un esagono non possono restare più di [b]7 figure[/b]. Devi eliminare unità finché rientri nel limite; prima puoi dividere una Squadra in due Team per perderne solo metà. La prossima volta distribuisci le unità prima di chiudere il turno." }
		"exit_space":
			return { "t": "USCIRE DALLA MAPPA", "x": "Uscire dal bordo nemico dà subito i PV dell'unità (2 una Squadra, 1 un Team, 1 + Comando un comandante). L'unità va sulla Traccia del Tempo e [b]rientra come rinforzo[/b] dal tuo bordo quando il Tempo arriva alla casella che scegli." }
		"smoke_remove":
			return { "t": "IL FUMO SI DIRADA", "x": "Chi fa avanzare il Tempo toglie un segnalino Fumo a sua scelta: togli quello che ripara il nemico." }
		"place_unit":
			return { "t": "DOVE ENTRA?", "x": "Scegli l'esagono in cui far comparire l'unità: al coperto, e dove può essere utile subito." }
		"support":
			return { "t": "TABELLA DI SUPPORTO", "x": "Il tiro ha indicato una colonna della Tabella di Supporto della tua nazione: scegli una delle unità disponibili in quell'anno." }
		"event_choice":
			return { "t": "UN EVENTO", "x": "Un tiro portava l'innesco [b]EVENTO![/b]: si scopre la carta successiva e si applica il suo Evento, che spesso chiede una scelta. Leggi la richiesta nella guida: «puoi» è facoltativo, «devi» è obbligatorio." }
		"hidden_unit", "demolitions":
			return { "t": "REAGIRE ALLO SCARTO", "x": "L'avversario ha passato il turno scartando: alcune Azioni si giocano proprio adesso." }
		"smoke_target":
			return { "t": "TIRO FUMOGENO", "x": "Mortai e cannoni con la scritta Smoke possono mettere Fumo in un qualsiasi esagono a tiro e in vista, anche vuoto: prima però devono colpire." }
	return {}


## Lezione legata a quel che accade in cronaca (una volta sola per tipo).
func event_lesson(ev: Dictionary) -> Dictionary:
	var kind := String(ev.get("kind", ""))
	var text := String(ev.get("text", ""))
	var key := ""
	if kind == "time":
		key = "time"
	elif kind == "roll" and text.contains("EVENTO"):
		key = "ev"
	elif kind == "roll" and text.contains("INCEPPAMENTO"):
		key = "jam"
	elif kind == "melee":
		key = "melee"
	elif String(ev.get("fx", "")) == "break":
		key = "break"
	elif kind == "bad" and text.contains("soppressa"):
		key = "supp"
	elif kind == "kill":
		key = "kill"
	elif kind == "vp" and text.contains("Obiettivo"):
		key = "obj"
	if key == "" or seen.has("e_" + key):
		return {}
	seen["e_" + key] = true
	match key:
		"time":
			return { "t": "IL TEMPO AVANZA", "x": "Un tiro mostrava [b]TEMPO![/b] (oppure un mazzo è finito). Il segnalino del Tempo avanza di una casella; chi l'ha fatto avanzare rimescola mazzo e scarti; il Difensore, se c'è, prende 1 PV; si toglie un Fumo; arrivano i rinforzi previsti. Dalla casella rossa in poi si tira anche per la [b]Morte Subitanea[/b]: un tiro inferiore al numero della casella chiude la partita." }
		"ev":
			return { "t": "EVENTO!", "x": "Alcune carte, usate come tiro di dadi, portano un innesco in un riquadro rosso. Con [b]EVENTO![/b] il gioco si ferma, chi ha tirato scopre la carta successiva e ne applica l'Evento (la terza fascia). Può essere un aiuto o un guaio, per chiunque." }
		"jam":
			return { "t": "INCEPPAMENTO!", "x": "In un tiro d'attacco, l'innesco [b]INCEPPAMENTO![/b] guasta tutte le armi che stavano sparando. Un'arma guasta non spara; si ripara o si perde quando esce un esagono casuale (Cecchino, certi Eventi): numeri bassi la riparano, numeri alti la eliminano." }
		"melee":
			return { "t": "CORPO A CORPO", "x": "Due lati nello stesso esagono: alla fine dell'Ordine si combatte. Prima le Imboscate, poi ogni lato somma la Potenza di Fuoco delle sue unità (+1 per ogni FP riquadrato) e tira. [b]Il totale più basso perde tutte le sue unità[/b]; in parità sono eliminati entrambi." }
		"break":
			return { "t": "UNITÀ ROTTA", "x": "Il totale d'attacco ha superato la difesa: l'unità si [b]rompe[/b] e si gira sul lato debole (fascia rossa ROTTA). Può ancora agire, ma male, e [b]un altro colpo la elimina[/b]. Per riprenderla serve l'Ordine [b]Recupero[/b]: si tira sotto il suo Morale, e un comandante nello stesso esagono aiuta." }
		"supp":
			return { "t": "UNITÀ SOPPRESSA", "x": "Attacco e difesa hanno [b]pareggiato[/b]: l'unità è soppressa (fascia arancione). Perde 1 a Potenza di Fuoco, Gittata, Movimento e Morale e non può usare la sua arma. La soppressione si toglie solo con un Ordine Recupero." }
		"kill":
			return { "t": "UNITÀ ELIMINATA", "x": "Un'unità eliminata dà PV all'avversario (2 una Squadra, 1 un Team, 1 + Comando un comandante) e va fra le [b]perdite[/b]: chi raggiunge il proprio limite, in alto a destra, si arrende e perde subito." }
		"obj":
			return { "t": "OBIETTIVO CONQUISTATO", "x": "Un Obiettivo passa a chi lo occupa [b]da solo[/b], e resta suo anche se poi se ne va: per riprenderlo il nemico deve entrarci. Il suo valore si sposta sul segnalino dei PV, quindi un obiettivo da 2 PV che cambia mano vale uno scarto di 4." }
	return {}


## Indice dell'opzione consigliata per la decisione in corso (-1 se nessuna).
func suggest(flow: Flow) -> int:
	if flow == null or flow.pending.is_empty():
		return -1
	if advisor == null or advisor.flow != flow:
		advisor = Bot.new(flow, 2, 7)
	var kind := String(flow.pending["kind"])
	if kind in ["setup", "setup_place"]:
		for i in (flow.pending["options"] as Array).size():
			if String(flow.pending["options"][i].get("id", "")) in ["confirm", "no"]:
				return i
	return advisor.pick()

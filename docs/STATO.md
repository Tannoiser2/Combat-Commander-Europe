# Stato del gioco — v0.52.0

## Fatto e verificato con partite automatiche su tutti i 24 scenari

- Sequenza di gioco: Ordini uno alla volta fino al limite, oppure scarto col limite della nazione; pesca a fine turno; sovraccarico a fine turno.
- Attivazione: unità singola o comandante con gli uomini nel raggio di Comando, scelti uno per uno.
- Ordini: Mossa, Fuoco, Avanzata (con corpo a corpo), Recupero, Ritirata (su di sé o sull'avversario), Richiesta d'Artiglieria (accesso alla batteria, tiro esplosivo o fumogeno, deviazione), Artiglieria Negata, Ordini Contraddittori.
- Azioni: Fuoco di Opportunità, Fuoco d'Assalto, Fuoco Sostenuto, Fuoco Mirato, Bombe a Mano, Fuoco Incrociato, Buona Mira, Sventagliata, Mimetizzazione, Trinceramenti/Mine/Filo/Casamatta Nascosti, Granate Fumogene, Ferite Leggere, Imboscata, Lotta senza Quartiere, Trincerarsi, Demolizioni.
- Inneschi: Tempo! (sequenza completa con Morte Subitanea, PV al Difensore, fumo, rinforzi, Trincerarsi), Cecchino con scelta, Evento, Inceppamento; mazzo esaurito = Tempo.
- Carta Iniziativa: ripetizione di un tiro sfavorevole.
- Unità rotte con le statistiche del retro della pedina; soppressione; armi portate e guaste.
- Vittoria: obiettivi con chit aperti e segreti, PV da eliminazione e da uscita, resa, annientamento, Morte Subitanea.
- Bordi amici per scenario (alto/basso o sinistra/destra).

## Aggiunto nella v0.51

- Tabelle di Supporto delle sei nazioni; azione Unità Nascosta; evento Rinforzi a norma.
- Eventi Saccheggio, Procedere Feriti, Fosforo Bianco (col registro delle pedine eliminate).
- Colline: vantaggio d'altura, creste, esagoni ciechi, ostacoli e hindrance per quota.
- Strada: copertura −1 e +1 al Movimento.
- Muovere insieme (O21.2).
- Targhette 3D nuove.

## Aggiunto nella v0.52

Vedi `docs/AUDIT_v0.52.md` per l'elenco completo, con i paragrafi del regolamento.

- Sedici Eventi rifatti; fumo a valore variabile; armi guaste; tiro fumogeno; colpi fra gli alberi; armi speciali; muri, siepi e canaloni; passaggio dell'arma; sovraccarico, rinforzi e uscita a scelta del giocatore.
- Fili di comando, etichette d'Ordine sulle pedine, striscia dei passi, carte grandi, nomi come sulle carte, pulsante Consiglio.
- Partita guidata con istruttore; regolamento in 16 capitoli.
- IA di seconda generazione (`engine/Bot.gd`), misurata contro la precedente con `tests/Duello`.
- Soldati animati in 3D (da Ambush).

## Semplificazioni e cose ancora da fare

Elenco aggiornato nell'audit, paragrafo 1.4, e nel gioco al capitolo 16 del regolamento. In breve: quote per esagono intero; obiettivi negli edifici di più esagoni; valori del Fumo stimati; campi di riparazione delle armi da verificare; regole speciali di scenario solo in parte; salvataggio e gioco in rete non collegati; carte illustrate mancanti per Britannici, Italiani e Francesi.

## Prove

- `tests/RulesCheck` — controlli mirati sulle regole.
- `tests/SelfPlay` — partite IA contro IA su tutti gli scenari.
- `tests/Duello` — nuova IA contro la precedente.
- `tests/Diagnosi` — radiografia di una partita.
- `tests/UiTour`, `tests/Shot`, `tests/Soldati` — schermate per il controllo a vista.

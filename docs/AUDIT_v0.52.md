# Audit di Combat Commander: Europe digitale — v0.52

Confronto fra il gioco com'era alla v0.51 e il regolamento (20th Anniversary
Rulebook, cartella `Regolamento - Tabelle - Mappe`), più una revisione di
gestione delle carte, selezione di soldati e comandi, e intelligenza
artificiale. Per ogni voce: che cosa non andava, il paragrafo del regolamento,
che cosa è stato fatto.

## 1. Buchi nel regolamento

### 1.1 Eventi sbagliati o senza effetto (i più gravi)

Il file degli Eventi era rimasto quello della prima versione del gioco. Sedici
Eventi su trentacinque facevano una cosa diversa da quella scritta, o la
facevano senza lasciare la scelta al giocatore.

| Evento | Com'era | Regola | Ora |
|---|---|---|---|
| Macerie (E69) | cambiava il terreno in «macerie» | mette **Filo spinato** nell'esagono casuale | corretto |
| Infiltrazioni (E59) | sopprimeva tutti i nemici allo scoperto | tiro sulla Tabella di Supporto, l'unità compare presso l'esagono casuale | corretto |
| Interdizione (E60) | ogni giocatore scartava una carta | si sopprime **una** unità in un esagono con copertura inferiore a 1 | corretto |
| Fuoco di soppressione (E75) | sopprimeva **tutti** i nemici a tiro delle mitragliatrici | **puoi** sopprimerne **uno** | corretto |
| Supporto aereo (E43) | colpiva solo l'esagono esatto, in automatico | se è vuoto vale l'esagono occupato più vicino; è facoltativo | corretto |
| Zappatori (E70) | nessun effetto | puoi togliere Mine o Filo | fatto |
| Scontro senza perdite (E45) | nessun effetto | 1 PV per ogni unità nemica fra le perdite | fatto |
| Brezza (E48) | toglieva solo il Fumo | gli incendi si allargano sottovento | fatto |
| Commissario (E50) | usava i dadi della carta Evento | è un tiro vero, su un'unità scelta dal Sovietico | corretto |
| Temprati dalla guerra (E44) | prima unità dell'elenco, solo +1 Morale | unità a scelta; il Veterano ha +1 a FP, Gittata, Movimento e Morale | corretto |
| Eroe (E58) | compariva nel primo esagono | esagono a scelta; può far riprendere un'unità rotta; si attiva più volte per turno | corretto |
| Ucciso in azione, Medico, Prigionieri, Promozione sul campo, Trinceramento, Shock da combattimento | sceglieva il programma | sceglie il giocatore | corretto |
| Incendio (E46), Polvere (E53) | usavano l'esagono della carta Evento | si scopre un'altra carta per l'esagono casuale; le unità fuggono dove decide il proprietario | corretto |

### 1.2 Regole mancanti

| Regola | Paragrafo | Stato |
|---|---|---|
| Fumo con valore da 1 a 10, resta il più alto | T94, 8.1.4, 10.3.4 | fatto (prima valeva sempre 3) |
| Al Tempo chi lo fa avanzare toglie un Fumo **a scelta** | 6.1.2 passo 4 | fatto |
| Rinforzi piazzati dal proprietario sul proprio bordo | 6.1.2 passo 5 | fatto (prima li metteva il programma) |
| Chi esce sceglie la casella di rientro | 7.2.1 | fatto |
| Armi guaste riparate o eliminate a ogni esagono casuale | 11.4 | fatto |
| Passare l'arma per 1 PM | O21.1.1 | fatto |
| Tiro fumogeno di mortai e cannoni | O20.2.1 | fatto |
| Colpi fra gli alberi: +2 a mortai e artiglieria contro il Bosco | T99 | fatto |
| Lanciafiamme, Carica esplosiva, Molotov | 11.6 | fatto (copertura a zero, uso singolo, niente Fuoco di Opportunità) |
| Copertura di Muro (2) e Siepe (1) per chi è colpito attraverso | T87, T97, T78.3 | fatto |
| Canalone visibile solo da vicino o dall'alto | T86 | fatto |
| Sovraccarico: sceglie il proprietario, con una Divisione gratuita | 8.2 | fatto (prima sceglieva il programma) |
| Almeno un'unità attivata deve eseguire l'Ordine | O14.4 | fatto |

### 1.3 Regole applicate male

| Che cosa | Paragrafo | Correzione |
|---|---|---|
| Un comandante con Comando 0 non attivava nessuno | 3.3.1.1 | attiva chi è nel suo esagono |
| In mischia si sommava l'FP stampato | O16.4.1 | ora l'FP corrente: Comando, soppressione, Filo |
| I Veterani avevano solo +1 al Morale, perso girando la pedina | E44.1 | +1 a tutti e quattro i valori, sempre |
| Tabella delle armi incompleta (mancavano 10 armi: MG medie e pesanti americane, mortai medi tedesco, francese e italiano, cannone da montagna, cannone da fanteria sovietico, Molotov…) | prospetto «Unit and Weapon» | completata |
| Il tiro d'impatto dell'artiglieria non poteva essere ripetuto con l'Iniziativa | 9.1 | ora sì |
| Ostacolo del Ponte (1) assente | T80 | aggiunto |

### 1.4 Semplificazioni che restano (dichiarate anche nel gioco, capitolo 16 del regolamento)

- Quote per esagono intero: il ciglio dell'altura coincide col bordo dell'esagono.
- Obiettivi negli edifici di più esagoni (7.3.1.1): conta il solo esagono cerchiato.
- Composizione esatta dei segnalini Fumo non trovata nel materiale: i valori sono pescati con una distribuzione stimata.
- Direzione del vento della Brezza: uso il dado bianco della carta (il numero stampato nell'evento non è nei dati).
- Campi «Fix» ed «Elim» delle armi: il prospetto li dà come «x2», «x6»…; li ho letti come «i primi N numeri riparano, gli ultimi N eliminano». **Da verificare su una pedina vera.**
- Infiltrazioni: l'unità non può comparire in un esagono nemico.
- Tutte le Radio possono tirare fumogeni; Mine sempre a 6 FP.
- Un attacco con FP inferiore a 1 non viene proposto nemmeno se un'Azione potrebbe riportarlo sopra zero (O20.3.2).
- Col Fuoco Sostenuto e un doppio, se sparano più armi si guasta la prima, non una a scelta.
- Regole speciali di scenario: valgono quelle già codificate.
- Salvataggio della partita e gioco in rete: non collegati al motore nuovo.

## 2. Gestione delle carte

- **Le carte erano piccole** (112 px): ordine e azione si leggevano a fatica. Ora in mano si vede la metà alta della carta — le due fasce che si giocano — larga fino a 190 px; un pulsante riporta alle carte intere.
- **La carta non diceva che cosa fa**: sulle illustrazioni c'è solo il nome dell'Azione. Toccando una carta ora compare intera con accanto la spiegazione di Ordine, Azione ed Evento.
- **Doppioni**: le Azioni giocabili comparivano sia come carta sia come pulsante di testo. Ora si giocano solo dalla carta.
- **Nomi diversi fra testo e carte**: il programma diceva «Ritirata», «Mimetizzazione», «Sventagliata», «Trincerarsi», «Lotta senza quartiere», e soprattutto chiamava «Buona mira» l'azione che sulle carte è «Mira predeterminata», mentre «Buona mira» sulle carte è un'altra azione. Ora tutto ciò che va a schermo usa i nomi stampati sulle carte.

## 3. Selezione di soldati e comandi

- **Chi è in comando non si vedeva** finché non si sceglieva un comandante. Ora, già quando scegli la carta: area di Comando di ogni comandante libero, un filo dorato verso ogni uomo che può attivare, un gallone sulle unità in comando, «GIÀ ATTIVATA» su quelle usate.
- **Scelta del gruppo**: filo pieno e DENTRO per chi segue, filo tratteggiato e FUORI per chi resta.
- **Chi ha ricevuto l'Ordine e come muoverlo**: sotto ogni pedina attivata c'è lo stato — DEVE MUOVERE, MUOVE ORA, HA MOSSO (e gli equivalenti per Fuoco e Avanzare). Vale anche per le unità dell'avversario.
- **Sequenza**: una striscia in alto a destra mostra i passi dell'Ordine e quello in corso; nel turno nemico dice quale Ordine sta eseguendo.
- **Consiglio**: un pulsante segna la mossa suggerita.

## 4. Intelligenza artificiale

Debolezze della versione precedente: si muoveva in linea d'aria un esagono alla
volta, senza cercare una strada; non sapeva dove il nemico poteva sparare;
lasciava i comandanti da soli; in difesa stava «vicino» agli obiettivi invece
che sopra, e li perdeva tutti; usava l'Iniziativa a caso (30%); scartava
guardando solo l'Ordine della carta.

La nuova (`engine/Bot.gd`, la vecchia è in `tests/BotV1.gd` per confronto):
mappa del fuoco nemico esagono per esagono; percorsi di costo minimo che pesano
terreno ed esposizione; non finisce il movimento allo scoperto se può evitarlo e
usa le Granate fumogene; presidia ogni obiettivo standoci sopra; tiene i
comandanti con le squadre; sceglie gli Ordini con probabilità vere di recupero,
rotta e mischia (contando le Imboscate in mano); valuta ogni carta per Ordine e
Azione prima di scartare; spende l'Iniziativa quando probabilità per posta lo
giustifica; conosce il chit «tutti gli obiettivi».

**Misura**: `tests/Duello` fa giocare la nuova contro la vecchia su tutti i 24
scenari, due semi ciascuno, scambiando i lati (96 partite).

| Ruolo della nuova IA | Vinte | Perse |
|---|---|---|
| Difensore | 33 | 5 |
| Alla pari (scontro d'incontro) | 15 | 5 |
| Attaccante | 10 | 28 |
| **Totale** | **58** | **38** (60%) |

Letta dall'altra parte: quando è la **vecchia** IA ad attaccare contro la nuova
che difende, vince 5 volte su 38; la nuova, attaccando contro la vecchia, 10 su
38. Quindi la nuova è migliore in tutti e tre i ruoli, ma l'attacco resta il suo
punto debole.

Limiti della misura: è IA contro IA, non contro una persona; e il risultato
oscilla di qualche punto da una serie all'altra (tre serie durante lo sviluppo:
57%, 64%, 60%).

## 5. Che cosa non è stato provato

- Il gioco nel browser e su iPad vero: le prove sono fatte col programma nativo e con schermate a 1024×768, 1280×800 e 1366×1024.
- Il peso dei soldati animati su tablet: 12.000 triangoli a figura, fino a tre figure per squadra. Se la vista 3D risultasse lenta si può scendere a due.

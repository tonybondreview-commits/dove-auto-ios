# Comandi a distanza — protocollo PWA ⇄ radio

Tutto passa dal repository privato `autohome-dati`, con lo stesso token.

## comandi.json (scritto dalla PWA)
```json
{
  "v": 1,
  "coda": [
    { "id": "m4x9k2ab", "tipo": "foto", "parametri": { "camera": "interna" },
      "creato": 1765550000000, "scade": 1765636400000, "da": "iphone" }
  ]
}
```
La PWA aggiunge in fondo e tiene gli ultimi 30 comandi.

| tipo | parametri | cosa fa la radio | scade dopo |
|---|---|---|---|
| `posizione` | – | invia subito `posizione.json` | 24 h |
| `live` | `durata` (s, 600), `intervallo` (s, 5) | invii ogni `intervallo` s per `durata` s | 24 h |
| `stop_live` | – | torna agli intervalli normali | 30 min |
| `foto` | `camera`: `interna` \| `strada` | scatta con la telecamera USB e carica `foto/AAAAMMGG_HHMMSS_<camera>.jpg` | 24 h |
| `sirena` | `secondi` (15) | volume al massimo e suono d'allarme | 10 min |
| `messaggio` | `testo` | lo mostra a tutto schermo e lo legge col TTS | 10 min |
| `ping` | – | risponde subito | 10 min |
| `naviga` | `nome`, `indirizzo`, `lat`, `lon` | AutoHome avvia la navigazione verso la meta (al primo fix GPS) | 12 h |

Scadenze lunghe per foto e posizione: se l'auto è spenta, il comando parte alla prossima
accensione (anche quella del ladro). Sirena e messaggi brevi, per non suonare ore dopo.

## risposte.json (scritto dalla radio)
```json
{
  "v": 1,
  "risposte": [
    { "id": "m4x9k2ab", "stato": "eseguito", "at": 1765550012000,
      "risultato": { "file": "foto/20261212_031212_interna.jpg" } },
    { "id": "p1", "stato": "eseguito", "at": 1765550003000, "risultato": { "ms": 2300 } },
    { "id": "s1", "stato": "errore", "at": 1765550004000, "errore": "telecamera non trovata" }
  ]
}
```
- `stato`: `ricevuto` (appena letto) → `eseguito` oppure `errore`.
- `risultato.file`: percorso della foto nel repo (la PWA la mostra in miniatura e nella schermata allarme).
- `risultato.ms`: per `ping`, ritardo tra `creato` e la risposta.
- `risultato.messaggio`: testo libero mostrato sotto il comando.
- Tenere solo le ultime 30 risposte.

## Sincronizzazione veloce (radio, PWA e app iOS)
1. Ogni 3 s (2 s in diretta): `GET /repos/{owner}/{repo}/git/ref/heads/main` con `If-None-Match: <ETag>`.
   Risposta **304** = niente di nuovo, e non consuma il limite di 5000 richieste/ora.
2. Se il commit è cambiato: `GET /compare/<vecchio>...<nuovo>` per sapere quali file sono cambiati.
3. Leggere solo quei file con `?ref=<sha del commit>`: la versione è esatta, mai in cache.

Tempi tipici: posizione visibile sull'iPhone 3–5 s dopo l'invio, comandi eseguiti in 3–5 s.

## Intervalli della radio
| situazione | invio posizione |
|---|---|
| in movimento | ogni 10 s |
| diretta (`live`) | ogni 5 s per la durata richiesta |
| ferma, radio accesa | ogni 5 min + subito quando si ferma/riparte |

Ogni invio è un commit: GitHub tollera circa 500 scritture/ora, quindi sotto i 8–10 s non conviene scendere.

## Esecuzione sulla radio (già implementata in CommandProcessor.kt)
- Gli id gestiti sono salvati sulla radio: un comando non viene mai ripetuto, anche dopo un riavvio.
- Foto e sirena scrivono prima `ricevuto`, poi `eseguito`/`errore`.
- Foto: `foto/AAAAMMGG_HHMMSS_<camera>.jpg`; con l'antifurto attivo parte anche una notifica ntfy.

## Diario dei viaggi (scritto dalla radio)
La radio divide il GPS in viaggi: inizia sopra ~7 km/h, finisce con la chiave tolta o dopo 5 min da ferma.
Scarta i viaggi sotto 300 m o sotto 1 minuto. Se manca internet, i viaggi restano in coda sulla radio.

`viaggi.json` (ultimi 500):
```json
{ "v": 1, "viaggi": [
  { "id": 1765550000000, "inizio": 1765550000000, "fine": 1765551440000, "km": 18.4, "durata": 1440,
    "vmax": 92, "vmedia": 46, "da": [46.4983, 11.3548], "a": [46.51, 11.33], "file": "viaggi/1765550000000.json" }
] }
```
`viaggi/<id>.json`: `{ "v": 1, "id": …, "inizio": …, "punti": [[secondi dalla partenza, lat, lon, km/h], …] }`
(un punto ogni 30 m circa). I km sono la somma dei tratti GPS percorsi sopra ~3,6 km/h.

## Scheda alla chiave tolta e «Trova l'auto»

Quando si toglie la chiave la radio (AutoHome 3.51+) manda sul topic ntfy una scheda: via del parcheggio,
viaggio appena finito (km, durata, media), liquido e batteria se letti dall'OBD in quel momento, foto della retrocamera.
Toccandola si apre l'app su **Trova l'auto** (`doveauto://trova`): bussola verso l'auto, distanza in linea d'aria,
foto e nota del parcheggio salvate solo sul telefono (si cancellano quando l'auto si sposta di oltre 80 m).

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

## Cosa deve fare la radio
1. Ogni 10–15 s (anche in `live`) leggere `comandi.json`.
2. Eseguire i comandi con `id` non ancora gestito e `scade` > adesso, in ordine.
   Salvare in SharedPreferences gli id già gestiti (ultimi 50) per non ripeterli dopo un riavvio.
3. Scrivere `ricevuto` subito per i comandi lenti (foto), poi `eseguito`/`errore`.
4. Foto: PUT `foto/<nome>.jpg` con la Contents API (contenuto base64, JPEG ~150–300 KB).
5. In antifurto attivo, dopo una foto mandare anche la notifica ntfy con il link alla PWA.

Limite GitHub: 5000 richieste/ora per token. Leggere ogni 10 s ≈ 360/ora, più gli invii di posizione: ampiamente dentro.

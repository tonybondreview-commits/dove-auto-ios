# Dov'è l'auto — app iOS nativa (SwiftUI)

App nativa per iPhone (iOS 17+) che legge i dati della radio dal repository privato
`autohome-dati`: mappa Apple con l'auto e il percorso, antifurto, comandi a distanza,
schermata d'allarme a tutto schermo, foto dalla radio.

Un file .ipa si compila solo su macOS con Xcode: qui lo fa **GitHub Actions** su un Mac nel cloud,
quindi ti basta il PC Windows.

## 1. Compilare l'IPA su GitHub (una volta sola da configurare)
1. Crea su GitHub un repository **pubblico** `dove-auto-ios` (pubblico = minuti macOS gratuiti;
   dentro c'è solo codice, nessun token).
2. Carica tutto il contenuto di questa cartella, **compresa** la cartella nascosta `.github/`.
   Dal browser: *Add file → Upload files* e trascina tutto. Se `.github` non viene caricata,
   creala a mano: *Add file → Create new file* → nome `.github/workflows/build-ipa.yml` → incolla il file.
3. Vai in **Actions**: la build parte da sola a ogni modifica (≈ 4–6 minuti).
4. Finita la build, in **Releases** trovi `DoveAuto.ipa` da scaricare.

## 2. Installare l'IPA sull'iPhone dal PC Windows (Sideloadly)
1. Installa **iTunes** e **iCloud** nella versione dal sito Apple (non dal Microsoft Store),
   poi **Sideloadly** da sideloadly.io.
2. Collega l'iPhone con il cavo e sblocca, tocca *Autorizza questo computer*.
3. Trascina `DoveAuto.ipa` in Sideloadly, inserisci il tuo Apple ID e premi **Start**.
4. Sull'iPhone: **Impostazioni → Generali → VPN e gestione dispositivi** → autorizza il tuo Apple ID.
5. **Impostazioni → Privacy e sicurezza → Modalità sviluppatore** → attiva (l'iPhone si riavvia).
6. Apri l'app, inserisci utente, repository `autohome-dati` e token → **Prova connessione** → **Salva**.

**Durata della firma:** con un Apple ID gratuito l'app funziona **7 giorni**, poi va rifirmata
(Sideloadly può farlo in automatico via Wi‑Fi se lasci il PC acceso). Con l'**Apple Developer Program**
(99 €/anno) dura un anno e si può distribuire anche con TestFlight.

## Struttura
```
project.yml                     progetto Xcode (generato da XcodeGen)
.github/workflows/build-ipa.yml build automatica su macOS → IPA in Releases
DoveAuto/
  DoveAutoApp.swift   avvio
  AppModel.swift      stato, aggiornamento ogni 20 s (5 s in diretta), antifurto, comandi
  GitHubClient.swift  lettura/scrittura repository (Contents API)
  Models.swift        formati JSON (posizione, config, comandi, risposte)
  ContentView.swift   mappa Apple, percorso, barra in alto
  StatusPanel.swift   pannello in basso (stato, dati, azioni)
  CommandsView.swift  comandi a distanza + storico con foto
  AlarmView.swift     schermata allarme a tutto schermo
  SettingsView.swift  impostazioni (token nel portachiavi)
  Helpers.swift       formattazione, portachiavi, componenti grafici
```

## Note
- Stessi file e stesso protocollo della PWA (`COMANDI.md`): app e PWA possono convivere.
- Le notifiche ad app chiusa restano affidate a **ntfy**: le push native richiedono
  l'account sviluppatore a pagamento e un server.
- Se la build su GitHub fallisce, apri il passo rosso in *Actions*, copia le righe `error:` e mandamele.

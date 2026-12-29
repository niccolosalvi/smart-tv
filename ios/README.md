# Salotto · App iOS nativa (SwiftUI + Liquid Glass)

Client iOS nativo per il telecomando **Salotto** costruito con **SwiftUI** secondo le [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines) aggiornate (iOS 26+, Liquid Glass).

Funziona direttamente con il server Python già attivo sul Raspberry Pi (`server.py`, porta `8765`).

## Requisiti

- **Xcode 26** o successivo su macOS (iMac).
- **iOS 26.0** o successivo su iPhone o iPad (o Simulatore iOS 26+).
- iPhone e Raspberry Pi sulla stessa rete Wi-Fi locale.

## Come aprire e compilare sull’iMac

1. Aggiorna il repository sul branch `ios-app`:
   ```sh
   git fetch origin
   git checkout ios-app
   git pull
   ```
2. Apri il progetto in Xcode:
   ```sh
   open ios/SalottoRemote.xcodeproj
   ```
3. In Xcode seleziona il target **SalottoRemote → Signing & Capabilities**:
   - Scegli il tuo **Team** Apple (va bene anche un account Apple gratuito *Personal Team* per l’installazione diretta sul tuo iPhone via cavo o Wi-Fi).
   - Se necessario, personalizza il **Bundle Identifier** (es. `com.<tuonome>.salotto.remote`).
4. Seleziona il tuo iPhone (oppure un Simulatore iOS 26+) e premi **Run (`⌘R`)**.

## Prima configurazione

- **Con Raspberry Pi reale:** al primo avvio inserisci l’indirizzo IPv4 del Raspberry sulla LAN (es. `192.168.1.50`) e porta `8765`, poi tocca **Verifica e connetti**. Consenti l’accesso alla **Rete locale** quando iOS lo richiede.
- **Prova senza TV sul Simulatore:** avvia la demo del repository nel Terminale dell’iMac:
  ```sh
  python3 -m tools.demo
  ```
  Nell’app su Simulatore scegli il preset **Demo locale su Simulatore** (`127.0.0.1:8766`).

## Comandi vocali Siri

Sull’iPhone l’app si chiama **TV**, così le frasi restano brevi. `Info.plist` registra anche **Salotto** e **Tele** come nomi alternativi, da usare se Siri confonde «TV» con l’app Apple TV.

| Frase | Effetto |
|---|---|
| «Accendi TV» / «Spegni TV» | Accensione e standby |
| «Netflix in TV» (anche YouTube, Prime Video, PC) | Accende la TV se serve e apre l’app o la sorgente |
| «Canale 8 in TV» / «Rai 1 in TV» | Accende la TV se serve e sintonizza uno dei 45 canali |
| «Volume TV 20» | Porta il volume a un livello da 0 a 50 |
| «Muta TV» | Attiva o disattiva il muto |
| «Cosa c’è su Rai 1 in TV» | Legge il programma in onda e il successivo, anche a TV spenta |

- «Volume TV [livello]» richiede il comando `volume_level` di `server.py` e il servizio RenderingControl della TV (porta 9197).
- iOS ammette al massimo 10 App Shortcut per app, tutti già usati. I valori nelle frasi devono essere casi di un `AppEnum`: aggiungendo un canale a `ChannelCatalog`, aggiungilo anche a `TVPresetChannel`, sia per nome sia per numero.
- Siri viene addestrata solo sui titoli dei casi, non sui `synonyms`. Dopo aver modificato frasi o valori, in Xcode esegui prima *Product → Clean Build Folder*: una compilazione incrementale può lasciare le frasi vecchie.

## Architettura e scelte HIG (Liquid Glass)

- **Separazione tra livello controlli e livello contenuto:**
  - La barra di navigazione, la **Tab Bar flottante** (4 tab: *Telecomando*, *Canali*, *Palinsesto*, *Sistema*), la **barra accessoria inferiore** (`tabViewBottomAccessory` con stato TV e Volume rapido sempre accessibili), il D-Pad, la barra sorgenti e i controlli multimediali utilizzano **Liquid Glass** (`GlassEffectContainer`, `.glassEffect`, `.buttonStyle(.glass)` / `.glassProminent`).
  - Schede canali, elenco dei 45 canali, palinsesto, diagnostica e terminale utilizzano superfici semantiche di sistema (`systemGroupedBackground`, `secondarySystemGroupedBackground`) per garantire leggibilità in modalità Chiara, Scura, Contrasto elevato e Riduci trasparenza.
- **Compatibilità API trasparente:**
  - Risolve automaticamente eventuali hostname `.local` in IPv4 per rispettare il controllo `Host` di `server.py`.
  - Negozia automaticamente la chiave di sessione `X-Remote-Key` da `/api/share` (con fallback a `/`) e la rinnova automaticamente se il Raspberry si riavvia.
  - Mantiene invariate tutte le garanzie di sicurezza del progetto: un solo comando in volo alla volta, nessun reinvio automatico in caso di errore/timeout, nessuna registrazione di query o link YouTube nei log.

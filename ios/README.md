# Salotto · App iOS nativa (SwiftUI + Liquid Glass)

Client iOS nativo per il telecomando **Salotto** costruito con **SwiftUI** secondo le [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines) aggiornate (iOS 26+, Liquid Glass).

Funziona direttamente con il server Python già attivo sul Raspberry Pi (`server.py`, porta `8765`), senza alcuna modifica lato server.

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

## Architettura e scelte HIG (Liquid Glass)

- **Separazione tra livello controlli e livello contenuto:**
  - La barra di navigazione, la **Tab Bar flottante** (4 tab: *Telecomando*, *Canali*, *Palinsesto*, *Sistema*), la **barra accessoria inferiore** (`tabViewBottomAccessory` con stato TV e Volume rapido sempre accessibili), il D-Pad, la barra sorgenti e i controlli multimediali utilizzano **Liquid Glass** (`GlassEffectContainer`, `.glassEffect`, `.buttonStyle(.glass)` / `.glassProminent`).
  - Schede canali, elenco dei 45 canali, palinsesto, diagnostica e terminale utilizzano superfici semantiche di sistema (`systemGroupedBackground`, `secondarySystemGroupedBackground`) per garantire leggibilità in modalità Chiara, Scura, Contrasto elevato e Riduci trasparenza.
- **Compatibilità API trasparente:**
  - Risolve automaticamente eventuali hostname `.local` in IPv4 per rispettare il controllo `Host` di `server.py`.
  - Negozia automaticamente la chiave di sessione `X-Remote-Key` da `/api/share` (con fallback a `/`) e la rinnova automaticamente se il Raspberry si riavvia.
  - Mantiene invariate tutte le garanzie di sicurezza del progetto: un solo comando in volo alla volta, nessun reinvio automatico in caso di errore/timeout, nessuna registrazione di query o link YouTube nei log.

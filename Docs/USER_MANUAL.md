# FIRSTofFIFTH — Benutzerhandbuch

**Polyrhythmic Step Sequencer für macOS**

---

## 1. Einführung

### Was ist FIRSTofFIFTH?

FIRSTofFIFTH verbindet einen MIDI-Step-Sequencer mit einem Arrangement, einem Mixer und Audiospuren. Du kannst externe MIDI-Geräte, Software in einer DAW oder Audio-Unit-Instrumente direkt im Rack spielen.

### Wofür ist es gedacht?

- Melodische und rhythmische Patterns erstellen
- Polyrhythmische Sequenzen bauen (unterschiedliche Spurlängen und Unterteilungen)
- Live-Performance mit Pattern-Wechsel
- Experimentelles Arbeiten mit Zufall, Wahrscheinlichkeiten und Ratchets

### Was macht es besonders?

- **Polyrhythmus:** Jede Spur kann eine eigene Step-Länge haben. Eine Spur spielt Triolen, eine andere punktierte Sechzehntel — gleichzeitig, synchron.
- **Akkorde pro Step:** Jeder Step kann mehrere Noten gleichzeitig spielen.
- **Wahrscheinlichkeit & Ratchets:** Steps können zufällig aussetzen oder mehrfach pro Schritt triggern.
- **16 Patterns (A–P)** mit einstellbarem Wechselzeitpunkt
- **Arrangement** mit Pattern-Clips, linearem MIDI und Audio

---

## 2. Schnellstart

**Ziel:** In zwei Minuten etwas hören.

### Schritt 1: MIDI-Ausgang einrichten

1. Klicke oben rechts auf das **Regler-Symbol** (⚙ Settings).
2. Wähle unter **MIDI Output** dein Gerät oder deine DAW.
3. Schließe das Fenster.

> Für diesen Einstieg brauchst du einen MIDI-Empfänger. Alternativ kannst du im Rack ein Instrument laden und es im Spurkopf als Ausgang wählen.

### Schritt 2: Steps setzen

- Du siehst eine Spur mit 16 leeren Steps (graue Kästchen).
- **Klicke auf ein paar Steps**, um sie zu aktivieren. Aktivierte Steps leuchten farbig und zeigen eine Tonhöhe (z.B. „C4").

### Schritt 3: Abspielen

- Drücke die **Leertaste** oder klicke den **Play-Button** (▶) oben links.
- Ein leuchtender Punkt wandert durch die Steps. Aktive Steps senden MIDI-Noten.

### Schritt 4: Anpassen

- **Tonhöhe ändern:** Halte ⌥ (Option) und klicke auf einen Step. Es öffnet sich der Step-Editor mit einer Klaviatur.
- **Tempo ändern:** Drehe am **BPM-Regler** in der Transportleiste.
- **Stoppen:** Leertaste oder Stop-Button (■).

Das war's. Ab hier kannst du experimentieren.

---

## 3. Grundkonzept

### Tracks (Spuren)

Eine Step-Spur hat ihre eigene Sequenz, Richtung und Geschwindigkeit. Im Spurkopf wählst du den Ausgang. Lineare MIDI- und Audiospuren laufen entlang der Zeitachse über Pattern-Grenzen hinweg.

- **Track 1** könnte eine Basslinie auf Kanal 1 spielen.
- **Track 2** könnte ein Drum-Pattern auf Kanal 10 spielen.
- **Track 3** könnte eine Melodie in Triolen auf Kanal 3 spielen.

### Steps (Schritte)

Jeder Step ist ein Slot in der Sequenz. Ein Step kann:

- **Aktiv** sein (spielt eine oder mehrere Noten)
- **Inaktiv** sein (Pause)
- Eigene Tonhöhe, Velocity, Gate-Länge, Wahrscheinlichkeit und CC-Werte haben

### Sequenz

Die Sequenz läuft automatisch durch alle Steps einer Spur. Ist der letzte Step erreicht, beginnt sie von vorne (oder rückwärts, oder zufällig — je nach Einstellung).

### Richtung

Jede Spur hat eine eigene Abspielrichtung:

| Symbol | Richtung | Verhalten |
|--------|----------|-----------|
| ▶ | Forward | Vorwärts: 1 → 2 → 3 → ... → 16 → 1 |
| ◀ | Reverse | Rückwärts: 16 → 15 → ... → 1 → 16 |
| ↔ | Ping-Pong | Hin und her: 1 → 16 → 1 → 16 |
| ~ | Random | Zufällige Reihenfolge |

### Patterns

Die Transportleiste bietet 16 Patterns **A bis P** in zwei Reihen. Ein Pattern enthält die Daten seiner Spuren. Ein Clip legt fest, wo das Pattern im Arrangement spielt.

- Im Stillstand wählst du das Pattern direkt.
- Im laufenden Pattern-Betrieb wählst du im Wechselmenü **Am nächsten Taktstrich** oder **Am Ende von Spur 1**. Ohne Spuren gilt der Taktstrich. Ein Klick auf das spielende Pattern hebt eine Vormerkung auf.
- Während das Arrangement läuft, öffnet die Pattern-Taste das Pattern zum Bearbeiten. Die Clips bestimmen weiter, was du hörst.

### Arrangement

Klicke in den Pattern-Editor oder ins Arrangement, um den Bereich für den nächsten Start zu wählen. Während der Wiedergabe wird ein Fokuswechsel erst beim Stopp wirksam.

Klicke mit der rechten Maustaste auf eine freie Stelle der Zeile **Patterns**. **Neues Pattern hier** setzt das erste freie Pattern für einen Takt ein und öffnet es. Über **Pattern hier einsetzen** verwendest du ein vorhandenes Pattern. **Pattern im Editor zeigen** öffnet es ohne neuen Clip.

Ein Doppelklick auf einen Clip öffnet sein Pattern. Im Lineal setzt du den Cycle-Bereich für Wiederholungen. Position und Start findest du in der Positionsanzeige.


---

## 4. Arbeiten mit Steps

### Steps aktivieren und deaktivieren

- **Klick** auf einen Step schaltet ihn an/aus.
- Aktive Steps zeigen den Notennamen (z.B. „C4", „Ebm", „Kick") und einen Velocity-Balken am unteren Rand.

### Tonhöhe ändern

1. **⌥ + Klick** (Option + Klick) auf einen Step öffnet den **Step-Editor**.
2. Im Editor siehst du eine Klaviatur (oder eine Drum-Auswahl bei Kanal 10).
3. Klicke auf eine Taste, um die Tonhöhe zu setzen. Du hörst eine Vorschau.
4. Für **Akkorde:** Klicke mehrere Tasten. Der Step spielt dann alle gewählten Noten gleichzeitig.
5. Schließe den Editor mit **Enter** oder klicke außerhalb.

**Schnelle Tonhöhen-Änderung per Drag:**
- Ziehe einen Step **vertikal** (nach oben/unten), um die Tonhöhe in Halbtönen zu verschieben. Du hörst eine Vorschau bei jeder Änderung.

### Rechtsklick-Menü

Jeder Step hat ein Kontextmenü (Rechtsklick):

- **Edit Step** — Öffnet den Step-Editor
- **Clear Step** — Setzt den Step zurück
- **Max Velocity** — Setzt Velocity auf 127
- **Gate Full** — Setzt die Notenlänge auf 95%
- **Gate Short** — Setzt die Notenlänge auf 15% (Staccato)

### Mehrere Steps auswählen

- **⇧ + Klick** (Shift + Klick) auf Steps, um sie zur Auswahl hinzuzufügen oder zu entfernen.
- **Rubber-Band-Auswahl:** Ziehe mit der Maus über den leeren Bereich zwischen den Steps, um mehrere auf einmal auszuwählen.

Wenn Steps ausgewählt sind, erscheint eine **Aktionsleiste**:

| Button | Aktion |
|--------|--------|
| **EDIT** | Öffnet den Bulk-Editor für alle ausgewählten Steps |
| **COPY** (⌘C) | Kopiert die ausgewählten Steps |
| **PASTE** (⌘V) | Fügt kopierte Steps ein |
| **CLR** | Löscht alle ausgewählten Steps |
| **✕** (Esc) | Hebt die Auswahl auf |

### Bulk-Editor (mehrere Steps gleichzeitig)

Nach Klick auf **EDIT** in der Aktionsleiste:

- **Note setzen:** Wähle eine Note auf der Klaviatur — wird auf alle ausgewählten Steps angewendet.
- **Velocity, Gate, Probability:** Drehe die Regler — werden auf alle angewendet.
- **Transponieren:** Drehe den TRNS-Regler (−24 bis +24 Halbtöne). RESET stellt die Originaltöne wieder her.
- **ALL ON / ALL OFF:** Aktiviert oder deaktiviert alle ausgewählten Steps.

### Steps verschieben

- Ziehe einen Step **horizontal** auf eine andere Position. Die beiden Steps tauschen den Platz.
- Halte **⌥ (Option)** während des Ziehens, um den Step zu **kopieren** statt zu tauschen.

---

## 5. Step-Parameter im Detail

### Velocity (VEL)

Wie laut/stark die Note gespielt wird. Bereich: 1–127.

Der Velocity-Balken am unteren Rand jedes Steps zeigt den Wert visuell an.

### Gate

Wie lange die Note gehalten wird, relativ zur Step-Länge.

- **Short (15%):** Sehr kurz, staccato
- **Full (95%):** Fast die gesamte Step-Dauer
- Dazwischen gibt es 12 musikalische Abstufungen (1/64, 1/32, 1/16, 1/8, 1/4, 1/2, 3/4, 1, 1.5, 2, 3, 4 Steps)

### Probability (PROB%)

Wahrscheinlichkeit, dass der Step bei jedem Durchlauf tatsächlich spielt.

- **100%:** Spielt immer
- **50%:** Spielt durchschnittlich jedes zweite Mal
- **0%:** Spielt nie

Im Step wird die Wahrscheinlichkeit als kleine Prozentzahl angezeigt (nur wenn unter 100%).

### Ratchet

Wie oft die Note innerhalb eines Steps wiederholt wird.

- **×1:** Normal (eine Note pro Step)
- **×2:** Doppelt so schnell (wie ein Drum-Roll)
- **×4:** Vierfach schnell

Im Step wird der Ratchet-Wert als kleine Zahl angezeigt (z.B. „2×").

### CC1 und CC2

Jeder Step kann zwei MIDI-CC-Werte senden (z.B. Modulation, Filter-Cutoff, Lautstärke). Bereich: 0–127.

Die CC-Nummern und Labels werden pro Spur in den **Settings** konfiguriert.

---

## 6. Timing & Rhythmus

### Step-Länge (Ratio)

Die Standard-Step-Länge ist eine Sechzehntelnote (1:1). Du kannst die Step-Länge pro Spur ändern, um andere Rhythmen zu erzeugen.

**So änderst du die Step-Länge:**

Am rechten Rand jeder Spur gibt es einen **Stretch-Handle** (vertikaler Bereich). Die linke Hälfte steuert die Step-Länge:

- **Ziehen** ändert die Ratio
- **Klick** öffnet ein Auswahlmenü

Alternativ: Ziehe den **oberen Punkt** am Ende der Step-Reihe horizontal.

**Verfügbare Ratios:**

| Ratio | Bedeutung | Geschwindigkeit |
|-------|-----------|-----------------|
| 1:2 | 32tel | 2× schneller |
| 2:3 | 16tel-Triole | 1.5× schneller |
| 3:4 | Quartole | 1.33× schneller |
| **1:1** | **16tel (Standard)** | **Normal** |
| 5:4 | Quintole | 1.25× langsamer |
| 4:3 | 8tel-Triole | 1.33× langsamer |
| 3:2 | Punktierte 16tel | 1.5× langsamer |
| 2:1 | 8tel | 2× langsamer |

Und weitere Zwischenwerte (Septolen, Nonolen).

### Polyrhythmus in der Praxis

**Das Besondere:** Jede Spur kann eine andere Step-Länge haben. Alle Spuren bleiben synchron — sie starten und laufen gleichzeitig, aber ihre Steps haben unterschiedliche Dauern.

**Beispiel:**
- Track 1: 16 Steps bei 1:1 (16tel) = 1 Takt
- Track 2: 12 Steps bei 4:3 (8tel-Triolen) = 1 Takt
- Track 3: 8 Steps bei 2:1 (8tel) = 1 Takt

Alle drei Spuren brauchen genau gleich lang für einen Durchlauf, aber erzeugen komplett unterschiedliche Rhythmen.

### Step-Anzahl

Die Anzahl der Steps pro Spur (1–64) änderst du:

- Am **Stretch-Handle** (rechte Hälfte, ziehen)
- Oder am **unteren Punkt** am Ende der Step-Reihe (horizontal ziehen)

### Swing

Der **SWING-Regler** in der Transportleiste verschiebt jede zweite Sechzehntelnote leicht nach hinten. Doppelklick setzt ihn auf 0 %.

- **0%:** Gerade, mechanisch
- **50%:** Leicht groovend
- **100%:** Maximaler Swing (nahe Triolen-Feel)

Swing wirkt global auf alle Spuren.

### Feel (Timing-Offset)

Jede Spur kann einen eigenen Timing-Offset haben (−50 bis +50 Millisekunden):

- **Negative Werte (Pushed):** Die Spur spielt leicht vor dem Beat — wirkt drängend, aggressiv.
- **Positive Werte (Laid Back):** Die Spur spielt leicht hinter dem Beat — wirkt entspannt, groovend.

Stelle den Feel ein über den **FEEL-Button** im Track-Header.

---

## 7. CC-Steuerung

### CC-Reihen anzeigen

Am rechten Rand jeder Spur gibt es einen kleinen **Pfeil** (▼/▲). Klicke darauf, um die CC-Reihen ein- oder auszuklappen.

Jede Spur hat zwei CC-Reihen (CC1 und CC2). Jeder Step hat einen eigenen Regler für den CC-Wert.

### CC-Kurven zeichnen

1. Klappe die CC-Reihen auf (▼-Pfeil).
2. Klicke auf das **Stift-Symbol** (✏️) neben dem CC-Label, um den **Draw-Modus** zu aktivieren.
3. Ziehe mit der Maus über die CC-Regler, um eine Kurve zu zeichnen.
4. Klicke erneut auf den Stift, um den Draw-Modus zu beenden.

### CC-Funktionen

In jeder CC-Reihe gibt es diese Buttons:

| Button | Funktion |
|--------|----------|
| **RND** | Zufällige CC-Werte für alle Steps |
| **NEU** | Alle CC-Werte auf 64 (Mitte) zurücksetzen |
| **📈** | Kurven-Anzeige ein/ausblenden |
| **✏️** | Draw-Modus ein/aus |
| **🔇** | CC-Reihe stumm schalten (sendet keine CC-Daten) |

### CC-Nummern konfigurieren

Öffne die **Settings** (Regler-Symbol oben rechts). Unter **CC Assignments** kannst du für jede Spur die CC-Nummern und Labels festlegen.

---

## 8. Skalen

Jede Spur kann auf eine musikalische Skala eingeschränkt werden. Wenn eine Skala aktiv ist, werden Noten automatisch auf den nächsten Skalenton quantisiert.

**Skala einstellen:**
1. Klicke auf **SCL** im Track-Header.
2. Wähle einen **Grundton** (C, C#, D, ... B).
3. Wähle eine **Skala** (Major, Minor, Dorian, etc.).

**Verfügbare Skalen:**

| Kürzel | Name | Charakter |
|--------|------|-----------|
| — | Chromatisch | Keine Einschränkung (Standard) |
| MAJ | Major (Dur) | Hell, fröhlich |
| MIN | Minor (Moll) | Dunkel, melancholisch |
| DOR | Dorian | Jazzig, warm |
| PHR | Phrygian | Spanisch, mystisch |
| LYD | Lydian | Schwebend, verträumt |
| MIX | Mixolydian | Bluesy, rockig |
| HRM | Harmonisch Moll | Dramatisch, orientalisch |
| PM+ | Pentatonik Major | Einfach, offen |
| PM- | Pentatonik Minor | Blues, Rock |
| BLU | Blues | Bluesy mit Blue Note |
| WHL | Ganzton | Impressionistisch, schwebend |

Wenn eine Skala aktiv ist, zeigt die Klaviatur im Step-Editor die skalen-fremden Töne abgedimmt an.

---

## 9. Drum-Modus

Klicke mit der rechten Maustaste auf den Kopf einer Step-Spur und aktiviere **Drum-Spur**. Den MIDI-Kanal wählst du unabhängig davon.

- Step-Labels zeigen Drum-Namen statt Notennamen (z.B. „Kick", „Snare", „HH Cls")
- Der Step-Editor zeigt ein **Drum-Auswahlgitter** statt einer Klaviatur
- Die Drums folgen dem **General MIDI Drum Map**

**Drum-Gruppen:**

| Gruppe | Sounds |
|--------|--------|
| **Kick / Snare** | Kick 2, Kick, Stick, Snare, Clap, Snare 2 |
| **Hi-Hat** | HH Closed, HH Pedal, HH Open |
| **Toms** | Tom Floor Low/High, Tom Low, Tom Low-Mid, Tom Hi-Mid, Tom High |
| **Cymbals** | Crash, Crash 2, Ride, Ride 2, China, Splash, Cowbell |

---

## 10. MIDI

### MIDI-Ausgang wählen

1. Öffne **Settings** (Regler-Symbol oben rechts).
2. Unter **MIDI Output** wähle dein Gerät oder deinen virtuellen MIDI-Port.
3. FIRSTofFIFTH erstellt zusätzlich automatisch einen virtuellen MIDI-Port namens „FIRSTofFIFTH", den du in jeder DAW als Eingang wählen kannst.

### Verbindung zu einer DAW

**Ohne externes Interface:**
1. In FIRSTofFIFTH: MIDI Output auf „None" lassen (der virtuelle Port ist immer aktiv).
2. In deiner DAW: Wähle „FIRSTofFIFTH" als MIDI-Eingang auf dem gewünschten Track.

**Mit externem Gerät:**
1. In FIRSTofFIFTH: Wähle dein USB-/DIN-MIDI-Interface als Output.
2. Verbinde das Interface mit deinem Synthesizer.

### MIDI-Kanäle

Der Ausgang einer Spur wird mit der Ausgangstaste im Spurkopf gewählt: **Externes MIDI ▸ Kanal 01–16** oder ein Instrumentenkanal. Bei externem MIDI sendet die Spur auf dem gewählten Kanal; stelle sicher, dass dein Empfänger auf dem gleichen Kanal empfängt. Gehostete Instrumente spielen immer auf Kanal 1, der MIDI-Kanal der Spur spielt dort keine Rolle (ab 1.18.33).

Kanal 10 ist konventionell für Drums reserviert (General MIDI).

### Externer Clock-Modus

Wenn du FIRSTofFIFTH als **Slave** einer DAW oder eines Drum Machines nutzen möchtest:

1. Stelle den **Clock-Modus** auf **EXT** (in der Transportleiste).
2. Wähle in den **Settings** unter **MIDI Input** das Gerät, das die Clock sendet.
3. Starte die Clock auf dem externen Gerät — FIRSTofFIFTH folgt automatisch.

Das BPM-Display zeigt das erkannte Tempo des externen Masters.

### Gerätewechsel während des Spielens

Wenn du während des Spielens ein MIDI-Gerät abziehst:
- Die App zeigt eine Fehlermeldung.
- Der Ausgang wird auf „None" zurückgesetzt.
- Du musst das Gerät manuell neu auswählen.

Die gespeicherten Steps bleiben erhalten. Während der Unterbrechung erreichen die Noten das getrennte Gerät nicht.

---

## 11. MIDI Learn & CC Remote

### MIDI Learn

Mit MIDI Learn kannst du Steps oder Parameter direkt von deinem MIDI-Controller aus zuweisen:

1. Klicke auf **LEARN** in der Transportleiste (wird gelb).
2. Klicke auf den Step oder Parameter, den du zuweisen willst.
3. Drehe den Regler oder drücke die Taste auf deinem Controller.
4. Die Zuordnung wird gespeichert.
5. Klicke erneut auf **LEARN**, um den Modus zu beenden.

### CC Remote Control

In den **Settings** kannst du CC-Nummern für Fernsteuerung zuweisen:

- **Pattern Switch CC:** Ein eingehender CC wechselt das Pattern in Achterschritten (0–7 = A, 8–15 = B … 120–127 = P).
- **Mute Track CC:** Pro Spur eine CC-Nummer, um Mute per Controller zu schalten.

Setze den Wert auf **−1**, um die Fernsteuerung zu deaktivieren.

### Controller zuweisen (ab 1.20.453)

Ein Pedal oder Regler deines Keyboards steuert live einen Parameter eines Plug-ins, auch eines Effekts (Effekte
bekommen selbst kein MIDI). Beispiel: Sustainpedal löst den Kick eines Federhalls aus und schaltet den Rotor eines
Leslie-Effekts um.

1. Das Fenster des Plug-ins öffnen.
2. **Fenster ▸ Controller-Zuweisungen …** (⌥⌘K) und **Lernen** klicken – oder im Kanalzug per Rechtsklick
   **Regler zuweisen (Lernen)**.
3. Den gewünschten Regler im Plug-in bewegen.
4. Das Pedal treten oder den Regler am Keyboard bewegen. Die Zuweisung steht; Esc bricht ab.

Ein Regler darf mehrere Ziele haben: einfach noch einmal lernen. In der Liste lässt sich je Zuweisung einstellen:

- **Verhalten:** *Taster* (Pedal unten = Maximum, oben = Minimum; ein Tritt, ein Kick), *Umschalter* (jeder Tritt
  wechselt zwischen A und B, z. B. Slow ↔ Fast), *Halten* (A, solange das Pedal unten ist, sonst B), *Stetig*
  (0 … 127 auf A … B, für Fußschweller). Bei Auswahl-Parametern stehen A und B als Namen zur Wahl.
- **Regler:** CC-Nummer, MIDI-Kanal und Eingang (oder alle).
- **Auch ans Instrument:** aus (Standard) heißt „nur steuern“ – ein zugewiesenes Sustainpedal hält dann keine Noten
  am gespielten Instrument.

### Automation von Plug-in-Reglern

1. Lade im Mixer ein Instrument und bei Bedarf Insert-Effekte. Blende im Arrangement die Automation der Spur ein.
2. Klicke neben **Automation** auf **+**. Wähle **Instrument** oder **Effekt** und dann den Regler.
   Mit **Parameter suchen** kannst du die Liste filtern. Der erste Punkt übernimmt die aktuelle Einstellung.
3. Setze weitere Punkte durch Klicken und verschiebe sie durch Ziehen. Über das Kontextmenü eines Punkts
   wählst du bei kontinuierlichen Reglern **Linear** oder **Halten**. **Read** spielt die Kurve im Arrangement.
   **Aus** gibt den Regler zurück. Das Kontextmenü am Kurvenkopf entfernt die Kurve. Eine Änderung ist jeweils
   ein Schritt für Rückgängig.

**Vor dem Ändern des Plug-in-Klangs alle Read-Kurven dieses Plug-ins ausschalten.** Solange Read Regler
belegt, speichert das Projekt den gesamten Klang von vor der Übernahme. Änderungen im Plug-in-Fenster
während Read können beim erneuten Öffnen fehlen. Gib der Audioausgabe nach dem Ausschalten Zeit für
die Rückgabe. Beim Austausch des Instruments übernimmt dieselbe Komponente die Kurve mit ihrem neuen Klang.

Für die erste Auswahl sind Gain, Stimmung und Panorama im Apple Sampler sowie die Regler von
AULowpass und AUDelay und die Band-Bypässe des AUNBandEQ vorgesehen. Andere Plug-ins und fehlende
Effekte bleiben mit ihren gespeicherten Kurven sichtbar. **Pulsstufen** bedeutet 24 mögliche Änderungen
je Viertelnote. Schalter springen direkt. Ältere Punkte zwischen Pulsen musst du auf ganze Pulse ziehen.
Pro Kanal gibt es bis zu 32 Kurven, davon höchstens acht aktive Regler je Plug-in.

Eine CC-Spur auf demselben Regler hat Vorrang, auch stumm oder in einem unbenutzten Pattern.
Prüfe auch die Controller-Zuweisungen. Vor dem Einfrieren die betroffenen Kurven ausschalten.
Bei **Nur Instrument** dürfen die Effekte weiter automatisiert werden. Ein bereits eingefrorenes
Instrument bleibt eingefroren. Öffnest und speicherst du das Projekt in einer älteren Version,
gehen die separat gespeicherten Plug-in-Kurven verloren.

### Werkzeuge (ab 1.20.466)

Wähle eine einzelne Audioregion und öffne **Region → Werkzeuge**. Dieselben Programme findest du per
Rechtsklick auf die Region. **Werkzeuge einrichten …** zeigt erkannte Programme und fehlende Beispiele.
Kopiere den Ordner eines vertrauenswürdigen Werkzeugs nach **Tools**. Prüfe die Installationsskripte, bevor
du den kopierten Befehl im Terminal ausführst. Mit **Erneut suchen** prüfst du die Erkennung. Die App lädt
nichts herunter. Ein erkanntes Programm kann noch zusätzliche Pakete oder Modelle benötigen.

Ein Fenster zeigt den Fortschritt, **Abbrechen** beendet es. Das Ergebnis kommt als ein Schritt ins Projekt (Stems als
neue Spuren, Tempo, Marker) und lässt sich mit Rückgängig zurücknehmen. **Werkzeugordner öffnen** im selben Menü zeigt,
wo Werkzeuge hingehören. Wie man selbst eines baut, steht in `Docs/WERKZEUGE.md`.

Vor jeder Übernahme zeigt FoF, was entsteht; **Verwerfen** lässt das Projekt unverändert. Erkennt ein Werkzeug das
Tempo, enthält die Vorschau zusätzlich: **½×**/**2×** korrigiert ein halbes oder
doppeltes Tempo, **◀︎ Schlag**/**Schlag ▶︎** verschiebt den erkannten Taktanfang, und auf Wunsch rückt FoF die Region so,
dass ihr erster Taktanfang auf einem Takt liegt. Für Schlagzeug aus einem Song gehst du so vor.

1. Bestimme zuerst Tempo und erste Eins. Spätere Tempoänderungen verschieben die MIDI-Noten gegenüber dem Audio.
2. Trenne den Song mit Demucs und wähle auf der Schlagzeugregion **Schlagzeug zu MIDI**.
3. Prüfe den Ausgang in der Vorschau. Auf Kanal 10 schlägt FoF nach Möglichkeit einen Drum-Kanal oder ein
   installiertes Drum-Instrument vor. Prüfe das tatsächlich geladene Kit und seine Notenbelegung.
   Alternativ wähle einen Mixerkanal, **Neues Instrument** nach Hersteller oder **Externes MIDI**.
4. Übernimm das Ergebnis und schalte die Audioquelle zum Vergleich stumm. Pro Datei und MIDI-Kanal
   entsteht eine eigene Spur. Rückgängig nimmt die Übernahme zusammen zurück.

### MIDI-Spur mit Instrument

Bei **+ → Lineare MIDI-Spur** und im Pattern-Editor bei **+ → Step-Spur** wählst du den Ausgang sofort.
**Neues Instrument** legt Spur und Mixerkanal zusammen an. Die Ausgangstaste im linearen Spurkopf zeigt
das Ziel. Klicke darauf, um den Instrumentenkanal zu wechseln oder einen externen MIDI-Kanal zu wählen.

### Loops im Arrangement

Wähle einen Clip in der Loop-Zeile und klicke auf den Lautsprecher oder öffne das Kontextmenü direkt
auf dem Clip. Der Befehl nennt das Pattern und die Anzahl seiner Clips. Alle Verwendungen dieses Patterns
werden gemeinsam stumm und erscheinen schraffiert. Andere Patterns behalten ihren Zustand.
Bei kurzen Clips erreichst du die Funktion per Rechtsklick. Ein Doppelklick öffnet das Pattern.

Ziehst du eine Datei auf einen belegten Loop, nennt die Rückfrage alle betroffenen Patterns.
**Neue Spur** behält die bisherige Aufnahme und fügt die Datei separat ein. **Aufnahme ersetzen**
tauscht das gemeinsame Material aus. Löschen im Spurkopf entfernt die Zeile in allen Patterns.

### Punch und Takes (ab 1.20.464)

**Punch** (Taste neben der Aufnahmetaste): Aufnahme auf scharfen linearen Spuren (Audio und MIDI) nur zwischen den
Cycle-Marken – davor und danach wird nur abgespielt. Ist die Schleife aus, gelten die Marken für einen Durchlauf.

**Takes:** Nimmt man mit eingeschaltetem Cycle mehrmals durch, wird jeder Durchlauf ein Take. Die Region zeigt den
letzten; der Zähler „Take 3/5“ oder Rechtsklick ▸ **Take wählen** schaltet um, **Andere Takes löschen** räumt auf.
Teilen und Verbinden geht erst, wenn nur noch ein Take übrig ist.

### Bounce (ab 1.20.462)

Ablage ▸ **Bounce …** (⌘B) spielt das Arrangement (oder den aktiven Cycle) einmal ab und schreibt es als WAV oder AIFF.
Mit **Stems** entsteht zusätzlich je hörbarem Kanal, Bus und Aux eine Datei. Esc bricht ab.

### Looper-Pedal (ab 1.20.458)

Loop-Spuren lassen sich wie ein Loop-Pedal bedienen: Rechtsklick auf den Kopf einer Loop-Spur ▸ **Looper-Pedal lernen**.
Ein Fenster öffnet sich; das Pedal treten (ein Fußtaster oder das Sustain-Pedal des Keyboards). Ab 1.20.471 gibt es **ein
Pedal je Projekt**: Es bedient immer die gewählte Loop-Spur (Klick auf den Spurkopf wählt sie, ein Häkchen markiert sie).
Der Spurkopf zeigt, was der nächste Tritt tut: **FREI** (freie Aufnahme, das Tempo ergibt sich aus der Phrase),
**Tempo · Takte** (Aufnahme im Projekttempo), **PLAY** oder **ENDE**. Rechtsklick auf die Aufnahme bietet Löschen und
Rückgängig des letzten Durchlaufs. Wenn du die letzte zugehörige Loop-Spur löschst, verschwindet auch ihr Kanal.

- **Tippen:** im Stillstand Wiedergabe (leere Schleife: Aufnahme), während der Wiedergabe Overdub, während der Aufnahme
  wieder Wiedergabe.
- **Doppelt tippen:** Stopp (das erste Tippen wird zurückgenommen).
- **Halten (1,5 s):** Schleife löschen (rückgängig machbar).

#### Fünf Schläge über vier Viervierteltakte

Die erste Spur spielt 16 Schläge lang. Wähle eine zweite, leere Loop-Spur.
Beide Spuren teilen sich das Tempo.

- **Spontan** bei laufender Wiedergabe oder mit einer bereits aufgenommenen Spur
  startet der erste Tritt die Aufnahme auf dem nächsten Schlag. Tritt kurz vor dem
  sechsten Schlag erneut. Die Aufnahme schließt auf diesem Schlag und die fünf
  aufgenommenen Schläge wiederholen sich sofort.
- **Mit Vorgabe** öffnest du die Länge im Spurkopf und wählst **Schlaglänge vorgeben**
  → **5/4** → **5/4** oder **5/4 ×2**. Ein Tritt startet an der nächsten Eins.
  Nach fünf bzw. zehn Schlägen schließt die Aufnahme automatisch. Der Nenner kommt
  aus der Projekttaktart. So kannst du in einem Achtel-Takt auch **7/8** wählen.
  Eine Taktzahl im selben Menü hebt die Vorgabe auf der leeren Spur wieder auf.
- **Durchlaufend** bleibt der Aufnahmebeginn der Bezugspunkt. Bei gemeinsamem Start
  treffen sich fünf und 16 Schläge nach 80 Schlägen wieder. Beim Positionieren oder
  Wiederholen eines Songbereichs bestimmt die Songposition die Stelle im Loop.
- **An der Eins neu** beginnt in jedem Projekttakt wieder mit dem ersten Schlag.
  Ein längerer Loop wird dabei unterbrochen, bei einem kürzeren bleibt der Rest
  des Takts still. Die Wahl ist auch nach der Aufnahme im Längenmenü möglich.

Overdub folgt der Länge dieser Spur. Für eine andere Länge lösche zuerst das
Material. Eine Aufnahme ist auf 120 Sekunden begrenzt. Ältere Programmfassungen
spielen eine Schlagaufnahme als einen Projekttakt ab.

**Freie erste Aufnahme (ab 1.20.461):** Ist die Loop-Spur leer, ohne Schlagvorgabe und hat keine andere Loop-Spur Material, nimmt das erste
Tippen sofort auf, ohne Takt. Das zweite Tippen schließt die Schleife und startet die Wiedergabe; das Projekttempo
passt sich an (70–140 BPM). Ist die Phrase sehr kurz, füllt sie den Takt zwei- oder viermal hintereinander. Für
das Pedal eignet sich ein Schaltpedal (Fußtaster); Zwischenwerte eines Expression-Pedals lösen keinen Tritt aus. Doppelt tippen oder halten verwirft die freie Aufnahme. Overdub beginnt genau beim Tritt und
endet beim nächsten Tritt (ab 1.20.464).

Zuweisungen gehören zum Projekt und lassen sich rückgängig machen. Ein Plug-in-Platz mit live gesteuertem Parameter
zeigt im Kanalzug ein ◆. Fehlt das Plug-in (getauscht oder nicht installiert), bleibt die Zuweisung erhalten und
steht als „ohne Ziel“ in der Liste.

---

## 12. Presets

### Projekt speichern

- **⌘S** oder Menü **File → Save Preset**
- Wähle einen Dateinamen und Speicherort.
- Das Projekt enthält unter anderem die 16 Patterns, das Arrangement, die Spuren, Rack-Einstellungen, BPM und Swing. Bewahre auch die verwendeten Audiodateien auf.

Ein orangefarbener Punkt neben dem Dateinamen zeigt an, dass es ungespeicherte Änderungen gibt.

### Projekt laden

- **⌘O** oder Menü **Ablage → Projekt öffnen…**
- Wähle eine `.json`-Datei.
- Wenn gerade abgespielt wird, wird die Wiedergabe gestoppt.
- Alle aktuellen Daten werden durch das geladene Preset ersetzt.

### Kanalzug-Einstellungen im Mixer

Rechtsklick auf den Kanalnamen → **Kanalzug-Einstellung sichern…** legt eine
`.fofstrip`-Datei im FoF-Ordner unter **Kanalzüge** ab. Mit **Kanalzug-Einstellung laden ▸**
wählst du eine Datei aus der Liste oder über **Aus Datei…**. Unterordner erscheinen als
Untermenüs. **Ordner zeigen** öffnet die Ablage im Finder.

Gesichert werden Instrument und Renderrate eines Instrumentenkanals, Effekte in ihrer
Reihenfolge samt Klang und Bypass, Kanal-EQ, Sends und Ausgang. Name, Farbe, Fader,
Panorama, Mute, Solo, Automation und Controller-Zuweisungen bleiben beim Zielkanal.
Ein neuer Effekt hat eine eigene Identität. Prüfe daher die bisherigen Zuweisungen nach dem Tausch.
Auf Audio-, Loop- und Aux-Kanälen übernimmt eine Instrumenteneinstellung nur Effekte, EQ
und Sends. Busse können selbst keine Sends haben. Eine Einstellung ohne Instrumentenkanal
lässt das Instrument des Ziels stehen.

Busse werden nach Namen gesucht. Fehlt ein eindeutiger Treffer, zeigt FoF die Namen an,
überspringt die betroffenen Sends und behält bei einem ungeklärten Ausgang das bisherige Ziel.
Lege den Bus bei Bedarf mit eindeutigem Namen an und lade erneut. Für einen Ausgangswechsel
muss der Transport stehen. Fehlende Plug-ins behalten ihren Platz und ihren gespeicherten Zustand.

### Einzelne Plug-in-Presets

Rechtsklick auf ein geladenes Instrument oder einen Effekt → **Preset sichern…** oder
**Preset laden ▸**. Die Befehle stehen auch in der Auswahlliste des Platzes. FoF schreibt
`.aupreset` standardmäßig nach `~/Music/Audio Music Apps/Plug-In Settings/<Plug-in>/`,
damit die Einstellungen zusammen mit denen von Logic liegen. Das Menü liest zusätzlich
`~/Library/Audio/Presets/<Hersteller>/<Plug-in>/` und zeigt verfügbare Werks- und
Nutzer-Presets der Audio Unit. Die Datei muss zu Typ, Subtyp und Hersteller passen.
Externe Samples müssen weiterhin erreichbar sein.

Taue eingefrorene Kanäle vor dem Laden auf. **⌘Z** nimmt das Laden eines ganzen
Kanalzugs oder eines einzelnen Presets jeweils in einem Schritt zurück.

### Zuletzt geöffnete Dateien

- Menü **File → Open Recent** zeigt die letzten Dateien.
- „Clear Recent" löscht die Liste.

### Ältere Presets

Presets ab Version 1.16 werden gelesen. Fehlen neuere, freiwillige Felder, bekommen sie Standardwerte; ungültige Werte werden korrigiert. Presets vor Version 1.16 lädt FoF nicht.

---

## 13. Patterns kopieren

- **⌘⌥C** — Kopiert das aktuelle Pattern
- **⌘⌥V** — Fügt das kopierte Pattern in das aktuell ausgewählte Pattern ein

So kannst du schnell Variationen erstellen: Pattern A kopieren, in Pattern B einfügen, dort verändern.

---

## 14. Typische Workflows

### Einfacher Groove

1. Aktiviere **Drum-Spur** im Spurmenü. Wähle für ein externes GM-Schlagzeug Kanal 10.
2. Setze Kick auf Steps 1, 5, 9, 13.
3. Setze Snare auf Steps 5 und 13.
4. Setze Hi-Hat auf alle geraden Steps (2, 4, 6, 8, ...).
5. Drücke Play.

### Variation erzeugen

1. Kopiere Pattern A nach Pattern B (⌘⌥C, dann B wählen, ⌘⌥V).
2. In Pattern B: Ändere ein paar Steps, füge einen Fill hinzu.
3. Während des Spielens: Wechsle zwischen A und B für Strophe/Refrain.

### Polyrhythmischen Beat bauen

1. Track 1: 16 Steps, Ratio 1:1 (16tel) — Grundrhythmus.
2. Track 2: 12 Steps, Ratio 4:3 (8tel-Triolen) — gegenläufige Triolen.
3. Track 3: 6 Steps, Ratio 2:1 (8tel) — langsame Melodie.
4. Alle drei laufen gleichzeitig und erzeugen ein sich verschiebendes Pattern.

### Experimentell arbeiten

1. Erstelle eine Spur mit 16 Steps.
2. Klicke **RND** (Randomize) — zufällige Noten und Velocities.
3. Setze die Richtung auf **Ping-Pong** (↔).
4. Setze verschiedene Steps auf unterschiedliche **Probability** (z.B. 50%, 75%).
5. Aktiviere eine **Skala** (z.B. C Minor), damit alles harmonisch klingt.
6. Füge **Ratchets** auf einzelnen Steps hinzu für rhythmische Akzente.

### Live-Performance

1. Bereite Patterns vor (A = Intro, B = Verse, C = Chorus, D = Break).
2. Starte Playback auf Pattern A.
3. Wähle **Am nächsten Taktstrich** und klicke auf **B**. Der Wechsel erfolgt am Taktanfang.
4. Mute und Unmute einzelne Spuren live mit dem **M-Button** oder per MIDI-Controller (CC Remote).

---

## 15. Tipps für die Praxis

### Schneller arbeiten

- **Leertaste** ist dein Freund — schnell Play/Stop.
- **⌥ + Klick** zum Editieren ist schneller als Rechtsklick → Edit.
- **⇧ + Klick** für Mehrfachauswahl, dann EDIT für Bulk-Änderungen.
- **CC Draw-Modus** (Stift-Symbol) ist der schnellste Weg, CC-Kurven zu erstellen.

### Besser klingende Ergebnisse

- Nutze **unterschiedliche Velocities** — nicht alle Steps auf 127. Das klingt lebendiger.
- Setze einzelne Steps auf **kurze Gate-Werte** (Short) für rhythmischen Kontrast.
- **Probability unter 100%** auf Nebenstimmen erzeugt organische Variation.
- **Feel-Offset** von +5 bis +10ms auf einer Basslinie macht den Groove entspannter.
- **Skalen** verhindern falsche Noten — besonders nützlich nach Randomize.

### Typische Fehler vermeiden

- **Kein Sound?** Prüfe im Spurkopf den Ausgang. Bei externem MIDI müssen Gerät und Empfangskanal stimmen. Im Rack prüfst du Instrument, Stummschaltung und Pegel.
- **Pattern klingt anders als erwartet?** Prüfe, ob du im richtigen Pattern bist (A–P).
- **Steps klingen zu lang/kurz?** Prüfe den Gate-Wert im Step-Editor.
- **Spur klingt nicht?** Prüfe den Mute-Status (M-Button) und Solo-Status anderer Spuren.

---

## 16. Tastaturkürzel

| Kürzel | Aktion |
|--------|--------|
| **Leertaste** | Play / Stop |
| **⌘S** | Preset speichern |
| **⌘O** | Projekt öffnen |
| **⌘1 bis ⌘9** | Pattern A bis I wählen |
| **⌥1 / ⌥2 / ⌥3 / ...** | Track 1 / 2 / 3 / ... muten |
| **⌘⌥C** | Pattern kopieren |
| **⌘⌥V** | Pattern einfügen |
| **⌘C** | Ausgewählte Steps kopieren |
| **⌘V** | Steps einfügen |
| **Esc** | Auswahl aufheben |
| **Enter** | Step-Editor schließen |
| **⌘⌥T** | Tooltips ein/ausblenden |
| **⌘⌥L** | Sprache wechseln (EN/DE) |
| **⌘Z** | Rückgängig (Undo) |
| **⌘⇧Z** | Wiederherstellen (Redo) |

---

## 17. Die Oberfläche im Überblick

### Transportleiste (oben)
Wichtige Bedienelemente
Von links nach rechts:

1. **Logo & Dateiname** — zeigt den aktuellen Preset-Namen und einen Punkt bei ungespeicherten Änderungen
2. **Play/Stop** — startet oder stoppt die Wiedergabe
3. **BPM** — Tempo-Regler (20–300), mit Fein-Buttons (▲/▼) und TAP-Button
4. **Swing** — Swing-Regler (0–100%)
5. **Pattern** — A bis P in zwei Reihen
6. **Clock** — INT (interner Takt) oder EXT (externer MIDI-Takt)
7. **Learn** — MIDI-Learn ein/aus
8. **Width** — Schieberegler für die visuelle Step-Breite
9. **Settings** — öffnet die Einstellungen

### Spurkopf (links)

Je nach Spurtyp findest du links folgende Bedienelemente.

- **Spurname** (editierbar)
- **M** (Mute) und **S** (Solo)
- **Richtungs-Buttons** (Forward, Reverse, Ping-Pong, Random)
- **Ausgang** („MIDI 05“ oder Name des Instrumentenkanals; der MIDI-Kanal steckt im Untermenü „Externes MIDI“)
- **FEEL** (Timing-Offset)
- **SCL** (Skala)
- **RND** (Randomize) und **CLR** (Clear)

### Step-Grid (Mitte)

Die Steps als farbige Kästchen. Die Rasterlinien helfen bei der Orientierung im Takt.

### Stretch-Handle (rechts pro Spur)

Vertikaler Bereich zum Ändern von Step-Länge (links/oben) und Step-Anzahl (rechts/unten).

### CC-Reihen (unterhalb der Steps, ausklappbar)

Zwei Reihen mit Drehreglern für CC1 und CC2 pro Step. Ausklappen mit dem **Pfeil** (▼) am rechten Rand.

### Statusleiste (unten)

Zeigt: Play-Status, BPM, Clock-Modus, aktives Pattern, MIDI-Ausgang.

---

## 18. Einstellungen (Settings)

Erreichbar über das Regler-Symbol oben rechts:

| Bereich | Einstellung |
|---------|-------------|
| **MIDI Output** | Ausgabegerät wählen |
| **MIDI Input** | Eingabegerät für externe Clock |
| **Refresh** | MIDI-Ports neu scannen |
| **CC Assignments** | CC-Nummern und Labels pro Spur (CC1, CC2) |
| **CC Remote** | Pattern-Switch-CC und Mute-CCs für Fernsteuerung |

---

## 19. Bekannte Einschränkungen

- **Externer Clock-Modus:** Bei sehr schnellem Start/Stop vom externen Master kann es in seltenen Fällen zu einer kurzen Verzögerung beim Stoppen kommen.
- **Hohe Last** durch viele gleichzeitige Anschläge und Ratchets kann die Anzeige verzögern. Prüfe bei Aussetzern auch die MIDI- und Audioausgabe.
- **Sprache:** Die App unterstützt Englisch und Deutsch. Andere Sprachen sind nicht verfügbar.

---

## 20. Systemanforderungen

- macOS ab 12
- Für externe MIDI-Spuren ein MIDI-Interface oder ein virtueller Port mit passendem Empfänger
- Für Instrumente im Rack und Audiospuren ein Audioausgang, für Audioaufnahmen zusätzlich ein Eingang

---

## 21. KI-Assistent einrichten

Der KI-Assistent (Chat neben dem Mixer) baut Patterns und Songs aus einem Wunsch in Worten. Er braucht einen Weg zu einem Sprachmodell. FIRSTofFIFTH installiert dafür nichts selbst und sieht kein Passwort.

**Geführte Einrichtung:** Im Assistenten auf das Zahnrad → „Verbindung einrichten …“ (oder auf den Hinweis im leeren Chat). FIRSTofFIFTH prüft Schritt für Schritt: passendes macOS, Programm installiert, mit dem Abo angemeldet. Zu jedem offenen Schritt gibt es den offiziellen Befehl des Anbieters zum Kopieren oder „Im Terminal ausführen“. Kommt FIRSTofFIFTH wieder nach vorn, prüft es von selbst erneut.

| Weg | Programm | Voraussetzung | Anmelden |
| --- | --- | --- | --- |
| Claude-Abo | Claude Code | macOS 13, Abo Pro/Max/Team/Enterprise | `claude` |
| ChatGPT-Abo | Codex | ChatGPT-Abo | `codex login` |
| Mistral-Abo | Mistral Vibe | Mistral-Konto | `vibe --setup` |
| Eigener Server | — | OpenAI-kompatibler Server (z. B. Ollama, LM Studio, vLLM) | Adresse in den Einstellungen, „Server prüfen“ |
| Kopieren und Einfügen | — | ein beliebiger Chat, auch kostenlos | keine Einrichtung |

Mit einem API-Schlüssel statt dem Abo angemeldet, schickt FIRSTofFIFTH absichtlich nichts — so entstehen keine API-Kosten.

---

*FIRSTofFIFTH — Polyrhythmic Step Sequencer*

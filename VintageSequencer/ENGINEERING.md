# FIRSTofFIFTH — Engineering

Stand: v1.20.148 (28. November 2026). Aktuelle Verträge stehen oben, je Abschnitt mit der
Version, ab der sie gelten; ältere Abschnitte sind historische Nachweise ihrer Version.
Prinzip: evolutionär, kein Big Bang. Für neue Echtzeitpfade gilt keine pauschale Freigabe aus
früheren Läufen — jeder Pfad braucht seinen eigenen Nachweis (Test bzw. Messung).

---

## Eingangsgrenzen und Anzeigezeit (ab v1.20.94–97, Codex R28-01/02, Nachprüfungen 28b–28d)

- **Anzeigezeit aus Ereigniszeiten.** Die Verzögerung, nach der Main die gespielten Noten einer
  Spur wieder löscht (`EngineEvent.offDelayMs`), entsteht im Tick als
  `HostTime.displayDelayMs(from: basis, to: offTime)`: ganzzahlige Differenz der Hostzeiten,
  Umrechnung über das sättigende `machToNanos`, 0 wenn das Off vor der Basis liegt, höchstens
  `UInt16.max`. Basis ist `exactStepTime` (Step) bzw. `outTime` (MIDI). Keine Umwandlung
  vorzeichenbehafteter Sekunden in vorzeichenlose Ganzzahlen im Tick-Pfad.
- **Zahlenraum von `HostTime`.** `shifted` begrenzt auf ±`maxShiftSeconds` (10^6 s), lässt nicht
  endliche Werte unverändert und sättigt bei 0 bzw. `UInt64.max`; `machToNanos` und
  `nanosToMachTime` rechnen über `scaled` exakt mit 128-Bit-Zwischenprodukt und sättigen erst
  am Ergebnis (ab v1.20.96; vorher `Double` bzw. Teilen vor dem Multiplizieren).
- **Tempo und Swing am Projekteingang.** `PresetManager.validTempo`: 20…300 BPM (wie `setBPM`),
  Swing in der gespeicherten Einheit `PresetManager.swingRange` 50…75 (der Regler zeigt
  0…100 % = 50 + Anzeige/4, der KI-Eingang rechnet ebenso), nicht endlich → 120 bzw. 50. Vorher
  ließ BPM 0 aus einer Datei die Pulsdauer unendlich werden.
- **Längenvertrag** (`TrackData.isValidLength`/`normalizedLength`, gemeinsam für Bedienung, KI,
  Datei): mindestens ein Puls (6 · Zähler ≥ Nenner), höchstens `maxLongSixteenths` Sechzehntel,
  Nenner 1…`LaneData.maxLengthDenominator` (2^20). Gültige Brüche bleiben exakt, auch ungekürzt
  (z. B. 112/97 aus „7/97“, 160016/10007 aus dem bis v1.20.93 tippbaren „10001/10007“); nur
  Werte außerhalb werden gekürzt, dann auf den größten Nenner gerundet; was danach kürzer als ein
  Puls ist, wird genau 1/6 Sechzehntel (ein Puls, unabhängig vom gespeicherten Nenner). Das freie Notenwertfeld (`parseFraction`) nimmt höchstens vier Ziffern je Teil und
  prüft vor jeder Multiplikation.
- **Wertgrenzen am Eingang.** `LaneData.init(from:)` endet mit `clampToValidRanges()`; eine
  dekodierte Lane ist damit in Grenzen, gleich über welchen Weg sie kommt. MIDI: Lage/Länge von
  Region und Note ≤ `MIDITime.maxLoopTicks`, Region ≥ ein Sechzehntel. `replaceProject` klemmt
  zusätzlich vor `patterns = …` (der erste Snapshot entsteht in `pendingMetersReset`).
- **Mengen werden nie still gekürzt.** Höchstens `maxRegionsPerLane` (1024 = alles, was „Schleife
  füllen“ über 64 Takte erzeugt) Regionen je Spur und `maxNotesPerRegion` (16384) Noten je Region.
  Eine Datei darüber wird beim Dekodieren abgelehnt — das offene Projekt bleibt. `.setRegions`
  schreibt eine Überfüllung nicht. Jede Geste der Regionsspur und der Piano Roll prüft vorher
  (`MIDIRegion.fitsLimits`); Auswahl, Kopie, Drag-Basis und Vorschau folgen nur einem
  angenommenen Schritt; Hinweis „MIDI-Spur voll“ höchstens alle 2 s. „Schleife füllen“ fügt
  bewusst bis zur Grenze ein und meldet dann (vorhandenes Material bleibt); ohne eine einzige
  Ergänzung ruft es den Schreibweg nicht auf (kein Undo-Schritt, keine Änderungsmarke). Die Aufnahme verwirft
  Noten über der Grenze (`MIDIRecordFull`), auch gehaltene am Take-Ende, und meldet das einmal je
  Take. Abgelehnte Dateien nennen den Grund samt Grenze (`PresetManager.describe` gibt bei
  `dataCorrupted` die Beschreibung mit); Pattern-Kopieren/Einfügen leert bei einem Fehler die
  Ablage bzw. zeigt den Grund statt still den alten Stand zu behalten.
- **Spurzähler** `Pattern.nextTrackOrdinal` ≤ `Pattern.maxTrackOrdinal` (999.999), auch aus
  Spurnamen alter Dateien; ausgeschöpft gilt die kleinste freie Nummer
  (`Pattern.ordinalForNewTrack`), für die Spur wie für den Mixer-Kanal einer Audio-Loop-Spur.
- Neue Eingangswege für Lanes dekodieren über `LaneData` oder klemmen und prüfen selbst, bevor
  das Modell sie zeigt. `freshCopy` klemmt Regionen (`MIDIRegion.clamped`); der Recorder schreibt
  nur über den Aufnahmevertrag (unten, v1.20.102). Automatische Namen neuer Audio-Loop-Zeilen sind
  über Rack und alle Patterns eindeutig (R28e-01). Offen als eigenes
  Gate (R28-05): Mengengrenzen sind kein Budget je Puls für Tick und Decoder.

## MIDI-Aufnahme: Pulseinträge, veröffentlichter Fortschritt, Grenzen, Schreibautorität (ab v1.20.102/105, Codex R28-03/04, R28b-05, R28f, R28g, R28h, R28i, R28j)

- **Tick als Quelle der Zeit:** Solange eine Spur scharf ist, schreibt der Tick je Puls genau einen
  `MIDIPulseRecord` in `MIDIRecordLink.records` (SPSC, 4096): laufende Nummer `seq` (je Versuch,
  auch verworfene), Schlüssel, Sitzung, Aktivierung, Transportzeit, Klangzeit der Spur, Pulsdauer,
  Lage, Schleifenlänge — oder „spielt nicht“; am Songende ein Schlusseintrag auf T. Erkennung über
  die volle Track-UUID (`TrackSnapshot.recordHi/Lo`). Je Tick zusätzlich `tickStarted` (vor dem
  Lesen des Schlüssels) und `tickDone` (nach allen Einträgen, im `defer`). Kein Heap, kein Lock.
- **Veröffentlichter Fortschritt statt Uhr (v1.20.104, R28i-01):** Ein Eingang wird erst
  eingeordnet, wenn der nächste Pulseintrag da ist; der Zeitraum eines Pulses reicht bis zur
  Klangzeit des nächsten (tatsächlicher Abstand, R28i-05; zu einem nicht zusammenhängenden
  Folgepuls höchstens Nenndauer). Ohne nächsten Puls nur an fester Kante mit Nenndauer: Transport
  ruht (`stopped`/`armed`) und alle Sitzungen mit Pulsen sind abgeschlossen; Schlüssel
  zurückgezogen und ein danach begonnener Tick beendet; 500 ms ohne Tick nach dem Ausschalten
  (ausbleibende externe Clock). `tickDone` wird vor dem Abholen gelesen (v1.20.105, R28j-04): die
  belegten Ticks haben ihre Pulse dann schon veröffentlicht. Die Kante eines abgeschlossenen
  Schlüssels arbeitet nur Eingänge der Generationen abgeschlossener Schlüssel ab; Eingänge einer neu
  scharf geschalteten Spur warten auf deren Pulse (R28j-01). Die Uhr gilt nur für Tasten (Empfangszeit ≈ Veröffentlichung): ein
  Puls wird angewandt, wenn seine Klangzeit 30 ms zurückliegt. Nummernlücke oder rückläufige
  Klangzeit: Lauf endet am letzten Puls davor, „unvollständig“ (R28i-04). Spät eintreffendes Off
  zählt noch bis zum Abschluss seines Laufs, später Anschlag in aufgenommener Zeit: „unvollständig“.
- **Lauf:** ununterbrochene Pulse derselben Sitzung, Aktivierung und Schleifenlänge (R28i-06);
  beginnt an der Klangzeit seines ersten Pulses (Spurversatz, R28i-07); hält nur den letzten Puls,
  dessen fortlaufende Nummer und die Klangzeit des Folgepulses.
- **Beginn:** Aufnahme ab dem hörbaren Beginn der Spur (Stephan). Anschläge bis 2 s vor dem ersten
  Puls einer neuen Sitzung melden „vor dem hörbaren Beginn“.
- **Grenzen:** Stopp je Sitzung (Abschluss erst nach `transportDidStop`), Empfangsgrenze je
  Schlüssel beim Ausschalten (`closedAt`). Gehaltene Tasten je Lauf; Off zum jüngsten Anschlag.
  Abgeholt wird, bis Eingänge, Pulse, Läufe und Takes erledigt sind (R28i-02).
- **Takes:** beim Öffnen des Laufs angelegt (Reihenfolge reserviert); je Lane schreibt nur der
  älteste offene; ein Abschluss je Durchgang; höchstens 64 offen. Schreibautorität `regionsOwner`.
- **Projekt-Undo/Redo** (`prepareDocumentUndo`): Geste auf einer MIDI-Lane → unterbleibt. Stopp
  unterwegs — Transportwert `stopping` (auch externer vor `reconcileTransport`, R28i-03) oder
  Stoppgrenze ohne Abschluss — → unterbleibt mit Hinweis. Sonst Undo-Schnitt als ausdrückliche
  Ausnahme: alles Veröffentlichte einordnen (letzter Puls mit Nenndauer), bei „jetzt“ schneiden,
  eintragen, Aufnahme läuft in neuem Lauf weiter.
- **Aufräumen:** Schlüssel nach ihrer festen Kante, Sitzungen nach Abschluss im Ruhezustand —
  Stoppeinträge erst, wenn keine Pulse der Sitzung mehr warten (R28j-02); Pulse nach dem Stopp
  öffnen keinen Lauf.
- Grenzen: externer Stopp nutzt die Zeit auf Main; beim Undo-Schnitt mehrere fertige Takes in einer
  Gruppe; scheitert das Lesen des Schlüssels im Tick (nur beim Ein-/Ausschalten möglich), fehlt
  dieser Puls ohne Nummernlücke.
- Bekannte Grenzen nach Abschluss Paket 2 (v1.20.105, Stephan: Reste dokumentieren):
  - Pulsverlust (R28j-03): Die Nummernlücke wird erst am ersten Puls nach der Lücke erkannt; Eingänge
    in der Lücke können noch dem Lauf davor zugeordnet werden. Der Hinweis „unvollständig“ erscheint,
    die Zuordnung am Rand der Lücke ist bestmöglich, nicht garantiert.
  - 500-ms-Ausweg (R28j-04): Er misst die Zeit seit dem Ausschalten, nicht einen laufenden Tick; ein
    über 500 ms angehaltener Tick-Thread kann einen letzten Puls danach liefern (dann „unvollständig“).
  - Spurversatz (R28j-05): Stoppbefehl und Ausschaltgrenze gelten in Transportzeit, die Lage in
    Klangzeit. Bei negativem Versatz kann ein Anschlag im Versatzfenster vor dem Stopp fehlen. Bei
    abgebrochenem Start ohne angewandten Puls bleibt der Hinweis „vor dem hörbaren Beginn“ aus.

## MIDI-Spuren mit Regionen, Piano Roll, Aufnahme (ab v1.20.93)

- Modell: `LaneKind.midi`, `LaneData.regions: [MIDIRegion]`, Noten `MIDINote` in Ticks (960 je Viertel,
  `MIDITime`). Regionslage relativ zur Schleife, Notenlage relativ zur Region. Schleife = ein Step mit
  `stepLengthNumerator` Sechzehnteln (Nenner 1, `stepCount` 1, vorwärts) — alle Längenrechnungen
  (Song, Spur-1-Ende, `join`, `LaneShape`) gelten unverändert. `displayNumerator/-Denominator` sind
  für MIDI immer zeitgetreu.
- Snapshot (Main, `buildPatternSnapshot`): `LaneData.midiEvents()` — nur nicht stumme Regionen, Noten
  auf Regionsende und Schleife gekürzt, nach (Puls, Bruchteil) sortiert; `pulsesPerStep = loopPulses`.
- Tick (`advanceSteps`, MIDI-Zweig nach Epoche/`join`, vor dem Step-Weg): Akkumulator = Lage des
  aktuellen Pulses (armed → 0, sonst +1 modulo Schleife). `MIDIEventSnapshot.firstIndex` (binäre
  Suche) findet die Noten dieses Pulses; On = `outTime + timingOffset + Bruchteil·Puls`, Off = On +
  Dauer (mindestens 5 ms), Notenbuch wie Steps. Mute/Solo wie Steps. Kein Swing. Anzeige: `displayBuffer`
  je Viertel (Stepnummer = Viertel in der Schleife, ≤ 255); die Oberfläche interpoliert dazwischen
  nach Uhr (`MIDIPlayheadLine.tick`). Keine Allokation, keine Locks.
- Aufnahme: `LiveKeys.receive` schreibt Note-On/-Off mit `mach_absolute_time` in `MIDIRecordRing`
  (SPSC, 1024, voll → verworfen und gezählt), nur solange offen. Der Tick schreibt für die Spur mit
  `slot == midiRecordSlot` je Puls `midiRecordLoopStart = Klangzeitpunkt − Lage·Pulsdauer`. Main
  (`MIDIRecorder`, 20 ms) ordnet jede abgeschlossene Note über diesen Beginn modulo Schleife ein:
  erste nicht stumme Region an der Stelle, sonst die Region des Takes (wächst taktweise, auch nach
  vorn) bzw. eine neue Region über den Takt. Schreiben und Abschluss seit v1.20.98 nach dem
  Take-Vertrag (oben), Abschluss als ein `setRegions`-Undo-Schritt. Gehaltene Tasten enden beim
  Abschluss. Bekannte Grenze: Tempowechsel mitten in der Aufnahme verschiebt die Einordnung bis zum
  nächsten Puls; externe MIDI-Ausgänge hören das Keyboard nicht mit (Live-Spiel nur an Instrumenten).
- Taste R (v1.20.99): MIDI-Spur im Fokus → Aufnahme ein/aus (`toggleRecordingForFocus`), sonst
  Audio-Loop. Keyboard-Ziel (`updateLiveKeys`) folgt Fokus, Veröffentlichung und im Stillstand
  `rack.onRoutingChange`; die Ausgangswahl setzt den Fokus auf die Spur.
- Oberfläche: Regionsspur als ein Canvas, Maus über `MIDIMouseCatcher` (AppKit: Klickzahl, ⌥/⌘,
  Rechtsklickmenü, ⌫). Piano Roll als eigenes Fenster (`PianoRollWindow`, ein Fenster, folgt der
  Spur über `lane.changed`), Zeichnung und Gesten in `PianoRollNSView`; der Scroll-Monitor des
  Hauptfensters lässt sie aus. Gesten: Start-Stand merken, live `setRegions` ohne Undo, Loslassen
  ein Undo-Schritt.

## Plan und Bauschritte des KI-Assistenten (ab v1.20.92)

- Ablauf: Planungsanfrage → `AssistantPlan` (Karte) → Änderungen im selben Gespräch → `buildFromPlan`:
  in einem Zug (`request(plan:)`) oder je Pattern (`request(plan:step:)`). Jedes Stück wird als
  zusammengesetztes Rezept (Kopf aus Schritt 1 + alle bisherigen Patterns + Stück) geprüft; erst der
  letzte Schritt bekommt den Ablauf und liefert den Vorschlag. Übernahme unverändert über den Vorschlag.
- Anfragen zählen je Stück (eine plus zwei Reparaturen). `endSession` verwirft Plan und Bauzustand.

- Antwort auf einen offenen Vorschlag (v1.20.100): `AssistantModel.reviseProposal` — keine neue
  Sitzung mit Planung, sondern eine Rezeptanfrage mit dem bisherigen Wunsch plus
  „Change your previous recipe …“ und dem letzten Rezept als `previous`. Ein offener Plan geht
  weiter über `revisePlan`.

## Kanäle eines neuen KI-Projekts (ab v1.20.91)

- Vorgabe: nur der gewählte Drum-Kanal bleibt (`keepChannels`), sonst keiner. Anfrage, Prüfung, Fingerabdruck
  und Übernahme sehen dieselbe gefilterte Kanalliste (`AssistantContext.keepingChannels`).

## Akkordfolgen in der KI-Anleitung (ab v1.20.90)

- `PadChords.guideText` wird aus `PadChords.families` erzeugt und hängt an `AssistantGuide.text`. Neue
  oder geänderte Folgen landen so automatisch in der Anleitung; `guideVersion` dabei erhöhen.

## Akkordnamen im Zusammenhang (ab v1.20.89)

- `ChordNamer.labels(for: Pattern)` ist rein; die Engine ruft es nach `publishSnapshot` einmal je
  Main-Durchlauf für das aktuelle Pattern. Ergebnis liegt nicht-@Published in `TrackViewModel.chordLabels`;
  `setChordLabels` schickt `objectWillChange` nur bei Änderung, also zeichnet nur die betroffene Zeile neu.
- Step-Taste und Step-Karte nehmen den Namen von dort, sonst wie bisher `shortChordName`/`chordName`.

## Modellwahl der Programme (ab v1.20.87)

- Claude Code `--model`, Codex `-m` und `model_reasoning_effort` kommen aus den Einstellungen; leer oder
  ungültig (`isValidModel`) = Vorgabe des Programms, Denktiefe außerhalb minimal…xhigh = medium.
- Codex standardmäßig mit der eigenen Einstellung des Macs (ab v1.20.88): nur `model` und
  `model_reasoning_effort` vor dem ersten TOML-Abschnitt; der Rest der config.toml bleibt ignoriert.

## Spurausgang in drei Fällen (ab v1.20.86, Codex R27-01/R27-02)

- `InstrumentRack.resolve(_ output:)` → `.external` (nur `.midi`), `.rack(slot)`, `.missing`. Externes
  MIDI senden ausschließlich `.external`-Spuren: Tick (verwaist = stumm und nicht in der Solo-Menge),
  Stopp (All Notes Off), sofortige Note-Offs, Vorhören, Tonhöhen-Ziehen (`previewRoute`).
- KI-Belegung eines Kanals nur über `assignAssistantInstrument`: gleiche Komponente → `PluginRef`
  (Zustand) bleibt; Klang sofort, am laufenden Ladeauftrag oder als nicht angewandt gemeldet.

## Eigenschaften der Zeile (ab v1.20.85)

- Ausgang (`instrumentID`, bei externem MIDI auch `midiChannel`), Name und Farbe gehören zur
  Zeile: geschrieben nur über `SequencerEngine.changeRow` (bzw. `setOutput`, `setMIDIOutput`,
  `renameRow`, `setRowColor`), nie mehr per `ModelWriter` an einer einzelnen Spur aus Views.
  Ein Undo-Schritt, der jede Spur auf ihren eigenen Altwert zurücksetzt.
- Verbunden: `rowMates` = gleiche `row`, gleiche Spurart, gleicher Name (ohne Groß/Klein).
- Alle Spuren aller Patterns sind abonniert: Änderungen an nicht sichtbaren Patterns erreichen
  den Snapshot (Song-Modus) wie bisher.
- KI: Zeilen nach Name+Spurart (`Pattern.assignRowsByName`), nicht nach Position.

## Mistral Vibe als Weg des Assistenten (ab v1.20.80)

- Gleicher Prozessvertrag wie Claude Code/Codex (`AssistantChildProcess`, leerer Ordner, neu
  gebaute Umgebung ohne Schlüsselvariablen), zusätzlich `AssistantCLIAdapter.vibeOverrides`.
  Vibe liest den Schlüssel selbst aus dem Schlüsselbund; FoF fragt nur dessen Merkmale ab.
- Ohne Statusbefehl gibt es keine Abo-Prüfung wie bei Claude/Codex: der Schlüssel gehört dem
  Konto des Benutzers. Weg nur auf ausdrücklichen Wunsch (Stephan, Mistral-Abo).
- Antwort nur aus der letzten Assistenten-Nachricht des Stroms; dieselbe Prüfung wie überall.

## Fader-Glättung und Mitlesen der KI (ab v1.20.79)

- **Fader:** Pegel nie über `AVAudioUnitEQ.globalGain` (springt probengenau = Knacksen), sondern
  über `AVAudioMixerNode.outputVolume` (gleitet ~20 ms). Gain-Stufe von Kanal und Summe steht fest
  auf `maxGainDecibels`, die Mischstufe bekommt `mixerVolume(fader)` ≤ 1. Stumm/Solo = Mischstufe 0.
  Test `FaderRampTests` hält die Annahme über das Verhalten der beiden Knoten fest.
- **KI ohne Frist:** `deadline = .infinity` für Programme und Server; nur „Abbrechen“ beendet.
  Anmeldeprüfung und Modellliste behalten ihre kurzen Fristen (keine KI-Arbeit).
- **Mitlesen:** Leser im Hintergrund melden an die `AssistantLiveSink` der Anfrage (TaskLocal);
  sie bündelt höchstens alle 150 ms einen Stand auf Main in `AssistantLiveState`. Nur die
  Warteanzeige beobachtet ihn. Die Antwort kommt weiter nur aus dem Endergebnis (Claude:
  `result`-Zeile, Codex: Antwortdatei, Server: zusammengesetzter Text mit `finish_reason: stop`).

## Versionen und Pattern erweitern (ab v1.20.78)

- **Versionen:** dieselben Bytes wie Speichern (`saveDataAsync`), abgelegt im Hintergrund unter
  `Application Support/FIRSTofFIFTH/Versionen` mit `index.json`; höchstens 100, älteste zuerst
  gelöscht. Der Assistent übernimmt erst, wenn die Version geschrieben ist; scheitert sie, wird
  nichts übernommen. Wiederherstellen sichert zuerst den jetzigen Stand und lädt dann über
  `loadData` (Transportbesitz wie beim Öffnen); danach „geändert“, die Datei der Version bleibt
  zugeordnet, wenn es sie gibt. Unter Tests ein eigener Ordner auf Zeit.
- **Erweitern:** Die KI liest das Pattern in Rezeptform (nur Anzeige); übernommen werden die
  bestehenden Spuren aus dem Modell (`freshCopy`, eigene Zeile), nie aus dem Text. Neue Spur →
  hinten, gleichnamige (genau eine) → an ihrer Stelle mit ihrer Zeile, `remove` → entfällt. Der
  Fingerabdruck enthält den Inhaltskennwert des Patterns: jede Änderung danach → `.changed`.

## Klangkatalog und SysEx an Instrumente (ab v1.20.75)

- **Katalog** (`SoundCatalog`): optionaler Ordner außerhalb des Repos, nur gelesen. Fehlt er,
  erscheinen keine Menüeinträge und der Assistent bekommt keine Kandidaten. Lesen im
  Hintergrund, Suche und „ähnliche Klänge“ auf Main (≤ ~13 000 Einträge, linear). Ladepfade nur
  relativ ohne „..“; ein Paket wird vor dem Senden auf vollständige F0 … F7-Nachrichten geprüft.
- **Suche (ab v1.20.76):** `CatalogIndex` ist der unveränderliche Stand (Klänge, Abdrücke, Längen,
  Suchwörter); die Klangsuche rechnet im Hintergrund, nur das jüngste Ergebnis gilt. Suchwörter:
  eingebaut plus `begriffe.json` (eingebaute gehen vor). Ein Wort ohne genaue Bedeutung bekommt die
  des nächsten Suchworts innerhalb der Vertippergrenze (unter 4 Zeichen keine, bis 6 eine, ab 7 zwei
  Änderungen); Synth und Gruppe grenzen hart ein, übrige Wörter zählen über Eigenschaft oder Name.
- **Zustellung** (`AUEventQueue.offerSysEx`/`deliverSysEx`): ein Paket zur Zeit je Instrument.
  Main legt einen eigenen Puffer mit Kopf (Länge, Belegung, Generation) ab und bietet die
  Adresse atomar an; der Render-Observer nimmt sie per Austausch gegen 0 (vor `render`, nur im
  ersten Aufruf eines Zyklus), stellt jede Nachricht mit `AUEventSampleTimeImmediate` zu und
  meldet die Adresse zurück (Bit 0 = verworfen, wenn inaktiv oder andere Belegung/Generation).
  Nur Main gibt frei: nach der Rückmeldung oder nach erfolgreichem Zurückziehen
  (`withdrawSysEx`, Vergleich-Austausch). Kein Heap, kein Lock, Arbeit ≤ Paketlänge (≤ 64 KB).
- **Rack** (`deliverCatalogSound`): wartet bis 3 s (150 × 20 ms) auf die Zustellung, dann 0,3 s
  für das Plug-in, erst dann übrige Parameter, `keepState` und Bericht. Gilt nur für dieselbe
  Live-Instanz und Instrument-Generation. Beim Laden eines Plug-ins mit Katalogklang wird das
  Paket erst nach `ready` (Warteschlange aktiv, Observer hängt) angeboten.
- **Ladepakete** (vom Katalogwerkzeug erzeugt, nicht von FoF): Virus A–C/TI Einzelklang an den
  Single-Puffer (Bank 0, 0x40) und Part 1 der Multi (Bank 0, Programm 0) mit neuer Prüfsumme;
  microQ 10 20 00 und 10 30 00; XT und JP-8000 der ganze gesicherte Zustand.

## KI-Assistent (ab v1.20.54)

**Ab v1.20.70 — Chat und Instrumente:**
- Ansicht: `AssistantPanel` im `MixerDock` (`@AppStorage("showAssistant")`), Modell über `AssistantHub` (eins je
  App-Lauf). Kein Bestätigungsschritt vor dem Senden. Jede Nachricht ist eine eigene Sitzung (Generation, höchstens drei
  Anfragen, Reparaturen selbsttätig); das letzte gültige Rezept geht als `previous` mit. Übernehmen bleibt ein Klick.
- Rezeptschlüssel `instruments`: Plug-ins nur aus der installierten Liste (Compiler prüft), Preset/Regler werden erst
  nach dem Laden zugeordnet (`AssistantSoundApplier`, Bericht `soundReports`). Klang beim Laden: `pendingSounds` nach
  `restoreState`, vor `attach`/erstem Rendern; vor `setInstrument` vorgemerkt. Nur Main.
- Neues Projekt: Belegungen gehen in `file.instruments` (anderes Plug-in ohne Zustand, gleiches behält ihn). Pattern:
  `applyAssistantInstruments` direkt nach erfolgreichem `installPattern` im Stillstand und selben Main-Durchlauf — kein
  Tick sieht eine Spur ohne ihren neuen Kanal. Rack-Änderungen haben kein Undo (Schreibwege-Vertrag: Rack).
- CC-Spur `parameter`: bindet `ccParameter` mit Adresse und `componentKey` nur an ein geladenes Instrument, das im
  selben Rezept nicht ersetzt wird.
- Ab v1.20.71 (Codex R26): Pattern-Ziel setzt Kanäle über `installPattern(prepare:)` im selben Transportbesitz vor
  Tausch und Snapshot, nach Vorprüfung (`canApplyAssistantInstruments`). Eine Spur mit Ausgang ≠ `.midi` ohne Route ist
  im Snapshot stumm (nie Rückfall auf externes MIDI). KI-Klang lebt nur im Ladeauftrag (`Live.pendingSound`), stirbt mit
  Austausch/Abbau; nach Einhängen Bericht und Zustand ins Modell. Fingerabdruck: Komponente, Reglerkatalog, Dokument.

**Ab v1.20.62 (Codex R17, Entscheidung Stephan) — Taktvertrag „nur im Stillstand“, ersetzt die Regeln darunter:**
- Eine Taktart (mit Umrechnung langer Steps) ändert sich nur, während Main den ruhenden Transport besitzt
  (`withQuiescentTransport(rearmExternal: true)` in `setMeter`). Modell, Snapshot, Raster, Laufbalken, Host-Takt und
  Datei tragen immer denselben Stand; `pendingTimeSignature` bleibt nil.
- Taktmenü: `canChangeMeter` (kein Lauf, Kernphase weder `running` noch `stopping`), sonst nur Hinweis `meterStopFirst`.
  Verliert die Wahl das Startrennen, ändert sich nichts und es entsteht kein Undo-Schritt.
- Undo/Redo (ab v1.20.65): Das Projekt hat einen eigenen Verlauf `DocumentUndoManager` (Engine erzeugt ihn, App setzt
  ihn mit `useDocumentUndo()`, Ansichten lesen `@Environment(\.documentUndo)`). Menü und ⌘Z/⇧⌘Z: `UndoMenuItems`
  (Textfeld im Fokus → dessen Verlauf über `undo:`/`redo:`, sonst der Projektverlauf). Schritte mit Transportvertrag
  (`registerReversibleUndo(tag: .quiet)`: Taktart, ganzes Pattern) kennzeichnen die ganze offene Gruppe; spätere
  `setActionName` derselben Gruppe behalten das Kennzeichen. In einem anderen Undo-Manager werden sie nicht registriert.
  `undo()`/`redo()` schließen zuerst Loop-Aufnahmen ab und entscheiden dann VOR dem Ausführen über die ganze Gruppe
  (`performTransportUndo`): bei Lauf `stop()`, dann unter `withQuiescentTransport(rearmExternal: true)`; ohne Besitz
  nichts (beide Stapel unverändert, Hinweis `undoTransportBusy`). Ab v1.20.66: Aufnahmen werden genau einmal vor der
  Entscheidung abgeschlossen (und nach dem Undo-Stopp erneut), Menütitel nachgelagert, Kennzeichen-Reset beim Öffnen
  der obersten Gruppe; Produktivcode öffnet keine eigenen (verschachtelten) Gruppen. Hosting-Wurzeln mit
  Projektschreibzugriff übergeben den Verlauf ausdrücklich (kein globaler Rückfall). Ab v1.20.67: Menütitel nur nach
  Änderungen (eigene Abfragen planen nichts nach); beendet der Undo-Stopp eine Aufnahme, endet der Befehl mit Hinweis.
- MIDI-Abbau (ab v1.20.68): nur beim Beenden der App (`applicationShouldTerminate` → `shutdownMIDI`). Sperrt Play,
  hält an, beansprucht dann den ruhenden Transport dauerhaft (`mainBusy`, nie verlassen) und baut erst mit diesem Besitz
  ohne aktiven Tick ab — keine Frist für den Abbau; das Prozessende nach 3 s ist davon getrennt. Danach sind
  Konfigurationswege, Haupt-Handler und Sendepfad wirkungslos. Fenster schließen hält nur an. Ab v1.20.69: jede
  Antwort an AppKit erst im nächsten Main-Durchlauf nach `.terminateLater`, genau eine; externe Vorhörnoten
  (`pendingPreviewOffs`, `stopPreview`) bekommen ihr Off vor `cleanup()`, danach kein Vorhören und keine
  EXT-Tempo-Schätzung mehr. Undo/Redo mit Transportmarke warten, solange `hasUnsettledTakes` gilt — auch im Stillstand.
  Ab v1.20.70: Vorhörnoten merken sich den Ausgang ihres Ons (`previewOn`); Off und Abschluss gehen dorthin.
- Ganzes Pattern einsetzen (`installPattern`: Paste, Assistent, deren Undo) nur unter Besitz des ruhenden Transports.
- Patternwahl im Stillstand (`switchPattern`) unter `withQuiescentTransport(rearmExternal: true)`; startet oder stoppt
  der Transport gerade, wird nichts gewählt.
- Ablehnungen: `TransportState.transportHint` (Statusleiste, 4 s); Gruppierungsdialog bleibt offen. Abgelehnte Eingaben
  registrieren nichts im Undo-Stapel.

**Ab v1.20.61 (Codex R16) — überholt durch v1.20.62:**
- Das Modell ist immer der Editorstand: Taktwahl (mit exakter Umrechnung und Undo wie im Stillstand), Pattern
  einsetzen/Assistent (`installPattern`) und jedes Undo/Redo wirken sofort. Speichern und Kopieren lesen das Modell.
- Ohne gewonnenen Ruhebesitz (`withQuiescentTransport`) legt Main VOR der Modelländerung ein Spielgedächtnis an:
  `playMeters[Pattern]` (gespielte Taktart, schwache Referenz) und `playLengths[Lane]` (gespielter Zähler, gilt nur,
  solange die Lane genau den `LengthState` der Umrechnung trägt — eine eigene Längenwahl spielt sofort). Snapshot,
  Song-Pulse, Raster und Plug-in-Takt lesen `playingMeter`/`playingNumerator`; `pendingTimeSignature` zeigt die
  gewählte Taktart, solange sie von der gespielten abweicht.
- `completeStop` verwirft das Gedächtnis unter Besitz (`releasePlaybackMeters`) vor `rack.transportStopped`; das
  Modell ändert sich dabei nicht (keine Revision, kein Undo-Schritt). Laden/Neu leeren es.

**Ab v1.20.60 (Codex R15) — überholt durch v1.20.61:**
- Eine Taktänderung ist `MeterChange` (Pattern, Ziel, `convertsLengths`). Eingesetzt (`execute`) wird nur mit
  gewonnenem `withQuiescentTransport` oder im Stopp-Abschluss; sonst hält `meterOps[slot]` eine Folge `MeterOp`
  (vorwärts/rückwärts) in Eingabereihenfolge. Längen langer Steps werden beim Einsetzen aus dem DANN gültigen Stand
  umgerechnet (begrenzt auf `maxLongSixteenths`); eine spätere eigene Längenwahl gewinnt. Rückwärts setzt nur
  Längen zurück, die seit dem Einsetzen unverändert sind.
- Undo/Redo bei der Eingabe registriert; im Lauf stellen sie die gehaltene Folge über `opsBefore`/`opsAfter` her
  oder hängen einen Schritt an. Rückkehr zur gültigen Taktart mit nur offenen Eingaben verwirft die Folge.
- `installPattern(p, ops:)`: ohne Besitz bekommt `p` VOR dem Tausch die gespielte Platz-Taktart, die eigene wird als
  Schritt gehalten — kein Snapshot trägt je eine andere. Paste/Assistent: `installOps(for:)`; Undo: `heldMeterOps`.
- Stopp: `commitHeldMeters` unter Besitz mit `committingMeters` (keine Dokumentrevision, kein Undo-Schritt).
- Speichern und „Pattern kopieren“: `intendedPattern(at:)` (Kopie mit simulierten Schritten; misslingt sie, ist es
  ein Speicherfehler).

**Ab v1.20.59 (Codex R14) — überholt durch v1.20.60:**
- Läuft der Transport (`sectionRuns`), ändert keine Aktion die Taktart eines Patterns: eigene Wahl, Pattern
  einsetzen (`replacePatternUndoable` → `installPattern`), Assistent und alle Undo/Redo setzen nur den Zielzustand
  `HeldMeter` (Pattern-Identität, Meter, Ziel-Numeratoren langer Steps) über `setMeterState`. Der Snapshot spielt
  den gültigen Stand. `completeStop` setzt unter Besitz ein (`commitHeldMeters`): ohne Undo-Schritt, ohne
  `hasUnsavedChanges` zu ändern, vor `rack.transportStopped`; danach Loop-Ziel. Kein Einsetzen beim Publish.
- Undo/Redo werden bei der Eingabe registriert und tragen Zielwerte (nicht Differenzen): sie stimmen vor und nach
  dem Stopp. `setPattern` verwirft den gehaltenen Zustand des abgelösten Patterns; Undo eines Tauschs gibt ihn über
  `intendedMeterState` zurück.
- Speichern: `patternsForSave` kodiert für gehaltene Plätze eine Kopie mit Zielwerten; die gespielte Instanz bleibt.
- „Neu“ (`resetToNewProject`) wie `loadData` nur unter Besitz, sonst abgelehnt.

**Ab v1.20.58 (Codex R13):**
- Projektwechsel (`loadData`) nur unter `withQuiescentTransport(rearmExternal: true)`; gelingt der Besitz nicht
  (Abschluss wartet auf einen Tick, Master startete im Fenster), wird abgelehnt (`errTransportBusy`, Assistent
  `.busy`). Bekannte Grenze: Plug-ins laden nach `replaceAll` asynchron; ein EXT-Start direkt danach spielt die
  Spuren, noch ladende Instrumente schweigen bis zur Bereitschaft (keine eigene Anzeige; offen).
- Taktart beim Tausch während des Transports (`installPattern` ohne Besitz): Spuren sofort, Taktart des Platzes
  unverändert; `installMeters[slot] = (Pattern-Identität, Meter)` wird erst in `completeStop` unter Besitz
  eingesetzt (`applyQuiescentMeters`, ohne Umrechnung), danach eigene Vormerkungen (`applyPendingMeters`). Kein
  Meter-Wechsel am Publish, keine Abhängigkeit vom RT-Aktivierungsstand.
- `setPattern` verwirft Vormerkungen des abgelösten Patterns; Undo des Tauschs gibt `intendedMeter` und
  `manualPending` (eigene Taktwahl mit ihrer Herkunft) zurück.
- `finishWrite` prüft `documentEpoch` vor Schreiben und Fehleranzeige. `confirmDiscardOrSave` geht nach „Sichern“
  nur weiter bei gleichem Dokument und ohne neue Änderungen.
- Server: Sitzung je Anfrage, `invalidateAndCancel` am Ende; `role == "assistant"` Pflicht.

**Ab v1.20.57 (Codex R12):**
- Gruppierung: `TimeSignature.isValidGrouping` prüft jede Gruppe auf 1…Zähler vor der Summe; `parseGrouping`
  lehnt leere Teile ab (gilt auch für Dateien).
- Speichern: `documentEpoch` zählt Dokumentwechsel (Laden, Neu); `finishWrite` meldet bei anderem Dokument
  `false` und rührt weder `hasUnsavedChanges` noch Dateiadresse an. Übernahme fragt `isWanted` vor Rückfrage und
  vor dem Ersetzen; Verwerfen und Sitzungswechsel erhöhen die Generation.
- `withQuiescentTransport(rearmExternal:)`: nach dem Rumpf unter demselben Besitz `prepareSession` (EXT); ein
  0xFA im Fenster startet genau diese Sitzung. Genutzt von `installPattern` (Tausch + Wahl) und `loadData`
  (`startPattern`). Ohne Besitz (Abschluss läuft, Master gestartet): wie bisher, danach Publish/`armExternalStart`.
- `installPattern` ohne Besitz: `reconcilePatternSwitch`, dann Vormerkung bei anderer Taktart (auch für einen
  nicht laufenden Platz), immer `publishSnapshot`. Vormerken statt Übernehmen richtet sich nach `sectionRuns`
  (UI läuft oder Transportwert `running`). Vormerkungen aus einem Tausch tragen die Pattern-Identität
  (`pendingMetersKeepLengths`); Undo/Redo sichern `intendedMeter(at:)`.
- Server: `URLSession.bytes(for:)`, Status und `Content-Length` vor dem Körper, Bytes beim Empfang gezählt, Abbruch
  über der Grenze. Nur `role == assistant` ohne `tool_calls`/`function_call`. Die Loopback-Ausnahme gilt der
  eingegebenen Adresse; Weiterleitungen werden abgelehnt.

**Ab v1.20.56 (Codex R11):**
- Zahlen nur über `RecipeCompiler.exactInt` (endlich, ganzzahlig, |x| ≤ 10⁹), Oktaven −1…9 vor der Rechnung,
  Brüche über `fraction` (genau ein „/“, keine leeren Teile, Zähler/Nenner 1…128), Steplänge 1/96…128 Sechzehntel.
  Ein Event je Step, Akkordnoten verschieden. Text außerhalb des einen Codeblocks wird ignoriert; doppelte
  JSON-Schlüssel kann `JSONSerialization` nicht melden (letzter gilt), die Anleitung verbietet sie.
- Fingerabdruck `AssistantContext.fingerprint(for:)`: Kanal-ID, Name, Plug-in, Drum-Kennung und beim Pattern-Ziel
  dessen Taktart. Ein Pattern-Ziel ohne Angabe bekommt die Taktart seines Platzes.
- Übernahme: Zustand `adopting`, Ausgang `AssistantAdoptOutcome` genau einmal, nur bei gleicher Generation wirksam.
  Neues Projekt: eigene Rückfrage; nach „Sichern“ nur weiter, wenn danach nichts Neues ungesichert ist; direkt vor
  dem Ersetzen erneut Fingerabdruck. `changed` verwirft die eingefrorene Anfrage.
- Pattern: `SequencerEngine.installPattern(_:meter:at:)` für Übernahme, Undo und Redo. Spielt der Platz, laufen die
  Spuren sofort und die Taktart wird vorgemerkt (E2) ohne Umrechnung langer Steps (`pendingMetersKeepLengths`); im
  Stillstand Tausch unter `withQuiescentTransport`, danach `armExternalStart`; verliert Main den Besitz, gilt „spielt“.
- Prüfung/Vorschau im Hintergrund (`Task.detached`, Ergebnis nur bei gleicher Generation). Prozessstart prüft alle
  `posix_spawn`-Vorbereitungen und `fcntl`, Abbruch und Frist vor dem Start; neue Statusprüfung beendet die alte.
- Grenze (R11-04): verwaltete Einstellungen von Claude Code (z. B. verwaltete Hooks) gelten trotz `--safe-mode`;
  FoF isoliert das Programm nicht auf OS-Ebene. Abo zählt nur bei `subscriptionType` pro/max/team/enterprise.

**Wege ab v1.20.55:** Claude Code (macOS 13+), Codex (`codex exec` mit ChatGPT-Anmeldung aus `codex login
status`, abgeschaltete Funktionen `AssistantCLIAdapter.codexDisabledFeatures`, `--sandbox read-only --ephemeral
--ignore-user-config --ignore-rules`, Antwort aus `--output-last-message`; ab macOS 12), eigener Server
(`AssistantEndpoint.parse`: Basis `…/v1`, HTTPS, HTTP nur 127.0.0.1/::1/localhost, kein Benutzer/Passwort/Query;
`AssistantServer`: flüchtige Sitzung, keine Weiterleitung, keine Zugangsdaten, kein Schlüssel, Systemtext als
`system`-Nachricht, `max_tokens` 8192, Frist 300 s, nur `finish_reason == stop` mit reinem Text, führender
`<think>`-Block entfernt) und Kopieren. Einwilligung je Empfänger (`program|claudeCode`, `program|codex`,
`openAICompatible|<URL>`; Loopback ohne).
`AssistantChildProcess` läuft seit v1.20.54 auf eigenem Thread (im Volllauf lief die Frist in der belegten
globalen Warteschlange ab, bevor das Programm startete).

- **Weg:** `ClaudeCodeAdapter` startet das Programm `claude` des Benutzers (gesucht in festen Pfaden, nie installiert)
  in einem frischen Ordner (0700) mit neu gebauter Umgebung (HOME, USER, LOGNAME, LANG, TMPDIR, PATH), mit
  `-p --safe-mode --tools "" --strict-mcp-config --disable-slash-commands --no-session-persistence` und eigenem
  Systemtext. Vor jedem Senden `claude auth status --json`; nur `authMethod == claude.ai`, `apiProvider ==
  firstParty` und ein Abo zählen, sonst wird nichts gesendet. Eine Frist (180 s) für Status und Lauf;
  `AssistantChildProcess` eigene Prozessgruppe, SIGTERM/SIGKILL bei Abbruch, Ausgaben begrenzt. Nur Hintergrund,
  nie Tick-/Audiopfad. macOS 12: Codex, eigener Server, Kopieren (Claude Code braucht macOS 13).
- **Daten an die KI:** Wunsch, Tempo, Swing, Taktart, Namen der Instrumentenkanäle und ihrer Plug-ins. Keine Pfade,
  keine Klangzustände. Einwilligung einmal je Empfänger (`assistantConsents`, Profil `program|claudeCode`).
- **Rezept v1** (`AssistantGuide`, `RecipeCompiler`): unbekannte Schlüssel, falsche Typen und Bereiche sind Fehler
  mit Pfad, nichts wird still geklemmt. Ausgaben nach exaktem Kanalnamen (eindeutig) oder `midi`. Werte als
  Notenwerte (Steplänge über `RecipeCompiler.stepLength`, Gate in Steps 0,001…8). Pattern-Ziel: genau ein Pattern,
  ohne Tempo/Swing/Song. Die Beispiele der Anleitung werden in den Tests gebaut.
- **Prüfung:** Rezept → `Pattern` → Kodieren → strikter Decoder (`PresetManager.decode` bzw. `Pattern`) → Vorschlag
  mit eingefrorenen Bytes und Kanal-Fingerabdruck. Antwort: genau ein JSON-Objekt, allein oder in genau einem
  Codeblock. Höchstens 3 Anfragen je Wunsch; lokale Ablehnungen (Programm fehlt, nicht angemeldet, kein Abo,
  zu groß) zählen nicht. Wunsch-, Ziel- oder Wegwechsel beendet die Sitzung; Generation verwirft späte Antworten.
- **Übernahme:** nur per Klick und nur bei unverändertem Fingerabdruck. Neues Projekt: Rückfrage bei ungesicherten
  Änderungen, Instrumentenkanäle samt zugehörigen Aux mit aktuellem Zustand (`captureStates`), keine Loop-Kanäle;
  danach ungesichert ohne Datei. Pattern: frische Identitäten (`freshCopy`), Spur n übernimmt die Zeile der Spur n
  des Ziels (sonst eines anderen Patterns, sonst neu), ein Undo-Schritt „KI-Pattern“; im Stillstand folgt die
  Taktanzeige sofort und der Platz wird gewählt.
- **Schreibwege:** Neues Projekt wie Laden (kein Undo, leert den Stapel); Pattern über `installPattern` mit Undo (siehe „Ab v1.20.57“).

## Abspielarten der Loop-Spur (ab v1.20.30)

`LoopPlayMap.map(pos:total:cycle:mode:sliceFrames:amount:seed:)` bildet die drift-gelockte
Zeitposition (`outLock`) auf eine Leseposition ab; `cycle` = absoluter Takt / Loop-Takte. Rein
funktional (Hash aus Durchlauf, Stück, Kanal-Seed) — kein Zustand, keine Zufallszahlen im
Render. Angewandt in `renderExact` (Material und Vorberechnung), nicht in der Echtzeit-
Zeitdehnung (dort vorwärts, bis die Vorberechnung greift). Hüllkurve 48 Frames an versetzten
Stückrändern. Einstellung als Atomics (`configure`), Presetschlüssel `play` optional.
Granular (ab v1.20.31) ist keine Abbildung, sondern ein eigener Weg in `renderExact`: 16 feste
Kornplätze (Start, Alter, Länge, Richtung), alle ¼ Kornlänge ein neues, Hann-Fenster × 0,5.
Tests: `LoopPlayModeTests`, `AudioLoopTests.playModesMapThePlayPosition`, `granularKeepsLevelAndBoundsGrains`.

Slice-Spur (ab v1.20.32): `route(for: .instrument(id))` akzeptiert auch Loop-Kanäle; die
`AUEventQueue` des Loop-Slots ist aktiv. Der Quellknoten des Kanals leert sie vor
`renderOutput` (`render(hostStart:…)`) und gibt jedes Ereignis mit Host-Zeit an
`AudioLoopCore.pushTrigger` (128 feste Plätze, nur derselbe Renderaufruf). Modus `.steps`
rendert über `renderTriggered`: eine laufende und eine ausblendende Stimme, 48 Frames Ein-/
Ausblendung, Stück = (Note − 36) mod Stückzahl, Originaltempo. `setOutput` einer Notenspur auf
einen Loop-Kanal setzt `play.mode = .steps` über `rack.setAudioLoopSettings` (Rack-Schreibweg,
ohne Undo; das Ziel selbst hat Undo wie jede Ausgangswahl). Test:
`sliceTrackTriggersSlices`, `stepTrackRoutesToLoopChannelAsSlices`.

Audiodatei (ab v1.20.33): `AudioLoopFileIO.load` (Main) liest, wandelt auf Stereo und die Rate der
Anlage, legt einen neuen Speicher an (Budget vor Allokation); `importAudioLoopUndoable` tauscht
ihn über `exchangeLoop` ein und registriert denselben versionsgebundenen Undo wie Löschen.
`exchangeLoop` gleicht `settings.bars` an die Taktzahl des neuen Materials an (Kanalvertrag,
kein eigener Undo). `exportWAV` schreibt das Originalmaterial (nicht die Vorberechnung).
Tests: `AudioLoopFileIOTests`.

Verkürzung (ab v1.20.34): `AudioLoopSettings.trim` (Sechzehntel/Sechzehntel je Takt) → Anteil →
Atomic `trimPPMA` (configure). `renderExact` nimmt dann `total` = Anteil × Material und den Ort
aus `bar × barFrames + eF` modulo `total`, Durchlauf = Quotient (für die Abspielarten); Naht
über `LoopPlayMap.envelope`. Vorberechnung skaliert mit (Anteil auf ihre Frames). Slice-Spur und
Echtzeitdehnung ignorieren die Verkürzung. Tests: `trimmedLoopRunsInItsOwnLength`,
`trimSettingsDecodeAndClamp`.

### Loop-Playback-Vertrag (ab v1.20.35, Codex-Prüfung LR-01…LR-10)

- **Besitz:** `LoopPlaybackDSP` (Körner, Slice-Stimmen, Auslöser) wird nur vom Ausgangs-Render
  verändert; Main legt an und belegt vor (`prefault`). `enter(material:mode:)` je Block setzt bei
  Material- oder Artwechsel zurück, `reset()` bei neuer Belegung.
- **Auslöser:** Frame-Offsets der `AUEventQueue` ab Aufrufbeginn (Kettenlatenz dort schon
  abgezogen; `outputAdvance` gilt nur für die Materialposition), stabil nach Offset sortiert,
  Kapazität = `AUEventQueue.pendingCapacity`; Überlauf → Stimme endet am Aufrufende, Zähler
  `triggerOverflows`. Identität Kanal + Ton.
- **Metrik:** `AudioLoopStorage.sixteenthsPerBar` aus Taktlänge und Aufnahmetempo, von der
  Vorberechnung übernommen; Stücklänge = Sechzehntel des Materials.
- **Verkürzung, feste Länge:** `BarClock.Anchor` trägt `pulse` (seit Sitzungsbeginn) und
  `barPulses`; verkürzt: Ort = (Puls mod Länge in Pulsen) / Länge × gekürzte Frames.
- **Dehnung:** Bereich 0,5…2,0 (`stretchRatioRange`); außerhalb schweigt der Loop
  (`tempoOutOfRange`). Echtzeitdehnung: Abspielarten über `gather` (Durchlauf `stCycle` aus dem
  Host-Takt); Granular ohne Stretcher über `renderGranularTimeline`. Verkürzung gilt in der
  Echtzeitdehnung nicht (bis die Vorberechnung greift).
- **Undo:** Ausgangswahl auf Loop-Kanal registriert die Rückschaltung der Abspielart; Import
  stellt Material und Kanaleinstellungen versionsgebunden her.
- **Import:** Hintergrund, Einsetzen auf Main nur bei unverändertem, ruhendem Material;
  Arbeitspuffer vorher reserviert.
Tests: `LoopPlaybackContractTests`.

### Nachprüfung 2 (ab v1.20.38, Codex R2-01…R2-10)

- **Aufnahmerevisionen:** `AudioLoopController.setRecording(true)` bindet bei vorhandenem Material
  eine Kopie (Budget vorher); veröffentlichtes Material wird danach nie mehr beschrieben. Der Kern
  zählt geschriebene Aufnahmen (`takeSerial`); Main meldet je Anstieg `loopTakeFinished(before:
  after:)`, die Engine registriert einen Austausch (Identität). Abbruch ohne Schreiben bindet
  `before` zurück. Historientiefe = Loop-Speicherbudget.
- **Import:** Einsetzen nur bei gleicher Materialidentität und Ausgaberate wie beim Start.
- **Feste Länge:** `BarClock.Anchor.pulseTicks` (Tempo am Taktbeginn); verkürzt: Länge =
  Sechzehntel × `sixteenthFrames` des gespielten Speichers, Ort = (Puls mod Länge) mit echter
  Pulsdauer; Dehnung verkürzter Loops nur nach Tempo (Taktart des Materials) in `stretchRatio`
  und der Vorberechnung; `materialPosition`/`gather`/Granular verwenden dieselbe Länge.
  `LoopPlaybackDSP.enter(…variant:)` meldet Wechsel → Stretcher neu (`stCursor = -1`).
- **Learn:** `LearnKeyRing` (Keyboard-Port als einziger Produzent, Main über
  `DispatchSourceUserDataOr`), Ereignisse mit Quelle (Verbindungskontext), Kanal und
  `learnGeneration`; Engine zählt je (Quelle, Kanal, Ton), bindet das Ziel an Pattern/Spur.
- **Effekttransfer:** `transact` lädt neue Instanzen (Warten über `effectLoadWaiters`, vor dem
  Laden registriert) und entfernt Originale erst bei Erfolg aller, sonst die neuen.
Tests: `LoopHeaderAndLearnTests`, `AudioLoopTests.takeSerialCountsOnlyWrittenTakes`,
`LoopPlaybackContractTests.trimKeepsFixedMusicalLengthAcrossMeterChange`.

### Nachprüfung 3 (ab v1.20.39, Codex R3-01…R3-10)

- **Blockparameter:** `renderBlock` liest Art, Verkürzung, Stück und Stärke einmal in `bp`;
  `renderExact`, `stretchRatio`, `materialPosition`, `gather`, Granular und Stretcher lesen nur
  `bp`. `gather` begrenzt den Startpunkt zusätzlich.
- **Durchlauf/Zeit verkürzt:** `materialPosition` liefert (Ort, Durchlauf) aus derselben Lage;
  `renderExact` nimmt bei vorhandenem HostSync die Viertel am Blockanfang/-ende (stückweise nach
  Tempoveröffentlichungen), sonst die Pulsdauer des Taktankers.
- **Take-Abschluss:** `AudioLoopController.settleTake` ist der einzige Abschluss; aufgerufen vor
  `setRecording`, `undo`, `clear`, `exchange`, `put`, `copyMaterial`, vor Dokument-Undo/Redo
  (`NSUndoManagerWillUndo/RedoChange`, nur Main) und von der Anzeige-Abfrage. Watch trägt Slot
  und Belegungsepoche; `vacate` verwirft. Abbruch ohne Schreiben: `before` binden,
  `restorePassUndo`.
- **UNDO-Taste:** letzter Durchlauf der zuletzt aufgenommenen Fassung, solange sie gebunden ist;
  Materialtausch schaltet sie ab.
- **Learn:** `LearnKeyRing` als gebundene MPMC-Warteschlange (Vyukov, Sequenz je Platz, CAS auf
  den Kopf); Überlauf → `abort` (alles Anstehende verworfen) → neue Generation; Panik nach
  Generation geprüft; Quellenwechsel → neue Generation. Abruf begrenzt auf eine Füllung je Weckung.
- **Effekttransfer:** `EffectTransfer` besitzt die neuen Tokens bis zu genau einem Abschluss;
  Fehlschlag, Entfernen einer neuen Instanz oder Kanalabbau → Abbruch; vor dem Commit Prüfung
  aller neuen Instanzen.
- **Mithören (bis v1.20.39, ersetzt):** Sollwert = Eingangsblock + Ausgangsblock + 32; beim Start/grobem Überschuss
  `AudioSampleRing.skip(keepingFrames:)` und 64 Frames Einblenden.
Tests: `LoopTakeTransactionTests`, `LoopHeaderAndLearnTests`,
`AudioLoopStretchTests.trimAndModeChangesWhileStretchingNeverTrap`,
`AudioLoopDriftTests.monitorStartsWithMinimalDelay`.

**v1.20.40 Mithören (ab v1.20.41 max statt Summe, ab v1.20.44 siehe unten):** Vorrat = `inMaxBlock` + größter Ausgangsaufruf (`outMaxCall`) + `monExtra`
(Start 64, +256 je Leerlaufen, höchstens 4096, Render-Thread); Stau erst über Vorrat +
`inMaxBlock` + max(4 × Ausgang, 2048). Sprung: Interpolation neu, 64 Frames Überblendung vom
letzten Ausgabewert. Diagnose `recResyncs`/`recSkipped`/`monSkips`/`monExtra`.
Test `monitorWithLargeInputPacketsDoesNotClick`.

### Audio-Zeitachse (ab v1.20.41)

- **DeviceClock** (`Engine/AudioLoop/DeviceClock.swift`): DLL 2. Ordnung (Adriaensen) je
  Callback-Ort (Eingangs-Senke, Loop-Quelle), Bandbreite 0,25 Hz, Ratengrenze ±1 %; Reset bei
  Lücke in `mSampleTime` oder > 2 ms Abweichung. Kern bekommt geglättete Hostzeit und Rate.
- **Aufnahme:** `record` schreibt alle ganzen Positionen in (vorige Lage, jetzige Lage] mit
  linearer Interpolation; Neuansatz bei Lücke ≥ `recordJumpFrames` (64) oder Rückschritt ≥ 1
  (Zähler `recResyncs`, Einblenden); kleiner Rückschritt < 1 wird übergangen.
- **Wiedergabe:** `ChaseIndex` — Totband [0, 1) Frame ganzzahlig; außerhalb Korrektur mit
  Zeitkonstante 1000 Frames, höchstens 0,1 % je Frame; Bruchteil linear gelesen (nur Vorwärts);
  Neuansatz ab 192 Frames (`driftSlips`).
- **Puffergröße:** `AudioDevices.applyIOBuffer` (im Gerätebereich), angewandt bei jedem Start der
  Ausgabe-Engine (`AudioGraph.start`) und der Eingangs-Engine; Einstellung `audioIOBufferFrames`.
Tests: `AudioLoopDriftTests` (ChaseIndex, DeviceClock, Aufnahme/Wiedergabe unter Drift).

### Codex-Prüfung 5 (ab v1.20.44, R5-01…R5-08)

- **Geräteuhr stetig (R5-02):** `DeviceClock.smooth` liefert `Mapping(host, ticksPerFrame,
  discontinuity)`. Blockbeginn = vorhergesagtes Ende des vorigen Blocks; Phasenkorrektur
  √2·ω·e geht in die Steigung des laufenden Blocks (ω je Blocklänge). Aufeinanderfolgende
  Blöcke grenzen lückenlos aneinander. Ungültige Werte (Rate, Hostzeit, Sample-Zähler) setzen
  neu auf; `discontinuity` geht an `consumeInput` (Aufnahme interpoliert nicht über die Lücke)
  und `renderOutput` (Lesepunkt neu). Zähler `inClockResets`/`outClockResets`.
- **Durchlaufnaht (R5-01):** `record` teilt das Interpolationsintervall am Taktbeginn: Positionen
  davor schreibt der alte Durchlauf (seine Undo-Epoche, Ausblenden beim Beenden), dann wechselt
  der Zustand (neuer Durchlauf, Ende, Beginn), danach die Positionen ab dem Taktbeginn.
  `passWrote` wird beim Schreiben selbst gesetzt, nicht am Blockende. Schreibbudget je Block
  `2n + recordJumpFrames`, zusätzlich zum Kopierbudget. Schreiben über `recPut`/`recSpan`
  (Methoden mit `inout RecordBudget`, keine eingefangenen lokalen Funktionen — im Debug-Build
  sonst Boxen und 3× Renderkosten).
- **Taktanker (R5-03):** Liegt ein Frame hinter dem Materialtakt, bevor der nächste Anker da
  ist, rechnet Aufnahme und Wiedergabe fortlaufend im nächsten Takt weiter (höchstens ein
  Takt). Kommt der Anker später als die fortlaufende Lage (Rückschritt < `recordJumpFrames`),
  hält die Aufnahme die Lage, bis der Eingang sie überholt (`recHeld`); früher → die
  Interpolation füllt. Diagnose: `recGap`, `recHeld`, `barJumpMax` (größte Abweichung eines
  Taktbeginns von der fortlaufenden Lage je Probe), `tick.lateTicks`/`reanchors`/`maxWakeMs`
  (`ClockSource.reanchorCount`).
- **Puffergröße (R5-04):** `InstrumentRack.setIOBuffer(_:transportRunning:)` nur bei stehendem
  Transport: Ausgabe- und Eingangs-Engine anhalten, Wert setzen und zurücklesen, neu starten,
  `onOutputConfigChange` (Vorlauf), Latenzen neu. „Gerät“ stellt den Wert vor der ersten
  Änderung durch FoF wieder her. Anzeige zeigt die vom Gerät bestätigte Größe und echte Rate.
- **Lesepunkt (R5-05):** Bruchteil in allen Abspielarten außer Granular: Nachbar = Leseposition
  des nächsten Zeitframes, nur wenn sie anschließt (±1). Durchlaufnummer zum Lesepunkt, nicht
  zur Idealposition. Neue Länge oder Abspielart setzt den Lesepunkt neu.
- **Mithören (R5-06):** Startgatter `monPrimed`: erst lesen, wenn die Reserve (in
  Eingangsframes: max(Eingangspaket, Ausgangsaufruf × Ratenverhältnis) + `monExtra`) im Ring
  liegt; vorher Stille mit Ausblenden. Leerlauf blendet vom letzten echten Wert aus und füllt
  neu; fehlende Frames in `monUnderrun`. `monExtra` geht nach 6000 sauberen Blöcken einen
  Schritt zurück.
- **Latenz (R5-07):** Eingangslatenz über Sekunden in Frames der Ausgangsrate umgerechnet.
- **Effekt-Ablage (R5-08):** Nutzlast strikt (`fofx|Kanal|Platz|Instanz`, Instanz Pflicht);
  Zielplatz beim Ablegen festgehalten (`expectedTarget`), geänderter Platz → kein Transfer.
Tests: `AudioTimelineTests`.

### MIDI je Renderblock (ab v1.20.45)

Anlass: iMac 2026-11-22, live Keyboard zum laufenden Sequencer — `AUHostingServiceXPC` stürzte
zweimal in `MIDI::EventList::PacketReader::read` (AUv2-Übersetzer, `handleMIDIEventList`) ab;
Instrumente grau, stumm. Ursache nicht belegt; Annahme: zu viele Ereignisse in einem Block.
- `AUEventQueue.render` gibt höchstens `maxMIDIPerBlock` (128) MIDI-Ereignisse je Block aus;
  der Rest bleibt in Reihenfolge in der Warteliste (Offset 0 im nächsten Block). Parameter
  zählen nicht mit. Zähler `deferredMIDI`.
- Live-Ring: Tonhöhenrad, Kanal-/Tastendruck und Regler (außer Pedal 64 und 120–127) ersetzen
  einen noch nicht ausgegebenen Wert derselben Art, solange keine Note dazwischen liegt (letzte
  32 Einträge). Zähler `coalesced`. Diagnose `midiDeferred`, `liveThinned` je Kanal.
- `scheduleMIDIEventBlock` mit genauer Länge: C0/D0 zwei Bytes, sonst drei.
Tests: `AUEventBudgetTests`.

**Ab v1.20.46 (Codex R6-01…R6-03, R6-04, R6-05):**
- Budget `emitBudget` je Warteschlange: AU-Instrumente `maxMIDIPerBlock` (gesetzt in
  `installInstrumentObserver`), Slice-Quellen unbegrenzt. Gezählt werden Scheduler-Aufrufe nach
  der Drum-Expansion (`drumCost`: One-Shot-Off 0, Sperrgruppen-On 1 + Gruppengröße); erst
  Fälligkeit und Veraltung, dann Budget; ein Bündel wird nie geteilt. Abschlüsse
  (`isRelease`: Note-Off, CC 64–69 aus, 120–127) gehen immer hinaus; ein Off überholt ein im
  selben Block verschobenes On derselben Taste (`dropDeferredOn`: das On entfällt). Messung
  `peakEmits`/`peakFrames` je Probe.
- Ausdünnen nur für Live-Ereignisse (`AUEvent.isLive`) der Arten Tonhöhenrad, Kanal-/
  Tastendruck, CC 1/2/11, gleicher Status samt Kanal und gleiche Taste/Regler; jedes andere
  Ereignis ist eine Barriere.
- `LiveKeys`: abgewiesenes Note-Off bleibt als ausstehend vermerkt (negativer `held`) und wird
  bei jeder folgenden Nachricht erneut gesendet.
- Aufnahme: Zustandswechsel (Beginn, Durchlauf, Ende) nur am veröffentlichten Anker; liegt die
  Fortrechnung schon im nächsten Takt und wäre dort ein Wechsel fällig, hält die Aufnahme
  (`recHeld`). Lage und Sample des Bezugs werden nur gemeinsam fortgeschrieben.
  `barJumpMax` aus echten Hostzeiten aufeinanderfolgender Anker.
- Puffergröße: `SequencerEngine.setIOBuffer` unter `withQuiescentTransport`; `applyIOBuffer`
  wartet bis 200 ms auf den Istwert, speichert Status/Bestätigung (`lastIOBufferResult`,
  Diagnose `ioBuffer`); Ursprungswert je Geräte-UID in den Einstellungen.
Tests: `AUEventBudgetTests`, `AudioTimelineTests.takeStartsAndEndsAtThePublishedAnchor`.

**Ab v1.20.47 (Codex R7):** Die Obergrenze je Block ist **entfernt** (`emitBudget`,
`drumCost`, `isRelease`, `dropDeferredOn`): sie beruhte auf einer unbelegten Vermutung und
vertauschte Noten-/Pedalzustände. Alles Fällige geht vollständig und in Reihenfolge hinaus.
Bleiben: genaue Länge (C0/D0), Ausdünnen der Live-Spielhilfen, Messung `peakEmits` (alle
Scheduler-Aufrufe einschließlich Parameter und Drum-Expansion, `emitDrum` liefert die Zahl)
und `peakFrames` (jeder Block).
- Live-Abschlüsse garantiert: `LiveKeys` merkt sich je Taste Slot **und** Belegung (`heldEpoch`)
  und schickt Off/Pedal aus/Tonhöhe Mitte mit dieser Belegung (`pushLive(epoch:)`). Ist der
  Live-Ring voll, vermerkt die Warteschlange den Abschluss (`markLiveRelease`/`…PedalOff`/
  `…BendCenter`: Bitmasken, fetch-or, an die Belegung gebunden); der Render-Durchlauf gibt sie
  nach allem Wartenden des Blocks aus (`emitLiveReleases`, exchange) — ohne weitere
  Keyboard-Nachricht, nie an eine neue Belegung.
- Puffergröße: `AudioDevices.requestedIOBuffer` überlagert die gespeicherte Wahl während der
  Umstellung; `InstrumentRack.setIOBuffer(_:done:)` prüft den Istwert ohne Warten auf Main
  (15 × 20 ms, Auftragsnummer), speichert die Wahl erst bei Bestätigung, löscht den
  Ursprungswert („Gerät“) erst nach bestätigter Rückstellung. Abgewiesen (Transport) →
  `done(nil, false)`, nichts gespeichert.
- Aufnahme: mehr als ein Takt ohne Anker oder Rücksprung des Takts beendet eine laufende
  Aufnahme (`recAborts`); Loopgrenze über `bar / bars` (auch bei übersprungenem Anker).
- Pegelanzeigen: Zähler `meters` je Probe (`created`, `resumed`, `cleared`, `layouts`,
  `windowMoves`, `maxTickGapMs`) zur Ursachensuche „fallen kurz auf null“ (nur Anzeige).
Tests: `AUEventBudgetTests`, `AudioTimelineTests.takeEndsWhenBarAnchorsStop`.

**Ab v1.20.48 (Codex R8-01…03):** Die Bitmasken für abgewiesene Live-Abschlüsse sind ersetzt
durch einen **Vorrat im Live-Ring** (`liveRingCapacity` 512, `liveReleaseReserve` 136):
Anschläge und Regler werden nur angenommen, solange der Vorrat frei bleibt
(`AUEventRing.push(keepFree:)`); Abschlüsse dürfen ihn nutzen. Je gehaltener Taste steht höchstens
ein Abschluss aus, dazu Pedal und Tonhöhe (≤ 130) — ein Abschluss findet immer Platz, steht in
Reihenfolge hinter seinem Anschlag, trägt dessen Belegung (`pushLive(epoch:release:)`) und
läuft durch denselben Drum-/One-Shot-Weg. Physisches Pedal-Aus (CC64 < 64) und Tonhöhe Mitte
sind Abschlüsse an die Belegung, an der Pedal/Rad betätigt wurden; der Zustand wird nur nach
angenommenem Push gesetzt. Rest-Zähler `LiveKeys.releaseRejected` (soll 0 bleiben).

**Pegelanzeigen (v1.20.48):** Ursache „fallen kurz auf null“ laut Diagnose: SwiftUI nimmt die
Anzeige-Ansichten bei Mausbewegungen bis 20× je Viertelsekunde kurz aus dem Fenster
(`windowMoves` = `resumed`, `created` 0); jedes Wiedereinhängen setzte die Ballistik zurück.
Jetzt: zurück ins selbe Fenster binnen 0,5 s → `MeterTicker.add(_:resume: false)`, der Stand
bleibt. Gilt für Kanal- und Eingangspegel. Test `MeterLayerTests.briefRehostingKeepsTheLevel`,
`LiveKeysTests.releasesUseTheReserveInOrder`, `…releaseDoesNotReachANewOccupant`.

**Ab v1.20.49 (Codex R8-04, R8-05):**
- Take an die Transportsitzung gebunden: `BarClock.Window.session` (zählt mit jeder
  `beginSession`); Beginn merkt `recSession`, eine andere Sitzung beendet den Take vor dem
  ersten Frame der neuen (`recAborts`). Take-Beleg `takeWrote` über den ganzen Take, getrennt
  vom Durchlauf-Undo (`passWrote`).
- Puffergröße: Auftrag gebunden an die Geräte (Ausgang des Graphen und laufender Eingang,
  gemeinsames Gerät einmal, UIDs); `requestedIOBuffer` gilt nur für diese UIDs
  (`preferredIOBuffer(for:)`); ohne Graph wird der Ausgang direkt gesetzt. Bestätigt erst,
  wenn alle Geräte ihren Zielwert melden; Ausgangswechsel während der Prüfung → verworfen,
  nichts gespeichert; „Gerät“ vergisst Ursprungswerte aller beteiligten Geräte erst danach.
Test `AudioTimelineTests.newSessionEndsTheTake`.

**Ab v1.20.50 (Codex R9-01, R9-02, R9-04):**
- Live-Push meldet `LivePush` (`accepted`/`ignored`/`full`); Besitz (gehaltene Taste, Pedal,
  Rad) entsteht nur bei `accepted` — abgeschaltetes Instrument oder fremde Belegung erzeugen
  keinen Scheinbesitz, die Vorratsschranke gilt damit. Zähler `liveReleaseRejected` in der
  Diagnose (`tick`-Zeile, soll 0 bleiben).
- `BarClock`-Sitzung als Seqlock: `beginSession` ungerade während des Umbaus; `window()` gilt nur
  bei gleicher gerader Nummer vor und nach dem Ankerlesen, sonst `unstable` → der Eingangsblock
  ändert keinen Zustand. Abweichende Eingangsrate beendet einen laufenden Take über
  `finishRecording` (Take-Beleg bleibt).
- `MeterTicker`: Neustart nach weniger als 0,5 s Stillstand setzt die Anzeigen nicht zurück
  (alle Anzeigen gleichzeitig umgehängt).
- Gegenprobe: `newSessionEndsTheTake` scheitert ohne Sitzungsvergleich (erster Frame der neuen
  Sitzung im selben Takt). Test `LiveKeysTests.inactiveQueueCreatesNoOwnership`.

**Puffergröße ab v1.20.53 (ersetzt den Pufferauftrag aus v1.20.47…51; Codex R10-02/03,
Entscheidung Stephan 2026-11-22):** Kein Bestätigungsauftrag, keine Rückstellautomatik. Die Wahl
wird gespeichert und im Stillstand (`withQuiescentTransport`) einmal angewendet: Engines
anhalten, Ausgang setzen (Graph oder ohne Graph das Systemgerät), Eingang beim eigenen Start,
neu starten. Maßgeblich ist danach allein der **Istwert**: `IOBufferWatch` lauscht auf
`kAudioDevicePropertyBufferFrameSize` der aktiven Geräte (Ausgang, Eingang); jede Änderung —
auch eine spät übernommene — führt über `ioBufferObserved` zu neuem Clock-Vorlauf
(`onOutputConfigChange`) und neuer Anzeige (`InstrumentRack.ioBufferDidChange`). Die
beobachteten Geräte werden nach jedem Graphstart/-umbau und Gerätewechsel nachgeführt.
„Gerät“ stellt den Ursprungswert je UID her; er bleibt gespeichert. Damit entfallen
`requestedIOBuffer`, `IOBufferJob` und das Überholen von Aufträgen.

*Historisch —* **Pufferauftrag ab v1.20.51 (Codex R9-03):** Entscheidung als reiner Wert
`AudioDevices.IOBufferJob` — gebunden an den aktiven Satz (Ausgang, Eingang; gemeinsames Gerät
einmal) mit ID, UID und Nennrate; Gerät ohne UID → `unbound`, nichts geändert. Jede Rückfrage
(20 ms, höchstens 15) vergleicht den aktiven Satz neu: anderes Gerät in einer Richtung oder
Ratenwechsel bei gleicher UID → `superseded`; bestätigt nur, wenn jedes Gerät seinen Zielwert
meldet; sonst nach Ablauf `failed`. Je Gerät genau eine Aktion (Graph setzt seinen Ausgang,
ohne Graph direkt; Eingang beim eigenen Start). Bei `failed`/Gerätewechsel gehen die noch
vorhandenen Geräte des Auftrags auf die gespeicherte Wahl zurück (keine verspätete HAL-Übernahme
bleibt stehen). Ein neuer Auftrag meldet den alten ausdrücklich als überholt
(`done(nil, false)`). Staging-Regel: Der Transport darf während der Rückfrage starten; Vorlauf
und Anzeige folgen dem Istwert bei Abschluss (`onOutputConfigChange`). Tests `IOBufferJobTests`.

**AU-Adaptergrenzen ab v1.20.52 (Codex R6-08):** Render-Observer von Instrument und Effekt
stellen bei `frameCount == 0` nichts zu und verbrauchen nichts (`zeroBlocks`). Offsets relativ
zu `AUEventSampleTimeImmediate` bleiben < 4096 (`AUEventQueue.immediateOffset`, größere auf
4095, `offsetClamped`). Beide Zähler je Kanal in der Diagnose. Offen: Zyklusbesitz bei
überlappenden Pre-Callbacks (nur gemessen, `overlaps`).
Bezifferter Rückfall: nur Blöcke > 4096 Frames sind betroffen (die Auswahl reicht bis 1024);
dort fallen Ereignisse ab Frame 4096 auf 4095 — bei 8192 Frames/48 kHz bis 85 ms zu früh.
Ab v1.20.53 zählen auch die Effekt-Warteschlangen (`fxZeroBlocks`, `fxOffsetClamped`).

**Live-Zulassung ab v1.20.53 (Codex R10-01):** `pushLiveResult` und `push` lesen erst die
Generation, dann „aktiv“, dann die Belegung. Main schaltet immer ab mit `setActive(false)` vor
`invalidate()` (auch beim Ein/Aus-Feld). Sieht ein Produzent noch „aktiv“, ist seine
Generation die alte — sein Ereignis fällt im Render weg; ein Anschlag nach dem Ausschalten
erklingt nie. Alle-Noten-aus beim Ausschalten über `pushPanic` (an der Sperre vorbei, neue
Generation). Gehaltene Abschlüsse sind an die Belegung gebunden: nach Panik bei gleicher
Belegung kann ein Off noch ankommen — harmlos (Note ist bereits aus). Test
`LiveKeysTests.noteDuringDisableDoesNotSoundAfterPanic` (Haken `_afterLiveGenerationLoaded`).

## Spurfarbe und Wellenform (ab v1.20.28)

Spurfarbe: ein Menüeintrag öffnet `TrackColorPalette` (NSPanel an der Maus, 16 Felder + Farbrad,
Schreibweg `setTrackColor` mit Undo). Grund: macOS 12 zeigt in SwiftUI-Menüs keine Symbole.
Wellenform der Loop-Spur: Abschnittszahl = Bildpunktbreite der Anzeige (`setWantedBuckets`,
100…4096); Änderung stößt `kickDisplays` an.

## Mithören: Taktbrücke mit veränderlicher Leserate (ab v1.20.27)

`AudioLoopCore.readMonitor`: Ausgang liest den Mithör-Ring mit Schrittweite
`Eingangsrate/Ausgangsrate × (1 + Korrektur)` und interpoliert linear (Vorgängerframe gemerkt).
Korrektur = PI auf gemittelten Füllstand minus Sollwert (`monitorKp` 1e-5, `monitorKi` 1e-9,
±1 %). Sollwert nach 200 Blöcken = max(Mittel, größter Eingangsblock + Ausgangsblock + 64).
Notgrenze `monitorMaxDepth` 8192. Kein Verwerfen/Wiederholen einzelner Frames mehr (bis
v1.20.26, iMac knarzte: Korrektur in jedem Block). Diagnose `monCorrPPM`/`monFill`/`inFrames`/
`outFrames`. Tests: `AudioLoopDriftTests.monitorFillLevelIsRegulated`, `monitorKeepsRampSmooth`.
`LiveKeys` hält das Rack (`owner`); `MIDIManager.deinit` ruft `cleanup`.

## Ohne Sandbox (ab v1.20.26)

Entscheidung Stephan 22.11.2026. Die Sandbox-Ausnahme `temporary-exception.audio-unit-host`
löste je neuer Version (Code-Hash, `com.apple.audio.SandboxHelper`) den Systemdialog
„Sicherheitseinstellungen senken“ aus; ohne sie lädt in der Sandbox ein nicht sandbox-sicheres
Plug-in (Odin2) gar nicht. FoF läuft deshalb ohne Sandbox (`ENABLE_APP_SANDBOX = NO`,
Entitlement nur `device.audio-input`, gehärtete Laufzeit bleibt). Plug-ins weiter nur
out-of-process (`PluginLifecycle.instantiate`). `SandboxMigration.run()` in `VintageSequencerApp.init`
übernimmt einmalig Einstellungen und Notizen aus dem Container. Lesezeichen nur über `Bookmarks`
(mit Sicherheitsbereich, sonst einfach). Testhost schreibt seither in die echten Einstellungen
und nach `/tmp` bzw. `NSTemporaryDirectory()` außerhalb des Containers.

## Nur Sichtbares bauen, Laufanzeigen auf Ebenen (ab v1.20.10)

Codex-Review `.agent_handoff/latest_codex_review_lane_hosting.md` (LH-01…06).

- **Kein Bildtakt im Fenstergraphen.** Eine `TimelineView` (oder Animation mit Bildtakt) im
  Hauptfenster löst je Bild den Layout-/Render-Durchlauf des ganzen Fensters aus; ein
  eingebettetes `NSHostingView` koppelt über sein Layout ebenfalls ans Fenster. Laufende
  Anzeigen (Pegel, Position, Loop-Eingang, Loop-Wiedergabeort) sind Ebenen am `MeterTicker`
  und schreiben nur bei geändertem Pixel-/Textstand; Blinken ist eine CA-Animation. Neue
  Laufanzeigen folgen diesem Muster.
- **Faule Spurliste** (`LazyVStack`). Nichts Globales darf aus gezeichneten Zeilen kommen:
  Lane-Topologie (Scrollbreite) aus dem Modell (`LaneShapes.of`; Struktur/Patternwechsel über
  `MainView`, Inhalt/Einklappen über `SequencerEngine.scheduleLaneShapes`). `TrackDragState`:
  Zeilen ohne Rahmen liegen vor der ersten bzw. hinter der letzten gebauten; Höhen zuletzt
  gemessen, sonst geschätzt. Zustand weggescrollter Zeilen (Koordinator, Auswahl) ist nicht
  garantiert erhalten.
- **Sichtbare Steps** (`StepWindow`): Lage von Step i = `(slot · i).rounded(.toNearestOrEven)`
  wie `distributedStepWidth`; Platzhalter halten die Breite; Ausschnitt in Blöcken zu 8 plus
  ein Block Rand; aktive Zellen (Edit-Card, Drag-Quelle) bleiben gebaut.
- **LED-Zustellung** höchstens alle 16 ms (bis zu ~16 ms später als fällig, nur Anzeige);
  `cancelPending` setzt die Drossel zurück.
- **Vielfach wiederholte Zellen zeichnen, nicht zusammensetzen** (ab v1.20.11): SwiftUI platziert
  bei Scroll/Zoom jede Teilansicht neu; die Step-Taste ist deshalb ein `Canvas` (`StepFace`) aus
  einem reinen Wertetyp (`StepFaceModel`). Änderungen am Aussehen gehen in `StepFace.draw` und
  `StepFaceReference` gleichzeitig, bis die Vorlage entfernt wird; `StepFaceTests` hält beide
  gleich. Messung 32×64 (Debug): Scrollbild 11 ms, Zoombild 59 ms.
- **Mixer-Kanalzüge mit Vergleichsgrenze** (ab v1.20.13): `MixerContent` beobachtet das Rack
  und reicht jedem `ChannelStrip` dessen Zustand als Werte; der Zug ist `Equatable` und läuft nur
  bei eigener Änderung neu. Liest ein Kanalzug künftig weiteren Rack-Zustand im eigenen `body`,
  gehört der Wert in die Eingänge und in `==` — sonst zieht die Anzeige nicht nach
  (`MixerObservationTests`). Anzeigen lesen die Ausgangsrate über `outputSampleRate`
  (gemerkt), Verdrahtung über `mixFormat` (frisch).
- **Tastenreihe je Lane** (ab v1.20.14): `StepGridView` zeichnet die sichtbaren Tasten in
  einem `StepRowCanvas` (Werte `StepRowCell`, `.equatable()`); Bild je Taste aus
  `StepFaceModel.make`. Der laufende Step ist eine eigene `StepButtonView` darüber, gebaut von
  `PlayheadReader` (beobachtet nur den Playhead der Spur). Eingaben: eine `DragGesture`
  (Mindestweg 0) je Lane; unter 8 pt = Klick auf `stepIndex(at:)`, sonst Step-Sitzung, wenn
  der Startpunkt auf einer Taste liegt, sonst Rubber-Band. Sekundärklick weiter über
  `SecondaryClickCatcher`. Neue Tastenzustände gehören in `StepFaceModel`/`StepRowCell`, neue
  Tastenbedienung in `StepGridView.tap`/`stepDragChanged` — nicht als Ansicht je Taste.
  Ab v1.20.16: Ziel beim Drücken (`LanePress.start/step`, neuer Startpunkt = neuer Druck), Klick
  nur bei Loslassen auf derselben Taste, über der Reihe nur `StepPlayheadLED` (+ Pad-Fortschritt),
  `onDisappear` bricht die eigene Sitzung ab. CC-Doppelklick = `NSEvent.clickCount` beim Drücken.
- **Step-Markierung** (ab v1.20.17): Die Menge lebt im `StepGridCoordinator` der Zeile;
  `StepSelectionState` (an der Engine, als EnvironmentObject) kennt nur Spur und Zahl und hält
  höchstens eine Spur markiert (`report` leert die vorige). Leser: `StepSelectionStatus`
  (Statusleiste) und `StepSelectionCommands` (einzige Stelle der Kürzel ⌘A/⌘C/⌘V/⌫/⌘I/⎋, einmal
  je Fenster). Zeilen beobachten den Zustand nicht, sie melden (`connectSelection`, `touch`).
  Ist ein `NSText` Ersthelfer, gehen ⌘A/⌘C/⌘V/⌫ an ihn. Keine Kürzel je Zeile einführen.
  Ab v1.20.18: berührte Spur (`LaneFocus`, nur Step-Spuren) als Rahmen über das Blatt
  `LaneFocusRing`; nur dieses Blatt beobachtet den Fokus.
- **Breite langer Steps** (ab v1.20.24): `LaneData.widthMode` — 0 Auto, −1 zeitgetreu
  (`displayNumerator/Denominator` = Steplänge), −2 halb (Nenner × 2), 1…8 fest (nur ältere
  Dateien). „Gruppe“ fällt immer auf Auto (eine Breite je Spur, `StepWindow` setzt gleiche Slots
  voraus). `longStepLines` rechnet in gebrochenen Slots.
- **Playhead als Anschlag** (ab v1.20.19, Codex R15-06): `TrackPlayhead.hit` (Step, Beginn =
  Tick-Hostzeit des Ereignisses, Nummer). `PlayheadReader` liefert den Anschlag; Fortschritt langer
  Steps hängt an `.id(hit.generation)` und rechnet ab `hit.start`; animiert wird nur
  die Streckung einer Core-Animation-Ebene (`PadProgressNSView`, ab v1.20.23; vorher
  `scaleEffect` mit `withAnimation`, unter macOS 12 lief die Lage mit). SwiftUI animiert am
  Balken nichts. Ab v1.20.25: Inhalte mit mehreren Ansichten in einem Overlay immer in einem
  ausdrücklichen `ZStack(alignment:)` — macOS 12 stapelte LED und Balken sonst senkrecht und
  mittig (Balken 1,5 Steps versetzt). Balken nur
  ab einem Takt Steplänge (`PadProgressBar.shows`, ab v1.20.22). `set` ohne Beginn veröffentlicht
  nur bei anderem Step.
- **Bedienungshilfe der Reihen** (ab v1.20.19, Codex R15-04): `LaneA11yElements` über der
  Zeichnung, nur bei `accessibilityVoiceOverEnabled` (Tests: `laneAccessibilityForced`). Inhalte aus
  denselben Zellen wie die Zeichnung (`LaneA11yItem.steps/knobs`); Aktionen über die normalen
  Schreibwege (`toggleActive`, `transpose`, `setKnob`). Neue Zellzustände dort mit eintragen.
- **CC-Knopfreihe** (ab v1.20.15): `CCLaneBodyView` zeichnet den sichtbaren Ausschnitt
  (`StepWindow` über `stepLengthNumerator/Denominator`) in `CCKnobRowCanvas`; Lage der Teile in
  `CCKnobLayout` (Trefferkreis = Bogenring wie `.contentShape(Circle())` in `KnobView`). Drehen
  schreibt live ohne Undo wie bisher (`setKnob`). `KnobView` bleibt für Einzelknöpfe (Edit-Card,
  Transport); deren Kappe `KnobFace` ist ein Canvas (Vergleich `KnobFaceReference`).
- **Plug-in-Latenzen** (ab v1.20.15): `updateRouteLatencies` liest jede Einheit höchstens einmal
  je Durchlauf (`passLatencies`); außerhalb eines Durchlaufs frisch. Out-of-process kostet eine
  Abfrage ~40 µs (XPC).
- Zurückgestellt (LH-01): Spurinhalt in eigener AppKit-Clip-Ebene. Nach v1.20.11 liegt das
  Scrollbild unter einem Bildtakt; erst bei neuem Messbefund wieder aufnehmen.

## Zeilen beobachten die Engine nicht (ab v1.20.8)

Codex GUI-P04 / IR-01–IR-04 (`.agent_handoff/latest_codex_review_insert_rerender.md`).

- Wiederholte Views der Spurzeile (`TrackRowView`, `TrackHeaderView`, `StepGridView`,
  `CCLaneBodyView`, `CCLaneHeaderView`, `CornerHandlesView`, `StretchHandleView`,
  `TrackRowChrome`, `AudioLoopRowView`, `StepButtonView`) holen die
  Engine über `@Environment(\.sequencerEngine)` — nur für Aktionen und stille Lesungen, nie als
  Abhängigkeit. Reaktive Darstellungswerte kommen aus dem TrackViewModel, schmalen Zuständen
  oder Umgebungswerten (`\.projectMeter` aus `MainView`). Neue Zeilen-Views dürfen kein
  `@EnvironmentObject engine` einführen; Tests, die Zeilen ohne `MainView` hosten, setzen
  `\.sequencerEngine` selbst (sonst klare `fatalError`-Meldung).
- `MainView` baut die Zeilen bei Engine-Signalen neu; `TrackRowView: Equatable` + `.equatable()`
  ist die Vergleichsgrenze. Verglichen werden nur Werte, die die Zeile wirklich zeigt
  (ViewModel-Identität, Index, letzte/einzige Spur) — nicht die Spurzahl, sonst läuft beim
  Anhängen jede Zeile.
- Publizierte Zustände, die jede Taste beobachtet (`MIDILearnState`), werden nur bei echter
  Änderung geschrieben. Gleichbleibende Zuweisungen an `@Published` feuern trotzdem.
- Nachweis: `ObservationHygieneTests.insertingATrackRunsOnlyTheNewTracksButtons`.

## Playhead je Spur, begrenzte Zustellung (ab v1.20.7)

Codex GUI-P02/P03/P04 (`.agent_handoff/latest_codex_review_gui_performance.md`).

- Der Tick meldet je Step-Wechsel **Slot + Epoche** der Runtime-Bindung (`DisplayEvent`), nicht
  den Track-Index. Main löst über `slotOwner` (Umkehrung von `slotByTrack`, gepflegt in
  `runtimeBinding`/`releaseUnusedSlots`/`beginRuntimeSession`) zur Track-Identität auf; eine
  nicht mehr aktuelle Bindung (frühere Sitzung, freigegebener Slot) fällt weg.
- `PlaybackDisplayState` hält je Identität einen `TrackPlayhead` (`@Published step`). Das Objekt
  selbst veröffentlicht nichts. `PlayheadGate`/`CollapsedPlayhead` beobachten nur den Playhead
  ihrer Spur: ein Step-Wechsel weckt nur die Zellen dieser Spur (`ObservationHygieneTests`).
- Zustellung: Warteschlange nach geplantem Tick-Zeitpunkt, höchstens 4096 Einträge, genau ein
  Wecker (`DispatchWorkItem`) auf dem frühesten. Beim Wecken alle fälligen Einträge, je Spur nur
  der neueste Stand (Rückstau → ein Bild statt vieler). `cancelPending` bei Start/Stopp.
  Überlauf verwirft die ältesten Einträge, wendet nie vorzeitig an (ab v1.20.9, Codex AR-04).
- Patternwechsel: `clearAll(except:)` lässt die Spuren des neuen Patterns stehen (der Tick
  kann vor Main gewechselt haben) und verwirft ausstehende Einträge der anderen.
- Strukturänderung: kein globales Dunkelschalten mehr; entfernte Spuren verlieren ihren Playhead
  über `pruneVMCache`; `prune` entfernt auch ihre ausstehenden Einträge (ab v1.20.9, AR-03).
  Neue Spur beginnt dunkel und leuchtet mit ihrem ersten Step.
- Gespielte Noten (`lastFiredNotes`, ab v1.20.9, Codex AR-01/02): das NotesFired-Ereignis trägt
  ebenfalls Slot + Epoche und wird wie der Playhead zur Identität aufgelöst. Der Clear nach
  Gate-Dauer vergleicht die Anschlagsgeneration des ViewModels, nicht den Noteninhalt.
  `lastFiredNotes` dient zusätzlich den sofortigen Note-Offs bei Entfernen/Patternwechsel;
  maßgeblich für hängende Noten bleibt das Notenbuch.

## Pegelanzeigen auf Ebenen (ab v1.20.6)

Vorbild XAir R2-322 K4, Codex GUI-P01 (`.agent_handoff/latest_codex_review_gui_performance.md`).

- `MeterLayerView` (`Views/MeterLayer.swift`): Ebenen einmal aufgebaut (Übersteuerungsfeld, zwei
  Bahnen, je Balken ein beschneidender Rahmen mit festem `CAGradientLayer` über die volle Höhe).
  Je Bild ändert sich höchstens die Rahmenhöhe der Balken und die Farbe des Übersteuerungsfelds,
  und nur bei geändertem Pixelstand (auf Backing-Pixel gerundet). Implizite Animationen aus.
  Nach dem Abklingen null Ebenenänderungen (Test `MeterLayerTests`).
- `MeterTicker`: ein 30-Hz-Timer je Fenster im Common-Modus der Main-RunLoop (macOS 12 ohne
  `NSView.displayLink`), Hosts schwach registriert über `viewDidMoveToWindow`. Läuft nur mit
  Hosts und sichtbarem, nicht minimiertem Fenster (`occlusionState`); eine inaktive App gilt als
  sichtbar. Nie als MIDI-/Audio-Takt verwenden.
- `LevelMeter.take()` verbraucht: genau eine Anzeige je Quelle. `meterResume` (Anmelden, Wiederanlauf
  des Takts, Quellen-/Laufwechsel) verwirft die während der Pause aufgelaufene Spitze.
- dB-Ziffern zeichnet SwiftUI als ruhende `Canvas`-Ebene darunter; Geometrie aus
  `MeterLayerView.barFrames`.
- Erledigt: Playhead je Spur, begrenzter Scheduler (v1.20.7), Einfügeweg (v1.20.8). Offen
  (Codex GUI-P05): Sichtbarkeit beim Scrollen.

## Synchroner Einstieg (ab v1.20.2)

- Eine Runtime, deren Epoche nicht passt (neue, duplizierte oder per Undo zurückgeholte Spur),
  wird im Tick frisch angelegt. Liegt der Tick nach dem Abschnittsbeginn (`pulse > rtOrigin`),
  setzt `TickKernel.join` den Zustand nach Puls `pulse − rtOrigin − 1`, als hätte die Spur ab
  dem Abschnittsbeginn gespielt; der laufende Tick zählt dann normal. Regel wie der Akkumulator:
  Step k beginnt am ersten Puls ≥ S_k. Rechnung im Rest modulo Durchlauf (Ping-Pong 2n−2
  Schritte), ohne Allokation. Zufall: Raster wie vorwärts. Bezug ist der Abschnitt, nicht der
  aktuelle Stand anderer Spuren (die nach Änderungen der Stepzahl davon abweichen können).

## Transportbesitz (ab v1.20.0; ersetzt `ExtStart`, `isPlayingRT`, `clockIsInternal`, `stopCleanupPending`)

Quelle: `Engine/TransportCore.swift` (reiner Kern), `TickKernel.transport`/`transition`/`enterTick`,
`SequencerEngine` (Abschnitt „Transportbesitz“), `MIDIManager.onTransportRT`, `ClockSource.start(token:)`.
Entwurf und fünf Codex-Runden: `.agent_handoff/design_transport_phase.md`, Kernabnahme
`latest_codex_review_transport_phase_v5b.md`.

- **Ein Wert:** `TransportWord` (UInt64): Phase `stopped/armed/mainBusy/running/stopping`, Quelle
  INT/EXT, Folgestart `f` mit Herkunft (lokal/Master, im selben CAS), Aktivierung `a` (26 Bit),
  Sitzung `s` (32 Bit). Ob gespielt wird,
  entscheidet nur er; `isPlaying` ist die UI-Übernahme einer Sitzung.
- **Jeder Befehl ein Übergang** (`kernel.transition`): laden → entscheiden (`TransportCore`) → CAS;
  bei Verlust mit dem gelesenen Wert neu entscheiden; „keine Wirkung“ linearisiert am Laden. MIDI
  (FA/FB/FC auf dem Read-Thread, `TransportCore.midi`) und Main (Play/Stop/Quelle/Songende/
  Planinstallation, `TransportCore.local`/`enterMainBusy`/`leaveMainBusy`/`finishStopping`). Die
  Reihenfolge der CAS ist die Reihenfolge der Befehle. Durchlaufzahl: Lastannahme, gemessen
  (`transportRetries`-Diagnose), kein Retry-Limit.
- **Externe Befehle** wirken nur bei Quelle EXT: FA/FB aus armed → running; FA im Lauf → stopping·f
  (Neustart, Entscheidung A, vorläufig); FB im Lauf ohne Wirkung; FC → stopping bzw. löscht f;
  in stopping/mainBusy setzen FA/FB f. Danach nur `main.async { reconcileTransport }`.
- **Main ist Nachbereiter** (`reconcileTransport`, inhaltslos, idempotent): running ohne UI →
  `takeOverUI` (einmal je Sitzung); stopping ohne Abschluss → `finishStop`; ClockSource folgt dem
  Wert (`syncClockProducer`: läuft genau bei running·INT mit dessen Token).
- **Abschluss** `finishStop(s)`/`completeStop(s)`: UI aus, ClockSource aus, Quieszenz (150 ms
  Spin, sonst alle 20 ms, gebunden an `s`), Teardown, Songende-Entscheidung unmittelbar vor dem
  Flush (siehe unten), Offs, CAS stopping→mainBusy, Plug-in-Transport und Zweigpläne unter Besitz
  (`ownsQuiescentTransport`), nächste Sitzung (EXT immer, INT nur bei f), verlassen (f → läuft).
- **Tick-Zutritt** `enterTick(.int(token)/.ext(token)/.watchdog)`: CAS `activeTick`, dann Wert lesen
  (Dekker mit jedem Stopp-CAS, seq_cst): running, passende Quelle, gleiches Token. INT-Token reicht
  die ClockSource durch, EXT-Token erfasst der Puls beim Empfang. Ein Puls aus einer früheren
  Aktivierung (Neustart, Quellenwechsel, auch Rückkehr zur gleichen Quelle) wird abgewiesen.
  Annahme: kein Puls überlebt 2²⁶ Aktivierungen. Off-Wächter: running·EXT, beliebige Aktivierung.
- **Quelle:** Wechsel im Lauf → neue Aktivierung, Sitzung läuft weiter; im Stopp → Vorbereitung
  der neuen Quelle; im Abschluss → gilt ab dem CAS, f verfällt.
- **Songende:** Beleg `(T, s)` = für T geplant (Offs, Loop-Fenster, 0xFC liegen schon mit
  Zeitstempel T in den Ausgaben). Main setzt zum Zeitpunkt T `running·s → stopping` (nur dieselbe
  Sitzung). Der Abschluss liest den Beleg der Sitzung selbst, gleich wer den Stopp gewann (kein
  zugelassener Tick mehr aktiv, keine neue Sitzung vorbereitet), und entscheidet unmittelbar vor
  dem Flush: 0xFC-Zeit (T+1) zurück → natürlich (kein Flush, kein zweites 0xFC, Loops und
  Plug-in-Transport enden auf T); sonst regulär (Flush verwirft das geplante Ende, Ende jetzt).
  Stopp heißt: neue Tickzutritte sofort gesperrt, zugelassene Arbeit darf fertig werden, Ausgaben
  schließen nach bewiesener Quieszenz. Grenze: ein lokaler regulärer Stopp sendet sein eigenes 0xFC
  unabhängig vom Ausgang des Flush; verstreicht T zwischen Uhr-Lesen und Flush, kann ein schon
  zugestelltes geplantes 0xFC daneben stehen. Keine Exactly-once- oder Zustellgarantie.
- **Transportausgabe nach Ursprung:** 0xFC nach einem lokalen Stopp (Benutzer, Songende) und beim
  Abschluss jeder Sitzung, deren 0xFA FoF selbst ausgab, auch nach Quellenwechsel und externem
  Stopp (kein unbeendetes eigenes Startsignal): EXT-0xFA von Main (`ownStartSession`, Main seriell,
  liegt vor jedem Abschluss), INT-0xFA vom Tick (`rtOwnStart`, nur wenn tatsächlich gesendet; Main
  verbraucht den Beleg nach Quieszenz). Natürliches Songende: das geplante 0xFC schließt ab. Externer
  Stopp oder Neustart einer vom Master gestarteten Sitzung gibt nichts aus — FoF spiegelt den
  Master nicht; dass dessen Befehle alle Empfänger von FoF erreichen, folgt daraus nicht. 0xFA: INT mit dem
  ersten 0xF8; EXT nur, wenn der verbrauchte Folgestart lokal war (Herkunftsbit im Wert; lokales
  Play → FC → FA ist ein Start vom Master, ohne 0xFA). Grenze: Flush erreicht
  die virtuelle Quelle nicht (bereits ausgelieferte Zukunftsereignisse bleiben).
- **Planinstallation** (`withQuiescentTransport`): enterMainBusy aus stopped/armed, keine neue
  Sitzung; ein FA darin startet danach dieselbe vorbereitete Sitzung; verliert der Eintritt gegen
  einen RT-Start, bleibt der Plan beim Rack ausstehend und greift im nächsten Abschluss.
- **Prüfung:** `TransportCoreTests` (Breitensuche über erreichbare Zustände bis Tiefe 12, Laden/CAS
  getrennt, unabhängige Wirkungstabelle, Übergangstabelle, Gegenprobe 8 Kernfehler),
  `TransportIntegrationTests` (erzwungene Verluste, alte Token, Stopp vor T, aufgeschobener Stopp
  mit Folgestart). Offen: CoreMIDI-Serialität (Annahme), RT-Laufzeit unter Konkurrenz,
  virtuelle Quelle beim Flush, Hardware.

## Multi-Out und Zweigausgleich (ab v1.19.0)

Entwurf: `.agent_handoff/design_multiout_v1.19.md`. Verträge:

- **Modell:** Aux-Kanal = `ChannelSource.aux(AuxInput(channel, bus ≥ 1))`. Spuren spielen nie auf
  einen Aux (`setOutput`, Laden). Kein `renderRate` für Aux.
- **Auflösung/Ist:** `AuxRouting.resolve` (rein) liefert den Soll-Zustand; `.connected` zeigt die
  UI nur mit bestätigtem `Link` (Quelle, Generation, Bus, Rate, Kanalzahl, Ziel). Doppelter Bus:
  der in der Kanalreihenfolge erste. Gescheiterter Anschluss: gesperrt bis neue Eltern-Generation,
  neue Eingangswahl oder „Erneut verbinden“.
- **Graph:** Hauptzweig mit Aux wird am bisherigen Ziel busgenau getrennt (`keepHeadOutputs`), die
  übrigen Ausgänge bleiben. Jeder Anschluss prüft danach Format und tatsächliche Verbindung;
  scheitert er, prüft `repairAuxParents` (ein äußerer Durchlauf) alle Abgänge des Instruments und
  verbindet fehlende neu (AVAudioEngine trennt beim abgelehnten Format auch andere Busse, gemessen).
- **Observer:** je Bus ein Render-Aufruf; Zustellung nur beim ersten je Zyklus
  (`HostBinding.beginsCycle`, Kennung Hostzeit bzw. Samplezeit, Rücksetzen beim Installieren).
- **Zweigausgleich:** `BranchDelayUnit` als letztes Glied jedes Zweigs eines Instruments mit Aux
  (Haupt und Aux), in Geräterate, fester Ring 65 536 Frames aus dem Initialisierer, Ziel als Atomic,
  `latency = 0`. `BranchPlan.compute`: Zweiglatenzen erst quantisieren, dann `D = max − L`;
  Instrumentlatenz einmal; Vorlauf der Queue `min(100 ms, I + L_max)`; über 250 ms bzw. Kapazität
  kein Ausgleich (`.tooLarge`), ungültige Angaben/Rate `.invalid`. Effekt-Vorläufe zählen die
  nachgelagerte Verzögerung ihres Zweigs.
- **Planwechsel:** nur über `SequencerEngine.withQuiescentTransport` (kein Spielzustand, kein
  aufgeschobenes Aufräumen, kein aktiver Tick, EXT-Schalter exklusiv übernommen), als Stapel über
  alle Instrumente (erst nicht mehr besessene Zweige auf 0, dann Zielwerte). Während der Wiedergabe
  bleibt der alte Plan vollständig (`.pending`); eingesetzt bei `transportStopped` bzw. nach dem
  aufgeschobenen Aufräumen (`transportQuiesced`). Der Hauptzweig behält seine Stufe, solange ein
  Plan mit Aux-Zweigen eingesetzt ist. Keine Render-Transaktion: einzelne Atomics greifen je Block.
- **EXT-Startschalter:** seit v1.20.0 ersetzt durch den Transportbesitz (Abschnitt oben); das
  Tor ist `withQuiescentTransport` über `mainBusy`.
- **Schreibwege:** Aux anlegen/entfernen/Eingang wählen/erneut verbinden: Rack, kein Undo, Projekt
  geändert, Routing.
- **Anzeige (ab v1.19.1):** `AuxRouting.compensation` je Elternkanal; Instrument-Platz
  (`InstrumentSlotTitle`) und Aux-Eingang zeigen nur Abweichungen (ausstehend, zu groß, ungültig).

## Eingangspegel der Loop-Spur (ab v1.18.42)

Senkrechter Balken am rechten Rand des Loop-Spurkopfs. Eigenes Blatt `LoopHeaderMeter` beobachtet
nur `AudioLoopDisplay`; der Bildtakt (30 Hz, `TimelineView`) läuft nur bei `status.inputActive`.
Ballistik und Abfrage über `AudioLoopCore.takeInputPeak()` wie seit v1.18.27.

## Rasterlinien (ab v1.18.41)

Zeitgetreue Lanes (Steplänge ≤ 1/8): Linien im Sechzehntelraster der Slots (Schlag, Gruppe,
Taktstrich), gemeinsam über alle solchen Lanes. Lanes mit langen Steps (`LaneData.isLongStep`)
zeichnen Steps in eigener Breite; ihre Linien kommen aus `StepBeatLinesView.longStepLines`: an
jeder Stepgrenze, deren Zeit (Summe `sixteenths(ofStep:)`) auf einen Schlag bzw. eine
Gruppengrenze der Taktart fällt, kräftig auf dem Taktstrich. CC-Lanes sind immer zeitgetreu.

## Angezeigtes Audiogerät (ab v1.18.40)

Die Geräteanzeige (`AudioDeviceState.Endpoint.device`/`deviceID`) nennt nie das private
Sammelgerät der Engine (`AudioDevices.engineAggregatePrefix`). `AudioDevices.resolved` liefert
für ein solches Gerät das erste aktive Untergerät mit Kanälen in der angefragten Richtung, sonst
das Gerät selbst; scheitert die Abfrage, bleibt das Sammelgerät stehen. Nur Main/Anzeige, kein
Echtzeitpfad. `differsFromDefault` vergleicht damit das echte Gerät mit dem Systemstandard.

## Eingang im Testprozess (ab v1.18.39)

- `AudioInputEngine.hardwareAllowed` (static) ist im Testprozess false
  (`isTestProcess`: `XCTestConfigurationFilePath` oder geladenes XCTest). `start` meldet dann
  `testProcess`, öffnet kein Gerät. Grund: Tests mit mithörender Loop-Spur an einem echten Rack
  gaben das Mikrofon über die Lautsprecher aus (Rückkopplung). Ein Test, der das Gerät braucht,
  setzt `hardwareAllowed` ausdrücklich. Eingangs-Kerne testen weiter direkt (`consumeInput`).

## Fehlergrenze um Engine-Operationen an Plug-ins (ab v1.18.38)

- `Engine/Rack/ObjCExceptionBarrier.{h,m}` (Bridging-Header): je eine C-Funktion für `connect`,
  `disconnectNodeOutput`, `disconnectNodeInput`, `attach`, `detach`, `prepare`+`start`, `stop`.
  Jede führt genau den Framework-Aufruf in `@try` aus und gibt die Beschreibung einer
  ObjC-Ausnahme zurück. Kein Swift zwischen Wurfstelle und `@catch` (Apple: ObjC-Ausnahmen nur
  in Objective-C behandeln; Codex R38-01). `-fobjc-arc-exceptions` nur für diese Datei
  (Ausnahmeliste der synchronisierten Gruppe im Projekt). Testhaken `FoFConnectFaultHook`,
  `FoFCleanupFaultHook` (DEBUG) werfen innerhalb desselben `@try`.
- `AudioGraph` benutzt sie für alle Operationen an Ketten und Plug-in-Knoten:
  - `connectChain` → `String?`: scheitert ein `connect`, trennt der Graph die Kette wieder.
  - Scheitert ein Aufräumen (Trennen, Lösen, Stoppen), ist der Zustand der Engine unbekannt:
    `enterFault` → `faulted` (endgültig bis zum Neustart von FoF), höchstens ein Versuch
    anzuhalten (scheitert er, nennt die Meldung das: die Engine kann weiterlaufen), `startError`,
    `onFault`. Cocoa ist nicht ausnahmefest; FoF arbeitet nicht auf unbekanntem Zustand weiter.
  - Sperre `faulted` an jedem Umbauzugang: `attach`, `detach`, `connect`, `disconnect`,
    `connectChain`, `start`, `stop`, `adopt`, `stopAndReset`, `wireMaster`, Summen-Tap. Im Rack
    liefern `engineStorage` und `engine()` dann nil, damit endet jeder Rack-Weg (Kanal anlegen,
    Loop-Quelle, Gates, Fader, Taps); Wächter ohne Befund, kein Geräte-Neuaufbau, laufender
    Neuaufbau bricht ab, späte Meldungen und Ladeabschlüsse bauen nichts mehr (Codex R38-R2-01).
  - `start`: Ausnahme in `prepare`/`start` → `stop`; gelingt das, steht die Engine mit
    `startError` (die Meldung des Plug-ins führt später zum Wiederanlauf), sonst `faulted`.
    `onWillStart` liegt außerhalb der Grenze: er setzt `musicalContextBlock`/`transportStateBlock`
    an den `AUAudioUnit`s. Ob das an einer toten Einheit eine Ausnahme wirft, ist nicht belegt
    (offenes Risiko, im realen Absturzversuch beobachten).
- `InstrumentRack`:
  - `rewire` → Bool (false: Graph außer Betrieb oder `connectFailed`). `hook` verbindet über
    den Graph; scheitert es, gilt das wie ein gescheitertes `connectChain`.
  - `connectFailed`: Kanalfehler, kein bestätigter Prozesstod. Alle Plug-ins des Kanals per
    `markDead` (erst vormerken und Status `.loading`, dann abbauen, R38-04), Durchlauf planen.
    `recoveryLockout` begrenzt Wiederholungen. Ungesicherte Klangänderungen gesunder Plug-ins
    desselben Kanals gehen dabei verloren.
  - Ladeabschlüsse: `graph.attach`, `rewire`; scheitert eines, bricht der Abschluss ab.
    `loadInstrument`/`loadEffect` laden außer Betrieb gar nicht erst (Status `.missing`); ein
    abgewiesenes `attach` setzt `.missing`. `rewire` prüft `faulted` vor allem anderen und nach
    `adopt` (R38-R3-02).
  - Kanal entfernen (`uninstall`): erst die Plug-ins über die Grenze lösen; scheitert eines,
    bleibt die gespeicherte Engine unberührt, nur das Modell wird bereinigt (R38-R3-01).
  - `recoverPendingPlugins`: scheitert `rewire` eines Kanals, gehen seine offenen Plätze
    verlustfrei in die nächste Runde; bei `faulted` endet der Durchlauf sofort, ohne etwas
    wieder einzusetzen. `connectFailed` bricht nach dem ersten gescheiterten Abbau ab;
    `markDead`/`scheduleRecoveryPass` tun außer Betrieb nichts. Vor jedem einzelnen Nachladeauftrag
    erneute Prüfung (ein synchroner Abschluss kann stilllegen, R38-R3-03).
  - `setRenderRate`: Observer nur nach gelungenem `rewire`, Start nicht während des Wiederanlaufs.
  - `graphFaulted`: Wiederanlauf verworfen, wartende Plätze `.loading` → `.missing`,
    `engineError` sichtbar, `isAudioRunning` = tatsächlicher Laufzustand, Diagnose `graphFault`.
  - Nach gelungenem Aufräumen arbeitet FoF mit derselben Engine weiter. Dafür gibt es keinen
    Framework-Vertrag; das ist ein Wiederherstellungsversuch, kein Beweis.
- Nicht abgedeckt: interne Knoten (Gain, Mixer, Gates, Loop-Quellen, Summe), Taps,
  Formatabfragen, `renderResourcesAllocated`. Nicht gemessen: Verhalten an einem echten toten
  XPC-Proxy (Tests speisen die Ausnahme im `@try` ein; In-Process-Ersatzobjekte, synchrone
  Ladeabschlüsse).

## Plug-in-Wiederanlauf ohne tote Knoten (ab v1.18.37; ersetzt den Ablauf von v1.18.32)

- Auslöser (iMac 17:18, Crash-Reports `.agent_handoff/crash_2026-11-15/`): Effekt und Instrument
  eines Kanals starben mit ihrem Host-Prozess; die Meldung des Effekts kam zuerst, sein
  Wiederanlauf verband den Kanal mit dem noch nicht gemeldeten toten Instrument.
  `AVAudioEngine.connect` wirft dann eine ObjC-Ausnahme (`AUInterfaceBaseV3::SetFormat`), FoF endet.
- Vertrag (`InstrumentRack.pluginInvalidated`, Main):
  - Tot ist, was sich meldet, je Instanz (`locate`: konkrete aktuelle AU-Instanz). Keine Annahme
    eines gemeinsamen Prozesses (native/Rosetta-Plug-ins haben getrennte Hosting-Dienste), keine
    gespeicherten Objektkennungen.
  - Die Meldung löst ihre Einheit sofort: Instrument `teardownInstrument(rewire: false)`, Effekt
    `removeDeadEffect` (Editor, Warteschlange, Observer, Host-Bindung, `detach`). Status des
    Platzes sofort `.loading`. Kanal und Plätze (Effekt nach Token) in `pendingRecovery`.
  - `isRecoveringPlugins` (pendingRecovery ≠ leer): keine automatischen Starts
    (`updateEngineRunning`), keine `adopt`-Neustarts, Wächter ohne Befund (`needed` false),
    Geräte-Neuaufbau vorgemerkt (`rebuildAfterRecovery`). Nutzeraktionen laufen weiter.
  - Durchlauf `recoverPendingPlugins`, wenn `recoveryQuietTime` (0,3 s) ohne neue Meldung
    vergangen ist (Generationszähler): ggf. vorgemerkter Neuaufbau, je Kanal einmal `rewire`,
    Effekte nachladen (nur wenn das Token noch besteht und der Platz leer ist), Instrument
    nachladen (nur wenn leer und kein Ladeauftrag), am Ende `updateEngineRunning`.
    Ladeabschlüsse verbinden ihren Kanal danach wie gewohnt.
  - Sperre `recoveryLockout` je Platz wie bisher.
- Grenze (Codex R2-01, offen): Eine tote Einheit, deren Meldung noch aussteht, kennt FoF nicht.
  Trifft eine Nutzeraktion (Laden, Effekt verschieben, Render-Rate) ihren Kanal vorher, kann
  `connect` weiterhin werfen. Die Ruhezeit bündelt, sie beweist keine Vollständigkeit. Seit
  v1.18.38 fängt die Fehlergrenze (oben) diesen Fall ab.
- Nachweis: `PluginRecoveryTests` (In-Process-Ersatzobjekte, synchrone Ladeabschlüsse; belegt die
  Zustandsmaschine, nicht das Verhalten toter XPC-Proxies).

## Überfällige Note-Ons (ab v1.18.36)

- `AUEventQueue.render` (Audio-Thread): Ein Ereignis mit Zeitstempel ≠ 0, das mehr als
  `staleFrames` (4096) · `ticksPerFrame` vor Blockbeginn liegt, wird verworfen, wenn es ein
  Note-On mit Anschlag > 0 ist (`isNoteOn`). Alles andere (Offs, Note-On 0, CC, Parameter, Main-
  Ereignisse mit Zeit 0) wird wie bisher auf Offset 0 ausgegeben. Zähler `staleNoteOns` (nur
  Inkrement), Diagnose `staleOn` je Kanal.
- Grund: Ein nicht gerendertes Instrument (Kanal stumm durch Solo/Mute, Plug-in blockiert beim
  Laden) sammelt Tick-Ereignisse; bisher kamen sie im nächsten Block alle zugleich (+19 dBFS).
- Das Notenbuch bleibt unberührt: es sieht die Note als ausgegeben, ihr Off geht regulär hinaus.

## Ausgabekanal gehosteter Instrumente (ab v1.18.33)

- `TrackData.outputChannel(route:)`: route < 0 (externes MIDI) → `midiChannel` (1…16),
  sonst `TrackData.instrumentChannel` = 1. Einzige Quelle für den Kanal der Ausgabe: Snapshot
  (`TrackSnapshot.midiChannel`, damit Steps, Ratchets, CC und Notenbuch), `previewPlay`,
  `previewNote`, `sendImmediateNoteOff`. Tick-Pfad unverändert (liest den Snapshot).
- Grund: Die Sperrgruppe (`AUEventQueue.emitDrum`) sendet ihre Offs auf dem Kanal der neuen
  Note; der Sampler führt Stimmen je Kanal. Mit einem Kanal je Instrument treffen sich alle
  Spuren eines Kits. Folge: zwei Spuren mit derselben Note auf einem Instrument teilen sich
  eine Stimme (wie ein Kanal am Gerät). Mehrkanalbetrieb eines Plug-ins wird nicht angeboten.
- Ausgangswahl: `TrackOutputMenu` (AppKit-Menü, Untermenü „Externes MIDI ▸ Kanal“) und
  `TrackOutputItems` (Kontextmenü) mit denselben Einträgen; `SequencerEngine.setMIDIOutput`
  setzt Kanal (ModelWriter, ohne Undo wie bisher) und Ausgang (Undo).

## Plug-in-Wiederanlauf (v1.18.32; Ablauf ersetzt ab v1.18.37, siehe oben)

- Out-of-process geladene Plug-ins teilen sich einen AU-Host-Prozess. Stirbt er, meldet macOS
  jede Instanz einzeln (`kAudioComponentInstanceInvalidationNotification`, Beobachter ohne
  Main-Warten seit v1.18.20). Gemessen: Meldung ca. 2,5 s nach dem Absturz.
- `InstrumentRack.pluginInvalidated` (Main) ordnet die Instanz einem Platz zu und lädt genau
  diesen neu:
  - Instrument: `teardownInstrument` + `loadInstrument` mit `channels[i].instrument`.
  - Effekt: Observer und Platz freigeben, `detach`, `loadEffect` am selben Token.
  - Kanalbelegung, Undo und Projekt bleiben unberührt; kein `onProjectChange`.
- Zustand: der aus dem Modell (letztes Laden/Speichern/`captureStates`). Der Zustand der toten
  Instanz ist nicht lesbar.
- Sperre `recoveryLockout` (10 s) je Platz (Kanal-UUID bzw. Effekt-Token): erneuter Tod kurz
  nach einem Neustart → Status `.missing`, Diagnose `pluginRecovery` mit `gaveUp`. Späte
  Meldungen einer bereits ersetzten Instanz treffen keinen Platz.
- Kein Eingriff in Tick- oder Render-Pfad.
- Nicht umgangen (Fremdfehler): SCXT 0.9.316 verwirft `fullState`, das vor dem Initialisieren
  gesetzt wird. FoF behält seine Reihenfolge (`restoreState` vor `attach`).

## Gruppen je Spur und Notenwerte (ab v1.18.31)

- `LaneData.groups: [Int]?` in Achteln (1–8 Gruppen, je 1–64), Schlüssel `groups` („3+3+2"),
  ungültig → nil. nil = `defaultGroups(meter)`: Gruppierung der Taktart in Achteln (Nenner ≤ 8),
  sonst ein Takt. `groupSixteenths(meter)` ersetzt `meter.groupSixteenths` in Snapshot,
  Raster-Beschriftung und `requestMeter` (Ersatzlänge = erste Gruppe). Summe frei: die Spur
  läuft dann gegen den Takt; Tick unverändert (`StepGroups`, ≤ 8 Einträge).
- Notenwerte: Anzeige und Wahl als Bruch einer ganzen Note (`wholeFraction`, 1/16 = 1:1 einer
  Sechzehntel, Punktierung/Tolen als eigene Zeilen `NoteRow`). Gespeichert wird weiter
  Zähler/Nenner einer Sechzehntel (`ratio(whole:)`), Format und Tick unberührt.
  `parseFraction`: mindestens 1 Puls (1/96), höchstens `maxLongSixteenths`.
- Schreibweg: `ModelCommand.setLength(old:new:)` mit `LaneData.LengthState` (Zähler, Nenner,
  Gruppe, Gruppen) — ein Undo-Schritt für jede Längenwahl im Popover. `setRatio` (Anfasser)
  bleibt und schaltet „Gruppe" aus. Fällt unter die Zeile „Länge, Ratio" (`ModelWriter`, Undo
  ja) in „Schreibwege und Undo-Vertrag".

## Gruppierung und Steplänge „Gruppe" (ab v1.18.30)

- `TimeSignature.grouping`: Teil der Taktart (Gleichheit, Vormerkung E2, Undo wie Taktart),
  gespeichert im Pattern-Schlüssel `grouping`; `label` bleibt „7/8", Anzeige `displayLabel`.
  Ungültig (Summe ≠ Zähler, < 2 oder > 8 Gruppen) → keine.
- `LaneData.stepGroup`: Step k dauert `groupSixteenths[k mod n]` (ohne Gruppierung ein Takt).
  Zähler/Nenner tragen die erste Gruppe als Ersatz (ältere Versionen, Breite); `requestMeter`
  setzt sie auf die erste Gruppe der neuen Taktart. `setRatio` schaltet „Gruppe" aus (Undo
  stellt sie wieder her).
- Snapshot: `LaneSnapshot.groups` (`StepGroups`, ≤ 8 Pulslängen als Tupel, keine Allokation);
  `pulses(ofStep:)` = Gruppe oder `pulsesPerStep`, `cyclePulses()` für Drones.
- Tick: Schwelle = Länge des klingenden Steps (`currentStep`, auch in `track0WillWrap`);
  `stepDuration` = Länge des neuen Steps; Halten = Summe der folgenden `holdSpan` Steplängen
  (vorwärts wie `holdSpan`) + Gate-Rest; Drone = Durchlauf. Für gleich lange Steps rechnerisch
  identisch zu vorher.
- Raster (`StepBeatLinesView`): Linien an Gruppengrenzen im Takt, Taktstrich kräftiger.
- Plug-ins (`HostSync`) bekommen weiter nur Zähler/Nenner.

## Lange Steps (ab v1.18.29)

- Eine Spurart weniger: `LaneData.isPad` entfällt. Lang ist ein Step, wenn er ganze Sechzehntel
  > 2 dauert (`isLongStep`); der Tick sieht wie immer nur `pulsesPerStep = 6·Z/N`.
- Auswahl `TrackData.stepRatios(meter)` = `sortedRatios` + `longRatios(meter)` (aufsteigend).
  Anzeige: kurz zeitgetreu, lang `effectiveStepWidth` (`stepWidth`, 0 = `autoWidth`).
- Ziehen: `HandleDragLogic.ratioIndex(…, longStepPx:)` — kurze Stufen an zeitgetreuer Lage,
  lange in festen Abständen dahinter (eine Stepbreite).
- RND: `rndMode` je Lane (`ModelCommand.setRndMode`, Undo). Lange Steps würfeln über
  `randomizePadChords` (alle aktiv, Gate 1,0).
- Taktartwechsel (`requestMeter`) rechnet alle langen Steps um.
- Format: `width` (≠ 0), `rnd` (≠ Einzeltöne) optional; Lesen `pad` → `rnd = chords`, Breite aus
  `padWidth` (fehlt: 1).
- Undo-Vertrag: Breite und RND-Töne je Spur über den ModelWriter (Undo ja).

## Drum-Gruppen (ab v1.18.28)

- `DrumMap` (128 × 8 Bit: Sperrgruppe, Bit 7 One-Shot) entsteht nur beim Umwandeln einer
  EXS-Datei (`AppleSampler.convert` → `Converted.drumMap`) und liegt am Instrument
  (`PluginRef.drumMap`, optionaler Schlüssel). Nicht aus dem Sampler-Zustand ableitbar — ältere
  Projekte bekommen sie erst durch Neuladen des Kits.
- Ausführung im Render-Durchlauf (`AUEventQueue.render` → `emitDrum`, Audio-Thread): Tabelle in
  16 Atomics, Main schreibt beim Laden (`setDrumMap`), beim Entfernen nil. Note-On in Gruppe g:
  zuerst Note-Off an jede Taste von g (auch die eigene), gleicher Offset; Note-Off (auch On mit
  Anschlag 0) an One-Shot-Tasten entfällt; Parameter, CCs (123) und Tasten ohne Eintrag
  unverändert. Höchstens 128 Lesezugriffe je Note, keine Allokation. Tick-Pfad und Notenbuch
  bleiben unberührt (das Notenbuch sieht seine Offs als ausgegeben).
- Ausklang: Hüllkurve 0 (gemessen = Lautstärke) der Layer, deren Tasten alle Sperrgruppe +
  One-Shot sind, Stufe 5 = 10 ms. Liegt im Sampler-Zustand und reist mit ihm.
- `AppleSampler.loadQueue`: Umwandlungen seriell — paralleles `kAUSamplerProperty_LoadInstrument`
  auf zwei Instanzen bricht in CoreAudio ab.
- Undo: wie Sampler-Instrument laden (Rack, kein Undo).

## Audio-Loop-Anzeige (ab v1.18.27)

- `WaveformScale`: reine Anzeige; Verstärkung = 1/Spitze der Buckets (≤ 64, Stille → 1), Höhe
  = √(|x|·g). Material, Pegel und Export unberührt.
- Eingangspegel: einziger Leser von `AudioLoopCore.takeInputPeak()` (Austausch, Main) ist
  `InputLevelMeter` (30 Hz TimelineView, nur bei `status.inputActive`). Gemessen wird im
  Eingangs-Render nur bei Mithören/scharf/Aufnahme — kein eigener Eingangsbetrieb fürs Meter.
  Ballistik in `InputMeterBallistics` (Main, testbar).

## Pad-Länge neuer Pads (ab v1.18.26)

- Neuer Pad (`makeTrack`) und Zurücksetzen im Längen-Popover: ein Takt in der Taktart des
  Patterns (`sixteenthsPerBar`), nicht fest 16. Ist eine Taktart vorgemerkt, rechnet ihre
  Übernahme den neuen Pad mit um (`requestMeter`). Nur `clampToValidRanges` fällt bei ungültigen
  Daten noch auf 16 zurück (kennt keine Taktart).
- Befund Apple Sampler/EXS: der Import über `kAUSamplerProperty_LoadInstrument` übernimmt
  weder Exclusive-Gruppe (Gruppe, Byte 4) noch One-Shot der Zonen; Layer klingen mit dem
  Ausklang der Hüllkurve weiter. Hi-Hat-Choke braucht eine eigene Lösung in FoF.

## Spurfarbe (ab v1.18.25)

- Resolver `VintageTheme.color(for: TrackData)`: `customColor` ("#RRGGBB") vor `colorIndex`
  (Palette, 16). Aufgelöst in Views, die das TrackViewModel beobachten (`TrackRowView`,
  `RoutedTrackColor` im Mixer) — die Regel „Auflösung nur in MainView" (v1.12.0) ist aufgehoben,
  sie verhinderte das Nachzeichnen.
- Schreibweg `ModelCommand.setTrackColor` (Undo: Paar alt/neu). Farbrad über `TrackColorPanel`
  (NSColorPanel, nicht kontinuierlich). Menüsymbole als Nicht-Vorlagen-Bilder.
- Undo-Vertrag: Farbe hat Undo (je Palettenwahl bzw. abgeschlossener Radwahl).
- Nachzeichnen: Jede `Equatable`-View, die die Spurfarbe als Parameter bekommt, muss sie im `==`
  vergleichen (`StepButtonView`); AppKit-Blätter (`CornerDotHandle`) setzen `needsDisplay` im
  `didSet` der Farbe. Sonst erscheint die neue Farbe erst beim nächsten Zustandswechsel.
- Lane-Anfasser: oben = Step-Anzahl (weißer Punkt), unten = Step-Länge (Spurfarbe), passend zur
  Angabe am rechten Rand.

## Taktart je Pattern (ab v1.18.24)

- **Modell:** `Pattern.timeSignature`; `TransportState.timeSignature` spiegelt das aktuelle
  Pattern (`syncMeter()` beim Setzen von `currentPatternIndex` und in `publishSnapshot`).
  Schreibweg: `setTimeSignatureUndoable` (Undo identitätsgebunden an Pattern und Lanes).
- **Vormerkung (E2, ab v1.20.61 Spielgedächtnis statt gehaltener Änderung):** läuft der Transport, spielt die Wiedergabe bis zum Stopp die bisherige Taktart; das Modell ändert sich sofort. Bis v1.20.60: jede Änderung gehalten
  (Anzeige `TransportState.pendingTimeSignature`) und erst im Stopp-Abschluss eingesetzt
  (`commitHeldMeters`, ohne Undo-Schritt; Undo gehört zur Eingabe). Bis v1.20.58 galt sie, sobald das
  Pattern nicht mehr lief (`applyPendingMeters` im Publish) — entfallen, weil Main dabei gegen einen
  RT-Wechsel entscheiden musste (Codex R13-02/R14-02). Taktart und Pad-Längen ändern sich so nie
  während eines laufenden Transports (KT-02). Siehe „KI-Assistent“, Teil „Ab v1.20.59“.
- **Snapshot:** `PatternSnapshot.meter` = Taktart des Patterns; der Tick übernimmt sie in
  `openSection` am Wechsel. `PlaybackStateBundle.switchOnBar` (E3): manueller Wechsel bei
  `(pulse − rtOrigin) % ppb == 0` statt `track0WillWrap`.
- **Abschnitt mitten im Takt:** `openSection` beginnt immer einen neuen Takt; Takt =
  `rtBar0 + ⌊rel/ppb⌋ + (rel % ppb ≠ 0 ? 1 : 0)`, Ursprung = Wechselpuls.
- **Song:** `SongPlanner.schedule(pulsesPerBar:)` nimmt eine Funktion Pattern → Pulse je Takt.
- **Preset:** `timeSignature` je Pattern (immer), `patternSwitch` oben; Laden löst fehlende
  Pattern-Taktarten auf die Projekttaktart der Datei auf; ohne `patternSwitch` „track1". Neue
  Projekte (`TransportState`-Vorgabe, `resetToNewProject`) „bar".
- **Offen (Paket 4):** Loop-Vorberechnung nur für die Taktart des aktuellen Patterns
  (`setStretchTarget`); Abschnittsgrenze innerhalb eines Renderblocks ohne Segmentierung;
  Aufnahme über einen Abschnittswechsel.

## Abschnitt: Taktart, Ursprung, Aktivierung (ab v1.18.23)

- **Tick (`TickKernel`)** besitzt `rtMeter`, `rtPulsesPerBar`, `rtOrigin`, `rtBar0`,
  `rtActivation`, `rtPattern`. Sitzungsbeginn: Ursprung 0, Takt 0, Taktart aus
  `bundle.snapshot.meter`. Taktgrenze: `(pulse − rtOrigin) % rtPulsesPerBar == 0`, Takt
  `rtBar0 + (pulse − rtOrigin) / rtPulsesPerBar`. `openSection(at:meter:)` beim Wechsel: auf einer
  Taktgrenze neuer Ursprung und Taktart des neuen Patterns (Takt einmal weiter); mitten im Takt
  bis Paket 3 nur Aktivierung + 1 (unverändertes Raster).
- **Grenztick-Reihenfolge:** Plan-Linie auflösen → Songende/Wechsel entscheiden → Abschnitt →
  Taktanker, HostSync, Loop-Fenster, Noten mit demselben `outTime`. Am Songende kein Abschnitt.
- **HostSync:** Ring je Anker zusätzlich Taktart, Ursprung, Takt am Ursprung, Aktivierung,
  Pattern/nächstes Pattern, Wechselpuls; alles im selben Seqlock. `State` liefert `numerator`,
  `denominator`, `bar`, `barStart`, `activation`, `pattern`, `nextPattern`, `nextSwitchPulse`,
  `pulse`. Laufend aus dem Anker, im Stillstand Projekttaktart ab Viertel 0. Host-Blöcke:
  Downbeat = `barStart`. `HostSync.meter` ist nur noch die Projekttaktart.
- **Loops:** Dehnungsverhältnis aus `State.quartersPerBar`; Materialposition
  `(bar mod Takte + (beat − barStart)/Taktlänge) · Taktframes` (Codex KT-03). Blockgrenzen über
  Abschnittswechsel folgen in Paket 3.
- Nachweis `SectionTests`.

## Positionsanzeige (ab v1.18.21)

- `PositionDisplayView` (Transportleiste) liest `HostSync.state(at: mach_absolute_time())` und
  `HostSync.meter`, nur Atomics, in einer `TimelineView` mit 30 Hz, angehalten im Stillstand.
  Kein `@Published`, keine Engine-Beobachtung außer `TransportState.isPlaying`.
- Zeitbezug: die HostSync-Anker liegen auf den geplanten Ausgabezeiten — die Anzeige zieht
  keinen Vorlauf ab (Codex KT-04). INT: nominelle FoF-Ausgabe; EXT: verzögerte FoF-Ausgabe, nicht
  die Position des Masters. Unbekannte Latenz externer Geräte ist nicht enthalten.
- Ab v1.18.22 trägt die Anzeige auch Tempo (Ziehen/Doppelklick/▲▼/TAP → `engine.setBPM`) und
  Taktart (→ `setTimeSignatureUndoable`); die Ziffern der Position laufen allein in der
  `TimelineView`, Tempo und Taktart beobachten `TransportState` wie zuvor die BPM-Platte.
- Rechnung `TimingInfo` (Position, Laufzeit, Notenwert, Spurlänge) ist reine Funktion, getestet in
  `TimingInfoTests`. Mit Paket 2/3 (Taktart je Pattern) liefert HostSync Taktart und Taktursprung
  je Abschnitt; die Anzeige rechnet dann vom Ursprung statt von Viertel 0.

## Beobachter von Systemmeldungen (ab v1.18.20)

- Meldungen aus Plug-in- und Audio-Warteschlangen (`kAudioComponentInstanceInvalidationNotification`,
  `AVAudioEngineConfigurationChange`) werden **ohne** Warteschlange beobachtet
  (`queue: nil`) und asynchron an Main gegeben. Mit `queue: .main` wartet der Absender, bis Main
  den Block ausgeführt hat; steht Main gleichzeitig in einem synchronen Aufruf an dasselbe Plug-in
  (`detach`, Bus-Freigabe über XPC), verklemmen beide (gemessen iMac, 1.18.17, Plug-in FSVR stürzt
  beim Entladen ab). Nachweis: `PluginInvalidationTests`.

## Budget, Schreibgeneration (ab v1.18.17)

- `AudioLoopStorage.init` reserviert `bytes(frames:)` per CAS (`reserve`) vor der Allokation;
  deinit gibt frei. `fits` ist nur Vorprüfung. Vorberechnung reserviert zusätzlich ihren
  Arbeitsspeicher (32 B × (Quelle + Ziel) + 8 MB Bibliothek, STFT-Puffer < 2 MB bei 384 kHz).
- `AudioLoopCore.writeGeneration`: der Eingangs-Render erhöht sie (seq_cst) zu Beginn jedes
  Aufnahmeblocks vor dem ersten Schreiben. Vorberechnung gilt nur bei unveränderter
  Schreibgeneration, Materialstand, Startzähler, Stillstand und Ruhezustand.
- `AppleSampler.relocate`: je Verweis `SampleFolders.locate` (keine Präfix-Abkürzung).
- v1.18.18: Verweise sind Pfade (EXS-Samples, `Sample:n`) oder `file://`-URLs (SoundFont/DLS-Bänke,
  `Bank:n`); `AppleSampler.path(of:)`/`reference(_:like:)` lesen beide und erhalten die Form.

## Apple Sampler (ab v1.18.16)

- Gemessen (`AppleSamplerProbeTests`, gesteuert über `fof-sampler-probe` im Container-tmp):
  AUSampler außerhalb des Prozesses läuft, `kAUSamplerProperty_LoadInstrument` dort −10879;
  im App-Prozess geladen und als `fullState` übergeben: alle Verweise; umgebogene absolute Pfade
  liest der Hostprozess, fehlende ergeben 0 Verweise; ein Ausgangsbus.
- Ausnahme zur Regel „nur out-of-process" (v1.13.7): nur `AppleSampler.convert` legt eine
  kurzlebige AUSampler-Instanz im App-Prozess an (Systembestandteil, kein fremder Code, kein
  Render). Gespielt wird immer die Instanz außerhalb.
- `SampleFolders`: Security-Scoped-Bookmarks (nur lesen) in `samplerFolders`, Zugriff offen
  solange FoF läuft. Der Debug-Build hat durch Xcode eine Leseausnahme für absolute Pfade —
  Tests mit `~/Music` sagen nichts über die Freigabe im Release.
- `PluginLifecycle.restoreState` → `AppleSampler.relocate` (nur Sampler): nicht vorhandene
  Verweise per Suffixsuche unter freigegebenen Ordnern, gefundene Verschiebung als Präfix für
  die übrigen. Ungefundenes bleibt unverändert.
- Undo: Sampler-Instrument laden = Rack, kein Undo (wie Plug-in wählen).
- Zuordnung (Codex R15-05): `SampleFolders.locate` bewertet alle Ordner nach dem längsten
  Komponenten-Pfadende (mindestens Ordner + Datei), Gleichstand → nil. Präfixverschiebungen
  gelten nur komponentenweise und nur für lesbare Dateien.
- Freigaben (R15-06): Lesezeichen → aufgelöste URL → `startAccessing`; gültig, wenn danach
  lesbar. `scoped` merkt, ob geschlossen werden muss (Entfernen, Ersetzen durch übergeordneten
  Ordner, deinit).
- Vorberechnung (R15-01/-02/-03/-04, Abschnitt v1.18.15 ergänzt): Überblendung `xfadeDone` über
  Blöcke, beide Rampen gegenläufig nach Frame-Index (`renderStretched(fadeOutAt:fadeOutDone:)`,
  `renderExact(xfade:)`); Grenze = jüngster Anker bis zum letzten Frame, falls ≥ Blockbeginn
  (Frame 0 eingeschlossen). Budget: `AudioLoopStorage.reserve(bytes:)` vor jeder Berechnung.
  Übernahme nur bei unverändertem `transportStarts` und Stillstand.

## Vorberechnete Zeitdehnung, Clock-Vorlauf (ab v1.18.15)

- `AudioLoopCore` veröffentlicht neben dem Material eine Vorberechnung (`renderedRaw`, eigener
  Hazard `hazardRendered`, Freigabe über dieselbe `retired`-Liste; `reclaim` prüft drei Hazards).
  `bind` löst sie vor dem Veröffentlichen des neuen Materials (kein ABA über Rohzeiger).
- Gültig nur, wenn `prerenderSource == raw(Material)`, `prerenderVersion == materialSerial`,
  gleiche Takte/Rate und |barFrames − Taktlänge jetzt| ≤ 1. Sonst Echtzeitdehnung wie v1.18.13.
- Tausch Echtzeit → Vorberechnung nur in dem Block, der eine Taktgrenze enthält: Echtzeit bis
  zur Grenze + 128 Frames mit Ausblenden, Vorberechnung ab der Grenze mit Einblenden
  (`renderPrerendered`). Umgekehrt (Tempo ändert sich) setzt der Stretcher wie bisher neu auf.
- Erzeugung nur auf Main angestoßen, gerechnet auf `fof.loop.prerender` (utility):
  `AudioLoopController.setStretchTarget` (aus `publishSnapshot`), Stopp, Materialwechsel,
  Laden, Umrechnung; 250 ms gebündelt, nie bei laufendem Transport. Budget über
  `AudioLoopStorage.fits` (die Vorberechnung zählt mit).
- `fof_stretch_render_loop`: Block 120 ms, Abstand 15 ms, `exact()` über drei Umläufe, Ausgabe
  der mittlere, erste 20 ms aus der Fortsetzung des dritten übergeblendet (Naht).
- Clock-Vorlauf: `InstrumentRack.outputBufferSeconds` (Gerät der laufenden Engine, sonst
  Standard), `onOutputConfigChange` bei jedem Engine-Start und -Stopp.

## Akkorde in der Skala, Lizenzdateien (ab v1.18.14)

- `SequencerEngine.rolledChords(scaleIndex:scaleRoot:count:source:fixedFamily:using:)` ist der
  einzige Weg zu gewürfelten Akkorden (Pad-RND, Einzeltöne/Akkorde gemischt). Skala > 0 heißt:
  jeder Ton jedes Akkords erfüllt `noteInScale`. Familien zählen nur, wenn `PadChords.fits(family,
  scale:)` alle möglichen Akkorde abdeckt (Terzkette ist nicht aufzählbar → nie bei Skala).
  Rückfall immer `freeProgression(restrict: true)`; Skalen ≠ 7 Stufen über `scaleChordWalk`.
  Nachweis `PadChordScaleTests` (alle Skalen × Quellen × Familien).
- Lizenzen: `VintageSequencer/Licenses/` (synchronisierter Ordner → Bundle-Ressourcen). Neue
  Abhängigkeiten tragen sich in `THIRD_PARTY_NOTICES.md` ein (Version, Commit, Lizenz, Einbindung).

## Zeitdehnung der Audio-Loops (ab v1.18.13)

- Weg-Wahl je Ausgangsblock (`AudioLoopCore.stretchRatio`): Taktlänge jetzt (Viertel je Takt ·
  60 / Tempo · Rate, aus `HostSync`) gleich `barFrames` (±0,5) → bisheriger samplegenauer Weg
  über Taktanker und `LockedIndex`; sonst Stretcher. Verhältnis außerhalb 0,25…4 → samplegenau.
- Position: `materialPosition(h)` = ((Beat(h) / Viertel je Takt) mod bars) · barFrames — je
  Block neu aus der Musikposition, nie aufsummiert. Cursor-Ziel am Blockende = Position(Ende) +
  Eingangslatenz + Ausgangslatenz · Verhältnis (gemessen am Prototyp, ±10 Frames). Abweichung
  < 0 oder > 4·n+256 → Neuaufsetzen (`output_seek` ab Position am Blockbeginn, Einblendung
  128 Frames). Zähler `stretchSeeks` (Tests: genau 1 je Lauf).
- Threads: `HostSync` gehört jetzt dem `AudioLoopController` (Rack reicht ihn durch); der
  Stretcher (`FoFStretch`, C-Brücke `LoopStretch.h/.cpp`) wird in `prefault` auf Main angelegt,
  danach nur vom Ausgangs-Render benutzt; Puffer `ZeroedMemory`, Zeigerfelder vorab. Gemessen:
  `process` und `output_seek` allokieren nicht (C++-Prüfung mit gezähltem `operator new`, auch
  8192-Frame-Blöcke und Verhältnisse 0,25…3,7).
- Übergang zurück auf den samplegenauen Weg: Einblendung 128 Frames (`exactFade`).
- Overdub bei abweichender Taktlänge: `AudioLoopController.setRecording` weist ab (`stretched`).
- Bibliothek: `ThirdParty/` (README mit Version, Commit, Lizenz), `SIGNALSMITH_USE_ACCELERATE`,
  Suchpfade und `-framework Accelerate` im App-Target. Nachweis: `AudioLoopStretchTests`.
- Offen: Vorberechnung im Stillstand (hochwertig, Tausch an der Taktgrenze).

---

## Taktart (ab v1.18.12)

- `TimeSignature` (Zähler 1–16, Nenner 2/4/8/16), projektweit in `TransportState.timeSignature`;
  Schreibweg `SequencerEngine.setTimeSignatureUndoable` (nur `!isPlaying`, Undo, Pad-Umrechnung
  identitätsgebunden an `LaneData`), `replaceTimeSignature` ohne Undo für Laden/Neu. Preset:
  optionaler Schlüssel `timeSignature` ("7/8"), Dekodieren wirft nie (ungültig → 4/4).
- Zeitbasis unverändert 24 Pulse je Viertel; Pulse je Takt = 96·Z/N. `Song.pulsesPerBar` (96)
  bleibt nur 4/4-Vorgabe.
- Tick-Pfad: `PlaybackStateBundle.meter`; der Tick setzt `rtPulsesPerBar` und die Taktart von
  `HostSync` beim Sitzungswechsel (Puls 0) — innerhalb einer Sitzung ändert sie sich nicht
  (Main ändert sie nur im Stillstand). Taktanker, Songwechsel und Horizontprüfung rechnen damit.
- Main: `SongPlanner.schedule(pulsesPerBar:)`; Loop-Speicher `AudioLoopStorage.barFrames(quarters:)`
  mit Vierteln je Takt; neu angelegt wird bei abweichender Taktlänge (statt nur abweichendem
  Tempo). Vorhandenes Material behält `barFrames`.
- Plug-ins: `HostSync.meterBits` (Atomic, Z·256+N); `musicalContextBlock` meldet Zähler/Nenner,
  `currentMeasureDownbeatPosition` = ⌊Beat/Viertel-je-Takt⌋·Viertel-je-Takt (Beat in Vierteln).
- Pad-Lane: Auswahl `TimeSignature.padSixteenths` (1–3 Schläge unter einem Takt, 1/2/3/4/8
  Takte), `LaneData.ratioOptions(_:)` nimmt die Taktart; `clampToValidRanges` erlaubt ganze
  Sechzehntel 1…2048. Nachweis: `TimeSignatureTests`.

---

## Kanal-EQ (ab v1.18.11)

- Modell `ChannelEQ` (8 Bänder, feste Arten und Reihenfolge), je Kanal `InstrumentChannelData.eq`;
  optionaler Presetschlüssel `eq`, nur bei Abweichung von der Grundeinstellung geschrieben;
  `clamp` ersetzt falsche Bänderzahl/-arten durch die Grundeinstellung.
- DSP: die Gain-Stufe des Kanals (`Live.gain`, `AVAudioUnitEQ`) hat `ChannelEQ.unitBandCount` =
  14 Stufen (Low Cut 4, Low Shelf, 4 Glocken, High Shelf, High Cut 4); `globalGain` bleibt der
  Fader. `InstrumentRack.apply(_:to:)` schreibt nur geänderte Bandwerte (Main); Parameter der
  Einheit sind threadsicher, nichts im Tick- oder Render-Pfad ändert sich.
- Gemessenes Verhalten der Einheit (Grundlage der Anzeige, `ChannelEQTests`): Glocke =
  RBJ-Peak, `bandwidth` in Oktaven zwischen den Punkten halben dB-Gewinns (Q → Oktaven über
  `asinh`); Shelf: `bandwidth` ohne Wirkung, halber Gewinn an der Ecke (RBJ S = 1);
  `.highPass`/`.lowPass`: Butterworth 2. Ordnung, `bandwidth` ohne Wirkung. Cut mit n Stufen:
  Ecke je Stufe f·(2^(1/n)−1)^(±1/4), Summe −3 dB bei f (Tiefpass nahe 3 kHz ≤0,2 dB daneben,
  Frequenzverzerrung).
- Anzeige rechnet dieselben digitalen Biquads (`Biquad`) bei der Geräterate. Nachweis: Kurve
  gegen Offline-Render der Einheit (Sinus, ≤0,3 dB einzeln, ≤0,5 dB kombiniert).
- UI: `ChannelEQThumbnail` im Zug, Editor als Popover (`ChannelEQEditor`); Ziehen hält einen
  lokalen Entwurf (`EQDraft`) und schreibt höchstens alle 40 ms ins Rack.

---

## Umbau des Graphen bei laufender Engine (ab v1.18.10)

Gemessen (AVAudioEngine, Einzelversuche): bei laufender Engine greift `connect(_, to: mainMixer)`
nur, wenn der Zweig darüber schon eine Quelle hat (Instrument, Quellknoten). Dann bereitet die
Engine alle Knoten des Zweigs vor — kein Neustart. Ein Zweig ohne Quelle (Gain → Mixer) kommt an
der laufenden Summe nie an; ein später darunter gehängtes Instrument bleibt stumm (Befund
v1.13.6). Effekte in einen hängenden Zweig einfügen oder tauschen funktioniert direkt.

- Kanalausgang (`Live.mixer`) hängt bei laufender Engine erst mit Quelle an der Summe
  (`InstrumentRack.hook`, `Live.hooked`); bei stehender Engine sofort. `rewire` ruft `hook`
  nach dem Verbinden der Kette; `rebuildGraph` setzt `hooked` zurück und hängt neu.
- `AudioGraph.adopt` (Stopp + Start, alle Kanäle setzen aus) ist nur Rückfall, wenn ein Knoten
  danach keine Renderressourcen meldet; das Diagnoseereignis `restart` steht nur bei einem
  tatsächlichen Neustart.
- Bewusst mit Neustart: `setRenderRate` (neues Format des Instruments).
- Nachweis: `GlitchFreeLoadTests` (Neustarts, Sample-Zeit-Lücken eines unbeteiligten Kanals,
  Render-Zähler des neuen Instruments, Ressourcen von Loop-Kanal).

---

## Host-Blöcke nur ohne gleichzeitigen Zugriff (ab v1.18.9)

Befund iMac (macOS 12.7.6, Absturzbericht AUHostingServiceXPC): Odin2 ruft im Render
`getCurrentPosition` → `transportStateProc` → leerer Funktionszeiger, SIGSEGV. Ursache: FoF setzte
die Host-Blöcke bei jedem Neuverdrahten neu (Getter eines ausgelagerten Plug-ins ist leer), also
auch beim Effektwechsel, während das Instrument im Hostprozess renderte (Test: 7× bei 4 Wechseln).

Regel: Host-Blöcke werden gesetzt
1. bei der Installation, bevor das Plug-in in die Engine kommt;
2. vor jedem Start, solange die Engine steht (`AudioGraph.onWillStart`, vor `prepare`);
3. nach einem Start genau dann, wenn das Plug-in seither gerendert (`HostBinding.renders`), die
   Blöcke aber nicht aufgerufen hat (`calls` unverändert, Prüfung nach 0,3 s) — dann ruft sie im
   Hostprozess niemand, es gibt keinen Wettlauf (A17-09: ein Neustart verliert sie dort).
Nie im laufenden Betrieb bei einem Plug-in, das sie benutzt. Annahme: Plug-ins, die die Blöcke
nutzen, fragen je Block (JUCE: jeder `processBlock`); ein Plug-in, das seltener als alle 0,3 s
fragt, bekäme sie nach einem Start einmal erneut gesetzt.

## Abtastrate des Instruments je Kanal (ab v1.18.9)

Messung (Test `DecentSamplerProbeTests`, nur mit Steuerdatei): Decent Sampler 1.42.1 gibt ein
44,1-kHz-Sample bei 44,1 kHz bitgenau aus (−134 dB Restfehler), rechnet es bei 48/96 kHz aber
grob um (−35,7 dB, auch bei feiner Ausrichtung) — hörbar an Becken/Snares. Über das FoF-Rack und
über eine nackte Engine identisch: FoF fügt nichts hinzu. DS bei 44,1 kHz + Umrechnung durch den
Mischer der Engine: −62 dB.

- `InstrumentChannelData.renderRate` (optional, Schlüssel `renderRate`; 44,1/48/88,2/96 kHz,
  nil = Geräterate). Weicht sie ab, steht hinter dem Instrument eine `AVAudioMixerNode` als
  Umrechnungsstufe (`Live.rateStage`); die erste Verbindung trägt die eigene Rate
  (`AudioGraph.connectChain(headFormat:)`). Umstellen bei laufendem Instrument: kurzer
  Engine-Neustart, Observer neu (Frames je Host-Tick aus der neuen Rate).
- **Timing gemessen** (Abstände von 12 Einsätzen zu Future-Zeitstempeln über die
  Kanal-Warteschlange): Streuung 0,008 ms (Geräterate) bzw. 0,011 ms (44,1 kHz), Versatz der
  Stufe 0,04 ms — kein Ausgleich nötig. Offen: die erste Note nach dem Laden lag in beiden Fällen
  4,4 ms später als die übrigen (Ursache nicht geklärt, FoF oder DS).
- Bedienung: Kontextmenü des Kanalzugs „Abtastrate des Plug-ins"; der Instrumentplatz zeigt eine
  abweichende Rate an.

## Geräte von Aufnahme und Wiedergabe (ab v1.18.7)

- **Quelle der Wahrheit** ist das Gerät, an dem die laufende Engine hängt
  (`kAudioOutputUnitProperty_CurrentDevice` ihrer Ein- bzw. Ausgabe-Einheit, `AudioDevices`),
  nicht der Systemstandard. Der Standard erscheint nur als „wird beim nächsten Start benutzt"
  bzw. — läuft die Engine noch am alten Gerät — als ausdrücklicher Hinweis auf die Abweichung.
- `AudioDeviceState` (Besitzer `AudioLoopController`, eigenes Zustandsobjekt) hält Eingang und
  Ausgang getrennt: läuft, Gerät, Kanäle, Abtastrate, Systemstandard, Fehler. Abgleich bei
  jedem Start/Stop/Neustart beider Engines und über CoreAudio-Listener (Standardgeräte,
  Geräteliste) auf Main. Nur die Blätter `LoopDeviceLabel`/`LoopDeviceSection` beobachten ihn.
- **Latenz:** Aufnahmeausgleich und Loop-Latenz nehmen die Werte des tatsächlich benutzten
  Ein-/Ausgabegeräts (vorher: Systemstandard, falsch, sobald beide auseinanderliefen).

## Zeilenidentität über Patterns (ab v1.18.6, Codex A17-12)

Jede Spur trägt `TrackData.row` (UUID). Die Spuren derselben Zeile in allen Patterns teilen
ihn; `id` bleibt je Instanz eindeutig (ViewModels, Snapshot, ModelWriter).

- **Strukturbefehle** (Verschieben, Einklappen, Löschen, Duplizieren, Einfügen nach) bekommen
  eine Nummer im aktuellen Pattern, lösen sie in dessen Zeile auf und wirken in jedem Pattern
  auf die Spur dieser Zeile. Ein Pattern ohne die Zeile bleibt unberührt.
- **Verschieben:** die Zeile kommt in jedem Pattern vor die erste Zeile, die im aktuellen
  Pattern danach unter ihr liegt und dort vorkommt, sonst ans Ende. Vorher/Nachher je Pattern
  wie seit v1.17.7 (exakt invers).
- **Neue Zeile:** Hinzufügen/Einfügen legt eine Zeile für alle Patterns an; Duplizieren
  ergibt eine neue Zeile direkt unter der Quelle. Pattern einfügen (Zwischenablage) und
  `freshCopy` behalten die Zeile.
- **Presetformat:** optionaler Schlüssel `row` je Spur (immer geschrieben). Fehlt er (Dateien
  vor 1.18.6) oder in aufgefüllten Plätzen, vergibt `Pattern.assignMissingRows` die Zeile nach
  Nummer — genau die bisherige Bedeutung. Ältere FoF-Versionen ignorieren den Schlüssel.
- Nicht über die Zeile: Spurinhalte (Steps, Name, Ausgang …) bleiben je Instanz und Pattern.

## Zerlegung des Racks (ab v1.18.0, Codex A17-10)

Ziel: genau ein Besitzer je veränderlicher Ressource, schmale Schnittstellen; `InstrumentRack`
bleibt Fassade. Abnahme je Schritt: weniger Zugriffsrechte, nicht nur kleinere Dateien.

| Besitzer | Besitzt | Liest vom Rack | Schreibt ins Rack | seit |
|---|---|---|---|---|
| `ParameterCatalog` | Parameter-Caches je Installation, Baumbeobachtung, Zielauflösung | `ParameterCatalogHost`: Kanaldaten, Einheiten, Status, Effekt-Warteschlange | nichts (`onChange` → Rack löst Routing neu auf) | 1.18.0 |
| `RackDiagnostics` | Proben-Vergleichsstände, AU-Beobachtung (Preset/Baum/Zustand) | nichts — bekommt je Probe `Probe` (Momentaufnahme) | nichts (schreibt nur in `AudioDiagnostics`) | 1.18.1 |
| `AudioGraph` | `AVAudioEngine` (Anlegen, Start/Stop, Neustart beim Aufnehmen neuer Knoten, Rücksetzen), Summe (Master-Gain, Lautstärke, Summen-Tap), Mischformat, Beobachtung Geräte-/Formatwechsel | nichts — das Rack reicht Ketten (`connectChain`/`disconnect`) und Knoten (`adopt`) | nichts; meldet `onStarted` (Rack: Fehler/Lauf veröffentlichen, Host-Blöcke bestätigen, A17-09) und `onConfigurationChange` (Rack: Neuverdrahtung) | 1.18.3 |
| `AudioLoopController` | Block der Loop-Kerne, Taktanker, Material (`AudioLoopAssets`), Eingangs-Engine, Anzeigen und ihre Abfrage, Latenzmessung, Speicher-/Ladeaufträge | `AudioLoopHost`: Loop-Kanäle (Reihenfolge, Einstellungen), Abtastrate des Ausgangs, Lauf der Engine | nur über `AudioLoopHost`: `loopConfigured` (Rack setzt Gates, Routenlatenz), `loopSettingsMeasured` (Messergebnis in die Kanaldaten), `loopProjectChanged` | 1.18.4 |
| `PluginLifecycle` | Laden (nur out-of-process, Test-Ersatz), Klangzustand lesen/setzen, Host-Bindung (Anlegen, Bestätigen nach dem Verdrahten, Wiedereinsetzen nach Engine-Starts), Render-Observer von Instrument und Effekt, Editorfenster (je Instrument bzw. Effekt-Token, angeforderte getrennt geführt) | nichts — bekommt Einheit, Warteschlange (unretained) und Bindung je Aufruf | nichts (schreibt nur in `AudioDiagnostics`) | 1.18.5 |

Belegung: das Rack meldet jeden Slot (`occupy`/`vacate`, auch Kanäle ohne Loop), der Kern folgt
der Belegungsepoche der Kanal-Warteschlange wie bisher. Abbau: das Rack hält zuerst Engine und
Eingang an, dann werden Warteschlangen und (mit der Steuerung) die Loop-Kerne freigegeben — die
Render-Rückrufe lesen beide (in 1.18.3 lag der Stopp erst nach der Freigabe der Warteschlangen).

Jeder Start und Neustart der Engine läuft über `AudioGraph.start()` und damit über `onStarted` —
kein Weg kann die Bestätigung der Host-Blöcke mehr auslassen. Kanalknoten (Fader, Kanal-Taps,
Gate, Loop-Quellen) gehören dem Rack (`Live`).

Editorfenster (v1.18.5): ein Editor, der geschlossen wird, bevor sein Fenster eintrifft
(entfernter Controller kommt asynchron), wird verworfen statt verwaist geöffnet; ein zweiter
Aufruf während des Anforderns öffnet kein zweites Fenster. Vorher hielt `Live` die Fenster
schwach gebunden — nach dem Entfernen eines Kanals konnte ein Editor ohne Besitzer erscheinen.

Beim Rack bleiben: Kanalliste und `@Published`-Zustand, `Live` (Knoten, Slot, Tokens,
Bindungen), Slot- und Effekt-Warteschlangen-Belegung, Verdrahtung der Kanäle, Mix,
Routenlatenz, Wächter. Damit ist die Zerlegung aus A17-10 abgeschlossen (Rack 2236 → 1473
Zeilen); weitere Schnitte nur bei neuem Anlass.

## Schreibwege und Undo-Vertrag (v1.17.8, Codex A17-11)

Alle Wege laufen auf Main. „Dirty" = `hasUnsavedChanges`; „Snapshot" = Playback-Neuaufbau.

| Aktion | Weg | Undo | Dirty | Snapshot |
|---|---|---|---|---|
| Steps, Länge, Ratio, Tonhöhen, Name, Farbe, Drum-Modus, Offset, Skala | `ModelWriter` | ja | ja | bei Playback |
| Ausgang (Externes MIDI ▸ Kanal, Instrumentenkanal) | Engine `setMIDIOutput`/`setOutput` | Ausgang ja, Kanal nein | ja | ja |
| Richtung, Mute, Solo, MIDI-Kanal | `ModelWriter` | nein (bewusst: Spielhandlung; Kanal seit jeher ohne Undo) | ja | bei Playback |
| Spur anlegen/einfügen/duplizieren/löschen | Engine `…Undoable` (Platzierungen, Transaktion) | ja | ja | ja |
| Spur verschieben | Engine `moveTrackUndoable` (`TrackOrder`) | ja | ja | ja |
| Spur ein-/ausklappen | Engine `setTrackCollapsedUndoable` (`CollapseChange`, `viewChanged`) | ja | ja | nein |
| Song (Szenen, Länge, Schleife) | Engine `setSongUndoable` | ja | ja | ja |
| Loop-Material (Durchgang zurück, Löschen) | Engine `undoAudioLoopPassUndoable`/`clearAudioLoopUndoable` (versionsgebunden) | ja | ja | — |
| Loop-Einstellungen (Takte, Eingang, Gate) | Rack | nein | ja | — |
| Loop-Material laden (Audiodatei, v1.20.33) | Engine `importAudioLoopUndoable` (versionsgebunden) | ja | ja | — |
| Loop-Aufnahme (v1.20.37) | Engine `registerLoopTake` nach `loopTakeFinished` (erste: Leeren; Overdub: letzter Durchgang, versionsgebunden) | ja | ja | — |
| Effekt ziehen (verschieben/tauschen/kopieren, v1.20.37) | Rack `transferEffect` | nein | ja | — |
| Learn (Akkord in Step, v1.20.37) | Engine `handleLearnKey` → ModelWriter `.setSteps` | ja | ja | — |
| Abspielart; Slice-Modus beim Wählen einer Loop-Spur als Ausgang (v1.20.30/32) | Rack | nein | ja | — |
| Mixer (Pegel, Pan, Mute/Solo Kanal, Kanal-EQ), Plug-ins, Effektkette, Sampler-Instrument laden | Rack | nein | ja | Routing |
| Aux-Kanal anlegen/entfernen, Aux-Eingang wählen, erneut verbinden (v1.19.0) | Rack `addAuxChannel`/`removeChannel`/`setAuxInput`/`retryAuxInput` | nein | ja | Routing |
| KI-Pattern übernehmen (v1.20.54/65) | Engine `adoptAssistantPattern` (`installPattern`, Stillstand) | ja (Pattern) | ja | ja |
| KI-Kanäle, Instrumente, Klang, Effekte beim Pattern-Übernehmen (v1.20.70) | Engine `applyAssistantInstruments` → Rack | nein | ja | Routing |
| Klang aus dem Katalog laden (Klangsuche, KI-Rezept `"sound"`, v1.20.75) | Rack `loadCatalogSound`/`deliverCatalogSound` (SysEx) bzw. `applySound` (Plug-in-Zustand `jucePluginState`, v1.20.148), ggf. Plug-in laden | nein | ja | Routing beim Plug-in-Wechsel |
| KI-Pattern erweitern (v1.20.78) | Engine `adoptAssistantExtension` (`installPattern`, Stillstand, Inhaltskennwert) | ja (Pattern) | ja | ja |
| Version sichern / wiederherstellen (v1.20.78) | Engine `saveVersion`/`restoreVersion` (`ProjectVersions`; Wiederherstellen wie Laden, vorher Sicherung) | leert Undo (Wiederherstellen) | ja | ja |
| KI-Projekt übernehmen (v1.20.54, mit Kanälen ab v1.20.70) | Engine `loadAssistantProject` | leert Undo | ja | ja |
| CC-Ziel lernen (v1.20.108) | `ParameterLearn` → `ModelWriter` `.setCCLaneParameter` | ja | ja | bei Playback |
| MIDI-Regionen und Noten (Regionsspur, Piano Roll, v1.20.93) | `ModelWriter` `.setRegions` (live ohne Undo, Abschluss je Geste/Taste) | ja | ja | bei Playback |
| MIDI-Aufnahme (v1.20.93, Vertrag v1.20.105) | `MIDIRecorder` je Lauf (Pulseinträge des Ticks) mit Lane-Belegung, Abschluss `.setRegions` nach Grenze und Nachfrist | ja (ein Schritt je Take; Take vor Undo abgeschlossen; während einer Geste kein Undo) | ja | bei Playback |
| Länge der MIDI-Spur (v1.20.93) | `ModelWriter` `.setRatio` | ja | ja | bei Playback |
| Nudge je Step (v1.20.114) | `ModelWriter` `.setSteps` (Knopf: live ohne, Loslassen ein Schritt) | ja | ja | bei Playback |
| Humanize je Spur (v1.20.114) | `ModelWriter` `.setHumanize` (Knopf: live ohne, Loslassen ein Schritt) | ja | ja | bei Playback |
| Einfrieren/Auftauen (v1.20.113, auch automatisch) | Engine `freezeChannel`/`thawChannel` → Rack `setFreeze` | nein | ja (Schalter `frozen`) | ja |
| Laden/Neu | Engine Preset-IO | leert Undo | nein | ja |

Neue Aktionen: Zeile ergänzen. Undo heißt immer identitätsgebunden mit gemerktem Vorzustand
(keine Gegenbewegung mit Indizes, keine Wiederholung nicht-deterministischer Aktionen).

## Effekt-Identität und Parameterkatalog (v1.17.8)

- **Instanz:** Jeder Effekt trägt `PluginRef.instance` (neu bei jeder Einfügung, auch beim
  Austausch auf einem Platz). `replaceAll` vergibt fehlende und doppelte Instanzen neu.
  Umordnen ändert sie nicht.
- **Ziel:** `ParameterRef.effectInstance` ist maßgeblich; `effect` (laufende Nummer) wird für
  ältere Versionen weiter geschrieben, aber nur ohne Instanz ausgewertet. Ältere Ziele bindet
  `bindLegacyEffectTargets` einmal direkt nach dem Laden. Fehlt die Instanz → Ziel offen.
- **Parameterbaum:** KVO auf `parameterTree` (Instrument über die Diagnose-Beobachtung, Effekte
  je Token) leert den jeweiligen Cache auf Main und ruft `onRoutingChange` (Snapshot-Ziele neu).

## Spurbefehle und Kanalpuffer (v1.17.7)

- **Verschieben:** `trackMovePlan` erfasst je Pattern die Instanzfolge vorher/nachher;
  `applyTrackOrders` setzt sie identitätsgebunden. Undo = Vorher-Folge, nie Gegenbewegung mit
  Indizes. **Einklappen:** `CollapseChange` (Instanz, Wert) vorher/nachher; Signal
  `viewChanged` (nur `TrackViewModel`), kein `changed` → kein Snapshot, aber Dirty-Flag.
- **Strukturtransaktion:** `withStructureTransaction` unterdrückt die `$tracks`-Senken und baut
  die Abos am Ende einmal auf (Insert/Remove/Move über alle Patterns).
- **Kanalpuffer:** Ereignisringe/Wartelisten (`AUEventRing`, `AUEventQueue`), Loop-Arbeitspuffer
  und `AudioSampleRing` liegen in `ZeroedMemory` (anonyme mmap-Seiten, null = gültiger Wert).
  Main belegt sie real (`prefault`), bevor sie aktiv werden: Instrument-Warteschlange und
  (bei Loop-Kanälen) Loop-Kern in `install`, Effekt-Warteschlange in `reserveEffectQueue`.
  Echtzeit-Pfade berühren nur Puffer aktiver Kanäle; Eingangs-Render und Songende fassen bei
  unbenutzten Kanälen nur Atomics an. Notenbuch bleibt fest belegt.

## Host-Zeitvertrag der Plug-ins (v1.17.6, ersetzt die Zeitangaben von v1.17.2)

- **Sitzung:** `beginSession(session)` im Tick mit der Snapshot-Sitzungsnummer setzt Anker,
  Startzeit und Ende zurück. Startzeit = Host-Zeit des ersten Ankers (Puls 0).
- **Anker:** Ring von `ringSize` = 32 Pulsankern (Puls, Host-Zeit, Tempo). Eine Abfrage zur
  Zeit h benutzt den jüngsten Anker mit Zeit ≤ min(h, Ende); gibt es keinen, den ältesten.
  Vorlauf des Ticks ≤ Intervall + Sicherheitsabstand + Verspätung = wenige Pulse.
- **Sample-Position** = (min(h, Ende) − Start) in Samples der Ausgangsrate des Plug-ins.
  Unabhängig vom Tempo; FoF springt nicht, jede Sitzung beginnt bei 0.
- **Ende:** wird nur früher (CAS). Schreiber: Tick am Songende (`end(at:)` auf dem geplanten
  Endpuls, ohne Main) und Main beim Benutzer-Stop (`stop(at:session:)`, wirkt nur auf die
  genannte Sitzung). Ab dem Endpuls veröffentlicht der Tick keine Anker mehr.
- **`.changed`:** Wechsel von Lauf oder Sitzung, einmal gemeldet (atomarer Austausch in der
  Bindung) — auch wenn ein Plug-in aus mehreren Threads fragt.
- **Bindung:** `HostBinding` je Installation (Blockzeit vom Vor-Render-Observer, Ticks je
  Sample, Aufrufzähler). Blöcke halten HostSync, Bindung und Warteschlange stark — kein Zugriff
  auf Rack-Speicher, der mit dem Rack verschwindet. Installation: vor dem Einhängen und, falls
  der Getter danach leer ist, einmal nach dem Verdrahten (Diagnose
  `hostBlocksInstalledAfterWiring`). Kein periodisches Neusetzen. Nachweis der Wirkung:
  Zähler > 0 im echten Renderpfad (Test `HostSyncRealPluginTests`, Diagnose `hostCalls`).
  **Ursache und Behebung (v1.17.10):** Startet die Audio-Engine neu (`adoptNewNodes` beim
  Laden eines weiteren Plug-ins, Wiederherstellung, Start), kann ein ausgelagertes Instrument
  seine Blöcke verlieren (Getter leer, es rendert, 0 Aufrufe). `reaffirmHostBindings()` setzt
  nach jedem dieser Ereignisse und nach `rewire` fehlende Blöcke derselben Bindung neu
  (Zähler `reinstalls`, Diagnose `hostBlocksReaffirmed`). Beleg im Testbericht
  `fof-hostsync-real.txt`: `instReinstalls=1`, danach Aufrufe.

## Spurzeilen: verschieben, einklappen, 64 Kanäle (v1.17.3)

- **Verschieben** (`moveTrack(from:to:)`) wirkt in allen Patterns auf denselben Index, weil
  Zeile n überall dieselbe Spur ist; Patterns mit weniger Zeilen so weit möglich. Instanzen
  bleiben erhalten, Runtime-Bindung (Slot + Epoche) reist im Snapshot mit — der Tick braucht
  nichts Neues. Ende über `structureDidChange`, Undo als Gegenbewegung. Folge: ohne Song
  bestimmt die neue Zeile 0 die Patternlänge.
- **Einklappen** (`TrackData.isCollapsed`) ist reine Ansicht, nicht im Snapshot; gesetzt für den
  Index in allen Patterns, `changed` je Spur. Preset: optionaler Schlüssel `collapsed`, nur bei
  true kodiert; `freshCopy` übernimmt ihn.
- **Kanäle:** `InstrumentRack.maxChannels = 64` (Instrument-Warteschlange ~100 KB, Loop-Kern,
  Notenbuch-Port je Kanal, fest in `init`). Effekt-Warteschlangen `AUEventQueue(ringCapacity:
  256, pendingCapacity: 128)` — sie tragen nur Parameterwerte. `pendingCapacity` ist jetzt
  Eigenschaft der Instanz (Entnahmegrenze je Block). Loop-Markierung im Tick: `UInt64`; mehr
  als 64 Kanäle bräuchten eine andere Markierung.
- **Ansicht:** `TrackRowChrome.swift` — `TrackNameField`, `TrackRowEdge` (Einklappen, Ziehgriff),
  `CollapsedTrackRow`.
- **Ziehen (v1.17.10, ersetzt das Ablegen von v1.17.4):** eigene `DragGesture` am Griff im Raum
  `fofTrackList`; `TrackDragState` (MainView hält es als `@State`, beobachtet nicht) rechnet die
  Zielzeile aus den Zeilenmitten (`TrackRowFramesKey`) und den Versatz der übrigen Zeilen;
  nur das Blatt `TrackDragOffset` beobachtet. Loslassen (v1.18.2) → `settle`: die Zeile gleitet
  animiert auf ihre Ruhelage in der Lücke; danach `moveTrackUndoable` und Zurücksetzen in einer
  Transaktion ohne Animation (Lage stimmt schon, nichts springt).
- **Ablegen (v1.17.4):** `DropDelegate`, Vorschlag `.move` (kein Kopier-Plus). Obere/untere
  Zeilenhälfte = Lücke `trackIndex`/`trackIndex + 1`; `moveDestination(from:gap:count:)` ist
  die einzige Umrechnung Lücke → Zielzeile (nil = keine Bewegung, dann keine Linie). Verschoben
  wird nach dem Inhalt des Ziehvorgangs (UUID); `TrackDragSession.draggedID` dient nur der Linie.
  Linie mittig im Zeilenabstand (`halfGap` = halber `VStack`-Abstand der MainView).
- **Step-Leiste eingeklappter Spuren (v1.17.4):** Canvas mit der Zelllage des Rasters
  (`CollapsedStripLayout` = `distributedStepWidth` + `stepGridLeadingPad`), scrollt über
  `laneScrollShift`, Playhead nur im Blatt `CollapsedPlayhead`. Seit v1.17.5 LED je Step wie
  im Raster (`ledCenter`), Playhead = helle LED, kein Rahmen. Als Overlay eingehängt, damit
  die Lane-Breite die Zeile nicht verbreitert.

## Nachprüfung 1.16.0 (v1.16.1)

Grundlage: Codex-Nachprüfung von v1.16.0 (V16-1 bis V16-6, `.agent_handoff/latest_codex_architektur.md`).
Planung und tatsächliche Ausführung sind unten getrennt benannt.

**Songende unabhängig von Main (V16-1).** Erreicht der Tick `stopAtPulse` (einmal je
Sitzung), plant er auf `outTime` dieses Pulses: Loop-Fenster schließen (wie bisher),
`NoteOutput.endAllNotes(at:)` — jede Note mit offenem Off bekommt ihr Off zu
min(geplantes Off, Ende); liegt ihr letztes On schon dahinter (Ratchet/Swing/Offset), direkt
nach diesem On, nie davor — und `midi.sendStopRT(at: Ende + 1)`. Für MIDI geplant heißt: mit
Zeitstempel an CoreMIDI übergeben; für Instrumente: in deren Warteschlange, der Render setzt
den Sample-Offset. Main (`stopIfSongEnded`) hält danach Anzeige und Transport an und sendet
für das Songende weder `flushOutput` (würde genau diese Offs verwerfen) noch ein zweites
0xFC; Benutzer-Stop bleibt unverändert sofort. Sitzungsbindung wie v1.15.2. Test:
`TransportPlanTests/songEndFinishesMIDIWithoutMain` (250 ms und 1 s Main-Ausfall: keine
Anschläge ab dem Ende, gehaltener Drone endet auf dem Endpuls, kein Off dahinter, 0xFC genau
einmal auf Ende + 1, Buch leer, kein zweites 0xFC von Main). **Offen:** Gerätenachweis
(hörbares gemeinsames Ende MIDI/AU/Loop über Loopback-Aufnahme).

**Speichern ohne synchrone Kodierung (V16-2).** `saveDataAsync`: Main ruft
`captureStates`, sammelt je Loop-Kanal einen Auftrag (`AudioLoopAssets.SaveJob`: fertige Datei
oder unveränderlicher Speicher + Version) und kodiert das Modell ohne Loops. Fehlende Loops
kodiert ein Hintergrund-Thread; `PresetManager.merge` setzt sie unter `audioLoops` ein. Das
Ergebnis füllt den Vorkodier-Speicher (nur bei unveränderter Version). Konsistenz: Modell und
Material sind der Stand beim Aufruf. `PresetEditorState.changeEpoch` zählt jede
Änderungsmeldung; der Indikator wird nur zurückgesetzt, wenn seit dem Speicherbeginn keine kam.
Ein Speichervorgang zur Zeit (`saveInFlight`). Gemessen -O: synchron 231 ms, Main-Anteil 4,2 ms. Die Dialogpfade (Laden, Neu, Beenden über
`.terminateLater`) laufen mit Fortsetzung. `saveData()` bleibt synchron für Tests/Messungen.
Gemessen (Debug, 4 Loops à 4 Takte, 48 kHz, Cache-Miss): synchron 1168 ms, Main-Anteil
asynchron 4,4 ms (`SaveAsyncTests/cacheMissEncodesOffMain`, Messdatei `fof-save-async.txt`).

**EXT-Vorlauf und Einzelboden (V16-3).** Der EXT-Vorlauf enthält jetzt die Offsetreserve
(größter negativer Spuroffset), wie INT. Zulässiger Spuroffset in beiden Modi ±50 ms
(`TrackData.maxTimingOffset`, Bedienung und Decode). Einzelboden: ein Ereignis, das trotz
Verschiebung vor „jetzt + 1 ms" läge, wird dorthin begrenzt und gezählt — bei fristgerechten
Ticks tritt das nicht ein, da beide Vorläufe Overshoot und Reserve enthalten. Test:
`externalClockCoversTheFullNegativeOffsetRange` (−50 ms, Puls über den MIDI-Callback in
Echtzeit: genau 50 ms früher, kein Einzelboden).

**Renderkosten (V16-4).** `renderCostAtFullLoad` misst je Block Thread-CPU-Zeit
(Arbeitskosten, ohne Preemption) und Wandzeit (mit Scheduler-Störung). Grenzen: CPU p95 < 500 µs
und CPU-Maximum < Blockzeit 1333 µs; Wandzeit-Überschreitungen werden gezählt, p95/p99/max
immer in `fof-render-cost.txt` abgelegt.

**Rote Tests im Volllauf (V16-5).** Ursache: Main stand im parallelen Volllauf zeitweise
über 10–20 s nicht zur Verfügung — synchrone Main-Tests mit verschachteltem
`RunLoop.main.run` (der in einem Main-Job die Main-Queue nicht abarbeitet) und das 60-s-XCTest
mit `Thread.sleep` hielten Main am Stück. Eingegrenzt per Teilläufen: RT3b/S01 mit den
GUI-Suites rot, mit jeder einzeln grün. Die RT3b-Tests zählten die Wartezeit auf Main zu
stop() hinzu, der S01-Deinit-Test ließ den Reader nach 20 s von selbst los (danach war die
Freigabe korrekt). Behoben: Langläufer und Szenen-Render suspendieren (`Task.sleep`) statt zu
blockieren; RT3b misst die Dauer von stop() im Main-Block (< 2 s; Wartezeit auf Main bis
120 s); der S01-Reader parkt bis 120 s und der Test prüft, dass er während der Publikationen
geparkt war; die Sonde sitzt auf der tatsächlich gehaltenen Box (`_s01ProbeHeldBox`; ein
nachgereichtes Publish konnte die beim Aufbau aktuelle Box vor dem Erwerb ablösen). Ergebnis:
Volllauf 614 bestanden, 0 rot (Ergebnisbundle und Zahlen in
`.agent_handoff/fof-measurements-v1.16.1.txt`). **Offen:** Monterey/Intel-Abnahme (Start,
Preset, Gesten, MIDI, AU-Laden, Gerätewechsel, Wiedergabe) — kein Gerät verfügbar.

**Messungen -O (v1.16.1).** Loop-Render 16 aufnehmende Kerne, 512 Frames, isoliert:
CPU median 452 µs, p99 635 µs, max 696 µs (Blockzeit 10 667 µs) — wie v1.15.2. Der Test
misst jetzt CPU (Grenze) und Wandzeit (Bericht) getrennt. **Offener Befund:** parallel zu
`SaveAsyncTests` (Hintergrund-Kodierung mehrerer MB, Engines mit Loops) steigt CPU p99 auf
4,2–4,8 ms, max bis 10,4 ms; mit anderen Suites nicht. Ausgeschlossen: Seitenfehler (`mlock`
der PCM-Blöcke ohne Wirkung) und Thread-QoS. Ursache nicht belegt; Gerätemessung (Speichern
während 16 Loops aufnehmen, Echtzeit-Thread) steht aus. AU-Ereignis-Render -O: CPU p95 2,8 µs,
max 23,9 µs.

**Positionskopf der Loop-Spur bei Play.** Die Anzeigeabfrage (`kickLoopDisplays`) lief nur
weiter, solange ein Kern spielt, aufnimmt oder scharf ist; beim Start war `playFrame` noch −1
(erster Tick ausstehend), die Abfrage startete nicht. Jetzt gilt zusätzlich: Transport läuft und
der Kanal hat Material (`transportRunning`). Test: `playheadPollingRunsWhileTransportPlays`. **Offen:** Monterey/Intel-Abnahme
(Start, Preset, Gesten, MIDI, AU-Laden, Gerätewechsel, Wiedergabe) — kein Gerät verfügbar.

**Schnitt Tick ↔ Rack (V16-6).** `TickKernel` hält statt des Racks `TickOutputs`
(Warteschlangen-Block, Loop-Kern-Block, `BarClock`, Besitzer nur als Lebensdauer-Anker);
`HostTime` übernimmt die Zeitumrechnung, die Engine-Namen leiten weiter.

---

## Zerlegung und Presetformat (v1.16.0)

Projektdatei (ab v1.20.20): Endung `.fof`, Typ `com.firstoffifth.project` (`UTType.fofProject`,
angemeldet in `Support/Info.plist`, das per `INFOPLIST_FILE` mit der erzeugten Info.plist
verschmilzt). Inhalt ist das JSON dieses Abschnitts. Öffnen aus dem Finder nur über
`AppDelegate.application(_:open:)`; die Szene trägt `handlesExternalEvents(matching: [])`.

Grundlage: Codex-Architekturreview, Punkte M4 (Ausgang als Fall) und M6 (Zerlegung). Stephan:
„erst zerlegen. Alte presets sind dann halt obsolet". Das Tick-Verhalten ist unverändert; der
Code ist verschoben, nicht neu geschrieben.

**Ausgang und Quelle als Fall (M4).** `TrackData.output: TrackOutput` (`.midi`,
`.instrument(UUID)`, `.audioLoop(UUID)`) ersetzt `instrumentID` + `isAudioLoop`;
`InstrumentChannelData.source: ChannelSource` (`.instrument(PluginRef?)`,
`.audioLoop(AudioLoopSettings)`) ersetzt `instrument` + `audioLoop`. Die alten Namen bleiben als
berechnete Eigenschaften; ihre Setter wirken nur innerhalb desselben Falls (eine Loop-Spur wird
nie zur Instrumentspur). Kodierung als Ein-Schlüssel-Objekt (`{"midi":{}}`,
`{"instrument":"<uuid>"}`, `{"audioLoop":"<uuid>"}`; Quelle `{"instrument":{…}|{}}` bzw.
`{"audioLoop":{…}}`). `output`/`source` sind Pflicht — **Presets vor 1.16.0 laden nicht**
(Formatbruch, kein Migrator). Loop-Spuren kodieren keine Lane; beim Laden entsteht eine
Standard-Lane. Routing: `InstrumentRack.route(for:)`/`routeEpoch(for:)` liefern −1, wenn Fall
und Kanalquelle nicht zusammenpassen (Instrumentausgang auf Loop-Kanal und umgekehrt). Test:
`AudioLoopTests/outputAndSourceAreExplicitCases`.

**Eigene Besitzer (M6).** Jeder Besitzer hält seinen Zustand allein; die Engine verdrahtet und
leitet für Main und Test-Hooks weiter.
- `TickKernel`: Tick-Zutritt (`activeTick`-CAS, Dekker-Paar mit `isPlayingRT`), Transport-
  Spiegel (`clockIsInternal`, `midiStartPending`), Tick-eigener Zustand (Runtime-Slots, PRNG,
  Aktivierung, Puls, Sitzung/Plan-Linie, Verspätung), Rückkanal-Atomics (Wechselstempel,
  Songende, Zähler) und `clockTick`/`tick`/`advanceSteps`. Abhängigkeiten (`SnapshotPublisher`,
  `NoteOutput`, Rack, MIDI, Ringe) sind unveränderliche Referenzen aus `init`; `displaySignal`
  setzt Main vor dem ersten Tick. Der Clock-Thread-Callback hält den Kern direkt (kein
  weak-Load der Engine im Tick).
- `SnapshotPublisher`: Hazard-Pointer-Protokoll (R1–R5/W1–W3), Publikation, Erwerb, Teardown.
- `NoteOutput`: Notenbuch, Ausgabe nach Ausgang, fällige Offs, Port-Epochen.
- `SongPlanner` (Werttyp, Main): Lauf, Plan, Endpuls, Horizont. `PlanLedger` (Main):
  Sitzungen, Plan-Linien, Zuordnung des Wechselstempels.
- `OutputWatchdog` (Rack): Wächter der Audioausgabe über Closures (Lesen, Erholen, Ergebnis).
`TickKernel` und `NoteOutput` entstehen in `SequencerEngine.init` auf Main (erzwungene
lazy-Initialisierung) — der Tick-Pfad löst nie eine Initialisierung aus.

**macOS 12.** `MACOSX_DEPLOYMENT_TARGET` bleibt 12.0 (Stephan: „12.0 behalten"). Ausweich-
stellen in `Views/Compat.swift`: `onValueChange(of:initial:_:)` (14+: `onChange(initial:)`,
sonst `onChange(of:perform:)` + `onAppear`), `hiddenScrollBackground()`; Tippen mit Ort über
`DragGesture(minimumDistance: 0)`; Fenstergröße über `idealWidth/idealHeight`; ⌥1–⌥9 über
`OptionDigitShortcut`.

---

## Nachprüfung und offene Punkte des Reviews (v1.15.2)

Grundlage: Codex-Nachprüfung von v1.15.1 (R1–R8) und die dort offenen T-/M-Befunde. Jeder
Vertrag unten hat einen eigenen Test; Gerätenachweise sind ausdrücklich getrennt benannt.

**Sitzung und Planlinie (R1, R6, R7).** Das Bundle trägt `session` (je Transportsitzung, im
Stopp/Start neu) und `planID` (je Planlinie). Der Tick setzt bei neuer Sitzung Puls 0 und
beginnt die Taktanker neu — unabhängig davon, ob Main einen vom Tick vorausgeschalteten
Songwechsel schon nachgezogen hat. Der Wechselstempel packt Sitzung(8) | Plan(12) |
Serial(12) | Puls(32); Main ordnet ihn über `planHistory` (letzte vier Linien, absolute
Serials) dem tatsächlich verwendeten Plan zu. Wechselt die Linie, während der Tick noch die
alte spielt, hält der Tick auf deren nächstem Schritt (`prevSteps`) und schaltet nicht weiter;
tiefere Ketten zählt `rtPlanConflicts`. Horizont: mit Loop 16 Wechsel, ohne Loop bis zum Ende
(begrenzt durch Runtime-Slots). Erschöpft: der Tick bleibt auf dem letzten Plan-Pattern und
zählt `rtHorizonUnderruns` (Diagnoseereignis „songPlan"). Tests: `TransportPlanTests`.

**Songende für alle Wege (R2).** Der Tick meldet das Ende mit seinem Host-Zeitpunkt; Main
plant `stop()` auf genau diesen Zeitpunkt (`pendingSongStop`, sitzungsgebunden) — MIDI-Flush,
Stop, AU-Stille und Offs kommen nicht mehr vor dem Ende.

**Eingang über Belegungswechsel (R3).** Der Eingangsblock schreibt weder Ring noch Speicher,
wenn die Belegung seit Blockbeginn gewechselt hat; der Speicher trägt `boundOccupancy`, die
Aufnahme prüft sie nach dem Erwerb. Test mit Haltepunkt mitten im Callback.

**CAF gegen Metadaten (R4).** Dekodieren verlangt CAF-Rate = JSON-Rate und Länge ±4096
Frames; die Umrechnung nimmt die tatsächliche Dateirate.

**Budget vor jeder Allokation (R5).** Statisches Hauptbuch `AudioLoopStorage.liveBytes` zählt
jeden lebenden Speicher (auch Undo-Kopien und im Struktur-Undo gehaltenes Material);
`fits(frames:)` vor Aufnahme, Duplizieren, Durchlauf-Undo, Laden (vor dem Dekodieren) und
Umrechnen.

**Ausgabezeit und Vorlauf (T2, T3, T8, R8).** Eine Verspätungsregel für alle Wege:
`outTime = tickTime + lateShift`; Noten, CCs, F8, Anker, Loop-Fenster und Songende werden
gemeinsam verschoben, nichts verworfen (F8 vorher teils gedroppt). Negative Spuroffsets
wirken vorzeichenrichtig (`shifted(_:bySeconds:)`). INT: `ClockSource.extraLeadNs` =
Ausgabepuffer + Reserve für negative Offsets + Routenlatenz — ändert nur den Weckzeitpunkt,
nie das Raster. EXT: `extLookahead` = Puls + 10 ms + Ausgabepuffer + Routenlatenz (auf ms
aufgerundet). Beide werden bei Tempo, Moduswahl, Start, Projektwechsel und jedem Umbau des
Audiographen (Geräte-/Pufferwechsel) neu gesetzt.

**EXT-Start ohne Main (0xFA).** Im Stopp ist die Startsitzung vorbereitet
(`armExternalStart`: Song-Anfang, Sitzung, Notenbuch, Snapshot). 0xFA/0xFB schalten
`isPlayingRT` direkt auf dem MIDI-Thread; der erste F8 spielt Puls 0, auch wenn Main noch
beschäftigt ist. Main zieht nur noch Anzeige und Wächter nach. RT-3-Vertrag dazu: nach
`stop()` im EXT-Modus liegt die Box der vorbereiteten nächsten Sitzung aus (nicht mehr
„kein Pointer"); die gestoppte Sitzung wird unverändert erst nach bewiesener Quieszenz
freigegeben, die Vorbereitung läuft erst nach dem Aufräumen (`stopCleanupPending`). Die
RT-3/S01-Tests prüfen das über die Sitzungsnummer (`expectStoppedSessionReleased`).

**Kodieren außerhalb von Main.** Ruhendes Material wird im Hintergrund vorkodiert
(`AudioLoopAssets.preencode`, gebunden an Speicherinstanz und Materialversion); Speichern
nimmt diesen Stand und kodiert nur, was sich seitdem geändert hat.

**Routenlatenz (T7).** AVAudioEngine gleicht Plug-in-Latenzen nicht aus. Je Kanal wird die
deklarierte Latenz (`AUAudioUnit.latency` von Instrument, Effekten, Gates; max. 100 ms)
gelesen — bei Laden/Entfernen und viermal je Sekunde im Wächter (Lookahead-Plug-ins ändern
sie zur Laufzeit). AU-Ereignisse gehen um diese Latenz früher in den Renderweg
(`AUEventQueue.setLatencyAdvance`), Loop-Quellen lesen um sie voraus
(`AudioLoopCore.setOutputAdvance`); die Clock plant um die größte Routenlatenz weiter voraus.
Nicht ausgeglichen: Latenz externer MIDI-Geräte (dafür bleibt der Spuroffset). Ob jedes
Plug-in seine Latenz korrekt meldet, ist nur per Messung (unten) zu belegen.

**Gerätetakt ≠ Hostuhr (T5).** Frame-Zeiten folgen `mRateScalar` des Zeitstempels statt der
Nominalrate. Aufnahme und Wiedergabe führen einen fortlaufenden Index (`LockedIndex`) mit
Totband ±1 Frame: Drift wird als einzelner Schritt ausgeglichen; ein wiederholter Index wird
bei der Aufnahme nicht doppelt addiert, ein übersprungener mit demselben Sample gefüllt;
Zeitstempel-Jitter unter einem Frame bewegt nichts. Bewusst ohne Interpolation (keine
Klangfärbung durch Bruchteilpositionen); Kosten: ein Ein-Sample-Schritt je akkumuliertem
Frame Drift (50 ppm ≈ 2,4 Schritte/s). Mithören: Füllstand gemittelt, Sollwert nach dem
Einschwingen, Korrektur um höchstens einen Frame je Block jenseits ±48 Frames. Zähler
`driftSlips`/`monitorSlips` in der Audio-Diagnose. Tests: `AudioLoopDriftTests`.

**Aufnahmelatenz messen (T4/M1).** Eingangs-Popover → MESSEN: der Kanal spielt einen Klick,
der per Kabel verbundene Eingang fängt ihn auf; gemessen wird zwischen den beiden
Gerätezeitstempeln. Damit enthält das Ergebnis genau die Anteile, die die Zeitstempel nicht
abbilden — es wird nichts doppelt addiert. Der Feinwert wird so gesetzt, dass
Automatik + Feinwert = Rundlauf − Vorauslesen der Kette. Die Automatik bleibt als
Ausgangswert ohne Kabel. **Gerätenachweis steht aus** (kein Kabel-Loopback am Prüfplatz).

**Loop-Zeile beobachtet nur ihren Kanal (M5).** `AudioLoopDisplay` je Kanal (Einstellungen,
Kernstatus, Fehler, Wellenform, Messung); veröffentlicht nur bei Änderung. Eine Abfrage
(10 Hz) läuft nur, solange ein Loop scharf ist, aufnimmt, mithört, spielt oder seine
Wellenform nachzieht; Wiedergabeort, Pegel-LED und Blinken sind eigene Blätter, die nur dann
einen Zeitplan haben. Fehler gehören dem Kanal (Eingangsfehler nur den Kanälen, die den
Eingang brauchen). Mixer-/Plug-in-Änderungen invalidieren die Zeile nicht (Test).

**Undo-Vertrag der Loops (M2).** Kanal-Einstellungen (Länge, Eingang, Mithören, Gate,
Ausgleich) folgen dem Kanalvertrag wie Fader/Panorama: kein Dokument-Undo. Material
(Löschen, letzten Durchlauf zurücknehmen) läuft über den Dokument-UndoManager und ist
versionsgebunden (`exchangeLoop(expected:with:)`): Undo/Redo wirkt nur, solange der Kanal
noch genau den Speicher trägt, den der Befehl hinterließ. Aufnahme ist Transport, kein
Dokumentbefehl.

**Besitz (M6, Teil).** `AudioLoopAssets` besitzt Loop-Material, nicht wiederhergestellte
Originaldaten, Vorkodierung, Codec-Aufrufe und Wellenform; `AudioLoopDisplay` den
Anzeigezustand. Das Rack bindet nur noch Speicher an Kerne und verwaltet Graph/Kanäle.

**Gemeinsame Kopfbausteine (N2).** `TrackMuteSoloButtons` für Step-, CC- und Loop-Köpfe;
Längenlabels der Pad-Steps über `Str.stepLength` (EN „2 bars", DE „2 T") statt im Modell.

**Nachweis v1.15.2.** Volllauf (Debug): 601 bestanden, 2 übersprungen, 3 rot — nur die
bekannten lastabhängigen `RT3bDeferredCleanupTests` (2) und
`S01SnapshotAcquireTests/deinitRunsOnPublisherNotOnReader`; beide Suiten isoliert 11/11 grün.
Dabei gefunden und behoben: das DEBUG-Assert in `teardownRTState` meldete das kurze
`activeTick`-Fenster eines nach `isPlayingRT = false` abbrechenden Ticks fälschlich als
Verletzung (Absturz des Testprozesses); es wartet dieses Fenster jetzt ab. Renderkosten
optimiert (-O, arm64, 14.11.2026): 16 Loops (mit Driftindex, Mithörregelung,
Ketten-Vorauslesen), 512 Frames @ 48 kHz — median 431 µs, p99 617 µs, max 672 µs bei
10 667 µs Blockzeit; Artefakt `.agent_handoff/fof-loop-render-cost-v1.15.2.txt`.

**Weiter offen.** M4 (TrackContent/ChannelSource statt Bool + Optional) ist eine
Presetformat-Änderung und bekommt ein eigenes Paket mit Kompatibilitätsplan. M6-Rest:
Zerlegung von `SequencerEngine` (Transport/Song-Plan, Snapshot-Publisher, Tick-Kern) und
des AU-Graph-Lebenszyklus im Rack. Gerätenachweise: Kabel-Loopback (Aufnahmelatenz,
Routenlatenz mit Lookahead-Plug-in, gemeinsamer Onset MIDI/AU/Loop), zwei getrennte Geräte
über Stunden (Drift).

## Konsolidierung nach dem Architekturreview (v1.15.1)

Grundlage: Codex-Review vom 14.11.2026 (`.agent_handoff/latest_codex_architektur.md`). Befund-IDs
in Klammern. Nachweise: `AudioLoopSafetyTests`, `SongTests/songAdvancesSeveralScenesWithoutMain`.

**Speicherfreigabe Loop-PCM (K1).** Dasselbe Protokoll wie S01, mit zwei Lesern: `bind`
publiziert den Rohzeiger seq_cst, `reclaim` lädt beide Hazards seq_cst; der Leser speichert
seinen Hazard seq_cst und lädt den Zeiger seq_cst erneut. Der Leser greift ohne Retain zu
(`Unmanaged` + `_withUnsafeGuaranteedRef`) — auf dem Audio-Thread kann damit weder ein
Release noch ein `deinit` laufen.

**PCM-Besitz (H2).** Samples liegen als atomare 32-Bit-Werte (`PCMChannel`, relaxed) —
gleichzeitiges Lesen (Wiedergabe, Anzeige, Speichern) und Schreiben (Aufnahme) ist kein
Datenrennen. Einziger Schreiber eines veröffentlichten Speichers ist der Eingangs-Render.
Undo und Löschen schreiben nie in veröffentlichtes PCM: Undo baut auf Main eine Kopie mit
vertauschtem Durchlauf und tauscht sie per `bind(keepUndo:)` ein, Löschen löst den Speicher.
Sample-übergreifende Konsistenz einer Speicherung während einer laufenden Aufnahme ist nicht
zugesagt (ein laufender Durchlauf kann teilweise enthalten sein).

**Undo-Kopie (H11).** Abschnitte zu 1024 Frames, je mit der Nummer des Durchlaufs, in dem sie
gesichert wurden. Erstes Schreiben in einen Abschnitt kopiert genau diesen. Kopierbudget je
Block `n / 1024 + 3` Abschnitte; darüber wird ausgelassen (`skippedFrames`), nicht kopiert.
Übersprungene Bereiche (Eingangsaussetzer) bleiben unmarkiert und werden beim Undo nicht
getauscht.

**Mithör-Ring (H1).** Atomare Lese-/Schreibindizes (Release/Acquire), Producer überschreibt
nie ungelesene Plätze (voller Ring: Rest verwerfen, `dropped`), Tiefenbegrenzung nur durch den
Consumer. Keine Driftregelung zwischen Ein- und Ausgangsgerät (offen, T5).

**Belegung (H7).** `AudioLoopCore.beginOccupancy(epoch)` übernimmt die Belegungsepoche der
Warteschlange desselben Slots (bei `install`/`uninstall`). `markActive` trägt die
`routeEpoch` des Snapshots; fremde Epochen werden verworfen, ein während der Meldung
gewechselte Belegung schließt das Fenster wieder (seq_cst-Gegenprobe). Eingangs- und
Ausgangs-Render setzen ihren Zustand (Aufnahme, Gate, Ring) beim ersten Block einer neuen
Epoche zurück.

**Taktanker je Sitzung (H4).** `BarClock.beginSession()` läuft im Tick-Thread im selben Tick,
der `rtPulse` auf 0 setzt — für Play, MIDI-Start aus dem Stopp und Neustart während der
Wiedergabe gleich. Einziger Schreiber der Anker ist damit der Tick-Thread. Main setzt nur das
Ende (`stop(at:)`; ein späteres Ende verschiebt ein früheres nicht). MIDI-Start aus dem Stopp
beginnt einen aktiven Song wie Play (`beginSongIfActive`).

**Loop-Fenster exakt (H5/T6).** Jeder Tick meldet die Kerne seiner hörbaren Loop-Spuren und
schließt alle übrigen auf `tickTime` (`closeWindow`). Mute, Solo, Patternwechsel und Songende
wirken damit auf den Puls genau; die Reserve von 1,25 Pulsen reicht nie über eine Grenze. Am
Songende schließt der Tick alle Fenster und meldet den Endzeitpunkt (`rtSongEndHost`); Main
beendet die Anker auf diesem Zeitpunkt (`stop(loopsEndAt:)`), nicht zur eigenen Reaktionszeit.

**Song-Horizont (H3).** `scheduleSongNext` plant bis zu 8 Wechsel voraus (`songPlan`),
begrenzt durch die Runtime-Slots (verschiedene Patterns im Plan × Spuren ≤ 256). Das Bundle
trägt `queued` + `later: [PlanStep]`; der Tick-Thread geht den Plan ohne Main durch
(Aktivierung `serial + k`). Ein im Plan wiederkehrendes Pattern teilt Slots/Epochen mit seinem
früheren Lauf; der Tick setzt dessen Runtimes beim Song-Wechsel zurück (frischer Beginn).
Der letzte Wechsel geht als ein Atomic (`rtSwitchStamp`: Aktivierung | Puls) an Main;
`reconcilePatternSwitch` übernimmt k Wechsel auf einmal und hält die Slots aller noch
geplanten Patterns.

**EXT-Clock (T1).** Zeitbezug ist der CoreMIDI-Paketzeitstempel des 0xF8; jeder Puls — auch
der erste — wird um `extLookaheadMach` = 10 ms + ein Ausgabepuffer des Standardgeräts später
geplant (T3: Renderhorizont gehosteter Instrumente/Loops). Konstante Phase zum Master;
gebündelte Zustellung ändert sie nicht. Offen: 0xFA geht weiter über Main; ein 0xF8 vor der
Startverarbeitung fällt aus.

**Eingang und Geräte (H6/H10).** `AudioInputEngine` beobachtet
`AVAudioEngineConfigurationChange` und baut sich neu auf (Format, Latenz, Fehlerstatus via
`onRestart`); `isRunning` ist der echte Engine-Zustand. Start trägt eine Auftragsnummer; ein
verspäteter Abschluss der Mikrofonfreigabe startet nur, wenn Nummer und aktueller Bedarf noch
passen. Ausgabe-Ratenwechsel: `rebuildGraph` rechnet ruhendes Material um
(`AudioLoopCodec.resample`); Material mit abweichender Rate spielt nicht (statt falsch schnell).

**Blockgrößen (M9).** Eingangs- und Ausgangs-Render verarbeiten beliebige Blocklängen in
Abschnitten zu 8192 Frames.

**Persistenz (H8/H9/M7/M8).** Metadaten (Takte 1…16, Rate 1…384 kHz, Tempo 1…1000, endliche
Werte, geprüfte Multiplikation, Dauer ≤ 120 s, Dateilänge passend, Rohdaten ≤ Grenze) werden
vor jeder Allokation geprüft. Projektbudget 1 GiB Loop-PCM inkl. Undo-Kopien
(`maxProjectBytes`). Kodierfehler lassen das Speichern scheitern (kein „gespeichert"). Nicht
wiederherstellbares Material bleibt unverändert erhalten und wird beim Speichern
zurückgeschrieben; Laden meldet es (`loadWarning`). Überpegel: vor der 24-Bit-Quantisierung
skaliert (`scale`, optional), NaN/∞ → 0. Offen: Kodieren läuft synchron auf Main.

**Undo „Audio-Loop-Spur hinzufügen" (M3).** Entfernt Spuren und den eigens angelegten Kanal
gemeinsam; Redo setzt denselben Kanal (Identität, Material) wieder ein
(`take/putAudioLoopChannel`).

**Messung.** `AudioLoopRenderCostTests`: 16 Kerne nehmen gleichzeitig auf (Gate, Mithören,
Overdub) und spielen ab, 512 Frames @ 48 kHz, 2000 Blöcke. Optimiert (-O, 14.11.2026, arm64):
median 443 µs, p99 669 µs, max 894 µs bei 10 667 µs Blockzeit. Unoptimiert (-Onone) rund
11 ms median — Debug-Builds sind für Volllast mit vielen Loops nicht maßgeblich.

**Offen nach v1.15.1** (erledigt bzw. eingegrenzt in v1.15.2, siehe oben). T2 gemeinsame Clamp-/Drop-Politik für Noten, F8 und Anker;
T3 INT-Vorlauf aus dem Renderhorizont; T4/M1 Latenzmodell erst nach Kabel-Loopback-Messung;
T5 Drift zwischen getrennten Geräten; T7 Latenz je Route; T8 negativer Spuroffset;
M2/M4/M6 Dokument-Command-Grenze, TrackContent/ChannelSource, Fassaden zerlegen;
M5 kanalbezogene Beobachtung der Loop-Zeilen; Kodieren außerhalb von Main.

## Audio-Loop-Spur (v1.15.0)

**Grundlage.** Prinzipien aus dem Schwesterprojekt lOOper (0.4.9): Overdub = Addition,
eine Undo-Stufe über eine Kopie, die dem Schreibkopf vorausläuft, Ränder ein-/ausblenden,
SPSC-Ring fürs Mithören (`AudioSampleRing` übernommen), keine Geräte-Bindung an der Engine.
Nicht übernommen: der frei laufende C++-Kern — FoF braucht Takte im Sequencer-Raster.

**Zeitbasis: Taktanker.** `BarClock` (Rack): der Tick-Thread veröffentlicht bei jedem
Takt-Puls (`pulse % 96 == 0`, Pulse seit Sitzungsbeginn) „Takt n beginnt bei Host-Zeit t"
(vorausgeplanter Tick-Zeitpunkt). Vier Plätze mit Seqlock, Rohspeicher (`UnsafeAtomic`), kein
ARC. Leser bilden je Block ein `Window` und wählen je Frame den jüngsten Anker ≤ Host-Zeit.
Ort im Loop: `(n mod bars) · barFrames + (h − t) / ticksPerFrame`; liegt er hinter dem
Taktende (Sequencer langsamer als bei der Aufnahme), Stille — keine Zeitdehnung. `reset` in
`play()` vor dem Clock-Start, `stop()` → `rack.transportStopped()` (Anker aus, Aufnahmen enden).

**Kern.** `AudioLoopCore`, einer je Rack-Slot, fest angelegt wie `queues` (`rack.loopCores`).
Speicher (`AudioLoopStorage`: L/R + Undo-L/R, `bars · barFrames`) gehört Main (Rack,
je Kanal); Audio-Threads greifen über einen veröffentlichten Rohzeiger mit je einem
Hazard-Pointer für Eingang und Ausgang zu; abgelöste Speicher gibt `reclaim()` erst frei,
wenn kein Hazard sie hält. Zustand idle → armed → recording ⇄ finishing gehört allein dem
Eingangs-Render; Main äußert nur den Wunsch (`setRecording`). Beginn: nächster Taktwechsel
nach dem Scharfschalten. Jeder Loop-Anfang beginnt einen neuen Durchlauf (neue Undo-Kopie,
copy-ahead in 8192er-Stücken). Ende (`finishing`): am nächsten Loop-Anfang, Ausblenden in den
letzten 128 Frames. Undo/Löschen nur im Ruhezustand (kein Schreiber); die Wiedergabe liest je
Sample alt oder neu. Aufnahmeort = Eingangszeit − Latenz (Ein- + Ausgangsgerät:
`kAudioDevicePropertyLatency` + `SafetyOffset`, plus Feinwert in ms).

**Aktivfenster.** Audio-Loop-Spuren (`TrackData.isAudioLoop`, `TrackSnapshot.isAudioLoop`)
haben keine Steps; der Tick-Thread meldet je Puls `markActive(tickTime, 1,25 Pulse)` an den Kern
ihres Kanals (nicht bei Mute/Solo-Ausschluss). Die Wiedergabe klingt nur für Frames in
[since, until) — Patternwechsel und Mute wirken damit auf dem Tick-Raster, ohne Main.

**Eingang.** `AudioInputEngine`: eigene AVAudioEngine (Eingang → `AVAudioSinkNode`), getrennt
von der Ausgabe-Engine, weil AVAudioEngine auf macOS Ein- und Ausgang in einer Geräteeinheit
koppelt (lOOper 0.4.7). Läuft nur, solange ein Kanal scharf ist, aufnimmt oder mithört
(`updateInputNeeded`, Nachlauf-Timer). Mikrofonfreigabe per `AVCaptureDevice`; Sandbox-
Entitlement `device.audio-input`, `NSMicrophoneUsageDescription`. Gleiche Abtastrate von Ein-
und Ausgang ist Voraussetzung (sonst `rateMismatch`, keine Aufnahme).

**Kanal.** `InstrumentChannelData.audioLoop` (Einstellungen) macht einen Kanal zum
Audio-Loop-Kanal: Quelle `AVAudioSourceNode` (Mithören aus dem Ring + Loop), danach die
normale Kette Effekte → Gain → Mixer. Material gehört der Zeile (Kanal), nicht der Spur-Instanz
— Spuren existieren je Pattern als eigene Instanzen. Spur löschen lässt den Kanal stehen.

**Gate.** `GateDSP` (Spitzenhüllkurve, Öffnen ab Schwelle, Schließen −3 dB darunter nach der
Haltezeit, Verstärkung gleitet 1 ms auf / Ausklingen zu). Eingang: im Kern vor Mithören und
Aufnahme. Pre-/Post-Fader: `GateAudioUnit`, eine im Prozess registrierte AUAudioUnit-Unterklasse
(synchron als `AVAudioUnitEffect` angelegt — eigener Code, keine Sandbox-Abfrage), vor dem Gain
bzw. zwischen Gain und Kanal-Mixer. Einstellungen über `GateControl` (Atomics).

**Preset.** `TrackData` Schlüssel `audioLoop` (Bool), Kanal `audioLoop` (Einstellungen),
Datei `audioLoops: [AudioLoopFile]` (Apple Lossless 24 Bit, CAF, Base64; beim Laden auf die
Abtastrate der Anlage umgerechnet). Alle optional.

## Song-Lane und 16 Patterns (v1.14.0)

**Modell.** `Song` (Wertetyp, `Models/Song.swift`): `scenes: [SongScene]` (Pattern-Index +
Takte 1…64), `enabled`, `loops`. UI-Zustand im eigenen `SongState` (`song`, `playingScene`);
nur `SongLaneView` beobachtet ihn. Änderungen über `setSongUndoable` (Undo, Ziel: Engine);
Laden/Neu setzen ohne Undo (`replaceSong`). `SongScene.id` ist nur SwiftUI-Identität — nicht
persistiert, nicht Teil der Gleichheit.

**Taktgrenze im Tick-Thread.** Der Tick-Thread zählt Pulse seit Sitzungsbeginn (`rtPulse`,
Rücksetzen, wenn er eine höhere Aktivierung ohne Vormerkung übernimmt = neue Sitzung).
`PlaybackStateBundle` trägt `switchAtPulse` (absoluter Puls des Wechsels zu `queued`; −1 =
Track-0-Grenze wie bisher) und `stopAtPulse` (Songende ohne Loop; −1 = nie). Wechsel, wenn
`pulse ≥ switchAtPulse` und auf einem Takt dazu (Modulo 96) — liegt der Puls schon zurück
(Song im Lauf gekürzt), an der nächsten Taktgrenze. Der Wechselpuls geht über `rtSwitchPulse`
(relaxed, vor dem releasing-Store von `rtSwitchedSerial`) an Main. Ab `stopAtPulse` schlägt
der Tick nichts mehr an (fällige Offs laufen aus), setzt `rtSongEnded`; der Drain ruft `stop()`.

**Main.** `beginSongIfActive()` (in `play()` und beim externen Neustart, vor
`beginRuntimeSession`): erstes Szenen-Pattern aktivieren, Lauf ab Puls 0, `scheduleSongNext()`.
`Song.run(from:playing:)` fasst direkt folgende Szenen desselben Patterns zu einem Lauf
zusammen (kein Wechsel, kein Neustart) und liefert `.scene(i)`, `.end` oder `.never`.
`reconcilePatternSwitch` übernimmt nach einem Song-Wechsel den Startpuls, merkt den nächsten vor
und gibt die Runtime-Slots des abgelösten Patterns frei — sonst behielte ein Pattern, das der
Song sofort wieder vormerkt, seine alte Runtime und begänne beim Rücksprung nicht auf Step 1.
Manuelle Patternwahl ist im laufenden Song wirkungslos. Song-Änderungen im Lauf rechnen den
nächsten Wechsel neu (gelten ab dort). Song an/aus im Lauf: aus hebt die Vormerkung auf; an
wirkt ab dem nächsten Start.

**16 Patterns.** `Pattern.slotNames` (A–P) ist die einzige Quelle. Laden füllt auf 16 auf und
kürzt darüber. Pattern-CC in Achterschritten (`value / 8`).

**Presetformat.** Optionaler Schlüssel `song` (nur geschrieben, wenn nicht leer). Dateien
haben jetzt 16 Patterns. Ältere Versionen lesen sie: Song ignoriert, Patterns E–P im Modell,
aber nicht anwählbar.

## Pad-Lane, Halten, fester Ton, Pad-Akkorde (v1.13.16)

**Pad-Lane.** `LaneData.isPad` (Schlüssel `pad`, optional) markiert eine Step-Lane mit langen
Steps. Steplängen kommen aus `TrackData.padRatios` (Vielfache einer 16tel: 4, 8, 12, 16, 32,
48, 64, 128 = 1/4 … 8 Takte); `lane.ratioOptions` liefert je Lane die gültige Liste, die
Zieh-Sitzungen (`RatioDragSession`, `StretchRatioDragSession`) tragen sie als `ratios`; der
Anfasser zieht bei Pad-Lanes stufenweise (`pxPerRatioStep` = eine Step-Breite je Stufe, v1.13.18),
weil der zeitgetreue Ziehweg bei Längen bis 128/1 unbedienbar wäre. Das
Raster rechnet mit `displayNumerator/displayDenominator` — bei Pad-Lanes `padWidth`/1, also
kompakt, nicht zeitgetreu. `LaneData.padWidth` (1…8 Normal-Stepbreiten, Schlüssel `padWidth`,
nur bei Pad-Lanes ≠ 1 geschrieben, v1.13.19) ist reine Anzeige; gesetzt über
`ModelCommand.setPadWidth` mit Undo (Popover ↔N im Spurkopf), neue Pad-Spuren starten mit 2.
Optik: Pad-Steps tragen über dem Kunststoffkörper einen Verlauf in Spurfarbe nach rechts und eine
Kontur; der Spurkopf zeigt statt des Farbpunkts ein PAD-Schild. Der Tick-Pfad ist unverändert: `pulsesPerStep = 6·num/den`, also 96 Pulse
je Takt. Lange Offs stehen im Notenbuch wie Drone-Offs. `clampToValidRanges` setzt eine
Pad-Lane mit unbekannter Länge auf 1 Takt. Die Fortschrittsanzeige (`PadProgressBar`) ist
eine lineare Animation ab Erscheinen des aktuellen Steps, kein Timer; Dauer aus BPM und
Steplänge zum Zeitpunkt des Stepwechsels.

**Halten.** `Step.isHold` (Schlüssel `hold`, optional) schlägt nicht an. `holdSpan` (Anzahl
direkt folgender aktiver Halte-Steps, Vorwärtsrichtung, zyklisch) wird auf Main im Snapshot
vorberechnet; der Tick-Pfad liest nur `isHold` (→ überspringen) und `holdSpan` (Gate =
`holdSpan + min(gate, 1)` Steps, Ratchet aus). Bei Rückwärts-, Pingpong- und Zufallsrichtung
gilt dieselbe Vorwärts-Spanne — bewusst einfach.

**Fester Ton / fester Akkord.** `LaneData.fixedNotes: [Int]?` (seit v1.17.0; vorher `fixedNote: Int?`)
ersetzt beim Bau des Snapshots die Noten jedes Steps durch diese Noten; die Step-Noten bleiben
im Modell. Gesetzt über `ModelCommand.setFixedNotes` mit Undo; normalisiert (geklemmt,
sortiert, ohne Doppelte, leer = aus) über `LaneData.normalizedNotes`. Format: ein Ton als
`fixedNote` (Int, unverändert lesbar für ältere Versionen), mehrere als `fixedNotes` ([Int]);
Laden liest `fixedNotes`, sonst `fixedNote`.

**RND-Töne (v1.17.0).** `RandomNoteMode` (`single`/`chords`/`mixed`) je Spurart in UserDefaults
(`rndNotesStep`, Standard Einzeltöne; `rndNotesPad`, Standard Akkorde); Drum-Spuren würfeln immer
Einzeltöne. Akkorde für beide Spurarten aus `SequencerEngine.rolledChords` (dieselbe Quelle und
Stimmführung wie Pad-Akkorde); gemischt = je Step Akkord oder einer seiner Töne; Einzeltöne auf
Pad-Spuren = ein Ton des Akkords der Folge. Einzeltöne auf normalen Spuren setzen jetzt den
ganzen Step (`notes = [n]`), vorher blieben die übrigen Akkordtöne liegen. Wahl im ▾-Menü neben
RND (`PadChordMenu`, alle Step-Spuren außer Drum).

**Pad-Akkorde.** `PadChords` (Main, nur im Randomize-Befehl): 17 Folgen aus Lizzio, „Chord
Progression Codex“, und Callipari, „Illustrierte Harmonie“ (Auswahl und Seitenangaben wie
die Harmonie-Vorlagen in Planarium), notiert relativ zur Tonika, transponiert auf
`scaleRoot`; alternativ leitereigen aus der Skala der Spur. Stimmführung: Bass auf dem
Grundton (C2–B2), Akkord in enger Lage zwischen E3 und G5 mit kleinster Bewegung zum
Vorgänger. Quelle/Folge stehen in UserDefaults (`padChordSource`, `padChordFamily`).

**Presetformat.** Drei neue optionale Schlüssel, nur geschrieben wenn gesetzt. Ältere
Versionen ignorieren sie: Pad-Lanes laden dort als normale Spur mit langen Steps (zeitgetreu
breit), Halte-Steps spielen ihre eigenen Noten, der feste Ton entfällt. Seit v1.17.0 kommt
`fixedNotes` (fester Akkord) hinzu; Versionen vor 1.17.0 ignorieren ihn und spielen die Step-Noten.

## AU-Hosting — Ereignisgrenze und Rack (v1.13.0)

Quelle: `Engine/AUEventQueue.swift`, `Engine/InstrumentRack.swift`, `Models/InstrumentChannelData.swift`,
`Views/MixerView.swift` (seit v1.13.1, vgl. „Mixer"); Anbindung in `SequencerEngine.swift` („Ausgabe nach Ausgang", „Notenbuch").
Vision und Planarium-Bewertung: `Docs/STANDALONE_VISION_UND_AU_HOSTING.md`.

**Entscheidung: eigene schmale Ereignisgrenze statt Übernahme von Planariums Scheduling.** Planariums Notenpfad hängt
an dessen Runtime und serieller Steuerqueue (Locks, Dictionaries), kennt keine terminierten CCs und hat 256 Ereignisse
Budget. FIRSTofFIFTH datiert bereits jedes Ereignis in Host-Zeit; es genügt, diese Zeit im Renderblock des Instruments in
einen Sample-Offset umzurechnen. Übernommen wurden Planariums Erfahrungen (Zustand als binäre Property-List,
Observer nach dem Zustands-Restore installieren, Editor-Fenster getrennt halten), kein Code.

**Plug-ins im eigenen Prozess (v1.20.110):** Standard ist `.loadOutOfProcess` (gemeinsamer `AUHostingServiceXPC`,
Absturz trifft FoF nicht, Wiederanlauf über `pluginRecovery`). Je Rechner und `componentKey` (UserDefaults
`pluginsInProcess`) lädt `PluginLifecycle.instantiate` ohne diese Option im FoF-Prozess: kein XPC je Renderblock,
aber ein Absturz beendet FoF. Dafür trägt die App `disable-library-validation`, `allow-jit` und
`allow-unsigned-executable-memory`. Umschalten lädt Instrumente sofort mit `captureStates` neu; Effekte erst beim
nächsten Laden, weil ein Neuladen eine neue Instanz (`PluginRef.instance`) und damit offene CC-Ziele ergäbe.

**Nachprüfung 29z (v1.20.143):** SysEx-Arbeitsgrenze je Block = ein Paket ≤ 128 Nachrichten (Scheduler-Aufrufe),
≤ 32 KB; Rückzug einer Vormerkung vor jedem Abgleich.

**Nachprüfung 29y (v1.20.142):** Ein Eintritt je Instrument-Block für SysEx und MIDI (`render(bound:sysEx:)`).
SysEx-Gültigkeit = Belegung und Generation der Annahme, für abgelegte und vorgemerkte Pakete gleich. Ergebnisplätze
je Auftrag reserviert (`maxSysExTickets`).

**Nachprüfung 29x (v1.20.141):** SysEx-Auftrag = Nummer; Main hält höchstens ein abgelegtes und ein vorgemerktes
Paket, Ausgänge je Nummer. Konsumentenbesitz wird jetzt erzwungen: `consuming`-Marke beim Eintritt in `render`
(CAS ohne Warten); ein zweiter Konsument wird abgewiesen und gezählt, statt Ringkopf oder Warteliste zu teilen.

**Testprüfung 29 (v1.20.140):** Not-Aus-Kennung = volle Generation (obere Hälfte von `state`, 0 = keiner);
`beginOccupancy`: erst `state` (neue Generation, Not-Aus gelöscht), dann Belegung. Ausgabegrenze: Belegung, `state`,
Belegung — ungleich → Not-Aus offen. Gleiche Kennung erst nach 2³² Generationen.

**Nachprüfung 29w (v1.20.139):** `state` = Generation | letzter Not-Aus in einem Atomic (CAS durch Main);
Ausgabegrenze = eine Ladung von `state`, dann Belegung. Besitz am Konsumenten: AVAudioEngine rendert einen Graphen auf
einem Render-Thread; die Observer eines Slots (alter und neuer Empfänger) laufen nacheinander, nie gleichzeitig. Ein
begonnener Block besitzt Ring-Lesekopf, Warteliste und SysEx-Abruf bis zu seinem Ende; ein gebundener Empfänger
entnimmt keine Ereignisse und kein SysEx-Paket einer neueren Belegung (`peek`, Zurücklegen). Gleichzeitige Observer
(z. B. mehrere Render-Threads) sind nicht unterstützt und wären ein Architekturwechsel.

**Nachprüfung 29v (v1.20.138):** Not-Aus = ein Veröffentlichungspunkt: `panicRequest` (Generation | Belegung) vor
`generation += 1`. Ausgabegrenze in `render`: abschließender Zählerstand, dann Auftrag; Zustellung bei gleicher
Belegung und Generation ≥ Auftragsgeneration. Instrument-Observer an seine Belegung gebunden (`render(bound:)`,
`installInstrumentObserver(occupancy:)`); `loadInstrument` setzt die Belegung vor dem Observer. Hook
`_afterPanicPublished` (DEBUG).

**Nachprüfung 29u (v1.20.137):** Ausgabegrenze der `AUEventQueue`: nach den Abholdurchgängen `panicRequest` lesen
(Hooks `_beforePanicRead`/`_afterPanicRead`), dann Generation/Belegung abschließend; beides gilt für Not-Aus und
Warteliste. Main-Reihenfolge: `invalidate`/`beginOccupancy` vor `requestAllNotesOff`. Belegung des Auftrags älter
als die wirksame → quittiert, neuer → offen. (Lesereihenfolge und Main-Reihenfolge abgelöst durch 29v.)

**Nachprüfung 29t (v1.20.136):** Not-Aus nur über `requestAllNotesOff()` (keine CC123 mehr im Ring aus Stopp oder
Abschalten): `panicRequest` = Nummer << 32 | Belegung, `panicServed` = zuletzt bediente Nummer; Zustellung bei
gleicher Belegung, unabhängig von der Generation.

**Nachprüfung 29s (v1.20.135):** Zustellvertrag der `AUEventQueue`: eine erfolgreich eingereihte, fällige Meldung kommt
im selben Block an, wenn der letzte betreffende Abholdurchgang (höchstens zwei) sie erreicht und Platz und Budget
reichen; der abschließende Zählerstand entscheidet nur über Gültigkeit. `requestAllNotesOff()` (Atomic
`panicRequest` = Generation | 1<<32, `panicServed`) für vollen Main-Ring. `backlog` zählt Sättigung des letzten
Durchgangs.

**Nachprüfung 29r (v1.20.134):** `AUEventQueue.render`: (1) Bereinigung bei Wechsel seit dem letzten Block, (2) erstes
Leeren, (3) Zähler frisch; weicht der wirksame Stand von `lastPruned…` ab → bereinigen, zweites Leeren (gemeinsames
`drained`), abschließender Zählerstand; (4) Ausgabe. Hook `_afterSecondDrain` (DEBUG).

**Nachprüfung 29q (v1.20.133):** `AUEventQueue.render`: nach dem ersten Leeren Zähler neu lesen; bei Änderung
Warteliste bereinigen und Main/Live/Tick erneut leeren (Budget `drained` gemeinsam, höchstens `pendingCapacity`).
Vertrag: eine während des Blocks eingereihte Main-Meldung der neuen Generation wird im selben Block zugestellt.
`FreezeCore`: Sitzung/Ende/Belegung nur in der gemeinsamen Zulassung.

**Nachprüfung 29p (v1.20.132):** `mix`: Drain hängt an (`mergeCapacity`), danach Sitzung/Ende/Belegung einmal gelesen,
Vorrat und Neuankünfte gemeinsam gefiltert, Überschuss vorn verworfen (`overflow += drop`), `carried`; erst dann
`guard take, Rate`. Die Grenzlogik im Drain aus 29o entfällt. `AUEventQueue`: `lastPrunedGeneration/Occupancy`.
Optimierter Messlauf: `-configuration Debug -derivedDataPath $TMPDIR/fof-opttest SWIFT_OPTIMIZATION_LEVEL=-O`.

**Nachprüfung 29o (v1.20.131):** `blockEventCapacity = 64`. An der Grenze: eingehende Meldung mit älterer Sitzung,
abgelöster Belegung oder Zeit ≥ konsistent gelesenem Ende fällt; sonst `prune` einmal je Block, danach weicht Index 0.
`AUEventQueue.render` Schritt 0: bei `pendingCount == pendingCapacity` veraltete Einträge (Generation/Belegung)
entfernen. Messfall `returnCallbackWithAFullReserveIsMeasured` (Zeitgrenze nur bei Optimierung).

**Nachprüfung 29n (v1.20.130):** `mix`: `prune(carried)` vor `queue.render`, im Drain bei voller Kapazität erneut,
sonst weicht Index 0. `TickKernel` (eingefrorener Kanal): Rückgabe von `pushStart`/`pushCut` bestimmt
`pingPongForward` (`muted ? !accepted : accepted`).

**Nachprüfung 29m (v1.20.129):** Drain immer in den Vorrat (`blockEvents`, `carried`), danach `guard take, Rate`.
Zulassung: Sitzung, Ende, `older(epoch, occ)` fällt, `epoch != takeEpoch` bleibt im Vorrat, Rest sortiert nach
`workEvents`. Nachholen mit `segHost` = Rasterpunkt des Ereignisses. `apply(host:tpf:)` vergleicht Verdrängung und
Beginn auf dem Raster.

**Nachprüfung 29l (v1.20.128):** `mix` beginnt mit `guard take, Rate gleich` — sonst kein Drain. Ereignis vor dem
Cursor: `mixSegment(segHost: e.time, frames: 0)` (Nachführen ohne Ausgabe), sonst Abschnitt bis `raster(offset)`.
Start beim Auflösen auf `raster` des Blockrasters gesetzt (`nextHost`), Schnitt ebenso. Abschnittsende: `pos ≥ frames`
oder `fade == 0` → frei. `apply`: verdrängte, nie erklungene Stimme mit `forceHost ≤ startHost` endet sofort.

**Abschnittsmischung (v1.20.127, Nachprüfung 29k):** nach Zulassung und Sortierung: Belegung und Sitzungsende
auf bestehende Stimmen, dann je Ereignis `mixSegment(cursor ..< offset)` und `apply(e)`, zuletzt der Rest des Blocks.
`mixSegment` rechnet Host-Zeit, Schnitt- und Ausblendlage je Abschnitt; `nextHost` = Abschnittsende (lückenlos).
Neue Stimmen bekommen `forceHost = end`, wenn das Ende bekannt ist.

**Nachprüfung 29j (v1.20.126):** Zulassung zusätzlich `end == .max || time < end`. Plätze `slotCount = 8` für
`voiceCount = 4` Stimmen; Verdrängung = `stolen` + `forceHost = e.time` an der ältesten lebenden Stimme, neuer Start
in einem freien Platz.

**Freeze-Drain ab v1.20.125 (Nachprüfung 29i):** `FreezeCore.mix` 1. sammeln (`BlockEvent` mit Zeit, Adresse, Wert,
Epoche, Sitzungskennung; `blockEventCapacity` 256, `overflow`), 2. Sitzung/Ende aus `sessionCounter`/`endHostTime`
nur bei gleichem geradem Zähler davor und danach (sonst neue Sitzung, Ende `.max`), 3. ältere Stimmen: `sounded` →
`forceHost = host`, sonst enden, 4. zulassen (nicht älter) und stabil nach Zeit sortieren, 5. anwenden: jedes Ereignis
schneidet Stimmen mit `startHost ≤` Zeit, Starts belegen frei oder die Stimme mit kleinster Serie, 6. Belegung,
7. Ende der aktuellen Sitzung. Abschnitt 29h ist darin aufgegangen.

**Nachprüfung 29h (v1.20.124):** `FreezeCore.mix`: Drain legt Stimmen mit `session = tag` an und sammelt Zeiten
(`blockTimes`/`blockSerials`, 64, Überlauf: sofort); danach `applyCut` je Ereignis; dann Sitzung frisch:
`older(voice.session, sessionTag)` → nie aufgelöst: enden, sonst `forceHost = host`. `endHostTime` nur für die
aktuelle Sitzung. Schnitt: `cf = frameOf(cutHost)`; ist `cf < frames`, entscheidet `pos + (cf − i) < contentEnd`,
sonst wird `cutHost` gelöscht. Stopp ohne Folgestart: Bundle und Songplan gibt `teardownRTState` frei (RT-3b), kein Stillstands-Snapshot.

**Nachprüfung 29g (v1.20.123):** Freeze-Auslöser nur über `pushStart(pattern:value:at:epoch:)`/`pushCut(at:epoch:)`:
Adresse = Muster bzw. `cutAddress` | `sessionTag << 32`. `render` ohne Host-Zeit (`host == 0`) gibt Stille aus und
berührt weder Queue noch Stimmen. Entnahme über `emitParameterTimed` (Ereignis-Host-Zeit als `startHost`/`cutHost`;
Schnitt wirkt nur auf Stimmen mit `startHost ≤` Schnittzeit); fremde Sitzung verworfen. Stimmen mit `forceHost ≤
startHost` enden. Bei Lücke `d` Frames: `pos += d`, laufende Ausblendung `fade −= d`. `trimMIDICaches()` in
`publishSnapshot` und im Stopp nach `clearSongSchedule()`.

**Freeze-Stimmen in Host-Zeit (v1.20.122, Nachprüfung 29f):** `Voice.startHost` = Host-Zeit des Auslösers
(`host + offset·tpf`), Folgestart/Cut setzt `cutHost` aller Stimmen, Transportende/Sitzung `forceHost`. Schritt 4 nur
bei Take gleicher `bindEpoch` und gleicher Rate: Auflösen (`startFrame`, `pos`, `nextHost = startHost`), Lage über
`(host − nextHost)/tpf` ausrichten (lückenlos 0), Ausblenden ab `forceHost` bzw. ab `cutHost`, wenn `startFrame +
(cutHost − startHost)/tpf < contentEnd`; lag der Beginn vor dem Block, läuft nur der Rest. Andere Blöcke ändern keine
Stimme. `publishSnapshot` leert den MIDI-Cache außerhalb von `plannedPatternIndices()`.

**Nachprüfung 29e (v1.20.121):** `FreezeCore.authorizedSource`; `makeFreezeNode` holt `authorizeNewSource()`,
`render(source:)` gibt ohne Berechtigung Stille aus, ohne Queue oder Stimmen zu berühren; anderer `source` als zuletzt
= alle Stimmen enden. `resolve` beim Auslöser (Take gleicher Epoche), sonst in Schritt 4. `midiEventsRaw`: sichtbar
= `n.start < min(r.length, regionEnd − r.start)`; nur sichtbare zählen zu `maxScanNotesPerLane`/`maxRawEventsPerLane`.
`midiEventsBudgeted(cache:)`, `buildLaneSnapshot(cacheMIDI:)` = `bindRuntime`; `regions.didSet` leert den Cache.
Test-Haken `FreezeCore._afterQueueRender`.

**Freeze-Wiedergabe ab v1.20.120 (Nachprüfung 29d):** `FreezeCore.mix`: (1) Auslöser → Stimme mit Ereignis-Epoche,
Lage offen (`value`, `waited`); (2) Stimmen älterer Belegung als `queue.currentEpoch` enden; (3) Transportende blendet
aus; (4) Auflösen nur am Take mit `bindEpoch == voice.epoch` (fehlendes Muster/Rate = `missing`), Ausgabe nur aus
diesem Take, sonst läuft die Zeit still. Ohne erworbenen Take dieselben Schritte ohne Material. `publishSnapshot`:
`releaseUnusedSlots(keeping: plannedRuntimeIDs())` vor dem ersten `buildPatternSnapshot`. `validateFreezes`:
Auftauen nach `runtimeIDs(of:without:)`-Ersparnis, `validatingFreezes` gegen Wiedereintritt. `LaneData.regionsRevision`
+ `midiBudgetCache`; `scanCapped` mit eigenem Hinweis. `pushNotesFired` liefert Annahme; `continued` erst nach
angenommenem Vorgänger.

**Nachprüfung 29c (v1.20.119):** `FreezeTake.bindEpoch` (in `bind` vor der Veröffentlichung), `Voice.epoch` =
`queue.currentEpoch` nach dem Entnehmen; Ausgabe nur bei `voice.epoch == take.bindEpoch`, sonst Zeit weiter ohne
Klang; bei Takewechsel enden nur Stimmen anderer Belegung. `validateFreezes` taut auf, solange ein Pattern mehr als
`maxTracksPerPattern` Runtime-IDs hätte. `reclaimAllFreezes` (Wächter, `freezeHeldBytes`) über alle Kerne.
`midiEventsRaw`: `maxScanNotesPerLane`, verworfen nur sichtbare Noten. `pushNotesFired(pulseTag:)`, Main schließt
ein Folgepaket nur bei gleicher Kennung an (`firedPulseTag`).

**Nachprüfung 29b (v1.20.118):** `LearnRing.push` reserviert per CAS nur bei freiem Platz (8 Versuche), jede
Reservierung wird veröffentlicht; `drain` höchstens `capacity` je Abruf; neuer Ring je Sitzung. Freeze: `FreezeCore.bind`
erst `beginOccupancy` + `invalidate`, dann Take; `heldBytes` (aktuell + zurückgezogen) bis `reclaim`;
`rack.freezeHeldBytes` + `freezeReserved` gegen `maxFreezeBytes`. `makeFreezeNode` mit eigener `DeviceClockBox`.
`canGrowTracks` mit `runtimeIDs`, `finishFreeze` prüft `runtimeIDs(of:assuming:)` vor `setFreeze`. Freeze-Gates:
`minMIDIGate`/`minStepGate` vor `noteBook`, danach nur Frames. Export: Controls ≥ `endTick` entfallen. Tick: Rest einer
erschöpften Pulsgruppe einmal gezählt; `midiEventsRaw` bricht an `maxRawEventsPerLane` ab. Anzeige: `firedDeadline`
je Spur, Folgepakete verschieben nur nach hinten.

**Prüfung 29, übrige Befunde (v1.20.117):** Notenbuch offline `LogicExport.noteBook` (Drone über klingender Note
verlängert, Neuanschlag kürzt die vorige auf das neue On und hält das spätere Ende, Dauer 0 entfällt); der Export
sammelt `Lane.played` in Songpulsen und wandelt erst danach in Ticks, Ende ≤ `endTick`. Freeze: Mindestdauer 5 ms.
Tick: `maxMIDINotesPerTick` (1024) über alle MIDI-Spuren eines Pulses, Zähler `tickBudgetDropped`, Meldung auf Main;
Anzeige je acht Töne mit `continued` (EngineEvent `patternIdx = 1`), Main ergänzt `lastFiredNotes`.
`midiEventsRaw` sammelt höchstens `maxRawEventsPerLane`, Regionen hinter dem Ende zählen nicht.
`track0WillWrap` für MIDI: `loopPosition == 0` bei Abschnittszeit > 0. `requestMeter` rechnet jede MIDI-Spur um.
Freeze: Spur 1 behält ihren Slot (`runtimeIDs`, `buildPatternSnapshot`). Learn: `LearnRing` (MPSC, 256, voll =
verworfen), Timer 20 ms auf Main, `structureDidChange(units:)` und Prüfung beim Anwenden (Dokument, Kanal,
Plug-in-Instanzen); `onRoutingChange` ruft sie.

**Freeze nach Prüfung 29 (v1.20.116):** `FreezeCore.render`: `reading`-CAS (zweiter Leser = Stille, Zähler
`contested`), Hazard-Erwerb höchstens `maxAttempts` (sonst Stille, Warteschlange geleert, `unacquired`), Take über
`_withUnsafeGuaranteedRef` (kein ARC), Sitzungswechsel des `BarClock` (`sessionCounter`) blendet laufende Stimmen aus.
Gültigkeit: Fingerabdruck zusätzlich mit `rack.soundRevision[id]`, `renderRate`, `canFreeze` (Aux), Solo-Auswahl über
`audibleFreezeTracks`; `soundWillChange` (Editor öffnen, KI-Klang) zählt die Revision und taut auf bzw. bricht einen
Auftrag ab; `closeEditors` vor dem Einfrieren; `finishFreeze` prüft `documentEpoch` und `canFreeze`, Laden/Neu ruft
`dropAllFreezes`. Quelle: `setFreeze` legt den Knoten bei anderer Mischrate neu an, der Wächter entfernt einen
unbenutzten Knoten alter Rate. Speicher: `FreezeRenderer.estimatedBytes` gegen `maxFreezeBytes` (1,5 GB) über alle
Takes und Aufträge; der Renderer schreibt in `FreezeTake.Buffer` (Übernahme ohne Kopie); Latenz je AU endlich, 0…1 s.
Slots: `runtimeIDs` ohne Spuren eingefrorener Kanäle, Freeze-Spur nur bei `loopPulses[p]`; `buildPatternSnapshot`
bindet diese Spuren nicht (Slot −1, stumm). `instrumentChannelsInUse` zählt CC-Spuren mit. `earliestFeel(of:meter:)`
mit der konkreten Steplänge (Lane-Snapshot nur bei negativem Nudge), auch für den Freeze-Vorlauf.

**Budget je Puls (v1.20.115, R28-05):** `LaneData.midiEventsBudgeted` (Main, beim Snapshot-Bau): je Puls nach
(Bruchteil, Ton, längste Dauer) sortiert, gleiche (Bruchteil, Ton) einmal, höchstens `maxNotesPerPulse` (64), je Spur
höchstens `maxEventsPerLane`; Ausgelassenes in `midiBudgetDropped`, gemeldet nach dem Veröffentlichen. Tick: skalarer
Ton je Ereignis, Anzeige je acht Töne ein Eintrag (`FiredNotes`, Stack). Messung `PulseBudgetTests` (Datei
`fof-pulse-budget.txt`).

**Human Feel (v1.20.114):** Step-Zweig des Ticks: `feel = max(−maxTimingOffset, Spurversatz + nudge·Steplänge +
Humanize)`, Humanize je Anschlag (auch je Ratchet) aus `rtRandom` (nur wenn `humanTime`/`humanVelocity` > 0),
Anschlag geklemmt 1…127; Off relativ zum geklemmten On. Clock-Vorlauf `negativeOffsetReserve` aus `earliestFeel()`
(aktive Steps, Steplänge aus Zähler/Nenner). `LogicExport.play` rechnet gleich (Export, Freeze).

**MIDI-Schleife und Taktart (v1.20.113, R28-09):** Beim Taktartwechsel rechnet `requestMeter` die Länge der
MIDI-Spur in ganzen Takten um (≤ `maxLoopSixteenths`); Regionen bleiben in absoluten Ticks. `midiEvents` lässt
Noten ab dem Schleifenende aus; Regionsspur und Piano Roll zeichnen den Bereich dahinter abgedunkelt. Lage im Tick:
`loopPosition(pulse, origin: rtOrigin, loopPulses)` = Abschnittszeit mod Länge — Start, Einstieg (`join`),
Patternwechsel und Längenänderung im Lauf folgen derselben Regel; `pulseAccumulator` trägt die Lage (Ende von
Spur 1 für den Patternwechsel).

**Freeze (v1.20.113):** Main: `buildFreezeJob` baut je Pattern aus `buildLaneSnapshot` (rein, ohne Runtime-Bindung)
und `LogicExport.play` (Regeln von `advanceSteps`) die Ereignisse einer Schleife: Länge = kgV der Perioden aller
nicht stummen Spuren des Kanals (Pingpong hin und zurück, MIDI-Schleife), in 1/240 Puls gerechnet, ganze Pulse,
≤ 64 Takte/180 s; Vorlauf = größter negativer Spurversatz (≤ 50 ms); Notenbuch-Regel (`mergeTied`, Drone bindet).
`FreezeRenderer` (Hintergrund): eigene Instanzen (Ladeart wie eingestellt), Offline-`AVAudioEngine`, je Pattern
Zustand neu + `reset` + 0,25 s Einschwingen, MIDI/Parameter je Block über `scheduleMIDIEventBlock`/
`scheduleParameterBlock` (Offset < 512), eigene Host-Blöcke (Tempo, Taktart, Beat ab Schleifenbeginn), Ausklang bis
0,5 s unter −80 dBFS (≤ 8 s), erklärte Kettenlatenz vorn abgeschnitten. Ergebnis `FreezeTake` (unveränderlich).
Rack: `freezeCores` je Slot (dauerhaft, `TickOutputs.freezeCores`); `setFreeze` bindet den Take (neue Belegung der
Kern-Warteschlange, alter Take frei nach Hazard, `reclaim` im Wächter), `rewire` hängt Instrument und Effekte ab und
die Freeze-Quelle (`AVAudioSourceNode`, geglättete Geräteuhr) vor den Gain; Routenlatenz 0. Snapshot
(`applyFreezes`): Spuren des Kanals stumm, je Kanal eine Freeze-Spur (`.frozen(loopPulses, pattern, preroll)`, eigene
Runtime-Identität `freezeTrackID`, `runtimeIDs`). Tick: wie MIDI-Spur, Schleifenbeginn → Parameterereignis
(Adresse = Pattern, Wert −1) bei `outTime − preroll`; Einstieg (Join, Ende von Stumm/Solo) → Wert = Lage in Pulsen;
Verstummen → `cutAddress`. Kern: bis 4 Stimmen; neuer Beginn/„aus“ blendet Stimmen im Inhalt in 10 ms aus, Stimmen im
Ausklang laufen; Taktanker-Ende blendet alles aus. Gültigkeit: `freezeFingerprint` je Pattern (Lanes, Stumm, geteiltes
Solo, Offsets, CC-Ziele, Tempo, Swing, Taktart, Geräterate, Plug-in-Kette); `validateFreezes` vor jedem Snapshot und
nach Rack-Änderungen taut ab; `wake` eines eingefrorenen Kanals → `onFrozenWake` → auftauen. Schalter `frozen` am Kanal
(optional), `resumeFreezes` nach dem Laden.

**Export für Logic (v1.20.112):** `LogicExport.render` läuft auf Main über `buildPatternSnapshot` aller Patterns
und bildet `TickKernel.advanceSteps` nach: Stepbeginn = Summe der Steplängen (`pulses(ofStep:)`, wie der
Akkumulator mit Überschusskorrektur), Richtung wie `advance`, Swing `pps·(swing/100−0,5)·0,66` auf ungeraden
Steps, Spurversatz in Pulsen, Ratchet-/Akkord-/Halte-/Drone-Gates, MIDI-Ereignisse je Schleife, Stumm/Solo des
Snapshots. Überlappende Anschläge derselben Taste enden am späteren (Notenbuch). Gleiche Folgeszenen laufen weiter.
Ausgabe: SMF Typ 1, 960 PPQ (40 je Puls), Spur 0 mit Tempo, Taktart, Markern; `.aupreset` = `fullState` als XML;
Loops als die gespeicherten CAF-Daten. Ändert kein Modell, kein Undo.

**Messung und Entscheidung Mehrkern (v1.20.111):** `PluginHostingCostBenchmark` (nur mit `FOF_BENCH`) rendert
offline 1/4/8 Surge XT ohne Noten: Hilfsprozess 24/87/183 µs, eigener Prozess 17/67/127 µs je 256er-Block bei
48 kHz (Blockzeit 5333 µs, MacBook). Der XPC-Anteil liegt bei ≈ 7 µs je Plug-in und Block. Ein Mehrkern-Mixer
(Kanalzüge auf eigenen Rechensträngen) senkt die Gesamtlast nicht und berührt den Audio-Kern; nicht gebaut.

**Ruhende Instrumente (v1.20.109):** `InstrumentRack.updateSleep` (Wächter 4 Hz; `wakeOnly` vor jedem
`publishSnapshot`, bei `play`, `updateLiveKeys`) lässt einen Instrumentenkanal ruhen, wenn er nicht in
`neededChannels` (Engine `instrumentChannelsInUse`: nicht stumme Spuren mit Inhalt — aktive Steps bzw. Regionen,
CC-Spuren zählen nicht — im aktuellen und vorgemerkten Pattern, im Song-Modus in allen Song-Patterns, dazu der
Keyboard-Fokus) liegt, sein Kanalpegel 3 s unter −70 dBFS war, kein Editor seiner Plug-ins offen ist, er keine
Aux-Abgänge/-Eingänge hat und er bereit ist. Ruhen: `Live.sleeping`, `rewire` trennt Instrument, Raten-, Effekt-
und Ausgleichsstufen vom Gain; Gain, Mixer und Summenanschluss bleiben, daher wirkt Wecken wie das Laden während
der Wiedergabe. Wecken sofort: Bedarf, Vorhören (`sendFromMain`), Editor. Ereignisse, die ein ruhendes
Instrument nicht abholt, verfallen nach der Verspätungsregel. Abschaltbar (`instrumentSleep`).

**Effektplätze ziehen (v1.20.107):** Belegte Effektplätze beginnen das Ziehen in AppKit
(`HoverTracker` mit Nutzlast „fofx|Kanal|Platz|Instanz“, `NSDraggingSource`), nicht über `.onDrag`:
unter macOS 12 begann `.onDrag` über den Tasten des Platzes nie. Die Ansicht fängt dann linkes Feld
und Mitte ab (Klick ohne Ziehen → Ein/Aus bzw. Editor), das rechte Feld bleibt dem Auswahlmenü.
Ablage unverändert über `EffectDropDelegate`.

**Nicht installierte Plug-ins (v1.20.106):** `PluginLifecycle.instantiate` fragt zuerst
`AudioComponentFindNext`. Ist die Komponente nicht registriert, kommt der Abschluss sofort mit nil
(Status `.missing`, Zustand bleibt in der Datei), ohne Auftrag an den Hilfsprozess. Unter macOS 12
blieb ein solcher Auftrag unbeantwortet, und alle späteren Ladeaufträge des Projekts warteten
im selben `AUHostingServiceXPC`.

```
Live-Spiel (ab v1.20.23): MIDI-Quellen → Eingang „FIRSTofFIFTH Keys“ → `LiveKeys.receive`
(CoreMIDI-Empfangsthread, einziger Produzent; Notentabelle 128 × Slot ohne Heap) →
`AUEventQueue.pushLive` (dritter Ring, 256, sofort, ohne Latenzausgleich) des Slots im Fokus.
Ziel setzt Main als Atomic (`updateLiveKeys`, nach jedem `publishSnapshot` und bei
`LaneFocus`-Wechsel). Off folgt dem On; Pedal/Pitchbend am alten Ziel zurückgesetzt. Quellen
des gewählten MIDI-Ausgangsgeräts (gleiche Entity) und die eigene virtuelle Quelle hängen nicht
am Eingang. Tests: `LiveKeysTests`.

advanceSteps ─ sendNote/outCC ─┬─ route < 0 ─▶ MIDIManager (CoreMIDI, Future-Timestamp)
                               └─ route ≥ 0 ─▶ AUEventQueue[route] ─▶ Render-Observer ─▶ scheduleMIDIEventBlock
```

**Zeitbasis.** Ein Ereignis trägt denselben `MIDITimeStamp` wie sein CoreMIDI-Gegenstück. Der Render-Observer
(Pre-Render, Audio-Thread des Instruments) gibt aus, was in `[mHostTime, mHostTime + frames)` fällt, mit
`AUEventSampleTimeImmediate + offset`. Überfälliges und „sofort" (Host-Zeit 0) → Offset 0. Der Tick-Vorlauf
(ein Intervall + 10 ms) liegt über üblichen Puffergrößen; reicht er nicht, klingt die Note verspätet, nie verfrüht.

**Thread-Besitz.**

| Teil | Besitzer |
|---|---|
| `tickRing` (SPSC) schreiben | Inhaber des Tick-Zutritts (Tick-Thread; Main nur quieszent oder als Off-Wächter) |
| `mainRing` (SPSC) schreiben | Main (Vorhören, Panik, Stop-Offs) |
| beide Ringe lesen, Warteliste (512) | Audio-Thread des Instruments |
| Generation, Belegung (`occupancy`), `active` | Atomics; Main schreibt |
| Rack, Kanäle, Knoten, Fenster | Main |

Kein Lock, kein Heap in Produzenten und Konsument. Der Observer fängt nur die Warteschlange (unretained; das Rack hält
alle 16 für seine Lebensdauer), den Schedule-Block und eine Konstante.

**Warteliste.** Ereignisse kommen nicht in Zeitfolge an. Der Konsument leert die Ringe in eine feste Liste und gibt je
Block das Fällige in Ankunftsreihenfolge aus (Off vor On desselben Zeitpunkts bleibt erhalten).

**Aufnahmevertrag (v1.13.13, Codex-Befund H1).** `push…` liefert `false` nur bei vollem Ring (gezählt: `rejected`).
Absichtlich verworfen (Warteschlange inaktiv, Ereignis für eine frühere Belegung) gilt als erledigt (`true`). Kein
Ereignis wird vor seiner Zeit ausgegeben: Bei voller Warteliste bleibt der Rest im Ring (gezählt: `backlog`); der Ring
füllt sich und weist ab — Gegendruck statt Vorziehen. Der Tick reagiert im Notenbuch (`sendNote`, `flushDueNoteOffs`):
ein abgewiesenes Off bleibt `pendingOff` und wird im nächsten Tick erneut versucht (spät, nicht verloren); ist das Off
eines Neuanschlags abgewiesen, klingt die alte Note weiter (Ende verlängert, kein neues On); ein abgewiesenes On
hinterlässt keinen Off-Auftrag. Abgewiesene CCs und Parameterwerte gehen verloren (der nächste Step setzt den Wert
neu). CoreMIDI meldet keine Ablehnung.

**Arbeitsgrenze (H7).** Je `render` höchstens `pendingCapacity` (512) Entnahmen aus beiden Ringen zusammen — auch
veraltete zählen — und ein Durchlauf der Warteliste (≤ 512). Gemessen (Debug-Build, M1 Pro, 64 Frames, volle Ringe und
Warteliste, 2000 Blöcke): Median 60 µs, 99 % 87 µs, Maximum 234 µs. Allokationsfreiheit ist durch Aufbau belegt (feste
Puffer, keine Collections, keine Closures mit Kontext im Pfad), nicht durch Messung.

**Leeren und Belegung (H2/H3).** Zwei nur steigende Zähler je Warteschlange: Generation (`invalidate()`: Stop, Panik,
Ausschalten) und Belegung (`beginOccupancy()`: Kanal angelegt/entfernt, Instrument geladen/getauscht). Ein Ereignis
gilt, solange beide Zähler den aktuellen entsprechen. Der Konsument liest beide zu Blockbeginn; trifft er auf ein
Ereignis mit NEUEREM Zähler (eingereiht nach einem Wechsel mitten im Block), übernimmt er dessen Stand — ein nach dem
Leeren eingereihtes Aufräumen geht nie verloren. Was vor dem Lesen schon zur Ausgabe bestimmt war, gehört zum Block.
Main fasst Ringe und Warteliste nie an. Stop: `silenceAll()` (invalidate + CC 123 auf allen Kanälen), danach ein
sofortiges Off je offener Note aus dem Notenbuch.

**Routing.** `TrackData.instrumentID` → `rack.route(for:)` / `rack.routeEpoch(for:)` → `TrackSnapshot.route` (Slot 0…15,
−1 = MIDI) und `routeEpoch`. Produzenten übergeben die Belegung, für die sie geplant haben; sie wird nicht beim
Einreihen nachgestempelt. Eine Belegungsänderung ruft `onRoutingChange` (Snapshot neu, sofern die Wiedergabe läuft).
Vorhören merkt sich die Belegung des On; das verspätete Off geht nur an dieselbe. Das Notenbuch hat je Ausgang einen
Abschnitt (1 + 16) und je Abschnitt die zugehörige Belegung (`portEpoch`): wechselt sie, verwirft `resetPort` die offenen
Offs der vorigen Belegung. Ohne geladenes Instrument ist die Warteschlange inaktiv und verwirft sofort.

**Ladeaufträge (H4).** `Live.instrumentRequest` ist ein nie wiederverwendetes Token; der Abschluss prüft Token UND
Identität der Live-Instanz (`live[id] === l`). Nach `replaceAll` (gleiche Kanal-UUID, neue Instanz) setzt ein alter
Abschluss nichts ein. Effekte hatten schon ein Token je Platz.

**Audio-Graph.** Instrument → Effekte → Kanal-Mixer (Pegel, Pan) → Main-Mixer → Standardausgang, Stereo in der
Abtastrate des Ausgangs. Die Engine entsteht mit dem ersten Kanal und läuft nur mit mindestens einem geladenen
Instrument. Bei `AVAudioEngineConfigurationChange` werden alle Ketten neu verbunden und die Observer neu installiert
(Abtastrate geht in die Umrechnung ein).

**Plug-ins.** Nur `.loadOutOfProcess` (seit v1.13.7 kein Rückfall in den App-Prozess). Zustand: `fullState` als binäre Property-List in
`PluginRef.state`; `captureStates()` vor jedem Speichern. Nicht ladbare Plug-ins behalten Referenz und Zustand.

**AVFAudio wirft Objective-C-Ausnahmen** bei Fehlbedienung (z. B. Tap auf einem abgehängten Knoten). In Swift sind sie
nicht abfangbar und können eine async-Funktion stumm hängen lassen. Reihenfolgen im Rack deshalb nicht umstellen, ohne
das zu bedenken: erst Observer/Tap entfernen, dann abhängen.

**Tests:** `AUEventQueueTests` (7, rein), `AUHostRoutingTests` (3), `AUHostPersistenceTests` (2),
`AUHostRealInstrumentTests` (1: echter DLS-Synthesizer außerhalb des Prozesses, Messung des Klangeinsatzes gegen die
geplante Host-Zeit, Schranke −2 … +60 ms; gemessen 0,11 … 0,15 ms).

**Offen / nicht geprüft:** Fremd-Plug-ins; Gerätewechsel und Sleep/Wake im Betrieb; Latenzausgleich intern/extern;
Hostkontext (`musicalContextBlock`, `transportStateBlock`); Offline-Rendering/Export; Lastprofil mit dichten Akkorden
und Ratchets gegen die Puffergrößen (1024 / 512); Sichtbarkeit der Überlaufzähler.

---

## Step-Klickfläche und Sekundärklick (v1.13.4)

- **Dekor ist nicht treffbar** (`VintageMaterials`: `allowsHitTesting(false)`). Jede bedienbare View, deren Fläche aus
  einem Materialbaustein besteht, braucht deshalb ein eigenes `.contentShape(...)` — sonst reagieren nur die Inhalte
  (Text, LED), nicht die Fläche. `StepButtonView` setzt es auf dem Tastenrahmen.
- **Rechtsklick:** SwiftUI hat keine Sekundärklick-Geste. `SecondaryClickCatcher` (`LaneGeometry.swift`) ist EINE
  AppKit-View je Lane, nicht je Step. Sie ist für alle anderen Ereignisse durchlässig (`hitTest` → nil, entschieden
  über `NSApp.currentEvent`) und nimmt einen Sekundärklick nur an, wenn er auf einem Step liegt.
- **Punkt → Step:** `LaneGeometry.stepIndex(...)` ist die Umkehrung des Zell-Layouts (`distributedStepWidth`,
  `stepGridLeadingPad`, `stepSpacing`). Wer das Layout der Step-Zeile ändert, ändert diese Funktion mit;
  `StepHitTests` prüft sie gegen das Layout für gerade und krumme Verhältnisse.
- **Edit-Card:** hängt an der Zelle in `StepGridView` (`editIndex`), außerhalb des `PlayheadGate` — nicht mehr in
  `StepButtonView`. ⌥+Klick meldet über `onEdit`.

---

## Textkontrast (v1.13.3)

- `VintageTheme.textSecondary` und `textDim` stehen nur auf dunklen Flächen (`background`, `panel`, `panelDark`,
  dunkles Metall). Mindestkontrast 4,5:1 bzw. 3:1, Reihenfolge `textDim` < `textSecondary` < `textPrimary`.
- Beschriftung auf Kunststofftasten (`PlasticKeyBackground`, `PlasticSegmentBackground`) im Ruhezustand:
  `textPrimary` — die Taste ist heller als die Fläche, Nebentext reicht dort nicht.
- Auf hellem Aluminium: `Mat.inkOnLight` / `inkOnLightSecondary`, nie die hellen Textfarben.
- Text nicht über `.opacity` abblenden, um Rang auszudrücken — dafür gibt es die drei Stufen.
- `ThemeContrastTests` rechnet die Kontraste aus den Farbwerten; wer eine Farbe ändert, sieht dort die Folge.

---

## Mixer — Kanalzüge, Solo, Pegelanzeigen (v1.13.1, Bedienung v1.13.5)

Dateien: `Views/MixerView.swift` (Dock, Züge, Summe), `Views/MixerControls.swift` (Kennlinien und Regler),
`Engine/InstrumentRack.swift` (`LevelMeter`, Mix-/Effektfunktionen).

- **Vorbild Planarium.** Kennlinien, Gesten und Zustände der Regler sind aus Planariums Kanalzug übernommen
  (`../Sick/Sources/SickPLSMonitor/HelmutChannelSurface.swift`, `SickPLSMonitorKit/FaderLaw.swift`, `PanDisplay`,
  `FaderMath`, `MeterLaw`, `ControlDragSession`). Wer dort die Bedienung ändert, zieht hier nach — und umgekehrt.
  Flächen bleiben FoF-Materialbausteine.
- **Einbau:** `MixerDock` sitzt in `MainView` zwischen `GlobalHScrollbar` und `StatusBar`, Höhe
  `MixerDock.minHeight … maxHeight`, sichtbar über `@AppStorage("showMixer")`. Nur der Faderweg ist nachgiebig
  (`StripRail.faderMin … faderMax`); der Spurbereich hat `minHeight: 150`. Der Mixer verändert weder Lane-Breiten
  noch `ViewportMetrics`.
- **Beobachtung:** `MixerContent` und `SumStrip` beobachten ausschließlich das `InstrumentRack`. Züge sind reine
  Wert-Views. Spurfarben (`RoutedTrackColor`) beobachten je ein `TrackViewModel`. Der Mixer beobachtet weder
  Playhead noch Scroll; Lanes beobachten das Rack nicht. `rack.highlightedChannel` ist `@Published` auf dem Rack,
  nicht auf Engine oder TrackViewModel — es invalidiert nur den Mixer.
- **Signalweg je Kanal:** Instrument → Effekte → Gain-Stufe (`AVAudioUnitEQ` ohne Bänder, `globalGain` −96 … +6 dB)
  → Kanal-Mixer (Panorama, Stumm) → Main-Mixer → Gain-Stufe der Summe → Ausgang. `AVAudioMixerNode.outputVolume`
  reicht nur bis 1,0; deshalb die eigene Gain-Stufe. Ohne bekanntes Ausgabeformat ist die Summen-Stufe nicht
  verdrahtet (`masterGainWired`), dann begrenzt der Main-Mixer auf 0 dB.
- **Solo/Mute:** Hörbar = nicht stumm UND (kein Kanal auf Solo ODER selbst auf Solo), umgesetzt über
  `mixer.outputVolume` (0 oder 1). Jede Änderung der Solo-Menge — Umschalten, Löschen, Ersetzen des Racks —
  rechnet alle Kanäle neu (`applyMixToAll`). Stumm heißt: das Instrument rendert weiter, Noten laufen weiter ein.
- **Pegel:** gespeichert als linearer Gain (`volume`, `masterVolume`, 0 … `InstrumentRack.maxGain`), nie als
  Faderstellung. `FaderLaw` rechnet Stellung 0 … 1 ↔ dB über die aufgedruckten Stützpunkte.
- **Regler-Zug (`ControlDragSession`):** Der Regler zeichnet aus eigenem Zustand und schreibt gebündelt (höchstens
  alle 40 ms) ins Rack — eine Faderbewegung wertet den Zug nicht mit Mausrate neu aus. Esc stellt den Anfangswert
  wieder her (lokaler Tastenmonitor nur während des Zugs). `ControlScrollAction` hält einen Scroll-Monitor nur,
  solange der Zeiger über dem Regler steht.
- **Pegelanzeigen:** Je Kanal-Mixer und hinter der Summen-Gain-Stufe ein Tap (`installTap`, 1024 Frames). Der
  Tap-Block läuft auf einem Hilfsthread von AVFAudio (nicht im Render-Durchlauf) und hält je Seite die höchste
  Spitze in zwei Atomics, bis die Anzeige sie abholt (`LevelMeter.take`). `MixerStereoMeter` liest im eigenen
  30-Hz-Takt (`TimelineView`, pausiert ohne laufendes Audio) und zeichnet in einem `Canvas`; Abfall (20 dB/s),
  Halb-dB-Rundung und Übersteuerungshaltezeit (2 s) sind reine Anzeige. Kein `@Published` je Pegelwert.
- **Tap-Reihenfolge:** Tap immer entfernen, bevor der Knoten neu verbunden oder abgehängt wird; nach
  Formatwechsel (Config-Change) neu setzen. Ein Tap auf einem abgehängten Knoten wirft eine nicht abfangbare
  ObjC-Ausnahme.
- **Plätze:** `assignEffect(_:at:in:)` ersetzt an Ort und Stelle (entfernen, an derselben Position einfügen) und
  merkt den Editor zum Öffnen nach dem Laden vor (über das Lade-Token, nicht über den Index).
  `setEffectBypassed` setzt `auAudioUnit.shouldBypassEffect`; der Effekt bleibt in der Kette. `moveEffect` bleibt
  im Rack (ohne Bedienelement).
- **Instrument Ein/Aus:** `PluginRef.bypassed` am Instrument. Aus = All Notes Off über den Main-Ring, dann
  `AUEventQueue.setActive(false)` — der Tick-Pfad verwirft danach an der Warteschlange, ohne das Rack zu kennen.
- **Editor-Fenster:** `requestViewController` liefert bei out-of-process geladenen AUs immer einen Controller, bei
  Plug-ins ohne eigene Oberfläche mit 1 × 1 pt großer View. Editoren unter 40 pt Kantenlänge werden durch
  `AUGenericView` in einer Scroll-View ersetzt; die Fenstergröße wird ausdrücklich gesetzt.
- **PANIC** (`SequencerEngine.panic`, Main): `rack.silenceAll()` + All Notes Off auf 16 MIDI-Kanälen. Berührt weder
  Notenbuch noch Tick-Zutritt; ausstehende Offs des Notenbuchs kommen danach normal und sind folgenlos.
- **Ausgangswahl:** einziger Weg ist `SequencerEngine.setOutput(of:to:)` (Command `.setInstrument`, Undo).
  Spurkopf und Kontextmenü teilen `TrackOutputItems`; sie beobachten `rack.directory` (`ChannelDirectory`: nur IDs
  und Namen, veröffentlicht nur bei Änderung dieser Liste) — nie das Rack selbst, sonst würde jede Faderbewegung
  alle Spurköpfe neu auswerten. Seit v1.13.6 Taste „MIDI"/„AU" (`TrackOutputMenu`) in Step- und CC-Kopf;
  „Neuer Instrumentenkanal" läuft über `setOutputToNewChannel(of:name:)` (Kanal anlegen + `setOutput`; Undo löst
  nur die Zuweisung). Die Taste ist eine eigene sichtbare Ebene, das `Menu` liegt mit leerem Label als
  `.overlay` darüber (v1.13.7): ein borderless-Menü zeichnet sein Label abgeblendet und ohne Tastenfläche.
- **Plug-in bei laufender Engine (v1.13.7):** `rewire` endet mit `adoptNewNodes`. Hat ein Knoten der Kette keine
  Render-Ressourcen (`renderResourcesAllocated == false`) und läuft die Engine, wird sie gestoppt und neu
  gestartet. Gemessen: ohne das rendert AVAudioEngine einen bei laufender Engine angelegten Kanal nicht (Pegel 0),
  und UADx-Plug-ins bleiben im Zustand `CachedInit` (unscharfer Editor), weil sie ihre Freischaltung bis zum
  Anlegen der Render-Ressourcen aufschieben. Test `channelAddedWhileEngineRunsIsRendered`.
- **Step-Ziehen (v1.13.8):** `PitchDragSession.anchorY` ist die Translation beim Sitzungsbeginn; Halbtöne und
  Velocity zählen ab dort (die Geste meldet erst nach 8 pt). `editsVelocity` (⌥ beim Beginn) lässt dieselbe Sitzung
  die Velocity schreiben — live über `.setSteps` ohne Undo, Commit/Abbruch unverändert über den Snapshot.
- **CC-Lane → Instrument-Parameter (v1.13.9, Bindung v1.13.13):** `LaneData.ccParameter` (`ParameterRef`: Adresse,
  Name, `component` = `PluginRef.componentKey` des Instruments bei der Wahl). Beim Snapshot-Bau (Main) löst
  `rack.resolveParameter` auf: nur gegen ein bereites Instrument desselben Plug-ins (fehlt `component` — Dateien aus
  v1.13.9 … v1.13.12 —, gilt jedes). Aufgelöst → `TrackSnapshot.parameter`; geht die Spur auf ein Instrument, ist das
  Ziel aber nicht auflösbar → `ccUnresolved`: die Lane sendet NICHTS (kein Ersatz-MIDI-CC). Die Kopf-Taste zeigt das
  mit „?" (über `ChannelDirectory.Entry.readyInstrument`, ohne das Rack zu beobachten). Nach dem Laden ruft das Rack
  `onRoutingChange`. Tick-Pfad: `AUEventQueue.pushParameterFromTick` (Ereignis mit `isParameter`, Wert als
  Float-Bitmuster); der Render-Observer gibt es über `scheduleParameterBlock` aus. Kein Heap, kein Lock. Die
  Parameterliste liest `rack.parameters(for:)` einmal je geladenem Instrument aus dem Parameterbaum (Main, Cache).
- **CC-Learn (v1.20.108):** `ParameterLearn` (eigenes `ObservableObject`, nur `trackID` veröffentlicht, beobachtet
  von `CCLearnButton`) hängt für eine Sitzung Beobachter an die Parameterbäume aller geladenen Plug-ins des Kanals
  (`InstrumentRack.learnSources`). Meldungen springen mit Sitzungsnummer nach Main. In den ersten 0,4 s gemeldete
  Parameter gelten als selbstbewegt; Ziele aller CC-Spuren des Kanals sind ausgenommen (FoF schreibt sie selbst).
  Der erste danach gemeldete schreibbare Parameter wird Ziel über `ModelWriter .setCCLaneParameter` (Projekt-Undo);
  `ParameterCatalog.ref` bildet die Bindung wie die Liste. Abbruch: Esc (lokaler Tastenmonitor), zweiter Klick, 30 s,
  `structureDidChange` (Spur weg oder anderer Kanal). Kein Tick-/Renderpfad berührt.
- **CC-Lane → Effekt-Parameter (v1.17.1):** `ParameterRef.effect` = laufende Nummer unter den Effekten mit derselben
  `component` in der Kette (nil = Instrument; Effekte haben keine dauerhafte Kennung). Jeder GELADENE Effekt belegt
  einen Platz im festen Block `rack.effectQueues` (`maxChannels × maxEffectsPerChannel` = 64 `AUEventQueue`, in
  `init` angelegt, nie freigegeben); `assignEffectQueue` beim Laden (Belegung neu, aktiv, Render-Observer am Effekt),
  `releaseEffectQueue` vor dem Abhängen bei Entfernen/Kanal weg (Observer ab, Belegung neu, Platz zurück). Der
  Observer ist derselbe wie beim Instrument, nur Parameter: Vor-Render, `scheduleParameterBlock` mit Sample-Offset
  — der Effekt rendert danach denselben Block. `ParameterTarget.queue/epoch` im Snapshot; der Tick schreibt über
  `TickOutputs.effectQueues[queue]` mit dieser Belegung (kein Rack-Zugriff). Latenzausgleich je Effekt = Latenz
  des Effekts und aller späteren der Kette. Laden/Entfernen/Verschieben ruft `onRoutingChange`; `silenceAll`
  leert auch Effekt-Warteschlangen; `ChannelDirectory.Entry.readyEffects` hält das „?" im Kopf aktuell. Auswahl:
  `CCTargetPicker` (Fenster: MIDI-CC, Plug-in, Suche, alphabetisch mit natürlicher Zahlenfolge, Gruppe daneben)
  statt des langen Menüs. Nachweis: `effectParameterTargetReachesTheEffectQueue`, `parameterEventReachesTheRealEffect`
  (Apple AUDelay ausgelagert).
- **Host-Takt für Plug-ins (v1.17.2):** AUs synchronisieren über den Host, nicht über MIDI-Clock. Jedes Instrument
  und jeder Effekt bekommt vor dem Einhängen `musicalContextBlock` und `transportStateBlock` (`rack.setHostBlocks`).
  Quelle `HostSync` (Seqlock, ein Platz): der Tick schreibt je Puls `publish(pulse:host:bpm:)` auf `outTime` (derselbe
  Zeitpunkt wie Noten/Taktanker), `beginSession` beim Sitzungsbeginn; Main nur `stop(at:)` (über
  `transportStopped`, beim Songende auf dem Endpuls) und `setIdleTempo` (bei jedem Publizieren). Die Blöcke laufen
  auf dem Audio-Thread des Plug-ins, lesen nur Atomics: Host-Zeit des laufenden Blocks aus `renderStamps[i]` (vom
  Vor-Render-Observer gesetzt; Instrument i = Kanal-Slot, Effekt i = 16 + Effekt-Platz) plus Latenzausgleich der
  Warteschlange → Beat = Puls/24 + Zeit × Tempo. Taktart 4/4; vor dem ersten Puls und nach dem Ende „steht" der
  Transport, die Position bleibt am Ende. EXT: Tempo = `bundle.bpm` (gemessenes Tempo), Position aus den Pulsen.
  Nicht enthalten: MIDI-Clock (0xF8) an Plug-ins; Loop-/Zyklusbereich (0).
  **Absicherung `ensureHostBlocks`:** In drei von sechs Volltests meldete ein unter Last (27–53 s Ladezeit)
  ausgelagert geladenes DLS-Instrument den vor dem Einhängen gesetzten `musicalContextBlock` danach dauerhaft als nil
  (kein Ungültigwerden, kein Neuladen; der Effekt im selben Kanal behielt ihn). Ursache nicht belegt — vermutlich
  schließt der XPC-Stellvertreter seine Einrichtung nach unserem Setzen ab. Deshalb prüft das Rack nach jedem Laden
  und je Wächter-Durchlauf (4 Hz) alle Plug-ins und setzt fehlende Blöcke neu (Diagnose-Ereignis
  `hostBlocksReapplied`). Danach zwei Volltests grün. Offen: ob ein nach dem Anlegen der Renderressourcen neu
  gesetzter Block im Plug-in-Prozess ankommt — Nachweis per Hörprobe mit einem tempo-synchronen Plug-in.
- **Gate-Anzeige (v1.17.1):** `Step.gate` bleibt in Steps. Die Stufen des Gate-Reglers sind echte Notenlängen
  (1/64 … 8 Takte, `Step.gateSteps(stepSixteenths:)`), umgerechnet über `LaneData.stepSixteenths`; Obergrenze ein
  Takt oder ein Step. Vorher galt 1 Step = 1/16 — falsch bei Pad-Steps und anderen Steplängen.
- **Klickflächen (v1.13.9):** Materialflächen sind nicht treffbar. Tastenstile setzen deshalb
  `.contentShape(Rectangle())`; statt `.buttonStyle(.plain)` gilt in Views `.buttonStyle(.fullArea)`.
- **Sandbox und Plug-ins (v1.13.17):** FoF bleibt in der App-Sandbox (Container-Pfade für
  Presets, Einstellungen und Diagnose). Nicht sandbox-taugliche AUs (ohne `sandboxSafe`, z. B.
  UADx, Odin 2) lösen sonst eine Systemabfrage „Sicherheitseinstellungen senken“ aus; dafür
  trägt die App `com.apple.security.temporary-exception.audio-unit-host`. Zulässig bei
  Developer ID, nicht im App Store.
- **Spurkopf (v1.13.17):** keine leeren `.contextMenu {}` an Tasten (sie sollten das Spurmenü
  unterdrücken, beschränkten unter macOS aber die Trefferfläche auf die Beschriftung). Der Kopf
  trägt `.contentShape(Rectangle())` vor `.contextMenu`, damit auch freie Flächen das Spurmenü
  öffnen. Menüs (`Menu`) setzen die Trefferfläche an ihrem Label.
- **Fensterkopf (v1.13.10):** `MainView` rückt um `titlebarOverlap` ein; `TitlebarOverlapReader` (NSView hinter der
  eingerückten Fläche) misst Oberkante gegen `window.contentLayoutRect` bei Layout, Größenänderung und Vollbild.
- **Produktname (v1.13.10):** Build-Produkt `FIRSTofFIFTH.app` (`PRODUCT_NAME`), Modul weiter `VintageSequencer`
  (`PRODUCT_MODULE_NAME`); `TEST_HOST` zeigt auf `FIRSTofFIFTH.app/…/FIRSTofFIFTH`.
- **Wächter der Audioausgabe (v1.13.11, v1.13.14):** `InstrumentRack.watchdogTick` (Main-Timer 4 Hz, läuft bei
  geladenen Instrumenten oder laufender Diagnose). Entscheidung als reine Funktion `watchdogFinding`: `.stopped`
  (Engine läuft nicht), `.nonFinite` (ein Tap sah NaN/∞, `LevelMeter.hasNonFinite` — nur ansehen; abgeholt wird
  erst bei der Behandlung, damit ein Befund in der 3-s-Sperrfrist stehen bleibt), `.stalled` (Summen-Tap
  `stallTicks` = 8 Prüfungen ≈ 2 s ohne neuen Block). Reaktion: `stop`, `reset`, `rebuildGraph`. Nach 2 s prüft
  `recoveryCheck`, ob wieder Blöcke kommen (`lastRecoveryOutcome`: erholt / ohne Erfolg). Log: Subsystem der
  Bundle-ID, Kategorie `audio`. Grenze: endliche Überpegel und Gleichanteil erkennt der Wächter nicht; Blöcke am Tap
  belegen keine Ausgabe am Gerät.
- **Audio-Diagnose (v1.13.14):** `AudioDiagnostics` (Main) schreibt JSON Lines nach
  `Application Support/FIRSTofFIFTH/Diagnostics/` im Container; Serialisieren auf Main, Schreiben auf serieller
  Queue, `stop` wartet auf sie. Jede Zeile: `t` (s seit Start), `n` (laufende Nummer), `k` (Art). Probe `s` aus dem
  Wächter-Timer: `dt` (tatsächlicher Abstand), `sum`/`ch[]` mit `peak` (größter endlicher Betrag), `over1`,
  `over16`, `nan`, `dc`, `rms` (letzter Block), `blocks`; je Kanal zusätzlich `auPre`/`auPost`/`auErr`
  (Render-Durchläufe/Fehler des Instruments), `rejected`/`backlog` der Warteschlange; `device` (CoreAudio, nur
  lesen). Ereignisse: `start`, `stop`, `load`, `loadError`, `config`, `rebuild` (Dauer), `restart`,
  `watchdog`, `recovery`, `au` (KVO `currentPreset`/`parameterTree`/`allParameterValues`), `invalidated`
  (`kAudioComponentInstanceInvalidationNotification`), `device`, `play`, `stop`, `mark`.
  Messquellen: `LevelMeter.takeDiagnostics` (eigene Atomics, verbraucht `take` der Anzeige nicht) und Zähler in
  `AUEventQueue` (`preRenders`, `postRenders`, `renderErrors`), die der Render-Observer nur inkrementiert. Kein
  zusätzlicher Tap. Ein-Zustand in `UserDefaults` (`audioDiagnosticsOn`).
- **Keine eigenen AU-Klassen im Graphen:** `AUAudioUnit.registerSubclass` + In-Process-Instanz scheitert in der
  Sandbox (`invalidComponentID`, bzw. NSException in `AVAudioUnitEffect(audioComponentDescription:)`, die den
  Main-Executor beschädigt). Gemessen v1.13.14, verworfen.
- **Drone-Step (v1.13.12):** `StepSnapshot.isDrone`. Tick-Pfad: ein Anschlag (Ratchet 1), Off bei
  `on + stepDuration × (stepCount + 0,5)`. `sendNote(tie: true)`: steht für die Note noch ein Off aus, das nicht
  vor dem neuen On liegt, wird nur `pendingOff` hinausgeschoben (kein Off, kein On). Der halbe Step Überhang stellt
  sicher, dass das Off beim Wiederkommen des Steps noch im Buch steht (`flushDueNoteOffs` gibt nur bis zum
  Tick-Zeitpunkt aus). `earliestPendingOff` darf danach zu früh stehen; die Off-Ausgabe rechnet es neu.
- **Nur out-of-process:** `instantiate` hat keinen In-Process-Rückfall; der würde in der Sandbox den Systemdialog
  zum Senken der Sicherheitseinstellungen auslösen.

---

## GUI-Revision — Gesten- und Bearbeitungsverträge (v1.12.23)

Anlass: Codex-Durchsicht der GUI vom 2026-11-12 (sechs Befunde). Kein Eingriff in den Tick-Pfad.

- **Auto-Scroll (`EdgeScrollVelocity`):** Zone = min(80 px, nutzbare Breite / 4) je Seite; nutzbare Breite = Viewport
  minus Insets. Damit überlappen die Zonen nie und die mittlere Hälfte ist scrollfrei. Im Inset und jenseits der Kante gilt
  volle Geschwindigkeit. Rubberband meldet Lane-Koordinaten (Insets 0), `HandleNSView` Fensterkoordinaten mit Spurkopf
  (links) und 40 px Rand (rechts) als Inset.
- **Undo in Dialogen:** Sheets und Popover haben nicht zuverlässig den Undo-Manager des Hauptfensters in der Umgebung;
  sie verwenden `engine.undoManager`. `MultiStepEditView` schreibt live ohne Undo und registriert beim Schließen einen
  Schritt (Ausgangsstand → Endstand), nur wenn etwas geändert wurde.
- **Tonzuordnung:** Vorschau und Eintrag verwenden denselben quantisierten Ton. Modus TON ersetzt, Modus AKKORD
  schaltet einen Akkordton um; ⇧ erzwingt Akkord.
- **Drum-Modus:** `TrackData.isDrum` ist reiner Bearbeitungs-/Anzeigezustand. Views fragen nie mehr `midiChannel == 10`.
  Der Snapshot enthält das Feld nicht; der Tick-Pfad kennt es nicht.
- **Rubberband:** Nullbreite wählt nichts. Maßgeblich bleibt allein die horizontale Spanne; die Höhe hat keine Bedeutung.
- **Auswahlleiste:** unsichtbar, solange `rubberAnchorContentX != nil`; bereinigt die Auswahl bei kleinerer Step-Anzahl.

**Nicht umgesetzt (braucht Stephan-Entscheid zum Layout):** dauerhaft sichtbarer Step-Inspector, feste Position der
Auswahlleiste ohne jeden Layoutsprung, Zusammenlegen der doppelten Bedienstellen für Anzahl/Verhältnis (Eck-Anfasser und
rechte Felder), Noteneingabe als Text oder per MIDI, Tastatur-/VoiceOver-Vertrag.

---

## Notenbuch — Offs kurz vor ihrem Zeitpunkt (v1.12.22)

Quelle: `SequencerEngine.swift` („Notenbuch", „Off-Wächter"). Ersetzt die Buchführung aus v1.12.19 (nur spätestes Off).

**Problem.** Ein an CoreMIDI übergebenes Off ist nicht rückholbar. Mit dem On geplant, traf es jede später begonnene
gleiche Note (Kanal + Tonhöhe), deren On vor diesem Off lag.

**Vertrag.** Je Note drei Zeitpunkte: `pendingOff` (noch nicht übergeben), `sentOff`, `lastOn`.

- `sendNote` (Tick-Pfad) ist der einzige Weg, ein Playback-On auszugeben. Steht ein `pendingOff` aus:
  liegt es nach dem neuen On → Off auf dem neuen On, `pendingOff = max(alt, neu)`; sonst → altes Off mit eigenem Zeitpunkt
  senden, neues eintragen.
- `flushDueNoteOffs(upTo: T(k))` läuft am Ende von `advanceSteps`, **nach** allen Ons des Ticks. Horizont ist der
  Tick-Zeitpunkt: Der nächste Tick wird erst kurz vor T(k) ausgegeben und erzeugt nur Ons nach T(k) (Vorlauf-Vertrag der
  Clock-Quelle, Overshoot < 1 Intervall). Ein gesendetes Off kann daher keine spätere Note treffen. Im EXT-Modus ist
  T(k) = Ankunft + geschätztes Intervall; Offs können dort um den Puls-Jitter verspätet hinausgehen.
- Kosten: `earliestPendingOff` erspart den Durchlauf (2048 Einträge), wenn nichts fällig ist. Kein Heap, kein Lock.
- Bricht ein Tick vor `advanceSteps` ab (kein Snapshot), gehen fällige Offs mit dem nächsten Tick hinaus.

**Stop** (`sendPendingNoteOffs`, nur quieszent): Off für jede Note mit `pendingOff != 0` oder `sentOff > jetzt` (der Flush
des Ausgangs kann es verworfen haben). Liegt `lastOn` noch in der Zukunft, wird das Off auf `lastOn + 1 ms` datiert —
`MIDIReceived` (virtuelle Quelle) kennt keinen Flush, das On kommt dort noch an (Befund B5).

**Off-Wächter.** Main-Timer (100 ms), nur während der Wiedergabe. Bedingung: EXT-Modus, `hasPendingOffs`, letzter externer
Tick älter als 300 ms. Dann nimmt er den Tick-Zutritt per `enterTick` (Buch gehört dem Inhaber des Zutritts) und sendet
Offs bis „jetzt". Ein in genau diesem Moment eintreffender Puls würde abgewiesen und gezählt — nur möglich, wenn die Clock
nach einem Stillstand exakt während der wenigen Mikrosekunden wieder einsetzt. Im INT-Modus tut der Wächter nichts.

**Grenzen.** Ons derselben Note, die innerhalb eines Ticks in nicht aufsteigender Zeitfolge entstehen (zwei Spuren, eine mit
Offset), werden in Erzeugungsreihenfolge aufgelöst; das zweite On bekommt dann kein eigenes Off davor. Nach Stop + sofortigem
Neustart kann ein hinter ein Zukunfts-On datiertes Off die erste gleiche Note der neuen Sitzung kürzen.

**Spurgrenze.** `maxTracksPerPattern = runtimeSlotCount / 2` (128): aktuelles und vorgemerktes Pattern belegen gleichzeitig
Slots. Geladene Presets mit mehr Spuren laden weiter; überzählige Spuren bleiben stumm (`slot == -1`).

**Tests:** `EngineCoreNoteOffTests` (6).

---

## Clock-Quelle — Echtzeit-Thread (v1.12.21)

Quelle: `Engine/ClockSource.swift` (ersetzt `AudioClockSource.swift`). Ältere Abschnitte unten nennen noch
`AudioClockSource`/„Tap"/„80 ms"/„120 ms Lookahead" — sie beschreiben den damaligen Stand.

**Befund (Messung 2026-11-12, 44,1 kHz, 120 BPM).** Der Tap auf dem Mixer lieferte 4410 Frames (100 ms) statt der
angeforderten 256, auf einem Thread ohne Time-Constraint-Policy (QoS default). Ticks kamen in Schüben von ~5; der Vorlauf
eines Ticks (Ausgabe → Zeitstempel) schwankte zwischen 47 und 151 ms. Die 120 ms Lookahead waren also kein Sicherheitspolster,
sondern knapp bemessen. Die Zeitstempel selbst waren bereits reine Host-Zeit-Arithmetik; der Tap war nur der Wecker.

**Jetzt.** Ein Thread mit `THREAD_TIME_CONSTRAINT_POLICY` wird per `mach_wait_until` einmal pro Tick geweckt.

- **Raster:** `T(k+1) = T(k) + Intervall(BPM)`, in `mach_absolute_time`-Einheiten (= `MIDITimeStamp`), als `Double`
  geführt und erst bei der Ausgabe gerundet. BPM-Änderungen wirken ab dem nächsten Intervall ohne Phasensprung.
- **Vorlauf-Vertrag:** Tick k wird `emitMargin` (10 ms) vor `T(k−1)` ausgegeben, also **ein Tick-Intervall + 10 ms** vor
  seinem Zeitpunkt. Das volle Intervall ist Pflicht: `advanceSteps` datiert Steps mit gebrochenem Raster um den
  `pulseAccumulator`-Überschuss (< 1 Intervall) zurück. Wer den Vorlauf verkürzt, schiebt diese Steps in den Safety-Clamp.
- **Aufholen:** Bis zwei Intervalle Rückstand werden Ticks sofort nachgereicht (der Tick-Pfad klemmt Noten auf „jetzt + 1 ms"
  und verwirft geklemmte 0xF8, RT-4a unverändert). Darüber wird das Raster an „jetzt" neu verankert.
- **Start/Stop:** Generation-Zähler (Atomic). `stop()` wartet nicht auf den Thread; er endet beim nächsten Aufwachen, ohne
  `onTick` zu rufen, wenn seine Generation abgelöst ist. Einen bereits laufenden Tick weist `enterTick` ab bzw. `stop()`
  wartet ihn über `activeTick` ab (Engine-Kern, unverändert). Der Thread hält nur den internen `State`, nicht die Engine.
- **RT-Regeln im Thread:** kein Heap, kein Lock, kein Logging; `onTick` wird einmal vor der Schleife geladen.
- **Rückfall:** Lehnt der Kernel die Policy ab, läuft der Thread mit QoS `userInteractive` weiter.

**Messung nachher (gleicher Rechner):** Vorlauf 30,7…30,8 ms, Ausgabeabstand 20,79…20,89 ms, größte Weckverspätung 0,08 ms.

**Tests:** `EngineCoreRealClockTests` — Vorlauf-Vertrag und additives Raster der Quelle; Neustart-Zyklen mit genau einem
0xFA und Step 1 auf dem ersten Puls. `PerformanceBaselineTests.testEngineTickJitter_60Seconds` misst weiter den Weck-Jitter.

**Nicht geprüft:** Verhalten an Hardware. EXT-Modus ist unberührt (eigener EMA-Vorlauf).

---

## Views — Beobachtungsregeln (v1.12.20)

Quelle: `Views/LaneLeafViews.swift`, `StepGridView`, `CCLaneBodyView`, `InteractionController`.

- **Lanes beobachten keine hochfrequenten Objekte.** `StepGridView`/`CCLaneBodyView` deklarieren weder `PlaybackDisplayState`
  noch `ScrollState` noch `InteractionController` als `@EnvironmentObject`. Darstellung über Blatt-Views: `PlayheadGate`
  (liefert „ist aktueller Step“), `.laneScrollShift()` (Offset), `RubberBandLayer`. Gesten lesen den Scroll-Offset zum
  Ereigniszeitpunkt über `engine.scrollState.hScrollOffset`.
- **Controller, die nur aufgerufen werden, sind einfache Referenzen** (`engine.interactionController`), keine beobachteten
  Objekte. `@Published` nur für Felder, die eine View darstellt oder ein Combine-Abonnent braucht.
- **Messbar:** `BodyRunCounter.shared.total(_:)` zählt body-Läufe kumulativ; `ObservationHygieneTests` verlangen 0 Lane-/Zeilen-
  Läufe bei Playhead-, Scroll- und Noten-Updates. Neue Lane-Zustände gegen diese Tests prüfen.
- **Session-Abbruch:** Jede Änderung, die Lanes verschwinden lässt (Struktur, `setPattern`, Patternwechsel, Load/New), ruft
  `engine.cancelInteractionSession()`. Neue Session-Typen müssen in `InteractionController.cancelActiveSession` aufgenommen werden.
- **Strings:** auch Fehlermeldungen aus Nicht-View-Code über `Str` (`engine.strings`).

---

## Engine-Kern — Tick-Pfad-Verträge (v1.12.19)

Quelle: `SequencerEngine.swift`, `PlaybackSnapshot.swift`, `DisplayEventBuffer.swift`, `EngineEventBuffer.swift`,
`ClockSource.swift` (bis v1.12.20 `AudioClockSource.swift`). Das Hazard-Protokoll des Snapshot-Erwerbs (S01) ist unverändert.

- **Tick-Zutritt.** `enterTick()`: CAS `activeTick` false→true, danach `isPlayingRT` prüfen; `exitTick()` nach dem letzten
  Send des Ticks. Höchstens ein Thread im Tick-Pfad (setzt die Single-Reader-Annahme des Hazard-Protokolls durch); der
  Verlierer verwirft seinen Tick (`rejectedTicks`), er wartet nie. Mit `stop()` ein Dekker-Paar (Tick: store activeTick → load
  isPlayingRT; stop: store isPlayingRT → load activeTick; alle seq_cst). Nach `stop()` + Quieszenz kann kein Tick mehr eintreten.
  Alles, was dem Tick-Thread gehört (Runtime-Slots, PRNG, Notenbuch, `rtActiveSerial`), wird nur innerhalb des Zutritts berührt.
- **Runtime-Zuordnung im Snapshot.** `TrackSnapshot.slot/.epoch`. Main vergibt je Track-UUID einen Slot (0…255) mit neuer
  Epoche (`runtimeBinding`), hält ihn, solange der Track im aktuellen oder vorgemerkten Pattern liegt, und gibt ihn danach frei
  (`releaseUnusedSlots`). Der Tick-Thread setzt eine Runtime zurück, wenn `runtime.epoch != snapshot.epoch`. Main fasst den
  Slot-Block nie an. `beginRuntimeSession()` (play/EXT-Start) verwirft alle Bindungen. Kein Slot frei → `slot == -1` → Track stumm.
- **Erster Tick.** Eine frische Runtime (`armed`) löst auf ihrem ersten Tick sofort Step 1 aus; danach gilt der Pulse-Akkumulator.
- **Patternwechsel.** Im Playback publiziert Main das Zielpattern fertig gebaut als `bundle.queued`. Der Tick-Thread rechnet
  auf Kopien voraus, ob Track 0 auf diesem Tick auf Step 0 springt (`track0WillWrap`), und spielt dann ab diesem Tick `queued`
  (Aktivierung `serial + 1`, publiziert in `rtSwitchedSerial`). Main zieht nach (`reconcilePatternSwitch`, aufgerufen im Drain,
  in jedem `publishSnapshot`, in `switchPattern` und `stop`) und publiziert mit der neuen Aktivierung; Slots/Epochen bleiben,
  es gibt keinen Neustart. Das Ring-Event ist nur Weckruf. Eine geänderte Vormerkung behält `serial + 1`.
- **Notenbuch.** `noteBook[(ch-1)*128 + note]` = spätester geplanter Off-Zeitpunkt, geschrieben beim Übergeben des On.
  `sendPendingNoteOffs()` (nur quieszent, nach `MIDIFlushOutput`) sendet für jeden Eintrag in der Zukunft ein sofortiges Off.
  Grenze: zwei überlappende gleiche Noten teilen einen Eintrag; das frühere, bereits geplante Off kann die spätere Note weiterhin
  kürzen (offen). Virtueller Ausgang: `MIDIReceived`-Zukunftsereignisse lassen sich nicht zurückziehen (B5, offen).
- **Ringe.** `DisplayEventBuffer` (1024) und `EngineEventBuffer` (256): monotone Zähler, `tail` nur Producer, `head` nur
  Consumer, kein Lock. Voll → verwerfen; beide tragen nur verzichtbare Hinweise.
- **Clock-Quelle.** Geteilter Zustand nur über Atomics (`bpmBits`, `startGeneration`). `stop()` fasst Tap-Zustand nicht an;
  der Tap setzt seine Phase neu auf, wenn sich die Generation geändert hat.
- **EXT-Messzustand** (`ext*`) gehört dem MIDI-Read-Thread; Main setzt nur `extResetRequested`.
- **Testnaht.** `MIDIManager._testSendObserver` (DEBUG) am Sendekern `sendRTSafe`; nur außerhalb des Playbacks setzen.

---

## Command-Schicht — Identität, Undo, Struktur (v1.12.18)

Quelle: `SequencerEngine.swift` („Track-Struktur"), `ModelWriter.swift`, `SequencerEngine+PresetIO.swift`.

- **Instanzen sind die Identität.** Undo/Redo von Add/Insert/Duplicate/Remove setzt dieselbe `TrackData`-Instanz wieder ein
  (`TrackPlacement` = Pattern + Track + Position, gehalten vom Undo-Eintrag). Nie über JSON neu decodieren: ModelWriter-Undos
  zielen auf `LaneData`/`TrackData`-Instanzen und würden sonst ins Leere greifen. Dasselbe gilt für Pattern-Paste
  (`setPattern(at:to:)` tauscht `Pattern`-Instanzen).
- **Entfernen per Identität (`===`), Einfügen per gemerkter Position je Pattern.** Kein gemeinsamer Index über Patterns.
  Ein Placement wirkt nur, solange sein Pattern Teil von `engine.patterns` ist. Kein Pattern wird auf 0 Tracks reduziert.
- **UUIDs sind über Patterns eindeutig.** Alles, was Tracks kopiert (Duplicate, Pattern-Paste), nutzt `freshCopy()`.
  `viewModel(for:)` prüft zusätzlich `vm.data === td`; Load/New verwerfen den Cache vollständig.
- **Undo-Verlauf gehört zum Projekt.** `engine.undoManager` (weak, von `MainView` gesetzt). Load/New rufen `removeAllActions()`.
  Jede nicht rückgängig machbare Ersetzung von Modellobjekten muss den Stack leeren.
- **Ein Weg für Strukturänderungen aus Views:** `add/insert/duplicate/removeTrackUndoable`. Views registrieren dafür kein Undo.
  Abschluss jeder Strukturmutation ist `structureDidChange` (Dirty, Learn-Ziel löschen, `objectWillChange`, im Playback
  Runtime-Command + Display + Snapshot).
- **Combine-Sinks auf `@Published` lesen den emittierten Wert.** `@Published` emittiert im `willSet`; ein Rücklesen der Property
  im Sink liefert den alten Stand (`pattern.$tracks` → `rebuildAllTrackSubs(pending:)`, `$bpm` → `publishSnapshot(bpmOverride:)`).
  Alternative: per `main.async` nachlaufen (Swing).
- **Knob-Drags:** live ohne Undo schreiben, am Drag-Ende ein `setSteps` mit Ausgangszustand (`knobEditingChanged`-Environment).
- **Preset-IO:** Schreiben immer `.atomic`; `savePreset()`/`savePresetInPlace()` liefern `Bool`, Aufrufer vor destruktiven
  Schritten müssen ihn prüfen. Vier Pattern-Slots sind Invariante nach `loadData` (Auffüllen, kein Formatwechsel).

---

## GUI-01 — Material- und Render-Invarianten (v1.12.13)

Quelle der Bausteine: `Theme/VintageMaterials.swift` (Namensraum `Mat`, `MaterialTone`, `MetalSurface`, `MetalPlate`,
`GridWellSurface`, `GlassDisplayBackground`, `PlasticKeyBackground`, `KnobFace`, `MaterialFader`, `MaterialFaderMath`).

- **Licht:** einheitlich links oben (helle Kante oben/links, dunkle unten/rechts). Standard-Tasterkanten (`PlasticKeyBackground(.standard)`) sind diagonal beleuchtet; Step-Taster nutzen seit v1.12.17 das gleichmäßigere Profil `.step` (siehe GUI-02).
- **Statisch:** Texturen sind `static let` (einmal erzeugt, deterministischer xorshift-Seed → identische Tile bei jedem Start),
  gezeichnet als Tile; Patina (wärmeres/nachgedunkeltes Aluminium, 6 feine Gebrauchsspuren je Tile, zwei ortsfeste
  Mattstellen, Kantenabrieb als wechselnde Lichtkante, polierte Griffkanten) ist reine Konstante — keine Zufallsarbeit pro
  View-/Playback-Update. Keine Theme-Einstellung, kein `@Published`, keine Engine-Beobachtung für Dekor.
- **Kosten:** keine Schatten pro Step-Zelle (Plastik entsteht aus Verlauf + Kantenstrich); Schatten nur an Fadergriff/Knopf-Face.
  Dekorflächen sind `allowsHitTesting(false)`. Gemessen (Offscreen, 64 Playhead-Updates, 4 Step-Spuren + 1 CC-Spur):
  `StepButtonView.body` 8,0 je Update vorher wie nachher (512 gesamt; `.equatable()`-Gating unverändert);
  Dauer je Update vorher 13,2 ms, nachher 14,7 / 15,0 ms (zwei Läufe, ≈ +1,5–1,8 ms, Offscreen/Messrauschen nicht bereinigt).
  Das ist eine UI-Regression-Messung, keine Timing-Freigabe.
- **Helles Metall:** Text darauf immer `Mat.inkOnLight*` (dunkel); `KnobView(onLight:)` schaltet Beschriftung und Bogenspur.
- **WIDTH-Fader:** Wert ist Quelle der Wahrheit (`StepWidthState.size`, 30…120, Schritt 1); Position = Anteil × Verfahrweg
  (Resize ändert den Wert nie). Drag ist relativ zum Startwert (kein Sprung beim Greifen), Klemmung am Verfahrweg.
  Startwert seit v1.16.2: `StepWidthState.startSize` (Bereichsmitte, 75 px) bei jedem Start; keine Persistenz.
- **Menütasten im Spurkopf (v1.16.2):** Kein SwiftUI-`Menu` (borderless) als Taste — es nimmt Klicks nur auf
  seiner Titelfläche an. Muster: `MenuKey` (ButtonStyles.swift) = Button `.fullArea` + beim Klick gebautes `NSMenu`;
  so auch `CCTargetButton`, `TrackOutputMenu`, Akkordquelle, Mixer-Platzwahl, „+ Spur“, Loop-Taktzahl.
- **Bestehende Layoutgrenze (unverändert):** Bei 920 pt Mindestbreite wird Transporttext umgebrochen/gekürzt (Logo, „PATTERN“).
  GUI-01 hält BPM, TAP, SWING, INT/EXT, LEARN, WIDTH vollständig sichtbar (zuvor wurden „INT“/„SWING“ umgebrochen).

## G01-R1 — Zoom-/Metrik-Vertrag (v1.12.16, Review H1)

**Fehler (aus G01 v1.12.15):** `adjustScroll` skalierte die zuletzt *gemeldete* Ausdehnung (gilt für eine ältere WIDTH, Meldung kommt
erst nach Preference + Main-Queue-Flush) mit dem inkrementellen Verhältnis old→new. Mehrere Pinch-Updates vor dem Flush ließen die
Grenze dadurch trotz weiterem Einzoomen schrumpfen (Review-Rechnung 32 Steps, WIDTH 54→60→66: 1507 statt 1717); `maxScrollOffset` blieb
auf dem alten Wert und klemmte Folge-Schreiber zurück.

**Vertrag:**
- Gemeldet wird nur, was nicht von WIDTH abhängt: Viewport (Beginn, Breite) und die verschiedenen Lane-Topologien `LaneShape`
  (Stepzahl, Ratio) per `LaneViewportKey`/`LaneShapesKey`. Eine verspätete oder koaleszierte Meldung kann daher nie zu einer älteren
  WIDTH gehören; `LaneMetrics.contentExtent(at:)` rechnet die Ausdehnung für jede WIDTH exakt aus Topologie + realer Rundung
  (`distributedStepWidth`) — nie durch Skalieren einer gemeldeten, bereits gerundeten Ausdehnung.
- Die wirksame WIDTH führt der Controller selbst (`stepWidth`): `MainView` übergibt den committeten `StepWidthState.size`
  (`onChange(initial:)` → `setStepWidth`, idempotent, klemmt den Offset nach); der Pinch-Handler-Pfad setzt sie in `adjustScroll` vorab auf
  `newStepWidth.rounded()` (= `committed.rounded()`), im selben Aufrufstack wie der Commit — dazwischen kann kein View-Update laufen.
- **Eine wirksame Grenze:** `ViewportController.effectiveMaxOffset` = `max(0, contentExtent(Topologie, stepWidth) − Viewport)`.
  `scroll(by:)`, `scrollTrackpad`, `syncFromScrollbar`, `adjustScroll` (für die neue Breite: `effectiveMaxOffset(forStepWidth:)`) und das
  Nachklemmen (`applyLaneMetrics`, `setStepWidth`) nutzen dieselbe Funktion. `maxScrollOffset` spiegelt sie nur und gilt als
  Rückfall bis Viewport und WIDTH bekannt sind (Default unbegrenzt; bestehende Tests setzen es direkt).
- **Scrollbar:** Dokumentbreite = `metrics.contentExtent(at: stepWidthState.size)` (`GlobalHScrollbar` beobachtet WIDTH als Blattview).
- Topologieänderungen (Count/Ratio/Struktur) und Resize wirken weiterhin erst mit der nächsten Meldung (eine Main-Queue-Runde);
  WIDTH-Änderungen wirken sofort. Zoom-Ankerformel, Session-/Reentrancy-Guards und Main-/View-Update-Disziplin unverändert; keine
  zusätzlichen Published-Writer (`laneMetrics` ändert sich nur bei Viewport/Topologie).

## G01 — Lane-Viewport und Scrollgrenzen (v1.12.15)

Quelle: `Views/LaneGeometry.swift` (`LaneGeometry`, `LaneMetrics`, `LaneViewportKey`, `LaneShapesKey`, `LaneShape`, `LaneViewportReporter`),
`Engine/ViewportController.swift`, `Views/MainView.swift` (Scrollbar), `StepGridView`, `CCLaneBodyView`.

- **Ursache GR-01 (gemessen, f0af3bd → 548159c-Layout):** Der ZStack im Lane-`GeometryReader` wird nicht auf die GR-Größe
  gezwungen; mit den fest breiten Zellen im Content-Container meldet er die Inhaltsbreite (1884 pt bei WIDTH 54, Viewport
  551 pt). `.clipped()`/`.contentShape` hingen an diesem Container. Fix: expliziter Rahmen = GR-Größe, Clip und contentShape
  darauf. Die feste 80-pt-Zone und der Außenrand liegen außerhalb.
- **Eine Wahrheit je Größe:** Inhaltsausdehnung = Summe `distributedStepWidth` + n × `stepSpacing` + 2 × `stepGridLeadingPad`
  + `cornerHandlesWidth` (= `round(n × slot) + 28` bei unveränderten Konstanten). Viewport = gemessene Breite des Lane-GR.
  Maximum = `max(0, Inhalt − Viewport)`. Es gibt keine zweite Formel in MainView/Theme.
- **Meldeweg:** Lanes → Preferences (`LaneViewportKey` erste gültige; in v1.12.15 `LaneExtentKey` mit gemeldeter Ausdehnung, seit v1.12.16 `LaneShapesKey` mit Topologien — siehe G01-R1-Vertrag oben) → `MainView.onPreferenceChange` →
  `ViewportController.reportLaneViewport/-Shapes` (nur Zwischenspeicher + ein `DispatchQueue.main.async`) →
  `applyLaneMetrics`: `laneMetrics` (Published, ändert sich nur bei Geometrieänderung, nie bei Scroll/Playback),
  `maxScrollOffset`, Nachklemmen von `hScrollOffset`. Ungemessener Viewport (Breite 0) ändert nichts; NaN/Infinity/negativ → 0.
  Überholte Messungen werden überschrieben, nicht nachgeliefert.
- **Schreibpfade des Offsets (unverändert Writer = `ViewportController`):** `scroll(by:)`, `scrollTrackpad`, `syncFromScrollbar`,
  `adjustScroll` (Zoom; Grenze für die NEUE Breite exakt aus Topologie + committeter WIDTH, siehe „G01-R1 — Zoom-/Metrik-Vertrag“ oben; kein skalierter Slotanteil mehr), `applyLaneMetrics` (Nachklemmen).
  Session-/Reentrancy-Guards (`sessionActive`, `isSyncingScrollbar`) unverändert.
- **Scrollbar:** NSScrollView-Frame = Lane-Viewport (minX/Breite gemessen im Raum `LaneGeometry.space`), Dokumentbreite =
  `max(Inhalt, Viewport)` → natives Maximum == gemeinsames Maximum. `GlobalHScrollbar` beobachtet `ScrollState` als Blattview
  (MainView abonniert `scrollState` weiterhin bewusst nicht); `updateNSView` scrollt unter `isSyncingScrollbar` (keine Rückkopplung).
- **Messbar ohne GUI:** DEBUG-Probe (`LaneGeometryProbe`, `LaneGeometryProbeView`) hält je Lane-ID die Breiten von Content-HStack,
  Clip-Container und Viewport für Tests; kein Produktionsdiagnosefeld.
- **Grenze der Evidenz:** SwiftUI-Hit-Testing (Klick in Zone/Rand) ließ sich offscreen nicht per NSEvent auslösen
  (Kontrollklick auf einen sichtbaren Step blieb wirkungslos) — Treffer außerhalb des Viewports sind ein Live-Gate; belegt sind
  Clip-/Layoutgrenzen und Messwerte.

## GUI-02 — Step-Beleuchtungsprofil (v1.12.17)

`PlasticKeyBackground` hat das Darstellungs-Profil `Profile` (`.standard` Default, `.step`). Alle Aufrufer außer `StepButtonView`
verwenden unverändert `.standard`: Körperverlauf `keyTop→keyBottom`, Tönungsabfall 0.35, Kontur diagonal von links oben
(weiß 0.40 → schwarz 0.55). `.step` (nur `StepButtonView`): Körper `(0.222,0.222,0.241)→(0.192,0.192,0.209)` (≈ ±7 % um den
Mittelwert statt ≈ ±27 %), Tönungsabfall 0.80, Kontur mit leichter Neigung (x 0.35→0.65) weiß 0.17 → 0.03 (bei 45 %) → schwarz 0.24.
Zweck: kein auffälliger seitlicher Helligkeitsabfall über breite Steps (WIDTH 120), Taste bleibt über obere Kante/Unterkante lesbar.
Weiterhin statisch (kein Zufall/Textur pro Update, keine Animation); Auswahl/Learn-Überlagerung, LED und Playhead unverändert.
Das Profil wird nicht über Beobachtungsflächen geändert: `StepButtonView` bleibt `.equatable()`, `profile` ist eine Konstante des Aufrufs.
Evidenz getrennt von zeitkritischen Tests: `GUI02StepMaterialEvidenceTests` (nur mit `TEST_RUNNER_GUI02_PREFIX`).

## GUI-01-R1 — Transport-Layout-Invarianten (v1.12.14)

- **Plattenhöhe:** BPM-, SWING- und WIDTH-Platte setzen ihren Inhalt auf `TransportView.plateHeight` (84 pt); die Platten
  teilen damit Ober- und Unterkante. Die Transporthöhe bleibt 100 pt. Knopfgrößen dürfen verschieden sein.
- **`KnobView.showsValue`:** rein visuell, Standard `true`. Bei `false` entfällt nur die Zahl; der Knopf wird als ein
  Accessibility-Element mit Label und aktuellem Wert exponiert. Drag, Doppelklick-Reset, Bereiche und Bindings unverändert.
  Nur BPM und SWING im Transport schalten ab; `GateKnobView` nutzt den Parameter nicht.
- **Breitenbudget bei 920 pt:** Der Produktname hat feste Größe und `layoutPriority(3)` und wird nie gekürzt; Untertitel
  (`lineLimit(1)`, Kürzung am Ende) und Dateiname weichen zuerst. Kleine Beschriftungen und Taster (PATTERN/CLOCK/LEARN/WIDTH,
  INT/EXT, ON/OFF, TAP, ▲▼) sind `fixedSize`; sonst staucht der HStack sie bis zum Umbruch. Neue Elemente im Transport müssen
  gegen die 920-pt-Szene der Render-Tests geprüft werden. Die Mindestfensterbreite wurde nicht erhöht.
- **Grenze der Evidenz:** Offscreen-Bilder; Live-Drag, Keyboard und VoiceOver sind nicht geprüft.

## S01 / S01-R1 — Snapshot-Lesepfad auf jedem Ausgang (v1.12.11 / v1.12.12)

**Befund B1 (Round `FOF-CX-2026-10-20-001`):** Nach `hazardTries > 8` verließ `break`
die Revalidierung, `raw` zeigte auf den neu gelesenen, nicht gemeldeten Pointer und
wurde dereferenziert.

**Invariante:** Eine `PlaybackBundleBox` wird nur dereferenziert, wenn ihr Raw-Pointer
im Hazard gemeldet UND danach gegen `atomicBundleRaw` validiert wurde. Es gibt keinen
Fall-through. Annahme: genau ein Reader (Durchsetzung: S02, B2).

**Protokoll** (Reader R1–R5 / Writer W1–W3, Wortlaut am `atomicBundleRaw` in
`SequencerEngine.swift`): R2 Hazard-Store und R3 Validate-Load sowie W1 Publish-Store und
W2 Hazard-Load sind `seq_cst`. Begründung: „Store A, Load B" gegen „Store B, Load A"
(Store-Buffering) erlaubt unter Release/Acquire, dass beide Loads alte Werte sehen. In
der seq_cst-Totalordnung gilt entweder R2 < W1 (W2 sieht den Hazard → Aufschub) oder
W1 < R2 (R3 sieht den neuen Pointer → Validierung scheitert). Inhalts-Sichtbarkeit: R3
(acquire-Anteil) liest den Wert aus W1 (release-Anteil). R5 (release) ordnet die Reads
vor das Hazard-Clear. ARM64: stlr/ldar, kein zusätzliches dmb (Disassembly des Release-
Builds geprüft).

**ABA:** Dereferenziert wird das beim Validieren aktuell publizierte Objekt, nie der bei
R1 gelesene Wert; gleiche Adresse einer neuen Box ist daher harmlos. Writer-seitig nur
konservativer Mehr-Aufschub. Aufgeschobene Box bleibt über `bundleDeferred` am Leben.

**Deferred-Retention:** höchstens eine Box (ein Reader, ein Hazard); freigegeben beim
nächsten Publish nach Hazard-Clear, auf dem Publisher-Thread (Main), nie im Reader.

**Beschränkte RT-Arbeit:** 1 Load + ≤ 9 × (Store + Load) + 1 Clear = ≤ 20 Atomics. Kein
Lock, kein Alloc, kein ARC im Erwerb. Release-Nachweis (swift-atomics 1.3.0, b601256, arm64,
`acquireSnapshot` als `@inline(never)`-Symbol): keine direkten `bl`-Aufrufe; 20 indirekte `blr`
(= die 1 + 9×2 + 1 Atomics, je über `ManagedAtomic._ptr`-Getter aus der vtable, da `ManagedAtomic`
nicht `final` ist); der Getter ist `add x0, x20, #0x10; ret`. Atomics selbst: ldapr/ldar/stlr.
Grenze: die Zuordnung vtable-Slot → `_ptr`-Getter ist aus Quelle und Disassembly abgeleitet,
nicht per Debugger zur Laufzeit bestätigt; keine pauschale Wait-Freiheits-Aussage (Paket garantiert
Lock-Freiheit). Der Disassembly-Beleg gilt für diesen Build, nicht für andere Toolchains.

**Gesamttick-Abbruch:** `advanceSteps` → `Bool`. Erwerb ist der erste Schritt nach
`activeTick`; bei `.exhausted`/`.noBundle` folgt `return false` vor Mailbox-Drain,
Pulse-/Step-/PRNG-Fortschritt und Display-Events. `clockTick` sendet dann weder 0xF8
noch 0xFA (`midiStartPending` bleibt). Steps und Clock verlieren denselben Puls.
`.exhausted` wird als atomarer Zähler (nur Reader schreibt) gezählt, der Display-Drain
spiegelt ihn (erster Fehler sofort, danach höchstens 1×/s, je Sitzung zurückgesetzt) in
`clockDiagnostics.snapshotAcquireFailures`; `StatusBar` zeigt bei > 0 orange „TIMING: n dropped“ /
„TAKT: n ausgelassen“ (Accessibility-Label vorhanden, VoiceOver nicht live geprüft).

**Konsequenz Drain-Reihenfolge:** Drain nach Erwerb statt davor. Der Ein-Tick-Versatz
Snapshot/Runtime (B3) bleibt, seine Richtung kehrt sich um (Runtimes können einen Tick
neuer sein als der erworbene Snapshot). Lösung: S03.

**Tests** (`S01SnapshotAcquireTests`): Grenze 0/1/8 Wechsel → Erfolg, 9/12 → Abbruch;
Wechsel vor Announce / vor Revalidate / direkt nach Revalidate + 30er-Burst (Weak-Sonde,
Deinit-Thread); Nil vor Playback; Erschöpfung ohne Runtime-Mutation und ohne Clock-Send;
Normalfall 24 Pulse; Publish-Storm. DEBUG-Hook `_s01AcquireHook` nur in DEBUG.
S01-R1-Tests: `S01ErrorDeliveryTests` (echter Clock-Reader, DEBUG-Injektion
`_s01ForceExhaustion` im Protokoll, Zustellung bis gerenderter StatusBar, Koaleszierung ≤ 5
Änderungsmeldungen im 2,5-s-Fenster); `liveSwingRepublishDuringPlayback` @MainActor mit Beobachtung des
publizierten Bundles. Mutationsnachweise: alter Fall-through → Erschöpfungs-/Grenztests rot; Writer ignoriert
Hazard → ASan `load8` in `advanceSteps` (Burst-Test), ohne ASan EXC_BAD_ACCESS.

## RT-4c — sendRTSafe Atomic-Snapshot (v1.12.10)

**Ausgangslage:** ROADMAP 1.4 (RT-4, Codex #5) nannte `sendRTSafe` —
atomarer Endpoint-Snapshot statt Trylock-Drop als offenen Punkt. Recherche
bestätigte den exakten Mechanismus in `Engine/MIDIManager.swift`:
`sendRTSafe()` (Zeilen 139-168) las den aktuell gewählten Output-Endpoint
über `os_unfair_lock_trylock(&_rtOutputLock)`. Scheiterte der Trylock (Main-
Thread schreibt exakt gleichzeitig in `selectedOutput`s `didSet`, welches
denselben Lock hält), blieb `out == 0` und `MIDISend` wurde für dieses eine
Event übersprungen — Code-Kommentar: „Acceptable". Das Kontentions-Fenster
ist ein Mikrosekunden-Fenster (Main schreibt `selectedOutput` nur bei
Geräteauswahl/Disconnect), aber real: ein in diesem Fenster verlorener
Tick verliert eine Note/CC/Clock-Puls, still, ohne Diagnose.

Der Lock schützte nur den `MIDIEndpointRef`-Wert (`_rtOutput`, ein
UInt32-Objekt-Handle) gegen einen zerrissenen Cross-Thread-Read — nicht
`outPort`/`virtSrc`, die als effektiv unveränderlich nach `setup()`
behandelt werden (unverändert, kein Teil dieses Befunds).

**Entscheidung:** Ein einzelnes 32-Bit-Wort kann per Definition nicht
zerreißen, wenn es atomar gelesen/geschrieben wird — ein Lock ist für
diesen Zweck unnötig und war die einzige Quelle des Drop-Pfades. Ein
Retry-Loop im Trylock wurde verworfen (hätte im Tick-Pfad potenziell
blockierendes Spinning bedeutet, da die Main-Thread-Haltezeit des Locks
nicht nach oben beschränkt ist). Stattdessen: `ManagedAtomic<MIDIEndpointRef>`
statt Lock — dasselbe Muster, das RT-1 bereits für `isPlaying`/`clockMode`/
`queuedPatternIndex` etabliert hat.

**Geändert:**
- `Engine/MIDIManager.swift`: `import Atomics` statt `import os`;
  `_rtOutput: MIDIEndpointRef` + `_rtOutputLock: os_unfair_lock_s` →
  `rtOutputAtomic = ManagedAtomic<MIDIEndpointRef>(0)`. `selectedOutput`s
  `didSet`: Lock/Unlock-Block → `rtOutputAtomic.store(selectedOutput,
  ordering: .releasing)`. `sendRTSafe()`: Trylock-Block → `let out =
  rtOutputAtomic.load(ordering: .acquiring)` (kein `var`, kein
  Fallback-Zweig mehr — Load liefert immer einen gültigen Wert). DEBUG-Hook
  `_rt4cReadOutputAtomic()`.
- Kein Diagnose-Zähler ergänzt (anders als `clampCountClock`): die
  Atomic-Lösung eliminiert den Drop-Pfad kategorisch — `out == 0` bedeutet
  danach ausschließlich „kein Output-Gerät gewählt", nie mehr „Lock war
  kurz contended".

**Tests:** `MIDIManagerRTSafeTests.swift` (neu, 3, laufen ohne echtes
CoreMIDI-Setup — `MIDIManager()` hat vor `setup()` keine Seiteneffekte):
`atomicMirrorReflectsSelectedOutputSynchronously` (Zustands-Test:
`selectedOutput`-Writes spiegeln sich sofort in `_rt4cReadOutputAtomic()`),
`zeroIsPreservedWhenNoOutputSelected` (Unterscheidung „kein Gerät" bleibt
erhalten), `atomicReadNeverFalsePositiveZeroUnderContention` — der
eigentliche Regressionstest: `selectedOutput` ist während der gesamten
Stress-Phase nie 0 (nur 42/99 im Wechsel, 5000 Iterationen auf einem
Main-simulierten Thread), ein paralleler Hintergrund-Thread liest
`_rt4cReadOutputAtomic()` in einer engen Schleife — kein einziger
gelesener Wert darf 0 sein. Beweist: der atomare Read liefert nie eine
künstliche „kein Output"-Contention-0, anders als der frühere
Trylock-Drop, der genau das (mit geringer Wahrscheinlichkeit) tun konnte.

**RT-Sicherheit:** `rtOutputAtomic` ist ein `ManagedAtomic` (wait-free
Store/Load, keine Blockierung, kein Alloc) — dasselbe verifizierte Muster
wie `isPlayingRT`/`clockIsInternal`/`queuedPatternAtomic`/`midiStartPending`
in `SequencerEngine.swift`. `outPort`/`virtSrc`/`virtDst` unverändert.

**Verifikation:** build-for-testing SUCCEEDED · `MIDIManagerRTSafeTests`
(3) grün · TSan über MIDIManagerRTSafeTests/RT-4b/RT-4a/RT-3b/RT-3a/RT-3/
RT-2/RT-1a sauber · voller Unit-Lauf: 395 passed, unverändert nur die 5
bekannten roten Tests · `git diff --check` sauber.

**Rest von RT-4 (offen, eigene Freigabe nötig):** `EngineEventBuffer` —
garantierte Zustellung von `patternSwitch`; RT-Nachweis für
DispatchSource-Wakeup dokumentieren.

---

## RT-4b — RT-sicherer PRNG (v1.12.9)

**Ausgangslage:** ROADMAP 1.4 (RT-4, Codex #4) nannte einen eigenen PRNG
statt `Int/Double.random` als offenen Punkt. Recherche (Explore-Agent)
bestätigte zwei Aufrufstellen direkt im RT-Tick-Pfad: `advanceRuntime()`
(Zeile 1454, `case .random: runtime.currentStep = Int.random(in: 0..<n)`,
Random-Step-Direction) und `advanceSteps()` (Zeile 1673,
`guard Double.random(in: 0...1) <= step.probability`, Per-Step-Trigger-
Probability). Beide liegen unconditional auf der Kette
`MIDIManager.onClockPulse`/`AudioClockSource` → `clockTick(at:)` →
`tick(scheduledAt:)` → `advanceSteps(tickTime:)` → `advanceRuntime(_:snap:)`.
Sechs weitere Random-Aufrufe im Projekt (Main-Only-Buttons „Randomize CC
Lane"/„Randomize Track") sind nachweislich nicht RT-pfad-erreichbar und
bleiben unangetastet.

**Entscheidung:** Swifts `Int/Double.random(in:)` nutzt implizit
`SystemRandomNumberGenerator`, auf Darwin über `arc4random_buf` — ein CSPRNG
mit interner Zustandssicherung/gelegentlichem Reseeding, ohne dokumentierte
Alloc-/Lock-Freiheits-Garantie. Statt eines CSPRNG-Wrappers oder eines
eigenen Lock-freien Entropie-Pools (beide unnötiger Mehraufwand ohne
kryptografische Anforderung — die Nutzstellen sind rein musikalisch, nicht
sicherheitsrelevant): eigener alloc-freier PRNG, xorshift64* (Standard-
Algorithmus, 64-Bit-State als reiner Wert, kein Heap, keine Syscalls), neue
Datei `Engine/RTRandom.swift`.

**Geändert:**
- `Engine/RTRandom.swift` (neu): `struct RTRandom` mit `next()` (xorshift64*),
  `nextUnitDouble()` (gleichverteilt [0,1), obere 53 Bit des 64-Bit-Worts),
  `nextInt(bound:)` (gleichverteilt [0,bound) per Modulo — Bias bei den hier
  vorkommenden kleinen bounds, typ. Step-Counts ≤ 64, vernachlässigbar).
  Seed 0 wird im Initializer auf einen Nicht-Null-Startwert abgebildet
  (xorshift-Fixpunkt sonst).
- `SequencerEngine.swift`: neues Feld `rtRandom = RTRandom(seed:
  UInt64.random(in: .min ... .max))` — Seed einmalig bei Konstruktion auf dem
  Main-Thread gezogen (nicht RT, analog zur einmaligen Kapazitätsreservierung
  von `trackRuntimes`). Invariante wie `trackRuntimes` (RT-2): ausschließlich
  vom Audio-/MIDI-Read-Thread innerhalb des `activeTick`-Fensters
  (`advanceSteps()`, RT-3a) mutiert — kein Atomic nötig, kein neuer
  Cross-Thread-Zugriff. Zeile 1454/1673 nutzen jetzt `rtRandom.nextInt(bound:)`
  bzw. `rtRandom.nextUnitDouble()`. DEBUG-Hook
  `_rt4bSetRandomSeedForTest(_:)` für deterministische Tests.

**Tests:**
- `RTRandomTests.swift` (neu, 6, isolierte Struct-Tests ohne Engine):
  `nextIntStaysInBound`/`nextIntBoundOneAlwaysZero` (Bound-Einhaltung über
  1000 Draws je bound ∈ {1,2,7,64}), `nextUnitDoubleStaysInUnitRange`,
  `sameSeedProducesSameSequence`/`differentSeedsProduceDifferentSequences`
  (Determinismus), `zeroSeedDoesNotStall` (Seed-0-Sonderfall).
- `struct RT4bSeededRandomTests` (`WorkflowEngineTests.swift`, 2):
  `sameSeedGivesIdenticalRandomDirectionSequence` — zwei Engines, Track auf
  `.random`-Direction, gleicher Seed über `_rt4bSetRandomSeedForTest`, 48
  Ticks — die `_rt1CurrentStep`-Folgen müssen identisch sein (beweist:
  beide Aufrufstellen nutzen konsistent dieselbe seedbare Quelle).
  `probabilityGateStillRespectsBounds` — Probability 0.0 und 1.0 über 50
  Ticks: kein Crash/Trap, gültiger Step-Cursor (direkte MIDI-Emission ist in
  Unit-Tests ohne MIDIManager-Mock nicht beobachtbar — ein falsch
  verdrahtetes `<=` oder ein `nextUnitDouble()` außerhalb [0,1) würde hier
  durch einen Trap auffallen).

**RT-Sicherheit:** `rtRandom` ist ein reiner Wert-Typ (kein Heap-Zugriff bei
Mutation), Zugriff ausschließlich innerhalb der bereits durch RT-3a
bewiesenen `activeTick`-Exklusivität — keine neue Synchronisationsprimitive
nötig, kein Lock, kein Alloc im Tick-Pfad.

**Verifikation:** build-for-testing SUCCEEDED. TSan über
RT-4b/RT-4a/RT-3b/RT-3a/RT-3/RT-2/RT-1a sauber. Voller Unit-Lauf: 392
passed, unverändert nur die 5 bekannten roten Tests. Ein transienter
Malloc-Corruption-Crash im ersten Vollauf (unmittelbar nach dem TSan-Pass,
kaskadierte auf ~390 unbeteiligte Tests, z.B. `CursorStateReducerTests`)
reproduzierte sich im sofortigen Wiederholungslauf nicht (392 passed, nur
die 5 bekannten roten Tests) — deckt sich mit dem bestehenden
Test-Artefakt-Befund (PROJECT_LOG: spurioses Verhalten „isoliert direkt nach
vorangegangener Host-Last wie einem TSan-Lauf"), kein Codebug. `git diff
--check` sauber.

**Rest von RT-4 (offen, eigene Freigabe nötig):** `EngineEventBuffer` —
garantierte Zustellung von `patternSwitch`; RT-Nachweis für
DispatchSource-Wakeup dokumentieren. (`sendRTSafe` erledigt, siehe RT-4c oben.)

---

## RT-4a — Catch-up-/Resync-Strategie (v1.12.8)

**Ausgangslage:** ROADMAP 1.4 (RT-4, Codex #4–#7) nannte „Catch-up-/Resync-
Strategie intern vs. ausgehende 0xF8 entscheiden und testen" als offenen,
Stephan-Entscheid bedürftigen Punkt. Recherche zeigte: die Strategie war
bereits implementiert (Arch-Slice-15, Arch-Slice-16b), nur nie als formale
Entscheidung festgeschrieben oder durch einen dedizierten Test abgesichert.
Vor der Umsetzung mit Stephan geklärt (AskUserQuestion) — bestehende Strategie
bestätigt, statt sie zu ändern.

**Entscheidung:** Kommt der Audio-Callback zu spät (`AudioClockSource` feuert
mehrere Catch-up-Ticks mit Timestamps in der Vergangenheit in einem
Callback), gilt:
- **Intern (Step-/Note-Fortschritt):** driftet nie. `clockTick()` ruft
  `advanceSteps(tickTime:)` mit dem unveränderten Original-Timestamp auf,
  unabhängig davon, ob dieser Timestamp später für den 0xF8-Pfad geclampt
  wird — jeder Tick zählt.
- **Ausgehende 0xF8:** geclampte Pulse werden still verworfen
  (`clampCountClock &+= 1`, kein `midi.sendClock`), nicht als Burst
  nachgeholt. Begründung (Arch-Slice-15): ein Burst mehrerer 0xF8 gleichzeitig
  lässt den Arp-/LFO-/Delay-Takt externer Geräte hörbar „einhaken"; ein
  kurzer ~100-ms-Aussetzer ist unauffälliger, das Empfängergerät resynct sich
  über die folgenden Pulse selbst nach.

**Geändert:** nur Test + DEBUG-Hook, kein Produktionscode-Verhalten.
`SequencerEngine.swift`: `_rt4ClampCountClock` (Test-Fenster auf den
bestehenden `clampCountClock`-Zähler).

**Tests:** `RT4ResyncStrategyTests` (2, deterministisch über `clockTick(at:)`,
kein `AudioClockSource` nötig — identisches Muster wie `RT1aModeSwitchTests`):
`catchUpBurstNeverDriftsInternalSteps` vergleicht den resultierenden
Step-Index nach 24 Ticks mit rein zukünftigen vs. rein vergangenen (geclampten)
Timestamps — muss identisch sein. `catchUpBurstDropsClampedOutgoingClockPulses`
prüft, dass `_rt4ClampCountClock` exakt um die Anzahl geclampter Ticks steigt
und bei nicht geclampten Ticks unverändert bleibt.

**Testfund (Testcode, kein Produktionsbug):** Die feste `futureTick`-Konstante
(`1_000_000_000_000`) aus `RT1aModeSwitchTests`/`RT3bDeferredCleanupTests` ist
auf Apple Silicon (`mach_absolute_time()` ≈ Nanosekunden seit Boot) nach
ausreichender Systemlaufzeit tatsächlich in der Vergangenheit. Für die
bestehenden Tests irrelevant (die prüfen nur, dass `advanceSteps()`
unabhängig vom Clamp-Status läuft), hätte aber
`catchUpBurstDropsClampedOutgoingClockPulses` verfälscht (erste Version schlug
mit `_rt4ClampCountClock == 48` statt erwarteten `24` fehl — alle „Future"-
Ticks wurden ebenfalls geclampt). `RT4ResyncStrategyTests.futureTick` ist
deshalb eine computed property, die bei jedem Zugriff `mach_absolute_time() +
3_600_000_000_000` neu berechnet.

**RT-Sicherheit:** keine Änderung an `clockTick()`/`advanceSteps()`/
`AudioClockSource` — reine Testabsicherung einer bereits produktiven Strategie.

**Verifikation:** TSan über RT-4a/RT-3b/RT-3a/RT-3/RT-2/RT-1a sauber. Voller
Unit-Lauf: 381 passed, unverändert die 5 bekannten roten Tests plus 3
dokumentierte spuriöse `measure`-Baseline-Artefakte unter Parallel-Last (kein
Codebug).

**Rest von RT-4 (offen, eigene Freigabe nötig):** `EngineEventBuffer` —
garantierte Zustellung von `patternSwitch`; RT-Nachweis für
DispatchSource-Wakeup dokumentieren. (`sendRTSafe` erledigt, siehe RT-4c oben.) (PRNG erledigt, siehe RT-4b oben.)

---

## RT-3b — Fail-Safe Deferred Cleanup (v1.12.7)

**Ausgangsbefund (Codex H3, Round `FOF-CX-2026-07-14-006`):** RT-3a (v1.12.6)
bewies Quieszenz per `activeTick`, aber der 2-s-Backstop im Sync-Spin führte
den Teardown trotzdem durch, sobald er erreicht wurde — unabhängig davon, ob
`activeTick` zu diesem Zeitpunkt noch `true` war. Ein Tick, der (Scheduler-
Preemption, Debugger-Pause, Host-Last) länger als 2 s braucht, ließ `stop()`
genau die Strukturen freigeben, die geschützt werden sollten — H2 in anderer
Form.

**Invariante:**

> `activeTick == true` ⇒ Main gibt Snapshot-Box, `trackRuntimes` oder
> Runtime-Mailbox **nie** frei — auch nicht auf dem Timeout-/Backstop-Pfad.

**Protokoll:**
- `awaitActiveTickQuiescence(timeoutNs:)`: bounded Sync-Spin (Default 150 ms —
  deutlich kürzer als der frühere 2-s-Wert, weil die genaue Dauer jetzt
  unkritisch für die Sicherheit ist; nur noch die Fast-Path-Grenze).
  `sched_yield()` pro Iteration, damit ein ggf. niedriger priorisierter
  MIDI-Thread nicht unnötig ausgebremst wird.
- `teardownRTState()`: der eigentliche Teardown. Aufrufer-Kontrakt: `activeTick`
  muss bereits nachweislich `false` sein (sync oder async bewiesen). DEBUG-
  Asserts prüfen das plus `hazardBundleRaw == 0`.
- `scheduleDeferredRTStateCleanup()`: Fail-Safe-Pfad. Wird der Sync-Spin-
  Backstop erreicht, setzt `stop()` `stopCleanupPending = true` und kehrt
  zurück (kein UI-Hänger) — **ohne** etwas freizugeben. Ein rekursiver
  `DispatchQueue.main.asyncAfter`-Retry (~20-ms-Takt) prüft `activeTick`
  erneut und ruft `teardownRTState()` erst auf, sobald er wirklich `false`
  ist.
- `play()`/`startFromExternal()`: prüfen `stopCleanupPending` an ihrem
  Anfang. Ist ein Cleanup noch ausstehend, versuchen sie denselben kurzen
  Sync-Spin; gelingt er, schließen sie den Cleanup selbst ab und starten
  normal; gelingt er nicht, wird der Start abgelehnt (kein Crash, kein
  korrumpierter State) — der laufende Async-Retry räumt später auf.

**Warum das Main-only (kein neues Atomic) sein darf:** `stop()`, `play()`,
`startFromExternal()` und der Async-Retry laufen in Produktion ausnahmslos
auf Main (UI-Aufrufe; externes MIDI Start/Stop/Continue wird von
`MIDIManager` per `DispatchQueue.main.async` auf Main dispatcht — verifiziert
für 0xFA/0xFB/0xFC). GCD serialisiert Mains Queue, also ist `stopCleanupPending`
als plain `Bool` sicher — anders als `hazardBundleRaw`/`activeTick`, die
gegen einen echten zweiten Thread (RT-/MIDI-Reader) geschützt werden müssen.

**RT-Sicherheit:** keine Änderung an `advanceSteps()` selbst — der
`activeTick`-Store/Defer aus RT-3a bleibt unangetastet. Der komplette RT-3b-
Fix liegt in Main-seitigem Kontrollfluss (`stop`/`play`/`startFromExternal`),
kein Lock/Alloc/Retain im Tick-Pfad.

**Tests:** `RT3bDeferredCleanupTests` (2, deterministisch über den RT-3a-
Pause-Hook: ein Tick wird länger als der Sync-Spin geparkt, `stop()` muss
über den Fail-Safe-Pfad zurückkehren, ohne den RT-State freizugeben; `play()`
lehnt einen Start während ausstehendem Cleanup ab). `RT3aStopQuiescenceTests.
stopBlocksUntilInFlightExternalTickExits` umgebaut: prüft den Zustand direkt
(state-basiert), nicht mehr `stop()`s Rückkehr-Timing — robust gegenüber der
genauen Backstop-Dauer. TSan über RT-3b/RT-3a/RT-3/RT-2/RT-1a/Pattern
mehrfach sauber. Timeout-Konstanten in den Tests bewusst großzügig (10 s
Wait-Timeout, 5 s Cleanup-Poll) — unter vollem Suite-Lauf (viele parallele
Testbundles) verzögert Scheduler-/Main-Queue-Kontention das Timing, ohne die
eigentliche Invariante zu verletzen (dieselbe Toleranz-Philosophie wie
`liveSwingRepublishDuringPlayback`).

**Nebenbefund während der Verifikation:** zwei vorbestehende, von RT-3b
unabhängige TSan-Funde in `RT1aModeSwitchTests` behoben
(`liveSwingRepublishDuringPlayback`, `rapidModeToggleUnderPlayback`) — beide
riefen `engine.stop()` direkt aus einem Nicht-Main-Testkontext auf (kein
`@MainActor`), was mit Main-seitiger Publish-Aktivität (Swing-Republish-
Koaleszierung bzw. `clockMode`-Sink) auf `bundleCurrent`/`bundleDeferred`
kollidieren kann. `activeTick` deckt nur den RT-/MIDI-Reader ab, nie einen
zweiten Main-Schreiber — das war schon vor RT-3b so. Beide Tests dispatchen
`stop()` jetzt korrekt auf Main.

---

## RT-3a — Stop-/External-Clock-Quieszenz (v1.12.6)

**Ausgangsbefund (Codex H2, Round `FOF-CX-2026-07-14-005`):** RT-3 (v1.12.5)
sicherte die Box-Lebensdauer nur gegen `publishSnapshot()`. `stop()` riss
Hazard-Pointer, `bundleCurrent`/`bundleDeferred` und `trackRuntimes`
bedingungslos ab. Das Argument „`audioClock.stop()` hat synchron geblockt" gilt
nur für den **internen** Clock-Thread. Ein externer MIDI-Tick
(`tick(scheduledAt:)`, direkt aus `midi.onClockPulse` auf dem CoreMIDI-Read-
Thread — bewusst **nicht** über `DispatchQueue.main.async`, „clock timing is
latency-sensitive") kann den `isPlayingRT`-Guard schon passiert haben und noch
in `advanceSteps()` laufen, während `stop()` (immer auf Main — auch bei
externem MIDI-Stop 0xFC, das via `DispatchQueue.main.async` dispatcht wird)
gleichzeitig den Hazard fremd löscht und die Box/`trackRuntimes` freigibt →
Use-after-free bzw. Data-Race auf dem externen Pfad.

**Invariante (Quieszenz-Beweis statt Zeitannahme):**

> `stop()` fasst Snapshot-Box, `trackRuntimes` oder die Runtime-Mailbox erst
> an, nachdem es bewiesen hat, dass kein Tick — intern oder extern — mehr in
> `advanceSteps()` läuft.

**Protokoll:**
- `advanceSteps()`: `activeTick.store(true, .releasing)` als **allererste**
  Zeile, `defer { activeTick.store(false, .releasing) }` unmittelbar danach —
  umschließt die gesamte Funktion (Mailbox-Drain + Hazard-Fenster). Da Swift-
  Defers strikt LIFO feuern, läuft dieser `defer` garantiert **nach** dem
  bestehenden Hazard-Clear-`defer` (RT-3): `activeTick == false` ⇒
  `hazardBundleRaw` ist vom Reader selbst bereits auf 0 gesetzt.
- `stop()`: bounded Spin (`while activeTick.load(.acquiring) { sched_yield(); … }`,
  Backstop 2 s) **vor** jedem Zugriff auf `atomicBundleRaw`/`bundleCurrent`/
  `bundleDeferred`/`trackRuntimes`/`runtimeCommands`. `stop()` schreibt
  `hazardBundleRaw` nicht mehr selbst (nur der Reader löscht seinen eigenen
  Hazard) — ein DEBUG-`assert` prüft, dass er nach bewiesener Quieszenz bereits
  0 ist.

**Warum der Backstop 2 s statt ms-Bereich:** Ticks sind laut RT-Invariante
nicht-blockierend und < 1 ms lang — der Backstop sollte praktisch nie
erreicht werden. Er ist bewusst großzügig bemessen, damit ein unter TSan-
Instrumentierung real verlangsamter Tick (10–20× Overhead) ihn nicht spurios
auslöst; wird er dennoch erreicht, fährt `stop()` fort statt die UI
unbegrenzt zu blockieren (Defensiv-Backstop, kein normaler Codepfad).

**RT-Sicherheit:** 2 zusätzliche atomare Bool-Stores pro Tick (Announce +
Defer-Clear). Kein Lock, kein Alloc, kein Retain — gleiche Kategorie wie der
bestehende RT-3-Hazard-Mechanismus.

**Tests:** `RT3aStopQuiescenceTests` (2). Deterministisch über einen
DEBUG-Pause-Hook (`_rt3aPausePoint`), der einen echten Hintergrund-Thread
mitten in `advanceSteps()` parkt (nach Mailbox-Drain + Hazard-Announce, vor
MIDI-Emission), während `stop()` nebenläufig versucht abzuräumen —
`stopBlocksUntilInFlightExternalTickExits` beweist, dass `stop()` erst nach
Tick-Ende zurückkehrt und Snapshot-Box/`trackRuntimes` währenddessen intakt
bleiben; `stopProceedsImmediatelyWhenNoTickInFlight` ist der
Regressionsschutz für den Normalpfad. TSan über RT-3a/RT-3/RT-2/RT-1a/Pattern/
Transport inkl. des echten externen Stop-Races: sauber.

---

## RT-3 — Snapshot-Lebensdauer / Hazard-Pointer (v1.12.5)

**Invariante (Single-Reader-Hazard-Pointer):** Der Audio-Thread liest den
Playback-Zustand lock-frei über einen rohen Pointer (`atomicBundleRaw`) auf eine
`PlaybackBundleBox` und hält ihn über den **gesamten Tick** (advanceSteps liest
`bundle.snapshot`/`bpm`/`swing` durch die ganze Track-Schleife). Damit keine Box
unter dem Tick freigegeben wird, gilt:

> Der Main-Thread (`publishSnapshot`) dealloziert eine Box nie, solange der
> einzige Audio-Leser sie im Hazard-Pointer (`hazardBundleRaw`) gemeldet hat.

**Protokoll:**
- **Audio-Thread** (Anfang `advanceSteps`): `raw = atomicBundleRaw.load(.acquiring)`;
  `hazardBundleRaw.store(raw, .releasing)`; **Re-Validate**: erneut
  `atomicBundleRaw` laden — ist er noch `raw`, ist die Box geschützt und lebt
  (publishSnapshot hat sie noch nicht abgelöst); wechselte er, erneut melden
  (bounded Schleife, Backstop 8). Am Tick-Ende `hazardBundleRaw.store(0)` per
  `defer` (deckt alle Rückkehrpfade).
- **Main-Thread** (`publishSnapshot`): neue Box in `bundleCurrent`, Pointer
  publizieren, dann die abgelöste Box nur freigeben, wenn
  `hazardBundleRaw != Box`; sonst in `bundleDeferred` aufschieben (max. eine, da
  Single-Reader).

**Warum das eine harte Garantie ist:** Das frühere Triple-Slot-Fenster
(`bundleSlot0/1/2`) war eine **Zeitannahme** (Publish ≤60×/s, Tick < 1 ms →
älteste Box ≥33 ms alt bei Freigabe). Ein mitten im Tick für >33 ms
preemptierter Audio-Thread + ≥3 rapide Publishes brach sie (Use-after-free,
Codex #2). Der Hazard-Pointer ist preemptions-unabhängig: die Freigabe hängt am
gemeldeten Zustand, nicht an der Uhr.

**RT-Sicherheit:** Audio-Kosten pro Tick = 2 release-stores + 1 acquire-load
(Re-Validate, 0–1 Extra-Runden). Kein Lock, kein Alloc, kein Retain.
Standard-Hazard-Pointer-Muster (release/acquire auf beiden Atomics); ABA
ausgeschlossen, weil `bundleCurrent` die aktuelle Box hält und Publish
nutzer-/frame-getaktet ist.

**Bewusste Entscheidung:** Codex #2 nannte „Publish koaleszieren **und/oder**
Slot-Freigabe formal absichern". Gewählt wurde die formale Absicherung (harte
Garantie); Publish-Aufrufstellen/-Timing bleiben unverändert, weil der
Hazard-Pointer Bursts sicher macht.

**Tests:** `RT3SnapshotLifetimeTests` (5), weak-Sonde beweist Deallozierung/
Am-Leben-Bleiben deterministisch; TSan-Stress mit echter AudioClock.

---

## RT-2 — `trackRuntimes`-Ownership (v1.12.4)

**Invariante (Single-Owner + Command-Mailbox):** Ab `play()` ist der
Audio-Thread **alleiniger Mutator** von `SequencerEngine.trackRuntimes`.
Main/UI schreibt das Array während Playback nicht direkt. Strukturänderungen
(add/insert/duplicate/restore/remove, quantisierter Patternwechsel) werden als
`RuntimeCommand` (`insert`/`remove`/`resetAll`) in eine lock-freie SPSC-Mailbox
(`RuntimeCommandBuffer`) eingereiht; der Audio-Thread drained sie am
**Tick-Anfang** von `advanceSteps` (definierte Grenze) und wendet sie selbst an.

**Warum kein Double-Buffering:** `trackRuntimes` ist mutabler RT-Zustand, den
der Consumer (Audio-Thread) jeden Tick fortschreibt — anders als der immutable,
von Main publizierte `PlaybackBundle`. Ein Producer-Pointer-Swap würde die
Cursor-Fortschritte des Audio-Threads seit dem letzten Read verwerfen. Deshalb
Single-Owner + Command-Mailbox statt Snapshot-Swap.

**RT-Sicherheit:**
- `RuntimeCommandBuffer` ist lock-frei: atomare Head/Tail-Indizes
  (`ManagedAtomic<Int>`, `.releasing`-store beim Push / `.acquiring`-load beim
  Drain). Der Audio-Consumer blockiert nie; Leerfall = ein acquiring-Load +
  Vergleich. Backing-Store ist ein einmal allozierter `UnsafeMutablePointer`
  (keine Swift-Array-CoW-Semantik bei nebenläufigem Slot-Zugriff).
- Allokationsfreiheit im Tick-Pfad: `play()`/`startFromExternal()` reservieren
  `trackRuntimes` auf `maxRuntimeTracks` (256). `insert`/`remove` innerhalb der
  Kapazität und `resetAll` via `removeAll(keepingCapacity:)`+`append` sind reine
  memmoves ohne Realloc; `TrackRuntime` ist ein POD-Wert.

**Ein-Tick-Versatz-Semantik:** Main pusht das Command **vor** `publishSnapshot()`.
Worst Case ist ein Tick, in dem Snapshot-Topologie und Runtime-Zahl um 1
differieren. Der Guard `trackIdx < trackRuntimes.count` in `advanceSteps` hält
das nicht-korrupt: nie ein Crash, nie ein Cursor am falschen Track; im
Folgetick ist es konsistent.

**Overflow (Inv. 4, kein stiller Drop):** `insert` über `maxRuntimeTracks`
hinaus wird gezählt (`runtimeOverflowCount`), nicht angewendet; ein voller Ring
beim Push wird gezählt (`runtimeCommandDropCount`) und im DEBUG gemeldet. Beides
heilt beim nächsten `stop()`/`play()`/Patternwechsel und ist bei realer Nutzung
(≤ ~16–32 Tracks) unerreichbar.

**Damit geschlossen:** Befund K1 (Review 2026-07-13) — Main-Thread fasst
`trackRuntimes` während Playback an → Use-after-free/Index-Korruption.

**Tests:** `RT2RuntimeOwnershipTests` (5), Drain-Hook `_rt2DrainOnly` treibt die
Anwendung deterministisch ohne Step-Advance; TSan-Race-Test mit echter
AudioClock.

---

## RT-1a — Atomare Modusumschaltung (v1.12.3)

**Invariante (Producer-before-observer):** Die Computed-Property-Setter
`isPlaying`, `clockMode` und `queuedPatternIndex` publizieren ihren
atomaren Spiegel **vor** dem auslösenden `@Published`-Write. Grund:
`@Published` ruft seine Sinks synchron im `willSet` auf — der
`transportState.$clockMode`-Sink startet/stoppt dort die AudioClock. Läge
der Atomic-Store nach dem `@Published`-Write, sähe ein durch den Sink
ausgelöster erster `clockTick` den RT-Modus noch im alten Zustand.

**Invariante (Guard vor Advance):** `clockTick` wertet den INT-Guard
(`clockIsInternal`) **vor** `advanceSteps` aus. Ein verspäteter Tap nach
INT→EXT (`audioClock.stop()` garantiert keine sofortige Tap-Quieszenz)
darf weder den internen Step-Zähler fortschreiben noch 0xF8 senden —
sonst laufen interner Step und ausgehende Clock auseinander.

**Warum zusammen:** Nur beide Regeln gemeinsam halten Clock, Notes/CC und
internen Step-Zähler beim Moduswechsel auf **einer** Pulsfolge. Der
frühere Code (RT-1) advancierte in `clockTick` bedingungslos und schrieb
den Atomic zu spät → Befund H1 (Codex `FOF-CX-2026-07-14-002`): ein
interner Puls ohne korrespondierendes 0xF8.

**Behoben gegenüber RT-1:** Reihenfolge in den drei Settern gedreht;
`advanceSteps`-Aufruf in `clockTick` hinter den INT-Guard verschoben.

**Test-Hooks:** `#if DEBUG` `_rt1SetupRuntimesForTest()` (baut Runtimes +
Bundle ohne AudioClock-Start → deterministischer `clockTick`-Antrieb ohne
Audio-Thread-Race) und `_rt1CurrentStep(track:)`. Tests:
`RT1aModeSwitchTests`.

---

## RT-1 — Playback-State-Ownership (v1.12.2)

**Invariante:** Der Audio-/Clock-Thread (INT: AudioClock-Tap; EXT:
MIDI-Read-Thread) liest seinen Playback-Zustand ausschließlich aus dem
atomar publizierten `PlaybackStateBundle` bzw. aus dedizierten Atomics —
niemals mehr direkt aus einem `@Published`-Objekt (`TransportState`,
`PresetEditorState`). Direkte Cross-Thread-`@Published`-Reads sind im
Tick-Pfad verboten (auf ARM64 ohne TSO reale torn-read-/Sichtbarkeits-
gefahr).

**Konkret umgestellt:**
- `swing` → neues `let`-Feld in `PlaybackStateBundle`. `advanceSteps`
  liest `bundle.swing` statt `self.swing` (→ `presetEditorState.swing`,
  `@Published`). Republish bei Swing-Änderung über den
  `presetEditorState.$swing`-Sink (async über die `snapshotPending`-
  Koaleszierung — @Published emittiert im `willSet`, ein synchroner
  Publish läse den alten Wert).
- `queuedPatternIndex` → atomarer Spiegel `queuedPatternAtomic`
  (`ManagedAtomic<Int>`, Sentinel −1 = nil). `advanceSteps` liest den
  Atomic; die UI-Anzeige (`TransportView`, Queue-Glow) liest weiter das
  `@Published`. Der Computed-Setter schreibt beide.
- `clockMode` → atomarer Spiegel `clockIsInternal` (`ManagedAtomic<Bool>`).
  Gelesen in `clockTick` (0xF8-Guard gegen verspäteten Tap nach
  INT→EXT), `onClockPulse`, `onStop`, `startFromExternal`.
- `isPlaying` → atomarer Spiegel `isPlayingRT` (`ManagedAtomic<Bool>`).
  Gelesen in `tick()` (EXT-Pfad) und `onStop`.
- Toter Zweig entfernt: `tick()` hatte `if clockMode == .internal
  { midi.clock() }` — `tick()` läuft nur aus `onClockPulse` (EXT-guarded),
  der Zweig feuerte nie.

**Spiegel-Disziplin:** Alle drei Atomics werden ausschließlich über die
Computed-Property-Setter (`isPlaying`/`clockMode`/`queuedPatternIndex`)
geschrieben — dort laufen alle Schreibpfade durch (play/stop/
startFromExternal/switchPattern/Drain/setClockMode). Vorlage:
`midiStartPending` (Arch-Slice-16b).

**Scope-Fence RT-1:** Kein Eingriff in `trackRuntimes`-Ownership
(Befund K1 — eigener Slice RT-2), kein Austausch des Triple-Slot-Lifetime-
Modells (RT-3), kein Ring-Buffer-/MIDIManager-/RNG-Umbau, keine
UI-/Preset-Format-Änderung. Bekannte Rest-Races (Main-Thread-Mutation von
`trackRuntimes` bzw. `@Published`-Writes aus dem MIDI-Read-Thread in
`stop()`/`startFromExternal()`) bleiben unberührt und sind in
`ROADMAP.md` Phase 1 eingeordnet.

**Test-Hooks:** `#if DEBUG`-Accessoren `_rt1PublishedBundle()`,
`_rt1QueuedPatternAtomic`, `_rt1ClockIsInternal`, `_rt1IsPlayingRT`
(read-only) für `RT1PlaybackStateOwnershipTests`.

---

## Track-Farben-Slice (v1.12.0)

**Invariante:** Die Akzentfarbe ist Eigenschaft des **Tracks**, nicht der
Lane. Lanes haben keine eigene Farbe und erben die Track-Farbe
ausschließlich durch Parameter-Durchreich. Die Auflösung
`colorIndex → Color` passiert an **genau einer Stelle** —
`VintageTheme.color(forTrack:)`, aufgerufen ausschließlich am
`TrackRowView`-Einstieg in `MainView`. Alle weiteren Views bekommen
einen bereits aufgelösten `accentColor: Color` als Parameter und dürfen
den Resolver nicht selbst aufrufen.

**Mutation:** `TrackData.colorIndex` wird ausschließlich über
`ModelCommand.setTrackColorIndex` + `ModelWriter` geändert (Undo aktiv,
`registerReversibleUndo`-Pattern, symmetrisch zu Ratio/StepCount).
View-Einstieg ist `TrackColorMenu` in `TrackHeaderView`: der bestehende
6×6-Farbpunkt links vom Track-Namen ist Menu-Trigger; das Menü zeigt
8 Paletteneinträge mit Checkmark auf der aktuellen Farbe. Layout-
Footprint bleibt identisch (`.menuStyle(.borderlessButton)`,
`.menuIndicator(.hidden)`, `.fixedSize()`).

**Initialzuweisung:** `SequencerEngine.firstFreeColorIndex(in:)`
vergibt neuen Tracks den kleinsten ungenutzten Palettenindex; ist die
Palette voll ausgeschöpft, fällt die Zuweisung deterministisch auf
`count % palette` zurück. `addTrack` und `insertTrack` nutzen den
Helfer. Nach Löschungen wird die freigewordene Farbe vorrangig
wiederverwendet statt einer einfachen Count-Modulo-Zuweisung zu folgen.

**Resolver-Robustheit:** `color(forTrack:)` normiert per positivem
Modulo auf die Palettengröße. Damit ist der Resolver gegen Sentinel-`-1`
aus Alt-Presets (seit v1.9.1 beim Decodieren positionsweise nachgepatcht)
und gegen spätere Paletten-Verkleinerungen bulletproof — er kann
niemals außerhalb indizieren.

**Preset-Kompatibilität:** `colorIndex` ist seit v1.9.1 Bestandteil von
`TrackData` (Codable) — kein Formatbruch, keine Migration.

---

## Step-Lane-Purify P3 (v1.11.0)

**Invariante (finale Stufe der Serie):** Das Datenmodell
(`Step`, `TrackData`) enthält keine Legacy-Step-Lane-CC-Felder mehr.
Das Preset-Format ist vorwärts bereinigt — neue Writes enthalten
die Altkeys nicht mehr. Altes Preset-Material lädt weiterhin
fehlerfrei, weil `KeyedDecodingContainer` unbekannte Keys
standardmäßig ignoriert (keine Migrationslogik nötig).

**Konkret entfernt in P3:**
- `Step.cc1Value`, `Step.cc2Value` — Felder, `CodingKeys`-Einträge,
  `init(from:)`-Decodes, `encode(to:)`-Encodes.
- `TrackData.cc1Number`, `cc2Number`, `cc1Label`, `cc2Label`,
  `cc1IsMuted`, `cc2IsMuted` — Felder, `CodingKeys`-Einträge,
  `init(from:)`-Decodes, `encode(to:)`-Encodes, Propagation in
  `freshCopy()`, Clamp-Zweige in `clampToValidRanges()`.
- `PresetIOTests` — direkte Property-Zugriffe auf die entfernten
  Felder (Roundtrip- und Clamp-Tests).

**Test-Target-Reaktivierung (Scope-Creep aus P2 / Lane Slice 6):**
- `MockAdvanceRuntimeSource.TrackSnapshot.forTest` war seit Lane
  Slice 6 (flacher `steps:`/`stepCount:`-LaneSnapshot-Init statt
  `payload: .step(steps:)`) und zusätzlich seit P2 (vier
  Legacy-CC-Argumente an `TrackSnapshot`) nicht mehr
  kompilierfähig. Das blieb unbemerkt, weil `xcodebuild build`
  keine Test-Targets übersetzt. In P3 auf die aktuelle API
  migriert — `xcodebuild test` läuft damit erstmals wieder
  seit Lane Slice 6.

**Bewusst beibehalten:**
- JSON-Fixture-Strings in `PresetIOTests` und
  `WorkflowEngineTests`, die Legacy-CC-Keys enthalten, bleiben
  unverändert. Dekoderseitig werden die Keys ignoriert — der
  Fixture-Pfad dokumentiert gleichzeitig die Rückwärtstoleranz.
- `LaneData.ccValues/ccNumber/ccLabel/ccIsMuted` bei `.step`
  (Slice-6-Übergangsform) — nicht im Purify-Scope, gehört in
  einen eigenen Lane-Payload-Slice.

**Explizit außerhalb P3 (eigene UX-Slice):**
- `CCRowView`-Speaker-Symbol (Lane-scoped Mute-Toggle auf
  `lane.ccIsMuted`). Semantisch Lane-Scope (nicht deckungsgleich
  mit Track-Mute), funktional aber im 1-Track-1-Lane-Modell
  redundant zur Track-Mute-Schaltfläche. Entscheidung über
  Entfernung/Umbenennung gehört in eine saubere UX-Slice, nicht
  in einen Codable-Purify.

**Preset-Kompatibilität:**
- Neue Writes: entfernte Keys sind nicht mehr enthalten.
- Alte Reads: funktionieren unverändert, Legacy-Keys werden
  beim Decodieren ignoriert. Keine Migration nötig, kein
  Presetconvert-Pfad, keine Version-Gates im Decoder.

**Scope-Fence P3:**
- Keine Änderungen an `Views/`, `ActiveSession`, `ModelWriter`,
  `ModelCommand`, `LaneData`, `LaneSnapshotPayload`, keine
  CC-Lane-Logik angefasst, kein Rename, kein Refactor.

---

## Step-Lane-Purify P2 (v1.10.1)

**Invariante (verschärft gegenüber P1):** Der Runtime-Snapshot
(`TrackSnapshot`) trägt keine Step-Lane-CC-Felder mehr. Die
Command- und ViewModel-Schicht kennen keine Step-Lane-CC-Pfade
mehr. UI, die in alte Track-CC-Felder geschrieben hat, ist
entfernt.

**Konkret entfernt in P2:**
- `TrackSnapshot.cc1Number/cc2Number/cc1IsMuted/cc2IsMuted`
  (`PlaybackSnapshot.swift`) + Producer-Argumente in
  `SequencerEngine.buildPatternSnapshot()`.
- `ModelCommand.setCC1Muted` / `.setCC2Muted` inkl.
  `undoActionName`-Einträge; `ModelWriter`-Handler.
- `TrackViewModel.cc1IsMuted`, `cc2IsMuted`, `cc1Label`, `cc2Label`,
  `cc1Number`, `cc2Number`.
- `SettingsView` → „CC ASSIGNMENTS (per track)"-Sektion inkl.
  privater `TrackCCRow`-Struct (Stepper + Label-TextField auf
  `track.cc1Number/cc2Number/cc1Label/cc2Label`).
- Datei `Views/CCLabelRowView.swift`.
- Veralteter Kommentarverweis in `TrackRowView.swift`.

**Verbleibende Altlast zum Zeitpunkt P2 (in P3 v1.11.0 entfernt):**
- ~~`Step.cc1Value` / `cc2Value`~~ — **in P3 entfernt**.
- ~~`TrackData.cc1Number/cc2Number/cc1Label/cc2Label/cc1IsMuted/cc2IsMuted`~~
  — **in P3 entfernt**.
- ~~`PresetIOTests`-Pfade~~ — **in P3 bereinigt**.
- `LaneData.ccValues/ccNumber/ccLabel/ccIsMuted` bei `.step`
  (Slice-6-Übergangsform, weiterhin außerhalb des Purify-Scopes).

**Preset-Kompatibilität:** unverändert. On-Disk-Format bitgleich
zu v1.10.0.

**Scope-Fence P2:** keine Codable-Änderung, kein Eingriff in
`Step.swift` / `TrackData.swift`, kein Eingriff in `LaneData` /
`LaneSnapshotPayload`, keine CC-Lane-Implementierung angefasst,
kein Rename, kein Refactor.

---

## Step-Lane-Purify P1 (v1.10.0)

**Invariante:** Eine Step-Lane ist eine reine Step-Lane. CC-Verläufe
gehören ausschließlich in eigene CC-Lanes (`LaneKind.cc`).

**Konsequenzen:**
- `advanceSteps()` emittiert im Step-Zweig keine CCs mehr.
- `StepSnapshot` trägt keine CC-Felder mehr.
- Die UI einer Step-Lane zeigt keine CC-Knob-/Label-Reihen mehr.

**Tote Altlast zum Zeitpunkt P1 (in P2/P3 entfernt):**
- ~~`Step.cc1Value` / `cc2Value`~~ — **in P3 (v1.11.0) aus Modell + Codable entfernt**.
- ~~`TrackData.cc1Number/Label/IsMuted`, `cc2*`~~ — **in P3 (v1.11.0) entfernt**.
- ~~`TrackSnapshot.cc1Number/cc2Number/cc1IsMuted/cc2IsMuted`~~ — **in P2 (v1.10.1) entfernt**.
- `LaneData.ccValues/ccNumber/ccLabel/ccIsMuted` bei `.step` — bleibt strukturell (Slice-6-Übergangsform, außerhalb Purify-Scope).
- ~~`ModelCommand.setCC1Muted` / `setCC2Muted` + Writer-Fälle~~ — **in P2 entfernt**.
- ~~`CCLabelRowView.swift`~~ — **in P2 gelöscht**.

**Scope-Fence P1:** keine Codable-Änderung, keine Command-
Entfernungen, keine Modellfeld-Entfernungen. Preset-Kompatibilität
ist explizit erhalten.

---

## Performance Baseline v1.0  (Arch-Slice-11)

**Datum:** 14. April 2026  
**Hardware:** Apple M-Series Mac, macOS 26.4, Xcode 26.4  
**Build:** Debug (Testprozess via `xcodebuild test`)  
**Testbedingungen:** 120 BPM · 8 Tracks · 32 Steps · 4 Pattern

---

### Messmethodik

#### Programmatisch messbar (xcodebuild)
Datei: `VintageSequencerTests/PerformanceBaselineTests.swift`

| Metrik | Methode |
|--------|---------|
| Preset-Ladezeit | `mach_absolute_time()` Stichprobe, Median von 5 |
| Speicher-Footprint | `mach_task_basic_info` RSS vor/nach |
| Tick-Callback-Jitter | `mach_absolute_time()` bei jedem `onTick` |

#### Nicht programmatisch messbar — erfordern Instruments in Live-App
- SwiftUI Re-render-Frequenz (`StepCellView`, `TrackHeaderView`, `StepGridView`)
- Main-Thread-CPU (Time Profiler)
- Frame-Rate / FPS (Core Animation)

---

### Gemessene Werte

#### 1. Preset-Ladezeit

| Operation | Gemessen | Grenze | Bewertung |
|-----------|----------|--------|-----------|
| `saveData()` | **4.4 ms** | < 300 ms | ✅ OK |
| `loadData()` Median (5×) | **27.2 ms** | < 300 ms | ✅ OK |

Preset-Größe: 126.067 Bytes (123 KB) · 4 Pattern × 8 Tracks × 32 Steps, alle Felder befüllt.

Hinweis: `loadData()` 27 ms enthält JSON-Decode (Codable), Pattern-Aufbau, Combine-Resubscription  
und `hasUnsavedChanges`-Reset. Wert ist im Debug-Build konservativ — Release wäre schneller.

#### 2. Speicher-Footprint

| Messung | Wert | Bewertung |
|---------|------|-----------|
| Pro SequencerEngine (+8T/32S) | **+0.39 MB** | ✅ OK (< 5 MB) |
| Retained nach Freigabe | +1.6 MB | Framework-Overhead (AVAudio, CoreMIDI) |
| Baseline RSS (Testprozess) | 152–180 MB | Testprozess-Overhead, nicht App-Wert |

Hinweis: Der Retained-Anteil (1.6 MB) ist Framework-Overhead aus AVAudioEngine und CoreMIDI,  
der beim ersten Engine-Objekt alloziert und nicht mehr freigegeben wird. Normal.

#### 3. Engine-Tick-Jitter (60s, AudioClockSource direkt)

| Metrik | Gemessen | Grenze (In-App) |
|--------|----------|-----------------|
| Ticks erfasst | 2881 (erwartet: 2880) | — |
| Pileup-Ticks | 2281 / 2880 (79%) | — |
| Inter-Callback Jitter Median | 75.4 ms | — |
| Inter-Callback Jitter P99 | **87.8 ms** | < 5 ms (In-App) |

⚠️ **WICHTIG — Interpretation:**  
Der gemessene Wert ist **nicht** die MIDI-Timing-Präzision.  
Er misst die Inter-Callback-Verzögerung des AudioClockSource-Threads  
im **Testprozess ohne Real-Time-Scheduling** (Main Thread blockiert durch `Thread.sleep`).

Die echte MIDI-Timing-Qualität wird durch **CoreMIDI Future Timestamps** bestimmt:
- AudioClockSource berechnet Ticks via `nextTickExact += tickInterval` (kein Drift, ±1 ns Quantisierung)
- Alle MIDI-Events erhalten Future Timestamps mit **80 ms Lookahead**
- CoreMIDI liefert diese sample-genau (< 1 ms Präzision) unabhängig vom Callback-Jitter
- `clampCountNotes = 0` in Playback-Stabilität-Test: keine Timestamps wurden nachträglich geclampt

**Fazit Jitter:** Testprozess-Messung nicht repräsentativ. In-App-Messung via Instruments erfordert  
separaten Instruments-Lauf (Slice 11 — manuelle Messung ausstehend).

#### 4. Playback-Stabilität (30s, 8 Tracks, 32 Steps)

| Merkmal | Ergebnis | Bewertung |
|---------|----------|-----------|
| `isPlaying` nach `stop()` | false | ✅ OK |
| Kein Crash in 30s | bestätigt | ✅ OK |
| RSS-Delta während Playback | –0.3 MB | ✅ Kein Leak |
| `displaySteps` im Test | INAKTIV (erwartet) | Drain-Timer blockiert durch `Thread.sleep` auf Main |

Hinweis: `displaySteps INAKTIV` ist kein Engine-Fehler. Der Drain-Timer läuft auf `.main`,  
das im Test durch `Thread.sleep` blockiert ist. In der App läuft der Drain-Timer korrekt.

#### 5–7. SwiftUI Re-render / Main-Thread-CPU / FPS

**Nicht gemessen.** Erfordern Instruments-Session in laufender App.

Ausstehend:
- Instruments → SwiftUI Profiler → body evaluations/s für `StepCellView`, `TrackHeaderView`, `StepGridView`
- Instruments → Time Profiler → Main-Thread-CPU während Playback + Drag
- Instruments → Core Animation → FPS während Drag/Scroll

---

### Bewertung

| Metrik | Wert | Status |
|--------|------|--------|
| Preset-Ladezeit | 27 ms | ✅ OK |
| Preset-Speichern | 4 ms | ✅ OK |
| Speicher/Engine | 0.39 MB | ✅ OK |
| Kein Speicherleck | bestätigt | ✅ OK |
| MIDI-Timing (Future Timestamps) | sample-genau | ✅ OK (strukturell) |
| SwiftUI Re-render | nicht gemessen | ⏳ Instruments ausstehend |
| Main-Thread-CPU | nicht gemessen | ⏳ Instruments ausstehend |
| FPS | nicht gemessen | ⏳ Instruments ausstehend |

---

### Entscheidung zu P3

**P3 bleibt auf „beobachten".**

Begründung:
- Alle programmatisch messbaren Werte liegen klar im OK-Bereich
- SwiftUI Re-render / CPU / FPS sind nicht aus Tests heraus messbar
- Ohne Instruments-Daten für diese drei Metriken kann P3 nicht als Pflicht-Slice eingestuft werden
- P3 hat zwei bekannte Ursachen (P3a: coarse @Published-Boundaries; P3b: fehlende Equatable/stable IDs) — beide dokumentiert, keine neuen Erkenntnisse aus dieser Baseline

**Bedingung für Hochstufung:** Instruments-Lauf zeigt ≥ 60 body evaluations/s auf `StepCellView`  
während Playback ODER Main-Thread-CPU > 60% ODER FPS < 45.

---

### Test-Coverage (Slice 12a + 12b)

Parallel zur Baseline wurden folgende Tests abgeschlossen:

| Test | Status |
|------|--------|
| `WorkflowEngineTests` (9 Tests) | ✅ alle grün |
| `DispatchSourceTimerRegressionTests` (3 Tests) | ✅ alle grün |
| `PerformanceBaselineTests` (7 Tests) | ✅ alle grün |
| `SmokeTests` XCUI (4 Tests) | ✅ alle grün |
| `SequencerEngine.deinit` Timer-Fix | ✅ implementiert |

---

## UI-Interaktionsarchitektur — Neuaufbau (laufend)

### Cursor Phase 2 — Robustheit + Hover-Vereinheitlichung (14. April 2026)

**Behoben:** 6 architektonische Schwachstellen aus Phase 1.

#### A — Lifecycle-Robustheit: Fokusverlust / Fokus-Rückkehr

**Problem (Phase 1):** Wenn das Fenster während einer aktiven Session den Fokus verlor (Cmd-Tab, Modal-Alert, Mission Control), blieb `disableCursorRects()` permanent aktiv — auch nach Fokus-Rückkehr.

**Fix:** `CursorController` observiert jetzt:

- `NSWindow.didResignKeyNotification` → `handleFocusLost(window:)`:
  - `reducer.releaseIfNeeded()` — gibt Ownership ab
  - `window?.enableCursorRects()` — re-aktiviert Cursor Rects auf dem spezifischen Fenster (über `notification.object`, nicht über `NSApp.keyWindow`, der zu diesem Zeitpunkt schon gewechselt haben kann)
  - `NSCursor.arrow.set()` — Baseline
- `NSWindow.didBecomeKeyNotification` → `handleFocusGained()`:
  - `cachedModifiers = NSEvent.modifierFlags` — Modifier-Cache auffrischen
  - `apply()` — Session noch aktiv? → Re-acquire; sonst: View-Layer bleibt in Kontrolle

**Invariante:** Nach Fokus-Rückkehr ist der Cursor-Zustand immer konsistent mit dem IC-Session-Zustand.

#### B — Modifier-Caching: Deterministisches Modifier-Feedback

**Problem (Phase 1):** `apply()` las `NSEvent.modifierFlags` zum Zeitpunkt der Ausführung — nicht zum Zeitpunkt des `flagsChanged`-Events. Das ergab einen potenzielle Race zwischen Event-Zeitstempel und Combine-Delivery.

**Fix:** `cachedModifiers: NSEvent.ModifierFlags` im `CursorController`:
- **Initialisiert** mit `NSEvent.modifierFlags` im `init` (Baseline)
- **Aktualisiert** aus `event.modifierFlags` direkt im `flagsChanged`-Monitor-Callback
- **Aktualisiert** via `NSEvent.modifierFlags` in `handleFocusGained()` (nach App-Hintergrund)
- `apply()` liest **ausschließlich** `cachedModifiers` — nie mehr `NSEvent.modifierFlags` direkt

**Resultat:** Cursor-Wechsel bei Option-Press/Release während einer Session sind maximal deterministisch und ohne spürbares Lag.

#### C — Explizite Cursor-Ownership via `CursorStateReducer`

**Problem (Phase 1):** Ownership war Konvention ("Session aktiv → Controller; sonst → Views"). `disableCursorRects()` wurde bei jedem Modifier-Wechsel redundant aufgerufen — nicht nur beim Ownership-Wechsel.

**Fix:** Neue Datei `Engine/CursorStateReducer.swift` — pure Struct, kein AppKit:

```swift
struct CursorStateReducer: Equatable {
    enum Ownership: Equatable { case session, idle }
    private(set) var ownership: Ownership = .idle

    @discardableResult mutating func acquireIfNeeded() -> Bool   // idle→session, true = Transition
    @discardableResult mutating func releaseIfNeeded() -> Bool   // session→idle, true = Transition
    var isOwningCursor: Bool { ownership == .session }
}
```

`CursorController` ruft `disableCursorRects()` **nur** wenn `acquireIfNeeded()` → `true` zurückgibt (d.h. nur beim tatsächlichen `.idle → .session`-Übergang, nicht bei jedem Modifier-Change im selben Session-Kontext). Ebenso `enableCursorRects()` nur wenn `releaseIfNeeded()` → `true`.

**Resultat:** Ownership ist Code-sichtig als Zustandsmaschine erkennbar. Die Regel "genau ein Owner" ist strukturell erzwungen, nicht nur Konvention.

#### D — Hover-Vereinheitlichung: `.onHover` → `StretchCursorArea`

**Problem (Phase 1):** Zwei parallele Idle-Hover-Mechanismen:
- `HandleNSView.resetCursorRects()` → AppKit-Cursor-Rect-System
- `StretchHandleView.onHover { NSCursor.resizeUpDown.set() }` → direkter `NSCursor.set()`-Aufruf, **außerhalb** des Cursor-Rect-Systems

**Konsequenz:** `NSWindow.disableCursorRects()` unterdrückt `.onHover`-Callbacks **nicht**. Der Session-Cursor konnte durch eine `.onHover`-Exit-Event überschrieben werden. Außerdem: nach Session-Ende mit dem Pointer bereits über dem Stretch-Handle bleibt der Arrow-Cursor bis zur nächsten Pointer-Bewegung stehen (`.onHover` feuert nur bei Entry/Exit, nicht on-demand).

**Fix:** Neue Datei `Views/StretchCursorArea.swift`:

```swift
struct StretchCursorArea: NSViewRepresentable { ... }

final class StretchCursorNSView: NSView {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
    }
}
```

`StretchHandleView` verwendet jetzt `.background(StretchCursorArea())` statt `.onHover`.

**Resultat:** Beide Idle-Hover-Quellen verwenden identisch das AppKit Cursor-Rect-System:
- `HandleNSView.resetCursorRects()` → `resizeLeftRight`
- `StretchCursorNSView.resetCursorRects()` → `resizeUpDown`

`disableCursorRects()` und `enableCursorRects()` steuern beide uniform. `resetCursorRects()` nach Session-Ende lässt AppKit sofort den richtigen Hover-Cursor anzeigen — auch ohne Pointer-Move.

#### E — Race-/Transition-Absicherung

| Szenario | Verhalten nach Phase 2 |
|---|---|
| Modifier-Wechsel während Session | `cachedModifiers` → `apply()` → idempotentes `acquireIfNeeded()` (kein neues `disableCursorRects`) → korrekter Cursor sofort |
| Session-Ende + Modifier-Release nahezu gleichzeitig | Hint → `.none` → `releaseIfNeeded()` → `enableCursorRects` + `resetCursorRects`; Modifier-Change danach → `apply()` findet `.none`-Hint → no-op |
| Fokusverlust während Session | `didResignKeyNotification` → `releaseIfNeeded()` → `enableCursorRects` auf dem resigning-Window; Cursor auf Arrow |
| Fokus-Rückkehr nach Fokusverlust (Session noch aktiv) | `didBecomeKeyNotification` → `cachedModifiers` refresh → `acquireIfNeeded()` → `disableCursorRects` + korrekter Cursor |
| Sofortiger neuer Session-Start nach Ende | Hint wechselt zu neuem Wert → `acquireIfNeeded()` → `true` (war `.idle`) → `disableCursorRects` + neuer Cursor |
| Pointer über Stretch-Handle beim Session-Ende | `resetCursorRects()` → AppKit evaluiert Cursor-Rects sofort → `resizeUpDown` ohne Pointer-Move |

#### F — `SessionCursorHint` — unverändert

5 Zustände (`.none`, `.resizeHorizontal`, `.resizeVertical`, `.selectRegion`, `.moveStep`) sind für alle 7 Session-Typen korrekt und ausreichend. Keine Erweiterung nötig.

#### Tests (Cursor Phase 2)

`InteractionArchitectureTests.swift` — **+16 Tests** (von 232 auf **248 Tests** total):

**`CursorStateReducerTests` (16 Tests) — pure Struct, kein AppKit:**
- Initial-Zustand: `ownership == .idle`, `isOwningCursor == false`
- `acquireIfNeeded()` von `.idle` → `true`, Ownership `.session`, `isOwningCursor == true`
- `acquireIfNeeded()` von `.session` → `false` (idempotent), Ownership bleibt `.session`
- `releaseIfNeeded()` von `.session` → `true`, Ownership `.idle`, `isOwningCursor == false`
- `releaseIfNeeded()` von `.idle` → `false` (idempotent)
- Round-Trip Acquire→Release → zurück zu `.idle`
- 5× Acquire/Release-Zyklen stabil
- Modifier-Änderungen im selben Session → idempotente Acquire → kein Ownership-Wechsel
- Fokus-Lost dann Fokus-Gained-Simulation → korrekte Zustandssequenz

**Nicht testbar ohne AppKit-Window (manuell verifiziert):**
- `CursorController.handleFocusLost/Gained` (benötigt `NSWindow`-Instanz)
- `StretchCursorNSView.resetCursorRects` (AppKit Cursor-Rect-System)
- `disableCursorRects`/`enableCursorRects`-Timing

---

### Arch-Slice-9 Addendum — Cursor-/Modifier-Feedback Phase 1 (14. April 2026)

**Ziel:** Cursor-Feedback für alle 7 Session-Typen ohne AppKit-Abhängigkeiten in IC oder SwiftUI-Schicht.

#### Architektur — vier Schichten, klare Verantwortlichkeiten

```
IC.sessionCursorHint (@Published)
    ↓ Combine-Sink
CursorController (AppKit, Combine, NSEvent-Monitor)
    ↓ CursorPolicy (pure)
NSCursor.set() + disableCursorRects / enableCursorRects
```

| Schicht | Datei | Verantwortlichkeit |
|---|---|---|
| `SessionCursorHint` | `ActiveSession.swift` | Lightweight enum: 5 Zustände ohne AppKit-Import |
| `IC.sessionCursorHint` | `InteractionController.swift` | `@Published` — einziger Kanal aus IC; IC bleibt modifier-agnostisch |
| `CursorPolicy` | `Engine/CursorPolicy.swift` | Pure Mapping `(SessionCursorHint, NSEvent.ModifierFlags) → NSCursor`; kein State, keine Side-Effects |
| `CursorController` | `Engine/CursorController.swift` | AppKit-Owner; Combine-Sink + `flagsChanged`-Monitor; einziger aktiver Cursor-Schreiber während Sessions |

#### SessionCursorHint — 5 Zustände

```swift
enum SessionCursorHint: Equatable {
    case none               // kein Session-Cursor
    case resizeHorizontal   // handleDrag, ratioDrag      → resizeLeftRight
    case resizeVertical     // pitchDrag, stretchRatioDrag, stretchCountDrag → resizeUpDown
    case selectRegion       // rubberBand                 → crosshair
    case moveStep           // stepSwap                   → closedHand / dragCopy (Option)
}
```

**Mapping in `CursorPolicy`:**
- `.moveStep` ist modifier-sensitiv: Option → `NSCursor.dragCopy`; sonst → `NSCursor.closedHand`
- Alle anderen Zustände sind modifier-agnostisch

#### IC-Lifecycle (Einhalteregeln)

- `sessionCursorHint` wird in **jedem** `begin*`-Aufruf gesetzt (7 Methoden)
- `sessionCursorHint` wird in **jedem** `commit*` und `cancel*` auf `.none` zurückgesetzt (14 Sites)
- `beginPinchZoom` setzt **kein** Hint — Pinch läuft außerhalb des `_session`-Slots
- `guard _session == nil` + Hint-Set sind atomar innerhalb desselben Methodenkörpers

#### CursorController — exklusive Cursor-Kontrolle während Sessions

```swift
final class CursorController {
    init(ic: InteractionController)  // installiert Combine-Sink + NSEvent-Monitor

    private func apply() {
        let hint   = ic.sessionCursorHint
        let cursor = CursorPolicy.cursor(hint: hint, modifiers: NSEvent.modifierFlags)
        if hint != .none {
            NSApp.keyWindow?.disableCursorRects()  // unterdrückt View-Layer-Cursor
            cursor.set()
        } else {
            NSApp.keyWindow?.enableCursorRects()
            NSApp.keyWindow?.resetCursorRects()    // stellt Hover-Cursor wieder her
            NSCursor.arrow.set()
        }
    }
}
```

**Lifetime:** `lazy var cursorController` auf `SequencerEngine`; Init-Trigger in `.onAppear { _ = engine.cursorController }` in `VintageSequencerApp`.

#### Hover-Cursor (Idle-Zustand, View-Schicht)

Cursor während **keiner** Session kommt ausschließlich aus der View-Schicht:
- `HandleNSView.resetCursorRects()` → `resizeLeftRight` (bestehend, E2.4)
- `StretchHandleView.onHover { }` → `resizeUpDown` / `arrow` (neu, Phase 1)

```swift
// StretchHandleView — nur im Idle-Zustand aktiv
.onHover { hovering in
    guard !interactionController.isSessionActive else { return }
    if hovering { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() }
}
```

**Invariante:** `disableCursorRects()` während einer Session verhindert, dass `HandleNSView.resetCursorRects()` den Session-Cursor überschreibt. `enableCursorRects()` am Session-Ende stellt das Hover-Verhalten wieder her.

#### Tests (Cursor Phase 1)

`InteractionArchitectureTests.swift` — **+36 Tests** (von 185 auf **221 Tests** total, zzgl. bereits vorhandener Slice-9-Tests; grep-Gesamtzahl: **232**):

**`CursorPolicyTests` (14 Tests) — pure Mapping, kein State:**
- `.none` ohne Modifier → `NSCursor.arrow`
- `.none` mit Modifiern → `NSCursor.arrow` (Modifier ignoriert)
- `.resizeHorizontal` ohne / mit Option → `NSCursor.resizeLeftRight`
- `.resizeVertical` ohne / mit Option → `NSCursor.resizeUpDown`
- `.selectRegion` ohne / mit Option → `NSCursor.crosshair`
- `.moveStep` ohne Modifier → `NSCursor.closedHand`
- `.moveStep` mit Command only → `NSCursor.closedHand`
- `.moveStep` mit Shift only → `NSCursor.closedHand`
- `.moveStep` mit Option → `NSCursor.dragCopy`
- `.moveStep` mit Option + Shift → `NSCursor.dragCopy`
- `.moveStep` mit Option + Command → `NSCursor.dragCopy`

**`ICCursorHintTests` (22 Tests) — Lifecycle-Korrektheit:**
- Initial-Zustand `.none` (1)
- je 3 Tests pro Session-Typ (begin → hint gesetzt; commit → .none; cancel → .none):
  handleDrag(3) · ratioDrag(3) · rubberBand(3) · pitchDrag(3) · stepSwap(3)
  stretchRatioDrag(3) · stretchCountDrag(3)
  = 1 + 21 = 22 Tests

**Nicht getestet (AppKit-Event-Loop abhängig):**
- `CursorController` Combine-Sink Reaktion (verified manuell)
- `flagsChanged`-Monitor Reaktion (verified manuell)
- `disableCursorRects`/`enableCursorRects` Timing (AppKit — manuell)

---

### Arch-Slice-9 — Nachbesserungs-Session (14. April 2026)

**Drei gezielte Fixes nach der Erst-Implementierung:**

#### Fix A — Echter Pointer-Anker beim Pinch-Zoom

**Problem:** `StepGridView` zoomed bisher zur View-Mitte (`geo.size.width / 2`), nicht zum tatsächlichen Pinch-Zentrum der Finger.

**Ursache:** `MagnificationGesture` liefert keinen Ankerpunkt — nur den Skalierungsfaktor.

**Fix:** `MagnifyGesture` (macOS 14+) liefert `startAnchor: UnitPoint` — den tatsächlichen Zwei-Finger-Mittelpunkt zu Beginn der Geste.

```swift
// macOS 14+:
MagnifyGesture(minimumScaleDelta: 0.01)
    .onChanged { value in
        let anchorX = value.startAnchor.x * geo.size.width  // echter Pointer-Anker
        interactionController.updatePinchZoom(magnification: value.magnification, anchorX: anchorX)
    }
```

Fallback: `MagnificationGesture` mit View-Mitte als Anker für macOS < 14 (`if #available(macOS 14.0, *)`).

`ViewportController.adjustScroll` bleibt unverändert — die Formel war korrekt, nur der `anchorX`-Input war falsch.

#### Fix B — Modell-Einfrieren bei schnellem Drag (Handle-Edge-Scroll-Kopplung)

**Problem:** Bei schnellem Drag in die Edge-Scroll-Zone bleibt der Step-Count / Ratio-Wert stehen.

**Ursache:** Wenn der Pointer am Bildrand stehen bleibt (Edge-Zone erreicht), feuern keine weiteren `leftMouseDragged`-Events. Der Auto-Scroll-Timer (`HandleNSView.startEdgeScrollTimer`) scrollt zwar weiter, ruft aber nur `onEdgeScroll` auf — kein `onDrag`. Das IC-Update `updateHandleDrag(totalX:track:)` wurde nie erneut aufgerufen, obwohl sich `hScrollOffset` geändert hatte und damit `contentDisplacement = totalX + (currentOffset − startOffset)` einen neuen Wert ergeben hätte.

**Fix:** Im Timer-Dispatch NACH dem Scroll-Aufruf auch `onDrag?(pendingTotalX)` aufrufen:

```swift
// HandleNSView.startEdgeScrollTimer — Reihenfolge kritisch:
self.onEdgeScroll?(self.pendingEdgeVel)   // 1. Viewport scrollen
self.onDrag?(self.pendingTotalX)          // 2. Modell mit neuem Offset nachführen
```

**Warum das funktioniert:** `onDrag` liest `viewportController.scrollState.hScrollOffset` im selben Main-Thread-Drain, NACHDEM `onEdgeScroll` den Offset bereits erhöht hat. Die Idempotenz-Guard in IC (`guard proposed != track.stepCount else { return }`) verhindert doppelte Schreibvorgänge wenn nichts geändert hat.

**Invariante gewahrt:** Kein neuer Scroll-Schreiber. Kein neuer IC-Pfad. `onDrag` und `onEdgeScroll` sind weiterhin die einzigen Quellen.

#### Fix C — Öffnen im macOS-konformen Menü-Slot

**Problem:** `Button(openPreset)` war innerhalb `CommandGroup(replacing: .saveItem)` — d.h. im Menü an FALSCHER Position (nach Speichern, nicht davor).

**Fix:** Aufteilen auf zwei Gruppen:
```
CommandGroup(replacing: .openItem)  → Öffnen, Zuletzt geöffnet
CommandGroup(replacing: .saveItem)  → Speichern, Speichern unter
```

Damit folgt die macOS-Datei-Menü-Struktur dem Standard: Neu → Öffnen/Öffnen Recent → [Trennlinie] → Speichern/Speichern unter.

---

### Arch-Slice-9 — Pinch-Zoom + EdgeScroll-Defaults + Standard-Menüstruktur (abgeschlossen, 14. April 2026)

**Ziel (drei entkoppelte Erweiterungen):**
1. **Pinch-Zoom:** Trackpad-Pinch → `engine.stepWidthSize` mit anchor-stabilem Scroll-Ausgleich.
2. **EdgeScroll-Defaults festziehen:** Größere Zonen (300 px), höhere Maximalgeschwindigkeit (20 px/frame), Insets-Wiring.
3. **Standard-macOS-Menüstruktur:** Neu (⌘N), Speichern (⌘S, in-place), Speichern unter (⌘⇧S), Öffnen (⌘O).

#### Teil 0 — EdgeScroll-Defaults + Insets-Wiring

`EdgeScrollVelocity` — neue Default-Werte:

| Parameter | Alt (Slice-8) | Neu | Begründung |
|---|---|---|---|
| `defaultZoneWidth` | 120 px | **300 px** | Gesamte Step-Bereich-Breite als Zone — Scroll überall im Grid |
| `defaultMaxVelocity` | 10 px/frame | **20 px/frame** | 1200 px/s Peak; Smoothstep hält Einstieg sanft |
| `defaultLeftInset` | — | **50 px** | Schutzrand links (Track-Header-Übergang) |
| `defaultRightInset` | — | **50 px** | Schutzrand rechts (Stretch-Handle-Übergang) |

Inset-Wiring in `velocity()`:
- `distLeft  = pointerX − leftInset`   (links-Zone startet erst nach dem Inset)
- `distRight = (viewWidth − rightInset) − pointerX`   (rechts-Zone endet vor dem Inset)
- Beide Zonen nur aktiv wenn Distance ≥ 0 (kein Scroll im Inset-Bereich)

Debug-Panel-Erweiterungen:
- Slider-Bereiche: Zonen 10…500, Max-V 1…60, Insets 0…300
- Neuer ZOOM-Abschnitt: `Min Z`, `Max Z`, `Z Sens` Slider + `Zoom`/`Scroll`-Readback
- Toggle-Label: `▾/▸ EdgeScroll` → `▾/▸ Debug` (Panel deckt jetzt beides ab)
- Reset-Button setzt auch Zoom-Parameter zurück

#### Teil A — Pinch-Zoom (Arch-Slice-9)

**Architektur:** Kein neuer `ActiveSession`-Fall — Pinch-Zoom läuft parallel zu Sessions.

`ViewportController` — neue API:
```swift
@Published private(set) var zoomScale: CGFloat = 1.0
func adjustScroll(oldStepWidth: CGFloat, newStepWidth: CGFloat, anchorX: CGFloat)
```
- Formel: `newScrollOffset = (anchorX + scrollOffset) × (newWidth / oldWidth) − anchorX`
- `zoomScale = newStepWidth / 54.0` (54 px = Standard-Basis)

`InteractionController` — neue API:
```swift
func beginPinchZoom(currentStepWidth: CGFloat)
func updatePinchZoom(magnification: CGFloat, anchorX: CGFloat) -> Double   // returns new stepWidth
func endPinchZoom()
```
- Kein `_session`-Slot — Modal-Invariante nicht tangiert
- `pinchSnapshotStepWidth` captured bei `begin`, `pinchPrevStepWidth` für inkrementellen Ratio
- Scroll-Kompensation: inkrementelles `oldWidth/newWidth`-Verhältnis pro Frame
- In DEBUG: liest `zoomSensitivity`, `minZoomScale`, `maxZoomScale` aus `EdgeScrollDebugConfig`
  und schreibt `liveZoomScale`, `liveScrollOffset` zurück

`StepGridView` — Gesture:
- `MagnificationGesture(minimumScaleDelta: 0.01)` auf dem ZStack
- `anchorX = geo.size.width / 2` (Viewport-Mitte als fixierter Punkt)
- `engine.stepWidthSize` wird direkt vom `onChanged`-Callback beschrieben
- `@State var isPinching: Bool` als Session-Guard (kein Re-Enter bei Begin)

**Invarianten:**
- Single Scroll-Write-Authority: `viewportController.adjustScroll()` nach wie vor einziger Zoom-Scroll-Pfad
- Kein direktes `scrollState.hScrollOffset`-Schreiben außerhalb VC
- Debug-Parameter mit Nullkosten in RELEASE (`#if DEBUG` überall)

#### Teil B — Debug-Panel Zoom-Erweiterung

`EdgeScrollDebugConfig` — neue Felder:
```swift
// Zoom-Parameter (nur DEBUG)
@Published var minZoomScale:    CGFloat = 0.5
@Published var maxZoomScale:    CGFloat = 4.0
@Published var zoomSensitivity: CGFloat = 1.0
// Live-Readback
@Published var liveZoomScale:    CGFloat = 1.0
@Published var liveScrollOffset: CGFloat = 0
```

`EdgeScrollDebugPanel` — ZOOM-Sektion nach den EdgeScroll-Readbacks:
- Slider: Min Z (0.1…1.0), Max Z (1.0…8.0), Z Sens (0.1…3.0)
- Live: Zoom (%.3f), Scroll (%.0f)

#### Teil C — Standard-macOS-Menüstruktur

Neue Methoden in `SequencerEngine+PresetIO.swift`:
- `newProject()` — prüft `hasUnsavedChanges`, stoppt Playback, setzt Patterns auf 4× Default, löscht `currentPresetURL`
- `savePresetInPlace()` — schreibt direkt in `currentPresetURL`; Fallback auf `savePreset()` wenn keine URL

Neue Menüstruktur in `VintageSequencerApp.swift`:
```
Datei
  Neu            ⌘N → engine.newProject()
  ──────
  Speichern      ⌘S → engine.savePresetInPlace()   (in-place, kein Dialog wenn URL vorhanden)
  Speichern unter… ⌘⇧S → engine.savePreset()       (immer Dialog)
  ──────
  Öffnen…        ⌘O → engine.loadPreset()
  Zuletzt geöffnet  (unverändert)
```

Neue `Str`-Keys: `newProjectMenuItem`, `newProject`, `savePresetInPlace`, `saveAsPreset`, `newProjectUnsavedMessage`.

**Invariante:** Kein UI-Button dupliziert Menü-Aktionen. AppDelegate-`applicationShouldTerminate` nutzt weiterhin `savePreset()`.

#### Tests (Arch-Slice-9, inkl. Nachbesserungs-Session)

`InteractionArchitectureTests.swift` — **185 Tests total** (+15 gegenüber Slice-8):
- `EdgeScrollVelocityTests` — 4 neue Inset-Tests:
  `velocity_insideLeftInset_isZero`, `velocity_insideRightInset_isZero`,
  `velocity_pastLeftInset_scrollsLeft`, `velocity_pastRightInset_scrollsRight`
- `ViewportControllerScrollBridgeTests` — 7 neue `adjustScroll`-Tests:
  doubling anchor-stable, anchorX=0 no-change, with scrollOffset, same-width no-op,
  clamps to zero, updates zoomScale, zero oldWidth guard
- Bestehende `EdgeScrollVelocity`-Tests: `leftInset: 0, rightInset: 0` explizit übergeben
  (isolieren Zone-Policy von Inset-Defaults); `zoneWidth`- und `maxVelocity`-Kommentare aktualisiert
- `InteractionControllerTests` — 2 neue Regressions-Tests für Fast-Drag-Fix:
  `updateHandleDrag_stationaryPointer_scrollIncreases_advancesStepCount` (3-Phasen-Progression),
  `updateHandleDrag_scrollWithoutPointerMove_isIdempotentAtMax` (Clamp-Stabilität bei stepCount=64)

---

### Arch-Slice-8 — StretchHandleView-Migration + EdgeScroll-Debug-Panel (abgeschlossen, 14. April 2026)

**Ziel:**
- Letzten verbleibenden `@State`-Akkumulator-Pfad im Handle-/Stretch-Bereich entfernen.
- Debug-Werkzeug für live EdgeScroll-Rampen-Tuning (nur DEBUG-Build).

#### Teil A — StretchHandleView-Migration (Arch-Slice-8)

Neues Session-System:
- `StretchRatioDragSession` — vertikaler Drag für `stepLengthNumerator/Denominator`.
  - `pxPerIndex = 24` (entspricht alter Sensitivity in StretchHandleView).
  - `proposedRatioIndex(totalY:)` — kein Akkumulator, direkter `translation.height`-Wert.
  - `commitCommand(currentNum:currentDen:)` → `.setRatio(...)`.
- `StretchCountDragSession` — vertikaler Drag für `stepCount`.
  - `pxPerStep = 18` (entspricht alter `stepSensitivity`).
  - `proposedStepCount(totalY:)` — kein Akkumulator.
  - `commitCommand(currentStepCount:)` → `.setStepCount(...)`.

Neue `ActiveSession`-Fälle:
- `.stretchRatioDrag(StretchRatioDragSession)` — Arch-Slice-8
- `.stretchCountDrag(StretchCountDragSession)` — Arch-Slice-8

Neue IC-Methoden (8 insgesamt, gleiches Qualitäts-Pattern wie Slices 1–7):
- `beginStretchRatioDrag(track:)` / `updateStretchRatioDrag(totalY:track:)` /
  `commitStretchRatioDrag(track:undoManager:)` / `cancelStretchRatioDrag(track:)`
- `beginStretchCountDrag(track:)` / `updateStretchCountDrag(totalY:track:)` /
  `commitStretchCountDrag(track:undoManager:)` / `cancelStretchCountDrag(track:)`

Kein neuer `ModelCommand` nötig: `.setRatio(...)` und `.setStepCount(...)` sind bereits vorhanden.

StretchHandleView nach Migration:
- Entfernt: `@State var dragStartY`, `dragBaseIndex`, `isRatioDragging` (Akkumulator),
  `stepStartY`, `stepBase`, `ratioUndoSnapshot`, `stepCountUndoSnapshot`, `stepSensitivity`.
- Behalten: `@State var isRatioDragging: Bool` (rein visuelles Rendering-Flag),
  `@State var isCountDragging: Bool` (Session-Guard), `@State var showRatioPopover`.
- `@EnvironmentObject var interactionController: InteractionController` hinzugefügt.
- Kein direktes `track.stepCount`-Schreiben, kein `track.stepLengthNumerator`-Schreiben,
  kein `undoManager?.registerUndo`.

#### Teil B — EdgeScroll-Debug-Panel (Arch-Slice-8)

Neue Datei `Engine/EdgeScrollDebugConfig.swift` (nur `#if DEBUG`):
- Singleton `EdgeScrollDebugConfig` mit `@Published`-Parametern:
  `leftZoneWidth`, `rightZoneWidth`, `maxVelocity`, `leftInset`, `rightInset`.
- Live-Readback-Felder: `livePointerX`, `liveVelocity`, `liveViewWidth`.
- Nullkosten in RELEASE (gesamte Klasse in `#if DEBUG`).

`EdgeScrollVelocity.velocity(...)` — API-Erweiterung:
- Parameter `zoneWidth: CGFloat` → `leftZoneWidth: CGFloat, rightZoneWidth: CGFloat`.
- Defaultwerte beibehalten — alle bestehenden Call-Sites ohne Named-Args bleiben unverändert.
- Ermöglicht asymmetrische Zonen (z.B. größere Linkszone wenn linker Header-Bereich endet früher).

`InteractionController.edgeScrollTick()` — DEBUG-Wiring:
- In DEBUG: liest `EdgeScrollDebugConfig.shared.leftZoneWidth/rightZoneWidth/maxVelocity`,
  schreibt `livePointerX`, `liveVelocity`, `liveViewWidth` zurück.
- In RELEASE: unveränderte Default-Params.

`HandleNSView.updateEdgeScrollVelocity()` — DEBUG-Wiring:
- Identisches `#if DEBUG`-Muster wie IC.

Neue Datei `Views/EdgeScrollDebugPanel.swift` (nur `#if DEBUG`):
- Kollabierbare SwiftUI-HUD, `.overlay(alignment: .topTrailing)` in `MainView`.
- Slider für alle 5 Parameter + Live-Readback + Reset-Button.
- Zeigt effektive Viewport-Zonen (`Dead L`, `Dead R`).
- Schreibt NUR in `EdgeScrollDebugConfig.shared` — kein eigener Scroll-Code.

**Invarianten gewahrt:**
- Modal-Invariante: `beginStretch*` no-ops wenn `_session != nil`.
- Single Scroll-Write-Authority: `ViewportController.scroll(by:)` nach wie vor einziger Pfad.
- Session-Guard: `syncFromScrollbar` blockt während Stretch-Session.
- Debug-Panel hat keine Produktionsarchitektur-Abhängigkeiten.

#### Tests (Arch-Slice-8)

`InteractionArchitectureTests.swift` — 170 Tests total (+25 gegenüber Slice-7):
- `StretchRatioDragSessionTests` (7): proposedRatioIndex, Grenzen, pxPerIndex, commitCommand
- `StretchCountDragSessionTests` (7): proposedStepCount, Grenzen, pxPerStep, commitCommand
- `InteractionControllerStretchTests` (11): begin/update/commit/cancel für Ratio + Count, Modal-Invariante, Session-Guard

**EdgeScroll-Tuning — Default-Werte (abgeschlossen nach Slice-8):**

Gemessen gegen das tatsächliche Layout (trackHeaderWidth=224px, stepSlot=58px,
StepGridView geo.size.width ≈ 575px bei 920px Fensterbreite):

| Parameter | Alt | Neu | Begründung |
|---|---|---|---|
| `defaultZoneWidth` | 80 px | **120 px** | ≈ 2,1 Step-Slots Vorlauf; Scroll startet ~2 Steps vor dem Rand |
| `defaultMaxVelocity` | 14 px/frame | **10 px/frame** | 600 px/s; überquert Grid in ~1 s; 14 war 0,68 s → zu ruckartig |

Nebeneffekt HandleNSView (by design):
- Left-Zone 120px liegt vollständig im 224px-Track-Header → linker Auto-Scroll
  während Handle-Drag **natürlich deaktiviert** (kein Zurückziehen nötig).
- Right-Zone 120px startet 120px vor dem Fensterrand → genug Vorlauf für flüssige
  Expansion ohne den Rand zu erreichen.

Smoothstep-Profil bei zone=120, maxV=10:
- 0px vom Rand → 10.0 px/frame (Maximum)
- 30px → 8.44 (flüssig)
- 60px (≈ 1 Step) → 5.0 (sanft)
- 100px → 0.74 (kaum spürbar)
- 120px → 0 (Rampen-Ende)

**Hinweis:** Die Tuning-Werte (defaultZoneWidth=120, defaultMaxVelocity=10) wurden in Arch-Slice-9 auf 300 px / 20 px/frame angehoben und mit `leftInset`/`rightInset` ergänzt.

**Noch ausstehend (nach Slice-9):**
- Cursor-/Modifier-Feedback für Stretch-Handle.
- Produktions-UI für Scroll-Tuning-Parameter.

---

### Arch-Slice-7 — AutoScroll-Rampe + Handle-Geometrie (abgeschlossen, 13. April 2026)

**Ziel:** Siebter vertikaler Schnitt — zwei strukturelle Fixes in einem Slice:
1. Weiche Auto-Scroll-Rampe (Smoothstep) vor dem Viewport-Rand
2. Geometrisch korrekte Handle-Mathematik (Handle folgt Pointer pixelgenau)

Kein neuer Parallelpfad. Kein Bastelcode. Alles in der bestehenden Architektur.

#### Teil A — Auto-Scroll-Rampe

**Problem:** `EdgeAutoScroller` (Timer in View/Coordinator) konnte während SwiftUI-
Renderpässen feuern → "Publishing changes from within view updates". Lineare Rampe
mit hartem Einsatz am Rand.

**Lösung:**

| Datei | Änderung |
|-------|----------|
| `Engine/EdgeScrollVelocity.swift` | **Neu** — Pure Funktion: `velocity(pointerX:viewWidth:) → CGFloat`. Smoothstep-Kurve, konfigurierbare Zone (80 px) + Max (14 px/Frame). Keine Abhängigkeiten, vollständig testbar. |
| `Engine/InteractionController.swift` | IC besitzt `Timer` (60 Hz); `updateEdgeScrollPointer(x:viewWidth:)` startet/aktualisiert; `endEdgeScroll()` stoppt. Timer-Callback: `DispatchQueue.main.async` → Scroll außerhalb SwiftUI-Render-Phase. Alle Session-End-Pfade rufen `endEdgeScroll()`. |
| `Views/StepGridView.swift` | `grid.autoScroller.run/stop(...)` → `IC.updateEdgeScrollPointer(x:viewWidth:)` + `IC.endEdgeScroll()`. View hat keinen Timing-Code mehr. |
| `Views/StepGridCoordinator.swift` | `var autoScroller = EdgeAutoScroller()` entfernt. |
| `Views/EdgeAutoScroller.swift` | Tombstone — Klasse gelöscht, Erklärung warum. |
| `Views/CornerDotHandle.swift` | `HandleNSView.updateEdgeScrollVelocity` ersetzt hardcoded lineare Formel durch `EdgeScrollVelocity.velocity(pointerX:viewWidth:)`. HandleNSView-eigener Timer bleibt (routes korrekt durch `applyEdgeScroll → VC.scroll(by:)`). |

**Scroll-Kurve:**
```
t = clamp((zone − distance) / zone, 0, 1)   // distance = Abstand zum nächsten Rand
v = maxVelocity × t² × (3 − 2t)              // Smoothstep
```
Parameter: zone = 80 px, max = 14 px/Frame @ 60 Hz ≈ 840 px/s.

**Warum `DispatchQueue.main.async` in Timer-Callback:**
Der Timer feuert auf dem Main-RunLoop. SwiftUI prozessiert Renders ebenfalls auf
dem Main-Thread. Ohne `async` kann ein Timer-Tick mitten in einem SwiftUI-Render
landen → Warning. Mit `async` wird der Scroll-Write in der nächsten RunLoop-Iteration
ausgeführt — garantiert außerhalb des aktuellen Render-Passes.

#### Teil B — Handle-Geometrie

**Problem:** Mauszeiger "verliert" den Handle während Auto-Scroll.

**Ursache (exakt):**

```
// Ohne Scroll-Kompensation:
handleScreenX = proposedStep × pxPerStep − S_t
             = snapshotStep × pxPerStep + translationX − S_t
             = H_screen_0 + translationX − ΔS   ← Drift = ΔS
```

Der Handle fällt um exakt `ΔS` (den Scroll-Delta seit Drag-Beginn) hinter den Pointer zurück.

**Lösung — Content-Space-Displacement:**

```swift
// In HandleDragSession / RatioDragSession:
contentDisplacement = translationX + (currentScrollOffset − scrollOffsetAtStart)

// Führt zu:
handleScreenX = proposedStep × pxPerStep − currentScrollOffset
             ≈ H_screen_0 + translationX   // ΔS kürzt sich vollständig heraus
```

| Datei | Änderung |
|-------|----------|
| `Engine/ActiveSession.swift` | `HandleDragSession`: `accumulator` entfernt; `scrollOffsetAtStart: CGFloat` hinzugefügt; `proposedStepCount()` → `proposedStepCount(translationX:currentScrollOffset:)` (gibt `contentDisplacement` weiter). `liveCommand()` entfernt — IC baut Command direkt. Gleiche Änderungen in `RatioDragSession`. |
| `Engine/InteractionController.swift` | `beginHandleDrag/beginRatioDrag`: übergibt `scrollOffsetAtStart: viewportController.scrollState.hScrollOffset` an Session. `updateHandleDrag/updateRatioDrag`: liest `currentScrollOffset` aus VC, übergibt an Session, baut `ModelCommand` direkt (kein `session.liveCommand()`). `_session` wird in Update-Pfad nicht mehr mutiert (kein Accumulator). |

**Aus den Sessions entfernt:**

| Was | War wo | Warum weg |
|-----|--------|-----------|
| `accumulator: CGFloat` | `HandleDragSession` + `RatioDragSession` | Ersetzt durch direkte `translationX`-Übergabe (DragGesture liefert total, nicht delta) |
| `liveCommand() -> ModelCommand` | Beide Sessions | IC baut Command direkt; Session bleibt pure computation ohne Command-Wissen |
| `proposedRatio: (num:den:)` | `RatioDragSession` | Parameterlos nicht mehr möglich; IC nutzt `proposedRatio(translationX:currentScrollOffset:)` |

**Kein Accumulator mehr — warum korrekt:**
SwiftUI `DragGesture` liefert `value.translation.width` als **Gesamt-Delta vom Drag-Start**
(nicht Inkrement). Der IC hat diesen Wert schon als `totalX` übergeben. Das Akkumulieren
in der Session war eine Redundanz und ein Drift-Risiko bei Floating-Point.

#### Tests (Arch-Slice-7)

`InteractionArchitectureTests.swift` — 145 Tests total at Slice-7 (+27 gegenüber Slice-6):
- `HandleDragSessionTests` (11): vorher 9 mit `accumulator`; jetzt 11 mit `translationX/currentScrollOffset`; 3 neue Scroll-Kompensations-Tests
- `RatioDragSessionTests` (7): alle auf neue Signatur umgestellt; 2 neue Scroll-Kompensations-Tests
- `EdgeScrollVelocityTests` (9): Mitte→0, Zonengrenze→0, Randwerte, Vorzeichen, max nicht überschritten, Smoothstep-Midpoint, Monotonie, Custom-Parameter, Degenerate-Inputs

**Noch im alten Pfad (ausstehend):**
- Pinch-Zoom

---

### Arch-Slice-6 — Trackpad / Scrollbar-Bridge (abgeschlossen, 13. April 2026)

**Ziel:** Sechster vertikaler Schnitt — alle direkten Schreibzugriffe auf
`scrollState.hScrollOffset` aus Views entfernt. `ViewportController` ist nun die
**einzige legitime Scroll-Schreib-Autorität** der gesamten App.

**Eingeführt / geändert:**

| Datei | Änderung |
|-------|----------|
| `Engine/ViewportController.swift` | `maxScrollOffset: CGFloat` (Default: `.greatestFiniteMagnitude`); `isSyncingScrollbar: Bool` (internal); `scrollTrackpad(delta:)` — macOS-Vorzeichen-Konvention + Clamp; `syncFromScrollbar(_:)` — Session-Guard + Re-Entranz-Guard + Clamp |
| `Views/MainView.swift` | Trackpad-Handler: `viewportController.scrollTrackpad(delta: dx)` statt direktem `scrollState`-Schreiben; `maxScrollOffset` nach jeder Trackpad-Event + `.onChange(of: laneContentWidth)` aktualisiert; `GlobalHScrollbar` hat kein `scrollState`-EnvironmentObject mehr; `NativeHScrollbar` hat kein `@Binding var offset` + kein `isHandleDragging` mehr — verwendet `viewportController` direkt |

**Drei Schreib-Pfade (alle in ViewportController):**

| Pfad | API | Triggerort |
|------|-----|-----------|
| Interaktions-Edge-Scroll | `scroll(by:)` | `IC.applyEdgeScroll` → Handle / Rubber-Band / Pitch-Drag |
| Zwei-Finger-Trackpad | `scrollTrackpad(delta:)` | `NSEvent`-Monitor in `MainView.onAppear` |
| Scrollbar-Thumb-Drag | `syncFromScrollbar(_:)` | `NativeHScrollbar.Coordinator.boundsChanged` |

**Re-Entranz-Loop (gelöst durch `isSyncingScrollbar`):**

```
VC writes hScrollOffset
  → SwiftUI updateNSView fires
    → sets vc.isSyncingScrollbar = true
    → sv.contentView.scroll(to:)   ← fires boundsChanged synchronously
      → Coordinator.boundsChanged calls vc.syncFromScrollbar(x)
        → guard !isSyncingScrollbar → return  ← loop stopped
    → sets vc.isSyncingScrollbar = false
```

**Session-Guard in `syncFromScrollbar`:**
Während `vc.sessionActive == true` (Handle-Drag, Rubber-Band, etc.) schreibt
`syncFromScrollbar` niemals — verhindert, dass der NSScrollView-Thumb während
einer Handle-Drag-Session eine veraltete Position zurückschreibt.

**`NativeHScrollbar.Coordinator` — vereinfacht:**

| Vorher | Nachher |
|--------|---------|
| `var offset: Binding<CGFloat>` | entfernt |
| `var isSyncing = false` | entfernt — lebt in `ViewportController.isSyncingScrollbar` |
| `var isHandleDragging = false` | entfernt — lebt in `ViewportController.sessionActive` |
| `offset.wrappedValue = x` in `boundsChanged` | `viewportController.syncFromScrollbar(x)` |

**Kein direktes `scrollState.hScrollOffset`-Schreiben mehr:**
Alle drei Pfade laufen durch `ViewportController`. Views sind reine Leser von
`scrollState.hScrollOffset` (via `@EnvironmentObject var scrollState`).

**Tests:** `InteractionArchitectureTests.swift` — 118 Tests total (+10 gegenüber Slice-5):
- `ViewportControllerScrollBridgeTests` (10): scrollTrackpad pos/neg, Clamp oben/unten/exakt, scrollBy Clamp, maxScrollOffset Default unklamped, syncFromScrollbar schreibt/Clamp low+high, Session-Guard, Re-Entranz-Guard, Flag-Reset, erlaubt nach Session-Ende, Runtime-Update clamps nachträglich

**Noch im alten Pfad (ausstehend):**
- Pinch-Zoom

---

### Arch-Slice-4+5 — Pitch-Drag / Step-Swap (abgeschlossen, 13. April 2026)

**Ziel:** Vierter und fünfter vertikaler Schnitt — in einer gemeinsamen Session.
Nach diesen Slices läuft der **gesamte interaktive StepGrid-Kern** vollständig über
die neue Interaktionsarchitektur. Kein alter Interaktionspfad mehr aktiv.

**Eingeführt / erweitert:**

| Datei | Änderung |
|-------|----------|
| `Engine/ActiveSession.swift` | `PitchDragSession` + `StepSwapSession` (Value Types) neu; `StepSwapUpdate` + `StepSwapPhase` neu; `ActiveSession` um `.pitchDrag` + `.stepSwap` erweitert |
| `Engine/ModelCommand.swift` | `.setPitchNotes(trackID:stepIndex:oldNotes:newNotes:)` + `.setSteps(trackID:oldSteps:newSteps:actionName:)` neu; `undoActionName` für beide Cases |
| `Engine/ModelWriter.swift` | `setPitchNotes`-Case (setzt notes, aktiviert Step, optionales Undo); `setSteps`-Case (ersetzt volle Steps-Array, optionales Undo) |
| `Engine/InteractionController.swift` | `@Published stepSwapUpdate: StepSwapUpdate?`; `beginPitchDrag`, `updatePitchDrag(→[Int]?)`, `commitPitchDrag`, `cancelPitchDrag`; `beginStepSwap`, `updateStepSwap`, `commitStepSwap`, `cancelStepSwap`; `publishStepSwapUpdate` helper |
| `Views/StepGridCoordinator.swift` | Alle alten Pitch-/Swap-Felder entfernt; `icStepSwapSink` + erweitertes `connectInteractionController` |
| `Views/StepGridView.swift` | `simultaneousGesture`-Block vollständig ersetzt; `lang`/`s` entfernt (nicht mehr referenziert) |

**Pitch-Drag — was jetzt über neue Architektur läuft:**
- `onChanged` (erste Bewegung, dy > dx) → `IC.beginPitchDrag(track:stepIndex:)` — Snapshot in Session
- `onChanged` (folgende Events, `.pitchDrag` aktiv) → `IC.updatePitchDrag(totalY:track:)` → Returns `[Int]?` für MIDI-Vorschau
- Semitone-Dedup: `lastAppliedSemitones` in Session; IC gibt nil zurück wenn kein neuer Halbton
- MIDI-Vorschau: View ruft `engine.previewPlay` wenn IC `[Int]` zurückgibt (kein engine-Zugriff aus IC)
- `onEnded` → `engine.stopPreview()` + `IC.commitPitchDrag(track:undoManager:)` → ein Undo-Eintrag (`.setSteps` mit Snapshot)
- Cancel: `IC.cancelPitchDrag(track:)` → `ModelWriter.apply(.setSteps(old:current, new:snapshot))` — stellt exakt den Zustand vor Drag-Start wieder her

**Step-Swap — was jetzt über neue Architektur läuft:**
- `onChanged` (erste Bewegung, dx ≥ dy) → `IC.beginStepSwap(track:sourceIndex:stepWidth:)` — Snapshot in Session, Model wird NICHT mutiert
- `onChanged` (folgende Events, `.stepSwap` aktiv) → `IC.updateStepSwap(translationX:track:)` → aktualisiert `session.targetIndex`, publiziert `stepSwapUpdate`
- Render-Hints: `StepGridCoordinator.icStepSwapSink` empfängt Update, schreibt `dragSourceIndex`/`dragTargetIndex` → Step-Button-Overlay bleibt unverändert
- `onEnded` → `IC.commitStepSwap(track:isCopy:undoManager:)` → `session.commitCommand(isCopy:)` → `.setSteps` mit Snapshot (einziger Undo-Eintrag)
- Source == Target: automatisches No-Op in IC, kein Undo-Eintrag
- Cancel: `IC.cancelStepSwap()` — kein Model-Restore nötig (Model war nie mutiert)

**Aus dem alten Pfad entfernt:**

| Was | War wo | Lebt jetzt |
|-----|--------|-----------|
| `isPitchDrag: Bool` | `StepGridCoordinator` | `IC.activeSession == .pitchDrag(...)` |
| `pitchDragStepIndex: Int?` | `StepGridCoordinator` | `PitchDragSession.stepIndex` |
| `pitchStepsSnapshot: [Step]?` | `StepGridCoordinator` | `PitchDragSession.stepsSnapshot` |
| `pitchDragBaseNotes: [Int]?` | `StepGridCoordinator` | `PitchDragSession.baseNotes` (computed) |
| `pitchDragLastSemis: Int?` | `StepGridCoordinator` | `PitchDragSession.lastAppliedSemitones` |
| Direkte `track.steps = steps`-Mutation im `onChanged` | `StepGridView` gesture | `ModelWriter.apply(.setPitchNotes)` |
| Direkte `undoManager.registerUndo` im `onEnded` | `StepGridView` gesture | `ModelWriter.apply(.setSteps, undoManager:)` |
| `grid.dragSourceIndex = i` direkte View-Mutation | `StepGridView` gesture | `IC.$stepSwapUpdate` → `icStepSwapSink` → `coordinator.dragSourceIndex` |
| `grid.dragTargetIndex = …` direkte View-Mutation | `StepGridView` gesture | `IC.$stepSwapUpdate` → `icStepSwapSink` → `coordinator.dragTargetIndex` |
| `s.undoPitchDrag`, `s.undoMoveStep` (lokalisierte Undo-Namen in Gesture) | `StepGridView` | `ModelCommand.undoActionName` ("Pitch Drag", "Move Step", "Copy Step") |
| `@AppStorage("appLanguage") lang` + `var s: Str` | `StepGridView` | entfernt (kein `s.*`-Aufruf mehr in der View) |

**Kein Parallelpfad:** Die alten Felder (`isPitchDrag`, `pitchDrag*`, direkte `dragSourceIndex`/`dragTargetIndex`-Mutationen) wurden vollständig gelöscht. Es gibt keinen Hybrid-Zustand.

**Tests:** `InteractionArchitectureTests.swift` — 108 Tests total (+40 gegenüber Slice-3):
- `PitchDragSessionTests` (9): semitones zero/up/down, proposedNotes shift/clamp/chord, Snapshot-Immutabilität, lastAppliedSemitones nil
- `StepSwapSessionTests` (9): proposedTargetIndex no-op/right/left/clamp, stepCount, commitCommand swap/copy/snapshot-immutable
- `ModelWriterPitchSwapTests` (6): setPitchNotes anwenden/aktivieren/active-bleibt, setSteps ersetzen/undo/actionName
- `InteractionControllerPitchDragTests` (11): begin/snapshot, update anwenden/dedup/aktivieren, commit clearsSession/keepsChange, cancel restores, modal-Invariante (2×), neue Session nach commit
- `InteractionControllerStepSwapTests` (13): begin/snapshot, updateTarget/keinModelChange/publishesUpdate, commit swap/copy/noOp, cancel keinModelChange/publishesCancelled, modal-Invariante (2×), neue Session nach commit

**Noch im alten Pfad (ausstehend):**
- Pinch-Zoom

---

### Arch-Slice-3 — RubberBand / Selection (abgeschlossen, 13. April 2026)

**Ziel:** Dritter vertikaler Schnitt — Rubber-Band-Selektion läuft vollständig
über die neue Interaktionsarchitektur. Koordinatenmodell vereinheitlicht auf
reinen Content-Space. `engine.activeSelectionTrack` entfernt. Alle Zustandsmutationen
aus den Views entfernt; Views lesen ausschließlich IC- und Koordinator-State.

**Neu eingeführt / erweitert:**

| Datei | Änderung |
|-------|----------|
| `Engine/ActiveSession.swift` | `RubberBandSession` (Value Type): `anchorContentX`, `currentContentX`, `currentScreenX`, `stepWidth`, `stepCount`; `selectedSteps() -> Set<Int>` (pure Content-Space-Berechnung); `RubberBandPhase` enum (`.active / .committed / .cancelled`); `RubberBandUpdate` struct; `ActiveSession` um `.rubberBand(RubberBandSession)` erweitert |
| `Engine/ViewportController.swift` | `scrollState`-Property von `private let` auf `let` (internal) — IC kann jetzt auf `scrollState.$hScrollOffset` subscriben |
| `Engine/InteractionController.swift` | `@Published private(set) var rubberBandUpdate`; `setupScrollSync()` in `init`; `handleScrollOffsetChange(_:)`; `beginRubberBand`, `updateRubberBand`, `commitRubberBand`, `cancelRubberBand`; `publishRubberBandUpdate(from:phase:)` |
| `Views/StepGridCoordinator.swift` | `rubberAnchorContentX / rubberCurrentContentX: CGFloat?` (Content-Space, Render-State); `icSink: AnyCancellable?`; `connectInteractionController(_:track:)` — subscribt auf `IC.$rubberBandUpdate`, schreibt Overlay-Koordinaten + `selectedSteps` |
| `Views/StepGridView.swift` | Geste routet durch `IC.beginRubberBand/updateRubberBand`; Overlay rendert aus Content-Space-Koordinaten; `EdgeAutoScroller`-Callback routet via `IC.applyEdgeScroll`; `onAppear` verbindet Koordinator mit IC |
| `Views/EdgeAutoScroller.swift` | API-Änderung: `run(velocity:onScroll:)` statt `run(velocity:scrollState:engine:)`; kein direkter `scrollState`-Zugriff mehr |
| `Views/TrackRowView.swift` | `.onChange(of: engine.activeSelectionTrack)` entfernt (Tombstone-Kommentar) |
| `Engine/SequencerEngine.swift` | `@Published var activeSelectionTrack: Int` entfernt (Tombstone-Kommentar) |

**Koordinatenmodell (Arch-Slice-3):**

Vor Slice-3 war das Modell gemischt:
- `rubberStart` (in `StepGridCoordinator`): Content-Space (= screenX + scrollOffset)
- `rubberEnd` (in `StepGridCoordinator`): Screen-Space (= value.location.x)

Resultat: `updateRubberSelection()` musste `scrollOffset` als korrigierenden Summanden
übergeben, da die beiden Endpunkte in unterschiedlichen Räumen lagen.

Ab Slice-3 ist **alles Content-Space**:
- `RubberBandSession.anchorContentX` = `startLocation.x + hScrollOffset`
- `RubberBandSession.currentContentX` = `location.x + hScrollOffset`
- `currentScreenX` wird nur als Side-Channel für Scroll-Sync gespeichert:
  Bei Auto-Scroll ohne neue Pointer-Bewegung: `currentContentX = currentScreenX + newOffset`
- Overlay konvertiert erst beim Rendern zurück nach Screen: `anchorContent − hScrollOffset`

**Scroll-Sync — Ort der Berechnung verschoben:**

Alt: `StepGridCoordinator.connectScrollState()` subscribte auf `scrollState.$hScrollOffset`
und rief `updateRubberSelection()` lokal auf.

Neu: `InteractionController.setupScrollSync()` subscribt intern; `handleScrollOffsetChange(_:)`
recomputed `currentContentX` und publisht ein neues `RubberBandUpdate`. Alle N Koordinatoren
empfangen das Update, nur der eine aktive Track re-rendert (sein Overlay + Selektion).

**Multi-Track Selektionsclearing — ohne `engine.activeSelectionTrack`:**

Alt: `engine.activeSelectionTrack = trackIndex` (in StepGridView); `TrackRowView.onChange`
cleared `grid.selectedSteps` wenn `activeSelectionTrack != trackIndex`.

Neu: `connectInteractionController`-Sink prüft `upd.trackID != track.id` → löscht
`selectedSteps` eigenständig. Kein globaler Engine-State nötig.

**`EdgeAutoScroller` — entkoppelt:**
```swift
// Alt:
autoScroller.run(velocity: speed, scrollState: scrollState, engine: engine)

// Neu:
grid.autoScroller.run(velocity: speed) { [weak interactionController] v in
    interactionController?.applyEdgeScroll(velocity: v)
}
```

**Rubber-Band-Guard vereinfacht (Arch-Slice-2+3):**
```swift
// Arch-Slice-2 vereinfacht auf:
guard !interactionController.isSessionActive else { return }

// Arch-Slice-3 ersetzt durch differenzierten Check:
if case .rubberBand = interactionController.activeSession {
    // laufenden Rubber-Band updaten
} else if interactionController.activeSession == nil {
    // neuen Rubber-Band starten
}
// Handle-Session aktiv → ignorieren (modal-Invariante)
```

**Tests:** `InteractionArchitectureTests.swift` — 68 Tests total (+23 gegenüber Slice-2):
- `RubberBandSessionTests` (10): zero-width, L→R + R→L identisch, clamp low/high, single step, alle Steps, Idempotenz, Anker-Immutabilität, zero stepWidth (kein Crash)
- `InteractionControllerRubberBandTests` (13): begin, erstes update, update bewegt position, Selektion korrekt, commit, cancel, modale Invariante beide Richtungen, viewport lock, edge scroll, neue Session nach commit, committed behält Selektion, cancel no-op ohne Session

---

### Arch-Slice-2 — Ratio Handle (abgeschlossen, 13. April 2026)

**Ziel:** Zweiter vertikaler Schnitt — der Ratio-Handle-Pfad läuft vollständig
über die neue Interaktionsarchitektur. Danach haben beide Corner-Handles dieselbe
Struktur; `CornerHandlesView` hat keine `@Binding`-Parameter mehr.

**Neu eingeführt / erweitert:**

| Datei | Änderung |
|-------|----------|
| `Engine/ActiveSession.swift` | `RatioDragSession` (Value Type) neu; `HandleParameter`-Enum entfernt (war nur `stepCount`); `ActiveSession` um `.ratioDrag(RatioDragSession)` erweitert |
| `Engine/HandleDragLogic.swift` | `ratioIndex(totalX:contentUnit:baseRatioIndex:ratios:)` — pure Funktion, testbar ohne SwiftUI/AppKit |
| `Engine/ModelCommand.swift` | `.setRatio(trackID:oldNum:oldDen:newNum:newDen:)` neu |
| `Engine/ModelWriter.swift` | `setRatio`-Case in `apply(_:to:undoManager:)` |
| `Engine/InteractionController.swift` | `beginRatioDrag`, `updateRatioDrag`, `commitRatioDrag`, `cancelRatioDrag` neu |

**Ratio-Handle — was jetzt über neue Architektur läuft:**
- `onStart` → `IC.beginRatioDrag(track:contentUnit:baseRatioIndex:)` — Snapshot + baseIndex in `RatioDragSession`
- `onDrag` → `IC.updateRatioDrag(totalX:track:)` — nächstgelegener Ratio-Index via `HandleDragLogic.ratioIndex`
- `onEnd` → `IC.commitRatioDrag(track:undoManager:)` — ein Undo-Eintrag für den vollständigen Drag-Bereich
- Edge-Scroll → `IC.applyEdgeScroll(velocity:)` — identisch zum Count Handle; kein eigener Code

**Aus dem alten Ratio-Handle-Pfad entfernt:**

| Was | War wo | Lebt jetzt |
|-----|--------|-----------|
| `ratioHandleSnapshot` | `StepGridCoordinator` + `@Binding CornerHandlesView` | `RatioDragSession.snapshotNumerator/Denominator` |
| `ratioHandleBaseIndex` | `StepGridCoordinator` + `@Binding CornerHandlesView` | `RatioDragSession.baseRatioIndex` |
| `isHandleDragging` | `StepGridCoordinator` + `@Binding CornerHandlesView` | `ViewportController.sessionActive` / `IC.isSessionActive` |
| Direkte `scrollState.isAnyHandleDragging` Mutation | `CornerHandlesView.onStart/End` | `ViewportController.beginSession()` / `endSession()` |
| Direkte `scrollState.hScrollOffset +=` für Edge-Scroll | `CornerHandlesView.onEdgeScroll` | `ViewportController.scroll(by:)` |
| Direktes `track.stepLengthNumerator/Denominator` Schreiben | `CornerHandlesView.onDrag/End` | `ModelWriter.apply(.setRatio…)` |

**Rubber-Band-Guard vereinfacht:**
`StepGridView` prüft jetzt nur noch einen Guard:
```swift
guard !interactionController.isSessionActive else { return }
```
(Vorher: `!grid.isHandleDragging` für Ratio + `!interactionController.isSessionActive` für Count.)

**`CornerHandlesView` — keine Bindings mehr:**
```swift
// Vorher:
CornerHandlesView(
    track:                track,
    accentColor:          accentColor,
    stepWidthSize:        ...,
    stepDisplaySize:      ...,
    isHandleDragging:     $grid.isHandleDragging,
    ratioHandleSnapshot:  $grid.ratioHandleSnapshot,
    ratioHandleBaseIndex: $grid.ratioHandleBaseIndex
)

// Nachher (Arch-Slice-2):
CornerHandlesView(
    track:           track,
    accentColor:     accentColor,
    stepWidthSize:   ...,
    stepDisplaySize: ...
)
```

**Tests:** `InteractionArchitectureTests.swift` — 45 Tests total:
- `HandleDragSessionTests` (9): unverändert
- `HandleDragLogicRatioTests` (5): ratioIndex — zero/max/min/idempotency/nonNeutralBase
- `RatioDragSessionTests` (7): proposedRatioIndex, Snapshot-Immutabilität, Idempotenz, Command-Produktion
- `ViewportControllerTests` (5): unverändert
- `ModelWriterTests` (6): setStepCount (3) + setRatio (3)
- `InteractionControllerTests` (14): inkl. modal-invariant für Ratio, begin/update/commit/cancel Ratio-Lifecycle, EdgeScroll während Ratio-Drag

**Noch im alten Pfad (ausstehend, zum Zeitpunkt des Slice):**
- Trackpad/Scrollbar-Bridge → abgeschlossen in Arch-Slice-6

---

### Arch-Slice-1 — Count Handle (abgeschlossen, 12. April 2026)

**Ziel:** Erster vertikaler Schnitt durch die neue Interaktionsarchitektur.
Der Count-Handle-Pfad läuft vollständig über das neue System.

**Neu eingeführt:**

| Datei | Zuständigkeit |
|-------|---------------|
| `Engine/ViewportController.swift` | Einziger legitimer Scroll-Schreiber für Interaktionscode; `beginSession()` / `endSession()` für Session-Lock |
| `Engine/ActiveSession.swift` | `HandleDragSession` (Value Type), `ActiveSession` Enum |
| `Engine/ModelCommand.swift` | `ModelCommand` Enum — trägt old+new für Undo; `setStepCount` als erster Case |
| `Engine/ModelWriter.swift` | Kanonischer Mutations-Pfad für user-initiierte, undo-fähige Edits (Drag, Step-Toggle, Ratio); Undo-Registrierung hier. Nicht der einzige Mutationspfad — siehe Mutations-Invariante unten. |
| `Engine/InteractionController.swift` | Globale Interaction State Machine; modale Invariante (max. eine Session gleichzeitig) |

**Kritischer Fix (nach Slice-1):**
`@Published var activeSession` → Crash durch O(drag_events × N_lanes) SwiftUI-Re-Renders.
Gelöst: `_session: ActiveSession?` ist **nicht** `@Published`; nur `isSessionActive: Bool` ist `@Published`.
Ergebnis: Maximal 2 SwiftUI-Updates pro Drag (Begin + Commit/Cancel) statt 30.000+/s.

---

## Mutations-Invariante (TrackData)

**Regel:** Jede Mutation an einem `TrackData`-Feld, die SwiftUI-Reaktion oder
eine Snapshot-Aktualisierung erfordert, **muss** von `td.changed.send()` gefolgt werden.

Es gibt zwei legitime Mutationspfade:

### (A) ModelWriter — kanonischer Pfad

Für alle user-initiierten, undo-fähigen Edits (Drag-Interaktionen, Step-Edits,
Ratio-/StepCount-Änderungen). `ModelWriter` garantiert `changed.send()` nach
jeder Mutation strukturell — auch in Undo-Closures.

**Neuer Interaktions-Code und Lane-Code soll diesen Pfad verwenden.**

### (B) Direktpfad — zulässig für engine-interne, undo-freie Mutationen

| Stelle | Pfad |
|--------|------|
| `handleIncomingCC()` | MIDI-Remote-Control: Mute per CC |
| `handleLearnNoteOn()` | MIDI-Learn: Note in Step eintragen |
| `randomize(track:)` | Zufalls-Befüllung aller Steps |
| `pasteToCurrentPattern()` | Pattern-Paste aus Clipboard |
| `TrackViewModel`-Setter | cc-Label/-Nummer aus Settings-UI |

Direktpfade sind legitim. Sie müssen `td.changed.send()` **selbst aufrufen** —
es gibt keine automatische Garantie wie bei ModelWriter.

### Bewusste Ausnahme: Load-Pfad

`clampToValidRanges()` und der Decoder-`init(from:)` rufen `changed.send()`
**nicht** auf. Das ist korrekt: beide laufen beim Preset-Load, wo ein
anschließendes `publishSnapshot()` in `loadData()` / `newProject()` die
einzige erforderliche Reaktion ist.

---

## Lane-Modell (v1)

**Status:** Verbindlich für alle kommenden Lane-Slices. Diese Festlegung geht
jeder Code-Änderung am Lane-System voraus und darf nicht ohne expliziten
Beschluss revidiert werden.

### 1. Grundentscheidung

Der Sequenzkern wird aus `TrackData` herausgelöst und in ein neues
`LaneData`-Objekt verschoben.

- **`TrackData`** bleibt erhalten als **Container** — musikalisch-organisatorische
  Einheit, Routing-Träger, Besitzer einer Sequenz.
- **`LaneData`** wird der **Sequenzkern** — trägt alles, was die Step-Abfolge
  beschreibt.
- **Beziehung: 1:1.** Genau ein `LaneData` pro `TrackData`, als starke
  non-optionale Referenz (`let lane: LaneData`). Keine Listen, keine
  Mehrfach-Lanes, keine optionalen Lanes.
- **Keine Mehr-Lane-pro-Track-Struktur in diesem Schritt.** Die 1:1-Beziehung
  ist die vollständige Lane-Architektur v1 — nicht eine Übergangsform zu n:1.

### 2. Verantwortlichkeiten

**`TrackData`** (Container):
- Routing: `midiChannel`
- CC-Konfiguration: `cc1Number`, `cc2Number`, `cc1Label`, `cc2Label`,
  `cc1IsMuted`, `cc2IsMuted`
- Mute / Solo: `isMuted`, `isSolo`
- Tonart: `scaleRoot`, `scaleIndex` (und zugehörige Quantisierungs-Helfer)
- Timing-Offset: `timingOffset`
- UI-State: `name`, `isExpanded`
- Persistente Identität: `id: UUID`
- **Hält genau eine `LaneData`.**

**`LaneData`** (Sequenzkern):
- Steps: `steps: [Step]`
- Step-Anzahl: `stepCount`
- Ratio: `stepLengthNumerator`, `stepLengthDenominator`
- Richtung: `direction: PlayDirection`
- Persistente Identität: `id: UUID`
- Alles, was den Ablauf der Sequenz beschreibt.

Die Zuordnung ist fest: Alle Felder, die bei einem Lane-Wechsel mitwechseln
würden (Steps, Ratio, Direction, StepCount), gehören in `LaneData`. Alles,
was unverändert bliebe (Channel, CC-Setup, Mute, Scale, Name), bleibt in
`TrackData`.

### 3. Mutation & Invariante

Die bestehende **`changed.send()`-Invariante** (siehe Abschnitt oben) wird
spiegelbildlich auf `LaneData` übertragen. Beide Typen sind **plain classes
mit `var`-Feldern**, nicht `ObservableObject`. Jeder Typ führt sein eigenes
`PassthroughSubject<Void, Never>` namens `changed`.

**Signal-Regel:**

| Mutation | Signal |
|---|---|
| Container-Feld (Name, Channel, CC-Setup, Mute, Solo, Scale, Offset, Expanded) | `trackData.changed.send()` |
| Sequenz-Feld (Steps, StepCount, Ratio, Direction) | `laneData.changed.send()` |

Container- und Sequenz-Mutationen laufen **unabhängig**. Ein Step-Toggle
feuert ausschließlich `laneData.changed` — das Container-Signal bleibt
still. Ein Channel-Wechsel feuert ausschließlich `trackData.changed`.

**`ModelWriter` ist weiterhin kanonischer Pfad** für alle undo-fähigen,
interaktionsgetriebenen Mutationen. Für sequenzbezogene Commands schreibt
`ModelWriter` auf `LaneData` und ruft `laneData.changed.send()`. Für
container-bezogene Commands (Name, Channel, Mute, …) schreibt er auf
`TrackData` und ruft `trackData.changed.send()`. Die Garantie „Writer ruft
`send()` auch im Undo-Closure" gilt für beide Typen identisch.

Direktpfade (MIDI-Remote-CC, MIDI-Learn, Randomize, Paste, CC-Label-Setter)
bleiben zulässig und müssen — je nach getroffenem Feld — den passenden
`changed.send()` manuell aufrufen. Keine automatische Spiegelung zwischen
den beiden Subjects.

### 4. ViewModel-Strategie

**Entscheidung: Option A — `TrackViewModel` aggregiert `TrackData` + `LaneData`.**

Es gibt **ein** ViewModel pro Track. `TrackViewModel` hält `let data: TrackData`
und — über `data.lane` — implizit auch die `LaneData`. Das ViewModel
subscribed **beide** `changed`-Subjects (Container und Lane) und forwarded
beide an sein eigenes `objectWillChange`.

**Begründung:**
- 1:1-Beziehung: Solange genau eine Lane pro Track existiert, erzeugt ein
  separates `LaneViewModel` ausschließlich Zeremonie ohne Nutzen. Jede View,
  die heute `TrackViewModel` konsumiert, müsste zwei Objekte halten und
  synchronisieren.
- SwiftUI-Invalidierung: Views, die sowohl Container- als auch Sequenz-Felder
  lesen (z.B. `StepGridView` liest `stepCount`, `direction`, `scaleIndex`,
  `midiChannel`), brauchen ein kohärentes `objectWillChange`. Ein einzelnes
  VM liefert das ohne Merge-Logik.
- Kosten der Aggregation: zwei Subscriptions statt einer — vernachlässigbar.
  Invalidierungs-Granularität geht dadurch nicht verloren, da Container- und
  Lane-`changed` unabhängig feuern und die Equatable-Gates (z.B. in
  `StepButtonView`) weiterhin greifen.
- `vmCache` bleibt unverändert (Key = `TrackData.id`), keine zweite
  Cache-Ebene.

Ein separates `LaneViewModel` würde erst sinnvoll, wenn Lanes eigenständig
außerhalb ihres Tracks adressiert werden — das ist durch die Nicht-Ziele
(siehe 6.) ausgeschlossen.

**Lane-Typisierung (ab Lane Slice 3, v1.5.0):** Der Lane-Typ ist explizit.
`LaneData` trägt `let kind: LaneKind` als Pflichtfeld; `LaneSnapshot.kind`
spiegelt diesen Diskriminator in den RT-Pfad. Der Enum `LaneKind` hat heute
genau einen Case (`.step`). Er ist dennoch bereits eingeführt, damit:

- das Persistenzschema ein festes Typ-Tag trägt (`kind` wird ab v1.5.0 immer
  geschrieben und mit `decode` — nicht `decodeIfPresent` — gelesen);
- künftige Lane-Typen den Compiler zwingen, alle Exhaustiveness-Schaltstellen
  zu aktualisieren, statt sich in Default-Zweigen zu verstecken.

**Kein Legacy-Fallback.** Preset-Dateien aus v1.4.0 und älter enthalten kein
`kind`-Feld und schlagen beim Dekodieren bewusst fehl. `lastErrorMessage`
informiert den Benutzer. Alte Dateien werden bei Bedarf manuell konvertiert;
es gibt keinen dauerhaften Altlast-Pfad im Produktcode. Das ist konsistent
zur Lane-Modell-v1-Persistenzregel: keine Version-Tags, keine Format-Auto-
Detection, keine `(try? decode) ?? default`-Fallbacks.

**Exhaustiveness-Anker.** Der erste `switch lane.kind` liegt in
`SequencerEngine.buildPatternSnapshot()`. Dort wird pro Track genau einmal
pro Publish über den Lane-Typ verzweigt. `advanceSteps(tickTime:)` bleibt
bewusst step-only — der Hot-Path bleibt linear. `ModelWriter`, `ModelCommand`,
`InteractionController` und die Views wurden in Slice 3 ausdrücklich nicht
angefasst.

**UI-Dispatch (ab Lane Slice 4, v1.6.0).** Der zweite Exhaustiveness-Anker
sitzt in der View-Schicht: `Views/LaneBodyView.swift` kapselt genau einen
`switch track.lane.kind` und wählt den konkreten Body-View pro Track-Zeile.
Für den heute einzigen Case (`.step`) rendert die Shell `StepGridView`. Damit
ist die Zuordnung „Lane-Typ → View-Body" zum ersten Mal im Code benannt
statt implizit.

Architektonisch trennt Slice 4 die Track-Zeile in zwei Schichten:
- **Track-Rahmen (kind-neutral):** Header links, CC-Panels, Expand-Button,
  Selection-Toolbar — liegen in `TrackRowView` und sind vom Lane-Typ
  unabhängig.
- **Lane-Body (kind-abhängig):** der scrollbare Sequenz-Bereich wird in
  `LaneBodyView` per Kind dispatched. `TrackRowView` ruft den Body
  ausschließlich über diese Shell auf — es gibt keinen zweiten direkten
  `StepGridView`-Aufruf im Projekt.

Invarianten der Shell:
- Exakt ein `switch track.lane.kind` — kein `default`, kein `AnyView`,
  kein Group-Workaround.
- Pass-Through-Parameter identisch zu `StepGridView`; kein eigener State,
  keine Gesten, keine Environment-Objekt-Aufhebungen.
- `StepGridView`, `StepGridCoordinator`, `InteractionController` sind in
  Slice 4 **nicht** angefasst worden. Die Shell fügt ausschließlich eine
  neue Schicht zwischen `TrackRowView` und `StepGridView` ein.

**Interaktions-Dispatch (ab Lane Slice 5, v1.7.0).** Der dritte
Exhaustiveness-Anker sitzt an der Interaktions-Grenze.
`Engine/InteractionController.swift` hält einen privaten Helper
`requireStepLane(_ lane: LaneData)` mit genau einem Switch
`switch lane.kind { case .step: break }` ohne `default`. Jeder step-lane-
spezifische Session-Öffner ruft ihn unmittelbar nach dem modalen
`guard _session == nil else { return }` auf — konkret:
`beginHandleDrag`, `beginRatioDrag`, `beginPitchDrag`, `beginStepSwap`,
`beginStretchRatioDrag`, `beginStretchCountDrag`. Die Gruppe ist unter dem
MARK-Header „Step-Lane Sessions (Lane Slice 5)" sichtbar zusammengefasst.

Semantik heute: der Switch trifft ausschließlich `.step` — es gibt keine
Verhaltensänderung, keine Fehlerpfade, kein Logging. Der Helper dient
ausdrücklich als Compile-Time-Anker.

**CC-Lane Slice 1 (v1.8.0) — Anpassung.** Mit Einführung des zweiten
`LaneKind`-Falls `.cc` ist die Liste step-lane-spezifischer Einstiege
enger geworden: `requireStepLane(_:)` wird nur noch in `beginPitchDrag`
und `beginStepSwap` aufgerufen. Die vier Corner-Handle-Einstiege
(`beginHandleDrag`, `beginRatioDrag`, `beginStretchRatioDrag`,
`beginStretchCountDrag`) arbeiten auf lane-neutralen Feldern
(`stepCount`, `stepLengthNumerator/Denominator`) und funktionieren
deshalb auch für CC-Lanes ohne Guard. In `.cc`-Fällen erzwingt die
`requireStepLane`-Switch-Exhaustiveness einen `preconditionFailure`,
damit ein versehentliches Öffnen einer Step-Lane-Session auf einer
CC-Lane nicht stillschweigend durchläuft.

**Vier Exhaustiveness-Anker (ab CC-Lane Slice 1, v1.8.0).** Der zweite
Lane-Typ brachte einen zusätzlichen Anker auf der UI-Seite:
`TrackSideHeaderView` kind-dispatched den linken Spurkopf. Die vollständige
Liste der Anker ist damit:

1. `buildPatternSnapshot()` — Daten → Snapshot.
2. `advanceSteps()` — RT-Pfad Snapshot → MIDI (CC-Lanes senden `midi.cc`
   statt Note-Pipeline).
3. `LaneBodyView` — UI-Body im Step-Bereich.
4. `TrackSideHeaderView` — linker Spurkopf.
5. `requireStepLane(_:)` — Interaktions-Guard auf step-lane-spezifischen
   Session-Öffnern.

Die Anker decken damit systematisch die drei Schichten ab, an denen ein
neuer Lane-Typ explizit beantwortet werden muss — Daten, UI (Body +
Spurkopf) und Interaktion.

**Payload-Form auf `LaneData` (pragmatische Übergangsform).** Für CC-Lane
Slice 1 wurde die Payload kind-abhängig auf der gemeinsamen `LaneData`
angelegt (`steps` für `.step`, `ccValues`/`ccNumber`/`ccLabel`/`ccIsMuted`
für `.cc`). Diese Form ist ausdrücklich **nicht das Zielmodell** — ein
späterer Slice migriert die Payload in eine Enum-assoziierte Struktur
(oder separate Payload-Typen pro Kind). Die Übergangsform ist bewusst
gewählt, um den Durchstich klein zu halten; die Kind-Schaltung in Codable,
`clampToValidRanges`, `buildPatternSnapshot` und `advanceSteps` macht
sichtbar, welche Felder pro Kind relevant sind.

**Snapshot-Payload-Form (Lane Slice 6, v1.9.0).** Auf der RT-Boundary ist
die Mischform bereits aufgelöst. `LaneSnapshot` trägt lane-neutrale Felder
(`kind`, `stepCount`, `direction`, `pulsesPerStep`) + genau ein typsicheres
`payload: LaneSnapshotPayload`:

```swift
enum LaneSnapshotPayload: Sendable {
    case step(steps: [StepSnapshot])
    case cc(values: [Int], number: Int, isMuted: Bool)
}
```

`buildPatternSnapshot()` konstruiert pro Kind das passende Payload-Case;
`advanceSteps()` switcht auf `trackSnap.lane.payload` und liest die Felder
direkt aus dem Case-Binding. Die früheren defensiven Guards gegen leere
`steps`/`ccValues`-Arrays entfallen damit — der Compiler garantiert, dass
jeder Zweig nur seine eigenen Felder sieht. `LaneSnapshot.kind` bleibt als
redundanter, Cache-freundlicher Schnellzugriff für Display-/Logging-Pfade
erhalten.

D9-Immutabilität bleibt strukturell erhalten: alle assoziierten Werte sind
Werttypen (Arrays, Ints, Bool) in einem `let`-only Enum-Case. Der
`LaneData`-Payload-Split steht als eigenständiger Folge-Slice weiterhin
aus — die Mischform auf der mutable-Data-Seite ist bewusst noch nicht
angefasst.

Bewusst **nicht** abgedeckt in Slice 5: Rubber-Band bleibt ohne Guard
(lane-kind-agnostische Selektionsgeometrie). Update-, Commit- und Cancel-
Pfade bleiben ebenfalls ohne Guard — das modale Modell garantiert, dass
sie nur nach erfolgreichem `begin*` erreicht werden. Session-Typ-Namen,
Command-/Writer-Namensräume und View-Schichten bleiben in Slice 5
unverändert.

**Zugriffsform in Views (ab Lane Slice 2, v1.4.0):** Sequenzfelder werden in
Views ausschließlich lane-explizit gelesen — `track.lane.steps`,
`track.lane.stepCount`, `track.lane.direction`, `track.lane.stepLengthNumerator`,
`track.lane.stepLengthDenominator`. `TrackViewModel` forwarded diese Felder
bewusst **nicht** mehr; der einzige Lane-Accessor ist `track.lane: LaneData`.
Damit ist die Trennung zwischen Container- und Sequenz-Feldern auch im
Call-Site sichtbar und spiegelt die Modell-Struktur. Container-Felder
(`name`, `midiChannel`, `isMuted`, `isSolo`, `timingOffset`, `scaleRoot`,
`scaleIndex`, `cc1/cc2Label/Number/IsMuted`, `isExpanded`) bleiben direkt
auf `TrackViewModel` erreichbar.

### 5. Snapshot-Form

**Entscheidung: `TrackSnapshot` enthält einen verschachtelten `LaneSnapshot`.**

Die heutige flache `TrackSnapshot` wird in zwei Strukturen aufgeteilt:
- `TrackSnapshot` trägt Container-Felder (Channel, CC-Nummern, Mute/Solo,
  Timing-Offset) und ein `let lane: LaneSnapshot`.
- `LaneSnapshot` trägt Sequenz-Felder (`steps: [StepSnapshot]`, `stepCount`,
  `direction`, `pulsesPerStep`).

**Begründung:**
- Spiegelbild der Datenmodell-Struktur: Der Audio-Thread liest denselben
  konzeptionellen Split wie die Mutations-Schicht. Kein Impedance-Mismatch
  zwischen `buildPatternSnapshot()` und den Mutationspfaden.
- D9-Immutabilitäts-Invariante bleibt intakt: `LaneSnapshot` ist ebenfalls
  ein `let`-only Struct, eingebettet als `let lane: LaneSnapshot` in
  `TrackSnapshot`. Keine neuen Klassenreferenzen, keine `var`-Felder.
- Klare Zuständigkeitsgrenze im RT-Pfad: Mute-Check (`trackSnap.isMuted`)
  steht im Container; Step-Daten (`trackSnap.lane.steps[i]`) stehen in der
  Lane. Lesbar und einfach zu testen.
- Build-Aufwand identisch: dieselbe Anzahl Allocations; `buildPatternSnapshot`
  strukturiert sie nur konsistent.

Ein flacher `TrackSnapshot` (wie heute) würde die Modell-Asymmetrie
einzementieren — Datenseite getrennt, Snapshot-Seite verschmolzen. Das ist
die teurere Variante für spätere Pflege.

### 6. Nicht-Ziele

Diese Punkte sind **in diesem Modell ausdrücklich ausgeschlossen**:

- **Keine Event-Lanes.** `LaneData` bleibt step-basiert mit festem Grid.
  Sparse, zeit-positionierte Events sind nicht Teil dieses Schritts.
- **Keine Audio-Lanes.** `LaneData` erzeugt keine Audio-Buffer, rendert
  keine Sample-Wiedergabe, instanziiert keine `AVAudioEngine`-Nodes.
  Ausgabe bleibt MIDI-only über den bestehenden Pfad.
- **Keine Mehr-Lane-pro-Track-Struktur.** Weder jetzt vorbereitet noch
  später ohne neue, ausdrückliche Grundentscheidung. Die 1:1-Beziehung
  ist verbindlich, nicht provisorisch.
- **Keine Lane-übergreifenden Referenzen.** Eine Lane gehört zu genau einem
  Track und wird nicht extern adressiert.
- **Keine AUv3-relevante Abstraktion** in diesem Schritt.
- **Keine Varianten-Aufspaltung von `LaneSnapshot`** in Slice 3. `LaneSnapshot`
  bleibt ein flaches Struct mit `kind`-Tag plus Step-Feldern. Varianten-Enum
  (`enum LaneSnapshot { case step(…) }`) wäre Slice 4+.
- **Kein Polymorphismus / Protokoll** auf `LaneData`. 1:1 zu `TrackData`,
  konkreter Typ. `LaneKind` ist der einzige zulässige Diskriminator.
- **Keine lane-spezifischen Commands** in Slice 3. `ModelCommand` bleibt
  unverändert; das Namensraum-Redesign erfolgt erst mit zweitem Lane-Typ.
- **Keine Interaction-Shell in Slice 4.** Gesten (Pitch-Drag, Step-Swap,
  Handle-Drag, Rubber-Band) bleiben in `StepGridView` / `InteractionController`.
  Eine eigene lane-kind-abhängige Interaction-Shell ist Slice 5+ und setzt
  eine bereits vorhandene View-Shell voraus.
- **Kein `LaneViewModel` / `LaneBodyProtocol` / `AnyView`** in der UI-Shell.
  `LaneBodyView` ist ein Pass-Through-Switch ohne eigenen Zustand.
- **Kein zweiter `LaneKind`-Case** in Slice 4. Enum bleibt einelementig;
  die Shell ist Vorbereitung, keine Feature-Einführung.
- **Keine Session-Typ-Renaming / Signaturänderung in Slice 5.**
  `HandleDragSession`, `RatioDragSession`, `PitchDragSession`,
  `StepSwapSession`, `StretchRatioDragSession`, `StretchCountDragSession`
  bleiben strukturell und namentlich unverändert.
- **Kein Guard in Update-/Commit-/Cancel-Pfaden** in Slice 5.
  `requireStepLane(_:)` wird ausschließlich an den sechs `begin*`-Eingängen
  aufgerufen; alle weiteren Zustandsübergänge sind durch das modale
  `_session`-Modell abgesichert und benötigen keinen zusätzlichen Anker.
- **Kein Guard für `beginRubberBand`** — Rubber-Band-Selektion ist
  lane-kind-agnostisch (reine Geometrie über Step-Breite) und gehört
  bewusst nicht zur step-lane-spezifischen Gruppe.
- **Keine Änderungen an `ModelWriter`, `ModelCommand` oder View-Schicht**
  in Slice 5. Der Slice bleibt strikt auf `InteractionController` begrenzt.

### JSON / Persistenz

Das Lane-Modell ist ein **Breaking Change** auf der Persistenz-Ebene.
Bestehende Preset-Dateien werden nach der Migration nicht mehr ladbar sein.
Das ist eine **bewusste Entscheidung**.

- Kein Legacy-Decoder-Pfad.
- Keine `(try? decode) ?? default`-Fallbacks für die neue Lane-Struktur.
- Keine Migrations-Helper, keine Version-Tags, keine Format-Auto-Detection.
- Decoder wirft bei alten Dateien einen sauberen Fehler; `lastErrorMessage`
  informiert den Benutzer.

Zielbild: eine klare, zukunftsfähige JSON-Form, in der Container- und
Lane-Ebene direkt sichtbar sind: Pattern → Tracks → Track.lane → Steps.
Rückwärtskompatibilität ist explizit kein Ziel dieses Schritts und soll
die Modellentscheidung nicht einschränken.

---

Technische Referenz → `DOCUMENTATION.md`
Produkt-Roadmap → `../ROADMAP.md`

---

## Offene Punkte

### Code-Qualität

- [ ] **N2 — `quantTable` Build-Kosten unmessbar**
  Bereich: `Track.swift:40–85`
  Problem: 2,4 Mio. Iterationen beim ersten Klassenzugriff, kein lazy-Init — potenziell messbar auf schwacher Hardware
  Ziel: Mit Instruments messen; falls > 50 ms → async oder `lazy static`
  Risiko: **Low** (messen vor fixen)

- [ ] **D5 — `@AppStorage("appLanguage")` zentralisieren** *(zurückgestellt)*
  Bereich: 15+ View-Dateien
  Problem: Jede View liest `appLanguage` einzeln
  Ziel: Ein `@EnvironmentObject LanguageSettings` oder `@Environment`-Key
  Risiko: **Low** — nach Lane-System-Rewrite

---

## Nächste Schritte

1. **N2** — `quantTable` mit Instruments messen; falls > 50 ms → lazy oder async Init
2. **SequencerEngine-Aufteilung** (`+Playback`, `+PatternManagement`) — nach Lane-Rewrite

---

## Abgeschlossen

### Timing

- **T2 Schritt 1 — Overshoot-Korrektur:** Bei nicht-ganzzahligen `pulsesPerStep`-Werten (z. B. 4.8 für 5:4) überschießt der `pulseAccumulator` nach `acc -= pps` um einen Bruchteil eines Ticks. `overshootNS = acc × pulseDuration × 1e9`; `exactStepTime = tickTime - nanosToMachTime(overshootNS)`. Alle Note-On/Off- und CC-Timestamps verwenden `exactStepTime`. Ratchet rechnet relativ dazu.

- **T2 Schritt 2 — Externer Clock-Lookahead (EMA):** `extTickIntervalEMA` (α = 0.2) glättet den gemessenen Abstand zwischen aufeinanderfolgenden 0xF8-Pulsen. `scheduledAt = now + UInt64(extTickIntervalEMA)` verschiebt den Tick-Timestamp ~ein Intervall in die Zukunft — CoreMIDI kann hardware-präzise planen statt auf `now` oder vergangene Timestamps zu reagieren. Felder: `extLastTickMach: UInt64`, `extTickIntervalEMA: Double`, `extEMAAlpha = 0.2`. Reset in `stop()` und bei INT→EXT-Moduswechsel (`clockMode.didSet`).

### Code-Qualität (UI)

- **UI — `distributedStepWidth`:** `VintageTheme.distributedStepWidth(index:num:den:stepWidthSize:)` ersetzt die uniforme `stretchedStepWidth` bei der Darstellung individueller Steps. Bresenham-Formel: `width(i) = round((i+1)×slotSize) − round(i×slotSize) − spacing`. Angewendet in `StepGridView` (Step-Button-Breite), `CCRowView` (`.frame(width:)` der Knobs) und im Kurven-`pt()`-Mittelpunkt. `stretchedStepWidth` bleibt für Scroll-Grenzen und Näherungen erhalten.

### RT-Safety (Ergänzungen)

- **A5** — `AudioClockSource` Tap-Lifetime explizit: `deinit` ruft `removeTap(onBus: 0)` auf, BEVOR `engine.stop()` — `removeTap` ist thread-safe und wartet intern auf Callback-Abschluss; Tap-Closure (mit `unowned(unsafe) self`) wird freigegeben, während `self` noch vollständig im Speicher liegt; Kommentar an `installTap` auf A5-Stand gebracht

### Code-Qualität (Dokumentation)

- **D8** — Memory Ordering dokumentiert: `.releasing` store in `publishSnapshot()` erklärt (warum ohne `.releasing` stille Datenkorruption auf ARM64 möglich wäre); `.acquiring` load in `advanceSteps()` erklärt (spekulatives Read-Reordering auf ARM64 ohne Barrier); Store(0) in `stop()` mit Hinweis auf bewusste Redundanz; Producer-Consumer-Barrier-Pair als Querverweis in beiden Kommentaren

- **D9** — Snapshot-Immutability-Invariante explizit: `PlaybackSnapshot.swift`-Dateiheader erweitert um Design-Invariante-Block (`D9`); erklärt: warum `var`/`class`/`lazy var` in Snapshot-Structs strukturell verboten sind; Regeln für spätere Erweiterungen (neue Felder nur `let`+Werttyp); Änderungsprotokoll für neue Track-Parameter

### Pre-Beta

- **N2 (thread-safety)** — `selectedOutput` RT-safe: `_rtOutput: MIDIEndpointRef` + `_rtOutputLock: os_unfair_lock_s` in `MIDIManager`; `didSet` auf `@Published var selectedOutput` spiegelt Wert unter Lock auf `_rtOutput` (Main Thread); `sendRTSafe` liest `_rtOutput` via `os_unfair_lock_trylock` statt direktem `selectedOutput`-Zugriff; bei Contention (Mikrosekunden-Fenster): `out = 0`, Send wird übersprungen — RT-sicheres Fallback. **Ersetzt durch RT-4c (v1.12.10, siehe oben):** Lock/Trylock durch `ManagedAtomic<MIDIEndpointRef>` ersetzt — kein Drop-Pfad mehr, Store/Load schlagen nie fehl.

- **T1** — `ConcurrentBufferTests.swift`: 1 Test `concurrentPushDrainDoesNotCrash()` — `Thread.detachNewThread` pusht 500× `pushPatternSwitch`; Test-Thread draint parallel; Semaphore koordiniert Ende; `#expect(received >= 0)` + `#expect(received <= total)`; kein Crash = SPSC-Lock-Invariante hält

- **W1** — Swift Atomics Package eingebunden: `https://github.com/apple/swift-atomics`, `upToNextMajorVersion` ab `1.1.0`; hinzugefügt via Xcode → File → Add Package Dependencies (manuelles Editieren von `pbxproj` nicht ausreichend für Xcode 16 — `packageReferences`-Key wird nur vom Xcode-UI korrekt erzeugt); `import Atomics` in `SequencerEngine.swift` aufgelöst

- **W2** — `AppIcon.appiconset/Contents.json` bereinigt: `"filename": "AppIcon.png"` entfernt (Datei existierte nicht → „unassigned child"-Warnung); `"platform": "mac"` → `"macos"` (Xcode 16 „Unknown platform value 'mac'"-Warnung)

### RT-Safety
- **A4** — `weak self` → `unowned(unsafe) self` im `installTap`-Callback: atomarer `swift_weakLoadStrong`-Check + `guard let`-Unwrap auf Audio-Thread entfernt; Lifetime durch `SequencerEngine`-Ownership + synchrones `engine.stop()` strukturell garantiert
- **A1** — Blocking Lock in `advanceSteps()` → `os_unfair_lock_trylock` + `lastValidBundle`-Fallback
- **A2** — `DispatchQueue.main.async` für `lastFiredNotes` → `EngineEventBuffer.pushNotesFired()`
- **A3** — `DispatchQueue.main.async` für Pattern-Switch → `EngineEventBuffer.pushPatternSwitch()`

### Release-Blocker
- **B6** — Step-Indicator friert nach `loadData()` aus Stop-Zustand ein: `stop()` rief `displayDrainTimer?.suspend()` auch bei `isPlaying == false` auf → `DispatchSourceTimer`-Suspend-Counter stieg auf 2; `play()→resume()` brachte ihn nur auf 1 zurück — Timer nie aktiv. Fix: `guard isPlaying else { return }` in `stop()` (idempotent).
- **N1** — `MARKETING_VERSION` auf `1.0.15` gesetzt (vorher 1.0.14): App-Target Debug + Release in `project.pbxproj`; Test-Targets (`1.0`) unberührt; `VintageTheme.appVersion` liest `CFBundleShortVersionString` zur Laufzeit → zeigt korrekt `1.0.15` im UI
- **B5** — BetaGate entfernt: `enum BetaGate` (SHA-256-Hash, Expiry-Check, NSAlert-Loop, CryptoKit-Import) aus `BetaGate.swift` entfernt; `BetaGate.check()` aus `AppDelegate.applicationDidFinishLaunching` entfernt; `betaUnlocked`-UserDefaults-Key bleibt inert (kein Schaden); Datei als Tombstone erhalten; kein StoreKit-Ersatz — Vertriebsmodell bewusst offen
- **B1** — Legacy Clock-Thread-Code entfernt (`startClock`, `clockThread`, `mach_wait_until`)
- **B2** — Off-by-one: `TrackRuntime.currentStep = -1` → Step 0 feuert beim ersten Tick
- **B3** — Preset I/O: `try?` → `do/catch` + `@Published var lastErrorMessage` + `NSAlert`
- **B4** — Preset-Decode: `Track.clampToValidRanges()` nach jedem `loadData()`

### Robustheit
- **N4** — `laneContentWidth` zentralisiert: `VintageTheme.laneContentWidth(tracks:stepWidthSize:buffer:)` als zentrale Quelle; `buffer: CGFloat = 80` (Scrollbar) vs. `buffer: 0` (Offset-Clamp); 3 Inline-Kopien ersetzt (MainView Property, MainView Trackpad-Handler, EdgeAutoScroller.run)
- **C4** — `quantizedNote` O(128×|intervals|) → O(1): statische 3D-Lookup-Tabelle `Track.quantTable[scaleIndex][root][note]` (12 × 12 × 128 = 18 432 Einträge, ≈ 144 KB); einmalig beim ersten Klassenzugriff berechnet; Build-Loop mit O(1)-`inScale`-Bool-Array statt O(|intervals|)-`.contains()`; Audio-Thread greift nie auf `quantTable` zu (liest nur `TrackSnapshot`)
- **C1** — MIDI Device Disconnect: `onOutputDisconnected`-Callback, `selectedOutput = 0`
- **C2** — `Track.Codable`: `isSolo` + `isExpanded` ergänzt (rückwärtskompatibel via `try? ?? false`)
- **C3** — MIDI-In modernisiert: `midiReadProc`/`MIDIInputPortCreate`/`MIDIPacketNext`/`Array(...)` → `MIDIClientCreateWithBlock`/`MIDIInputPortCreateWithProtocol(MIDIProtocolID(rawValue: 1)!)`/`MIDIEventPacketNext`/inline-word-read; kein Heap-Alloc im Receive-Pfad; `MIDIProtocolID(rawValue: 1)` statt Enum-Case-Name (SDK-Kompatibilität über Xcode-Versionen)

### Code-Qualität
- **N3** — `stretchedStepWidth` Pixel-Rounding: `.rounded(.toNearestOrEven)` auf den finalen Rückgabewert in `VintageTheme.stretchedStepWidth(...)`; verhindert Sub-Pixel-Verschiebungen im Step-Grid bei nicht-ganzzahligen Streck-Quotienten
- **D6** — Lokalisierung vervollständigt: 13 neue Einträge in `Str.swift` (`// MARK: - CC Row` + Selektionsleisten-Labels + `undoResetCC`); 13 Ersetzungen in `TrackRowView.swift` — CCLabelRow (7) + Selektionsleiste (4) + Undo-Aktionsnamen (2)
- **D3** — `numTracks` → Computed Property: `@Published var numTracks: Int = 4` entfernt; ersetzt durch `var numTracks: Int { currentPattern.tracks.count }`; 5 manuelle Sync-Zuweisungen in `addTrack`, `insertTrack`, `duplicateTrack`, `restoreTracks`, `removeTrack` entfernt; SwiftUI-Propagation weiterhin via `hasUnsavedChanges` (`@Published`) in denselben Funktionen
- **D1** — `VintageTheme.stretchedStepWidth(num:den:stepWidthSize:)` — 7 Duplikate eliminiert
- **D2** — `Track.sortedRatios` — 2 Duplikate (TrackRowView + StretchHandleView) eliminiert
- **D4** — `displayDrainTimer` suspend/resume statt permanent aktiv
- **D7** — Housekeeping: tote Variable in `Step.shortChordName`, doppelter `settingsDivider`, `PROJECT_LOG.md` versioniert

### Architektur
- **E1** — `SequencerEngine` aufgeteilt: `+PresetIO.swift` (~195 Z.) + `+MIDILearn.swift` (~100 Z.)
- **E1b** — `PresetManager` aus `SequencerEngine+PresetIO` extrahiert: Encode/Decode (`PresetFile` + `DecodeResult`-Enum mit Legacy-Fallback), File Panels (`runSavePanel`/`runOpenPanel` — throwing), Bookmark-Verwaltung (`loadBookmarks`/`addToBookmarks`/`clearBookmarks`); Engine-Extension als dünne Shell; `recentFilesKey`/`maxRecent` als `static let`; `@Published`-Properties unverändert auf Engine
- **E2 (Schritt 1)** — `StepSelectionToolbar` aus `TrackRowView` extrahiert: Selection-Aktionsleiste (EDIT/COPY/PASTE/CLR/✕-Button) + Escape-Key-Handler → `StepSelectionToolbar.swift`; Interface: `$selectedSteps`, `$showMultiEdit`, `@ObservedObject track`, `accentColor`, `@EnvironmentObject engine`; keine Geometrie- oder Scroll-Abhängigkeiten; `TrackRowView.body` um ~47 Zeilen entlastet
- **E2 (Schritt 2)** — `CCLabelRowView` aus `TrackRowView` extrahiert: `private struct CCLabelRow` (~51 Z.) → `CCLabelRowView.swift`; Interface unverändert: `label`, `$drawMode`, `$isMuted`, `accentColor`, `onRandomize`, `onReset`; `@AppStorage("showCCCurve")` bleibt in der View (globale Einstellung, kein Redesign); beide Call-Sites in `TrackRowView` auf `CCLabelRowView` umgestellt
- **E2 (Schritt 3)** — `TrackCCSectionView` aus `TrackRowView` extrahiert: linker CC-Panel-Block (`if track.isExpanded`, ~52 Z.) → `TrackCCSectionView.swift`; kapselt CC1- und CC2-Label-Reihen mit Separatoren und Undo-Closures; Interface: `@ObservedObject track`, `$cc1DrawMode`, `$cc2DrawMode`, `accentColor`, `ccRowH: CGFloat`; `@Environment(\.undoManager)` und `@AppStorage("appLanguage")` direkt in der View; keine Engine-Abhängigkeit
- **E2 (Schritt 4)** — `TrackCCKnobSectionView` aus `TrackRowView` extrahiert: rechter CC-Knob-Block (`if track.isExpanded` im scrollbaren VStack, ~21 Z.) → `TrackCCKnobSectionView.swift`; `ccWidth`-Berechnung internalisiert; Interface: `@ObservedObject track`, `$cc1DrawMode`, `$cc2DrawMode`, `accentColor`, `stepWidthSize: CGFloat`; keine Geometrie-/Scroll-Abhängigkeit
- **E2 (Schritt 5)** — `RubberBandOverlayView` aus `TrackRowView` extrahiert: sichtbares Auswahlrechteck (~9 Z.) → `RubberBandOverlayView.swift`; Interface: `left`, `width`, `height` als fertig berechnete `CGFloat`-Werte; Koordinaten-Konvertierung verbleibt im Parent; kein State, keine Gesten, kein GeometryReader
- **E2 (Schritt 6)** — `CornerHandlesView` aus `TrackRowView` extrahiert: beide `CornerDotHandle`-Blöcke + Undo-Closures (~72 Z.) → `CornerHandlesView.swift`; Interface: `@ObservedObject track`, `accentColor`, `stepWidthSize`, `stepDisplaySize`, 4× `@Binding` für transiente Drag-States; `currentRatioIndex` aus TrackRowView entfernt
- **E2.3b** — `StepGridView` aus `TrackRowView` extrahiert: gesamter scrollbarer Grid-Block (GeometryReader + ZStack mit Step-Buttons, Pitch-Drag, Step-Swap, CornerHandlesView, TrackCCKnobSectionView, RubberBandOverlayView + Rubber-Band-DragGesture + Edge-Auto-Scroll + StretchHandleView, ~230 Z.) → `StepGridView.swift`; `updateRubberSelection()` + `totalScrollHeight` mitgezogen; Interface: `@ObservedObject track`, `@ObservedObject grid: StepGridCoordinator`, `accentColor`, `trackIndex`, `@Binding cc1DrawMode/cc2DrawMode`; `@EnvironmentObject engine`, `@Environment undoManager`, `@AppStorage lang` direkt in der View; `TrackRowView.body` ersetzt den gesamten HStack durch `StepGridView(...)`; `TrackRowView` auf ~168 Zeilen reduziert; alle E2-Schritte (1–6, E2.3a, E2.3b) abgeschlossen
- **E2.3a** — `StepGridCoordinator` eingeführt: 16 einzelne `@State`-Properties (Rubber-Band, Step-Drag, Pitch-Drag, Handle-Guard, Auto-Scroll) in `final class StepGridCoordinator: ObservableObject` gebündelt → `StepGridCoordinator.swift`; `@StateObject private var grid` in `TrackRowView`; alle Verwendungen auf `grid.*` umgestellt; `showMultiEdit`, `cc1DrawMode`, `cc2DrawMode` verbleiben als `@State` im Parent; `autoScroller` bewusst ohne `@Published` (kein SwiftUI-Observation nötig); kein Behavior-Change: beide `CornerDotHandle`-Blöcke + Undo-Closures (~72 Z.) → `CornerHandlesView.swift`; Interface: `@ObservedObject track`, `accentColor`, `stepWidthSize`, `stepDisplaySize`, 4× `@Binding` für transiente Drag-States (`isHandleDragging`, `ratioHandleSnapshot`, `ratioHandleBaseIndex`, `stepCountHandleSnapshot`); `currentRatioIndex` aus TrackRowView entfernt (nur noch in CornerHandlesView); `@Environment(\.undoManager)` + `@AppStorage("appLanguage")` direkt in der View: sichtbares Auswahlrechteck (~9 Z.) → `RubberBandOverlayView.swift`; Interface: `left`, `width`, `height` als fertig berechnete `CGFloat`-Werte; Koordinaten-Konvertierung (Content-Space → Screen-Space) verbleibt im Parent; kein State, keine Gesten, kein GeometryReader: rechter CC-Knob-Block (`if track.isExpanded` im scrollbaren VStack, ~21 Z.) → `TrackCCKnobSectionView.swift`; `ccWidth`-Berechnung internalisiert; Interface: `@ObservedObject track`, `$cc1DrawMode`, `$cc2DrawMode`, `accentColor`, `stepWidthSize: CGFloat`; keine Geometrie-/Scroll-Abhängigkeit
- **E2.4** — `EdgeAutoScroller` → `EdgeAutoScroller.swift`; `CornerDotHandle` + `HandleNSView` → `CornerDotHandle.swift`; aus `TrackRowView.swift` entfernt; behebt `private`-Sichtbarkeitsfehler (`CornerDotHandle` war `private struct`, wurde von `CornerHandlesView.swift` referenziert → jetzt korrekt `internal`); `TrackRowView.swift` auf ~171 Z.
- **E3** — Snapshot-Lock → Atomarer Pointer: `os_unfair_lock`/`trylock`/`lastValidBundle` entfernt; ersetzt durch `ManagedAtomic<Int>` (Swift Atomics) + `PlaybackBundleBox`-Wrapper + Triple-Slot-ARC-Lifetime-Modell; Audio-Thread: single `acquiring load` + `takeUnretainedValue()`, kein Lock/Retain/Alloc im Hot Path; Dependency: Swift Atomics Package (`https://github.com/apple/swift-atomics` v1.1.0–<2.0.0) via Xcode → File → Add Package Dependencies
- **E4** — 36 Tests: `PresetIOTests` (10) + `DisplayEventBufferTests` (9) + `EngineEventBufferTests` (17)
- **E4-next** — `advanceRuntime`-Tests: `AdvanceRuntimeSource`-Protocol (E4-next.1) + `MockAdvanceRuntimeSource` + Test-Convenience-Extensions (E4-next.2) + 32 Tests in `AdvanceRuntimeTests.swift` (E4-next.3): Forward (7) · Reverse (6) · PingPong (7) · Random (3) · B2-Startzustand (6) · Mock-Zustandslosigkeit (3); ohne AVAudioEngine, AudioClockSource oder Echtzeit-Kontext

### Playback UI Performance (P3 Phase 3)

- **P3-Signal** — Display-Drain: Timer → Event-Signal: `displayDrainTimer` (DispatchSourceTimer, 16ms Polling) ersetzt durch `displaySignal` (DispatchSourceUserDataOr, event-basiert); `displaySignal.or(data: 1)` in `advanceSteps` nach jedem `displayBuffer.push()`; Handler feuert nur bei tatsächlichen Display-Events; eliminiert Timer-Moiré (Interferenz 16ms-Timer ↔ Step-Events bei nicht-ganzzahligem Verhältnis); play()/stop()/deinit auf Signal-Lifecycle umgestellt; Drain-Code (Batching + Change Detection) unverändert

- **P3-Diag** — Debug-Instrumentierung für lastFiredNotes-Hypothese: 3 Messpunkte in `SequencerEngine.swift` (nur `#if DEBUG`):
  1. `🔴 notesFired` / `⚪ notesClear` — Logging mit ms-Timestamp + Track-Index im engineEventBuffer-Drain und asyncAfter-Clear
  2. `⏱️ drain` — Drain-Handler-Dauer, nur geloggt wenn > 2ms
  3. `silenceFiredNotes` — Bool-Flag (Default: false); wenn true, wird `.notesFired`-Case komplett übersprungen (kein Track-Write, kein Broadcast) → Kontrollexperiment zur Verifikation der Hypothese, dass Track.objectWillChange via lastFiredNotes die Cursor-Hitches verursacht

- **P3-Analyse** — Identifizierte Bottlenecks (Instruments-bestätigt: 355 Long Updates, avg 9.76ms, max 2.89s):
  1. `engine.objectWillChange` bei stepWidthSize-Änderung → ~170 View-Invalidierungen pro Frame (8 EngineObject-Abonnenten + 128 StepButtonViews via ForEach mit geänderter width)
  2. `Track.objectWillChange` durch lastFiredNotes set/clear → 16 Broadcasts pro Step-Zyklus, jeder triggert StepGridView.body + TrackRowView.body (Equatable-Diffing spart StepButton-Bodies, aber ForEach-Iteration + Modifier-Erstellung bleibt)
  3. stepWidthSize als @Published auf SequencerEngine statt isoliertem ObservableObject

---

## Zurückgestellt

| Thema | Grund |
|---|---|
| `Str` → `.xcstrings`-Migration | Erst nach Lane-System-Rewrite sinnvoll |
| D5 AppStorage-Zentralisierung | Low priority; erst nach Lane-System-Rewrite |
| `SequencerEngine` weitere Aufteilung (`+Playback`, `+PatternManagement`) | Erst nach Lane-System-Rewrite sinnvoll; aktuell ~750 Z., beherrschbar |
| AudioClockSource Sample-Rate-Change | Selten; Pro-Audio-Nischenfall; nach Lane-System-Rewrite |

---

## Review-Geschichte

| Version | Datum | Gesamtbewertung | Anmerkung |
|---|---|---|---|
| v1.0.13 | 2026-03 | 3.5 / 5 | 5 Critical-Blocker offen |
| v1.0.15 | 2026-04-12 | 4.4 / 5 | Timing-Korrektheit (intern + extern) + visuelle Drift beseitigt |
| v1.0.14 | 2026-04-11 | 4.2 / 5 | Alle Critical-Blocker gelöst; 14/25 Issues geschlossen |

# FIRSTofFIFTH — Engineering

Verträge für 1.20.472. Pfade im Text beginnen im App-Target VintageSequencer.
[Entscheidungen](PROJECT_LOG.md) · [Versionsgeschichte](CHANGELOG.md) · [Offene Nachweise](ROADMAP.md)

Jeder neue Echtzeitpfad braucht eigene Nachweise für Laufzeit, Speicher und
Fehlerfälle. Timing und Bedienbarkeit zusammen unter Last prüfen. Messungen
gelten nur für den dokumentierten Aufbau.

## Inhalt

- [Clock, Transport und Speicher](#transport)
- [MIDI und Plug-in-Zeit](#midi)
- [Pattern, Arrangement und Zeitachse](#arrangement)
- [Modell, Presets und Undo](#undo)
- [Steps, MIDI-Regionen und Aufnahme](#aufnahme)
- [Lineares Audio und Dateien](#audio)
- [Loops, Pedal und Controller](#looper)
- [Rack, Geräte und Busse](#rack)
- [Automation](#automation)
- [Würfel, Freeze und paralleles Rendern](#freeze)
- [Oberfläche und Anzeige](#ui)
- [Assistent und Klangquellen](#assistent)
- [Import, Export und Werkzeuge](#export)

<a id="transport"></a>

## Clock, Transport und Speicher

### Clock-Quelle und Tick

`Engine/ClockSource.swift` weckt einen eigenen Thread per mach_wait_until.
Das Raster läuft additiv in Host-Ticks mit 24 Pulsen pro Viertel. Ein Intervall plus
10 ms Vorlauf schützt gebrochene Step-Längen, deren Anschlag vor dem Puls liegen kann.
Bei großem Rückstand neu verankern. ClockReply führt das Tempo des zugelassenen Pulses
und die tatsächliche Verschiebung zurück. Beim Wechsel die Phase erhalten.
Geplante Clock-, Note-, CC-, AU- und Anzeigeereignisse teilen diese Host-Zeit.

### Transportbesitz

Quelle: `Engine/TransportCore.swift` (reiner Kern), `TickKernel.transport`/`transition`/`enterTick`,
`SequencerEngine` (Abschnitt „Transportbesitz“), `MIDIManager.onTransportRT`, `ClockSource.start(token:)`.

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

### Snapshot und Runtime

Main ist einziger Schreiber von `SnapshotPublisher`. Ein unveränderliches Bundle
bindet PlaybackSnapshot, Playback-Parameter, Pläne und Slot-Zuordnungen zusammen.
Der Tick hält eine geliehene Referenz über die gesamte Nutzung.

1. Nur nach erfolgreichem enterTick den veröffentlichten Zeiger laden.
2. Hazard setzen, Publikation erneut lesen und erst bei Gleichheit dereferenzieren.
   Bei Wechsel wiederholen. Nach maximal neun Versuchen ohne Erwerb abbrechen,
   Fehler melden und auf jedem Ausgang den Hazard löschen.
3. Main veröffentlicht zuerst und prüft dann den Hazard. Eine geschützte alte Box
   bleibt bis zur erneuten Prüfung erhalten. Freigabe und Deinit gehören auf Main.
4. Beide Store/Load-Paare sind sequentiell konsistent. Sonst könnten beide Leser
   den alten Wert sehen. Release beim Löschen ordnet den letzten Zugriff vor der
   Freigabe. Die Adresse identifiziert die bei der Validierung lebende Box.
5. Die Einzel-Leser-Garantie hängt am Zutritt, auch bei EXT und beim Off-Wächter.
   Ein Timeout rechtfertigt keine Freigabe. Für neue Leser den Beweis neu führen.

Main bindet Track-ID an Slot und Epoche. Nur der Tick verändert im Lauf
TrackRuntime, Akkumulatoren, Zufall, aktive Musik und Notenbuch. Eine alte
Bindung darf nie eine neu eingesetzte Spur bewegen. Die UI darf visuelle
Zwischenstände zusammenfassen. Fachliche Wechsel brauchen einen unabhängig
ablesbaren Beleg, auch bei vollem Ring oder verzögertem Main.

### Beenden

`shutdownMIDI` sperrt neue Starts. Gewinnt der Master noch einen Start,
erneut stoppen. Main beansprucht mainBusy dauerhaft. Erst ohne aktiven
Tick die Vorschau am bisherigen Ziel abschließen und MIDI abbauen.
Eine Frist für das Prozessende ersetzt diese Reihenfolge nicht.

### Externe Quelle

- Ein Clock-Eingang (Entscheid): Die Eingangswahl enthält den eigenen virtuellen Eingang „FIRSTofFIFTH“ als eigene
  Wahl neben den Geräten; beim Start ist er gewählt (bisheriges Verhalten). Nur der gewählte Eingang gibt Takt und
  Start/Stopp (`clockFromVirtual`; der physische Port ist nur an das gewählte Gerät angeschlossen). Noten und CCs am
  virtuellen Eingang bleiben unberührt (R72-01).
- `MIDIManager.applyInput`: trennt die wirksame Quelle, meldet den Wechsel (`onInputChanged`: Messfassung, unter EXT
  Projekttempo statt des Tempos des alten Masters, R72-02) und schließt erst danach die neue an. Ein gescheiterter
  Anschluss hinterlässt 0, ein späterer Versuch schließt erneut an; `refreshPorts` trennt ein verschwundenes Gerät und
  schließt es bei Rückkehr wieder an, der Wunsch in `selectedInput` bleibt (R72-03). `onInputChanged` und
  `connectInput` laufen nur auf Main.
- Grenzen der Messung (bewusst, R72-04/05): Die Schätzung ist der Mittelwert über 24 Abstände; ein Fenster wird
  verworfen, wenn ein einzelner Abstand 2,5 Mittelwerte des Fensters (Lücke eingerechnet) übersteigt, also etwa
  2,67 normale Abstände. Kürzere Lücken, mehrere einzelne Pulsausfälle und regelmäßiger Verlust gehen ins Mittel ein
  (eine einzelne Lücke höchstens etwa 6,5 %, drei Ausfälle im Beispiel 88,9 statt 100 BPM; das nächste reine Fenster
  stimmt). Gleichmäßig gebündelte Dreier- oder größere Gruppen werden als Lücke verworfen und liefern keine Schätzung;
  die Pulse spielen weiter. Temposprünge und Rampen mitteln je Fenster. Gerundete Werte gelten strikt zwischen 20 und
  300 BPM. Vor der Installation der Engine-Callbacks kann ein virtueller Sender den Parser erreichen (vorbestehend,
  R72-06).

<a id="midi"></a>

## MIDI und Plug-in-Zeit

### Notenbuch und Routing

`TickKernel` entscheidet über Anschläge. Der Ausgabeweg merkt die angenommene
Route und Belegung. Ein noch ausstehendes Off derselben Tonhöhe und Route
vor einem Retrigger zustellen oder auf dessen Zeitpunkt vorziehen. Das spätere
Ende bleibt erhalten. Tie verlängert. Erst nach den Ons des Pulses die bis zum
Horizont fälligen Offs senden. EXT braucht auch bei verstummender Clock den
Off-Wächter. Bei Portwechseln die alte Verantwortung nicht dem neuen Ziel zuweisen.

`MIDIManager.sendRTSafe` liest den atomaren Ausgang. Der Tick liest keine
veröffentlichten UI-Eigenschaften. Ein atomarer Zielwert allein garantiert
weder die Lebensdauer externer Endpunkte noch die Zustellung beim Empfänger.

### AU-Ereignisse

`AUEventQueue` trennt Tick, Live-Eingang und Render. Der Tick schreibt den
vorab reservierten Ring (4096), der Live-Produzent seinen eigenen (512).
Annahme, ausstehende Ereignisse und Reserven gemeinsam prüfen. CC darf
Abschlüsse nicht verdrängen. Der Renderweg ordnet Host-Zeit in den Block ein,
verwahrt spätere Ereignisse begrenzt und berücksichtigt Generation und Epoche.
Veraltete Ons und notwendige Offs haben unterschiedliche Fehlerfolgen.
Not-Aus muss vor neuen Anschlägen wirken. SysEx ist auf 32 KiB und 128
Nachrichten pro Auftrag begrenzt. Keine Dateiarbeit oder Rack-Zugriffe im Render.
Bei Änderungen Überlauf, fehlende Host-Zeit, Belegungswechsel und spätes Off
mit realem Schedule-Block prüfen.

### HostSync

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
  auf Rack-Speicher, der mit dem Rack verschwindet.

Die Bindung trägt Render- und Aufrufzähler. Ein leerer Getter des
Hilfsprozesses belegt keinen Verlust der Bindung. Nutzungs- und Lebensdauernachweis
bei jedem Neustart getrennt führen.

Regel: Host-Blöcke werden gesetzt
1. bei der Installation, bevor das Plug-in in die Engine kommt;
2. vor jedem Start, solange die Engine steht (`AudioGraph.onWillStart`, vor `prepare`);
3. nach dem Start unter der Bedingung von `PluginLifecycle.restoreIfUnused`.
   Das Rack prüft nach 0,3 s die noch lebende Bindung. Mindestens vier weitere
   Renderaufrufe und unveränderte Aufrufzahl der Host-Blöcke lösen das erneute Setzen aus.

**Offene Annahme.** Selten aufrufende Plug-ins können dieselben Zähler liefern.
Die Beobachtung beweist keine gegenseitige Ausschließung beim Ersetzen.

<a id="arrangement"></a>

## Pattern, Arrangement und Zeitachse

### Dokument und Projektion

16 Plätze A–P. Das bearbeitbare Arrangement gehört `SongState.arrangement`.
`ArrangementModel` speichert Clips, Marker, Taktart- und Tempokarte, Cycle und Schleife.
Lineal (v1.20.483, Logic): obere 11 pt Cycle-Zone (ziehen neu/Mitte verschieben/Rand ändern, Klick `enabled`
umschalten), darunter Positionieren; jeder Cycle-Zug ist ein `.setCycle` beim Loslassen.
Öffnen konvertiert alte Songs vor der Übernahme über `convertLegacy`.
Neue Dateien schreiben Arrangement und Song-Sentinel gemeinsam. Alte Zellen,
Zeilenclips und SceneEditor sind keine heutigen Bearbeitungswege.
`LivePlan.playbackSong` projiziert die Intervalle auf den vorhandenen Planer.
Leser der Wiedergabe nutzen `playSong` und `playbackLayout()`. Die Projektion
nie ins Dokument zurückschreiben. Performance-Mitschrift, Ausrollen und
Region als Zyklus bleiben im Arrangement gesperrt.

- Ein eigener Clip kann dasselbe Pattern neu starten. Eine technische Naht
  im direkten Lauf eröffnet einen Abschnitt mit Takt, Tempo und Aktivierung.
  `technicalJoin` und `technicalEntry` erhalten die musikalische Aktivierung
  und die Runtime weiterlaufender Spuren. Start, Sprung und Cycle sind Einstiege.
- Stille trägt `SongScene.silentPattern` (−1). Ein leerer Snapshot lässt
  Anker, lineare Spuren, Automation und Klick weiterlaufen. Der Planer
  übernimmt die stille Lage, der Editor behält einen gültigen Pattern-Index.
- Der Nachlauf berücksichtigt auch stumme lineare Regionen. Das Ende wird für
  die Sitzung aus den Startdaten festgehalten. Bei Änderungen im Stillstand
  die vorbereitete EXT-Sitzung erneuern. Cycle und Endlosschleife getrennt behandeln.
- `applyArrangementEdit` prüft Dokument, Revision, Kandidat, Platz und Aufnahme
  vor Installation. Struktur nur unter ruhendem Transport, Marker auch im Lauf.
  Undo darf keine jüngere Fassung durch einen alten Gestenstand ersetzen.

### Fokus und Vormerkung

`currentPatternIndex` bildet die Wiedergabe auf Main ab. `editedPatternIndex`
wählt den Editor. `showPattern` bricht dessen Geste ab und setzt Learn zurück.
Während das Arrangement läuft, ändert die Pattern-Taste nur den Editor.
Sonst entscheidet der Tick per switchOnBar oder track0WillWrap über den
Wechsel. Ohne Spuren gilt der Taktstrich. Das laufende Pattern erneut wählen
löscht die Vormerkung. Im Stillstand ist die Wahl eine Transporttransaktion.

`SequencerEngine+Focus` setzt den Modus im Stillstand mit EXT-Neuvorbereitung,
sonst nach dem Stopp vor der nächsten Vorbereitung. Editorfokus übernimmt
das gezeigte Pattern. Aufnahmeziele erneut prüfen. Fokus erzeugt kein Undo.
Seit v1.20.476: Lineares Material (`hasLinearContent`) erzwingt Song unabhängig vom Fokus;
`timelineInputsChanged` bestimmt den Modus danach in einem eigenen Main-Durchlauf neu.
Seit v1.20.480: Hat das Arrangement keinen Pattern-Clip und das aktuelle Pattern eine Loop-Spur
(`implicitLoopPattern`), legt `arrangementPlayback` einen gedachten Clip (`implicitClipID`) über das ganze Stück; `PlaySongKey.implicitPattern` hält die Fassung
eindeutig. Loops spielen so neben Begleitspuren; mit dem ersten echten Clip gilt das Arrangement.
Der Mitlauf kann den Editor wieder an das spielende Pattern binden.

### Menü der Patterns-Zeile

Rechtsklick auf freie Takte öffnet das Menü in ArrangementTimelineView.
Neues Pattern hier setzt das erste freie Pattern für einen Takt ein und öffnet es.
Einsetzen und Anzeigen bestehender Patterns sind getrennte Aktionen.
Doppelklick auf einen Clip öffnet sein Pattern.

### Tempo

Projektwert und laufendes Tempo getrennt halten. Die Sitzungskarte verbindet
Puls und Sekunden. Die Lage eines Pulses gilt für alle Verbraucher gemeinsam.
Unter EXT ist der gewählte Master maßgeblich. Eine Schätzung kann fehlende
Pulse nicht ersetzen. Wechsel, Kartenende, Cycle und Stopp an derselben
Zeitkante für Audio, MIDI und Automation prüfen.

Lineare Aufnahme im Kartenlauf (v1.20.313). Das Taktanker-Fenster trägt die Fassung der Sitzungskarte
(`BarClock.Window.mapVersion`, 0 = kartenlos; `beginSession(transport:mapVersion:)` aus dem Tick-Bundle). Der Controller
legt die Karte der Sitzung in `refresh` zusammen mit den Wiedergabekarten in eine eigene Ablage `recordMap`
(`LinearMapView`, Rate des Ausgangs), die alle Aufnahmeseiten teilen; die Quellen je Platz werden bei Ratenwechsel
ersetzt und taugen dafür nicht. Lage eines Frames: Kartenframe des Ankerpulses plus Anteil im Takt mal Frames je Puls
dieses Takts (aus den Kartenframes von Puls und Folgepuls) — dieselbe Lage, auf die die Wiedergabe eine Region über
ihren Startpuls legt. Tempowechsel liegen auf Taktanfängen, also auf Ankern; ein Take läuft über sie hinweg. Ein Take
endet bei neuer Sitzung, neuer Kartenfassung oder Sprung. Die Region bekommt den Startpuls aus dem Render
(`LinearTake.startPulse`, ungerundet), die Länge bleibt in Frames. Ohne Karte genau dieser Fassung in der Rate des
Ausgangs (Ablage zu spät, anderes Gerät) wird still verworfen und in `droppedMap` gezählt, wie bisher die ganze
Kartensitzung. Grenze: Eine Region, die über einen Tempowechsel reicht, spielt danach in der Wiedergabe mit ihrer
Aufnahmelänge in Frames weiter; das passt, solange die Karte gleich bleibt. Ändert sich das Tempo eines Abschnitts
später, verschiebt sich der Teil hinter dem Wechsel gegen das Raster (keine Dehnung linearer Regionen).

### Projekte ohne Step-Spuren (ab v1.20.439)

- Die Invariante „jedes Pattern hat mindestens eine Spur“ ist gefallen. `removeTrack(at:)` nimmt die Zeile aus allen
  Patterns, auch die letzte; leere Patterns werden gespeichert, geladen und spielen still (Transport, Song und
  Arrangement laufen darüber, lineare Spuren spielen). Undo setzt dieselben Instanzen wieder ein.
- `addTrack(kind:)` legt in einem leeren Projekt die Zeile wieder in allen Patterns an.
- Manueller Wechsel „Ende Spur 1“ (`switchOnBar == false`) aus einem leeren Pattern greift am nächsten Taktstrich
  (`TickKernel`, Codex 156); ohne Spur 1 gibt es keinen Rücksprung, der ihn auslösen könnte.

### Spurhöhe im Arrangement (ab v1.20.440)

- Ein Faktor (`@AppStorage("arrangementTrackScale")`, `ArrangementView.trackScaleRange`) als Umgebungswert
  `arrangementTrackScale` über Kopfspalte und Spuren. Köpfe und Spuren lesen beide `rowHeight(_:)`/`linearRowHeight(_:)`
  bzw. `patternLaneHeight(_:)`; nur so bleiben die getrennt gebauten Spalten bündig (`ArrangementTrackHeightTests`).
  Die Pattern-Ansicht (`LinearPatternRows`) bleibt bei Faktor 1.
- Audiospuren nie unter 62 pt (zweite Bedienreihe im Kopf, Codex 157). Regionen: Trefferfläche genau aus Anfang und
  Ende, unter 1 pt nur eine Linie ohne Treffer (`thinMark`); Griffe nach der Breite vor der Geste, der benutzte Griff
  bleibt bis zum Loslassen (wie R9j-04).

### Regionen teilen, verbinden, wiederholen (ab v1.20.447)

- Rechnungen rein in `RegionOps` (`SequencerEngine+RegionEdit.swift`), angewendet gegen den aktuellen Stand per Kennung
  über die bestehenden Schreibwege: Audio `setLinearRegionsUndoable`, MIDI `ModelWriter.setRegions` (Sperre
  `regionsFree` während einer Aufnahme). Ein Befehl = ein Undo-Schritt, auch für mehrere Regionen.
- Audio teilen: Schnitt auf ganzen Frames über `RegionTime` (Tempokarte wie die Ansicht); rechter Teil beginnt am Puls
  des Schnittframes, links Einblendung, rechts Ausblendung. Verbinden nur bei gleicher Datei, Rate, Pegel und
  lückenloser Fortsetzung (Lage auf unter einen Frame); anderes Material bräuchte ein Bounce.
- MIDI teilen: Noten ab dem Schnitt nach rechts (relativ verschoben), überstehende Noten bleiben links. Verbinden:
  nur hörbare Noten, am Ende ihrer Region gekürzt; Kennung, Name und Stummschaltung der ersten.
- Auswahl: `SequencerEngine.regionSelection` (`RegionSelectionState`), immer eine Spur; Klick ersetzt, ⇧/⌘ ergänzt,
  Gestenbeginn behält eine Mehrfachauswahl (`ensure`). Menü „Region“ und Rechtsklick über `RegionCommandItems`.
- Ab v1.20.448: Befehle lesen `regionScope(target:)` (Rechtsklick-Ziel bzw. Auswahl, nur vorhandene
  Kennungen); Audio-Schnitt im absoluten Frameraster der Wiedergabe (`RegionTime.frame(atPulse:rate:)`, Start des rechten
  Teils über `pulse(atFrame:)` mit Prüfung); MIDI-Teile ≥ eine Sechzehntel; Verbinden nur bei gleicher Stummschaltung;
  Dokumentwechsel leert die Auswahl.

### Raster, Gruppenzug, Zwischenablage der Regionen (ab v1.20.450)

- `RegionSnap` (`Views/RegionSnap.swift`) ist das einzige Raster für Gesten an Regionen; Schlag = Notenwert des Nenners
  an der Stelle, Takt = nächste Taktgrenze der Arrangementkarte. Pfeiltasten verschieben weiter um eine Sechzehntel.
- Gruppenzug: die gezogene Region zeigt ihre eigene Vorschau, die übrigen gewählten derselben Spur lesen
  `groupShift` aus `RegionSelectionState.groupDrag`. Geschrieben wird beim Loslassen einmal `moveSelectedRegions`
  (Audio über `setLinearRegionsUndoable`, MIDI über `ModelWriter.setRegions` mit Sperrprüfung); Abbruch setzt die
  Vorschau zurück.
- Zwischenablage nur im Speicher (`RegionSelectionState.clipboard`), Lagen relativ zur frühesten. Einsetzen an der
  Startmarke mit neuen Kennungen (MIDI auch je Note). ⌘C/⌘X/⌘V über `RegionKeyCommands`, aktiv nur ohne aktiven
  Editor (`WorkspaceState.editorActive`), sonst gehören sie `StepSelectionCommands`; ein Textfeld als Ersthelfer bekommt
  den Befehl selbst.

### Step-Spuren als Zeilen im Arrangement (ab v1.20.443)

- Eine Zeile je Zeilenidentität `TrackData.row` über alle Patterns, Reihenfolge nach erstem Vorkommen (Pattern, dann
  Spur); Name und Farbe aus diesem ersten Vorkommen. Je Pattern-Clip ein Alias in jeder Zeile, deren Spur im Pattern
  vorkommt. Die Aliase sind Anzeige: Auswahl über `Selection.clip`, Doppelklick öffnet das Pattern; jede Änderung des
  Arrangements läuft weiter über die Pattern-Spur und `ArrangementEdit`.
- `StepRowsModel` beobachtet `TrackData.changed` und `LaneData.changed` aller Spuren
  (gedrosselt auf 100 ms) und bindet bei Strukturänderungen neu. Anschläge in Stückpulsen

  (6 je Sechzehntel, Gruppen nach der Taktart des Patterns), MIDI-Noten aus den Regionen, CC/Audio-Loop ohne Anschläge.
  Obergrenzen 1024 Lagen und 8192 untersuchte sichtbare MIDI-Noten je Spur, 4096 Striche je Alias.
- Ab v1.20.444: Lagen ungerundet (Double), Striche je Umlauf aus `k · loop + hit` statt fortlaufender
  Summe; MIDI mit denselben Sichtgrenzen wie `midiEventsBudgeted`; `Pattern.meterChanged` (didSet der Taktart) löst die
  Neuberechnung aus; je Zeile ein `Canvas`, Klick über `StepRowLanes.hit` (Binärsuche, unter 1 pt kein Treffer);
  eingeklappt wird das Modell entbunden.
- Ab v1.20.445: Klick nur bei gleichem Ziel für Druck und Loslassen ohne Auslenkung ≥ 4 pt und ohne
  Abbruch; Doppelklick nur bei `clickCount == 2` auf dem zuvor geklickten Alias. Steplagen gleich langer Steps als
  `k · Länge`; Stricheende ist die Clipdauer aus der Karte (`AliasSpan.pulses`), Lagen bis 1e-6 davor gehören zum
  nächsten Clip.
- Ab v1.20.446: keine Gesamtgrenze berührter Noten (verdeckte verdrängten hörbare); `ClickSequence` setzt
  die Folge bei jedem verworfenen Loslassen zurück, Loslassen außerhalb der Zeile ist kein Klick.
- Höhe `ArrangementTimelineView.stepRowHeight(_:)` (24 pt mal Spurhöhe) für Kopf und Spur.

<a id="undo"></a>

## Modell, Presets und Undo

### Lane-Typisierung

`TrackData.id` benennt die Instanz, `row` die Zeile über Patterns.
`LaneKind` enthält step, cc und midi. Pads verwenden step. MIDI-Regionen
sind kein Pattern. Lineare MIDI-Spuren gehören zur Zeitachse.
`TrackOutput` unterscheidet externes MIDI, instrument(UUID) und audioLoop(UUID).
Eine fehlende Instrumentenroute bleibt stumm. Loop-Material gehört zum Kanal.
Der Slice-Zugriff über eine Instrumentenroute macht die Spur nicht zum Besitzer.

TrackData verlangt id und output. Eine Loop-Spur erzeugt die leere Lane beim
Lesen. Sonst sind lane sowie deren id und kind Pflicht. Unbekannte Felder
können beim erneuten Speichern verloren gehen. Erst das gesamte Projekt vorbereiten
und validieren, dann ersetzen. Atomar speichern und Fehlschläge vor destruktiven
Schritten auswerten. Neu, Öffnen und Wiederherstellen leeren den Undo-Verlauf.
Kopien erhalten frische IDs. Undo setzt dieselben Modellinstanzen wieder ein.
Bei Combine im willSet den gelieferten Wert verwenden.

### Zeilen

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
- Steps bleiben je Pattern. Name, Farbe und Ausgang gelten für `rowMates`
  (gleiche Zeile, Lane-Art und Name ohne Beachtung der Großschreibung).
  `changeRow` merkt den Altwert jeder Instanz. Der externe Kanal folgt der
  Zeile ohne eigenen Undo-Schritt.

### Transportgebundenes Undo

Taktart samt Umrechnung langer Steps nur im Stillstand unter Transportbesitz
ändern. Bei verlorenem Startrennen keine Änderung und kein Undo.
`DocumentUndoManager` gehört zum Projekt. Textfelder behalten ihren eigenen
Verlauf. Ein mit `.quiet` markierter Schritt bindet die ganze Gruppe,
auch nach Änderung des Aktionsnamens. `performTransportUndo` stoppt bei
Bedarf und prüft erneut auf abgeschlossene und ausstehende Takes.
Registriert der Stopp eine Aufnahme, endet der Befehl mit Hinweis.
Der nächste Befehl gilt dem neuen obersten Schritt. Die ältere Gruppe erst
unter `withQuiescentTransport(rearmExternal: true)` ausführen.

### Schreibwege und Undo-Vertrag

Alle Wege laufen auf Main. „Dirty" = `hasUnsavedChanges`; „Snapshot" = Playback-Neuaufbau.

| Aktion | Weg | Undo | Dirty | Snapshot |
|---|---|---|---|---|
| Kanalzug-Einstellung laden | `loadStrip` → `rack.applyStrip`, bei Ausgangswechsel unter `withQuiescentTransport` | ein Schritt, bei Ausgangswechsel `.quiet` | ja | über Rack-Routing |
| AU-Datei, Werks- oder Nutzer-Preset laden | `changePreset` → `PluginLifecycle.restoreState` bzw. AU `currentPreset`, `storePreset` | fullState vorher/nachher | ja | über Rack-Routing |
| Steps, Länge, Ratio, Tonhöhen, Drum-Modus, Offset, Skala | `ModelWriter` | ja | ja | bei Playback |
| Name und Farbe | Engine `renameRow` und `setRowColor` | ja | ja | über Spuränderung |
| Pattern umbenennen (v1.20.480, Clip-Menü) | Engine `renamePatternUndoable` (leer = Buchstabe) | ja | ja | — |
| Ausgang (Externes MIDI ▸ Kanal, Instrumentenkanal) | Engine `setMIDIOutput`/`setOutput` | Ausgang ja, Kanal nein | ja | ja |
| Richtung, Mute, Solo, MIDI-Kanal | `ModelWriter` | nein (bewusst: Spielhandlung; Kanal seit jeher ohne Undo) | ja | bei Playback |
| Spur anlegen/einfügen/duplizieren/löschen | Engine `…Undoable` (Platzierungen, Transaktion) | ja | ja | ja |
| Spur verschieben | Engine `moveTrackUndoable` (`TrackOrder`) | ja | ja | ja |
| Spur ein-/ausklappen | Engine `setTrackCollapsedUndoable` (`CollapseChange`, `viewChanged`) | ja | ja | nein |
| Arrangement (Clips, Marker, Taktart-/Tempokarte, Cycle, Endlosschleife) | Engine `applyArrangementEdit(op, expectedRevision:, document:)`: Kandidat (`ArrangementEdit.apply`, Verbindungsregeln, `validate`), Plätze, Loop-Aufnahme; strukturell nur im Stillstand unter `withQuiescentTransport`, Marker auch im Lauf; Installation `installArrangement` (Eigentümer `SongState.arrangement` + Revision); `setSongUndoable`, Performance, Ausrollen, Region→Zyklus im Arrangement gesperrt | ja (`.quiet` außer Marker) | ja | ja |
| Loop-Spur hinzufügen, duplizieren, löschen (auch Mixer) | Engine über TrackPlacement, removeLoopChannelUndoable und Rack takeAudioLoopChannel/putAudioLoopChannel | ja, einschließlich Kanal und Material | ja | Routing und Struktur |
| Lineare Audiospur löschen | removeLinearAudioTrackUndoable, Rack takeLinearChannel/putLinearChannel | ja, Dateien bleiben | ja | Routing |
| Projektpedal lernen/entfernen | setLooperPedalUndoable über ControllerHub | ja, identische Neuzuweisung ohne Eintrag | bei Änderung | ControllerTable |
| Pedalziel wählen, Lernfenster öffnen/abbrechen | selectLoopTarget bzw. learnLooperPedal/cancelControllerLearn | nein | nein | nur ControllerTable und Eingang |
| Loop-Material am Kopf und an der Wellenform | undoAudioLoopPassUndoable/clearAudioLoopUndoable (versionsgebunden) | ja | ja | — |
| Loop-Einstellungen (Takte, Schlagvorgabe, Phasenmodus, Verkürzung, Eingang, Gate) | Rack setAudioLoopSettings | nein | ja | — |
| Controller-Zuweisungen (Lernen, Bearbeiten, Löschen; v1.20.453) | Engine `setChannelControls` → Rack `setControls` (ganze Liste vorher/nachher) | ja | ja (Rack) | nein; `publishControllerTable` an `LiveKeys.controls` |
| Kanal-Automation im Editor (Punkt, Kurvenart, Modus, Löschen, Anlegen; v1.20.382) | Engine `setChannelAutomation(…, ifCurrent:)`: nur auf dem Stand des Gestenbeginns, sonst abgelehnt mit Hinweis, ohne Undo | ja | ja (Rack) | über `onAutomationChange` |
| Plug-in-Regler unter der Spur (Anlegen, Punkte, Aus/Read, Entfernen) | setChannelAutomation mit ifCurrent, pro abgeschlossener Geste eine Kurve. Reines Read, Rückgabe und Klangschutz erzeugen kein Undo und kein Dirty | ja | ja (Rack) | onAutomationChange |
| Kanal-Automation Touch/Latch/Write | Engine `commitAutomationSessions` je Ziel | ja | ja (Rack) | über `onAutomationChange` |
| Mixer-Handwert (Fader, Pan, Send) | Rack | nein | ja | — |
| Dokument ersetzen (Öffnen, Neu, Version wiederherstellen; v1.20.384) | vorher `settleMIDIRecordingForReplacement`: laufender MIDI-Take bis jetzt geschrieben (wie vor Undo), sonst Abbruch mit Hinweis | — | — | — |
| Loop-Material laden (Audiodatei, v1.20.33) | Engine `importAudioLoopUndoable` (versionsgebunden) | ja | ja | — |
| Loop-Aufnahme (v1.20.37) | Engine `registerLoopTake` nach `loopTakeFinished` (erste: Leeren, Redo mit Schlaglänge und Anker; Overdub: letzter Durchgang, versionsgebunden) | ja | ja | — |
| Effekt ziehen (verschieben/tauschen/kopieren, v1.20.37) | Rack `transferEffect` | nein | ja | — |
| Learn (Akkord in Step, v1.20.37) | Engine `handleLearnKey` → ModelWriter `.setSteps` | ja | ja | — |
| Abspielart; Slice-Modus beim Wählen einer Loop-Spur als Ausgang (v1.20.30/32) | Rack | nein | ja | — |
| Mixer (Pegel, Pan, Mute/Solo Kanal, Kanal-EQ), Plug-ins, Effektkette, Sampler-Instrument laden | Rack | nein | ja | Routing |
| Aux-Kanal anlegen/entfernen, Aux-Eingang wählen, erneut verbinden (v1.19.0) | Rack `addAuxChannel`/`removeChannel`/`setAuxInput`/`retryAuxInput` | nein | ja | Routing |
| Bus anlegen, Send wählen, Pegel, Pre/Post | Rack | nein | ja | Routing bei Zielwechsel |
| Bus entfernen, Kanalausgang auf Bus | `removeBusUndoable`, `setChannelOutputUndoable` | ja | ja | Routing |
| Takes wählen und entfernen | `setLinearRegionsUndoable` oder ModelWriter | ja | ja | je Medium |
| Step- oder lineare MIDI-Spur mit Ausgang | addRoutedTrack, Einrichtung vor Einfügen, InstrumentRemoval nur für neu angelegten Kanal | ja, ein Schritt | ja | ja |
| Loop im Pattern stumm | setPatternLoopMute prüft Zeile, Kanal und Pattern, ModelWriter ändert nur diese Instanz | ja | ja | ja |
| Loop-Datei auf neue Spur | importAsNewLoop liest vor dem Anlegen, Struktur-Undo bewahrt Kanal und Material | ja | ja | ja |
| Werkzeuge einrichten und Befehl kopieren | ausschließlich Anzeige, Finder und Zwischenablage | nein | nein | nein |
| Werkzeuge | Übernahme gruppiert einschließlich Ziel und ggf. neuem Instrument, Lauf ohne Undo | Übernahme ja | bei Änderung | je Aktion |
| Bounce | Dateiexport | nein | nein | eigener Abspielplan |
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
| Würfelart/Neu würfeln (v1.20.199) | `ModelWriter` `.setDiceSeed` | ja | ja | bei Playback |
| Einfrieren/Auftauen (v1.20.113, auch automatisch) | Engine `freezeChannel`/`thawChannel` → Rack `setFreeze` | nein | ja (Schalter `frozen`) | ja |
| Lineare Audiospur anlegen/entfernen (v1.20.175) | Engine `addLinearAudioTrackUndoable`/`removeLinearAudioTrackUndoable` → Rack `addLinearChannel`/`takeLinearChannel`/`putLinearChannel` (Identität bleibt, Dateien bleiben) | ja | ja | Routing |
| Regionen der linearen Spur (Import, Entfernen, v1.20.175) | Engine `setLinearRegionsUndoable` → Rack `setLinearSettings` | ja | ja | — |
| Aufnahme-Take der linearen Spur (v1.20.176) | `LinearAudioController.onTake` → Engine `addLinearTake` → `setLinearRegionsUndoable` | ja (je Take) | ja | — |
| Lineare Spur im Mixer löschen (v1.20.177, jeder Weg ab v1.20.179) | `MixerView` → Engine `removeLinearAudioTrackUndoable` (wie Arrangement) | ja | ja | Routing |
| Region der linearen Spur entfernen (v1.20.179) | Engine `removeLinearRegion(id, region:)` gegen den aktuellen Stand → `setLinearRegionsUndoable` | ja | ja | — |
| Region der linearen Spur verschieben/kürzen (v1.20.183), blenden/Pegel (v1.20.195) | Engine `editLinearRegion(id, region:, change)` gegen den aktuellen Stand; Undo/Redo ersetzen nur diese Region an ihrem Platz | ja | ja | — |
| Regionen der linearen Spur (Take, Import, Entfernen; ab v1.20.180) | Undo/Redo setzen nur die Regionen, die Eingangswahl bleibt; doppelte Kennungen werden beim Laden eindeutig | ja | ja | — |
| Lineare Spur scharf / Eingang (v1.20.176) | Engine `toggleLinearArm` → `LinearAudioController.setArmed` (Laufzeit); `setLinearInput` → Rack `setLinearSettings` | nein | Eingang ja, scharf nein | — |
| Lineare Spur Mithören / Gate (v1.20.321) | Engine `setLinearMonitor` / `setLinearGate` → Rack `setLinearSettings` | nein (wie Loop) | ja | — |
| Lineare MIDI-Spur anlegen/entfernen (v1.20.220) | Engine `addLinearMIDITrackUndoable`/`removeLinearMIDITrackUndoable` (dieselbe Instanz) | ja | ja | ja |
| Lineare MIDI-Spur: Regionen, Noten | `ModelCommand.setRegions` (Piano Roll, `addLinearMIDIRegion`, `editLinearMIDIRegion`, `removeLinearMIDIRegion`) | ja | ja | bei Playback |
| Lineare MIDI-Spur: Ausgang, Name | Engine `setLinearMIDIOutput`, `renameLinearMIDITrack` | ja | ja | bei Playback |
| Lineare MIDI-Spur: Stumm, Solo | Engine `toggleLinearMIDIMute`/`toggleLinearMIDISolo` | nein | ja | bei Playback |
| Laden/Neu | Engine Preset-IO | leert Undo | nein | ja |
| Letzte Spur eines Instruments löschen (Zeilen, lineare MIDI-Spur, Pattern-Tausch einschließlich Assistent) | Engine `InstrumentRemoval` prüft die weggefallenen Ziele gegen alle Patterns und linearen MIDI-Spuren; Freeze, Aux und weitere Verweise schützen den Kanal mit Hinweis | ja: ein Schritt mit der Spur (UUID, Mixerplatz, Kanalwert, AU-Zustände neu geladen); Pattern-Tausch nur unter ruhendem Transportbesitz | ja | Routing und Struktur |
| Instrument im Mixer löschen | `removeMixerChannelUndoable`; Spuren behalten die fehlende ID (`.missing`, stumm) | ja (verbindet die Spuren wieder) | ja | Routing |

**Kanalzug und AU-Presets.** Auf Main sichert `captureStates(only:)` vor dem Export und vor dem
Kanaltausch die lebenden AUs. `ChannelStripSetting.read` prüft Version 1, Komponententypen,
Property-Lists, EQ, Rate und Sends vor jeder Mutation. Keine Datei liefert Instanz-IDs.
Nur Undo/Redo setzen die zuvor vergebenen Effekt-IDs wieder ein. Busse brauchen genau einen
gleichnamigen Treffer. Der Ausgang wird zuerst geschaltet, damit eine abgelehnte Verbindung
den übrigen Zug unverändert lässt. Instrumente und Effekte laden über die regulären
Aufträge mit Request-ID bzw. Token, einschließlich Helper und `.missing`.
Ein Preset-Schritt hält Daten und Komponentenkennung, keine AU. Bei Effekten folgt er der
Instanz-ID. Ein gültiger, noch ausstehender Ladeauftrag liest den inzwischen durch Undo
aktualisierten Zustand aus dem Modell. Im Render- und Clock-Pfad findet kein Dateizugriff statt.

Instrument löschen/wiederherstellen (v1.20.473, Codex 16): Main; Rack-Abbau trennt die AU, deaktiviert die Queue, verwirft vorgemerkte
Ereignisse und wechselt die Belegungsepoche; das Notenbuch schließt Noten ab. `captureStates(only:)` sichert nur den Kanal; Undo
installiert den Kanalwert (Sends, Busausgang, Automation, Controller) und lädt Instrument und Effekte mit neuen Ladeaufträgen.

Neue Aktionen: Zeile ergänzen. Undo heißt immer identitätsgebunden mit gemerktem Vorzustand
(keine Gegenbewegung mit Indizes, keine Wiederholung nicht-deterministischer Aktionen).

<a id="aufnahme"></a>

## Steps, MIDI-Regionen und Aufnahme

### Gruppen je Spur und Notenwerte (ab v1.18.31)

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

### Gruppierung und Steplänge „Gruppe" (ab v1.18.30)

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

### Lange Steps (ab v1.18.29)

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

### Eingangsgrenzen und Anzeigezeit (ab v1.20.94–97, Codex R28-01/02, Nachprüfungen 28b–28d)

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

### MIDI-Aufnahme: Pulseinträge, veröffentlichter Fortschritt, Grenzen, Schreibautorität (ab v1.20.102/105, Codex R28-03/04, R28b-05, R28f, R28g, R28h, R28i, R28j)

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

### MIDI-Spuren mit Regionen, Piano Roll, Aufnahme (ab v1.20.93)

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

### Lineare MIDI-Spuren (ab v1.20.220, Etappe 5)

Eine lineare MIDI-Spur ist eine `TrackData` mit MIDI-Lane (`LaneData.isLinear`, optionaler Lane-Schlüssel `linear`),
die in keinem Pattern steckt: `SequencerEngine.linearMIDI` (`LinearMIDIState`, isoliertes `@Published`), in der
Projektdatei unter dem optionalen Schlüssel `linearMIDI` (ältere Versionen ignorieren ihn). Regionen liegen an fester
Lage im Stück in Ticks ab Takt 1 (960 je Viertel); Grenze `MIDITime.maxLinearTicks` (64 Szenen × 64 Takte 4/4) statt
64 Takte, Snapshot höchstens `maxEventsPerLinearLane` Ereignisse, je Puls `maxNotesPerPulse` wie MIDI-Spuren.

Wiedergabe: Main legt je Spur einen `LinearMIDISnapshot` (Ereignisse aus `midiEventsBudgeted`, Route, Epoche,
Kanal, Stumm/Solo) in `PlaybackStateBundle.linear`. Der Tick berechnet je Puls den Song-Puls
(`rtSongBase + pulse − rtPhaseOrigin`, rundum `mod rtSongPulses`) — dieselbe Lage, die die Taktanker der linearen
Audiospur tragen — und gibt die Ereignisse dieses Song-Pulses vor den Pattern-Spuren aus (binäre Suche, gemeinsames
Budget je Tick, `NoteOutput.sendNote`). Ohne Song-Lauf (`rtSongBase < 0`) und ab dem Songende nichts. Positionieren,
Cycle und Schleife folgen damit ohne Sonderfall; Noten, die vor einem Sprung begonnen haben, werden nicht
nachgeschlagen (Konzept 3). Ein Solo einer linearen Spur zählt zu `PatternSnapshot.hasSolo`. Verwaister Ausgang und
eingefrorener Zielkanal: stumm. Einfrieren eines Kanals, den eine lineare Spur mit Noten spielt, wird abgelehnt
(der Take enthält sie noch nicht).

Bearbeiten: Piano Roll, Schreibweg `ModelCommand.setRegions` mit Undo und Schreibautorität wie MIDI-Spuren (die Spur
ist dieselbe Klasse). Arrangement: Kopf (Name, Stumm, Solo, Rechtsklick Ausgang/neue Region/umbenennen/entfernen).
Doppelklick auf eine Region öffnet die Piano Roll. Für Bewegungen gilt RegionSnap.
Logic und DAWproject führen lineare MIDI-Spuren separat.

Lineare Aufnahme verwendet ebenfalls MIDIRecorder und die Pulsbelege.
Spur-ID, Sitzung, Belegung und Aufnahmegrenze vor dem Schreiben prüfen.
Vor Undo den Take abschließen. Während der Geste keinen zweiten Schreiber zulassen.

### Metronom und Einzähler (v1.20.333)

- `MetronomeCore` (Render): eigener `AVAudioSourceNode` am Main-Mixer (`InstrumentRack.installMetronome`, neu bei
  Formatwechsel in `rebuildGraph`; `metronomeWanted` hält die Engine auch ohne Kanäle am Laufen). Zeitbasis wie die
  lineare Quelle (`DeviceClockBox`), Lage aus `HostSync.state` am Blockanfang und -ende: Klick auf jeder Zählzeit
  (96/Nenner Pulse) im Takt des Blockanfangs, über den Taktstrich im Takt des Blockendes; Sitzungsbeginn mitten im
  Block zählt die Zählzeit auf dem Startpuls. Eins betont. Nur Atomics, feste Puffer (keine Arrays, keine Closures mit
  Fängen im Render).
  Seit v1.20.334: Stützpunkte alle 32 Frames, je Stützpunkt `HostSync.state` (Tempo und Abschnitt des dort
  geltenden Ankers); Zählzeit = (Sitzung, Taktbeginn, Schlag im Takt). Wechselt sie, klickt es auf ihrem Anfangsframe
  (aus Puls und Tempo zurückgerechnet, auf das Intervall begrenzt); Einstieg mitten in einem Schlag klickt nicht. Der
  letzte Stützpunkt eines Blocks ist der erste des nächsten. Der Knoten hält `MetronomeCore` und `HostSync` selbst
  (`RenderRetain`), An-/Abhängen über `AudioGraph` mit `paused`.
- Send-Umbau (Pre/Post, Zielwechsel, Ablösen) bei laufender Engine immer mit `paused` (v1.20.334), nicht nur bei
  Plug-ins im Hilfsprozess.
- Einzähler: `play()` → `prepareCountIn` (Einzähler an, eine Spur scharf, Stillstand, interne Clock): erster Tick
  `T0 = jetzt + Tick + Weckmarge + Zusatzvorlauf + 50 ms + Zählzeiten`, Tempo/Taktart der Startstelle
  (`countInPlan`). `ClockSource.start(token:firstTickAt:)` plant den ersten Tick dort (nie früher als sonst möglich);
  `MetronomeCore.setCountIn` (Folgenummer) klickt die Zählzeiten davor. `stop()` verwirft ihn; der Stopp braucht keinen
  Tick (Abschluss auf Main), ein noch wartender Clock-Thread endet beim Aufwachen an seiner Generation.
- „Nur bei Aufnahme“: `refreshMetronomeArm` (lineare Spuren, Performance per Combine; MIDI-Aufnahme in `toggle`/`disarm`;
  Loop-Spur in `toggleAudioLoopRecording`; jeder Start).

### Wellenform während der Aufnahme (v1.20.332)

- `LiveTakeWave` (in `LinearRecorder`): Eingangs-Render schreibt je `bucketFrames` (512) Frames Spitze unten/oben in festen
  Speicher (`capacity` 2¹⁷, danach wächst die Anzeige nicht weiter; die Aufnahme läuft weiter), `count` mit `.releasing`.
  `begin` (Take-Beginn, Startpuls wie die Lage des Takes) zählt `generation` vor und nach dem Zurücksetzen; `end` beim
  Take-Ende. Main liest mit `read(seen:from:)` nur neue Abschnitte und verwirft eine Lesung bei geänderter Generation.
- Anzeige `LinearLiveTakeView` (NSView am `MeterTicker`) im Arrangement (fester Maßstab) und in der Pattern-Zeile
  (Abschnitt auf die Breite), nur bei scharfer Spur. Abspielpunkt der Pattern-Zeilen: `ArrangementPlayheadView.section`.

### Punch und Takes (v1.20.464)

- Punch-Bereich = Cycle-Marken. Main veröffentlicht Bereich und Schalter als ein 64-Bit-Wort (`LinearRecorder.punch`);
  der Eingangs-Render schneidet an den latenzkorrigierten Teilblöcken des Taktankers. MIDI über die Pulsbelege.
- Takes: Durchläufe derselben Spur/Scharfschaltung/Sitzung/Cycle-Lage als Alternativen einer Region (Schlüssel `takes`,
  strikt geprüft). Wiedergabe und Export nutzen nur den gewählten Take. Teilen/Verbinden mit Alternativen gesperrt.
- Undo: Take wählen/Andere löschen je ein Dokumentschritt (Audio `setLinearRegionsUndoable`, MIDI `ModelWriter`).
  Punch-Schalter ohne Undo.

<a id="audio"></a>

## Lineares Audio und Dateien

### Ende im Kartenlauf

`LinearAudioController.edgeHost` prüft die Sitzung vor dem Mischen und
vor der Ausgabe nochmals. Für beendete Sitzungen gilt das hinterlegte Ende.
Vor der Ablage zählt die frühere Kante von Tick und gewonnenem Stopp.
Fehlt die Siegerkante oder wurde die Sitzung verdrängt, ist die sichere
Grenze null. Nur der Gewinner darf seine Kante publizieren. Ein Ende,
das erst nach dem letzten Lesen sichtbar wird, kann das schon freigegebene
Teilstück von höchstens 4096 Frames nicht zurückholen.

### Dateien hineinziehen (ab v1.20.319)

- Ablageziele: Zeilen von `LinearLanes` (Audio), `LinearMIDILanes` (MIDI), Zeilen von `LinearPatternRows` (Lage =
  Abschnittsanfang + Anteil der Breite) und `NewTrackDropZone` unter den Arrangement-Spuren (neue Spuren). SwiftUI-`onDrop`
  mit Ort wie auf der Loop-Spur; `FileDrop.load` sammelt die URLs in Zugreihenfolge und ruft auf Main.
- Schreibwege: Audio über `importLinearAudio(_:into:atPulse:)` (Umrechnen im Hintergrund, Bindung an Spurbelegung und
  Rate wie beim Menü-Import, alle Dateien eines Ablegens in einem `setLinearRegionsUndoable`); MIDI über
  `ModelCommand.setRegions` (Aufnahme-Besitz `regionsFree` geprüft). Neue Spuren mit ihrem Anlege-Undo; MIDI in einer
  Undo-Gruppe; Audio seit v1.20.322 erst nach dem Umrechnen, Spur und Region in einer Undo-Gruppe
  (`importLinearAudioAsNewTrack`, R74-08). Ablegen trägt das Dokument beim Loslassen; ist ein anderes geladen,
  geschieht nichts (R74-09). Der Leser lehnt abgeschnittene Spuren und SysEx ab, beendet den laufenden Status mit
  Meta/SysEx und begrenzt die Zeit auf `maxFileTicks` (R74-04/10).
- Falsche Dateiart auf einer Spur: Hinweis, die passenden Dateien werden trotzdem eingesetzt. `UTType.midi` gehört zu
  `.audio` — die Art wird deshalb zuerst auf MIDI geprüft.
- MIDI-Dateien liegen musikalisch (Ticks je Viertel umgerechnet auf 960), das Tempo der Datei wird nicht gelesen.
  SMPTE-Zeitbasis und Format 2 werden abgewiesen.

### Lineare Spuren in der Pattern-Ansicht (ab v1.20.318)

- `LinearPatternRows` beobachtet nur Spurlisten (`LinearRowsState`, `LinearMIDIState`), `SongState`, `TransportState`
  und `MIDIRecordState`. Der Ausschnitt (`PatternSectionWindow`) ist ein ganzer Abschnitt und wechselt mit
  `playingScene` — kein Bildtakt, kein Playhead in dieser Zeile.
- Köpfe sind dieselben Bausteine wie im Arrangement (`LinearAudioHeaderRow`, `LinearMIDIHeaderRow`); Änderungen am
  Kopf gelten für beide Ansichten.

### Aufnahmetaste, Lampe, Kopf der linearen Audiospur (ab v1.20.317)

- `RecordKey`/`RecordLamp` (Views/RecordKey.swift) für Loop- und lineare Spuren; der Zustand kommt als `RecordPhase`
  (Loop: `AudioLoopDisplay.Status.recordPhase`; linear: scharf, bei laufendem Transport „nimmt auf“). Blinken nur
  als Ebenen (`BlinkLayerHost`), die Lampe nimmt keine Klicks an.
- Eingangspegel linear: `LinearRecorder.meterInput` im Eingangs-Render (nur Atomics und `vDSP_maxmgv`, keine
  Allokation), nur solange scharf (der Eingang läuft nur dann). Anzeige über `InputPeakSource`.
- Zeilenhöhe `ArrangementView.linearRowHeight` gilt für Kopf und Regionen der linearen Audiospur.

### CoreAudio-Eigenschaftsmeldungen nie auf Main (ab v1.20.435)

CoreAudio ruft einen mit `AudioObjectAddPropertyListenerBlock` angemeldeten Block synchron auf der angegebenen
Warteschlange auf und wartet im HAL-IO-Thread darauf. Gibt Main zugleich eine Audio-Einheit frei (`AVAudioEngine`-Deinit,
`AudioComponentInstanceDispose`), wartet Main auf denselben HAL-Thread: Stillstand ohne Ende (im Volllauf nach
Sleep/Wake belegt). Regel: jeder Listener-Block wird auf `CoreAudioListener.queue` angemeldet und abgemeldet und reicht
nur per `main.async` weiter (`CoreAudioListener.onMain`); die Block-Argumente gelten nur während des Aufrufs und werden
nicht weitergegeben. Neue Listener nur über diesen Weg. Weil die Zustellung verzögert ist, prüft jeder Main-Block, ob seine Anmeldung noch gilt
(Eingangs-Engine: `engine === sender`; Diagnose: `listenerGen` und `isRecording`).

### Hängerwächter und Beenden mit Grund (ab v1.20.316)

- **`HangWatchdog`** (Engine/HangWatchdog.swift): eigener Thread (Utility) schickt alle 0,5 s eine Anfrage an
  Main. Bleibt sie länger als 2 s offen — gemessen ab dem Absenden, damit ein verschlafener Wächter (App Nap)
  keinen Hänger vortäuscht —, schreibt er einmal je Hänger die letzten 12 Spuren ins Systemprotokoll
  (`com.firstoffifth.sequencer`, Kategorie `hang`), beim Ende die Dauer.
- **Spuren** (`HangWatchdog.mark`): Klick, Rechtsklick und Taste über einen lokalen Ereignismonitor (Fenster,
  getroffene Ansicht; das Ereignis wird nicht verbraucht), dazu Engine-Vorgänge mit Anfang und „fertig“: Editor
  öffnen/schließen, Instrument setzen, Effekt einsetzen/entfernen, Kanal entfernen, Audio-Engine Start/Stopp,
  Scharfschalten linear, Beenden. Spuren nehmen eine Sperre: nie aus Tick-, Render- oder MIDI-Thread setzen.
  Neue blockierverdächtige Vorgänge (AVAudioEngine-Umbau, Plug-in-Aufrufe auf Main) bekommen eine Spur.
- **Beenden:** jedes `.terminateCancel` bzw. `reply(false)` ohne Entscheidung des Nutzers zeigt `refuseQuit` mit
  Grund (nach der Rückgabe an AppKit). Warten auf einen Aufnahmeabschluss steht in der Statusleiste. Ohne Meldung
  bleiben: Abbrechen im Speichern-Dialog oder in einer Rückfrage, Schreibfehler (meldet `finishWrite`).
- **Nachstellung** `NAMPlayerReproTests` nur mit `TEST_RUNNER_FOF_NAM_REPRO=1` (öffnet Gerät mit Eingang).

### Lineare Audiospur: Streaming (ab v1.20.166)

- **Vorladen in Paketen** (ab v1.20.173; ab v1.20.174 entscheidet allein die Wiedergabe; Nachprüfung 8 in
  v1.20.175). Je Spur ein fester Vorrat von Paketen (`AudioStreamConfig`: 1024 Frames Stereo-Float; Anzahl =
  2 × (Vorlauf + größter Aufruf 4096 + 1 Paket) + 4 Sprungziele + Aufträge eines Aufrufs; beim Anlegen beschrieben;
  Abtastrate fest je Spur und Leser; bei 192 kHz 394 Pakete ≈ 3 MiB je Spur). **Besitz:** alle freien Pakete gehören
  der Wiedergabe. Sie erteilt Aufträge (Kopf: Art Haupt/Neue Fassung/Ziel, Folge bzw. Zielnummer, Satz, Lage,
  Länge, Kartengeneration) über `urgent` (Hauptfolge, neue Fassung) bzw. `background` (Ziele) an den Lese-Thread
  und bekommt sie gefüllt über `done` zurück; dazwischen gehört das Paket allein dem Lese-Thread. Warteschlangen
  (`AudioPacketQueue`) je ein Schreiber und ein Leser, Kapazität ≥ Vorrat. Bilanz im Ruhezustand
  (`_ownershipIsExact`): jede Nummer genau einmal in Freiliste, Listen oder einer der drei Warteschlangen.
- **Karten und Dateien:** Main legt jede Kartenfassung (`AudioRegionMap`, unveränderlich, Generation) unter einer
  Sperre ab; die Wiedergabe meldet am Ende jedes Aufrufs die Generationen, die sie benutzt (`inUse`, sieben Plätze:
  laufende Hauptfolge, offene neue Fassung, vier Sätze, gesicherte Revision; ab v1.20.176, Codex R9a-04). Ab
  v1.20.178 (Codex R9c-02): die Plätze 0–5 als ein Satz unter einem Seqlock (`inUseEpoch`; Main liest nur ruhige
  Sätze, sonst gibt es diesmal nichts frei), Platz 6 als Hazard: jeder Aufruf meldet die Revision, bevor er sie
  benutzt, und prüft danach, ob sie noch die neueste ist (`acquireRev`, `mapRev` sequentiell konsistent).
  Vorbereitete Sätze nehmen diese gesicherte Revision. Eine Fassung, die von der neuen Fassung oder einem Satz in
  die Hauptfolge wechselt, steht so in jedem gelesenen Satz an einer der Stellen. `idle()` setzt die erwartete
  Lage zurück: die nächste Wiedergabe beginnt mit einem Sprung.
  `pruneMaps` behält nur diese und die neueste — höchstens acht Karten, auch bei Edits schneller als `editLead` und im
  Stillstand (dort zählt die Hauptfolge nicht: die nächste Wiedergabe beginnt mit einem Sprung). Fehlt dem
  Lese-Thread eine Generation (zwischen Auftrag und Meldung abgelöst), kommt das Paket als nicht gefüllt zurück
  (`skipped = 2`): für Hauptfolge, übernommene neue Fassung und übernommenen Satz beginnt die Folge mit dem nächsten
  Aufruf neu (Sprung), ein vorbereiteter Satz wird neu angefordert, eine offene neue Fassung fordert ab der Kante
  neu an. Generation 0 = keine Regionen (Stille, gefüllt). Dateikennungen gelten im Namensraum der Spur
  (`AudioStreamTrack.files`, fest); ein Leserwechsel behält ihn.
- **Lese-Thread** (`AudioStreamReader`) führt nur aus. Je Auftrag: abgelöste Folge oder verfallener Bereich →
  ohne Lesen zurück, ausdrücklich als nicht gefüllt (`skipped = 1`; Haupt: `liveMainSeq`, Edit: `liveEditSeq` oder
  die übernommene Fassung `liveEditMerged`; verfallen = endet vor `livePos` = nächste Spielstelle minus
  `slipLimit`, ab v1.20.178). Der Leser liest erst die Folge, dann die Spielstelle; ein Sprung löscht die
  Spielstelle, bevor er die neue Folge veröffentlicht (Codex R9c-01). Liegt ein Auftrag ganz vor der nächsten
  Spielstelle, liest der Leser nur den Spielraum des Gleichlaufs (`tail`) und zählt ihn nicht gegen die
  Paketgrenze. Harte Grenze: höchstens `maxTakesPerPass` (Vorgabe 4 × Paketgrenze) entnommene Aufträge je
  Durchlauf, gefüllt oder nicht (R9c-03). Die
  Wiedergabe macht neue Folgen sichtbar, **bevor** sie deren erste Aufträge erteilt (`publishSeqs`, Codex R9a-02);
  ein nicht gefüllter Rückläufer wird nie als Deckung angenommen, sein noch nötiger Bereich wird neu angefordert.
  Sonst aus der Karte füllen, stille Frames je Ursache in zwei Bitfeldern je Paket (Lesefehler, falsche Rate;
  ein kurzer Read — auch null Frames oder ein Fehler nach der Längenprüfung — kennzeichnet nur das Fehlende bis zum
  bekannten Dateiende, Codex R9a-05). Nach einem Lesefehler (auch einem geworfenen Read nach der Längenprüfung,
  `thrown`) wird die Datei geschlossen und nach `retryPasses` neu geöffnet; Fehlerframes nur bis zur bekannten
  Dateilänge, auch während der Wartezeit (R9c-05). Die Wartezeit endet mit der letzten Abmeldung des Namensraums
  (R9a-06). **Rückforderung** (R9c-04): ein nicht gefüllter Rückläufer wird erst seiner Folge bzw. seinem Satz
  zugeordnet; ein vorbereiteter Satz startet immer neu, die Hauptfolge fordert ab max(Anfang, Spielstelle −
  `slipLimit`) und überspringt dabei schon Gedecktes. Beabsichtigt doppelt: bei der Übernahme eines teilweise
  vorbereiteten Satzes fordert die Hauptfolge dringend an, was noch in der Vorbereitung liegt (Ankunft füllt nur
  Fehlendes). Zuteilung: Spuren reihum mit
  wechselndem Anfang, je Runde ein Auftrag je Spur, dringend vor Vorbereitung. Arbeitsgrenze je Durchlauf:
  `maxPacketsPerPass` gefüllte Pakete (nicht gefüllte zählen nicht, ihre Zahl begrenzt der Vorrat; `skippedCount`),
  `maxReadsPerPass` Dateizugriffe plus höchstens die Abschnitte des Pakets, in dem die Grenze erreicht wird
  (≤ `packetFrames`). Exklusiv: je Spur ein Leser (`owner`), je Namensraum ein Leser (`AudioStreamFiles.owner`),
  `add` prüft die Rate. `remove` hält die Durchlaufsperre und entscheidet „letzte Spur des Namensraums“ samt
  Freigabe unter derselben Sperre wie `add` (Codex R9a-01); wartende Aufträge bleiben für den nächsten Leser; ein
  zerstörter Leser gibt Spuren und Namensräume frei. Ein einzelner blockierender Dateizugriff hält den Durchlauf auf
  (Belastungsannahme).
- **Wiedergabe** (`render(session:frame:frames:jump:l:r:)`, Echtzeit, keine Sperre/Speicheranforderung/Datei/Karte):
  zusammenhängender Bereich, Kanten teilt der Aufrufer. Ablauf je Aufruf: Rückläufer abholen (höchstens die beim
  Eintritt vorhandenen) → Ziele abgleichen → bei Kante springen → Edit-Kante → mischen (stille Frames aus den
  Bitfeldern zählen) → Aufträge (höchstens `jobsPerRender`) → Nutzung melden. Abweichungen bis `slipLimit` (4
  Frames) von der erwarteten Lage sind kein Sprung (Gleichlauf); so viele Frames hinter der Spielstelle bleiben
  Pakete gehalten. Im Stillstand `idle()`.
- **Sprung:** neue Sitzung, Abweichung > `slipLimit` oder `jump ≠ 0`. Übernommen wird nur der Satz mit genau der
  Nummer `jump`, der an der Lage beginnt, mit der aktuellen Generation gefüllt ist und dort ein lückenloses Präfix
  hat; das Präfix klingt, ein Rest des ersten Aufrufs ist still und gezählt; die Hauptfolge fordert ab dem Ende des
  Präfixes dringend an (später eintreffende Satzpakete füllen nur noch Fehlendes). Ohne Satz: der Sprungaufruf ist
  still (gezählt), angefordert wird ab dem nächsten Aufruf. **Wiederanlauf** (Codex R9a-03): nach jedem Aufruf
  beginnt die Anforderung frühestens an der nächsten Spielstelle; verfallene Aufträge gehen ungelesen zurück. Mit
  einem gefüllten Paket je Aufruf klingt so der zweite Aufruf (Test `coldStartCatchesUpWithOnePacketPerPass`). Ziele: 4 Plätze, Folgesperre
  über Nummer/Lage/Ende (seq_cst); Satz höchstens `cueFrames`, Ende = Ende der Zielfolge. Zurückgezogene Sätze
  bleiben übernehmbar, bis ihr Platz gebraucht wird. Ein Cycle kürzer als ein Aufruf wird nicht unterstützt (Cycle
  ≥ 1 Takt).
- **Regionenänderung (Edit-Kante):** neuere Generation → neue Fassung ab `Kante = Spielstelle + editLead` (100 ms)
  bis zum Vorlauf; die alte Folge läuft weiter. Übernahme, sobald die neue Fassung ab der Kante lückenlos bis zum
  Ende des Aufrufs vorliegt, genau an der Kante; sonst rückt die Kante an das Ende des Aufrufs (nie Lücke, nie
  zurück). Ein Sprung beginnt mit der aktuellen Generation (die neue Fassung kann dann vor der alten Kante
  klingen). Die 100 ms gelten für die durchlaufende Wiedergabe als frühester Zeitpunkt, nicht als harte Grenze.
- **Zähler** (für tatsächlich ausgegebene Frames): `underrunFrames`, `failedFrames`, `mismatchFrames`;
  `poolExhausted` (Auftrag mangels Vorrat verschoben).
- **Entscheidungen Stephan (06.12.2026):** Kaltstart ohne Vorrat = kurze Stille, Edit-Latenz 100 ms, bis 64 lineare
  Spuren bei 44,1–192 kHz.
- **Anbindung (Etappe 3b, ab v1.20.175, `LinearAudioController`; Nachprüfung 9b in v1.20.177):** je Kanalplatz
  eine `LinearSource` (lebt so lange wie der Controller; nach Ratenwechsel im Ruhestand, damit ein Quellknoten nie
  ein freigegebenes Objekt erreicht), ein Lese-Thread und ein Namensraum je Abtastrate. Der Quellknoten
  (`installLinearSource`) glättet die Gerätezeit (`DeviceClock`), zieht die Kettenlatenz vor (`outputAdvance`, wie
  beim Loop-Kern) und ruft `LinearSource.render`; eine Lücke der Geräteuhr (`discontinuity`) setzt neu an.
  **Kanten:** der Block wird an Ankern und am Sitzungsende geteilt (`BarClock.Window.segment`); ein Start oder
  Stopp mitten im Block gilt ab genau diesem Frame. Das Songende setzt der Takt-Thread selbst (`BarClock.stop` am
  Endpuls, nur nach unten per Vergleich-und-Tausch; der Anker am Endpuls trägt keine Song-Lage) — nicht erst Main.
  **Lage:** am Taktanker `songPulse + (h − host) / pulseTicks` Pulse mal `framesPerPulse`. **Tempo** (ab v1.20.179,
  Codex R9d-05): jede Karte trägt das Tempo, für das ihre Frames gelten (`setRegions(_, tempo:)`, Ring der jüngsten
  Generationen); Tempo und Frames je Puls liest die Quelle als ein Paar (`TempoStamp`, Seqlock), Main setzt erst die
  Karte, dann das Paar (das Paar nur, wenn es sich ändert: ein reiner Regionsedit schreibt den Stempel nie, R9h-05).
  Die Fassung ist das volle Paar aus Ticks und Frames je Puls (je Kartengeneration beide gespeichert, ab v1.20.184
  ohne Schlüssel) — gleiche gerundete Ticks bei anderem Tempo sind eine andere Fassung (R9h-04, R9i-08). Der Baustein übernimmt nur Karten der gelesenen Fassung (`acquireRev(tempo:)`), sonst bleibt
  die zuletzt übernommene — trägt auch sie ein anderes Tempo, bleibt der Block gezählt still (`tempoMissFrames`) und
  die Spur setzt mit der passenden Fassung neu an (ab v1.20.180, R9e-03); während Main den Stempel schreibt, behält
  der Stillstand die übernommene Karte. Jede neue Tempofassung (Ticks oder Frames je Puls, R9g-05), Belegung oder Transportsitzung gibt dem
  Vorlade-Baustein eine neue Sitzung (`streamSession`): er setzt mit einem Sprung neu an und spielt nie Pakete einer
  älteren Fassung weiter, auch wenn die Lage fast gleich bleibt (R9f-03). Offen: Cue-Lagen und `runEnd` sind nicht
  an die Kartenrevision gebunden. Neue Transportsitzung: Neuansatz der Quelle, auch bei fast gleicher Lage (R9d-07).
  Externe Clock (Stand v1.20.184): ein 0xFA/0xFC setzt die Kante (Paketzeit plus Vorlauf, `extStopEdge`) VOR dem
  Übergang, auf dem MIDI-Thread, und zwar in der Entscheidung des CAS selbst: nur wenn der Zustand, auf dem der CAS
  aufsetzt, running → stopping ergibt, mit der Transportsitzung dieses Zustands (`extStopEdge` = Kante und Sitzung als
  Doppelwort). Main übernimmt sie nur für die Sitzung, die er abschließt; ein Befehl, der nicht selbst stoppt, schreibt
  nichts und nimmt nur seine eigene zurück (R9i-02, R9j-02, R9k-01). Das Taktankerfenster trägt seine Transportsitzung
  (`beginSession(transport:)`); der MIDI-Thread senkt nach gewonnenem CAS das Fenster dieser Transportsitzung
  (`stop(at:transport:)`), und ein Tick, der das Fenster erst danach beginnt, übernimmt die ausstehende Kante selbst
  (`TickKernel.extStopEdge`, beide Seiten mit voller Ordnung — einer sieht den anderen; R9l-01). Wer den Stopp
  gewonnen hat, steht ab v1.20.189 im Transportwort selbst: `extStop` (Bit 31, nur in `stopping`; Aktivierung 25 Bit)
  setzt der externe Stopp-CAS, der lokale nie. Tick und Main übernehmen die vorab eingetragene Kante genau dann, wenn
  das Wort `stopping·extStop` für ihre Sitzung zeigt — kein nachträgliches Markieren, kein offener Versuch (R9m-01,
  R9n-01/02). Beide lesen zuerst das Wort, dann die Kante (die vor dem CAS steht; R9o-01). Main holt die Kante per
  CAS-Schleife ab. Ab v1.20.191 liest auch jeder Fensterleser (`BarClock.window()`) Wort und Kante selbst
  (`attachTransport`, vom `TickKernel` beim Anlegen gesetzt): ein gewonnener externer Stopp seiner Transportsitzung
  gilt damit ab dem CAS, unabhängig davon, wann das Ende gesenkt wird (R9p-01); die Schlussprüfung der Momentaufnahme
  vergleicht auch diese Kante, und zwar vor dem gespeicherten Ende (R9q-02, R9r-01); verglichen wird das wirksame
  Ende `min(Ende, Kante)`, nicht die Einzelwerte — Übergaben zwischen Kante und Ende erzwingen keinen Neuversuch
  (R9s-01). Main senkt das Fenster der Sitzung auf die Kante, bevor er ihren Beleg löscht
  (R9q-01). Das Senken durch MIDI-Thread und Tick bleibt für `isRunning`/Freeze. `window()` prüft beim Abschluss der Momentaufnahme auch das Ende: ein neuer Anker kommt nie mit
  einem überholten Ende (R9m-02). Main findet sie beim Abschluss also immer und übernimmt
  sie statt der eigenen Uhrzeit. Das Taktanker-Ende senkt der MIDI-Thread erst nach gewonnenem Übergang und nur für
  die beendete Sitzung (`BarClock.stop(at:session:)`; ab v1.20.185 sind Ende und Sitzung ein Doppelwort, gesenkt nur
  per Vergleich-und-Tausch, solange es dieser Sitzung gehört; Leser nehmen nur ein Ende ihrer Sitzung — ein
  verspätetes Ende trifft keine spätere Sitzung, auch nicht nach vielen Neustarts, R9i-01, R9j-01): ein abgewiesener Befehl verändert die
  laufende Sitzung nie (R9d-06, R9e-05, R9f-04, R9g-04, R9h-03). Offen: ein Block, der nach dem ersten Tick
  einer neuen Sitzung gelesen wird, aber noch vor der Kante liegt, sieht die alte Sitzung nicht mehr. Weicht das Tempo des Ankers um mehr als 1000 ppm ab (vorher 100 ppm;
  Schätzschwankung der externen Clock 0,1 BPM ≈ 830 ppm bleibt so hörbar) (Tempowechsel im Lauf, bis Main nachführt und der nächste
  Anker das neue Tempo trägt), bleibt der Teilblock still und gezählt (`tempoFrames`); danach setzt die Spur neu an
  (Entscheidung: Regionen bleiben an ihrem Takt, kein Dehnen; kurze gezählte Lücke statt falscher Lage). Ohne
  Song-Lage (Stillstand, Pattern-Modus): still, nur `idle()`. Abweichung > 256 Frames = Sprung (Ziel in ±2 Frames
  der neuen Lage übernehmen); kleinere gleicht die Quelle mit höchstens `max(1, len/1024)` (≤ 4) Frames je Teilblock
  aus (~1000 ppm bei jeder Blockgröße, `slipFrames`). Sitzung = Belegung << 32 | Transportsitzung. **Main**
  (`refresh`, 10 Hz und bei Start/Positionieren): Regionen in Frames, Ziele aus Startposition (außerhalb des Stücks:
  Takt 1), Cycle-Anfang und Song-Anfang bei Schleife (je Lage einmal), `runEnd` = Stückende (nicht Cycle-Ende: ein
  Positionieren gilt erst am Taktstrich, bis dahin läuft die alte Folge weiter). Dateien in anderer Abtastrate
  bleiben still (gezählt) mit Hinweis — keine Umrechnung beim Ratenwechsel (offen). **Import:** Kopie in der Rate
  des Ausgangs (CAF Float32 Stereo) im FoF-Ordner „Audiodateien“, Name vorgemerkt (`reserve`, kein Name zweimal
  über Aufnahme und Import), Region an der Startposition nur, wenn Belegung (`bindingToken`) und Rate beim
  Abschluss noch gelten und die Höchstzahl an Regionen nicht erreicht ist; sonst Datei weg und Hinweis. Lineare
  Kanäle sind kein Spurziel (Auswahl, `setOutput`, Projektprüfung); Löschen im Mixer geht über denselben
  Rückgängig-Weg wie im Arrangement.
- **Aufnahme (Etappe 3b-2, ab v1.20.176, `LinearRecorder`; Nachprüfung 9b in v1.20.177):** Der Eingangs-Render
  (`AudioInputEngine`, derselbe Eingang wie die Loops) reicht jeden Block mit der Eingangslatenz seines Geräts und
  dem Diskontinuitätsbit an `LinearInputHub` (64 feste Plätze; eine Aufnahmeseite je Platz, beim ersten
  Scharfschalten angelegt, nie ersetzt, lebt über Ratenwechsel hinweg). **Schreiber:** vier je Spur mit genau einem
  Zustand (`WriterState`): Main öffnet (geschlossen → bereit) und hält zwei bereit, der Render übernimmt per
  Vergleich-und-Tausch (bereit → nimmt auf) und meldet das Ende (→ beendet, Take im Ring); Main schließt ab
  (→ schließt → geschlossen) bzw. nimmt ungenutzte per Vergleich-und-Tausch zurück (bereit → schließt). Kein
  Schreiber hat zwei Übernahmewege. **Take:** trägt Lage, Frames je Puls, Rate, Scharfschaltung und Folgenummer;
  Eingang und Tempo gelten ab Take-Beginn. Ende an Sprung, neuer Transportsitzung, neuem Tempo, Stopp oder Songende
  (auch mitten im Block), Entschärfen, Diskontinuität, falscher Rate. Lage des ersten Frames: Host-Zeit minus
  Eingangslatenz (vom Gerät, ab dem ersten Block) minus Ausgangslatenz (Main). Gleichlauf wie bei der Wiedergabe.
  **Öffnung** (ab v1.20.179, R9d-01): Main bindet jeden geöffneten Schreiber an Scharfschaltung und Rate
  (`openGeneration`, `openRate`, vor `ready`); der Render übernimmt nur eine Öffnung seiner Scharfschaltung und Rate
  und nur, solange sie gilt — sonst gibt er sie unberührt zurück. Main nimmt bereite Schreiber einer anderen
  Scharfschaltung, Rate oder Eingangswahl zurück. Die Eingangswahl gehört zur Öffnung (`openInput`, R9e-02): der Take
  nimmt genau den Eingang auf, für den Main die Datei geöffnet hat; fehlt er am Gerät, gibt der Render die Öffnung
  unberührt zurück (gezählt) und sucht weiter. Main setzt die gewünschte Wahl (`inputWanted`) vor dem Zurücknehmen;
  der Render übernimmt nur Öffnungen mit genau dieser Wahl — auch eine Öffnung, die er im Augenblick des Wechsels
  greift (R9f-08). Tempo als Paar (`TempoStamp`), von Main nur bei Änderung geschrieben (R9e-04).
  **Abschluss** (ab v1.20.182, R9g-02/03): Folgenummern aus einer gemeinsamen Quelle; die Aufnahmefolge ist die
  Reihenfolge der Nummernvergabe (Entscheidung). Beim Abholen beginnt der Dateischluss sofort, der Schreiber ist nach
  seinem eigenen Schluss wieder frei; eine Quittung (Ergebnis, Datei, Dokument, Spur, Nummer) wartet auf die
  Zustellung. Main stellt lückenlos ab der nächsten erwarteten Nummer zu; fehlt eine, warten die späteren, bis sie
  kommt (ab v1.20.183 ohne Zeitgrenze, R9h-01): der Render vergibt eine Nummer erst mit einem Schreiber, jeder Take
  endet mit einer Meldung, der Ring (16) hält höchstens 4 offene Meldungen. Die Zustellung läuft in einer Kette; ein
  Undo-Schritt je Take. Nachgereichte Takes tragen ihr Dokument, laufen durch dieselbe Kette und zählen als offen
  (R9f-02). Das Nachreichen nach Undo einer Spurlöschung ist ein eigener Undo-Schritt (verdrängt Redo — bewusst). Die Spur eines Takes ist die der Scharfschaltung im Dokument der
  Scharfschaltung (`document`, jedes Laden und neue Projekt zählt weiter, R9d-03): Takes eines abgelösten
  Dokuments landen nie im neuen (Datei bleibt im Ordner), wartende Regionen verfallen. Fehlt die Spur im selben
  Dokument (entfernt), wartet die Region und kommt beim Wiedereinsetzen. Der Eingang läuft, bis jeder Schreiber
  geschlossen und jeder Take abgeschlossen ist — ab v1.20.181 enger: nur solange eine Spur scharf ist oder ein Take
  im Render läuft; Dateischluss und Zustellung brauchen keinen Eingang (`isInputNeeded`, R9f-05); Eingangsblöcke ohne Zeitstempel erreichen die
  Aufnahme trotzdem (beenden einen Take). Scheitert Start oder Neustart des Eingangs (`inputLost`, ohne
  Wiedereintritt), beendet Main offene Takes nur, wenn der Eingang nachweislich steht, und vor dem Entschärfen, das
  den Eingang für Loops neu starten kann (R9d-02). **Beenden** (R9d-04): läuft eine Aufnahme, entschärft
  „Beenden“ zuerst, wartet (höchstens 5 s), bis jeder Take eingesetzt ist, und stößt das Beenden dann neu an — der
  Speichern-Dialog sieht die neuen Regionen. Dasselbe vor Öffnen (auch „Zuletzt geöffnet“, Finder), Neu und dem
  Wiederherstellen einer Version (prüft nach der Sicherung erneut, genau eine Antwort an das Versionsfenster, R9g-01);
  Beenden prüft nach dem Speichern erneut; der Assistent ersetzt das Projekt während einer Aufnahme nicht (Hinweis), ein
  während des Speicherns neu begonnener Take bricht den Wechsel ab (R9f-01/02) (`settle`, ein Anstoß zur Zeit; ein zweites
  Beenden während des Wartens wird verworfen). Zeitgrenze erreicht: genau eine Rückfrage „Trotzdem fortfahren“
  (Datei bleibt im Ordner). Die Bestätigung deckt genau den offenen Stand (`acceptedOpen`, `Mark`: Scharfschaltungen,
  Takes; gilt bis zum nächsten Dokument). Geprüft wird an der Ersetzungsgrenze selbst — `loadData`,
  `resetToNewProject`, Assistent, Beenden (`busyBeyondAccepted`, R9i-03) — und in den Speicherrückrufen: eine danach
  begonnene Aufnahme hält auf, der bestätigte Alt-Take nicht (R9h-06). Version wiederherstellen ersetzt nur, wenn Dokument und Änderungsstand seit dem Auftrag gleich sind
  (auch kein inzwischen eingesetzter Take, R9h-02); das Dokument gilt ab dem Auftrag, auch über die Wartezeit des
  Aufnahmeabschlusses (R9i-06). Projekt-Undo wartet, solange ein Take aufgenommen oder geschrieben wird (Hinweis).
  **Stehender Eingang** (R9e-07; ab v1.20.182 auch scharf vor dem ersten Take, sobald der Eingang laufen soll): läuft
  ein Take oder ist die Spur scharf, aber 0,5 s kommt kein Eingangsblock, hält
  das Rack den Eingang an (danach läuft keiner mehr), beendet den Take und startet bei Bedarf neu. Scharf und der
  Eingang als gestoppt gemeldet: alle 0,5 s ein neuer Startanstoß (R9h-07).

  **Regionen bearbeiten** (Etappe 3b-3, ab v1.20.183): Ziehen am Körper verschiebt (Sechzehntelraster, ⌥ ohne), Ziehen
  an einer Kante kürzt bzw. verlängert bis zur Dateigrenze (linke Kante: Lage und Dateianfang gemeinsam). Klick wählt
  aus; ⌫ entfernt, ← → verschieben um eine Sechzehntel; dieselben Wege im Kontextmenü und als VoiceOver-Aktionen.
  Während der Geste nur lokale Vorschau (`LinearRegionView`, `@GestureState`: ein Abbruch setzt Vorschau und
  Undo-Sperre zurück, R9i-05; Rechnung in `gestureEdit`), Projekt-Undo wartet (`gestureActive`). Das Loslassen
  schreibt nur in derselben Belegung der Spur (`bindingToken` beim Beginn; kein Projektwechsel dazwischen, R9i-04).
  Dateilänge für die Vorschau je Pfad mit Änderungsdatum und Größe zwischengespeichert (R9i-07); der Schreibvorgang
  liest die aktuelle Datei genau einmal frisch und rechnet und prüft damit (`editLinearRegion(…compute:)`, R9j-05,
  R9m-03); die Vorschau nutzt den Zwischenspeicher mit Dateiattributen, beim Gestenbeginn frisch gefüllt (R9k-02). Kantengriffe nur bei mindestens 24 pt Breite vor der Geste, der benutzte
  Griff bleibt bis zum Gestenende (R9i-09, R9j-04). Pfeiltasten: nächster Rasterpunkt in Richtung. Beim Loslassen ein Schreibvorgang `editLinearRegion(Spur, Region, Änderung)` gegen den aktuellen
  Stand: die Region wird an ihrem Platz ersetzt (Überdeckung bleibt), Undo/Redo setzen nur diese Region; andere
  Regionen (auch eine während der Geste zugestellte) und die Eingangswahl bleiben. Ungültiges wird abgelehnt.
  Statisch abgenommen (Codex 9t, v1.20.194); GUI-Check durch Stephan steht aus.
  **Blenden und Pegel** (Etappe 3b-4, ab v1.20.195): `AudioRegionRef.fadeIn`/`fadeOut` (Frames, linear in der
  Amplitude, Summe ≤ Länge, Schlüssel nur wenn ≠ 0) und `gain` (−60 … +12 dB). Angewandt im Lese-Thread beim Füllen
  der Pakete (`AudioRegionMap.Region.shape`), nie im Render; eine Änderung ist eine neue Karte wie jede Regionsänderung.
  Griffe an den oberen Ecken (ohne Raster, nur ab 36 pt Breite, jeder in seiner Hälfte), Pegel im Kontextmenü in
  1-dB-Schritten (−60 … +12 dB; geladene Werte außerhalb bleiben, ein Schritt geht nie gegen die Richtung), Blenden
  auch per Menü/VoiceOver in Sechzehnteln; derselbe Schreibweg `editLinearRegion` mit Undo. Kürzen passt die Blenden
  anteilig ein (`fitFades`; die Vorschau rechnet mit `fades(forLength:)` gleich). Überdeckung teilt Kartenstücke, die
  Hüllkurve gehört der ganzen Region (`envOffset`/`envLength` je Stück, ab v1.20.196, R9u-01..05). Pegelschritte
  rechnen auf dem Betrag, das Vorzeichen (Polarität) bleibt, aus 0 führt „+1 dB“ an −60 dB; Anzeige als Betrag mit
  „Ø“ bei Umkehrung. Blendgriffe nur, wenn die Region vor und während der Geste breit genug ist. VoiceOver-Wert:
  Blenden in ms und Pegel (v1.20.197, R9v-01..03); unter 10 ms mit zwei Stellen, Pegel 0 als „stumm“, kleine Pegel
  ohne Untergrenze im Logarithmus (v1.20.198, R9w-01/02).
  **Diagnose:** Verluste je Ursache (Wiedergabe Tempo/fehlende Fassung/Ausfall, Aufnahme Schreiber/Eingang/Tempo/
  Sitzung/Gleichlauf/ohne Zeitstempel, Wiedergabe auch Lesefehler und Rate) als Ereignis „linear“ im
  Diagnoseprotokoll, nur bei Änderung. **Abbau:** steht der Graph beim Abbau des Racks nicht nachweislich
  (Anhalten gescheitert oder Fehlerzustand), bleiben linearer Controller, Loop-Controller und Graph bis Prozessende
  erhalten und die AU-Warteschlangen werden nicht freigegeben (R9f-06, R9g-06). Eingang: nach `AVAudioEngine.stop()`
  (synchron) gilt kein Eingangsblock mehr als laufend; darauf stützt sich die Übergabe an Main. Offen: Freigabe alter Quellen nach Ratenwechseln (wachsen bis zum Abbau). **Kürzester Cycle** (Entscheidung zu R9d-08): 0,25 s; darunter
  Hinweis, Aussetzer und verlorene Durchgänge sind möglich und gezählt. **Verworfen und gemeldet**
  (einmal je Scharfschalten): falsche Rate oder fehlender Eingang (`droppedInput`, auch Stereo ohne zweiten Kanal),
  kein freier Schreiber (`droppedNoWriter`: Durchgänge kürzer als die Versorgung von Main, Platte zu langsam);
  gezählt: Tempowechsel (`droppedTempo`), Sitzungswechsel im Gange (`droppedUnstable`). Ring voll oder
  Schreibfehler: Take gekürzt, Hinweis.
- **Mithören und Gate (v1.20.321):** je Platz ein `LinearInputMonitor` (lebt wie der Controller), geteilt von Quelle
  und Aufnahmeseite. Die Aufnahmeseite führt den gewählten Eingang (`inputWanted`) durch das Gate am Eingang
  (`GateDSP`, nur Eingangs-Render) und schreibt ihn beim Mithören in den `MonitorStream`; die Aufnahme nimmt den
  gegateten Block, wenn er aus den Kanälen des Takes stammt. Die Quelle addiert den Stream vor den Effekten auf ihren
  Klang, unabhängig von Transport und Regionen; neue Belegung leert den Ring. Gate vor/nach dem Fader über
  `InstrumentRack.setGate` wie beim Loop. Mithören zählt für `isInputNeeded`. Blöcke über 8192 Frames gehen ungegated
  und ungehört durch. Ab v1.20.322: `enabled` wird nach dem Vorberühren mit `.releasing` gesetzt und mit
  `.acquiring` gelesen. Belegung und Einschalten zählen `epoch` weiter; die Aufnahmeseite setzt dann ihr Gate zurück
  und quittiert (`ack`) zu Beginn eines Blocks, bevor sie schreibt; die Quelle bleibt bis zur Quittung still und leert
  dann den Ring — was ein Block der alten Belegung noch schrieb, fällt so weg. Während eines Takes folgt das Gate dessen
  Kanälen. Fällt der Eingang aus, stößt `watchStall` ihn auch beim Mithören wieder an. Gate nach dem Fader (v1.20.323,
  R74-07, Loop und linear): hinter der Automationsstufe, die dafür auch ohne Hüllkurve eingebaut wird und den Fader
  trägt (Gain → Pre-Abgriff → Stufe → Gate → Mixer; der Mixer regelt nur Stumm/Solo). Ein- und Ausbau der Stufe nur im
  Stillstand (R18-05); bis dahin sitzt das Gate vor dem Pre-Abgriff wie bis v1.20.322.

- **Aufnahme** (`AudioStreamWriter`, ab v1.20.167): Render `push` meldet sich an (`inFlight`, SC), prüft die Annahme,
  verschränkt in einen `AudioSampleRing`; der Schreib-Thread leert in eine CAF-Datei (Float32 Stereo) und endet erst,
  wenn die Annahme zu ist und kein Produzent mehr im Zutritt steckt. Voller Ring beendet die Annahme (`truncated`,
  lückenlose Datei). `begin`/`finish` sind Main-isoliert; die Datei gehört dem Schreib-Thread und ist vor dem Ergebnis
  geschlossen; der Ruhezustand gilt vor jedem Wartenden. Take-Bindung (v1.20.168): der Eingangs-Render liest
  `currentSession` zu Beginn und übergibt sie an `push`; nur die laufende Sitzung nimmt an.
- **Lage im Stück an den Taktankern** (v1.20.167): `BarClock.Anchor.songPulse` = Song-Puls am Taktbeginn. Der Tick führt
  `rtSongBase` (Song-Puls des Szenenanfangs des laufenden Abschnitts; aus `startSongBase`, `PlanStep.songBase`), rundum
  modulo `songPulses` bei Loop. −1 ohne Song-Lauf.

### Wellenformen der linearen Audiospur (v1.20.233)

WaveformSummary hält für die Anzeige Minima und Maxima je Datei.
Der Cache ist vom Vorladen getrennt. RegionWaveform zeigt den Ausschnitt
mit Pegel und Blenden an.

- **Wellenformen (R16-08…10).** `columns(from:length:count:weight:)`: an Rändern des Ausschnitts, hinter denen die
  Datei weitergeht, zählen nur ganz enthaltene Einträge (solange einer bleibt); `weight` je Eintrag = Pegel ·
  größte Hüllkurve im Eintrag (`RegionWaveform.maxEnvelope`, gleiche Formel wie `AudioStream`), negativer Pegel
  tauscht. Stufen 256/4096/65536/1 048 576. `WaveformStore` ist kein ObservableObject mehr: `WaveformFileState` je
  Datei; Prüfung zuletzt (10 s) gezeigter Dateien alle 2 s auf der Warteschlange (Dateikennung, Größe, Zeit), Lesen
  mit Stempel davor/danach.

<a id="looper"></a>

## Loops, Pedal und Controller

### Wiedergabe

AudioLoopCore trennt Eingangs- und Ausgangs-Render. Materialwechsel brauchen
geschützten Speicher, Änderungen am Material eine passende Version. Der
BarClock-Anker bindet Takt und Host-Zeit. Abspielposition aus der Zeit ableiten.
LoopPlayMap bildet Position, Durchlauf und Seed auf den Lesepunkt ab.
Granular verwendet feste Kornplätze. Im Slice-Modus kommen Trigger über die
AUEventQueue des Loop-Kanals. Vorberechnung nur für die passende Fassung einsetzen.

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

### Mithören: Taktbrücke mit veränderlicher Leserate (ab v1.20.27)

Reserve höchstens Ringgröße minus größter Eingangsblock minus 64 (v1.20.322, R74-06: sonst Startgatter unerreichbar
bei großem Ausgangsaufruf und viel höherer Eingangsrate). Seit v1.20.321 ein eigener Baustein `MonitorStream` (vorher `AudioLoopCore.readMonitor`), den Loop-Kanal und lineare
Audiospur gleich benutzen. Ausgang liest den Mithör-Ring mit Schrittweite
`Eingangsrate/Ausgangsrate × (1 + Korrektur)` und interpoliert linear (Vorgängerframe gemerkt).
Korrektur = PI auf gemittelten Füllstand minus Sollwert (`monitorKp` 1e-5, `monitorKi` 1e-9,
±1 %). Sollwert nach 200 Blöcken = max(Mittel, größter Eingangsblock + Ausgangsblock + 64).
Notgrenze `monitorMaxDepth` 8192. Kein Verwerfen/Wiederholen einzelner Frames mehr (bis
v1.20.26, iMac knarzte: Korrektur in jedem Block). Diagnose `monCorrPPM`/`monFill`/`inFrames`/
`outFrames`. Tests: `AudioLoopDriftTests.monitorFillLevelIsRegulated`, `monitorKeepsRampSmooth`.
`LiveKeys` hält das Rack (`owner`); `MIDIManager.deinit` ruft `cleanup`.

### Loop-Spuren und Projektpedal (Paket 13, 20.12.2026)

Eine Loop-Zeile besitzt ihren Mixerkanal über alle Patterns. Nur die letzte Besitzerzeile nimmt den Kanal mit.
Eine Slice-Spur bleibt beim Entnehmen an ihrer fehlenden ID stumm. Die Wiederherstellung setzt dieselben
TrackData-Instanzen, den Kanalwert mit ursprünglicher UUID und Position, den PCM-Speicher und den Pass-Undo-Stand
wieder ein. Nicht dekodiertes Material bleibt erhalten. AU-Instanzen werden aus dem gesicherten Zustand neu geladen.
Eine laufende Aufnahme sperrt die Entfernung. Duplikate erhalten einen eigenen Kanal und eigene Audiodaten.
Beim Öffnen erhalten verwaiste Loop-Kanäle eine stumme Zeile in allen Patterns mit Platz. Ohne Platz wird das
Laden vor der Übernahme abgewiesen. Auch beim Pattern-Tausch bleibt die letzte Besitzerzeile stumm erhalten.

Das optionale JSON-Feld looperPedal steht einmal im Projekt. Die alten Kanalwerte dienen nur zur Migration.
Das Projektfeld hat Vorrang, sonst gilt das erste zugewiesene Pedal in Mixer-Reihenfolge. Abweichende Belegungen
werden beim Laden gemeldet. Ältere Versionen ignorieren das neue Feld und verlieren es beim erneuten Speichern.
Die Auswahl bleibt Sitzungszustand. Beim Laden wird die erste Loop-Spur im Startpattern gewählt, bei der
Migration bevorzugt der bisherige Kanal. Ohne ausgewählte spielbare Spur gibt es keine Pedalaktion.
Eine laufende freie Aufnahme behält ihr Ziel bis zum Abschluss. Die Kopfzeile markiert die Auswahl und zeigt
FREI bei nutzbarem freiem Eingang, sonst Projekttempo und Taktzahl, PLAY für Material im Stillstand und ENDE
beim Aufnehmen. Anzeige und Tritt prüfen freeTakeReady auf Main. Nur Änderungen erreichen die Anzeigen.

Main veröffentlicht maximal einen Pedaleintrag. Der Empfangsthread führt die physische Lage je inputStamp,
die Zielbelegung hat einen eigenen stamp. Beim Fokuswechsel bleibt die Lage erhalten. Der feste SPSC-Ring
trägt im oberen Halbwort der Slotnachricht den Zielstempel. Main verwirft veraltete Flanken und beendet
beim Überlauf unvollständige Gesten mit Hinweis. Beim Lernen gilt erst ein Wert ab 96, die Lernbewegung
bleibt bis zum Loslassen gesperrt. Die Hysterese liegt bei 96 und 31. Loslassen beendet den Halteauftrag
auch bei Kontakt unter 25 ms. Ein erneuter Tritt innerhalb der Sperre bleibt bis zum Loslassen wirkungslos.

Tippen steuert Aufnahme, Wiedergabe und Overdub. Doppeltippen stoppt,
Halten für 1,5 s löscht mit Undo. Ohne spielbares Ziel keine Aktion.

- **Schritt 2 (v1.20.461), freie erste Aufnahme:** `LooperFreeCapture` hängt im Eingangs-Render (`AudioInputEngine`
  Sink) hinter den Loop-Kernen: kopiert den gewählten Eingang in einen festen Ring (Main belegt einmal, nie
  freigegeben), veröffentlicht Hostzeit/Frame/Rate des Blocks unter einer Folgenummer und zählt Brüche der Gerätezeit.
  Bedingung: Stillstand, Spur leer, keine andere Loop-Spur mit Material, Rate des Eingangs = Rate der Ausgabe. Zweites
  Tippen: Frames zwischen `frame(at: t1 + Latenz)` und `frame(at: t2 + Latenz)`, Taktzahl 2^k mit Tempo in 70…140,
  `bpm = 60·q·sr/barFrames` (damit `barFrames(bpm)` exakt passt, keine Dehnung), Tausch per `exchangeLoop` + `setBPM` in
  einem Undo-Schritt, dann `play()`. Bruch dazwischen oder Ring überholt: Hinweis, nichts übernommen.
- **Ab v1.20.463:** Eingangswahl des Rings ist eine Fassung (`configGeneration`); der Render meldet den
  Frame, ab dem sie gilt, und der Schnitt beginnt frühestens dort. Bruchzähler wird beim ersten Tritt gemerkt.
  Doppeltippen/Halten direkt nach dem Schließen verwirft Schleife und Tempo. Tempo nur in 20…300. Gesten tragen die
  Zuweisung beim Tritt und verfallen, wenn sie sich ändert.
- **Schritt 3 (v1.20.464), Overdub auf den Tritt:** `AudioLoopCore.setPunch(in:)` vor `setRecording(true)`; im Zustand
  `armed` beginnt die Aufnahme bei `h ≥ punchIn` (Eingangszeit des Pedals) statt am Taktanker, `punchOut(at:)` beendet
  bei `h ≥ punchOut` mit Ausblende (`outGain`); ohne Punch (0) wie bisher. Der Take endet über den normalen Abschluss
  (`finishRecording` → `takeSerial`), Main bucht ihn über `takeWatch`. Ab v1.20.465: mit Punch zählt
  der Taktwechsel nicht als Beginn; Bezug des Endes ist die Trittzeit; liegt das Ende beim Beginn schon zurück, endet
  der Take ohne Schreiben. Doppeltippen nach Overdub-Beginn nimmt den Durchlauf per Pass-Undo zurück.
  v1.20.469: Pedalkanten mit Hysterese (unten ≥ 96, oben ≤ 31) und 25 ms Entprellen im Empfangsthread (nur
  vorab belegte Felder). Freie Phrase kürzer als ein Takt bei 140 BPM: Takt = Phrase × 2 bzw. × 4.

### Controller-Zuweisung (v1.20.453)

Auftrag 19.12.2026: Keyboard-Regler (auch Sustain) steuern Parameter von Instrumenten und Effekten live.

- **Modell:** `InstrumentChannelData.controls: [ControllerMapping]` (optionaler Schlüssel `controls`, streng
  dekodiert, höchstens 32 je Kanal). Ziel ist eine `ParameterRef` des Kanals (Effekt über `effectInstance`). Ohne
  auflösbares Ziel bleibt die Zuweisung stehen („ohne Ziel“, `ControllerHub.resolved`).
- **Echtzeit:** `publishControllerTable` (Main, aus `updateLiveKeys`, also nach jeder Snapshot-Veröffentlichung, bei
  Quellen- und Zuweisungsänderungen) löst auf: Warteschlange (Instrument-Slot oder `effectQueues`), Belegung, Adresse,
  Werte im Bereich; Quelle über CoreMIDI-`uniqueID` → Endpunkt. `ControllerTable` hat zwei Hälften mit Leserzähler:
  der Keyboard-Empfangsthread liest ohne Heap/Lock, Main beschreibt nur eine Hälfte ohne Leser. Werte gehen über
  `AUEventQueue.pushLiveParameter` in den Live-Ring (Produzent bleibt allein `LiveKeys`), Offset 0, an die Belegung
  gebunden; der Vorrat für Abschlüsse bleibt frei.
- **Verhalten** (Zustand je Platz im Empfangsthread, Stempel je Vergabe): Taster/Halten senden nur bei
  Lagewechsel (≥ 64 = unten), Umschalter bei der Flanke nach unten, Stetig bei neuem Wert. Der Umschalter beginnt
  beim aktuellen Wert (steht das Ziel auf A, geht der erste Tritt auf B).
- **Nur steuern:** passt eine Zuweisung ohne `passThrough`, erreicht der Regler das Instrument nicht; ein zuvor am
  Instrument gehaltenes Pedal wird beim Loslassen trotzdem freigegeben.
- **Anzeige im Plug-in:** Umschalter, Halten, Stetig melden den Wert über Atomics; Main setzt ihn mit 30 Hz per
  `AUParameter.setValue` in den Baum. Der Taster nicht: ein Momentparameter („Kick“) setzt sich selbst zurück, ein
  nachgereichter Wert löste ihn erneut aus.
- **Lernen:** `ParameterLearn.startAcrossChannels` über alle Kanäle mit offenem Plug-in-Fenster (oder einen Kanal),
  Ausschluss aller Ziele, die FoF selbst schreibt (`selfWrittenParameters`: CC-Spuren, Plug-in-Hüllkurven,
  Zuweisungen); danach erfasst `MIDIManager.controllerCapture` den ersten Regler (Esc, 30 s). Grundeinstellung:
  Auswahl > 2 Werte → Umschalter erster ↔ letzter; zwei Werte → Taster; stetig → Stetig, an CC 64 … 69 Taster.
- Kanäle mit Zuweisungen ruhen nicht (`instrumentChannelsInUse`).
- **Ab v1.20.454:** Platz je `ControlKey` (Kanal + ID; Kopien bekommen frische IDs). Neuer Stempel bei
  neuer Vergabe oder geänderter Signatur (Eingang, Verhalten, Werte, Warteschlange, Belegung, Adresse) – der Zustand
  beginnt neu. Rückkanal: Stempel und Wert in einem Wort, Main übernimmt nur den Stempel der aktuellen Vergabe. Zustand
  wechselt nur bei angenommener Zustellung; Rückkehr auf B (Taster/Halten) darf den Abschlussvorrat nutzen. Schaltpedale
  CC 64 … 69 je Nummer an ihrer Belegung verfolgt (auch wenn sie inzwischen nur steuern). Reglererfassung mit Generation
  in der Zelle. Zweite Lernphase prüft Kanal, Dokument und Plug-in-Instanz (Strukturänderung und Abschluss); eine
  Änderung der Zuweisungen bricht die erste ab. Tabelle fasst `maxPerChannel × maxChannels`.

Die Live-Queue hält 136 Plätze für Abschlüsse und zusätzlich 32 für
Reglerrückgaben frei. Taster und Halten senden eine Rückkehr nur nach
bekanntem Drücken. Die Pedalhysterese gilt gesondert vom Regler-Schwellwert.

- **Abschluss (v1.20.457, Codex 169):** Reine Wertänderung bei gehaltenem Taster/Halten (gleicher Eingang, gleiches
  Ziel): Main setzt das neue A per `setValue`, der Leser markiert die Lage als 3 („unten, A neu senden“); Loslassen
  sendet B. `releaseHeld` nimmt nach 100 ms nur ein noch stehendes altes A zurück. Bewusst offen: konstruierte
  Überlastfälle (Makro > 23 Taster plus Regelflut im selben Block), Tritt genau beim Löschen, Lernen mit Zeitstempel 0,
  erste niedrige Bewegung aus unbekannter Lage.

<a id="rack"></a>

### Schlaglänge und Polymetrik (Paket 19, v1.20.478)

- Ohne `meter` bleiben Taktzahl, Verkürzung und Projektmetrik erhalten. Die leere Spur kann
  vorab `LoopMeter(beats, unit, repeats, origin)` wählen. Nenner 2/4/8/16. Ein Zyklus hat
  `beats × repeats × (96 / unit)` Pulse. Der Ursprung ist der Songpuls des Aufnahmestarts
  modulo Zyklus. Die Einstellung `resetAtBar` startet auf jeder Projekt-Eins bei Frame 0,
  nach einem Durchgang bleibt der Taktrest stumm. Standard ist durchlaufend.
- `BarClock` liefert bereits den Anker. Im Song gilt `songPulse`, sonst `pulse`, dazu der
  Abstand in Hostticks geteilt durch `pulseTicks`. Euklidischer Rest auch vor dem Ursprung.
  Sitzung, Song-Sprünge und expliziter Neustart setzen den Driftindex neu auf.
  Taktartwechsel ändern die Dauer eines Schlag-Loops nicht. Nur das Tempo bestimmt die
  Dehnung einschließlich Vorberechnung. Aufnahme folgt weiterhin `loopRecordingFitsPlayback`,
  Overdub auf gedehntem Material bleibt gesperrt.
- Der Pedalweg auf leerer Spur ohne Vorgabe benutzt bei vorhandenem Tempo den nächsten
  Schlag des Projektnenners. Die freie erste Aufnahme im Stillstand bleibt vorrangig,
  außer bei Vorgabe. Mit Vorgabe gilt die nächste Eins und genau ein Zyklus. Der Eingang
  zieht die Latenz am Frame ab. Tippzeiten liegen schon in Klangzeit. Die Aufnahme zählt
  monoton in Sitzungspulsen, die Wiedergabe folgt der gefalteten Songposition.
- Main reserviert vor dem Scharfschalten bis 120 s im PCM-Budget. Der Eingangs-Render
  veröffentlicht den gültigen Präfix und die früheste Wiedergabezeit vor dem Release des
  Metrikworts (12 Bit Schläge, 5 Nenner, 5 Wiederholungen, darüber Ursprung). Bis zum
  Acquire bleibt der Ausgang stumm. PCM, Copy-ahead-Budget, Belegung und beide Hazards
  bleiben wie beim Takt-Loop. Beim Abschluss kürzt Main große Reservierungen per
  Speichertausch samt Pass-Undo, soweit das Budget reicht. Die Buchung erfolgt erst
  danach mit der endgültigen Identität. Das Budget zählt immer die physische Kapazität.
- Kanal und `AudioLoopFile` speichern die optionale Metrik. Die Datei enthält einmal den
  ganzen Zyklus (`bars = 1`). Alte Fassungen ignorieren die Zusatzfelder und behandeln ihn
  als einen Projekttakt. Kopie, Resampling, Vorberechnung und Material-Undo übernehmen die
  Metrik. Bounce nutzt den Ausgang des Kerns. Logic-Export gibt den Zyklus als CAF aus.
  Freeze bleibt Instrumenten vorbehalten (`InstrumentRack.canFreeze`).
- Nachweise in `LoopMeterTests`, `LoopTakeTransactionTests` und
  `BounceTests.fiveBeatLoopAcrossTwoFourBeatBars`.

## Rack, Geräte und Busse

### Ohne Sandbox (ab v1.20.26)

Entscheidung Stephan 22.11.2026. Die Sandbox-Ausnahme `temporary-exception.audio-unit-host`
löste je neuer Version (Code-Hash, `com.apple.audio.SandboxHelper`) den Systemdialog
„Sicherheitseinstellungen senken“ aus; ohne sie lädt in der Sandbox ein nicht sandbox-sicheres
Plug-in (Odin2) gar nicht. FoF läuft deshalb ohne Sandbox (`ENABLE_APP_SANDBOX = NO`,
Entitlement nur `device.audio-input`, gehärtete Laufzeit bleibt). Plug-ins weiter nur
out-of-process (`PluginLifecycle.instantiate`). `SandboxMigration.run()` in `VintageSequencerApp.init`
übernimmt einmalig Einstellungen und Notizen aus dem Container. Lesezeichen nur über `Bookmarks`
(mit Sicherheitsbereich, sonst einfach). Testhost schreibt seither in die echten Einstellungen
und nach `/tmp` bzw. `NSTemporaryDirectory()` außerhalb des Containers.

**Puffergröße ab v1.20.53 (ersetzt den Pufferauftrag aus v1.20.47…51; Codex R10-02/03,
Entscheidung Stephan 2026-11-22):** Kein Bestätigungsauftrag, keine Rückstellautomatik. Die Wahl
wird gespeichert und im Stillstand (`withQuiescentTransport`) einmal angewendet: Engines
anhalten, Ausgang setzen (Graph oder ohne Graph das Systemgerät), Eingang beim eigenen Start,
neu starten. Maßgeblich ist danach allein der **Istwert**: `IOBufferWatch` lauscht auf
`kAudioDevicePropertyBufferFrameSize` der aktiven Geräte (Ausgang, Eingang); jede Änderung —
auch eine spät übernommene — führt über `ioBufferObserved` zu neuem Clock-Vorlauf
(`onOutputConfigChange`) und neuer Anzeige (`InstrumentRack.ioBufferDidChange`). Die
beobachteten Geräte werden nach jedem Graphstart/-umbau und Gerätewechsel nachgeführt.
„Gerät“ stellt den Ursprungswert je UID her. Er bleibt gespeichert.

### Multi-Out und Zweigausgleich (ab v1.19.0)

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

### Angezeigtes Audiogerät (ab v1.18.40)

Die Geräteanzeige (`AudioDeviceState.Endpoint.device`/`deviceID`) nennt nie das private
Sammelgerät der Engine (`AudioDevices.engineAggregatePrefix`). `AudioDevices.resolved` liefert
für ein solches Gerät das erste aktive Untergerät mit Kanälen in der angefragten Richtung, sonst
das Gerät selbst; scheitert die Abfrage, bleibt das Sammelgerät stehen. Nur Main/Anzeige, kein
Echtzeitpfad. `differsFromDefault` vergleicht damit das echte Gerät mit dem Systemstandard.

### Eingang im Testprozess (ab v1.18.39)

- `AudioInputEngine.hardwareAllowed` (static) ist im Testprozess false
  (`isTestProcess`: `XCTestConfigurationFilePath` oder geladenes XCTest). `start` meldet dann
  `testProcess`, öffnet kein Gerät. Grund: Tests mit mithörender Loop-Spur an einem echten Rack
  gaben das Mikrofon über die Lautsprecher aus (Rückkopplung). Ein Test, der das Gerät braucht,
  setzt `hardwareAllowed` ausdrücklich. Eingangs-Kerne testen weiter direkt (`consumeInput`).

### Fehlergrenze um Engine-Operationen an Plug-ins (ab v1.18.38)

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

### Plug-in-Wiederanlauf ohne tote Knoten (ab v1.18.37; ersetzt den Ablauf von v1.18.32)

Ein Verbindungsversuch mit einer ausgefallenen AU kann eine Objective-C-Ausnahme auslösen.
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

### Ausgabekanal gehosteter Instrumente (ab v1.18.33)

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

### Apple Sampler (ab v1.18.16)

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

### Kanal-EQ (ab v1.18.11)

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

### Abtastrate des Instruments je Kanal (ab v1.18.9)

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

### Geräte von Aufnahme und Wiedergabe (ab v1.18.7)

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

### AU-Hosting — Ereignisgrenze und Rack (v1.13.0)

**Umbau bei angehaltenem Renderweg (v1.20.149).** Trennt `rewire` ein Plug-in im Hilfsprozess mit
belegten Render-Ressourcen bei laufender Engine vom Ausgang, gibt AVAudioEngine dessen Ressourcen
auf Main frei; ein gleichzeitiger Renderdurchlauf in dieses Plug-in ließ FoF unter macOS 12 in
`AUAudioUnit_XPC internalDeallocateRenderResources` abstürzen. Aux-Umbauten (anlegen, entfernen, Eingang wechseln) laufen in
`AudioGraph.paused` (`pause` wartet auf den laufenden Durchlauf und behält die Ressourcen der
übrigen Knoten, danach `start()` mit `onWillStart`/`onStarted`). Laden, Effekte und Ruhen bleiben ohne Pause
(lückenlos, v1.18.10; Restrisiko bekannt). Ladezeiten je Plug-in: Systemprotokoll, Subsystem `com.firstoffifth.sequencer`, Kategorie `load`.

**Laden der Reihe nach (v1.20.151):** Plug-ins im Hilfsprozess lädt `PluginLifecycle` einzeln (Warteschlange;
der nächste Auftrag beginnt nach dem Abschluss des vorigen, in dem das Rack den Zustand setzt), sonst
wartet jedes synchrone `fullState`-Setzen 1 s auf den beschäftigten Hilfsprozess (iMac: 10 × 1000 ms).
Zeitgrenze 30 s je Auftrag, Meldung nur bei echtem Ablauf (v1.20.154). Im eigenen Prozess sofort.

**Format beim Mehrfachanschluss (v1.20.162, gemessen):** `connect(_:toConnectionPoints:)` übernimmt bei laufender
Engine das Format nicht; ein spät angehängter Mixer bleibt auf 44,1 kHz, die Summe rechnet um und ruft Quellen vor
einem Verteiler mit versetzter Sample-Zeit zusätzlich ab (Loop/Freeze-Quellen rücken je Abruf vor → Tremolo).
`AudioGraph.connect(_:to:format:)` schließt einen unverbundenen Knoten mit abweichendem Format daher zuerst einfach
(`connect(_:to:fromBus:toBus:format:)`) an das erste Ziel. Pegelabgriffe (`installMeterTap`) nur an angeschlossenen
Mixern. Prüfung: `BusSendTests.loopSourceIsPulledOncePerCycleWithSends`, `EffectRemovalTests.instrumentWithASendRendersAtDeviceRate`.

**Pre-Fader-Sends.** Der Pre-Abgriff führt vor Fader und Panorama zu den
Pre-Sends. Mute und Solo wirken auch dort. Einsetzen oder Entfernen trennt kurz den
Gain-Ausgang (Pause bei Plug-ins im Hilfsprozess). Verbindungen nur über `AudioGraph.outputPoints` abfragen
(Fehlergrenze, `outputQueryFaults` muss 0 bleiben), nie Zweige am Eingang ihres Ziels trennen und nie ein Ziel
ablösen, solange ein Mehrfachziel darauf zeigt (`SplitterContractTests`); `detachSends(to:input:)` bekommt den
Summierer des Busses, weil `uninstall` ihn vorher aus `live` nimmt.

### Sends je Kanal

`InstrumentRack.maxSendsPerChannel` bestimmt die Obergrenze beim Bearbeiten
und Laden. Überzählige Sends werden abgeschnitten. `automationLaneCount`
reserviert zwei Grundspuren plus die Send-Plätze pro Kanal. Bei einer Erhöhung
auch Ladegrenze, Vorbelegung, Ringindizes, Mixerhöhe und Abwärtsverlust prüfen.
Busse senden selbst nicht weiter.
Seit v1.20.473: 8 Sends (vorher 2), `automationLaneCount = 2 + 8`, Ringe für alle 64 Slots vorab. Mixer:
`StripRail.sendRows` = belegte des vollsten Kanals + 1 (2…8) für alle Züge, `MixerDock` wächst mit. Ältere Fassungen
kürzen beim Laden auf 2.

### Kanalausgang auf Bus (v1.20.460)

- `InstrumentChannelData.out: UUID?` (Schlüssel `out`), nur Nicht-Bus-Kanäle, Ziel muss ein Bus sein; sonst beim
  Laden Summe mit Meldung. Busse gehen immer auf die Summe (keine Ketten, keine Rückkopplung).
- Graph: Kanal mit `out` bekommt immer die trockene Stufe; sie hängt am `busInput` des Ziels (`outputMixer`) statt an
  der Summe, Verzögerung dort 0 (`outputDelay`), der Busplan zählt den Kanal über `connectedBuses` zum Bus. Eingänge
  am Bus-Summierer über `outputInputBus` (frei von Send-Plätzen).
- Schreibweg/Undo: `setChannelOutputUndoable` → `rack.setChannelOutput` (nur im Stillstand, `withQuiescentTransport`),
  `removeBusUndoable` (Bus mit UUID, Effekten, Ausgängen und Sends zurück). Undo-Vertrag: Mixer-Kanal mit
  Dokument-Undo, ein Schritt je Aktion.

### Busausgleich (v1.20.238)

Entscheidung vom 08.12.2026 für den Busplan
voller Ausgleich auch für Live-Keyboard und Mithören; steht beim EXT-Start ein neuer Plan aus, gilt der alte weiter.

- **Rechnung** `BusPlan.compute` (rein): Quellen = angeschlossene Nicht-Bus-Kanäle mit Send oder direktem Busausgang. Gruppen
  per Union-Find über Quelle–Bus. Je Gruppe `L = max L_b` (je Bus erst auf Frames quantisiert), Quellen `extra = L`,
  Bus `L − L_b`. Gruppe mit Multi-Out-Quelle (Aux oder Eltern mit Aux), Freeze oder ohne trockene Stufe:
  `unsupported` (alle 0); ungültige Angabe oder Rate: `invalid`; `L` über Kapazität/250 ms oder
  `max base + L > 250 ms`: `tooLarge`. Busse ohne Sender `idle`.
- **Graph**: `Live.dryDelay` (BranchDelayUnit) ist erster Fan-out-Punkt des Kanalmixers statt der Summe;
  Post-Sends zweigen am Mixer davor ab, Pre-Sends an der Pre-Stufe. Busse: `branchDelay` immer in der Kette vor dem
  Gain (`rewire`). `hook`, `outputPoints`, `syncSends` (Rückfall auf den Erstpunkt), `uninstall` (Mixer zuerst
  trennen) kennen die Stufe. Einsetzen/Entfernen in `setDryStage` unter `graph.paused(if: true)`: erst der Mixer auf
  die neuen Ziele, dann die Stufe an die Summe bzw. ab. Entfernt wird sie nur, wenn kein Send mehr besteht und der
  eingesetzte Plan sie nicht verzögert (`wantsDryStage`), also nie im Lauf mit Wirkung.
- **Wechsel**: `updateBusPlan` in jedem `updateRouteLatencies`; geänderter Plan nur bei `!transportRunning` über
  `withQuiescentTransport` — Stufen (`applyBusStages`), Vorläufe aller einfachen Kanäle (`applySimpleAdvance`) und
  Bus-Effektvorläufe in einem Block. Danach `dropUnneededDryStages`. Vorlauf einfacher Kanäle =
  `min(250 ms, min(250 ms, Kette + Instrument) + extra)`; Effektvorlauf des Senders + extra, Bus-Effekte + `D_b`.
- **Anzeige**: `AuxRouting.busCompensation` (`BusPlan.Display`: eingesetzter Status oder `pending`), Blatt
  `BusSlotTitle` im Bus-Eingang.
- **Grenzen dieser Fassung**: Ringinhalt der Stufe springt beim Planwechsel im Stillstand (zugelassener Knackser wie
  beim Zweigplan). Loopback-Messung mit aktiven Sends misst über den trockenen Weg; mehrdeutig bei Fader 0 mit
  Pre-Send. Multi-Out-Verbund und Freeze folgen. Gerätegate (macOS 12 mit Hilfsprozess, aktuelles macOS) offen.

### Installation des Busplans

- Installation des Busplans publiziert unter demselben Transportbesitz auch den Clock-Horizont
  (`publishMaxRouteLatency` → `onOutputConfigChange` → `updateExtLookahead`); die Engine übergibt
  `withQuiescentTransport(rearmExternal: true)`, damit eine vorbereitete EXT-Sitzung aus dem neuen Stand entsteht.
- EXT: Busplan im Stillstand nur, wenn Main den Besitz bereits hält (Stoppabschluss), sonst ausstehend — ein eigener
  `mainBusy`-Eintritt könnte den ersten F8 kosten (Entscheid: alter Plan spielt weiter).
- `syncSends` endet mit `updateRouteLatencies` (Send → Play im selben Main-Durchlauf).
- `setDryStage`: ein Vorgang unter `paused(if: true)`, Taps ab/an; Ablösen der Stufe nur nach bestätigtem Rückbau
  (Mixer zeigt nicht mehr auf sie), sonst Kanal vom Ausgang getrennt. Nicht mehr gebrauchte Stufen bleiben auf 0
  stehen (kein zweiter Aussetzer); entfernt nur beim nächsten Send-Umbau.
- Gerätewechsel: `rebuildGraph` trennt den Stufenausgang (Neuanschluss im neuen Format in `hook`); `rescaleBusPlan`
  rechnet eingesetzte Frames auf die neue Rate (gleiche Zeit).

### Regleransicht und Effektmenü nach Typ (v1.20.458)

- `Views/PluginControls.swift`: ersetzt in `PluginLifecycle.makeEditorWindow` den fehlenden/1×1-Editor. Je sichtbarem
  Regler ein `AUParameter`-Beobachter mit eigenem Token, der nur eine atomare Markierung setzt; Main liest markierte
  Werte mit 30 Hz nach. KVO auf `parameterTree` baut Gruppen neu. Grundwert über `kAudioUnitProperty_ParameterInfo`
  (nur bei passenden Grenzen). Kein Eingriff in Tick- oder Renderpfad.
- `Engine/Rack/EffectCategory.swift`: reine Zuordnung (Apple-Subtyp vor Tags, Typname, Namensstichworten),
  `ComponentInfo.category`; `MixerSlotChoice.menu` gruppiert beim Öffnen Typ ▸ Hersteller, Platzbefehle oben.

<a id="automation"></a>

## Automation

### Automation, Grundbaustein (v1.20.237)

`Models/Automation.swift` definiert das Kurvenmodell. Lage in absoluten Song-Pulsen (24 je Viertel), Werte in
der Einheit des Ziels (Fader linearer Gain 0 … `maxGain`, Panorama −1 … 1, Send 0 … 1, Parameter normiert 0 … 1).
Kurvenart gehört zum ausgehenden Segment; vor dem ersten Punkt gilt dessen Wert, nach dem letzten der letzte.
`target` ist fest je Hüllkurve. Kanonisch: nicht endliche Punkte verworfen, Lage/Wert geklemmt, danach stabil
sortiert, gleiche Lage: der zuletzt übergebene. Fehlerhafte bekannte Felder (`enabled`, `c`) lehnen die Datei ab.
Sprung (v1.20.361): Bedienung setzt Punkte über `AutomationLane.placing` — auf der Lage eines anderen Punkts mit anderem
Wert wandert dieser `jumpGap` (0,01 Puls) davor und hält; Lagen bleiben eindeutig, Tick und Format unverändert.

Gain und Pan verwenden einen eigenen Render-Lesepfad. Der Tick-Hazard
bleibt beim Tick. Plug-in-Parameter laufen über die Ereignisgrenze.

### Tick und Render

Main publiziert die Kurven im AutomationSnapshot. Der Tick liefert Stützpunkte
mit Host-Zeit, Schnitt, Freigabe, Sitzung und Epoche. Der Render interpoliert
nur innerhalb derselben Bindung bis zum nächsten regulären Punkt.
Bei neuer Sitzung, Sprung oder Kurvenrevision schneiden. Am Ende auf den
Handwert zurückgeben. Eine ungültige Host-Zeit liefert keine neue Lage.
Lautstärke und Panorama teilen die Kanalstufe. Pre-Sends zweigen davor ab.
Graphänderungen an ruhender Grenze, Handwerte ohne Graphumbau.

- Modi: `faderInterceptor` (Rack.setVolume) übernimmt Faderzüge während des Song-Laufs: Read → Übersteuerung
  (`touching`), Touch/Latch/Write → Übersteuerung plus Aufnahme. Write beginnt im 25-Hz-Takt, sobald der Song-Lauf
  eine Lage hat. Übernahme mit `AutomationLane.overwrite(returnToCurve: true)` je Abschnitt (Cycle trennt), ein
  Undo-Schritt je Sitzung; Touch beim Loslassen, Latch/Write beim Stopp. Handwert bleibt.
- Grenze: Unterpunkte innerhalb eines Pulses nach nominellem Bundle-Tempo (EXT bei Tempowechsel ungenau, R18-04).

- Griff: `MixerFader.onTouch` → `rack.faderTouched` → Engine `automationGrips`. Der Interceptor übernimmt nur Werte
  im Griff; übrige Eingaben setzen den Handwert. Beim Greifen `setAutomationTouch(gehörter Gain)`.
- Sitzungsende: Loslassen (Touch), Stopp (`automationTransportStopping(at: audioStop)` tastet an der Kante ab,
  `automationTransportStopped` übernimmt), Song-Lauf ohne Lage (Timer), `onAutomationLaneChange` bei anderem Modus/Aus/
  entfernt, `flushAutomationSessions(keepOpen:)` vor Speichern (offen) und vor Projektwechsel/Beenden (zu).
- Render: `touching` wirkt nur bei aktivem Lauf; `releaseAt` wird um `advanceHost` verschoben wie die Punkte.
  `allocateRenderResources` leert den Ring nicht.
- Tick: Schnitt je Kanal bei eigener `revision`; Position: neue Sitzung, `queuedJump`, Lage ≠ letzte + 1. Bei
  Positionsschnitt im laufenden Durchgang zuerst der linke Grenzwert der alten Lage 1 Hostick vor der Kante.
  Unterpunkte: höchstens 8, Rest per Suche gezählt (`dropped`), Schleife bricht ab.

### Panorama in der Automationsstufe (v1.20.243)

- Ziele der Stufe: `AutomationTarget.stageLane` (0 Lautstärke, 1 Panorama). Ringe `automationRing(slot, lane:)`,
  Index `lane·maxChannels + slot` (Rack, `TickOutputs`, Revisionen im Tick).
- Die Stufe existiert, sobald eine der beiden Hüllkurven Punkte hat; jede Spur hat eigenes `enabled`, eigenen Handwert
  (`hand`: Gain bzw. Pan), eigene Übersteuerung. Mit Stufe steht der Mixer auf Pan 0 und trägt nur Stumm/Solo.
- Panorama als lineare Balance in der Stufe. Pre-Abgriff liegt davor (Pre-Sends ohne Pan, wie bisher ohne Fader).
- Schreiben: Sitzungen und Griffe je `AutomationKey(id, Ziel)`; Abfangen in `setVolume` und `setPan`.

### Automation der Sends (v1.20.247)

- Weg: Kanalmixer (Post) bzw. Pre-Fader-Stufe → Send-Stufe (`AutomationStageUnit`, nur Gain) → Summierer des Busses.
  Nur Sends mit Hüllkurve mit Punkten haben eine Stufe (`Live.sendStages`, Bus → Knoten + Ringspur 2 …).
- Ein-/Ausbau in `syncSends` bei angehaltenem Renderweg, nur bei ruhendem Transport (wie die Kanalstufe, R18-05). Im
  Lauf: Stufen bleiben, eine Stufe ohne Send wird gelöst. Wechsel Pre ↔ Post löst die Stufe zuerst von der alten
  Quelle (ein Eingang, eine Quelle).
- Bus löschen (`detachSends`) und Kanal entfernen lösen die Stufe mit.
- Pegel: Handwert im Ring (`applySendLevels`), Ziel 0 … `maxSendLevel` roh im Snapshot; der Busweg danach hat dieselbe
  Länge wie der trockene Weg (Busausgleich), daher Vorlauf `extra` wie die Kanalstufe.
- Engine: `AutomationKey(id, target)` gleich nach `same(as:)`; alle Schleifen über `mixerTargets` (inkl. Hüllkurven
  entfernter Sends, deren Durchgang beim nächsten Ereignis endet).

- Ablöseregel für Send-Stufen, überall gleich: aus `sendStages` nach `retiringStages` (Knoten, Bus, Ringspur), gelöst
  nur in `finishSendRewire` nach dem neuen Fan-out, nur wenn keine Quelle bestätigt mehr auf sie zeigt (gescheiterte
  Abfrage = unbekannt = gespeist) und das Trennen gelang. Bis dahin bleibt die Ringspur reserviert.
- Clock-Vorlauf sinkt nicht, solange der Transport läuft; `transportStopped` rechnet neu.
- Verlust einer Route: `onAutomationGripsLost` sofort (Griff verwaist, Übersteuerung aus), Übernahme des Takes asynchron
  mit der Hostzeit des Verlusts.

### Plug-in-Parameter · Aus und Read

- Main löst Kanal, Komponente, persistente Insert-Instanz und Adresse gegen den
  aktuellen Parameterbaum auf. Zulässig sind reguläre Instrumentenkanäle und
  deren Inserts. ParameterHandState.supports begrenzt die Auswahl auf die
  getrennt prüfbaren Apple-Regler. Zusätzlich müssen Schreib- und Leseflag,
  endlicher Wertebereich, Handwert und serialisierbarer Klang vorliegen.
  Nicht gebundene Ziele bleiben im Dokument. Eine beliebige Pattern-CC-Spur
  mit demselben aufgelösten Ziel hat Vorrang, auch stumm oder außerhalb des
  Songs. Bestehende Controller-Zuweisungen reservieren ihr Ziel ebenfalls.
  Learn schließt belegte und noch zurückgebende Adressen aus. Baumwechsel
  beenden das Parameterlernen.
- ParameterHandState gehört Main. Schwache AU-Schlüssel trennen auch zwei
  Installationen derselben Komponente. Vor der ersten Bindung wird der
  ganze Handklang gesichert. Solange mindestens ein Regler gebunden ist
  oder eine Rückgabe aussteht, erhalten captureStates, Duplikat, Export und
  das Sichern von Kanalzug-/AU-Presets (`rack.storedState(of:)`) dieses Abbild. Änderungen im AU-Editor währenddessen werden nicht neu
  erfasst. Der letzte Wert der laufenden Kurve darf nie als Handwert dienen.
  Nach dem Block mit Rückgabe bestätigt der nächste gültige Render-Eintritt
  die abgearbeitete Befehlsfolge atomar. Ohne Bestätigung bleibt das Abbild.
  Bei neuem Klang gilt die neu geladene AU. SysEx wartet auf den Abschluss
  der Katalogübernahme. Das optionale hand der Kurve ist Zusatzinformation,
  für neue Bindungen zählt der Reglerwert im wiederhergestellten Klang.
- Eigener Dateischlüssel parameterAutomation. Alte Kurven unter automation
  bleiben lesbar. Ältere Leser überspringen den neuen Schlüssel und verlieren
  ihn beim erneuten Sichern. Insgesamt 32 Kurven pro Kanal, acht aktive
  Regler pro Einheit. Frei gesetzte Reglerpunkte liegen auf ganzen Pulsen.
  Ältere Zwischenlagen bleiben sichtbar und sperren Read bis zur Korrektur.
- Tick plant im Abstand von 1/24 Viertel. Kontinuierliche Werte ohne
  Rampenflag werden pro Puls interpoliert und als Sprung gesendet, ebenso
  bei EXT. Diskrete Ziele halten und runden in der Einheit des Reglers.
  INT-Rampen senden zuerst den Anfangswert. Die Kurvenrevision schneidet
  auf der nächsten geplanten Pulskante, ein Bindungswechsel auf der
  kompensierten Hostzeit des Befehls. Bereits gerenderte Samples sind fest.
- ParamAutomationInput pro AUEventQueue hat je 256 Einträge für Tick und Main,
  getrennt von den MIDI-Ringen, sowie 64 wartende Werte je Ziel. Render
  prüft Epoche und Sitzung und führt die sortierten Listen nach Hostzeit
  zusammen. Gleichstand folgt der Platznummer, innerhalb eines Platzes der
  Einreihung. Überfällige derselben Adresse im Platz werden zusammengefasst.
  Eine Rampe endet spätestens am Blockende. Der übrige Teil bleibt bis zur
  erneuten Gültigkeitsprüfung im Vorrat. Bei ungültiger Zeit bleibt alles
  liegen. Die Observer planen Read vor MIDI. Der CC-Weg prüft pro Platz
  Adresse und Belegung atomar vor der Ausgabe. MIDI-Reihenfolge bleibt erhalten.
- Freeze prüft vor Auftrag und Einbau. Beim Instrument-Freeze bleiben
  Insert-Kurven live, beim vollständigen Freeze sperren auch sie den Auftrag.
  Ein vorhandener Take bleibt bestehen. Die Zeile nennt den Sperrgrund.
  Für die Freigabe sind Lastvergleich, AU-Roundtrip und ein Hörtest erforderlich.

### Endkante und Neubindung

Kein Rückgabezustand je Platz mehr. Endet ein Durchgang (Song aus, `.release`) oder eine Sitzung (`endEdge`), entfernt
`endPass` alle ihre Einträge ab der Kante und begrenzt davor laufende Rampen. Eine Rückgabe entsteht genau dann, wenn an
der Kante ein Kurvenwert dieses Endes wirkt: der letzte Eintrag davor ist ein Wert, oder es gibt keinen und der zuletzt
ausgegebene (`Slot.emitted`, nachgeführt in `emitDue` auch für zusammengefasste) stammt aus ihm. Ziel ist die an der Kante
gültige Bindung derselben Adresse (`bindAt`); endete die Bindung vorher, hat der Bindungswechsel schon zurückgegeben. Die
Entscheidung ist wiederholbar (jeder Block rechnet sie neu, bis die Rückgabe ausgegeben ist).

Neubindung desselben Ziels (gleiche Adresse und Belegung, neue Generation, z. B. neuer Handwert oder neue Grenzen):
Kurvenwerte der alten Generation ab der Kante fallen weg, vorgemerkte Rückgaben bleiben und gehen auf die neue Generation
mit deren Handwert über; `Slot.emittedGen` folgt. Eine Rückgabe aus dem Ring, deren Zeit hinter dem Intervall ihrer
Generation liegt, gilt, wenn an dieser Zeit dasselbe Ziel gebunden ist (`bindAt`).

Die Endentscheidung prüft in beiden Zweigen (wartender oder schon ausgegebener Wert), ob zwischen dem wirksamen Wert und
der Kante eine Bindungsrückgabe am selben Regler liegt; dann keine Rückgabe. Neubindung desselben Ziels schreibt ihren
Handwert auf vorgemerkte Rückgaben, auch einen unbekannten (NaN: wird nicht ausgegeben); eine spätere Neubindung mit
bekanntem Handwert setzt ihn — wie die Auflösung über `bindAt` für Rückgaben aus dem Ring.

<a id="freeze"></a>

## Würfel, Freeze und paralleles Rendern

### Feste Würfelart (ab v1.20.199, Etappe 4)

- `TrackData.diceSeed` (optionaler Schlüssel `dice`, 1 … 2^52; 0/fehlend/ungültig = lebendig) → `TrackSnapshot.diceSeed`.
  Lebendig: Tick-PRNG `rtRandom` wie bisher (Zufallsfolge unverändert).
- Fest: jeder ausgelöste Step hat eine Nummer `TrackRuntime.fired` (gezählt ab `origin`, also ab Beginn des Zyklus
  der Spur in dieser Sitzung/dem Abschnitt). Würfel Nr. i kommen aus `RTRandom.keyed(seed, i, Zweck)` (SplitMix64):
  Zweck 1 = Zufallsrichtung, Zweck 2 = Wahrscheinlichkeit, dann je Anschlag Humanize-Zeit und -Anschlag in dieser
  Reihenfolge. Kein Zustand außer `fired`, keine Allokation.
- `join` (Einstieg mitten im Zyklus, Sprung, neue Spur im Lauf) setzt `fired` aus der Lage (Durchläufe × Zykluslänge
  in Steps + Lage) und bei Zufallsrichtung den klingenden Step aus Würfel Nr. `fired − 1`. Damit ergibt dieselbe
  Stelle dasselbe, auch nach einem Sprung. Durchläufe und Rest kommen aus einer Rechnung, eine Grenze im
  Rundungsabstand gilt als erreicht (v1.20.200, R9x-03).
- Feste Zufallsrichtung behält den Rhythmus der Vorwärtsfolge: Rasterplatz `fired − 1` mod n bestimmt die Länge
  (`TickKernel.gridStep`), gewürfelt wird nur, welcher Step dort klingt. Bei Gruppen 3+4 bleibt also 3/8–4/8; die Lage
  ist eine reine Funktion des Pulses und `join` exakt (v1.20.200, R9x-02, Entscheidung im Sinne des Konzepts).
  Lebendig unverändert (Länge des gewürfelten Steps).
- `LogicExport.play` (Export, Freeze) zählt die Steps gleich und würfelt mit denselben Generatoren: Export und Tick
  stimmen bei fester Würfelart überein (Test `exportRollsLikeTheTick`). Freeze rechnet eine Schleife und wiederholt
  sie; der Fingerabdruck enthält den Startwert.

### Freeze

Die Quellspuren bleiben mit eigenen Runtime-Slots stumm aktiv.
Der Tick bestimmt den tatsächlichen Ursprung. Der Take folgt seinen Quellen
und braucht einen zusätzlichen Platz. Fingerabdruck, Lage und Materialfassung
vor der Übernahme prüfen. Bei geänderten Voraussetzungen auftauen.
Ein eingefrorener Durchlauf wiederholt auch die eingerechneten Zufallswerte.
Beim Direkteinstieg erklingen bereits laufende Töne und Effektfahnen im Audio.
Beim automatischen Auftauen die mögliche gemischte Lage eines Ticks beachten.

### ParallelVoice

Der Kern ist im Produktgraphen noch nicht eingebunden. Für einen Einbau gilt
folgender Fehler- und Zeitvertrag.

- *Ein Bruch legt den Kern endgültig still* (`ParallelVoiceBreak`, einmal per CAS gesetzt): Sprung vor oder zurück,
  Blocklänge ≠ `periodFrames`, Hostzeit 0 oder mehr als ¼ Block neben der Vorhersage, abgewiesene Bestellung (Ring voll),
  Renderfehler (vom Strang vor `ready` gesetzt), `invalidate`, `stop`. Danach nur Stille, keine Bestellung, kein
  `prepare`. Kein Neuaufsetzen im selben Kern, weil AU- und Warteschlangenzustand nach einem Bruch unbestimmt sind; der
  Besitzer liest `brokenReason`, stoppt, schickt Not-Aus und baut neu auf oder spielt direkt weiter. Ein verspäteter
  Block (Ausgabe verpasst, Strom in Reihenfolge gerechnet) ist dagegen kein Bruch: Stille für diesen Block, weiter.
- *Stopp löst die Knoten* (13b-04): der Strang stoppt die Teil-Engine und löst Instrument und Inserts aus ihr, bevor er
  `finished` meldet; danach lassen sie sich anderswo einhängen, auch solange die Voice noch gehalten wird.
- *Frist* (13b-05): `periodFrames > maxFrames` wird beim Bau abgewiesen; jede andere Blocklänge legt still (neue Frist =
  neuer Kern).
- *Rest für den Einbau:* letzte Freigabe der Voice außerhalb des Audio-Callbacks halten; Host-Block-Installer und
  Nachprüfung nach Neustart nur für Bindungen der jeweils besitzenden Engine; Schlafen, Freeze, Plug-in-Wiederanlauf,
  Aux/Bus nur mit Besitzerwechsel oder Sperre; vorgerechnetes PCM bei Sofortstopp/Not-Aus sperren, beim geplanten
  Songende Offs auf dem Endpuls und Ausklang erhalten; Arbeitsintervall gegenüber der Geräte-Frist mit Audio System
  Trace belegen.

**Zeitvertrag für den Einbau (Codex 13b, verbindlich).** `T` = `Job.hostTime`, vorhergesagter Gerätebeginn des
Zielblocks; `D` = Vorlauf des Parallelwegs (ein bestätigter Block); `A_u` = Restlatenz ab der jeweiligen AU ohne D (beim
Instrument die ganze folgende Route einschließlich seiner selbst, beim Insert die Restlatenz einschließlich des Inserts);
`δ` = Versatz eines AU-Teilaufrufs im Auftrag in Host-Ticks; `Z` = musikalische Zielzeit eines Ereignisses.

| Größe | Wert |
| --- | --- |
| Beginn des Ausgabeblocks | `T` |
| Queue-Zyklusbeginn für den AU-Aufruf | `T − D + δ` |
| In die Queue einzureihende Ereigniszeit | `Z − (D + A_u)` |
| Abfragezeit für HostSync | `T + δ + A_u` |

Die Queue rechnet damit den Offset `Z − T − δ − A_u`. D geht genau einmal in den Routenvorlauf (INT und EXT). Die
Observer von Instrument und Inserts der Teil-Engine nehmen den Zyklusbeginn aus dem Auftrag, nicht aus dem
Manual-Zeitstempel (sonst überschreiben sie `renderHost`). Beim Umschalten tragen wartende Ereignisse alte Abzüge:
Pfadgeneration, Queue-Belegung, HostSync und Clock-Vorlauf an derselben Kante umstellen, alte Ereignisse entwerten oder
neu planen; die stille Begrenzung auf 100 ms und die Meldeschwelle 0,5 ms reichen dort nicht. Prüfung vor dem
Geräte-Gate: direkter und paralleler Weg liefern Note-On, Off und Automationsänderung am selben Ausgabesample, mit
Insert, Blockgrenze, bekannter Insertlatenz, ungültiger Hostzeit und abweichendem Pull.

<a id="ui"></a>

## Oberfläche und Anzeige

### Beobachtung

Kleine Blatt-Views lesen Scroll-, Playhead- und Interaktionszustand.
Lokale Gesten dürfen die Engine und den Fenstergraphen nicht global invalidieren.
Für Material und Kontrast siehe [Gestaltungsmuster](../Docs/GUI_DESIGN_SYSTEM.md).

### Zoom

- **Zoomvorschau (v1.20.472):** Step-Breite, Taktbreite und Spurhöhe laufen über `ZoomSlider`
  (NSSlider, `Views/ZoomPreview.swift`). Während der Mausfolge setzt nur `ZoomPreview` einen Faktor; die Ansicht folgt per
  `ZoomTransform` (Transformation, kein Neuaufbau von Regionen/Wellenformen/Step-Zeichnungen), beim Loslassen wird der
  Endwert einmal geschrieben. Tastatur/VoiceOver schreiben sofort. Messung Release M1 Pro je Schritt: Step-Breite 30 → 6 ms,
  Taktbreite 125 → 14 ms, Spurhöhe 88 → 8 ms; Loslassen einmalig ~90–112 ms (offen). Abbruch der Arrangement-Gesten hängt
  an `TimelineCancellation` (Escape + Pulsbreite) statt am Abbruchzähler je Zoomwert.

### Scrollgrenzen

Die Lane meldet Viewport und Topologie unabhängig von der Step-Breite.
`LaneMetrics.contentExtent(at:)` rechnet mit der wirksamen Rundung.
`ViewportController.effectiveMaxOffset` begrenzt Scrollrad, Trackpad,
Scrollbar und Pinch auf dieselbe Ausdehnung abzüglich Viewport, mindestens
null. Beim Pinch die neue gerundete Breite schon im Commit berücksichtigen.
Eine ältere, bereits gerundete Layoutmeldung darf nicht hochskaliert werden.
Bei Strukturwechseln und Projektwechsel laufende Gesten abbrechen.
`ObservationHygieneTests` prüfen die Isolation der Zeilen und Lanes.

### Sichtbereich und Gesten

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

### Zeilen beobachten die Engine nicht (ab v1.20.8)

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

### Playhead und Notenende

- Der Tick meldet je Step-Wechsel **Slot + Epoche** der Runtime-Bindung (`DisplayEvent`), nicht
  den Track-Index. Main löst über `slotOwner` (Umkehrung von `slotByTrack`, gepflegt in
  `runtimeBinding`/`releaseUnusedSlots`/`beginRuntimeSession`) zur Track-Identität auf; eine
  nicht mehr aktuelle Bindung (frühere Sitzung, freigegebener Slot) fällt weg.
- `PlaybackDisplayState` hält je Identität einen `TrackPlayhead` (`@Published step`). Das Objekt
  selbst veröffentlicht nichts. `PlayheadReader`/`CollapsedPlayhead` beobachten nur den Playhead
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
  `lastFiredNotes` ist seit v1.20.382 reine Anzeige (Architektur 12/2026 A6, R28-15): Main sendet daraus keine
  Offs mehr. Patternwechsel, Entfernen, Pattern-Ersatz und Stopp beenden Töne ausschließlich über das Notenbuch
  (angenommene Ausgabe, Port, Belegungsepoche); ein Ton einer entfernten oder abgelösten Spur endet an seinem
  geplanten Ende. Vorher konnte ein Anzeige-Off nach einem Ausgangswechsel ein anderes Ziel oder einen neuen
  Anschlag derselben Tonhöhe treffen. Überlappung derselben Tonhöhe auf Port/Kanal: ein neues On beendet das
  laufende (Retrigger) und erbt das spätere Ende; `tie` verlängert nur. Ein harter Schnitt am Abschnittswechsel wäre
  eine eigene Produktentscheidung (heute: Ende = geplantes Off; Pad/Hold ihre Dauer, MIDI höchstens Regionsende).

### Pegelanzeigen auf Ebenen (ab v1.20.6)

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

### GUI-Revision — Gesten- und Bearbeitungsverträge (v1.12.23)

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

<a id="assistent"></a>

## Assistent und Klangquellen

### Plan und Bauschritte des KI-Assistenten (ab v1.20.92)

- Ablauf: Planungsanfrage → `AssistantPlan` (Karte) → Änderungen im selben Gespräch → `buildFromPlan`:
  in einem Zug (`request(plan:)`) oder je Pattern (`request(plan:step:)`). Jedes Stück wird als
  zusammengesetztes Rezept (Kopf aus Schritt 1 + alle bisherigen Patterns + Stück) geprüft; erst der
  letzte Schritt bekommt den Ablauf und liefert den Vorschlag. Übernahme unverändert über den Vorschlag.
- Anfragen zählen je Stück (eine plus zwei Reparaturen). `endSession` verwirft Plan und Bauzustand.

- Antwort auf einen offenen Vorschlag (v1.20.100): `AssistantModel.reviseProposal` — keine neue
  Sitzung mit Planung, sondern eine Rezeptanfrage mit dem bisherigen Wunsch plus
  „Change your previous recipe …“ und dem letzten Rezept als `previous`. Ein offener Plan geht
  weiter über `revisePlan`.

### Kanäle eines neuen KI-Projekts (ab v1.20.91)

- Vorgabe: nur der gewählte Drum-Kanal bleibt (`keepChannels`), sonst keiner. Anfrage, Prüfung, Fingerabdruck
  und Übernahme sehen dieselbe gefilterte Kanalliste (`AssistantContext.keepingChannels`).

### Akkordfolgen in der KI-Anleitung (ab v1.20.90)

- `PadChords.guideText` wird aus `PadChords.families` erzeugt und hängt an `AssistantGuide.text`. Neue
  oder geänderte Folgen landen so automatisch in der Anleitung; `guideVersion` dabei erhöhen.

### Akkordnamen im Zusammenhang (ab v1.20.89)

- `ChordNamer.labels(for: Pattern)` ist rein; die Engine ruft es nach `publishSnapshot` einmal je
  Main-Durchlauf für das aktuelle Pattern. Ergebnis liegt nicht-@Published in `TrackViewModel.chordLabels`;
  `setChordLabels` schickt `objectWillChange` nur bei Änderung, also zeichnet nur die betroffene Zeile neu.
- Step-Taste und Step-Karte nehmen den Namen von dort, sonst wie bisher `shortChordName`/`chordName`.

### Modellwahl der Programme (ab v1.20.87)

- Claude Code `--model`, Codex `-m` und `model_reasoning_effort` kommen aus den Einstellungen; leer oder
  ungültig (`isValidModel`) = Vorgabe des Programms, Denktiefe außerhalb minimal…xhigh = medium.
- Codex standardmäßig mit der eigenen Einstellung des Macs (ab v1.20.88): nur `model` und
  `model_reasoning_effort` vor dem ersten TOML-Abschnitt; der Rest der config.toml bleibt ignoriert.

### Mistral Vibe als Weg des Assistenten (ab v1.20.80)

- Gleicher Prozessvertrag wie Claude Code/Codex (`AssistantChildProcess`, leerer Ordner, neu
  gebaute Umgebung ohne Schlüsselvariablen), zusätzlich `AssistantCLIAdapter.vibeOverrides`.
  Vibe liest den Schlüssel selbst aus dem Schlüsselbund; FoF fragt nur dessen Merkmale ab.
- Ohne Statusbefehl gibt es keine Abo-Prüfung wie bei Claude/Codex: der Schlüssel gehört dem
  Konto des Benutzers. Weg nur auf ausdrücklichen Wunsch (Stephan, Mistral-Abo).
- Antwort nur aus der letzten Assistenten-Nachricht des Stroms; dieselbe Prüfung wie überall.

### Versionen und Pattern erweitern (ab v1.20.78)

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

### Klangkatalog und SysEx an Instrumente (ab v1.20.75)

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

### KI-Assistent (ab v1.20.54)

**Ab v1.20.70 — Chat und Instrumente:**
- Ansicht: `AssistantPanel` im `MixerDock` (`@AppStorage("showAssistant")`), Modell über `AssistantHub` (eins je
  App-Lauf). Kein Bestätigungsschritt vor dem Senden. Jede Nachricht ist eine eigene Sitzung (Generation, höchstens drei
  Anfragen, Reparaturen selbsttätig); das letzte gültige Rezept geht als `previous` mit. Übernehmen bleibt ein Klick.
- Rezeptschlüssel `instruments`: Plug-ins nur aus der installierten Liste (Compiler prüft), Preset/Regler werden erst
  nach dem Laden zugeordnet (`AssistantSoundApplier`, Bericht `soundReports`). Klang beim Laden: `pendingSounds` nach
  `restoreState`, vor `attach`/erstem Rendern; vor `setInstrument` vorgemerkt. Nur Main.
- Neues Projekt: Belegungen gehen in `file.instruments` (anderes Plug-in ohne Zustand, gleiches behält ihn).
- CC-Spur `parameter`: bindet `ccParameter` mit Adresse und `componentKey` nur an ein geladenes Instrument, das im
  selben Rezept nicht ersetzt wird.
- Das Pattern-Ziel setzt Kanäle über `installPattern(prepare:)` im selben Transportbesitz vor
  Tausch und Snapshot, nach Vorprüfung (`canApplyAssistantInstruments`). Eine Spur mit Ausgang ≠ `.midi` ohne Route ist
  im Snapshot stumm (nie Rückfall auf externes MIDI). KI-Klang lebt nur im Ladeauftrag (`Live.pendingSound`), stirbt mit
  Austausch/Abbau; nach Einhängen Bericht und Zustand ins Modell. Fingerabdruck: Komponente, Reglerkatalog, Dokument.
- Ab v1.20.160 — Busse und Sends: Rezeptschlüssel `busses`/`sends` → `AssistantRouting`. Der Compiler prüft Namen,
  Platz und höchstens `maxSendsPerChannel` je Kanal (vorhandene Sends eingerechnet, gleicher Bus ersetzt). Anwenden in
  fester Reihenfolge: Busse, Instrumente, Sends (`setSends`), im Pattern-Ziel innerhalb von `installPattern(prepare:)`,
  im neuen Projekt direkt in `file.instruments`. Fingerabdruck mit Bussen und Send-Zielen, nicht mit Pegeln.
- Ab v1.20.161 — Cardinal-Patches: `cardinal` im Instrumenteneintrag → `CardinalPatch` (`patch.json`) im Klang
  (`AssistantSound.cardinal`), angewandt wie jeder KI-Klang (sofort bei bereitem Instrument, sonst `pendingSound`).
  Zustand über DPF: `fullState["data"]["states"]` ersetzt den Eintrag `patch` (Base64), übrige Zustände bleiben.
  Die Modultabelle `CardinalCatalog` ist an die in Cardinal gebündelten Modulfassungen gebunden; neue Module oder
  eine neue Cardinal-Fassung: Nummern aus den Quellen nachziehen, Probe `cardinalPlaysTheLoadedPatch` laufen lassen.

### Gefühl im Rezept (ab v1.20.324)

- Schlüssel je Spur: `ghost` (Anschlag für `g`/`ghosts`, Vorgabe 35), `offsetMs` → `timingOffset`, `humanizeMs`/
  `humanizeVelocity` → `Humanize`; je Ereignis `nudge` in Prozent des Steps → `Step.nudge`. Grenzen sind die des
  Modells; außerhalb ist es ein Fehler (keine stille Begrenzung). Alles optional.
- `AssistantPatternExport` schreibt dieselben Schlüssel: Anschläge als X (127), x (Spuranschlag = häufigster Wert
  64…126), g (Ghost = häufigster Wert unter 64), abweichende Anschläge und Nudge als Ereignis. Export → Compiler
  ergibt dieselben Steps (Test `exportShowsTheFeelAndCompilesBack`).
- Phrasen (v1.20.325): `repeat` vervielfacht die Phrase von `steps` Steps (frische Step-IDs), `variations` leert
  einen Durchgang und füllt ihn über dieselbe Funktion `content` neu. Der Export schreibt solche Spuren als lange
  Spur ohne `repeat` aus (verlustfrei, nur länger).

### Harmonie aus den Büchern (ab v1.20.326)

- Eine Quelle für Würfel und KI: Folgen, die der Würfel spielen kann, stehen in `PadChords.families` (neue mit
  `more = true`, im RND-Menü als Untermenü). `AssistantHarmony.text` enthält nur Regeln und Folgen, die der Würfel
  nicht darstellen kann (Umkehrungen „X/n“, Tonartwechsel). Seiten sind gedruckte Seiten.

### Groove-Bibliothek (ab v1.20.327)

- `Grooves.json` (ThirdParty/groove-midi-dataset, CC BY 4.0) entsteht reproduzierbar mit `Tools/grooves/convert.py`.
  Eintrag: style, name, bpm, meter, unit (16/12 = Steplänge), grid (Steps je Takt), cymbal, drummer, kind
  (beat 2 Takte / fill 1 Takt), tracks {Kick, Snare, Hat, Toms, Ride, Crash: [step, notes, velocity, nudge%, ratchet]}.
- `GrooveLibrary.all` liest einmal, verwirft ungültige Einträge (Grenzen wie im Modell). Auswahl: Kandidaten gleicher
  Taktart und Art, nach Tempoabstand, bei Gleichstand nach Lage in der Datei — Variante n ist stabil.
- Rezeptspur `groove` erzeugt nur gewöhnliche Step-Spuren (isDrum, Nudge, Ratchet); nichts im Tick-Pfad ist neu.
  Fill ersetzt den letzten Takt, auf das Raster des Grooves umgerechnet.
- Krumme Takte (v1.20.328): ohne Aufnahme in der Taktart baut `assembleBar` jeden Takt aus einem Takt eines geraden
  4/4-Grooves nach `groupSixteenths` (Rolle je Gruppenanfang 0/4/12/8, Folgeschläge der Gruppe von 8 bzw. 0);
  Fill über `tail` (letzte Sechzehntel eines 4/4-Fills, bei längeren Takten davor der gebaute Takt).

### Gezählte Akkordketten (ab v1.20.329)

- `ChartHarmony.json`/`.txt` (ThirdParty/billboard-statistics) entstehen mit `Tools/harmony/billboard_stats.py` aus
  McGill Billboard (CC0); im Repo nur Zählungen. `ChordChain.chains` liest einmal und verwirft widersprüchliche Ketten.
- Würfel: `Shape.chain` zieht Start und Folgeakkord gewichtet; mit Skala `PadChords.fitted` (nur passende Akkorde,
  mindestens drei). Die zufällige Bücherwahl schließt Ketten aus.
- Je Stil (v1.20.330): `StyleHarmony.json/.txt` (ThirdParty/choco-statistics, ChoCo CC BY 4.0) mit
  `Tools/harmony/choco_stats.py`; Schlüssel „stil|dur/moll“, Familien `style-<stil>-<major|minor>` mit `styles = true`.

<a id="export"></a>

## Import, Export und Werkzeuge

### DAWproject-Import (v1.20.235)

`DAWProjectImport` liest im Hintergrund nur `project.xml` aus dem Zip (`/usr/bin/unzip`, Zip < 2 GB, XML < 512 MB,
höchstens 4 Mio. Elemente, keine externen Entitäten) in einen kleinen Elementbaum. **Zeitvertrag** (gilt auch für
Etappen 6–8): Arrangement-Positionen in Schlägen (Viertel); `timeUnit` vererbt sich, `contentTimeUnit` gilt im Clip;
Sekunden werden über das feste Tempo umgerechnet; FoF-Ticks = Schläge · 960, gerundet. Clip-Abbildung für einen Inhalt
bei Inhaltszeit c: ohne Schleife Lage `time + c − playStart` für c ≥ playStart; mit Schleife `[loopStart, loopEnd)`
erst der Durchlauf ab playStart bis loopEnd, dann die Schleife wiederholt bis Clipende; Noten am Clipende gekürzt.
Verschachtelte Clips werden von innen nach außen abgebildet. **Ablehnung** statt Zeitverlust: Tempo-Automation mit
mehr als einem Wert (oder einem anderen als dem Transport-Tempo), Tempo außerhalb 20–300 BPM, Taktartwechsel neben dem
Taktstrich, mehr als 16 Taktarten, mehr als 64 Abschnitte, Spurgrenzen. **Abbildung**: je Notenspur (auch in Ordnern)
eine lineare MIDI-Spur (höchstens 64), je Clip eine Region (überlappende Clips einer Spur zusammengelegt), Kanal = der
häufigste Notenkanal; Song mit einem Abschnitt je Taktart-Segment (höchstens 64 Takte, Rest folgt), Pattern je
Taktart. Übernahme als `PresetFile` über `loadData` (gleicher Ladeweg wie Öffnen: Stillstand, Undo leer), danach ohne
Pfad und ungesichert. Hinweise auf nicht Übernommenes (Geräte, Audio, Automation, Controller, Spuren > 64, mehrere
Kanäle). Prüfung mit einer Datei aus einer fremden DAW steht aus.

- **Import (R16-01…07).** Ablauf: Datei wählen → Hintergrund liest, prüft und kodiert → Main prüft Ticket
  (`dawImportTicket`, nur der jüngste) → `confirmDiscardOrSave` mit dem dann aktuellen Stand → sofort `loadData`. Clip:
  `enable="false"` klingt nicht; ohne `duration` gilt ohne Schleife `playStop − playStart`, sonst Ablehnung
  (`clipWithoutLength`); `playStop` begrenzt den Inhalt; `reference` über Kennungen aus Arrangement/Scenes (Tiefe ≤ 16,
  fehlend → `unresolvedReference`). Innere `Lanes track=` einer anderen Spur werden nicht zugeschlagen (Hinweis).
  Taktarten gegen `TimeSignature.isValid` (`unsupportedMeter` mit Lage); gleiche Taktart hintereinander ein Segment.
  Tempo: ein Automationspunkt bei 0 ersetzt den Transportwert, jede Abweichung ist ein Wechsel. Ordner-Stumm/Solo erben.
  Spuren ohne `contentType` zählen, wenn sie Noten haben. Ticks: Anfang und Ende absolut gerundet, Länge als
  Differenz; Noten hinter dem gerundeten Ende fallen weg. Budget beim Ausrollen: je Clip `maxNotesPerRegion`, gesamt
  64 · `maxNotesPerRegion`.

### Export

LogicExport und DAWproject müssen Start, Abschnittstempo und Lage der
Noten gemeinsam mit der Wiedergabe auswerten. Export ist kein Beleg
für die tatsächliche Audioausgabe. Für gerenderten Klang gilt der Bounce-Vertrag.

### Bounce (v1.20.462)

- Echtzeit über den laufenden Graph (Plug-ins out-of-process, Clock auf eigenem Thread). Abgriff an den Mess-Taps von
  Summe und Kanalmixern (`BouncePort`, Zeiger mit Leserzähler; `BounceRing` 2 s, Abtast-/Hostzeit-Kontinuität, sonst
  Abbruch). Taps laufen nicht auf dem Renderthread; Tick-Pfad und Render-Observer unverändert.
- `BounceWriter` (eigener Thread): Beginn am ersten Sample ab Hostzeit des `BarClock`-Ankers Puls 0 der neuen
  Sitzung, Ende am bestätigten Songende (`natural`) plus Ausklang; Float-Rohdateien, dann Formatwandlung, Ordner per
  Umbenennen veröffentlicht, bei Fehler gelöscht.
- `bouncePlan` überschreibt `playSong`/`playbackLayout` während des Laufs (einmalige Fassung, Cycle als Bereich).
- Schreibweg/Undo: Datei-Export ohne Undo.
- Abbruchgrund (v1.20.482): `BounceDrop` (erster Grund, CAS) und Ring-Unterkennung (`BounceRing.failReason`: 1 Zeit/Format,
  2 Rate, 3 gleichzeitig, 4 voll, 5 Zählungslücke, 6 Hostzeit) im Dialog. Lückenlos ist die Abtastzählung; die Hostzeit
  der Abgriffe darf bis 2 ms (mindestens 4 Frames) von der Vorhersage abweichen. Ring 4 s.
- Offline (v1.20.485, Stufe 1): `offlineBounceJob` nur für reine lineare Audioprojekte ohne Busse, Sends, Automation,
  Tempokarte, Gate und Stems; sonst Echtzeit. `OfflineBounce.run` baut je Spur Quelle → Effekte → Gain-Stufe (EQ, +6 dB)
  → Mischstufe → Summe in einer eigenen Offline-Engine, gleicht die Plug-in-Latenz je Kanal aus und schreibt über
  `BounceFormat.encode`.
- Während des Bounce kein Ruhezustand (`rack.bounceKeepsAwake`): Einschlafen verdrahtet neu und risse den Abgriff.
- Zeitachsenbreite Zeichenflächen über `WideCanvas` (Kacheln ≤ 2048 pt): ein `Canvas` wird als eine Metal-Textur
  gerastert, über 16384 px bricht RenderBox ab.

### Werkzeuge

[Format 1](../Docs/WERKZEUGE.md) ist der öffentliche Vertrag.
ToolRunner startet das lokale Programm per posix_spawn in eigener Prozessgruppe.
Abbruch sendet TERM, nach fünf Sekunden KILL an die Gruppe. Arbeitsordner
erst nach Abschluss aufräumen. Nur ein Auftrag besitzt Fortschritt und Vorschau.
Ergebnisse vorab im Hintergrund lesen und wandeln, Quelle und Dokument erneut
prüfen. Übernahme synchron in einem Undo-Schritt. Erst Tempo, dann Ausrichtung,
Stems und MIDI, zuletzt Marker. Sekunden über displayTempoMap in Pulse umrechnen,
ohne Karte das Projekttempo verwenden. Der Prozess selbst hat kein Undo.

Die Werkzeugvorschau verwendet dieselben im Hintergrund gelesenen Noten wie die Übernahme.
ToolMIDIReader wandelt den nullbasierten Kanal genau einmal in 1…16 um. Pro Datei und
Kanal entsteht eine Spur. Gruppen zählen vor der ersten Änderung gegen das Spurlimit.
Stems und ein neu gewähltes Instrument teilen das Racklimit. Ein vorhandener Kanal
wird per UUID geprüft. Undo entfernt die neuen Spuren in umgekehrter Reihenfolge.
Die zuerst angelegte Spur verwaltet den neuen Mixerkanal über InstrumentRemoval,
einschließlich Schutz vor Entfernung bei weiteren Nutzern. Redo stellt ihn vor der Spur wieder her.
Kanal 10 setzt die Drum-Anzeige. Die Empfehlung bevorzugt eine geladene DrumMap vor
Namenshinweisen. Das Werkzeug selbst kann weder ein Plug-in bestimmen noch eine Installation starten.

Die Loop-Aliase lesen den Mute-Stand aus StepRowsModel. Der Klickpfad prüft die
Clip-ID erneut. Derselbe Pattern-Index teilt seinen Zustand über alle Clip-Verwendungen.
Beim Dateiimport auf neue Spur vor Einbau Dokument, Rate, Tempo und Taktlänge erneut prüfen.

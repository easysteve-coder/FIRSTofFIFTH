# Changelog

Alle nennenswerten Änderungen am Projekt, gegliedert nach Versionen.
Format: [Semantische Versionierung](https://semver.org/lang/de/)

## [1.20.486] — 2026-12-21

- Aufräumen vor der Veröffentlichung: versehentlich eingecheckte Coverage-Datei (`default.profraw`, 1,8 MB) aus Quelle
  und App-Paket entfernt; `*.profraw` steht in `.gitignore`.

## [1.20.485] — 2026-12-20

- **Offline-Bounce, Stufe 1 (wie Logic):** Besteht das Stück aus linearen Audiospuren, rechnet der Bounce ohne
  Audiogerät und schneller als Echtzeit – mit Regionen (Pegel, Blenden, Überdeckung), Effekten (eigene Instanzen mit dem
  gesicherten Klang, Latenz je Kanal ausgeglichen), Kanal-EQ, Fader, Panorama, Stumm/Solo und Summenpegel. Instrumente,
  Patterns, Loops, Busse/Sends, Automation, Tempowechsel, Gate und Stems bleiben beim Echtzeit-Bounce; FoF wählt selbst.

## [1.20.484] — 2026-12-20

- **Bounce bricht nicht mehr ab, wenn eine Spur früher endet** (iMac, „Kennung 8“): Während eines Bounce schläft kein
  Instrument ein, ein schlafendes wird geweckt. Das Einschlafen nach Stille verdrahtet den Kanal neu; sein Abgriff
  bekam dabei eine Lücke.

## [1.20.483] — 2026-12-20

- **Cycle im Lineal wie in Logic** (Stephan: „fummelig“): obere Hälfte des Lineals gehört dem Cycle – ziehen setzt ihn,
  die Mitte ziehen verschiebt ihn, einen Rand ziehen ändert die Länge, Klick schaltet ihn ein/aus. Untere Hälfte: Klick
  spielt ab diesem Takt wie bisher. Der Cycle-Balken ist höher und leichter zu treffen.
- **Plus an der Pattern-Zeile** öffnet ein Menü: gezeigtes Pattern einsetzen, neues Pattern hier, vorhandenes einsetzen,
  Pattern zeigen.
- **Bounce-Bereich nennt die Takte** („Cycle · Takte 5–8“).
- **Takes in schmalen Regionen:** kurze anklickbare Anzeige „3/5“ statt nur Text.
- **Abtastrate:** Hinweis nennt Datei- und Geräterate und den Weg zur Einstellung, auch bei Stücken mit Tempokarte.
- Loop-UNDO erklärt den Unterschied zu ⌘Z; die Loop-Zeile im Arrangement sagt der Vorlesefunktion Zustand und Länge.

## [1.20.482] — 2026-12-20

- **Absturz nach einer Aufnahme behoben (iMac):** Zeichenflächen über die volle Breite der Zeitachse (Wellenformen,
  MIDI-Regionen, Automation, Loop-Zeilen im Arrangement, Pattern-Abschnitte) werden in Kacheln gezeichnet. Eine einzelne
  Fläche über der Höchstgröße der Grafikkarte (16384 Pixel, am Retina-iMac ab 8192 Punkten) brach das Programm ab.
- **Abtastrate in den Einstellungen** (Audio, wie in Logic): die Raten, die das Gerät anbietet; gilt für das Gerät.
  Dateien mit anderer Rate bleiben weiter still (Umwandeln folgt).
- **Bounce nennt den Grund eines Abbruchs** mit Kennung (Überlast, Festplatte, Gerät, Lücke …). Die Prüfung der
  Hostzeit zwischen Audioblöcken toleriert jetzt bis 2 ms (vorher 4 Frames, bei 96 kHz 0,04 ms: Abbrüche „Kennung 8“
  je nach Interface); lückenlos bleibt über die Abtastzählung streng geprüft. Zwischenspeicher 4 s statt 2 s.
- **Diagnose für Layout-Hänger** (nur auf Anforderung): `defaults write ~/Library/Preferences/com.firstoffifth.sequencer
  layoutDiagnose -bool YES` schreibt Neuaufbauten der Hauptansichten nach `~/Library/Logs/FIRSTofFIFTH-layout.txt`.

## [1.20.481] — 2026-12-20

- **Automation von Plug-in-Reglern, Schritt 1 (Codex-Paket 20):** In der Automationszeile unter einer Spur lässt sich
  über **Instrument/Effekt ▸ Parameter** (mit Suche) ein Plug-in-Regler wählen; Modi Aus und Read. Vorerst nur Ziele,
  deren Wert sich sicher zurückstellen lässt (Apple Sampler Lautstärke/Stimmung, Tiefpass, Delay, EQ-Band-Bypass).
  Beim Sichern bleibt der von Hand eingestellte Klang erhalten, auch bei Kanalzug- und Plug-in-Presets. Liegt auf
  demselben Regler eine CC-Spur, gewinnt die CC-Spur; die Zeile nennt den Grund. Ältere Fassungen laden solche
  Projekte ohne diese Kurven. Touch/Latch/Write folgen.
- **Werkzeuge auffindbar (Codex-Paket 22):** Menü **Region ▸ Werkzeuge** mit denselben Einträgen wie der Rechtsklick,
  dazu **Werkzeuge einrichten…** (zeigt erkannte und fehlende Werkzeuge mit Installationsbefehl) und Werkzeug-Ordner.
  `tool.json` kennt optional `name_en`/`description_en`.
- **Schlagzeug zu MIDI hörbar:** Der MIDI-Kanal der Werkzeugdatei bleibt erhalten (Kanal 10). In der Vorschau wird das
  Ziel gewählt – vorhandenes Instrument, neues Instrument oder externes MIDI –, bei Drums mit Vorschlag eines
  Drum-Instruments. Hinweis zur Reihenfolge (erst Tempo, dann Noten), wenn ein Tempowerkzeug installiert ist.
- **Neue MIDI- und Step-Spur mit Instrument:** „+ ▸ Lineare MIDI-Spur“ und „Step-Spur“ bieten vorhandene
  Instrumentkanäle, **Neues Instrument ▸** und Externes MIDI; ein Rückgängig-Schritt. Der Kopf der linearen MIDI-Spur
  zeigt eine Ausgangs-Taste mit dem aktuellen Ziel.
- **Loop je Abschnitt:** In der Loop-Zeile des Arrangements „In Pattern B stummschalten“ (mit Zahl der Clips), stumme
  Flächen schraffiert. Import auf eine belegte Loop-Spur nennt die betroffenen Patterns und bietet eine neue Spur an.

## [1.20.480] — 2026-12-20

Bedienung nach dem Durchspielen üblicher Abläufe (Claude und Codex-Paket 21 unabhängig):
- **Loops und Begleitspur zusammen:** Solange noch kein Pattern im Arrangement liegt, läuft das aktuelle Pattern mit
  seinen Loop-Spuren über das ganze Stück neben den linearen Spuren mit (reine Step-Patterns nicht, damit ein lineares
  Stück keine ungefragten Steps bekommt). Mit dem ersten Pattern-Clip gilt das Arrangement.
  (Behebt, dass mit 1.20.476 Loops neben einer Begleitspur stumm blieben und keine Loop-Aufnahme möglich war.)
- **Freie erste Aufnahme auch mit der Aufnahmetaste:** Die rote Taste im Loop-Kopf und R nehmen auf der ersten, leeren
  Loop-Spur im Stillstand frei auf wie das Pedal – erster Druck beginnt, zweiter schließt die Schleife.
- **Rechtsklick auf einen Pattern-Clip:** Pattern öffnen, **Pattern umbenennen …** (neu, mit Rückgängig), Duplizieren,
  Pattern wählen, Löschen. Neue Clips sind so lang wie das Pattern statt immer einen Takt.
- **Cycle auf Region setzen:** Rechtsklick auf eine MIDI-Region im Arrangement setzt den Cycle auf ihre Takte (wie Logic).
- **Klarere Texte:** „Projekt öffnen…“ statt „Preset öffnen…“ (Verwechslung mit Plug-in-Presets), Loop-Spuren
  „Audiodatei importieren…“ wie lineare Spuren, „Lineare MIDI-Spur hinzufügen“, neuer Hinweis im leeren Arrangement
  (der alte beschrieb Pattern-Kacheln, die es nicht mehr gibt).
- **Keine toten Tasten:** Die Performance-Aufnahme ist im Arrangement ausgeblendet statt dauerhaft grau.
- **Bounce nennt den Grund**, wenn es gerade nicht geht (etwa „Eine Spur ist zur Aufnahme scharf“).

## [1.20.479] — 2026-12-20

- **Kanalzug-Einstellungen und Plug-in-Presets wie in Logic (Codex-Paket 18):**
  - Rechtsklick auf den Kanalnamen im Mixer: **Kanalzug-Einstellung sichern…** und **laden ▸** (Datei `.fofstrip` im
    FoF-Ordner unter „Kanalzüge“). Enthalten: Instrument mit Klang, Effekte mit Einstellungen und Reihenfolge, EQ,
    Sends und Ausgang (Busse nach Namen). Nicht enthalten, wie in Logic: Fader, Panorama, Mute/Solo, Automation, Name.
    Fehlt ein Bus, erscheint ein Hinweis. Laden ist ein Rückgängig-Schritt.
  - Rechtsklick auf einen belegten Instrument- oder Effektplatz: **Preset sichern…** und **Preset laden ▸** als
    `.aupreset` im Logic-Ordner – austauschbar mit Logic. Werks- und Nutzer-Presets des Plug-ins im selben Menü.
- **5/4-Loops nachgebessert** (unabhängige Prüfung):
  - Wird eine spontan aufgenommene Spur gelöscht oder rückgängig gemacht, fällt auch ihre Länge weg; vorher blieb sie
    als Vorgabe stehen und die nächste Aufnahme startete erst auf der Eins. Eine im Menü gewählte Länge bleibt.
  - Ein Tritt kurz vor dem Schlag verliert den ersten Schlag nicht mehr: der Aufnahmespeicher ist sofort bereit.
  - Stopp und Neustart, während eine Spur scharf ist, setzen den Aufnahmebeginn in der neuen Wiedergabe neu.
  - Mit „An der Eins neu“ beginnt auch die spontane Aufnahme auf der Eins (vorher klang sie verschoben).

## [1.20.478] — 2026-12-20

- **Loops in eigener Länge (Polymetrik, Codex-Paket 19):** Eine Loop-Spur kann jetzt eine Länge in Schlägen haben, etwa
  ein 5/4-Loop über einem 4 × 4/4-Loop.
  - **Spontan per Pedal:** Läuft das Stück oder gibt es schon Loop-Material, setzen zwei Tritte auf einer leeren Spur
    Anfang und Ende – jeweils auf den nächsten Schlag gerundet. FoF zählt die Schläge selbst.
  - **Vorangekündigt:** Im Längenmenü der leeren Spur „Schläge“ (1–16 im Nenner des Projekts) und Wiederholungen
    (1–16) wählen. Ein Tritt startet auf der Eins, die Aufnahme schließt nach genau dieser Länge selbst.
  - **Durchlaufend** (Vorgabe): Der Loop läuft gegen die Takte weiter, 5 gegen 16 Schläge treffen sich nach 80 Schlägen.
    **An der Eins neu:** Der Loop beginnt auf jeder Takt-Eins neu, der Rest bis zur Eins bleibt still.
  - Spurkopf, Pedalanzeige und Arrangement zeigen die Länge (etwa „5/4 ×2“); Overdub, Bounce und Logic-Export
    berücksichtigen sie. Positionieren, Cycle und Stopp/Start finden die richtige Stelle im Loop.
  - Datei: optionale Felder; ältere FoF-Fassungen dehnen einen solchen Loop auf einen Projekttakt.

## [1.20.477] — 2026-12-20

- **Pedalfenster:** Das Pedal sieht jetzt aus wie ein Sustain-Pedal – schwarzes Gehäuse, verchromter Hebel am hinteren
  Scharnier, Kabel und Leuchtdiode. Beim Warten blinkt die Diode gelb, ist das Pedal erkannt, liegt der Hebel unten und
  die Diode leuchtet grün.

## [1.20.476] — 2026-12-20

- **Begleitspur spielt immer:** Liegt lineares Audio oder MIDI auf der Zeitachse, spielt Play das Stück vom Startpunkt bis
  zum Ende – auch wenn zuletzt in den Pattern-Editor geklickt wurde. Patterns klingen dort, wo sie im Arrangement liegen,
  und lassen sich parallel zur Begleitspur hineinziehen. Ohne lineare Spuren spielt der Editor wie bisher die
  Pattern-Schleife.
- **Hänger beim Ziehen im Arrangement (iMac mit Maus):** Mit Maus zeigt macOS feste Rollbalken, die Platz wegnehmen. In
  den ineinander liegenden Rollbereichen des Arrangements schaukelten sie sich nach dem Loslassen eines Pattern-Clips
  gegenseitig auf – FoF zeichnete endlos neu und reagierte nicht mehr. FoF verwendet jetzt überlagernde Rollbalken
  (erscheinen beim Rollen), wie mit Trackpad. Wer in den Systemeinstellungen „Rollbalken immer einblenden“ gewählt hat,
  behält diese Einstellung.

## [1.20.475] — 2026-12-20

- **Effekte richtig einsortiert:** Das Effektmenü erkennt bekannte Bauarten auch ohne Gattungswort im Namen – etwa 1176,
  LA-2A, Fairchild, FET, Opto, Vari-Mu als Dynamik; Plate, Spring, Shimmer, Space, Temperance als Hall; Pultec und
  Channel Strips als EQ; Tape und Amps als Verzerrung.
- **Eigene Zuordnung wie in Logic:** Im Effektmenü unter **Kategorie zuordnen ▸ Hersteller ▸ Plug-in** lässt sich jede
  Kategorie selbst festlegen oder auf „Automatisch“ zurückstellen. Die Zuordnung gilt für alle Projekte.
- **Rechtsklick auf die Aufnahme einer Loop-Spur** bietet oben **Audiodatei importieren…** – auch auf einer leeren Spur.

## [1.20.474] — 2026-12-20

Nach Stephans iMac-Test:
- **Freie erste Aufnahme sichtbar:** Solange die erste Loop-Aufnahme frei läuft (Transport steht), zeigt die Wellenfläche
  der Spur einen roten pulsierenden Rahmen mit „● AUFNAHME FREI“ und laufender Zeit, und die Aufnahmetaste leuchtet rot.
- **Lernfenster des Pedals neu gestaltet:** dunkle FoF-Fläche, gezeichnetes Pedal mit Lampe (wartet: pulsiert bernstein,
  erkannt: grün), Spurname, Rückmeldung mit CC, Kanal und Gerät.
- Die Audio-Diagnose löscht Aufzeichnungen, die älter als 7 Tage sind; sie darf damit dauerhaft eingeschaltet bleiben.

## [1.20.473] — 2026-12-20

Bedienkonzept nach Logic (Codex-Paket 15) und mehr Sends:
- **Bereiche einzeln ein- und ausblenden:** Arrangement (G), Pattern-Editor (E) und Mixer (X), über Knöpfe in der
  Steuerleiste und das Menü Darstellung; eingeschaltete Bereiche sind hervorgehoben, Tooltips nennen Name und Kürzel.
  Der KI-Assistent steht ebenfalls unter Darstellung.
- **Einheitliche Piktogramme** in der Steuerleiste, gruppiert nach Bereichen, Werkzeugen und Einstellungen; bei schmalem
  Fenster eine zweite Zeile statt abgeschnittener Tasten.
- **Verschiebbare Trennbalken** mit sichtbarem Griff an sechs Stellen, u. a. zwischen KI-Assistent und Mixer und zwischen
  Mixer und Spuren; gleiche Bedienung überall.
- Einheitliche Begriffe in Menüs („Spur“, „löschen“), Löschgruppen abgesetzt, Löschdialoge nennen, was verschwindet.
- **Bis zu 8 Sends je Kanalzug** (vorher 2), wie in Logic. Der Mixer zeigt nur belegte Plätze und einen freien; die
  Höhe wächst mit dem vollsten Kanal.

- **Kanalzug verschwindet mit der letzten Spur** (Codex-Paket 16): Wird die letzte Spur gelöscht, die ein Instrument
  spielt (Step-, Drum-, Pad- oder lineare MIDI-Spur), verschwindet auch ihr Kanalzug. Rückgängig holt Spur und Kanal mit
  Plug-in-Zustand, Effekten, Sends und Ausgang an derselben Stelle zurück. Eingefrorene Kanäle, Kanäle mit Zusatzausgängen
  und Kanäle, die noch eine andere Spur spielt, bleiben stehen. Löschen im Mixer hat jetzt ebenfalls Rückgängig; Spuren
  auf dem gelöschten Kanal bleiben stumm statt auf externes MIDI umzuschalten.
- **Neue Projekte beginnen leer**, ohne die vier Step-Spuren von früher.

Dateiformat: Projekte mit mehr als zwei Sends je Kanal verlieren in älteren FoF-Fassungen beim Laden die Sends ab dem
dritten.

## [1.20.472] — 2026-12-20

Aufgeräumt nach Stephans Hinweis („unübersichtlich und doppelt“):
- Die Leiste unter dem Arrangement zeigt ohne Auswahl nur noch den Hinweis und rechts Raster und Zoom. Position,
  Wiedergabestart und Cycle stehen bereits in der Positionsanzeige und im Lineal.
- Die Pattern-Spalte links im Arrangement ist entfernt; sie war doppelt zur Zeile „Patterns“. Rechtsklick auf eine freie
  Stelle der Patterns-Zeile: **Neues Pattern hier** (legt einen Clip mit dem nächsten freien Pattern an und öffnet es),
  **Pattern hier einsetzen ▸** und **Pattern im Editor zeigen ▸**. Doppelklick auf einen Pattern-Clip öffnet das Pattern.
- **Zoomen ohne Stocken** (Codex-Paket 14): Schieber für Step-Breite, Zoom und Spurhöhe strecken beim Ziehen nur das
  vorhandene Bild und bauen erst beim Loslassen neu auf. Rechenzeit je Schritt sinkt von bis zu 125 ms auf unter 16 ms,
  die Abspielpunkte laufen flüssig weiter. Die Zwischenlösung aus 1.20.471 entfällt.

## [1.20.471] — 2026-12-20

Loop-Spur und Looper-Pedal überarbeitet (Codex-Paket 13, nach Stephans iMac-Test):
- **Ein Pedal für alle Loop-Spuren** wie bei einer Loopstation: es bedient die gewählte Loop-Spur (Klick auf den
  Spurkopf wählt sie, Häkchen und Hervorhebung zeigen das Ziel). Die Zuweisung gilt für das Projekt.
- **Pedal lernen im eigenen Fenster** aus dem Kontextmenü der Spur (nicht mehr am Kanalzug): Spur, Lernzustand,
  erkanntes Pedal mit CC, Kanal und Gerät; Abbrechen mit Taste, Escape oder Schließen. Beliebig oft hintereinander
  lernbar, ohne Neustart von FoF oder Keyboard.
- Der Lerntritt selbst schaltet nichts mehr (vorher konnte er Aufnahme oder Wiedergabe auslösen); Zwischenwerte eines
  Sustain-Pedals (Halbpedal) bleiben ohne Wirkung.
- **Anzeige im Spurkopf**, was der nächste Tritt tut: FREI (freie Aufnahme, Tempo aus der Phrase), Tempo · Takte
  (Aufnahme im Projekttempo), PLAY oder ENDE.
- **Spur löschen löscht ihren Kanal mit**, Rückgängig holt beide samt Aufnahme und Effekten zurück.
- **Rechtsklick auf die Aufnahme** (Wellenform): Aufnahme löschen (mit Undo), letzten Durchlauf zurücknehmen oder
  wiederholen, Länge.
- Schieber für Step-Breite, Zoom und Spurhöhe geben ihre Werte gebündelt weiter; die Abspielpunkte laufen beim Ziehen
  ruhiger weiter (die gründliche Lösung folgt).

Dateiformat: neues optionales Projektfeld `looperPedal`; ältere Pedalzuweisungen an Kanälen werden beim Laden übernommen
(bei mehreren verschiedenen gilt die erste in Mixer-Reihenfolge, mit Hinweis) und beim nächsten Speichern ersetzt. Ältere
FoF-Fassungen ignorieren das Feld.

## [1.20.470] — 2026-12-20

- Audio-Diagnose zeichnet jetzt jeden Tritt des Looper-Pedals und jedes An-/Ausschalten der Loop-Aufnahme mit Herkunft
  auf (zur Suche nach der sich selbst umschaltenden Aufnahme).

## [1.20.469] — 2026-12-20

Looper-Pedal nach dem ersten Test am iMac:
- Ein Pedal, das nicht sauber schaltet (Expression-Pedal, Regler, zitternde oder prellende Kontakte), löst keine
  Phantom-Tritte mehr aus: unten erst ab Wert 96, oben erst bis 31, Prellen unter 25 ms wird übergangen. Vorher konnte die
  Aufnahme sich dadurch von selbst an- und ausschalten.
- Eine sehr kurze freie Phrase füllt den Takt jetzt zwei- oder viermal hintereinander, statt ein sehr hohes Tempo zu
  setzen (1,4 s ergeben rund 88 BPM statt 175 BPM).

## [1.20.468] — 2026-12-20

Nachprüfung Codex 173 an den Werkzeugen:
- Vor jeder Übernahme erscheint eine Vorschau, auch ohne Tempo. Solange sie offen ist, startet kein zweites Werkzeug.
- MIDI-Noten, Marker und das Ausrichten folgen der Tempokarte des Projekts (auch mit Tempowechseln im Arrangement und
  unter externer Clock), Zählzeiten bei 6/8 und ähnlichen Taktarten stimmen.
- Wurde die Region inzwischen verschoben oder gekürzt, oder ist eine Ergebnisdatei unlesbar, übernimmt FoF nichts und sagt
  es, statt nur einen Teil zu übernehmen.
- Abbrechen beendet auch Unterprozesse eines Werkzeugs. Fehlermeldungen und Fortschritt gehen nicht mehr verloren.
- Arbeitsdateien werden danach gelöscht.
- FoF startet nur Programme aus dem Werkzeugordner und liest Ergebnisse nur aus dem Ergebnisordner.

## [1.20.467] — 2026-12-20

Werkzeuge, zweiter Schritt:
- MIDI aus Werkzeugen kommt als neue lineare MIDI-Spur an die Lage der Region (ein Undo-Schritt).
- Liefert ein Werkzeug ein Tempo, zeigt FoF vorher eine Vorschau: halbes/doppeltes Tempo, Taktanfang um einen Schlag
  verschieben, Region so legen, dass der erste Taktanfang auf einem Takt liegt. „Übernehmen“ oder „Verwerfen“.
- Neue Beispielwerkzeuge im Repo (`Tools/`): „Schlagzeug zerlegen“ (Kick, Snare, Toms, Hi-Hat, Becken) und
  „Schlagzeug zu MIDI“ (GM-Noten auf Kanal 10), beide ohne KI-Modell und ohne Download, für Apple Silicon und Intel.

## [1.20.466] — 2026-12-20

Werkzeug-Schnittstelle 1 (öffentlich, `Docs/WERKZEUGE.md`): FoF ruft vom Nutzer installierte Werkzeuge auf, etwa
Stem-Trennung oder Tempoerkennung, statt sie einzubauen. Werkzeuge liegen im FoF-Ordner unter `Tools/<name>/` mit einer
`tool.json`. Rechtsklick auf eine Audio-Region ▸ Werkzeuge ▸ <Name>: FoF übergibt den Ausschnitt der Region, zeigt den
Fortschritt (Abbrechen jederzeit) und übernimmt das Ergebnis als einen Undo-Schritt – Stems als neue Spuren an derselben
Lage, erkanntes Tempo als Projekttempo, Marker im Arrangement. FoF lädt selbst nichts herunter.

## [1.20.465] — 2026-12-20

Nachprüfung Looper (Codex 172):
- Freie Aufnahme auf der zweiten von zwei leeren Loop-Spuren mit eigenen Pedalen klappt jetzt (der Eingang bleibt bei
  der getretenen Spur).
- Doppelt tippen zum Stoppen während der Wiedergabe lässt kein Stück Overdub mehr in der Schleife.
- War FoF beim zweiten Tritt beschäftigt, läuft das Overdub nicht mehr weiter.
- Overdub beginnt nie vor dem Tritt, auch nicht an einer Taktgrenze knapp davor.

## [1.20.464] — 2026-12-20

- **Punch und Takes** (Codex-Paket 4): Taste „Punch“ neben der Aufnahmetaste begrenzt die Aufnahme scharfer linearer
  Audio- und MIDI-Spuren auf die Cycle-Marken (samplegenau bzw. pulsgenau). Mit Cycle wird jeder Durchlauf ein Take;
  die Region zeigt den letzten, „Take 3/5“ bzw. Rechtsklick ▸ Take wählen schaltet um, „Andere Takes löschen“ räumt auf
  (je ein Undo-Schritt). Neuer optionaler Regionsschlüssel `takes`; ältere Versionen sehen nur den gewählten Take.
- **Looper-Pedal, Schritt 3:** Overdub beginnt genau beim Tritt und endet beim nächsten Tritt (kurze Ein-/Ausblende),
  statt am Takt bzw. Schleifenende.
- **Absturz behoben** (Codex-Paket 5): Laden/Neu eines Projekts oder Löschen eines Busses konnte abstürzen, wenn ein
  ruhendes Instrument Ausgang und Send auf denselben Bus führte.

## [1.20.463] — 2026-12-19

Nachprüfung Looper (Codex 171):
- Freie Aufnahme nimmt den Eingang der getretenen Spur auf, auch wenn mehrere leere Loop-Spuren mit eigenen Pedalen
  verschiedene Eingänge haben.
- Ein Aussetzer des Audiogeräts während der freien Aufnahme verwirft sie mit Hinweis, statt den Anfang zu verschieben.
- Doppelt tippen oder halten gleich nach dem Schließen verwirft die frisch geschlossene Schleife samt Tempo.
- Phrasen, die ein Tempo über 300 BPM ergäben, werden nicht übernommen (Hinweis).
- Ändert sich die Pedal-Zuweisung während eines Tritts, verfällt dieser Tritt (kein Löschen mehr).

## [1.20.462] — 2026-12-19

Bounce: Ablage ▸ Bounce … (⌘B) exportiert das Arrangement oder den aktiven Cycle in Echtzeit als WAV oder AIFF (16/24
Bit oder 32 Bit Float, Rate des Geräts). Auf Wunsch zusätzlich Stems: je hörbarem Kanal, Bus und Aux eine Datei.
Normalisieren richtet sich nach der Spitze der Summe (gleicher Faktor für alle Stems). Der Ausklang läuft bis Stille,
höchstens 10 s. Die Dateien landen in einem eigenen Bounce-Ordner im FoF-Audio-Ordner, der Finder zeigt ihn danach.
Esc bricht ab und räumt auf. Gebaut von Codex (Paket 3).

## [1.20.461] — 2026-12-19

Looper-Pedal, Schritt 2: freie erste Aufnahme ohne voreingestelltes Tempo. Ist die Loop-Spur mit Looper-Pedal leer und
hat keine andere Loop-Spur Material, nimmt das erste Tippen sofort auf – ohne Takt, ohne Metronom. Das zweite Tippen
schließt die Schleife genau dort und startet die Wiedergabe. Das Projekttempo passt sich an: FoF wählt 1, 2, 4, 8 oder
16 Takte so, dass das Tempo zwischen 70 und 140 BPM liegt. Doppelt tippen oder halten verwirft die freie Aufnahme.
Rückgängig nimmt Schleife und Tempo zurück. Dafür bleibt der Audioeingang offen, solange ein Looper-Pedal auf eine leere
Spur wartet (sonst ginge der Anfang verloren). Gibt es schon Material, gilt weiter Schritt 1 (Aufnahme im Takt).

## [1.20.460] — 2026-12-19

Kanalausgang auf einen Bus: Instrumente, Loops, Audiospuren und Aux-Kanäle lassen sich im Mixer unter dem Fader auf
einen Bus legen statt auf die Summe – so regelt man mehrere Kanäle gemeinsam und nutzt dieselben Effekte (ersetzt
Gruppen/VCA). Umschalten bei gestoppter Wiedergabe. Busse gehen immer auf die Summe. Beim Löschen eines Busses gehen
seine Kanäle zurück auf die Summe; Rückgängig stellt Bus und Verbindungen wieder her. DAWproject-Export schreibt das
Busziel mit. Neuer optionaler Kanalschlüssel `out`; ältere Versionen ignorieren ihn (Kanal spielt dort auf der Summe).
Gebaut von Codex (Paket 2).

## [1.20.459] — 2026-12-19

Nachprüfung Looper-Pedal (Codex 170):
- Das Lernen merkt sich auch Gerät und MIDI-Kanal des Pedals. Das Sustain-Pedal eines zweiten Keyboards löst den
  Looper nicht mehr aus und bleibt beim Klavier.
- Halten zum Löschen im Stillstand startet nicht erst die Wiedergabe: dort wirkt ein Tippen beim Loslassen.
- Halten zählt nach der Zeit des Pedals, auch wenn FoF gerade beschäftigt ist.
- Ohne Loop-Spur im laufenden Pattern tut das Pedal nichts mehr (vorher stoppte Halten und löschte die Schleife).
- Wird das Pedal während des Haltens entfernt, wird nichts gelöscht.

## [1.20.458] — 2026-12-19

Looper-Pedal, Schritt 1: Eine Loop-Spur lässt sich mit einem Pedal bedienen wie ein Loop-Pedal.
- Rechtsklick auf den Kanalzug der Loop-Spur ▸ „Looper-Pedal lernen“, dann das Pedal treten.
- Tippen: Stillstand → Wiedergabe (leere Schleife: Aufnahme); Wiedergabe → Overdub; Aufnahme → Wiedergabe.
- Doppelt tippen: Stopp, das erste Tippen wird zurückgenommen. Halten (1,5 s): Schleife löschen, rückgängig machbar.
- Das Pedal geht nicht ans Instrument. Es steht auch im Fenster Controller-Zuweisungen.
- Aufnahme und Overdub folgen vorerst dem Takt (Beginn am nächsten Takt, Ende am Schleifenende); freie erste Aufnahme
  mit Tempo aus der Schleife und Overdub genau auf den Tritt folgen.
- Neuer optionaler Kanalschlüssel `looperPedal`; ältere Versionen ignorieren ihn.

Plug-ins ohne eigene Oberfläche (etwa die Apple-Effekte) zeigen statt grauer Systemschieber eine eigene FoF-Ansicht:
Drehknöpfe mit Name und Wert, Schalter, Auswahllisten, nach Gruppen geordnet und scrollbar. Mit ⌥ fein einstellen,
Doppelklick stellt den Grundwert her (sofern das Plug-in ihn nennt). Das Effektmenü im Kanalzug ist nach Typ geordnet
wie in Logic (Delay, Hall, Dynamik, EQ, Filter, Verzerrung, Modulation, Tonhöhe, Werkzeuge, Sonstige), darunter nach
Hersteller. Gebaut von Codex im eigenen Zweig (erstes paralleles Arbeitspaket).

## [1.20.457] — 2026-12-19

Abschluss der Prüfrunden zur Controller-Zuweisung (Codex 169): Ändert man bei gehaltenem Pedal den Wert einer
Halten-Zuweisung, gilt der neue Wert sofort und bleibt; das Loslassen setzt danach wie gewohnt zurück.

## [1.20.456] — 2026-12-19

Nachprüfung Codex 168 an der Controller-Zuweisung:
- Zugewiesene Regler und Anschläge bleiben in der Reihenfolge, in der sie gespielt wurden (ein Regler vor dem Anschlag
  wirkt auch vor ihm); das Loslassen von Tasten und Tastern hat weiter sicheren Platz.
- Halten bekommt bei weiter gedrücktem Pedal sofort den neuen Wert, wenn man ihn ändert.
- Nach dem Umstellen eines Reglers geht der erste Wert eines Fußschwellers wieder hinaus.
- Umstellen oder Löschen bei gedrücktem Pedal setzt das Ziel zuverlässig zurück, auch wenn das Einschalten noch
  unterwegs war.
- Lernen nimmt nur Regler, die nach dem Scharfschalten am Eingang ankamen.

## [1.20.455] — 2026-12-19

Nachprüfung Codex 167 an der Controller-Zuweisung:
- Zugewiesene Regler haben eine eigene Warteschlange: viele Taster oder ein Regelfluss können das Loslassen gehaltener
  Tasten nicht mehr verdrängen, und jeder gedrückte Taster findet für sein Loslassen sicher Platz.
- Stellt man eine Taster- oder Halten-Zuweisung um oder löscht sie, während das Pedal unten ist, geht das Ziel auf
  seinen Ruhewert zurück.
- Werte eines Umschalters bei gehaltenem Pedal ändern schaltet nicht mehr zusätzlich um.
- Beim Lernen zählt nur ein Regler, der nach dem Scharfschalten kommt.

## [1.20.454] — 2026-12-19

Nachprüfung Codex 166 an der Controller-Zuweisung:
- Eine neue Zuweisung übernimmt nicht mehr den zuletzt gemeldeten Wert einer gelöschten.
- Ein kopierter Kanal steuert eigenständig (eigene Zuweisungen); auch ältere Kopien funktionieren.
- Ein Schaltpedal (Sostenuto, Soft, Legato usw.), das vor der Zuweisung schon am Instrument hielt, wird beim Loslassen
  dort freigegeben – keine hängenden Noten.
- Bei voller Warteschlange geht das Loslassen eines Tasters nicht mehr verloren.
- Nach Änderung von Regler, Verhalten oder Plug-in beginnt die Zuweisung frisch (kein verschluckter erster Tritt).
- Lernen bricht ab, wenn Kanal oder Plug-in während des Lernens verschwinden oder die Zuweisungen sich ändern.
- Alle Zuweisungen aller Kanäle sind wirksam (vorher höchstens 256).
- Nach einem Instrumententausch zeigt der Kanalzug kein falsches ◆ und die Liste keinen falschen Plug-in-Namen.
- Das Fenster zeigt in jeder Größe alle Spalten.

## [1.20.453] — 2026-12-19

Controller zuweisen: Pedale und Regler des Keyboards steuern live Parameter von Instrumenten und Effekten.
- Fenster ▸ Controller-Zuweisungen … (⌥⌘K) oder Rechtsklick im Kanalzug „Regler zuweisen (Lernen)“: Regler im Plug-in
  bewegen, dann Pedal treten – fertig.
- Verhalten je Zuweisung: Taster (ein Tritt, ein Kick), Umschalter (Slow ↔ Fast), Halten, Stetig (Fußschweller); bei
  Auswahl-Parametern die Werte als Namen.
- Ein Regler darf mehrere Ziele haben (Sustainpedal → Kick des Federhalls und Rotor des Leslie zugleich).
- „Auch ans Instrument“ wählbar; Standard ist „nur steuern“, ein zugewiesenes Sustainpedal hält dann keine Noten.
- Zuweisungen gehören zum Projekt (neuer optionaler Schlüssel `controls` je Kanal; ältere Versionen ignorieren ihn
  und verlieren die Zuweisungen beim Speichern), mit Rückgängig. Fehlt das Plug-in, bleibt die Zuweisung „ohne Ziel“.
- Live gesteuerte Plug-in-Plätze zeigen im Kanalzug ein ◆.
- Die Werte gehen ohne Umweg über den Echtzeitweg ans Plug-in; dessen Oberfläche zeigt Umschalter, Halten und Stetig.

## [1.20.452] — 2026-12-19

Nachprüfung Codex 165: Liegt in einer geladenen Datei eine MIDI-Region schon hinter der Höchstlage, verschob ein
gemeinsamer Zug nach rechts (oder ein rein senkrechter Zug) die Gruppe nach links. Jetzt bewegt sich die Gruppe nur in
Zugrichtung oder gar nicht.

## [1.20.451] — 2026-12-19

Nachprüfung Codex 164 an Raster, gemeinsamem Ziehen und Zwischenablage:
- Ein Ausschneiden, das eine laufende Aufnahme sperrt, ersetzt die Zwischenablage nicht mehr; vorher ging dabei der
  zuvor ausgeschnittene Inhalt verloren.
- „Einsetzen“ im Rechtsklick-Menü setzt auf der angeklickten Spur ein, nicht auf der zuletzt gewählten.
- Nach Rückgängig eines Einsetzens geht das nächste Einsetzen wieder auf die Herkunftsspur.
- Beim gemeinsamen Ziehen zeigt die Vorschau schon die Grenze am Stückanfang (bzw. am MIDI-Ende); die Regionen springen
  beim Loslassen nicht mehr. Ist gar keine Bewegung möglich, bleibt alles stehen.
- Hat der Trenner den Tastaturfokus, wirken ⌘C/⌘X/⌘V nicht mehr auf Regionen.

## [1.20.450] — 2026-12-19

Regionen bearbeiten, zweiter Teil (Plan kleine DAW, Schritt 3):
- **Raster wählbar:** unten rechts neben den Zoomreglern „Raster: Aus / 1/16 / Schlag / Takt“. Gilt beim Verschieben und
  Kürzen von Audio- und MIDI-Regionen; Schlag und Takt folgen der Taktart (in 6/8 ist ein Schlag eine Achtel). ⌥ beim
  Ziehen schaltet das Raster ab.
- **Gemeinsam ziehen:** Sind mehrere Regionen einer Spur gewählt, wandern beim Ziehen einer davon alle mit, als ein
  Rückgängig-Schritt. Die früheste bleibt am Stückanfang stehen, wenn man zu weit nach links zieht.
- **Kopieren, Ausschneiden, Einsetzen (⌘C, ⌘X, ⌘V):** im Arrangement und im Rechtsklick-Menü einer Region. Einsetzen
  setzt die Kopie an die Startmarke, auf die gewählte Spur gleicher Art oder sonst auf die Herkunftsspur; die Abstände
  bleiben, die eingesetzten Regionen sind danach gewählt. Im Pattern-Editor gehören die Kürzel weiter den Steps.

## [1.20.449] — 2026-12-19

Nachprüfung Codex 163: Geteiltes Audio schließt auch ohne Tempowechsel frame-genau an (bei manchen Tempi fehlte ein
Frame an der Schnittstelle). Nach Rückgängig lassen sich Regionen wieder mit den Pfeiltasten verschieben. Scheitert das
Teilen einer MIDI-Region an der Mindestlänge, nennt der Hinweis diesen Grund.

## [1.20.448] — 2026-12-19

Nachprüfung Codex 162 an der Regionsbearbeitung:
- Rechtsklick auf eine Region wirkt auf diese Region (oder auf die Auswahl, wenn sie dazugehört), nie mehr auf eine
  zuvor gewählte Region einer anderen Spur.
- Teilen einer MIDI-Region nahe am Rand wird abgelehnt, wenn ein Teil kürzer als eine Sechzehntel würde; vorher konnte
  sich dabei das Regionsende verschieben.
- Stumme und klingende MIDI-Regionen lassen sich nicht mehr verbinden (das hätte stumme Noten hörbar gemacht oder
  umgekehrt).
- Geteiltes Audio schließt jetzt frame-genau an; unter Tempowechseln konnte ein einzelner Frame fehlen.
- Nach Rückgängig, Löschen einer Spur oder Laden eines Projekts wirken die Befehle nur noch auf vorhandene Regionen.
- Ein während einer Aufnahme gesperrtes Löschen behält die Auswahl und meldet den Grund.

## [1.20.447] — 2026-12-19

Regionen bearbeiten (Plan kleine DAW, Schritt 3, erster Teil), auf linearen Audio- und MIDI-Spuren wie in Logic:
- Mehrfachauswahl: Klick wählt eine Region, ⇧- oder ⌘-Klick nimmt weitere derselben Spur dazu oder heraus.
  ⌫ entfernt die ganze Auswahl in einem Schritt.
- Neues Menü „Region“ (auch im Rechtsklick auf eine Region):
  - **An der Startposition teilen (⌘T):** teilt die gewählten Regionen an der Startmarke. Bei MIDI wandern die Noten ab
    der Schnittstelle in den rechten Teil; bei Audio behält der linke Teil die Ein-, der rechte die Ausblendung.
  - **Verbinden (⌘J):** MIDI-Regionen werden zu einer, mit genau den Noten, die vorher klangen. Audio lässt sich
    verbinden, wenn die Teile lückenlos aus derselben Aufnahme stammen (etwa nach dem Teilen).
  - **Wiederholen (⌘R):** setzt eine Kopie der Auswahl direkt dahinter.
- Jeder Befehl ist ein Rückgängig-Schritt; das Ergebnis ist danach gewählt.
Noch nicht: mehrere gewählte Regionen gemeinsam ziehen, Kopieren/Einsetzen, Raster wählen.

## [1.20.446] — 2026-12-19

Nachprüfung Codex 161: Sehr viele verdeckte Noten in gekürzten MIDI-Regionen konnten eine hörbare Note aus der
Vorschau verdrängen; jetzt zählen wie bei der Wiedergabe nur hörbare Noten. Ein verworfener Klick (über die Clipgrenze
gezogen oder in der Nachbarzeile losgelassen) beendet die Klickfolge, ein danach folgender Einzelklick öffnet nichts.

## [1.20.445] — 2026-12-19

Nachprüfung Codex 160 an den Step-Zeilen im Arrangement:
- Ein Klick wählt nur, wenn Drücken und Loslassen denselben Alias treffen und die Maus nicht weggezogen wurde; Escape
  bricht ab. Ein Doppelklick öffnet das Pattern nur, wenn beide Klicks denselben Alias trafen.
- Ein Anschlag genau am Ende eines Clips erscheint nicht mehr als Strich darin; Striche ragen nicht mehr über den
  rechten Rand hinaus.
- VoiceOver zeigt den Fokusrahmen an der Stelle des jeweiligen Alias.

## [1.20.444] — 2026-12-19

Nachprüfung Codex 159 an den Step-Zeilen im Arrangement:
- Krumme Steplängen (etwa 4/5 Sechzehntel) verrutschen in der Vorschau nicht mehr von Durchlauf zu Durchlauf.
- MIDI-Schleifen zeigen keine Noten mehr hinter einem gekürzten Regions- oder Schleifenende und keine aus stummen
  Regionen.
- Eine geänderte Gruppierung der Taktart (etwa 3+2+3 zu 3+3+2) erscheint sofort, auch über Rückgängig.
- Weniger Arbeit bei großen Arrangements: eine Zeichenfläche je Zeile, eingeklappt ruht die Vorschau.
- VoiceOver nennt bei jedem Alias die Spur und bietet „Pattern öffnen“ an; die Klapptaste ist größer.

## [1.20.443] — 2026-12-19

Step-Spuren im Arrangement (Plan kleine DAW, Schritt 2): Unter der Pattern-Spur steht jetzt jede Step-Spur als eigene
Zeile, wie in Logic. Jeder Pattern-Clip erscheint dort als Alias (gestrichelter Rahmen) in allen Zeilen, deren Spur im
Pattern vorkommt, mit den gesetzten Steps als Striche; MIDI-Schleifen zeigen ihre Noten, CC- und Audio-Loop-Spuren eine
Fläche. Ändert man ein Pattern, ändern sich alle Aliase mit. Klick wählt den Clip, Doppelklick öffnet das Pattern;
verschoben und kopiert wird weiter in der Pattern-Spur. Der Pfeil im Kopf der Pattern-Spur blendet die Zeilen aus.
Die Vorschau liest jede Spur vorwärts ab Clipbeginn (Laufrichtung und Clip-Phase sind nicht berücksichtigt).

## [1.20.442] — 2026-12-19

Nachprüfung Codex 158: keine Produktfehler mehr; die Prüfungen sind genauer. Der Wechsel aus einem leeren Pattern wird
mit exakter Notenzeit und dem Nachziehen der Anzeige geprüft, die Mindesthöhe der Audiospur unabhängig vom Sollwert.

## [1.20.441] — 2026-12-19

Nachprüfung Codex 157:
- Sehr kurze Regionen (etwa Viertel bei kleinstem Zoom) überlappen ihre Nachbarn nicht mehr; die anklickbare Fläche
  folgt genau Anfang und Ende, eine dünne Linie zeigt winzige Regionen.
- Beim Kürzen einer MIDI-Region bleibt der Griff bis zum Loslassen, auch wenn die Region dabei schmal wird.
- Audiospuren werden nicht niedriger als ihre Grundhöhe, damit der Spurkopf keine Tasten abschneidet; MIDI- und
  Pattern-Spuren lassen sich weiter verkleinern.

## [1.20.440] — 2026-12-19

Spurhöhe im Arrangement: ein zweiter Schieberegler unten rechts (Pfeil hoch/runter) macht die Spuren niedriger oder
bis zum Vierfachen höher, wie der senkrechte Zoom in Logic. Kopf und Spur bleiben dabei auf gleicher Höhe.

Nachprüfung Codex 156:
- „Ende Spur 1“ mit einem leeren Pattern: ein angewählter Patternwechsel blieb für immer vorgemerkt. Er greift jetzt am
  nächsten Taktstrich, auch wenn die letzte Spur während der Vormerkung gelöscht wird.
- Die letzte Spur lässt sich jetzt auch über das Rechtsklick-Menü löschen (auch eingeklappt und als Audio-Loop-Zeile).
- „Ganzes Stück einpassen“ springt immer an den Anfang, auch wenn die Breite schon passte.
- Bei kleinstem Zoom überdecken sich kurze MIDI- und Audio-Regionen nicht mehr; der Griff zum Kürzen erscheint erst,
  wenn die Region breit genug ist.
- Ein offenes Farbfenster schreibt nichts mehr auf eine inzwischen gelöschte lineare MIDI-Spur (sonst entstand ein
  unsichtbarer Undo-Schritt).

## [1.20.439] — 2026-12-19

Erster Schritt zur kleinen DAW:
- Lineare Audio- und MIDI-Spuren haben eine wählbare Farbe: Klick auf den Farbstreifen im Spurkopf oder „Farbe …“ im
  Rechtsklick-Menü. Regionen und Pattern-Zeilen zeigen die Farbe. Neue lineare MIDI-Spuren starten in Indigo; die
  Farbe der MIDI-Spur lässt sich rückgängig machen.
- Breite des Arrangements einstellbar: Schieberegler unten rechts, Taste „Ganzes Stück einpassen“, Zwei-Finger-Zoom am
  Trackpad. Der Bereich reicht weiter hinaus (3 Punkt je Takt) und weiter hinein (480).
- Die letzte Step-Spur lässt sich löschen. Übrig bleibt ein reines Audio-/MIDI-Projekt; leere Patterns spielen still,
  werden gespeichert und geladen. Undo bringt die Spuren zurück.

## [1.20.438] — 2026-12-18

Arrangement: Mit einer linearen Audiospur war die linke Kopfspalte abgeschnitten (Beschriftungen wie „Markers“, „Tempo“
und die Tasten der Spur). Der Spurkopf passt jetzt in die Spalte; die Taste zum Laden einer Datei sitzt als Ordnersymbol
neben m/s. Ein zu breiter Kopf kann die Spalte nicht mehr verschieben.

Nachprüfung Codex 155: Eine Diagnose-Probe fragt das Ausgabegerät nur einmal ab und verwendet dieselbe Antwort für die
Geräteangaben und die Überlastzählung. Abschluss von Z2a-5b Punkt 3 (Ende-zu-Ende-Prüfungen abgenommen).

## [1.20.437] — 2026-12-18

Nachprüfung Codex 154: Die Audio-Diagnose rechnet Überlasten nur dem Gerät zu, an dem sie gemeldet wurden, auch wenn
der Gerätewechsel mitten in eine Probe fällt. Die Ende-zu-Ende-Prüfung verlangt, dass jeder Noten-Clip im DAWproject auf
eine tatsächlich deklarierte Notenspur verweist.

## [1.20.436] — 2026-12-18

Nachprüfung Codex 153: Eine verspätete zweite Gerätemeldung der alten Eingangs-Engine hält die neue nicht mehr an (eine
laufende Aufnahme wurde sonst unterbrochen). Die Audio-Diagnose meldet sich nach dem Ausschalten nicht wieder an und
rechnet Überlasten des vorigen Geräts nicht dem neuen zu. Die Ende-zu-Ende-Prüfungen verlangen zusätzlich die
Tempo-/Marker-Spur im MIDI-File und im DAWproject jeden Clip auf seiner eigenen Spur ab dem Anfang.

## [1.20.435] — 2026-12-18

Hänger behoben: Meldete sich ein Audiogerät (etwa nach dem Aufwachen aus dem Ruhezustand), während FoF gerade eine
Audio-Engine abbaute, konnte das Programm dauerhaft stehen bleiben. Gerätemeldungen kommen jetzt auf einer eigenen
Warteschlange an und werden ohne Warten weitergereicht.

Nachprüfung Codex 152 (intern): Die Ende-zu-Ende-Prüfungen lesen beide Exporte Spur für Spur selbst nach: im MIDI-File
jede Note und das Spurende, im DAWproject jeden Clip mit Länge und Noten.

## [1.20.434] — 2026-12-17

Nachprüfung Codex 151 (intern): Die Ende-zu-Ende-Prüfungen belegen zusätzlich die Audiodatei nach dem Laden (Pfad,
lesbar, Lage, Versatz, Rate, Länge), prüfen DAWproject und SMF unabhängig vom Renderer (Notenzahl, späte Einsätze,
Marker, Clipdauer bis zum Projektende, Spurende jeder MIDI-Spur) und dass ein alter Fokuswunsch den geladenen Editor
nicht überstimmt und der Editor sichtbar ist.

## [1.20.433] — 2026-12-17

Nachprüfung Codex 150 (intern): Die Ende-zu-Ende-Prüfungen speichern über den echten Weg „Speichern unter“, zählen
Hinweise genau, vergleichen den vollständigen Inhalt beider Exporte (SMF und DAWproject) vor und nach dem Laden und
prüfen einen noch nicht übernommenen Editorfokus, ein rein lineares Projekt mit Audio und MIDI in beiden Reihenfolgen
sowie jeden einzelnen Takt eines Clips über 65 Tempostrecken.

## [1.20.432] — 2026-12-17

Zeitachse Z2a-5b Teil 3 (intern): Ende-zu-Ende-Prüfung über den Dateiweg. Eine alte Projektdatei mit Zeilenverlust
öffnet mit genau einem Hinweis; Bearbeiten, Rückgängig, Speichern als Kopie und erneutes Öffnen lassen Original,
Kennungen, Gruppierung, Marker und die exportierten Ereignisse unverändert. Ebenso ein Projekt mit linearem Nachlauf und
eines mit über 64 Tempowechseln in einem Clip und einer Lücke von tausend Takten.

## [1.20.431] — 2026-12-17

Nachprüfung Codex 148: Die wachsende Wellenform einer laufenden Aufnahme auf der linearen Audiospur hält mit dem
Abspielpunkt Schritt, auch bei externer Clock. Nach dem Ende der Aufnahme gilt wieder die Tempokarte des Projekts.

## [1.20.430] — 2026-12-17

Nachprüfung Codex 147: Lineare Audioregionen im Arrangement werden immer mit den geschriebenen Tempopunkten und dem
Projekttempo gezeichnet und bearbeitet, auch bei externer Clock. Bisher richtete sich ihre Länge dort nach dem
gemessenen Fremdtempo und passte nicht zur Breite der Zeitachse.

## [1.20.429] — 2026-12-17

Nachprüfung Codex 146: Die Arrangement-Zeitachse ist immer so breit wie das Projekt samt linearer Spuren. Bisher fehlte
bei Fokus auf dem Pattern-Editor der lineare Schluss, und eine scharfe Aufnahme verlängerte die Fläche unnötig.

## [1.20.428] — 2026-12-17

Zeitachse Z2a-5b Teil 2: Die alte Abschnittsansicht des Arrangements (Abschnittsleiste, Zeilen je Spur, Zellen mit
Quellenwahl, Clips je Zeile, Szeneneditor) ist entfernt, ebenso die zugehörigen Bearbeitungsbefehle. Das Arrangement
zeigt immer die neue Zeitachse; Pattern-Kacheln legen dort Clips ab.

## [1.20.427] — 2026-12-17

Nachprüfung Codex 144: Fällt bei mehreren scharfen Loop-Spuren nur eine aus dem, was spielt, wird nur diese entschärft;
die anderen nehmen weiter auf. Entfällt dadurch die letzte Aufnahme, zählt FoF vor dem Start nicht mehr ein.

## [1.20.426] — 2026-12-17

Nachprüfung Codex 143: Eine scharf geschaltete Audio-Loop-Spur nimmt nicht mehr auf, wenn das, was gespielt wird, ihren
Kanal gar nicht mehr spielt — etwa nachdem die KI das Pattern ersetzt hat oder eine lineare Aufnahme das Stück ohne
Patterns laufen lässt. Sie wird vor dem Start (auch bei externer Clock) und nach einem Pattern-Tausch mit Hinweis
entschärft; passt alles, bleibt sie scharf.

## [1.20.425] — 2026-12-17

Das Arrangement ist eingeschaltet (Zeitachse Z2a-5b). Neue Projekte, der Programmstart, geöffnete Dateien, KI-Projekte
und DAWproject-Importe arbeiten mit der neuen Arrangement-Ansicht: Lineal mit Cycle, Marker-, Tempo- und Taktartspur,
lineare Spuren und **eine** Pattern-Spur mit Clips. Ältere Projektdateien werden beim Öffnen umgewandelt; geht dabei
etwas verloren, erscheint einmal ein Hinweis. Gespeichert wird im neuen Format; ältere FoF-Versionen öffnen solche
Dateien nicht. Die bisherige Abschnittsleiste mit Zeilen gibt es für neue Dokumente nicht mehr.

## [1.20.424] — 2026-12-17

Nachprüfung Codex 141 (intern, Arrangement): Die linearen Zeilen der Pattern-Ansicht zeigen beim Start einer
Pattern-Schleife den Startpunkt statt der Stelle des vorigen Songlaufs. Eine neue MIDI-Region, die über das Ende des
möglichen MIDI-Bereichs reichen würde, wird mit Hinweis abgelehnt statt still an eine frühere Stelle gesetzt.

## [1.20.423] — 2026-12-17

Nachprüfung Codex 140 (intern, Arrangement): Eine neue lineare MIDI-Region per Doppelklick oder Menü beginnt am
richtigen Takt und ist vier Takte der Taktarten dort lang, auch ohne Inhalt und bei Taktartwechseln. Die linearen
Zeilen der Pattern-Ansicht folgen beim Abspielen der hörbaren Stelle (auch im Cycle und nach Sprüngen) und wechseln
den Ausschnitt, sobald der Abspielpunkt ihn verlässt. Mit ↑ und ↓ lassen sich vorhandene Clips, Marker, Tempo- und
Taktartpunkte der Reihe nach wählen.

## [1.20.422] — 2026-12-17

Zeitachse Z2a-5a Teil 2 (intern, erscheint erst mit dem Arrangement): Lineare Audioregionen, Import, Metronom und
Piano Roll rechnen im Arrangement mit derselben Tempo- und Taktartkarte wie das Lineal. Die linearen Zeilen in der
Pattern-Ansicht zeigen den ganzen Clip an der Stelle, auch über Tempo- und Taktartwechsel hinweg; in einer Lücke den
Bereich bis zum nächsten Clip. Kanalautomation: Kanäle der Patterns im Arrangement stehen gesammelt unter der
Pattern-Spur, lineare Spuren behalten ihre eigene. Pfeiltasten verschieben den gewählten Clip oder Marker um einen Takt,
mit ⌥ ändern sie die Clip-Länge, ohne Auswahl die Position.

## [1.20.421] — 2026-12-17

Nachprüfung Codex 138 (intern, Kachelspalte auch in der bisherigen Arrangement-Ansicht): Ein Klick auf eine Kachel
schließt seine Mausfolge sauber ab, der nächste Zug wird nicht mehr lautlos verworfen. Eine gezogene Kachel, die zum
Ausgangspunkt zurückkehrt, gilt nicht mehr als Klick. Ein abgebrochener Zug löst keinen Klick aus. Taktnummern
überdrucken sich an sehr kurzen Taktartabschnitten nicht mehr.

## [1.20.420] — 2026-12-17

Nachprüfung Codex 137 an der neuen Arrangement-Ansicht (intern): Escape gilt beim Kachelzug schon ab der Maustaste, auch
vor der ersten merklichen Bewegung. Das Lineal zeichnet nur den sichtbaren Ausschnitt, auch bei sehr langen Stücken
oder weit entferntem Cycle bleibt Öffnen und Zoomen schnell. Am äußersten Ende der Zeitachse zeigt die Kachelablage kein
ungültiges Ziel mehr.

## [1.20.419] — 2026-12-17

Nachprüfung Codex 136 an der neuen Arrangement-Ansicht (intern): Escape während eines Kachel- oder Linealzugs gilt bis
zum Loslassen, auch vor der ersten Bewegung. Takte werden auch bei krummen Zoomstufen exakt an ihrer Grenze getroffen.
Das BPM-Feld zeigt den gespeicherten Wert ohne Rundung, erneutes Bestätigen ändert nichts. Ein sehr weit hinten
liegender Cycle lässt die Ansicht nicht mehr zusammenfallen. Sehr kurze Clips bleiben in ihrem Takt, der Längengriff
erscheint nur mit Platz. Ziehen einer Kachel und eine Cycle-Vorschau zeichnen nur ihre eigene Ebene neu. Die Leiste und
VoiceOver nennen neben der Position den tatsächlichen Wiedergabestart.

## [1.20.418] — 2026-12-17

Nachprüfung Codex 135 an der neuen Arrangement-Ansicht (intern): Klick, Kachelablage und Cycle treffen bei wechselnder
Taktart den Takt unter dem Zeiger, Ziehen rastet an der näheren Taktgrenze ein. Der Längengriff sitzt nur noch am
rechten Rand, der Körper verschiebt bzw. kopiert mit ⌥. Escape oder ein Rückgängig während einer Geste bricht sie ab,
beim Loslassen wird dann nichts geschrieben. Die „+“-Tasten setzen an der sichtbaren Position, auch hinter dem Ende des
Stücks. Taktart mit Gruppierung (z. B. 7/8 als 2+2+3) bleibt beim Ändern erhalten und lässt sich wählen. Nach Rückgängig
verschwindet eine Auswahl, die es nicht mehr gibt; BPM- und Namensfeld zeigen danach den gespeicherten Wert. Späte
Tempopunkte und Cycle-Grenzen bleiben erreichbar. Kurze Clips überdecken keine Nachbartakte mehr, Marker am selben Takt
lassen sich reihum wählen. Das Lineal zeichnet beliebig lange Stücke. Ohne Auswahl zeigt die Leiste Position und
Cycle-Grenzen zum Einstellen, auch für VoiceOver.

## [1.20.417] — 2026-12-17

Zeitachse Z2a-5a Teil 1 (intern, erscheint erst mit dem Arrangement): neue Ansicht des Arrangements. Von oben: Lineal mit
Taktnummern ab 1, Cycle (Ziehen setzt den Bereich, Klick positioniert) und Startpunkt; Marker, Tempo und Taktart als eigene
Spuren mit „+“ am Startpunkt; die linearen Spuren; darunter eine Pattern-Spur mit Clips. Clips: Kachel auf einen Takt
ziehen oder „+“ am Startpunkt, Körper ziehen verschiebt, mit ⌥ kopiert, die rechte Kante ändert die Länge, Entf löscht,
Doppelklick öffnet das Pattern; die Vorschau rastet auf ganze Takte und zeigt Überlappungen rot. Unten eine Leiste für das
Gewählte: Start, Länge, Pattern, Phase (auch „Wie Stück“), Duplizieren, Löschen; Markername und Takt; Tempo in BPM;
Taktart mit Schlägen und Notenwert. Jede Geste ist ein Undo-Schritt und prüft beim Loslassen, ob sich das Arrangement
inzwischen geändert hat.

## [1.20.416] — 2026-12-17

Nachprüfung Codex 133: Beim Einfrieren gilt im selben Puls wieder die Spurfolge wie bei der Wiedergabe — zwei Spuren auf
demselben Instrument und Ton (eine davon Drone) erzeugen eingefroren keinen zusätzlichen Anschlag mehr.

## [1.20.415] — 2026-12-17

Nachprüfung Codex 132 am Export: Steps mit gebrochener Länge (etwa 3/7 Sechzehntel) direkt an einem Tempowechsel landen in
der Datei genau dort, wo FoF sie spielt; ein negativer Nudge wird dort nicht mehr doppelt umgerechnet, verzögerte CC-Werte
liegen richtig. Beim Ausrollen eines Clips geht ein Anschlag, der kurz vor dem Abschnittswechsel fällig ist und erst im
nächsten Abschnitt klingt, nicht mehr verloren.

## [1.20.414] — 2026-12-17

Nachprüfung Codex 131 am Export. Sichtbar für Songs mit Abschnittstempi: Ein negativer Nudge direkt nach einem
Tempowechsel und verzögerte CC-Werte über einen Tempowechsel landen in der exportierten Datei jetzt genau dort, wo FoF sie
spielt. Sehr lange Pausen in einer MIDI-Datei werden normgerecht geteilt. Intern (Arrangement): das Exportende hängt nicht
mehr vom Taktgeber ab, ein Marker genau am Stückende fällt weg, Automationskurven folgen derselben Entscheidung wie der
Rest des Exports.

## [1.20.413] — 2026-12-17

Zeitachse Z2a-4 (intern, wirkt erst mit dem Arrangement): Ein Arrangement wird für Logic und als DAWproject genau einmal
von Anfang bis Ende exportiert — unabhängig davon, ob Song oder Pattern im Fokus ist, ob Cycle oder Endlosschleife an
sind, welcher Taktgeber läuft oder wo die Wiedergabe gerade steht. Stille Takte, Lücken und reines lineares Material
zählen mit. Marker, Taktartwechsel und Tempowechsel werden als eigene Listen geschrieben: ein Marker braucht keinen
Abschnitt, ein Taktartwechsel keinen Marker. Ohne Clips und ohne lineares Material bleibt der bisherige freie
Pattern-Export. Der bisherige Export alter Songs ist unverändert.

## [1.20.412] — 2026-12-17

Nachprüfung Codex 129, DAWproject-Import: ein Taktartwechsel extrem weit hinten führt zur Meldung „zu lang“ statt zum
Absturz; ein Clip, der durch Rundung ganz wegfällt, wird mit seinen Noten gemeldet; im Arrangement nennt die Längengrenze
die Zeitachse statt der Abschnitte.

## [1.20.411] — 2026-12-17

Nachprüfung Codex 128. Sichtbar: Der DAWproject-Import ist robuster — extreme Werte in einer Datei (riesige Längen,
Anschlagstärken, Kanalnummern) führen zu einer Meldung statt zum Absturz; Notenspuren weit hinten in großen Projekten
gehen nicht mehr verloren; Noten, die durch Rundung ganz am Clipende wegfallen, und Kanäle außerhalb 1–16 werden
gemeldet; ein Projekt ohne verbleibende Noten wird abgelehnt. Intern (noch nicht eingeschaltet): Die Umwandlung eines
leeren Songs übernimmt die Taktart des Startpatterns, das KI-Rezept ohne Songfolge behält Taktart und Modus, eine
scharfe Loop-Aufnahme wird beim Fokuswechsel geprüft, was danach spielt; genauere Importmeldungen für die Taktartkarte.

## [1.20.410] — 2026-12-17

Zeitachse Z2a-3c (intern, noch nicht eingeschaltet): Alle Wege, die ein Projekt erzeugen, können das Arrangement liefern.
Beim Öffnen einer alten Datei wird ihr Song ins Arrangement umgewandelt (gleiche gespielte Länge, Verluste werden einmal
gemeldet). Der KI-Assistent legt seine Songfolge als Clips an; ohne Folge bleibt das Arrangement leer. Der
DAWproject-Import legt Taktartwechsel als Taktartkarte an statt als Abschnitte mit eigenen Patterns; Clips und Marker
entstehen dabei nicht. Ein einzelnes Pattern vom Assistenten lässt das Arrangement unberührt. Alles das wird erst mit der
gemeinsamen Umschaltung aktiv; bis dahin verhält sich FoF wie bisher.

## [1.20.409] — 2026-12-17

Nachprüfung Codex 127 (intern): Auch die Ansicht sehr großer Arrangements wird ohne lange Wartezeit aufgebaut.

## [1.20.408] — 2026-12-17

Nachprüfung Codex 126 (intern): Ein gespeichertes Arrangement mit nahtloser Endlosschleife öffnet wieder, auch wenn danach
lineares Material hinter den letzten Clip gelegt wurde — die Wiedergabe steigt dann an der Naht neu ein, das Recht bleibt
gespeichert und wirkt wieder, sobald der Nachlauf weg ist (gilt gleich unter INT und EXT). Sehr große Arrangements
(Tausende Clips) werden ohne lange Wartezeit aufgelöst. Die Umwandlung alter Songs prüft auch die Zeilenbereiche vor
jeder Rechnung. Eine während des Wiederherstellens einer Version begonnene Mitschrift verhindert den Tausch.

## [1.20.407] — 2026-12-17

Nachprüfung Codex 125 am Dateiformat (intern): Öffnen und Wiederherstellen einer Version prüfen den ganzen Stand, bevor
etwas ersetzt oder eine Version verdrängt wird; Arrangements mit zu vielen Tempopunkten (mehr als 64), zu vielen Spuren in
einem Clip-Pattern oder einer nahtlosen Schleife in Stille werden abgelehnt; ein Tempopunkt weit hinten im Stück blockiert
das Programm nicht mehr; ein leerer `song`-Eintrag (`null`) ist ein Dateifehler; die Umwandlung alter Songs prüft die
Datei vor jeder Rechnung und hängt nicht vom gespeicherten Modus ab.

## [1.20.406] — 2026-12-17

Zeitachse Z2a-3b (intern): Dateiformat für das Arrangement. Ein Projekt im Arrangement speichert neben den Patterns den
Schlüssel `arrangement` (Version 1: Clips, Marker, Taktart- und Tempokarte, Cycle, Endlosschleife, Phase) und im
Schlüssel `song` nur noch einen Wächter mit dem Modus (Szenenformat 3, leer). Ältere FoF-Versionen öffnen solche
Dateien nicht, statt das Stück still zu verlieren. Beim Öffnen wird streng geprüft; jede unvollständige oder gemischte
Form wird mit Grund abgelehnt, das offene Projekt bleibt. Alte Dateien öffnen weiter im bisherigen Modus; ihre Umwandlung
ins Arrangement (Marker heißen wie die Patterns) ist gebaut und geprüft, wird aber erst mit der neuen Oberfläche
eingeschaltet. Dazu Nachprüfung Codex 124: die nahtlose Endlosschleife wird ohne EXT-Reserve geprüft, das Arrangement ist
nur noch über den Installationsweg der Engine zu setzen.

## [1.20.405] — 2026-12-17

Nachprüfung Codex 123 am Befehlsweg des Arrangements (intern): ungültige Taktarten werden vor jeder Rechnung abgelehnt;
Marker ändern samt Rückgängig nur die Markerliste und bereiten keine neue Sitzung vor; erneutes Setzen derselben Phase
trennt nichts; die Prüfung einer laufenden Loop-Aufnahme rechnet mit dem neuen Tempo; die nahtlose Endlosschleife entfällt,
sobald am Ende Stille entsteht; eine Startlage hinter dem neuen Ende springt auf Takt 1, ein neues Dokument beginnt immer
bei Takt 1; das Arrangement ist nur noch über den Installationsweg der Engine zu setzen.

## [1.20.404] — 2026-12-17

Zeitachse Z2a-3a (intern, noch nicht bedienbar): Das Arrangement hat einen Eigentümer und einen Befehlsweg. Jede Änderung
(Clip einfügen, kopieren, verschieben, Länge, Pattern, Phase, löschen; Marker; Taktart- und Tempokarte; Cycle;
Endlosschleife) entsteht als geprüfter Kandidat und wird nur übernommen, wenn sie passt — mit genau einem
Rückgängig-Schritt. Verbundene Clips bleiben nur verbunden, solange derselbe Nachbar passend angrenzt. Tempopunkte behalten
bei einer Taktartänderung ihren Takt. Strukturänderungen nur im Stillstand. Im Arrangement sind Performance-Aufnahme,
Ausrollen und „Region als Zyklus“ bis zum Pattern-Teil gesperrt.

## [1.20.403] — 2026-12-17

Nachprüfung Codex 121 (intern): Song im Lauf einschalten behält seinen bestätigten Einstieg; Positionieren nach einem gerade
erreichten Taktartwechsel springt auf einen Taktstrich des neuen Takts; ein rechtzeitiger Sprung auf das Stückende gewinnt
gegen das Ende; hinter einem nicht mehr erreichbaren Cycle plant ein Stück ohne Schleife bis zum Ende; eine scharfe
Loop-Aufnahme ohne Spur im neuen Arrangement wird entwaffnet.

## [1.20.402] — 2026-12-17

Nachprüfung Codex 120 am Positionieren (intern; wirkt auch bei alten Projekten mit Abschnittstempi):
- Der Weg bis zu einem Sprung wird bei jedem Nachplanen aus dem tatsächlich gespielten Lauf neu gerechnet — auch nach
  zweimaligem Positionieren, über Cycle-Umläufe und das Stückende; hinter einer ungeklärten Lücke wartet der Sprung.
- Ein Sprung gilt erst als ausgeführt, wenn genau sein Schritt gespielt wurde.
- Reichen die Plätze für den Sprung nicht, ist das Planende kein Fehler, solange der laufende Abschnitt gilt.
- Lange Stücke ohne Schleife planen bis zum Ende statt nach 64 Wechseln abzubrechen.
- Loop-Aufnahme prüft die tatsächlich gespielten Abschnitte des Arrangements.

## [1.20.401] — 2026-12-17

Nachprüfung Codex 119 an der technischen Grenze (intern, für alte Projekte ohne Wirkung außer beim Positionieren mit
Abschnittstempi):
- Positionieren hinter einen bevorstehenden Taktart-, Tempo- oder Abschnittswechsel überspringt ihn nicht mehr: der Wechsel
  bleibt im Plan, der Sprung fällt auf einen Taktstrich des dann gespielten Abschnitts. Bisher konnte die Wiedergabe dort mit
  Kartenfehler anhalten.
- Im Arrangement gelten Taktartgrenzen auch ohne Tempokarte als Pflichtgrenzen.
- Eine technische Grenze ist für Anzeige, Editor und Aufnahme kein Patternwechsel mehr.
- Loop-Aufnahme prüft die Taktarten des spielenden Arrangements.
- Verbundene Clips nur bei gleicher Taktart an der Naht; Altsongs mit eigener gegen geerbte gleiche Abschnittstaktart bleiben
  beim bisherigen Abspielweg.

## [1.20.400] — 2026-12-17

Zeitachse Z2a-2d Teil 2 (intern): Eine Grenze innerhalb eines Clips (Taktart- oder
Tempowechsel) ist im Abspielkern nur noch eine technische Grenze: Takt, Tempo und Plug-in-Takt wechseln, die Spuren laufen
ohne neuen Einsatz weiter, eine laufende MIDI-Aufnahme wird dort nicht geteilt. Eigenständige Clips steigen weiter neu
ein. Für alte Projekte ohne Wirkung.

## [1.20.399] — 2026-12-17

Zeitachse Z2a-2d Teil 1 (intern): Im Arrangement kommen Lage und Phase jeder Spur aus dem neuen Plan — ein Clip kann
eine eigene Phase haben, und eine Spur behält über einen Taktartwechsel in einem verbundenen Clip ihre Lage. Für alte
Projekte nachweislich unverändert. Weiterlauf ohne neuen Einsatz über solche Wechsel folgt im Abspielkern.

## [1.20.398] — 2026-12-17

Nachprüfung Codex 117 (intern): Der offene Aufnahmelauf zählt seine Takte in der Taktartkarte vorwärts; ein neues
Arrangement-Modell berechnet sein Ende frisch; die Abspielfassung wird je Eingabestand nur einmal gebaut.

## [1.20.397] — 2026-12-17

Nachprüfung Codex 116 am Abspielen des Arrangements (intern, noch nicht bedienbar):

- Alle Teile der Wiedergabe lesen dieselbe Abspielfassung: Abschnitte und Spurbelegung, Raster, Cycle, Automation,
  Einzähler, Einfrieren, Aufnahmeziel, Plug-in-Bedarf.
- Ein eigenständiger Clip desselben Patterns beginnt seine Schleife bei null, bei jedem Umlauf und auch im Cycle.
- Die alte Endlosschleife bleibt eine Schleife über das ganze Stück, getrennt vom Cycle; beide wirken wie bisher,
  auch zusammen. Damit lassen sich auch Projekte mit Teil-Cycle und Endlosschleife ohne Verlust umwandeln.
- Das Ende hinter den Clips richtet sich nach allen Tempo- und Taktartpunkten, auch ohne Clips.
- Eindeutige Kennungen für jede Strecke; ein ausgeschalteter Song bleibt ausgeschaltet.

## [1.20.396] — 2026-12-17

Zeitachse Z2a-2b, intern: Die Wiedergabe kann ein Arrangement aus dem neuen Modell spielen (Clips, stille Lücken,
Nachlauf, Cycle). Zwei hintereinander gelegte Clips desselben Patterns steigen jeder neu ein, wie in Logic; ein
verbundener Clip läuft weiter. Noch nicht bedienbar und nicht gespeichert; für umwandelbare Altprojekte ist die
Abschnittsfolge nachweislich genau die bisherige. Die App spielt weiter wie bisher.

## [1.20.395] — 2026-12-17

Zeitachse Z2a-2a, intern: Abspielplan aus dem neuen Arrangement-Modell (Strecken mit Clip, Pattern, Taktart, Tempo,
Cycle-Art), mit festen Kennungen. Für Projekte, die sich vollständig umwandeln lassen; alle anderen bleiben auf dem
bisherigen Weg. Geprüft gegen die heutige Wiedergabe an 1000 Projekten mit Nachlauf und Cycle. Die App spielt weiter
wie bisher.

## [1.20.394] — 2026-12-16

Nachprüfung Codex 114 am Arrangement-Modell (intern): Ob eine umgewandelte Endlosschleife an der Naht weiterläuft,
entscheidet beim Tempo die laufende Sitzung (Projekttempo, externe Clock); ein Cycle im stillen Nachlauf bleibt erhalten,
der entfallende Endsprung wird gemeldet; Tempopunkte nur an darstellbaren Taktanfängen.

## [1.20.393] — 2026-12-16

Nachbesserung Codex 113 am Arrangement-Modell (intern, noch nicht sichtbar):

- Die alte Endlosschleife läuft an der Naht nur dort weiter, wo die Wiedergabe heute weiterläuft (gleiches Pattern,
  gleiche Taktartangabe, gleiches Tempo); sonst steigt sie dort neu ein.
- Ein Clip läuft über Taktart- und Tempopunkte in seinem Inneren weiter; Tempopunkte sind eigene Grenzen.
- Rein lineare Altprojekte behalten ihre Taktart; der Umfang der Schleife kommt aus der Wiedergabe.
- Ein aktiver Teil-Cycle zusammen mit der alten Schleife wird gemeldet, ebenso verlorene, noch nicht hörbare Zeilen-
  einstellungen.
- Taktartpunkte speichern die Gruppierung und lehnen ungültige Werte ab; strengere Prüfung von Markern, Tempo nur an
  Taktanfängen, Grenzen nach der tatsächlichen Taktart.

## [1.20.392] — 2026-12-16

Zeitachse Z2a-1, intern (noch nicht sichtbar, Dateiformat unverändert):

- Neues Modell des Arrangements: eine Pattern-Spur mit Clips, Marker, Taktart- und Tempopunkte, Cycle.
- Umwandlung alter Projekte nach den Entscheidungen vom 16.12.: je Abschnitt ein Clip und ein Marker, alte Endlosschleife
  wird Cycle über den gespielten Bereich, Abweichungen einzelner Zeilen werden gemeldet.
- Geprüft an 1000 zufälligen Altprojekten: die Umwandlung spielt dieselben Spuren mit demselben Vorlauf und Weiterlauf.

## [1.20.391] — 2026-12-16

Nachprüfung Codex 111 an der Zeitachse:

- Regionen ändern und Audiospuren scharfschalten geschieht im Stillstand so, dass ein gleichzeitiger Start der externen
  Clock entweder den alten oder den neuen Stand ganz übernimmt.
- Wechsel von interner auf externe Clock während der Wiedergabe: das Ende wird für das unbekannte Tempo verlängert.
- Ein Tempowechsel im Lauf verlängert das Ende im Wiedergabetempo, unabhängig von inzwischen gesetzten Abschnittstempi.
- Der Import in ein Projekt ohne Audiospur liest die Rate des Ausgangs immer frisch.
- Sehr lange Stücke: Nachlauf reicht über jede gültige Region hinaus; das Lineal zeichnet höchstens 20 000 Taktstriche.

## [1.20.390] — 2026-12-16

Nachprüfung Codex 110 an der Zeitachse:

- Unter externer Clock ist das künftige Tempo unbekannt: Audio wird für das Ende mit dem höchsten Tempo umgerechnet.
  Es endet so nie vor dem letzten Sample, höchstens mit stillen Takten danach.
- Eine Änderung an Audio-Regionen wird sofort berücksichtigt, auch wenn der Master genau dazwischen startet; ein solcher
  Start übernimmt das neue Ende.
- Ein Tempowechsel im Lauf verlängert das Ende nur aus dem Stand beim Start; was danach bearbeitet oder scharfgeschaltet
  wird, gilt ab dem nächsten Start.
- Zurück von EXT auf INT ohne Start gilt die vorbereitete Länge nicht mehr (Lineal, Positionieren).
- Eine scharfe Loop-Aufnahme lässt sich immer ausschalten, auch wenn ihre Spur gerade nicht spielt.
- Nach dem Entfernen der letzten Audiospur nimmt ein neuer Import die aktuelle Rate des Ausgangs.
- Sehr lange Stücke: Nachlauf und Cycle reichen bis zur größten gültigen Lage; das Lineal zeichnet nur sichtbare Takte,
  die Breite folgt dem Inhalt, nicht einem offenen Aufnahmelauf.

## [1.20.389] — 2026-12-16

Nachprüfung Codex 109 an der Zeitachse:

- Wartet FoF auf eine externe Clock und ändert sich eine Region, die Aufnahmebereitschaft einer Audio- oder MIDI-Spur
  oder der Song, wird der Start neu vorbereitet. Vorher konnte der Master mit veraltetem Ende starten, und das Entfernen
  einer Region hinter dem letzten Abschnitt konnte FoF abstürzen lassen.
- Wird die Wiedergabe schneller (Tempo-Eingabe oder externe Clock), verlängert sich das Ende mit, damit Audio nicht
  vor seinem Ende abbricht.
- Ein Cycle darf hinter dem letzten Abschnitt liegen und wiederholt dort den Nachlauf; vorher wurde er auf die
  Abschnitte gekürzt.
- Sehr kurzes Audio in einem Projekt ohne Abschnitt zählt als Inhalt.
- In einem Stück nur aus linearen Spuren sind Pattern-, Loop- und Performance-Aufnahme gesperrt (sie würden nicht
  spielen); lineare Aufnahme bleibt.
- Lineal, Startpunkt, Cycle-Band und Abspielkopf im Arrangement folgen derselben Zeitachse wie die Wiedergabe, auch im
  Nachlauf und in Projekten ohne Abschnitt. Die Positionsanzeige zeigt im Bereich ohne Pattern „–“.
- Das erste Hineinziehen in ein frisches Projekt nimmt die Rate der Audio-Engine selbst (sie wird dazu angelegt, nicht
  gestartet), nicht mehr die Nennrate des Geräts.

## [1.20.388] — 2026-12-16

Zeitachse, erster Schritt (Z1a): Audio- und MIDI-Spuren spielen im Arrangement, auch ohne Abschnitt.

- Ein Projekt nur aus linearen Spuren (hineingezogene Audiodateien, lineare MIDI-Spuren) spielt im Arrangement ab der
  Startposition und hält am Ende des Inhalts an, am Taktstrich nach der letzten Region. Kein Pattern klingt dabei.
- Reicht eine Region über den letzten Abschnitt hinaus, spielt das Stück bis zu ihrem Ende weiter; hinter den
  Abschnitten schweigen die Patterns. Mit eingeschalteter Schleife geht es danach zurück zum ersten Abschnitt.
- Ist eine lineare Spur zur Aufnahme scharf, läuft die Wiedergabe bis Stop weiter, auch im leeren Arrangement und über
  das bisherige Ende. Ein ganz leeres Arrangement spielt weiter das Pattern in Schleife, mit Hinweis.
- Positionieren, Cycle, Klick, Einzähler, Automation und MIDI-CC-Kurven gelten auch im Bereich ohne Abschnitt.
- Das erste Hineinziehen einer Audiodatei in ein frisches Projekt scheitert nicht mehr, wenn das Audiogerät noch nicht
  läuft: die Datei wird in der Abtastrate des Ausgabegeräts übernommen.
- Die Anzeige „SONG/PATTERN“ zeigt SONG auch für ein Stück nur aus linearen Spuren.
- Technisch: die Wiedergabe liest eine abgeleitete Fassung des Songs mit einem stillen Abschnitt (`playSong`); das
  gespeicherte Projekt ändert sich nicht, alte Versionen laden es wie bisher. Die Länge gilt je Wiedergabe; Bearbeiten
  im Lauf ändert sie ab dem nächsten Start.

## [1.20.387] — 2026-12-16

Nachprüfung Codex 107 an den MIDI-CC-Kurven:

- Geht ein schon geplanter Reglerwert verloren (Panik, Instrument aus und wieder ein, neues Plug-in), sendet die Kurve
  den gültigen Wert beim nächsten Puls genau einmal neu. Vorher konnte der Wert bis zur nächsten Änderung fehlen.
- Je Instrument gehen höchstens vier Reglerwerte pro Puls hinaus, reihum verteilt; weitere folgen im nächsten Puls. Die
  Kurven belegen höchstens die Hälfte der Warteschlange, Noten und Abschlüsse finden immer Platz.
- Kurven wirken nur auf ein geladenes, nicht umgangenes Instrument; der Kopf zeigt „Instrument umgangen“ bzw. „kein
  Instrument“. Über der Grenze von 64 wirksamen Kurven entscheidet die Kanalreihenfolge, nicht der Zufall der
  Bearbeitung; ein Hinweis nennt die Zahl der stummen Kurven.
- „Alle Punkte löschen“ leert eine CC-Kurve ganz, statt einen Wert zu erfinden; auch der letzte Punkt lässt sich löschen.
- Vor dem Export (Logic, DAWproject) nennt der Dialog die Kanäle, deren CC-Kurven noch nicht mitgehen.
- Datei: ein Endpunkt mit Wert und eine unzulässige Nummer werden abgelehnt, auch beim Schreiben.

## [1.20.386] — 2026-12-16

Plan B3, zweiter Schritt: MIDI-CC-Kurven spielen.

- Im „+“ der Automation gibt es für Instrumentkanäle „MIDI-CC …“ mit einer Liste der zulässigen Controller. Die neue
  Kurve ist leer; Punkte setzt man mit Klick (ganze Werte 0–127, Stufen).
- Im Song spielt die Kurve den Wert am Anfang jedes Pulses an das Instrument, nur wenn er sich ändert, vor den Noten
  desselben Pulses. Bei Start mitten im Stück, Sprung, Cycle-Rücksprung oder geänderter Kurve geht der gültige Wert
  einmal neu hinaus. Vor dem ersten Punkt und nach „Automation endet hier“ sendet sie nichts; der Regler am Instrument
  wird dabei nicht zurückgesetzt.
- Sendet eine CC-Spur in irgendeinem Pattern dieselbe Nummer an dasselbe Instrument (auch stumm oder im Song nicht
  benutzt), hat sie Vorrang: die Kurve bleibt stumm, der Kopf zeigt „Pattern-CC-Spur hat Vorrang“, und beim Anlegen
  oder Bearbeiten erscheint ein Hinweis (Entscheid Stephan).
- Ein Kanal mit wirksamer CC-Kurve bleibt wach und lässt sich nicht einfrieren (wie bei Plug-in-Reglern).
- Noch nicht: Export (Logic, DAWproject) übernimmt die CC-Kurven nicht; Aufnahme vom Keyboard folgt.

## [1.20.385] — 2026-12-16

Plan B3, erster Schritt: Reglerbewegungen (MIDI-CC) als Automation, zunächst Modell und Datei, noch ohne Wiedergabe
und Aufnahme:

- Neues Automationsziel „MIDI-CC“ für den Kanal (Controller 1–5, 7–31, 65–95). Werte und Lagen sind ganze Zahlen,
  zwischen den Punkten wird der Wert gehalten. Ein Punkt kann „Automation endet hier“ sein: ab dort sendet die Kurve
  nichts, bis zum nächsten Punkt; vor dem ersten Punkt gilt ebenfalls kein Wert.
- Eine Aufnahme ersetzt später genau die Pulse, die sie überstrichen hat. Danach gilt wieder der alte Wert; wo vorher
  nichts aufgezeichnet war, hört die Automation dort auf (Entscheid Stephan). Gleiche Folgewerte werden zusammengefasst,
  eine Treppe bleibt erhalten.
- Datei: MIDI-CC-Kurven stehen unter dem neuen optionalen Schlüssel `ccAutomation` am Kanal. Ältere Versionen laden
  solche Projekte, nur ohne diese Kurven (und verlieren sie beim erneuten Speichern). Fehlerhafte Einträge (unzulässige
  Nummer, Bruchwerte, doppelte Nummer, mehr als 32 Kurven) lehnen die Datei ab statt still zu kürzen.

## [1.20.384] — 2026-12-16

Nachprüfung Codex 106:

- Bricht eine Automationsbearbeitung ab, weil sich die Kurve inzwischen geändert hat, bleibt die Mausbewegung bis zum
  Loslassen wirkungslos. Vorher konnte die nächste Bewegung auf der neuen Kurve neu ansetzen.
- Versionsliste: Neue Stände erscheinen erst, wenn sie geschrieben sind; ein Löschen verschwindet sofort und kehrt nur
  zurück, wenn es scheitert. Ältere Rückmeldungen holen nichts mehr zurück.
- Öffnen, Neu und Wiederherstellen einer Version während einer MIDI-Aufnahme: Der laufende Take wird zuerst bis jetzt
  geschrieben (wie vor Rückgängig). So steht ein gerade gehaltener Ton im alten Projekt und in seiner Sicherung,
  statt beim Laden verloren zu gehen.

## [1.20.383] — 2026-12-16

Architektur-Prüfung Dezember 2026, zweiter Teil (ohne hörbare Änderung):

- Der Takt-Thread bestimmt die Lage im Stück einmal je Puls; Taktanker, Songpuls-Beleg, Automation und lineare Spuren
  lesen dieselbe Zahl (vorher an vier Stellen getrennt gerechnet). Grundlage für die geplante Aufnahme von
  Reglerbewegungen.
- Der Songplaner vergisst bereits gespielte Schritte. Bei sehr langen Läufen wächst seine Liste nicht mehr mit.

## [1.20.382] — 2026-12-16

Architektur-Prüfung Dezember 2026, erster Teil:

- Töne enden nur noch über das Notenbuch des Takt-Threads. Beim Patternwechsel, Entfernen einer Spur oder Ersetzen eines
  Patterns schickt die Oberfläche keine eigenen Note-Offs mehr hinterher. Die konnten nach einem Ausgangswechsel das
  falsche Instrument oder einen neuen Anschlag derselben Tonhöhe abschneiden. Ein Ton einer entfernten Spur klingt
  jetzt bis zu seinem geplanten Ende.
- Eine Bearbeitung der Automation (Punkt ziehen, Kurvenart, Modus, Löschen) wird nur übernommen, wenn die Kurve seit
  Beginn unverändert ist. Hat sie sich inzwischen geändert (Rückgängig, Schreibdurchgang), wird die alte Vorschau
  verworfen und ein Hinweis erscheint, statt die neuere Kurve zu überschreiben.
- Faderziehen rechnet die Zuordnung der Automationszeilen nicht mehr neu; die Kurven werden beim Zeichnen nicht mehr
  sortiert.
- Versionen (Total Recall): Die Liste gilt erst, wenn Datei und Liste geschrieben sind. Scheitert das Schreiben, geht
  kein älterer Stand aus der Liste verloren. Löschen schreibt zuerst die Liste, dann wird die Datei entfernt.

## [1.20.381] — 2026-12-16

Plan B, Schritt 2 abgeschlossen:

- Lineare Audio- und MIDI-Spuren tragen ihre Automation jetzt ebenfalls direkt darunter (Dreieck im Spurkopf), solange
  ihr Kanal nicht noch von einer anderen Spur gespielt wird. Im Block „Busse & weitere Kanäle“ bleiben Busse, Aux und
  geteilte Kanäle.
- Welche Spuren aufgeklappt sind, wird mit dem Projekt gespeichert. Optionaler Schlüssel `automationOpen`; ältere
  Versionen ignorieren ihn, bei „Neu“ ist alles zu.

## [1.20.380] — 2026-12-15

Nachprüfung Codex:

- Der Loop-Kopf im Arrangement ist kompakt wie der Kopf der Audiospur (Farbe, Name, Aufnahmelampe, m/s, Aufnahme,
  Eingang, Mithören) und passt in die Kopfspalte. Länge, Datei, Gate und Rückgängig bleiben im Pattern-Bereich.
- Er bedient die Loop-Spur, die im Song an dieser Stelle tatsächlich spielt. Spielt die Zeile in verschiedenen
  Abschnitten verschiedene Loop-Spuren, zeigt sie nur den einfachen Kopf (sonst wäre unklar, welche Spur stumm wird).
- Eine Pattern-Kachel wird nur abgelegt, wenn das Ziel beim Loslassen noch dem gezeigten entspricht.
- Scheitert ein Import, nachdem schon ein anderes Projekt geladen ist, erscheint die Meldung nicht mehr dort.

## [1.20.379] — 2026-12-15

Stephan: „Audiospuren brauchen Farbe … und den Audio-Loops entsprechende Header“:

- Jede lineare Audiospur hat eine eigene Farbe. Neue Spuren bekommen die nächste Farbe der Palette; ein Klick auf den
  Farbstreifen im Spurkopf öffnet die 16 Farbfelder. Regionen, Wellenform der laufenden Aufnahme und die Zeile im
  Pattern-Bereich erscheinen in dieser Farbe. Optionaler Schlüssel `color` (ältere Versionen ignorieren ihn).
- Loop-Spuren tragen oben im Arrangement denselben Kopf wie im Pattern-Bereich: Name, m/s, Aufnahme, Rückgängig,
  Löschen, Datei, Länge, Eingang, Mithören und Gate. Die Zeile ist dafür höher; Pattern-Kacheln landen weiter auf der
  richtigen Spur.

## [1.20.378] — 2026-12-15

Nachprüfung Codex zu Plan B:

- Wechselt der Ausgang einer Spur (oder nimmst du ihn zurück), folgt die aufgeklappte Automation sofort dem neuen Kanal
  oder wandert in den Block „Busse & weitere Kanäle“. Ein „+“ legt nie eine Kurve auf dem alten Kanal an.
- Ein neuer Bus oder Kanal erscheint sofort im Block am Ende.
- Scrollst du, während du eine Pattern-Kachel ziehst, wird sie erst nach der nächsten Mausbewegung wieder abgelegt —
  so landet sie nicht auf einer anderen Spur als angezeigt.
- Abschnitte nennen VoiceOver Nummer, Pattern, Länge, Tempo und Taktart, auch wenn sie sehr schmal gezoomt sind.
- Hat ein Kanal schon die höchste Zahl an Kurven, bietet „+“ keine weiteren an.

Außerdem:

- m4a-Dateien (AAC) lassen sich wieder auf Audiospuren importieren, auch durch Hineinziehen. Das Lesen am Dateiende
  galt bisher als Fehler (Stephan: FTFR.m4a).
- Scheitert ein Import, erscheint ein Fenster mit Dateiname und Grund, nicht nur eine Zeile unten im Fenster.

## [1.20.377] — 2026-12-15

Plan B, Schritt 2 (Automation an der Spur wie in Logic):

- Spielt eine Spur im Arrangement eindeutig einen Instrumentkanal, trägt ihr Kopf ein kleines Dreieck. Aufgeklappt
  stehen die Automationszeilen dieses Kanals direkt unter der Spur, mit „+“ für Lautstärke, Panorama, Sends und
  Plug-in-Regler. Modi, Punkte setzen und Rückgängig wie bisher.
- Der Block am Ende heißt jetzt „Busse & weitere Kanäle“: Busse, Aux und Kanäle, die mehrere Spuren teilen, je Pattern
  wechseln oder einer linearen Spur gehören.
- Eine Pattern-Kachel landet auch mit aufgeklappter Automation auf der richtigen Spur; auf einer Kurve wird sie nicht
  abgelegt.

## [1.20.376] — 2026-12-15

Plan B, Schritt 1 (Stephan: die Spurzeilen oben haben ohne Abschnitte keinen Sinn):

- Ohne Abschnitt zeigt das Arrangement keine leeren Spurzeilen mehr, nur die Abschnittsleiste mit „+“, den Hinweis und
  lineare Spuren. Ab dem ersten Abschnitt erscheinen die Spuren wieder.
- Die Song-Leiste über den Spuren im Pattern-Bereich ist entfallen (samt Anpinnen). Der Song wird nur noch oben in der
  Abschnittsleiste bearbeitet; Klick auf einen Abschnitt öffnet denselben Szeneneditor wie bisher.

## [1.20.375] — 2026-12-15

Nachprüfung Codex und Rest aus Plan A:

- Die Pattern-Kacheln stehen fest am linken Rand des Arrangements und scrollen nicht mehr mit den Spurzeilen weg.
- Hat der Trenner zwischen Arrangement und Pattern die Pfeiltasten, wirken Löschen, ⌘A, Kopieren und Escape nicht auf
  markierte Steps. Ein Klick in Arrangement oder Pattern gibt die Tasten zurück.
- Bei laufender Aufnahme werden die Kacheln spätestens alle zehntel Sekunden aktualisiert, statt auf eine Pause zu
  warten.

## [1.20.374] — 2026-12-15

- Die Pattern-Kacheln links im Arrangement werden hell, sobald ihr Pattern Inhalt bekommt (und wieder dunkel, wenn es
  leer wird), auch wenn du nur Steps setzt. Bisher erst nach einem anderen Umbau der Ansicht.

## [1.20.373] — 2026-12-15

Nachprüfung Codex:

- Der Trenner zwischen Arrangement und Pattern lässt sich mit den Pfeiltasten verstellen: einmal anklicken (oder mit
  Tab ansteuern), dann ↑ vergrößert den Pattern-Bereich, ↓ verkleinert ihn. Ein Rahmen zeigt, dass der Trenner die
  Tasten bekommt.
- Nach dem Laden eines anderen Projekts mit gleichen Spuren in anderen Zeilen nimmt die scharfe MIDI-Spur wieder genau
  dann auf, wenn sie im Song spielt.

## [1.20.372] — 2026-12-15

Nachprüfung Codex:

- Ein Fokuswechsel im Stillstand wird sofort übernommen; gelingt das ausnahmsweise nicht, springt die Anzeige zurück und
  FoF bittet um einen zweiten Klick, statt mit dem alten Modus zu starten.
- Eine scharfe MIDI-Spur belastet im Song nicht mehr laufend die Oberfläche.
- Beim Entschärfen einer Loop-Spur durch den Fokuswechsel nennt der Hinweis den richtigen Grund.
- VoiceOver verstellt den Trenner vom tatsächlichen Anteil aus.

## [1.20.371] — 2026-12-15

Nachbesserung nach Codex an Fokus, Kacheln und Mitlauf:

- Wechselt mit dem Fokus, was spielt, wird eine scharfe Loop-Spur entschärft; eine scharfe MIDI-Spur nur dann, wenn sie
  im neuen Modus nicht spielt.
- Mit Fokus im Editor bleibt dort das bearbeitete Pattern stehen, auch an Abschnittswechseln und beim Stopp; eine
  laufende Bearbeitung wird nicht abgebrochen.
- Eine Kachel landet nur im sichtbaren Zeitstrahl; über dem Spurkopf losgelassen geschieht nichts.
- Ein Fokuswechsel, der im Stillstand kurz nicht übernommen werden kann, wird nachgeholt; Play übernimmt ihn vor dem Start.
- Speichern während der Wiedergabe merkt sich den zuletzt gewählten Bereich.
- Rückgängig einer Performance: der Editor zeigt wieder, was Play spielt.
- Start ohne Datei wie „Neu“: Song-Modus.
- Wischen endet für die Steps, wenn der Editor ausgeblendet wird; VoiceOver nennt am Trenner den wirksamen Anteil;
  Anzeige SONG/PATTERN überall gleich.

## [1.20.370] — 2026-12-15

Plan A5: Mitlauf des Editors.

- Läuft der Song und hat das Arrangement den Fokus, zeigt der Editor unten bei jedem Abschnittswechsel das Pattern, das
  gerade spielt — auch wenn man vorher ein anderes angesehen hat (wie „Catch“ in Logic).
- Hat der Editor den Fokus, bleibt das Pattern stehen, das man bearbeitet.
- Ein- und ausschalten mit dem Zielsymbol oben im Arrangement-Kopf (gemerkt je Rechner, Vorgabe an).

## [1.20.369] — 2026-12-15

Plan A4: Pattern-Kacheln im Arrangement.

- Am linken Rand des Arrangements stehen die Patterns A–P als Kacheln. Patterns mit Inhalt sind heller, das unten
  gezeigte ist gelb.
- Klick auf eine Kachel zeigt das Pattern unten im Editor; die Wiedergabe läuft weiter wie bisher.
- Kachel auf eine Spurzeile ziehen setzt dort einen Clip dieses Patterns. Länge: ein Durchlauf der Spur dieser Zeile,
  auf ganze Takte aufgerundet. Er landet nur in freien Takten; ist dort schon etwas, sagt FoF es und ändert nichts. Ein
  Schritt Rückgängig. Eine gestrichelte Vorschau zeigt beim Ziehen, wo der Clip landet.
- Audio-Loop-Spuren füllen wie bisher immer einen ganzen Abschnitt.
- Der Hinweis im leeren Arrangement-Modus erklärt jetzt den Fokus statt des alten ON-Schalters.

## [1.20.368] — 2026-12-15

Plan A3: Play folgt dem Fokus.

- Was Play spielt, bestimmt der Bereich, in den zuletzt geklickt wurde: Klick ins Arrangement → Play spielt den Song;
  Klick ins Pattern → Play spielt das dort gezeigte Pattern in Schleife.
- Der Schalter ON/OFF an der Song-Spur und im Arrangement entfällt; dort steht jetzt „SONG“ oder „PATTERN“. In der
  Transportleiste zeigt eine Anzeige „SONG“ oder „PATTERN A“ …
- Während der Wiedergabe ändert ein Klick nichts am Laufenden; der neue Modus gilt nach dem Stopp.
- Ohne Abschnitt spielt Play im Arrangement das Pattern in Schleife und sagt, wie man einen Abschnitt anlegt.
- Rückgängig und Bearbeiten schalten den Modus nicht mehr um. Gespeichert wird der zuletzt gewählte Modus; beim Öffnen
  hat der passende Bereich den Fokus.
- Export, Ausrollen und „Region als Zyklus“ arbeiten immer mit dem Song, sobald es Abschnitte gibt — unabhängig vom
  Fokus.
- Neue Projekte starten im Song-Modus.

## [1.20.367] — 2026-12-15

Nachbesserung nach Codex an Mixer-Fenster und geteiltem Fenster:

- Absturz behoben: Das abgedockte Mixer-Fenster stürzte ab, sobald es einen Kanalzug zeigte.
- Schließt man das Hauptfenster, schließt auch das Mixer-Fenster.
- Reicht die Höhe nicht für Arrangement und Pattern (etwa mit angedocktem Mixer), zeigt FoF nur den Bereich, in den
  zuletzt geklickt wurde, statt beide zu quetschen.
- ⌘A und Escape für Steps wirken nur nach einem Klick ins Pattern; die Statuszeile zeigt die Step-Kürzel nur dann.
- Wischen über der Song-Spur verschiebt die Steps nicht mehr; eine Wischgeste bleibt samt Nachlauf bei dem Bereich, in
  dem sie begann.
- Ist das Pattern ausgeblendet, geht die Scrollposition der Steps nicht mehr verloren.
- Der KI-Chat lässt im Mixer immer Platz für die Summe und einen Kanalzug.
- Der Trenner zwischen Arrangement und Pattern ist mit VoiceOver einstellbar.

## [1.20.366] — 2026-12-15

Arrangement und Pattern in einem Fenster:

- Oben liegt der Zeitstrahl, unten das Pattern. Der Trenner dazwischen lässt sich ziehen; die Aufteilung wird gemerkt.
- Drei Tasten in der Transportleiste: nur Arrangement, beides, nur Pattern.
- Ein Doppelklick auf einen Clip zeigt sein Pattern unten, ohne den Zeitstrahl zu verlassen.
- Kopieren, Einfügen, Löschen und ⌘I für markierte Steps wirken nur, wenn zuletzt ins Pattern geklickt wurde.
  Horizontales Wischen auf dem Trackpad verschiebt die Steps nur, wenn der Zeiger über dem Pattern steht (bisher auch über
  dem Zeitstrahl und dem Mixer-Fenster).
- Neue Projekte und Projekte, die im Arrangement gespeichert wurden, öffnen geteilt. Neuer optionaler Schlüssel
  `layout`; `view` wird weiter geschrieben, ältere Versionen öffnen passend.

## [1.20.365] — 2026-12-14

- Mixer im eigenen Fenster, etwa um ihn per Sidecar auf dem iPad zu bedienen: Menü Fenster ▸ „Mixer im eigenen
  Fenster“ oder Rechtsklick auf die Mixer-Taste in der Transportleiste. Schließen des Fensters holt den Mixer zurück ins
  Hauptfenster. Größe, Lage und Bildschirm werden gemerkt; fehlt der Bildschirm, öffnet das Fenster auf dem
  Hauptbildschirm. Die Mixer-Taste blendet ihn in beiden Fällen ein und aus.

## [1.20.364] — 2026-12-14

Nachbesserung nach Codex am gezeigten Pattern:

- Ein abgelehnter Aufnahmeklick auf einer Spur eines nur gezeigten Patterns beendet keine laufende Aufnahme mehr und
  taut keinen eingefrorenen Kanal mehr auf.
- Die Aufnahmetaste einer Loop-Spur im nur gezeigten Pattern schaltet den gemeinsamen Kanal nicht mehr scharf.
- Im Song nimmt die Spur auf, die der Abschnitt tatsächlich spielt, auch wenn sie aus einem anderen Pattern kommt.
- Die Länge „1 Takt“ und die Längenangaben im Popover rechnen mit der Taktart des gezeigten Patterns.
- Eine abgelehnte Patternwahl lässt die Ansicht stehen; eine KI-Übernahme mit Wechsel zeigt das neue Pattern.
- Akkordnamen im gezeigten Pattern bleiben aktuell.

## [1.20.363] — 2026-12-14

Erster Schritt zu Arrangement und Pattern in einem Fenster: Das gezeigte Pattern ist vom spielenden getrennt.

- Während der Song läuft, zeigen ein Doppelklick auf einen Clip und die Tasten A–P das gewählte Pattern zum Bearbeiten,
  ohne die Wiedergabe zu ändern. Bisher sprang die Ansicht auf das gerade spielende Pattern zurück.
- Ist ABSCHNITTE an, öffnet der Doppelklick auf einen Clip sein Pattern auch im Stillstand nur zum Bearbeiten.
- Zeigt die Ansicht das spielende Pattern, folgt sie wie bisher jedem Wechsel. Eine Bearbeitung in einem anderen
  Pattern wird durch einen Wechsel der Wiedergabe nicht mehr abgebrochen.
- Spuren einfügen, löschen, verschieben, einklappen, Learn, Kopieren und Einfügen eines Patterns, das Raster und neue
  Abschnitte richten sich nach dem gezeigten Pattern.
- Aufnahme nur in das Pattern, das gerade spielt; sonst Hinweis in der Statusleiste.

## [1.20.362] — 2026-12-14

- Play ohne eingeschaltete ABSCHNITTE zeigt in der Statusleiste „Automation spielt nur mit ABSCHNITTE auf ON“, wenn
  das Projekt Automation hat. Die Automation hängt am Zeitstrahl des Songs; die Pattern-Schleife liest sie nicht.

## [1.20.361] — 2026-12-14

- Automation: Setzt oder zieht man einen Punkt genau auf die Lage eines anderen, entsteht ein Sprung wie in Logic. Der
  vorhandene Punkt bleibt als ankommender Wert knapp davor stehen, der neue gilt ab dieser Stelle. Bisher ersetzte der
  neue Punkt den alten.
- Absturz unter macOS 12 beim Rechtsklick auf einen Kanalzug im Mixer behoben. Untermenüs in Kontextmenüs (Abtastrate am
  Kanalzug, „Teilen bei Takt“ am Clip, Ausgang der linearen MIDI-Spur) öffnen jetzt als eigenes Menü an der Maus.

## [1.20.360] — 2026-12-14

Nachbesserung nach Codex:

- Löscht man eine Spur, deren Clip geteilt war, lässt sich das gespeicherte Projekt wieder öffnen. Bisher lehnte FoF es
  beim nächsten Öffnen ab.
- „Clip ausrollen“ behält eine durch Spurversatz oder Nudge verspätete letzte Note, die erst nach dem Abschnitt klingt;
  bisher fehlte sie, bei einer einzigen Note blieb eine leere Region.
- Projekte mit geteilten Clips und Abschnitten über 64 Takte oder mehr als 64 Abschnitten werden beim Öffnen abgelehnt,
  statt Clips still zu kürzen.
- Eine neue Spur wird abgelehnt, wenn ein Abschnitt mit mehreren Patterns in einer Zeile sonst mehr Spuren spielen müsste,
  als FoF gleichzeitig abspielen kann. Bisher blieb sie dort stumm, und das Projekt ließ sich nicht wieder öffnen.

## [1.20.359] — 2026-12-13

Clips im Arrangement wie in einer DAW:

- Mehrere Patterns in einer Zeile und einem Abschnitt: Clips verschiedener Patterns dürfen nebeneinander liegen.
- Eine Kopie (⌥ ziehen) oder ein verschobener Clip direkt neben einem Clip desselben Patterns bleibt ein eigener Clip
  und beginnt von vorn, statt abgelehnt zu werden.
- Rechtsklick auf einen Clip: „Teilen bei Takt“ macht zwei Clips; der rechte beginnt am Schnitt mit dem Anfang seines
  Patterns. „Mit nächstem verbinden“ macht aus zwei aneinanderliegenden Clips desselben Patterns einen, der ohne Neustart
  durchläuft.
- Projekte mit solchen Clips lassen sich speichern und öffnen. Ältere Versionen von FIRSTofFIFTH öffnen sie nicht.
- Der Zelleditor eines Abschnitts sperrt Pattern- und Phasenwahl, wenn die Zeile dort mehrere Clips hat.
- Eine Performance-Aufnahme lässt die übrigen Clips einer Zeile unberührt.
- Audio-Loops lassen sich nicht teilen.

## [1.20.358] — 2026-12-13

Nachbesserung nach Codex:

- „Clip ausrollen“ lehnt einen Abschnitt ab, aus dem der Clip in den nächsten weiterläuft. Bisher begann der Clip dort
  neu, und seine Noten verschoben sich. Das betraf auch bestehende Projekte.
- „Clip ausrollen“ behält eine durch negativen Spurversatz vorgezogene erste Note; bisher konnte sie fehlen. Eine
  verspätete Note des vorigen Abschnitts gerät nicht mehr in die Kopie.
- Export: Schlagen zwei Spuren auf demselben Ausgang gleichzeitig denselben Ton an, entscheidet die Spurfolge wie beim
  Abspielen. Bisher konnte ein Anschlag fehlen.
- MIDI-Aufnahme: Der Take endet auch an einem Schnitt mit „Fortsetzen“ oder „Durchlaufend“.

## [1.20.357] — 2026-12-13

Vorbereitung für mehrere Patterns und Schnitte in einer Zeile des Arrangements (noch nicht bedienbar):

- Export für Logic und DAWproject spielt Schnitte genau wie die Wiedergabe: ein geschnittener Clip beginnt neu, auch wenn
  die Lage lückenlos passt.
- MIDI-Aufnahme: Startet die aufnehmende Spur an einem Schnitt ohne Lücke neu, endet der Take dort; eine gehaltene Taste
  endet an der Kante, danach beginnt ein neuer Take ab dem neuen Clip.
- Eingefrorene Kanäle tauen in einem Abschnitt auf, in dem nur ein Teil ihrer Spuren neu startet.
- „Clip ausrollen“ lehnt eine Zeile mit mehreren Patterns im Abschnitt ab, statt das zweite mitzulöschen.

## [1.20.356] — 2026-12-13

Nachbesserung der Wiedergabe nach Codex:

- Läuft ein Song über seine Naht zusammenhängend weiter (letzte und erste Szene gleich), laufen beim nächsten Wechsel
  Spuren, die in beiden Abschnitten spielen, ohne Sprung weiter. Bisher konnten sie dort auf eine falsche Lage springen;
  das betraf auch bestehende Projekte.
- Ein Audio-Loop schweigt in einem Abschnitt, in dem sein Clip neu beginnen soll, wie bei einem Teilbereich — der Loop
  kann diesen Neustart noch nicht spielen.

## [1.20.355] — 2026-12-13

Lineare Basis, Schritt R1b: Die Wiedergabe kann mehrere Patterns in einer Zeile und Clips mit eigenem Neustart spielen.
Bedienen lässt sich das noch nicht (kommt mit R1d); bestehende Projekte klingen unverändert.

- Eine Zeile kann in einem Abschnitt nacheinander verschiedene Patterns spielen, etwa A–B–A. Jede Quelle läuft als eigene
  Spur mit eigener Lage.
- Zwei lückenlos aneinanderliegende Stücke derselben Spur sind ein Clip und laufen ohne Neustart durch. Ein Stück mit
  Schnitt beginnt einen eigenen Clip und startet die Spur neu, auch am Anfang eines Abschnitts und an der Naht einer
  geloopten Szene. Ein Stück mit eigener Einsatzart im selben Abschnitt beginnt ebenfalls einen eigenen Clip.
- Die Sperre für eingefrorene Kanäle prüft alle Quellen einer Zeile.

## [1.20.354] — 2026-12-13

Nachbesserung des neuen Dateiformats nach Codex:

- Regionsangaben an einer Stelle, an der das Format sie nicht vorsieht, oder falsch verpackte Zeilen gelten als Fehler
  der Datei; eine Zeile fällt dadurch nie auf das Pattern des Abschnitts zurück.
- Total Recall prüft einen gewählten Stand, bevor es die Rückwegsicherung anlegt — ein nicht lesbarer Stand verdrängt so
  keinen anderen mehr aus der Liste.

## [1.20.353] — 2026-12-13

Lineare Basis, Schritt R1a: Grundlage für mehrere Regionen je Zeile und Abschnitt, noch ohne hörbare Änderung.

- Eine Zeile speichert im Abschnitt intern eine Liste von Regionen (Quelle, Takte, Einsatzart, Schnitt). Bestehende
  Projekte klingen unverändert und werden weiter im bisherigen Format gespeichert — ältere FoF-Versionen öffnen sie wie
  bisher.
- Formatentscheidung: Sobald ein Projekt Regionen enthält, die das alte Format nicht ausdrücken kann (kommt mit R1b),
  speichert FoF die Abschnitte in einer neuen Form. Ältere Versionen lehnen eine solche Datei als Ganzes ab, statt
  Spuren still auf das Pattern des Abschnitts zurückzusetzen. Fehlerhafte oder neuere Regionsangaben gelten als Fehler
  der Datei, nicht als „keine Abweichung“.
- Eine stille Zeile behält ihre Einsatzart für eine spätere Quelle.

## [1.20.352] — 2026-12-13

Nachbesserung der Clip-Bedienung nach Codex:

- Ein Start über externe Clock genau während einer Clip-Bearbeitung kann die Änderung nicht mehr halb übernehmen.
- Zeilen, die irgendwo im Song einen eingefrorenen Kanal spielen, erst auftauen (vorher konnte eine Bearbeitung den
  Kanal still auftauen).
- Nach dem Vertauschen von Abschnitten trifft eine alte Auswahl keinen anderen Clip mehr.
- Eine Solo-Spur über einen Teil eines Abschnitts lehnt FoF ab: Solo gilt im ganzen Abschnitt und würde die übrigen
  Spuren auch in den Lücken stumm schalten.
- Die Vorschau beim Ziehen verschwindet, wenn sich das Stück währenddessen ändert (etwa durch Rückgängig).
- Hilfetext über stillen Stellen erklärt Klick und Doppelklick richtig.

## [1.20.351] — 2026-12-13

Lineare Basis, Schritt L5b: Pattern-Clips im Arrangement mit der Maus bearbeiten.

- Klick wählt einen Clip (heller Rahmen). Ziehen verschiebt ihn auf derselben Zeile, auch über Abschnittsgrenzen,
  auf Takte eingerastet, mit Vorschaurahmen. Mit ⌥ wird kopiert.
- Ziehen am linken oder rechten Rand ändert die Länge (bei sehr kleinem Zoom nur Verschieben).
- ⌫ löscht den gewählten Clip; die Stelle bleibt still.
- Doppelklick auf eine stille Stelle setzt dort einen Takt aus dem Pattern des Abschnitts; Doppelklick auf einen Clip
  öffnet wie bisher das Pattern. Rechtsklick auf einen Clip: Quelle je Abschnitt wählen oder löschen.
- Jede Geste ist ein Undo-Schritt. FoF übernimmt nur, wenn genau der gezogene Clip entsteht und alle anderen bleiben:
  kein Überschreiben einer Stelle, an der die Spur schon spielt, kein Verschmelzen mit dem Nachbarn, kein Ziel über
  einen Taktartwechsel. Sonst steht der Grund in der Statusleiste.
- Bearbeiten nur im Stillstand.
- Im Arrangement löscht ⌫ keine markierten Steps der Pattern-Ansicht mehr.

## [1.20.350] — 2026-12-13

Nachbesserung der Regionsbefehle nach Codex:

- Trennt eine Änderung während der Wiedergabe zwei bisher gemeinsam laufende Abschnitte (auch über den Zelleneditor oder
  Rückgängig), hält ein Song mit Abschnittstempi zuerst an, statt mit einem Fehler zu enden.
- Eine eigene Einsatzart, die erst durch Verschieben, Verlängern oder Ergänzen an eine nahtlose Fortsetzung gerät,
  lehnt FoF ab — vorn wie hinten.
- „Wie Abschnitt“ wiederherstellen prüft einen zurückkehrenden Audio-Loop auf seine Taktart.
- Verschieben oder Ändern auf genau dieselbe Stelle ändert nichts.

## [1.20.349] — 2026-12-13

Lineare Basis, Schritt L5a: Befehle zum Bearbeiten von Regionen, noch ohne Bedienung.

- Grundlage für das Arrangieren mit der Maus: Region setzen, auf derselben Zeile verschieben (auch in einen anderen
  Abschnitt), kürzen und verlängern, löschen und „wie Abschnitt“ wiederherstellen — je ein Undo-Schritt.
- FoF lässt nur zu, was eindeutig so klingt, wie es aussieht: je Zeile und Abschnitt eine Quelle und eine Einsatzart;
  eine gelöschte Region hinterlässt Stille (die Zeile spielt nicht plötzlich wieder das Pattern des Abschnitts); eine
  Region, die nahtlos eine vorige fortsetzt, bekommt keine eigene Einsatzart; Audio-Loops nur über ganze Abschnitte in
  ihrer Taktart; eingefrorene Kanäle erst auftauen; zu viele Spuren in einem Abschnitt werden abgelehnt.
- Songs mit Bereichen ändern sich weiterhin nur im Stillstand.
- Reihenfolge der Etappen geändert: das Speichern als Zeitstrahl kommt erst, wenn die Wiedergabe direkt aus Regionen
  spielt; vorher die Bedienung (L5b).

## [1.20.348] — 2026-12-13

Nachbesserung von Export und Aufnahme mit Bereichen nach Codex:

- „Clip ausrollen“ in einem Song mit Bereichen kann nicht mehr Quelle und Kopie gleichzeitig spielen lassen, wenn genau
  dabei eine externe Clock startet: die ganze Änderung geschieht unter ruhendem Transport oder gar nicht.
- MIDI-Aufnahme: ein Anschlag kurz vor dem ersten hörbaren Puls einer Spur mit Versatz nach vorn geht nicht mehr
  verloren, wenn die Spur im Abschnitt davor fehlt.
- MIDI-Aufnahme am natürlichen Songende: ein Anschlag nach dem Ende landet nicht mehr in der Aufnahme, auch wenn die
  Spur einen Versatz nach hinten hat.

## [1.20.347] — 2026-12-13

Lineare Basis, Schritt L3b Teil 3: Aufnahme auf Spuren mit Bereichen.

- MIDI-Aufnahme geht jetzt auch auf eine Pattern-MIDI-Spur, die im Song nur in Bereichen eines Abschnitts spielt;
  aufgenommen wird, was in den Bereichen gespielt wird.
- Eine Aufnahme meldet nicht mehr fälschlich „unvollständig“, wenn die aufnehmende Spur einen Zeitversatz hat und in
  einem Abschnitt fehlt, außerhalb ihres Bereichs schweigt oder die Wiedergabe endet (betraf auch Songs ohne Bereiche).
- Bekannte Grenze: eine über einen Abschnittswechsel gehaltene Taste endet in der Aufnahme am Wechsel.

## [1.20.346] — 2026-12-13

Lineare Basis, Schritt L3b Teil 2: Export und Ausrollen mit Bereichen.

- Export für Logic und als DAWproject schreibt Songs mit Bereichen: Noten nur in den Bereichen, an derselben Lage wie
  die Wiedergabe; ein Bereich, der lückenlos über eine Abschnittsgrenze weiterläuft, setzt sich auch im Export fort.
- „Clip ausrollen“ geht auch für eine Zeile mit Bereichen (im Stillstand): die Region enthält genau die Noten der
  Bereiche, die Zeile schweigt danach in diesem Abschnitt. Während der Wiedergabe lehnt FoF vorher ab, statt nur die
  Region zu schreiben.
- Ein Export setzt eine Spur nur noch fort, wenn sie wirklich lückenlos weiterspielt.

## [1.20.345] — 2026-12-13

Nachbesserung der Bereiche je Zeile nach Codex:

- Ein Song mit Bereichen hält auch dann an der richtigen Stelle an, wenn ein Positionieren und ein Cycle-Sprung
  zusammentreffen und der geänderte Plan zu spät kommt.
- Das Umschalten der Würfelart einer laufenden Spur lässt sie über eine Abschnittsgrenze weiterlaufen, statt sie neu zu
  starten.
- Eine im Projekt gespeicherte leere Bereichsliste heißt „Zeile schweigt“, nicht „ganzer Abschnitt“.

## [1.20.344] — 2026-12-13

Lineare Basis, Schritt L3b Teil 1: mehrere Bereiche je Zeile, Weiterlauf über Grenzen.

- Eine Zeile kann in einem Abschnitt mehrere Bereiche haben (etwa Takt 1 und Takt 3); nach jeder Lücke beginnt die
  Spur je nach Phase neu.
- Spielt eine Spur bis zum Abschnittsende und im nächsten Abschnitt ab dem Anfang weiter (ganz oder mit einem Bereich),
  ist das ein Clip: kein Neustart auf der Grenze. An der Songnaht gilt dasselbe wie für ganze Spuren.
- „Durchlaufend“ steht in jeder Runde einer geloopten Szene an der Lage im Stück, wie beim Positionieren und im
  Arrangement.
- Abschnitte mit Bereichen werden nicht mehr zu einem Lauf zusammengefasst; jeder Durchgang ist ein eigener Abschnitt,
  die übrigen Spuren laufen darüber unverändert weiter.
- Ein Song mit Bereichen hält an, wenn ein geplanter Wechsel oder Cycle-Sprung nicht rechtzeitig vorliegt (statt
  Material außerhalb des Cycle zu spielen).
- Der Hinweis über einer Zelle zeigt auch Bereiche, die nicht am Abschnittsanfang beginnen, mit ihrer Anzahl.
- Projektformat: die Zeilenzelle trägt ihre Bereiche im optionalen Schlüssel `spans` (Liste von `from`/`to`, Takte); die
  Schlüssel `from`/`to` aus 1.20.342 entfallen (ohne Bedienung konnte sie keine Datei enthalten).
- Weiterhin: Songs mit Bereichen ändern sich nur im Stillstand; Export, Ausrollen und MIDI-Aufnahme auf eine solche Spur
  folgen in den nächsten Teilen.

## [1.20.343] — 2026-12-13

Nachbesserung der Regionen über einen Teil eines Abschnitts nach Codex:

- Verschieden lange Abschnitte mit solchen Regionen starten die übrigen Spuren weder am Abschnittswechsel noch an der
  Songnaht neu.
- Quelle oder Phase einer Zeile im Arrangement ändern lässt ihren Bereich stehen.
- Das Lauflicht langer MIDI-Schleifen springt am Ende nicht mehr ein Viertel zurück.
- Eine schon scharfe MIDI-Spur verliert die Bereitschaft (mit Hinweis), wenn ein Song mit Region auf ihr geladen oder
  gestartet wird; Exportfunktionen liefern für einen solchen Song nie einen falschen ganzen Abschnitt.

## [1.20.342] — 2026-12-13

Lineare Basis, Schritt L3a: Eine Region darf einen Teil eines Abschnitts belegen.

- Eine Zeile kann in einem Abschnitt nur in einigen Takten spielen (etwa nur Takt 2 eines 4-Takt-Abschnitts); davor und
  danach schweigt sie. Die Spur steigt am Anfang ihres Bereichs ein, je nach Phase mit Step 1 („Ab Clip“,
  „Fortsetzen“) oder an der Lage im Stück („Durchlaufend“), auch beim Start oder Sprung mitten hinein. Die übrigen
  Spuren laufen unverändert weiter; gleich lange Abschnitte und eine geloopte Szene wiederholen den Bereich ohne
  Neustart. Das Lauflicht geht beim Verlassen des Bereichs aus. Im Arrangement steht die Region nur über ihrem Bereich.
- Noch ohne Bedienung (kommt mit dem Hineinziehen); das Projektformat kennt dafür die optionalen Schlüssel `from`/`to`
  an einer Zeilenzelle (Takte im Abschnitt). Ältere Versionen lassen sie weg und spielen die Zeile im ganzen Abschnitt.
- Vorerst: Songs mit solchen Regionen ändern sich nur im Stillstand; Export (Logic, DAWproject), „Clip ausrollen“ und
  MIDI-Aufnahme auf eine solche Spur lehnt FoF mit Hinweis ab; Audio-Loop-Spuren schweigen in einem solchen Bereich; ein
  eingefrorener Kanal mit einer solchen Spur taut auf.

## [1.20.341] — 2026-12-13

Abschluss der Prüfrunden zur Abschnittstaktart:

- Läuft oder wartet eine Loop-Aufnahme, lehnt FoF Songänderungen ab, die ihre Taktlänge ändern würden (etwa einen
  Abschnitt auf ein 3/4-Pattern stellen), mit Hinweis.
- Eine scharfe Loop-Aufnahme schaltet sich ab, wenn die Taktart des Patterns geändert wird (Hinweis).
- Im Abschnitts-Editor ist das Tempo während der Wiedergabe gesperrt, wenn der Song eine eigene Abschnittstaktart hat,
  statt einen abgelehnten Wert anzuzeigen.

## [1.20.340] — 2026-12-13

Dritte Nachbesserung der eigenen Taktart je Abschnitt nach Codex:

- **Zeit nur im Stillstand:** In einem Song mit eigener Abschnittstaktart lassen sich Song an/aus, Abschnitte
  hinzufügen, löschen, verschieben, Längen, Loop, Cycle und Tempo nur im Stillstand ändern, wie die Taktart selbst.
  Während der Wiedergabe bleibt alles, wie es ist, und die Statusleiste sagt es. Statt mitten im Bedienschritt
  anzuhalten (Version 1.20.339), was mit Performance-Aufnahme, externer Clock und Rückgängig kollidieren konnte.
  Rückgängig und Wiederholen solcher Schritte halten zuerst an.
- **Loop-Aufnahme im Song** nur, wenn alle Abschnitte in der Taktart des Patterns zählen; sonst schaltet FoF die
  Loop-Spur ab bzw. nimmt nicht auf, mit Hinweis. Das betrifft auch Songs aus Patterns verschiedener Taktart.
- **Audio-Loop-Spuren** schweigen in jedem Abschnitt, der in einer anderen Taktart zählt als ihr Pattern, auch
  wenn die Taktart vom Abschnitts-Pattern kommt. Bisher liefen sie dort mit falscher Länge.

## [1.20.339] — 2026-12-13

Zweite Nachbesserung der eigenen Taktart je Abschnitt nach Codex:

- **Eine Regel für den Umbau während der Wiedergabe:** Hat ein Abschnitt des Songs eine eigene Taktart, hält FoF bei
  jeder Änderung der Zeit zuerst an: Song ein- oder ausschalten, Abschnitte löschen, verschieben oder in der Länge
  ändern, Loop, Cycle, Tempo. Änderungen nur an Zeilen und Quellen laufen weiter. Das gilt schon heute für Songs mit
  Abschnittstempi.
- **Loop-Aufnahme:** Wird ein Song mit eigener Abschnittstaktart eingeschaltet, schaltet FoF scharfe Loop-Spuren ab
  (Hinweis in der Statusleiste). Eine eigene Taktart zählt auch, wenn sie gleich der des Patterns ist.
- **Export:** Eine Spur, die an einer Abschnittsgrenze ihre Gruppierung wechselt, beginnt dort neu, wie bei der
  Wiedergabe.

## [1.20.338] — 2026-12-13

Nachbesserung der eigenen Taktart je Abschnitt nach der Prüfung durch Codex:

- **Rückgängig und Wiederholen** einer Taktartwahl halten die Wiedergabe zuerst an, wie bei der Taktart der Patterns.
- **Song umbauen während der Wiedergabe:** Bekäme der gerade laufende Abschnitt dadurch eine andere Taktart (etwa
  weil ein Abschnitt davor gelöscht wird), hält FoF an. Sonst würde der laufende Takt mit falscher Länge enden.
- **Raster:** Wechselt eine Spur an einer Abschnittsgrenze ihr Raster (Abschnittsraster gegen das ihres Patterns),
  beginnt sie dort neu, statt mit verschobener Zeit weiterzulaufen. Im Export ebenso.
- **Audio-Loop-Spuren** schweigen in Abschnitten mit anderer Taktart als ihr Pattern; in einem Song mit solchen
  Abschnitten nimmt FoF keine Loops auf (Hinweis in der Statusleiste). Ihre Länge ist in Takten des Patterns gerechnet.

## [1.20.337] — 2026-12-13

**Eigene Taktart je Abschnitt** (Lineare Basis, Schritt 2b, erster Teil). Im Abschnitts-Editor (Klick auf einen
Abschnitt im Song oder im Arrangement) gibt es unter dem Tempo die Zeile **Taktart**: „Wie Pattern“ (wie bisher) oder
eine eigene Taktart. Der Abschnitt zählt dann in dieser Taktart: Takte, Positionsanzeige, Metronom, Einzähler,
Plug-ins und Export folgen ihr. Die Spuren behalten ihr eigenes Raster und laufen als Polyrhythmus dagegen, etwa ein
4/4-Groove unter einem 7/8-Abschnitt. Die Taktart steht als kleine Angabe im Abschnitt. Ändern geht nur im Stillstand,
wie bei der Taktart der Patterns. Eingefrorene Kanäle tauen in einem solchen Abschnitt auf.

Dazu Nachbesserungen aus der Prüfung durch Codex: Wird der Song während der Wiedergabe umgebaut, endet der laufende
Abschnitt wie bisher im Raster des klingenden Patterns; Plug-ins, Piano Roll der linearen MIDI-Spuren und MIDI-Aufnahme
kennen die Taktart des Abschnitts; strengere Vergleichstests.

Dateiformat: optionaler Schlüssel `meter` je Szene („7/8“). Ältere Versionen ignorieren ihn und spielen den Abschnitt
in der Taktart des Patterns.

## [1.20.336] — 2026-12-13

Lineare Basis, Schritt 2a: Die Zeit des Stücks (Taktart je Abschnitt, Länge, Abschnittsgrenzen, Laufplanung, Einzähler)
kommt jetzt an einer Stelle aus dem Zeitstrahl statt aus den Patterns. Für dich klingt alles gleich; geprüft mit 400
zufälligen Songs, mit und ohne Cycle, ab jeder Szene. Grundlage dafür, dass Taktart und Tempo bald unabhängig von den
Patterns werden.

## [1.20.335] — 2026-12-12

Lineare Basis, Schritt 1 (Konzept `Docs/KONZEPT_LINEARE_BASIS_2026-12-12.md`): Der Song ist künftig ein Zeitstrahl, auf
den man Patterns zieht, wie in Logic. In diesem Schritt ändert sich für dich nichts Sichtbares. FoF kann den heutigen
Song jetzt zusätzlich als Zeitstrahl ausdrücken (Taktart- und Tempospur, Abschnittsmarker, Regionen je Spur) und prüft,
dass daraus Note für Note dasselbe Stück entsteht: 1000 zufällig gebaute Songs mit allen Sonderfällen und deine
Projekte im FoF-Ordner.

## [1.20.334] — 2026-12-12

Nachbesserung Metronom und Einzähler nach der Prüfung durch Codex.

- Das Metronom klickt jetzt auch dann sicher, wenn eine Zählzeit genau auf die Grenze zweier Audio-Blöcke fällt. Bisher konnte sie dort ausfallen.
- Bei Tempowechseln, neuen Abschnitten und verkürzten Takten sitzt der Klick auf der richtigen Stelle, die Eins des neuen Abschnitts ist betont.
- Der Einzähler endet, wenn du während des Einzählens auf externe Clock umschaltest. Ein zweites Play während des Einzählens stört ihn nicht mehr.
- Der Einzähler zählt nur, wenn die scharfe Spur beim Start auch wirklich aufnimmt: lineare Spuren nur im Song, Performance nur ohne Song.
- Schaltest du die Aufnahme einer Loop-Spur aus, hört der Klick bei „Nur bei Aufnahme“ sofort auf.
- Wurde das Stück nach dem Positionieren gekürzt, zählt der Einzähler im Tempo des Anfangs ein, wie der Start selbst.
- Die Wellenform während der Aufnahme liegt bei Tempowechseln an der richtigen Stelle.
- Absturzschutz: Sends zwischen Pre und Post umschalten baut die Verbindungen jetzt immer bei kurz angehaltenem Audio um. Ein Testlauf war dabei einmal abgestürzt.

## [1.20.333] — 2026-12-12

Metronom und Einzähler, wie in Logic.

Rechts neben Play gibt es zwei neue Tasten.

**Metronom (Symbol Metronom):** klickt auf jeder Zählzeit, hell auf der Eins. In 7/8 klickt es jede Achtel. Per Rechtsklick wählst du:
- „Nur bei Aufnahme“ (Voreinstellung) oder „Immer“,
- Lautstärke leise, mittel oder laut.

**Einzähler („1234“):** Ist eine Spur scharf und du drückst Play, zählt FoF zuerst einen Takt ein, im Tempo und in der Taktart der Startstelle. Danach beginnen Wiedergabe und Aufnahme genau auf der Eins. Per Rechtsklick wählst du 1 oder 2 Takte.

Der Klick kommt von FoF selbst und geht direkt auf die Summe, es braucht kein Plug-in. Beide Einstellungen merkt sich FoF auf dem Rechner.

## [1.20.332] — 2026-12-12

Lineare Audiospur beim Aufnehmen:
- Die Wellenform wächst jetzt während der Aufnahme mit, im Arrangement und in der Pattern-Ansicht, mit rotem Rand. Nach dem Stopp übernimmt die fertige Region.
- Die Zeilen der linearen Spuren in der Pattern-Ansicht zeigen den Abspielpunkt wie das Arrangement.

## [1.20.331] — 2026-12-12

Projekt aufgeräumt (mit Codex abgestimmt, von Stephan freigegeben). Für dich in der App ändert sich nichts.
- Alte Handbücher, Reviews, Konzepte, die Bilder der Oberflächenrunde vom Oktober und die 20 alten Presets (laden seit 1.16 nicht mehr) liegen jetzt im Archiv neben dem Projekt.
- Ungenutzter Programmcode und 43 nie angezeigte Texte sind entfernt.
- Die Tests der Spurrichtungen prüfen jetzt den echten Programmcode.
- Die öffentliche Fassung bekommt eine fehlende Datei mit, ohne die sie sich nicht bauen ließ.
- Ab jetzt läuft das Installationspaket wieder auf Intel-Macs wie dem iMac.

## [1.20.330] — 2026-12-12

Harmonie je Stil aus rund 25.000 Leadsheets (ChoCo, Teile iReal Pro und Real Book, CC BY 4.0). Auch hier stehen in FoF nur Zählungen in Stufen, keine Stücke. Für Jazz, Jazzballade, Bossa & Latin, Pop, Rock, Funk/Soul/R&B, Blues, Country & Folk und Reggae, jeweils in Dur und Moll, wurde gezählt:
- welche Akkorde vorkommen,
- was worauf folgt,
- die häufigsten Folgen, im Jazz etwa VI7 – ii7 – V7 – I.

Der KI-Assistent kennt diese Zahlen. Der Akkord-Würfel hat im Menü der RND-Taste „Wie im Stil“ mit 16 Ketten; jeder nächste Akkord kommt so wahrscheinlich, wie er im Stil folgt.

## [1.20.329] — 2026-12-12

Harmonie-Statistik aus 739 US-Chart-Hits von 1958 bis 1991 (McGill Billboard, gemeinfrei). In FoF stehen nur Zählungen in Stufen, keine Songs. Gezählt wurde:
- welche Akkorde in Dur und Moll wie oft vorkommen und was typischerweise worauf folgt,
- je Songteil (Strophe, Pre-Chorus, Refrain, Bridge): wie oft die Akkorde wechseln, womit der Teil beginnt, die häufigsten Folgen und Pendel,
- welcher Akkord vor dem Refrain steht.

Der KI-Assistent kennt diese Zahlen beim Planen und Bauen. Der Akkord-Würfel hat im Menü der RND-Taste „Wie in Chart-Hits“: Dur, Strophe, Refrain, Bridge und Moll würfeln den nächsten Akkord so wahrscheinlich, wie er in den Hits folgt. Mit eingestellter Tonleiter nur die passenden Akkorde. „Zufällig aus den Büchern“ bleibt bei den Büchern.

## [1.20.328] — 2026-12-12

Echte Drummer auch in krummen Takten. Gibt es einen Stil nicht als Aufnahme in der Taktart des Patterns, baut FoF den Takt aus einem echten geraden 4/4-Groove nach der Gruppierung zusammen, etwa 7/8 als 2+2+3 oder 11/8 als 3+3+3+2. Jede Gruppe beginnt mit einem Schlag des Drummers (Eins, Backbeat oder Drei) und läuft so weiter, wie er gespielt hat, mit seinen Anschlägen und seinem Timing. Ein Backbeat steht nie mitten in einer Gruppe. Ein Fill nimmt das Ende eines echten Fills, so lang wie der Takt. Ohne eigene Gruppierung nimmt FoF eine übliche: 7/8 als 2+2+3, 5/8 als 3+2, 6/8 und 9/8 in Dreiern, 5/4 als 3+2.

## [1.20.327] — 2026-12-12

Echte Drummer für den KI-Assistenten. FoF bringt eine Groove-Bibliothek mit: rund 1800 Grooves und Fills von zehn Schlagzeugern aus der freien Sammlung „Groove MIDI Dataset“ von Google (CC BY 4.0), aus 18 Stilen von Rock, Funk, Soul und Jazz bis Afrobeat, Latin und New Orleans, mit echten Anschlägen, Ghost Notes und dem Timing der Spieler. Die KI wählt nach Stil, Tempo, Hi-Hat oder Ride, gerade oder Shuffle und Variante; eine Zeile im Rezept wird zu den Spuren Kick, Snare, Hat, Toms, Ride und Crash, auf Wunsch über bis zu vier Takte mit einem Fill im letzten und einem Becken am Anfang. Neben 4/4 gibt es einige Grooves in 3/4, 6/8, 5/4 und 5/8 (Walzer, Chacarera, 6/8-Rock, venezolanischer Merengue).

## [1.20.326] — 2026-12-12

Harmonielehre aus den Büchern von Lizzio („Chord Progression Codex“) und Callipari („Illustrierte Harmonie“) für den KI-Assistenten. Er kennt jetzt die Regeln dahinter, mit Seitenangaben:
- was Tonika, Subdominante und Dominante tun und wo im Song Spannung und Auflösung liegen,
- Schlüsse, geliehene Akkorde, Zwischendominanten und Tonartwechsel,
- Stimmführung für Flächen, Basslinien und welche Melodietöne über welchem Akkord gut klingen,
- welche Stimmung Modi und Folgen haben, und wie ein Refrain abhebt.

Der Akkord-Würfel kennt 19 weitere Folgen aus beiden Büchern, im Menü der RND-Taste unter „Mehr aus den Büchern“, z. B. Moll-Schleife mit iv, Harmonisch Moll, Dorische, Phrygische und Mixolydische Schleife, Rock-Tonart, geliehene Akkorde, übermäßiger und verminderter Durchgang und Dominantenkette. Die KI kennt sie ebenfalls.

Ein Test zum Plug-in-Wächter hat eine längere Frist bekommen; unter hoher Last lief er sonst gelegentlich ab, ohne dass etwas hing.

## [1.20.325] — 2026-12-12

Der KI-Assistent denkt beim Schlagzeug in Phrasen und Songteilen. Eine Spur kann ihren Takt mehrmals wiederholen und dabei einzelne Durchgänge anders spielen, etwa vier Takte Groove mit einem Fill im vierten, alles in einem Pattern. Fills brauchen dadurch keine eigenen Patterns mehr. Die KI plant Strophe, Refrain und Bridge mit eigener Energie, setzt Becken auf den Anfang neuer Teile und legt die Kick dorthin, wo der Bass spielt.

## [1.20.324] — 2026-12-12

Der KI-Assistent spielt Schlagzeug mehr wie ein Drummer, weniger wie ein Drumcomputer. Er darf jetzt leise Zwischenschläge (Ghost Notes) setzen, eine ganze Spur etwas vor oder hinter den Takt legen (eine Snare, die „hinten liegt“), Humanize je Spur einstellen und einzelne Schläge minimal verschieben. Die Anleitung für die KI erklärt, wie ein Drummer Dynamik, Lage im Takt, Abwechslung und Fills vor neuen Teilen einsetzt, mit einem Beispiel samt Fill und Becken. Beim Erweitern eines Patterns sieht die KI diese Werte auch an den vorhandenen Spuren.

## [1.20.323] — 2026-12-12

Gate „nach dem Fader“ sitzt jetzt wirklich hinter dem Fader — auf der Loop-Spur und auf der linearen Audiospur. Bisher sah es den Pegel vor dem Fader: zog man den Fader herunter, blieb das Gate trotzdem offen. Jetzt schließt es, wenn der Pegel hinter dem Fader unter die Schwelle fällt. Wird das Gate während der Wiedergabe auf „nach dem Fader“ gestellt, gilt der neue Platz ab dem nächsten Stopp.

## [1.20.322] — 2026-12-12

Nachbesserung nach der Prüfung durch Codex (Dateien hineinziehen, Mithören und Gate):
- Eine Audiodatei unter die letzte Spur gezogen: Spur und Inhalt entstehen jetzt erst, wenn die Datei umgerechnet ist, und sind ein einziger Rückgängig-Schritt. Vorher konnte Rückgängig und Wiederholen während des Umrechnens eine leere Spur hinterlassen.
- Wird während des Ablegens ein anderes Projekt geladen, landet die Datei nicht mehr dort.
- MIDI-Dateien: Beschädigte Dateien werden sauber abgelehnt statt halb gelesen; sehr große oder unsinnige Zeitangaben bringen FIRSTofFIFTH nicht mehr zum Absturz; Dateien mit sehr vielen gleichen Tönen hängen nicht mehr.
- Mithören: Nach dem Einschalten, nach dem Entfernen und Wiederherstellen einer Spur oder nach einem Projektwechsel klingt kein Rest des vorherigen Eingangs mehr nach. Fällt der Eingang aus, startet er beim Mithören von selbst wieder, sobald das Gerät zurück ist.
- Gate am Eingang: Wechselt man während einer Aufnahme den Eingang, wirkt das Gate weiter auf das, was aufgenommen wird.
- Mithören bei einem Eingang mit viel höherer Abtastrate als der Ausgang und großem Puffer bleibt nicht mehr stumm (gilt auch für die Loop-Spur).

## [1.20.321] — 2026-12-12

Mithören und Gate auf der linearen Audiospur: Im Kopf der Spur gibt es jetzt wie bei der Loop-Spur die Taste MON und das Gate. Mit MON hört man den gewählten Eingang über den Kanal der Spur, also mit ihren Effekten, ihrem Fader und Panorama — auch im Stillstand und ohne Scharfschalten. Das Gate sitzt wahlweise am Eingang (dann wirkt es vor dem Mithören und vor der Aufnahme: was es wegschneidet, landet nicht in der Datei), vor oder nach dem Fader. Ein Klick auf die Mitte öffnet die Einstellungen (Schwelle, Ausklingen, Halten). Der Eingangspegel misst jetzt auch beim Mithören. Das Mithören benutzt denselben Baustein wie die Loop-Spur, mit derselben Nachregelung zwischen Ein- und Ausgang.

Projektdatei: Die lineare Audiospur speichert Mithören und Gate (neue, optionale Schlüssel `monitor` und `gate`). Ältere Fassungen von FIRSTofFIFTH lesen solche Projekte weiter und lassen die beiden Werte weg.

## [1.20.320] — 2026-12-12

Nachbesserung Tempo je Abschnitt (Prüfung durch Codex):
- Ändert man ein Abschnittstempo, während eine lineare Audiospur aufnimmt, endet die Wiedergabe wie bisher — die Aufnahme behält jetzt aber ihr letztes Stück bis zur Endkante.
- Export für Logic und als DAWproject: Ein Spurversatz an einer Tempokante (zum Beispiel −40 ms auf der Eins eines langsameren Abschnitts) und Töne, die über eine Tempokante reichen, liegen in der Datei jetzt genau so, wie sie live klingen.
- Positionieren während der Wiedergabe: Die Tempoangabe und der Abschnitt in der Pattern-Ansicht wechseln erst, wenn der Sprung wirklich passiert.
- Einfrieren: Ein Abschnitt mit anderem Tempo, in dem der Kanal gar nicht klingt, verhindert das Einfrieren nicht mehr und taut auch nicht mehr auf.
- Blenden im Arrangement: Dreieck und Griff einer Blende sitzen bei Tempowechseln in der Region an der richtigen Stelle.
- Tempofeld im Abschnittsfenster: Ein zu großer oder zu kleiner Wert wird sofort als der gültige Wert angezeigt (zum Beispiel 300 statt 400).

## [1.20.319] — 2026-12-12

Dateien hineinziehen: Audiodateien lassen sich aus dem Finder auf eine lineare Audiospur ziehen, MIDI-Dateien auf eine lineare MIDI-Spur — im Arrangement und in der Pattern-Ansicht. Die Datei landet an der Stelle, wo man loslässt (auf die Sechzehntel gerastet); mehrere Dateien liegen hintereinander. Unter der letzten Spur im Arrangement gibt es eine Ablagefläche: Dort abgelegt entsteht je Audiodatei eine neue Audiospur und je Spur einer MIDI-Datei eine neue MIDI-Spur, benannt nach Datei bzw. Spur. Audio wird wie beim Import in die Abtastrate des Ausgangs umgerechnet und im FoF-Ordner „Audiodateien“ abgelegt. Aus MIDI-Dateien werden die Noten übernommen, nach Vierteln, nicht nach dem Tempo der Datei; die Region reicht bis zum nächsten vollen Takt. Ein Ablegen ist ein Undo-Schritt.

## [1.20.318] — 2026-12-12

Lineare Spuren in der Pattern-Ansicht: Lineare Audio- und MIDI-Spuren erscheinen jetzt auch unter den Spuren des Patterns, mit demselben Kopf wie im Arrangement (Aufnahme, Eingang, M und S). Rechts daneben steht der Abschnitt des Songs, der gerade spielt; im Stillstand der Abschnitt an der Startposition. Audiospuren zeigen dort ihre Wellenform, MIDI-Spuren ihre Noten. Eine neue lineare Spur bleibt in der Pattern-Ansicht, statt ins Arrangement zu springen.

Die lineare MIDI-Spur hat jetzt dieselbe REC-Taste mit Lampe wie die Audiospuren.

## [1.20.317] — 2026-12-12

Aufnahmetaste: Die Taste REC ist jetzt eine richtige Taste wie M und S. Scharf blinkt sie orange, bei der Aufnahme leuchtet sie rot, beim Abschließen blinkt sie rot mit ENDE. Die Lampe sitzt getrennt neben dem Spurnamen und lässt sich nicht anklicken, damit man sie nicht für eine Taste hält. Gilt für Loop-Spur und lineare Audiospur.

Lineare Audiospur im Arrangement: Die Zeile ist höher und hat einen Kopf wie die Loop-Spur: Name mit Aufnahmelampe, M und S, REC-Taste, Eingangswahl (mono oder Stereo), Datei-Menü zum Importieren und einen senkrechten Eingangspegel, der misst, solange die Spur scharf ist. Mithören und Gate gibt es auf der linearen Spur noch nicht.

## [1.20.316] — 2026-12-11

Beenden: Lässt sich FIRSTofFIFTH nicht beenden, sagt es jetzt immer, warum (zum Beispiel weil auf einer linearen Spur noch aufgenommen wird oder sich das Projekt beim Speichern geändert hat). Wartet das Beenden auf den Abschluss einer Aufnahme, steht das in der Statusleiste.

Hängerwächter: Reagiert FIRSTofFIFTH länger als 2 Sekunden nicht, schreibt es die letzten Bedienschritte und Vorgänge (Klicks, Plug-in-Fenster, Effekte, Audio-Engine, Aufnahme) ins Systemprotokoll. So lässt sich ein Hänger hinterher zuordnen. Lesen im Terminal: `log show --predicate 'subsystem == "com.firstoffifth.sequencer" AND category == "hang"' --last 1h`.

## [1.20.315] — 2026-12-10

Tempo-Spur: Jeder Abschnitt des Songs kann ein eigenes Tempo haben. Im Fenster eines Abschnitts (Klick auf den Abschnitt im Arrangement oder in der Song-Zeile) gibt es jetzt die Zeile „Tempo“: „Wie vorher“ behält das Tempo des vorigen Abschnitts (beim ersten das Projekttempo), mit den Pfeilen oder einem eingetippten Wert (20 bis 300) bekommt der Abschnitt ab hier sein eigenes Tempo. Abschnitte mit eigenem Tempo zeigen es im Arrangement und in der Song-Zeile. Beim Abspielen steht neben dem Tempofeld das Tempo des gerade spielenden Abschnitts, wenn es vom Projekttempo abweicht. Das Tempofeld selbst bleibt das Projekttempo. Eine Änderung während der Wiedergabe gilt ab dem nächsten Start. Bei externer Clock gibt das Gerät das Tempo vor; die Abschnittstempi klingen dann nicht. Export für Logic und als DAWproject, Einfrieren, Aufnahme und die Regionen der linearen Audiospur folgen den Abschnittstempi.

## [1.20.314] — 2026-12-10

Tempo-Spur, Vorbereitung (noch nicht freigeschaltet): Im Arrangement zeigen die Regionen der linearen Audiospur bei Tempowechseln zwischen Abschnitten ihre wirkliche Länge, so wie sie klingen. Verschieben, Kürzen, Blenden und das Sechzehntelraster rechnen im Tempo der Stelle, an der gezogen wird.

## [1.20.313] — 2026-12-10

Tempo-Spur, Vorbereitung (noch nicht freigeschaltet): Die Aufnahme auf die lineare Audiospur geht auch in einem Stück mit Tempowechseln zwischen Abschnitten. Die Aufnahme landet dort im Stück, wo sie gehört wurde, und läuft über einen Tempowechsel hinweg in einem Stück weiter. Bisher nahm die Spur in einem solchen Lauf nichts auf.

## [1.20.312] — 2026-12-10

Tempo-Spur, Vorbereitung (noch nicht freigeschaltet): Der Export für Logic und als DAWproject schreibt Tempowechsel zwischen Abschnitten mit, und die Noten rechnen in jedem Abschnitt mit dessen Tempo. Ein eingefrorener Kanal taut auf und spielt live, wenn er in einem Abschnitt mit anderem Tempo klingt; der Hinweis nennt den Abschnitt. Die Übersicht des Logic-Exports nennt das Projekttempo statt eines gemessenen externen Tempos.

## [1.20.311] — 2026-12-09

Externe Clock: Nur noch ein Eingang gibt den Takt. In den Einstellungen steht der eigene virtuelle Eingang „FIRSTofFIFTH“ (etwa für die Clock aus Logic) jetzt als eigene Wahl neben den Geräten und ist beim Start gewählt. Wählst du ein Gerät oder „Keins“, kommen Takt und Start/Stopp nicht mehr zusätzlich über den virtuellen Eingang; Noten und Regler dort bleiben wie bisher. Nach einem Wechsel des Eingangs gilt bis zur ersten Messung das Projekttempo statt des Tempos des alten Geräts. Wird das gewählte Gerät abgezogen, trennt FoF es und schließt es beim Wiedereinstecken wieder an.

## [1.20.310] — 2026-12-09

Externe Clock: Beim Wechsel des MIDI-Eingangs in den Einstellungen blieb der bisherige Eingang verbunden, auch bei „Keiner“. Zwei Geräte konnten so gleichzeitig den Takt geben. Behoben; nach dem Wechsel misst FoF das Tempo neu. Die Tempomessung kommt außerdem wieder mit Geräten zurecht, die ihre Taktimpulse ungleichmäßig oder gebündelt senden, und verwirft nur Messungen mit einer deutlichen Pause.

## [1.20.309] — 2026-12-09

Externe Clock: Die Tempomessung erkennt Pausen und Sprünge im Taktsignal und misst danach neu, statt einen Mischwert zu bilden, etwa wenn das externe Gerät beim Start kurz aussetzt. Positionieren im Stillstand verwirft ein gerade gemessenes Tempo nicht mehr.

## [1.20.308] — 2026-12-09

Externe Clock: Die Tempomessung beginnt nach jedem Wechsel der Taktquelle und nach jeder Vorbereitung sauber neu, jetzt auch im Stillstand. Ein Start durch das externe Gerät unterbricht dagegen eine laufende, gültige Messung nicht mehr, sodass das richtige Tempo nach dem Start früher gilt.

## [1.20.307] — 2026-12-09

Externe Clock: Beim schnellen Hin- und Zurückschalten zwischen externer und interner Clock konnte die Tempomessung einen Puls aus der Zeit vor dem Wechsel mitzählen und für einige Takte ein falsches Tempo anzeigen und spielen. Die Messung beginnt jetzt nach jedem Wechsel sauber neu. Außerdem wirkt eine Änderung des Projekttempos unter externer Clock nicht mehr auf einen letzten Schlag der vorherigen internen Wiedergabe.

## [1.20.306] — 2026-12-09

Externe Clock: Startete das externe Gerät genau in dem Moment, in dem auf interne Clock umgeschaltet wurde, konnte die Wiedergabe mit dem Tempo von der Vorbereitung statt mit dem eingestellten weiterlaufen. Behoben.

## [1.20.305] — 2026-12-09

Externe Clock: Die Korrektur aus 1.20.304 konnte nach dem Hin- und Zurückschalten zwischen externer und interner Clock ein altes Tempo dauerhaft weiterlaufen lassen. Neu gelöst: Jeder Wiedergabestand trägt das Tempo für interne und für externe Clock, und jeder Schlag nimmt das seiner Taktquelle. Damit stimmen beim Umschalten in beide Richtungen der letzte Schlag der alten und der erste der neuen Quelle.

## [1.20.304] — 2026-12-09

Externe Clock: Zwei weitere Randfälle beim Umschalten von externer auf interne Clock während der Wiedergabe behoben. Der letzte Schlag unter externer Clock behält das Tempo des Masters, und der erste Schlag unter interner Clock hat sicher das eingestellte Tempo, auch wenn die Schätzung des Masters schon vorher genau diesen Wert hatte.

## [1.20.303] — 2026-12-09

- Externe Clock: Startete das externe Gerät die Wiedergabe und wurde gleich danach auf interne Clock umgeschaltet, konnte das Tempo für einige Schläge noch dem alten Wert folgen. Jetzt gilt sofort das eingestellte Tempo.
- Tempo je Abschnitt (weiter abgeschaltet): Ein Quellenwechsel in einem bestimmten internen Ablauf ließ im Stillstand Tempo-Einstellungen einer nie gestarteten Wiedergabe zurück. Behoben.

## [1.20.302] — 2026-12-09

Tempo je Abschnitt (Funktion weiter abgeschaltet): Eine für externe Clock vorbereitete Wiedergabe konnte nach dem Umschalten auf interne Clock im Lauf plötzlich die Abschnittstempi übernehmen, obwohl sie ohne Tempokarte gestartet war. Sie bleibt jetzt bis zum Ende beim Projekttempo. Für Nutzer ändert sich nichts.

## [1.20.301] — 2026-12-09

Tempo je Abschnitt (Funktion weiter abgeschaltet): Wurde die Taktquelle umgeschaltet, während eine Wiedergabe gerade auslief, verlor diese zu früh ihre Tempokarte. Jetzt behält sie Karte und Abschnittstempi bis zu ihrem vollständigen Abschluss. Für Nutzer ändert sich nichts.

## [1.20.300] — 2026-12-09

Lineare Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet): Die Korrektur aus 1.20.299 war zu weit gefasst. Folgte auf eine Wiedergabe mit Tempokarte eine ohne, konnte der Rest der vorigen in einem Grenzfall verstummen. Jetzt beendet nur eine ältere Tempokarte die Suche; die Karte einer Wiedergabe gilt bis zu ihrem vollständigen Abschluss. Für Nutzer ändert sich nichts.

## [1.20.299] — 2026-12-09

Lineare Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet): Nach einer langen Wiedergabe zählte die Spur beim nächsten Start die gewollte Stille vor dem ersten Schlag fälschlich als abgebrochene Suche. Behoben; hörbar war es nicht. Der Prüfstand prüft jetzt lange Vorgänger, lückenlos über mehrere Wiedergaben, und einen ersetzten Positionierauftrag mit zwei klar verschiedenen Zielen.

## [1.20.298] — 2026-12-09

Prüfstand für die lineare Audiospur bei wechselndem Tempo erweitert (Funktion weiter abgeschaltet): mehrere Wiedergaben direkt nacheinander auf derselben Spur, ein ersetzter und ein knapp vor der Ausführung erteilter Positionierauftrag. Für Nutzer ändert sich nichts.

## [1.20.297] — 2026-12-09

Strengerer Prüfstand für die lineare Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Jede Meldung des Takt-Threads muss zur geprüften Wiedergabe gehören, und die Endmeldung wird vollständig geprüft. Für Nutzer ändert sich nichts.

## [1.20.296] — 2026-12-09

Nachbesserung und strengerer Prüfstand für die lineare Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Der festgehaltene Stoppzeitpunkt gehört jetzt fest zu seiner Wiedergabe; ein verspäteter Stopp einer früheren kann ihn nicht mehr verändern (Grenze: erst nach über vier Milliarden weiteren Starts, siehe 1.20.297). Der Prüfstand kontrolliert zusätzlich jede Positionsmeldung des Takt-Threads lückenlos. Für Nutzer ändert sich nichts.

## [1.20.295] — 2026-12-09

Prüfstand für die lineare Audiospur bei wechselndem Tempo erweitert (Funktion weiter abgeschaltet). Er prüft jetzt auch 44,1 kHz, große Gerätepuffer, den Start mitten im Stück und das Positionieren während der Wiedergabe über einen Tempowechsel hinweg. Jedes Sample stimmt. Für Nutzer ändert sich nichts.

## [1.20.294] — 2026-12-09

Abschluss der Arbeit am Ende einer Wiedergabe auf der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Ein Grenzfall bei sehr vielen Wiedergaben hintereinander ist ausgeschlossen. Für Nutzer ändert sich nichts.

## [1.20.293] — 2026-12-09

Nachbesserung an der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Ein verspäteter Stopp einer früheren Wiedergabe kann den festgehaltenen Stoppzeitpunkt der nächsten Wiedergabe nicht mehr überschreiben. Für Nutzer ändert sich nichts.

## [1.20.292] — 2026-12-09

Nachbesserung an der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Direkt nach einem Stopp oder am Songende bleibt das gültige Audio bis zum Ende erhalten, auch bevor das Programm das Ende endgültig festgehalten hat. Dafür hält der Stopp, der gewinnt, seinen Zeitpunkt sofort fest. Für Nutzer ändert sich nichts.

## [1.20.291] — 2026-12-09

Vereinfachung an der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Das Ende einer Wiedergabe kommt jetzt aus genau einer Quelle. Solange sie läuft, gilt das geplante Songende. Danach gilt nur noch das Ende, das das Programm nach dem Stopp endgültig festhält, und zwar das des Stopps, der tatsächlich gewirkt hat. Für Nutzer ändert sich nichts.

## [1.20.290] — 2026-12-09

Nachbesserung an der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Ein Audio-Puffer, der sehr lange unterbrochen war und erst nach mehreren weiteren Wiedergaben zur Ausgabe kommt, wird sicher verworfen. Er kann dann nicht mehr hinter seinem Ende klingen. Für Nutzer ändert sich nichts.

## [1.20.289] — 2026-12-09

Nachbesserung an der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Endet eine Wiedergabe kurz nacheinander durch Songende und Stopp, gilt jetzt immer das frühere der beiden Enden, auch wenn schon die nächste Wiedergabe läuft. Ändert sich das Ende in genau diesem Moment immer wieder, bleibt der gültige Teil hörbar, statt ganz stumm zu werden. Für Nutzer ändert sich nichts.

## [1.20.288] — 2026-12-09

Weitere Nachbesserung an der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Das Ende einer Wiedergabe wird jetzt als zusammenhängende Momentaufnahme gelesen, sodass ein Stopp, der genau in diesem Augenblick kommt, nicht mehr übersehen wird. Eine Kante, die genau auf ein Sample fällt, trifft dieses Sample auch bei 44,1 kHz. Für Nutzer ändert sich nichts.

## [1.20.287] — 2026-12-09

Nachbesserung an der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Ein Stopp oder das Songende wird an einem festen Punkt kurz vor der Ausgabe gelesen, sodass hinter dem Ende nichts mehr klingt. Eine Kante trifft auch bei 44,1 kHz und großen Gerätepuffern genau das richtige Sample. Der Prüfstand ist strenger: Er prüft beide Kanäle auf Stille und verlangt genau eine Endmeldung. Für Nutzer ändert sich nichts.

## [1.20.286] — 2026-12-09

Prüfstand für die lineare Audiospur bei wechselndem Tempo erweitert (Funktion weiter abgeschaltet). Jetzt sind auch gleichzeitige Taktart- und Tempowechsel (4/4 bei 120, 3/4 bei 97, 7/8 bei 140 BPM), ein Cycle über eine Tempokante und eine Song-Schleife über zwei verschieden schnelle Abschnitte abgedeckt. In allen Fällen stimmt jedes Sample. Für Nutzer ändert sich nichts.

## [1.20.285] — 2026-12-09

Neuer durchgängiger Prüfstand für das Abspielen der linearen Audiospur bei wechselndem Tempo (Funktion weiter abgeschaltet). Er startet das echte Programm, lässt den Takt-Thread laufen und spielt die Audiospur über eine künstliche Geräteuhr ab. Jedes Sample wird mit einem unabhängig berechneten Sollwert verglichen. Geprüft sind Tempowechsel 120↔60 und 20↔300 BPM, verschiedene Puffergrößen, eine Geräteuhr auf und zwischen den Samples sowie ein Stopp mitten im Takt. Für Nutzer ändert sich nichts.

## [1.20.284] — 2026-12-09

Weitere Nachbesserung am Abspielen der linearen Audiospur bei wechselndem Tempo (noch abgeschaltet, nur im Prüfstand). Ein schneller zweiter Stopp kann den ersten nicht mehr unwirksam machen. Ein Ende, das während des Mischens bekannt wird, schneidet noch vor der Übergabe. Positionieren bleibt auch dann ein Bedienschritt, wenn gerade nicht alle Plätze frei sind. Das Vorladen ist bei wechselndem Tempo nach hinten offen, damit eine leicht abweichende Geräteuhr keine gültigen Samples abschneidet. Große Audioblöcke über 4096 Samples rechnen mit einer gemeinsamen Zeitbasis.

## [1.20.283] — 2026-12-09

Weitere Nachbesserung am Abspielen der linearen Audiospur bei wechselndem Tempo (noch abgeschaltet, nur im Prüfstand). Nach Stopp und schnellem Neustart verdecken vorausgeplante Meldungen des alten Laufs den Einsatz des neuen nicht mehr. Das Vorladen reicht immer bis zum letzten gültigen Sample, auch bei krummen Tempi wie 97 BPM bei 44,1 kHz. Positionieren während der Wiedergabe beendet den Lauf nicht mehr, auch wenn der Sprung einen Takt später greift. Ein Stopp, der während des Mischens gewinnt, schneidet die Audiospur noch vor der Übergabe an das Gerät. Die Diagnosewerte unterscheiden jetzt Stopp, Lücke, Suchgrenze und Umbau.

## [1.20.282] — 2026-12-09

Nachbesserung am Abspielen der linearen Audiospur bei wechselndem Tempo (noch abgeschaltet, nur im Prüfstand). Ein Start hinter dem Cycle-Ende bricht nicht mehr fälschlich ab, ein ausgelassener Cycle-Sprung beendet den Lauf dagegen sauber. Ein Einstieg mitten in einem Audioblock spielt ab genau diesem Sample, ein Puls ohne Nachfolger endet exakt an seinem Ende, und ein vorbereitetes Sprungziel verschiebt die Wiedergabe nicht mehr um ein Sample. Der Stopp gilt für die Audiospur nur, wenn er wirklich gewonnen hat. Aufnahme auf die lineare Spur ist in solchen Läufen jetzt zuverlässig gesperrt, auch wenn erst während des Laufs scharf geschaltet wird. Neue Diagnosewerte zeigen, warum eine Stelle still blieb.

## [1.20.281] — 2026-12-09

Etappe 8a, Schritt 3: Die lineare Audiospur kann bei wechselndem Tempo abspielen (noch abgeschaltet, nur im Prüfstand). Regionen liegen dann an ihrer Stelle im Stück nach der Tempofolge, die Wiedergabe folgt den Meldungen des Takt-Threads Schlag für Schlag und läuft über eine Tempokante ohne Sprung, Lücke oder doppelte Samples. Am Songende, bei einem Stopp und bei fehlenden Meldungen bleibt sie still. Aufnahme auf die lineare Spur ist in einem solchen Lauf vorerst gesperrt. Songs ohne Abschnittstempi spielen unverändert wie bisher.

## [1.20.280] — 2026-12-09

Nachbesserung nach Codex-Prüfung 46 (Tempo je Abschnitt, noch abgeschaltet): Kann der Takt-Thread in einem Song mit Abschnittstempi einen vorgesehenen Abschnittswechsel nicht ausführen, endet die Wiedergabe genau dort sauber, statt im falschen Tempo weiterzulaufen. Die Meldungen je Schlag kennzeichnen außerdem zeitliche Lücken. Ein Stopp behält immer den frühesten gültigen Zeitpunkt.

## [1.20.279] — 2026-12-09

Etappe 8a, Schritt 3, zweiter Teil (noch ohne hörbare Wirkung): Der Takt-Thread meldet jeden gespielten Puls eines Songs mit Zeitpunkt, Lage im Stück, Tempo und Art des Übergangs (Abschnittswechsel, Sprung, Ende). Daraus wird die lineare Audiospur ihre Position bei wechselndem Tempo berechnen.

## [1.20.278] — 2026-12-09

Nachbesserung nach Codex-Prüfung 45:
- Nach dem Songende setzt FoF keine Taktmarken mehr für Loops und Audiospuren. Schaltet man den Song kurz nach dem Ende aus und wieder ein, hält die Wiedergabe trotzdem sauber an.
- Abschnittstempi gelten nur, wenn der Song beim Start eingeschaltet ist. Ein im Lauf eingeschalteter Song spielt seine Abschnittstempi ab dem nächsten Start.
- Performance aufnehmen merkt sich das tatsächlich gehörte Tempo. Hat der Song Abschnittstempi, bekommt der Anhang dieses Tempo. Wurde das Tempo während der Aufnahme geändert oder lief eine externe Clock, wird der Anhang abgelehnt und FoF zeigt einen Hinweis.

## [1.20.277] — 2026-12-09

Etappe 8a, Schritt 3, erster Teil (noch ohne hörbare Wirkung): FoF rechnet für einen Song mit Abschnittstempi die Lage im Stück genau in Zeit und Audio-Frames um und zurück. Die Umrechnung wird bei jedem Start festgelegt. Sie ist die Grundlage für die lineare Audiospur mit wechselndem Tempo.

## [1.20.276] — 2026-12-09

Nachbesserung nach Codex-Prüfung 44 (Tempo je Abschnitt, noch abgeschaltet):
- Trägt der Song Abschnittstempi, hält FoF während der Wiedergabe an, bevor eine Änderung am Ablauf wirkt: Reihenfolge, Länge, Tempo eines Abschnitts, Song an/aus, Loop, Cycle, auch per Rückgängig. Änderungen nur an Spuren und Quellen eines Abschnitts laufen weiter.
- Ein erreichtes Songende bleibt endgültig, auch wenn der Song kurz danach verlängert wird.
- Unter externer Clock ändert ein eingetipptes Tempo nur das Projekttempo; die Wiedergabe folgt weiter dem Master.
- Wird eine Performance an einen Song mit Abschnittstempi angehängt, bekommt sie das Projekttempo, in dem sie gespielt wurde.

## [1.20.275] — 2026-12-09

Weitere Nachbesserung nach Codex-Prüfung 43 (Tempo je Abschnitt, noch abgeschaltet):
- Während eines Durchlaufs bleibt die Tempofolge der Abschnitte fest. Ein geändertes Projekttempo, ein geändertes Abschnittstempo oder umgestellte Abschnitte wirken auf die Abschnittstempi erst beim nächsten Start. Das Tempo wechselt nur an einer Abschnittsgrenze.
- Wechselt man mit Abschnittstempi während der Wiedergabe zwischen interner und externer Clock, hält FoF zuerst an.
- An einer reinen Tempokante (gleiches Pattern) werden weiterklingende Töne nicht mehr abgeschnitten.
- Der Vorlauf für vorgezogene Steps rechnet mit dem langsamsten Abschnittstempo.

## [1.20.274] — 2026-12-09

Nachbesserung nach Codex-Prüfung 43:
- Tempi je Song-Abschnitt sind vorerst abgeschaltet. Steht in einer Datei schon ein Abschnittstempo, bleibt es erhalten und wird mitgespeichert. Es klingt aber erst, wenn lineare Audiospur, Loops, Einfrieren und Export damit umgehen können. Bis dahin spielt der Song im Projekttempo, ohne zusätzliche Wechsel.
- Am Songende sendet die interne Clock nach dem letzten Schlag kein weiteres Taktsignal mehr.
- Ein eingetipptes Tempo markiert das Projekt als geändert, auch wenn es zufällig dem gemessenen Tempo der externen Clock entspricht.

## [1.20.273] — 2026-12-09

Tempo-Spur, Schritt 2 (Grundlage, noch ohne Bedienung): Ein Song-Abschnitt kann ein eigenes Tempo tragen. Ohne Angabe gilt das Tempo des vorigen Abschnitts, beim ersten das Projekttempo. Der Wechsel sitzt genau auf dem Taktstrich: MIDI-Clock, Noten und Plug-in-Takt laufen ab dort im neuen Tempo. Bei externer Clock bestimmt weiter das Gerät das Tempo. Lineare Audiospur, Loops, Einfrieren und Export folgen in den nächsten Schritten; erst dann kommt die Bedienung im Arrangement.

Neuer optionaler Schlüssel `bpm` je Song-Abschnitt in der Projektdatei. Ältere Versionen ignorieren ihn und spielen das Projekttempo.

## [1.20.272] — 2026-12-09

Prüfstand für das Timing (intern, keine sichtbare Änderung): Ein fester Test spielt Schläge mit genau vorgegebenen Zeiten durch FoF und prüft, dass MIDI-Clock, Noten und Plug-in-Takt bei 20, 60, 120 und 300 BPM exakt auf der Sollzeit liegen. Er ist die Vergleichsgrundlage für die Tempo-Spur.

## [1.20.271] — 2026-12-09

Tempo bei externer Clock: Das Tempo, das FoF aus einer externen Clock misst, ändert das Projekttempo nicht mehr. Gespeichert und exportiert wird das eingestellte Tempo. Beim Wechsel zurück auf die interne Clock gilt es wieder. Was du im EXT-Modus von Hand eingibst, wird Projekttempo.

## [1.20.270] — 2026-12-09

Performance aufnehmen und Einfrieren, Nachbesserung nach Codex-Prüfung 42 (Codex hält einen ersten Versuch jetzt für vertretbar):
- Gespeicherte eingefrorene Kanäle frieren nach einer Aufnahme wieder ein, auch wenn die Aufnahme durch „Song an“ endete.
- Das Wiedereinfrieren läuft nicht mehr im Stoppabschluss, sondern gleich danach; ein schneller neuer Start wartet nicht darauf.
- Die Aufnahme-Taste geht nur aus, wenn das Einfrieren auch wirklich angenommen wurde.

## [1.20.269] — 2026-12-08

Performance aufnehmen, Nachbesserung nach Codex-Prüfung 41:
- Die Aufnahme nimmt als Ende genau den Moment, in dem Stopp gedrückt wurde, wie die MIDI-Aufnahme auch. Vorher las FoF die Uhr dafür etwas später noch einmal; ein Patternwechsel genau an dieser Kante konnte so noch hineinrutschen.
- Ein Projekt mit eingefrorenen Kanälen öffnet sich auch bei eingeschalteter Aufnahme-Taste richtig: die Kanäle frieren wieder ein, die Taste geht aus. Läuft gerade eine Aufnahme, holt FoF das Einfrieren danach nach.

## [1.20.268] — 2026-12-08

Performance aufnehmen, Nachbesserung nach Codex-Prüfung 40:
- Das Ende der Aufnahme bestimmt FoF jetzt erst, wenn der Takt-Thread ruht, und zwar an der Zeit des Stopp-Befehls. Ein Patternwechsel, dessen erster Schlag erst nach dem Stopp-Befehl erklungen wäre, gehört nicht mehr dazu, auch wenn er verspätet geplant wurde.
- Einfrieren ist gesperrt, solange „Performance aufnehmen“ an ist. Mit eingefrorenen Kanälen lässt sich die Taste nicht einschalten.
- Wurde eine eingefrorene Fassung gehört, nennt der Hinweis jetzt den richtigen Grund.

## [1.20.267] — 2026-12-08

Performance aufnehmen, Nachbesserung nach Codex-Prüfung 39:
- Die Aufnahme endet spätestens beim Stopp-Befehl. Was danach geändert wird, zählt nicht mehr, auch nicht ganz am Anfang.
- Einfrieren oder Auftauen während der Aufnahme wird erkannt. FoF übernimmt dann nichts und sagt warum. Mit eingefrorenen Kanälen lässt sich die Aufnahme gar nicht erst einschalten.
- „Rückgängig“: Auch die allererste Aktion eines Moments bleibt ein eigener Schritt neben der Performance. Transponieren ohne wirksame Änderung legt keinen leeren Schritt mehr an.
- „Song an“ während des Stoppabschlusses bricht die Aufnahme nicht mehr ab, sie wird zu Ende entschieden.
- Die Aufnahme beginnt nur auf einem Pattern, nicht auf einem Song-Abschnitt.

Interne Uhr: Hat der Takt-Thread einen Schlag verspätet ausgegeben, rechnet die Uhr ab dieser tatsächlichen Zeit weiter. Der nächste Schlag hat dann wieder den vollen Abstand.

## [1.20.266] — 2026-12-08

Performance aufnehmen, Nachbesserung nach Codex-Prüfung 38:
- FoF merkt sich für jedes gespielte Pattern seinen Aufbau aus Spuren und Taktart, so wie er gespielt wurde. Wird eine Spur gelöscht oder hat ein Pattern in der Aufnahme zwei verschiedene Aufbauten gespielt, übernimmt FoF nichts und sagt warum.
- Was im Moment des Stoppens noch nachläuft, zählt nicht mehr zur Aufnahme.
- Mit eingefrorenen Kanälen nimmt FoF vorerst keine Performance auf und sagt das.
- „Rückgängig“ trennt die Performance auch von Aktionen, die mehrere Schritte zusammenfassen, etwa Transponieren.
- Beenden: Nur ein Beenden läuft zur Zeit. Kommt während der Speicherfrage eine neue Performance dazu, beendet FoF nicht.

Interne Uhr (Vorbereitung der Tempo-Spur): Den Startwert liest FoF einmal je Lauf. Ein abgewiesener Schlag behält den zuletzt angenommenen Abstand. Nach einem verspäteten Schlag hat jeder weitere wieder den vollen Sicherheitsvorlauf. Eine verspätete Tempo-Schätzung der externen Clock gilt nur noch für den Lauf, in dem sie entstand.

## [1.20.265] — 2026-12-08

Performance aufnehmen, Nachbesserung nach Codex-Prüfung 37:
- Taste im selben Lauf aus- und wieder eingeschaltet: Die neue Aufnahme beginnt sauber am nächsten Taktstrich.
- Der Stumm- und Solo-Stand gehört jetzt genau zu der Fassung des Patterns, die gespielt wird, auch kurz nach einem Wechsel.
- Vor dem Übernehmen vergleicht FoF für jedes gespielte Pattern alle Stummschaltungen, Spuren und die Taktart mit dem zuletzt Gehörten. Hat sich danach etwas geändert, übernimmt FoF nichts und deine Änderung bleibt.
- „Rückgängig“ trennt die Performance auf beiden Seiten: von einem Schritt direkt davor und einem direkt danach.
- Wird eine Aufnahme verworfen, weil FoF einen Stand nicht mehr zuordnen kann, sagt FoF das.
- Beenden wartet nur einmal auf das Ende der Aufnahme und prüft vor dem Abbau noch einmal.

## [1.20.264] — 2026-12-08

Performance aufnehmen, nach Codex-Prüfung 36 neu gebaut. Die Aufnahme hält jetzt fest, was wirklich gespielt wurde, nicht was gerade auf dem Bildschirm steht:
- Der Takt-Thread meldet den Beginn am Taktstrich, jeden Patternwechsel und jede hörbare Änderung bei Stumm und Solo. Daraus entsteht beim Stopp das Arrangement.
- Schaltest du die Taste im Lauf ein, beginnt die Aufnahme am nächsten Taktstrich, mit dem Pattern, das dort wirklich spielt, auch direkt vor einem Wechsel.
- Was du nach dem Stopp drückst, gehört nicht mehr zur Aufnahme. Hast du eine Spur, die in der Aufnahme umgeschaltet wurde, nach dem Stopp verändert, übernimmt FoF nichts und behält deine Änderung.
- Solo, das während der Aufnahme gespielt hat, auch schon beim Start: FoF übernimmt nicht und sagt warum.
- Abschnitte mit mehr Spuren, als gleichzeitig spielen können, verändert FoF nicht. Die Aufnahme wird dann abgelehnt.
- „Rückgängig“ für die Performance ist ein eigener Schritt, auch wenn im selben Moment eine MIDI-Aufnahme endet.
- Neu, Öffnen, Version wiederherstellen und Projekt aus dem KI-Assistenten warten nicht stillschweigend: Während einer Performance-Aufnahme bittet FoF zuerst um Stopp. Beim Beenden hält FoF an, übernimmt die Aufnahme und fragt dann nach dem Speichern.

## [1.20.263] — 2026-12-08

Tempo-Spur, Schritt 1 (noch nicht sichtbar): Die interne Uhr übernimmt den Abstand zum nächsten Schlag jetzt vom Takt-Thread. Damit gilt für Noten, MIDI-Clock und Plug-in-Takt dieselbe Tempoangabe. Das Tempo kann künftig genau an einer Abschnittsgrenze wechseln. Hörbar ändert sich nichts.

## [1.20.262] — 2026-12-08

Performance aufnehmen, weitere Punkte aus Codex-Prüfung 35:
- „Rückgängig“ für eine übernommene Performance ist ein eigener Schritt, getrennt von einer gleichzeitig beendeten MIDI-Aufnahme. Er läuft im Stillstand, damit Stummschaltungen und Song immer zusammen zurückgehen. Während der Wiedergabe hält FoF dafür zuerst an.
- Bei externer Clock reicht die Aufnahme nur bis zum zuletzt empfangenen Takt, auch wenn die Clock einfach aufhört.
- War während der Aufnahme in einem beteiligten Pattern eine Spur auf Solo, auch nur zeitweise, übernimmt FoF die Aufnahme nicht und sagt warum.
- Projekt öffnen oder neu anlegen geht während einer laufenden Performance-Aufnahme nicht. FoF bittet dann, zuerst zu stoppen.

## [1.20.261] — 2026-12-08

Performance aufnehmen, Nachbesserung nach Codex-Prüfung 35:
- FoF vergleicht vor der Übernahme, wie die bisherigen Abschnitte klingen. Würde das Entstummen einer Spur ändern, wo eine Spur in einem früheren Abschnitt einsetzt, übernimmt FoF die Aufnahme nicht und sagt warum. Dann bleibt alles unverändert.
- Schaltest du die Aufnahme im Lauf kurz vor einem Patternwechsel ein, nimmt sie den Wechsel mit, den FoF schon geplant hat.
- Eine Stummschaltung, die du nach dem Stopp drückst, zählt nicht mehr zur Aufnahme.

Plug-in-Regler: Wird ein Regler ohne bekannten Wert neu gebunden und der Block kommt verspätet, gibt FoF trotzdem den zuletzt gültigen Kurvenwert aus.

## [1.20.260] — 2026-12-08

Performance aufnehmen, Nachbesserung nach Codex-Prüfung 34:
- FoF übernimmt die Aufnahme jetzt im Stoppabschluss, also nach dem letzten gespielten Takt-Thread-Schritt und bevor eine neue Wiedergabe vorbereitet wird. Ein schneller Neustart startet damit schon mit dem neuen Arrangement. Er kann die Aufnahme nicht mehr verfälschen oder verwerfen.
- Ein Patternwechsel kurz vor dem Stopp geht nicht mehr verloren.
- Stummschaltungen gehören dem Pattern, in dem du sie gedrückt hast. Auch die letzte Taste direkt vor dem Stopp zählt.
- Ist in einem beteiligten Pattern eine Spur auf Solo, übernimmt FoF die Aufnahme nicht und sagt warum. Stumme Zeilen könnten sonst ändern, was frühere Abschnitte spielen.
- Schaltest du die Taste im Lauf ein, beginnt die Aufnahme am nächstgelegenen Taktstrich des gerade klingenden Patterns, auch nach einem Taktartwechsel. Ist die Lage noch nicht bekannt, beginnt sie, sobald sie es ist.
- Ein sehr kurzer Lauf ergibt mindestens einen Takt (gerundet).

Plug-in-Regler, Nachbesserung Codex 34: Nach einem Wechsel weg vom Regler und zurück gibt es beim Stopp keine zweite Rückgabe mehr. Eine Rückgabe nimmt immer den Wert, der an ihrer Stelle gilt.

## [1.20.259] — 2026-12-08

Performance aufnehmen, Nachbesserung nach Codex-Prüfung 33:
- Eine Aufnahme gehört zu ihrem Projekt und zu ihrer Wiedergabe. Öffnest oder erzeugst du direkt nach dem Stopp ein anderes Projekt, wird sie verworfen (Hinweis in der Statusleiste). Ein schneller Neustart überschreibt sie nicht mehr.
- Das Ende stammt aus dem tatsächlichen Stopp derselben Wiedergabe. Ohne gespielten Takt entsteht kein Abschnitt.
- Rückgängig nimmt Abschnitte und Stummschaltungen gemeinsam zurück, Wiederholen stellt beides wieder her.
- Ältere Abschnitte klingen danach wie vorher. Eine Spur wird im Pattern nur entstummt, wenn sie jetzt stumm ist, in der Aufnahme aber klang. Dort, wo sie bisher aus diesem Pattern spielte, bekommt sie eine stumme Zeile. FoF schaltet nie eine Spur neu stumm.
- Schaltest du während der Aufnahme den Song ein, endet die Aufnahme ohne Ergebnis.
- Taste im Lauf einschalten: Die Aufnahme beginnt am nächstgelegenen Taktstrich. Ausschalten verwirft sie.
- Ein Patternwechsel genau am Anfang zählt als Startpattern.
- Die Taste hat für VoiceOver einen festen Namen und einen Zustand auf Deutsch und Englisch.

Plug-in-Regler, Nachbesserung Codex 33: Eine Neubindung ohne bekannten Wert schickt keinen alten Wert mehr. Ein verspätet gespielter Wert vor einem Reglerwechsel löst beim Stopp keine zweite Rückgabe aus.

## [1.20.258] — 2026-12-08

Performance aufnehmen (Etappe 7):
- Neben Play gibt es eine runde Aufnahmetaste. Ist sie an und der Song aus, schreibt FoF während der Wiedergabe mit: welche Patterns du umschaltest und welche Spuren du stumm schaltest.
- Beim Stopp hängt FoF das Gespielte als Abschnitte hinten an das Arrangement an und schaltet den Song ein. Das ist ein einziger Undo-Schritt.
- Abschnitte haben die Taktlänge ihres Patterns. Stummschaltungen rasten auf den nächsten Taktstrich. Eine stumme Spur erscheint im Abschnitt als leere Zeile.
- Spuren, die du während der Aufnahme umgeschaltet hast, sind danach im Pattern selbst nicht mehr stumm. Die Stille steht nur noch im Arrangement. Solo wird nicht aufgenommen.
- Ist das Arrangement voll (64 Abschnitte), sagt die Statusleiste, wie viele fehlen.

Plug-in-Regler, Nachbesserung Codex 32: Wird derselbe Regler während der Wiedergabe neu verbunden, etwa nach einem Wechsel der Reglerliste, bleibt eine vorgemerkte Rückgabe für „Song aus“ erhalten und kommt mit dem neuen Wert.

## [1.20.257] — 2026-12-08

Nachbesserung Codex 31 an den Plug-in-Reglern: Beim Stopp bekommt jeder automatisierte Regler genau einmal seinen Wert zurück, und zwar an der Stoppstelle. Das gilt auch, wenn du kurz vorher den Song aus- und wieder eingeschaltet hast. Ein Lauf, der vor dem Stopp noch gar nicht begonnen hatte, löst keine eigene Rückgabe aus. Hat die Kurve vorher auf einen anderen Regler gewechselt, gibt es keine zweite Rückgabe.

## [1.20.256] — 2026-12-08

Nachbesserung Codex 30 (Plug-in-Regler und DAWproject-Export):
- Stoppst du und startest sofort neu, bekommt ein automatisierter Plug-in-Regler seinen Wert trotzdem an der Stoppstelle zurück. Danach folgt der erste Wert des neuen Laufs.
- Die Rückgabe geht immer an den Regler, dem sie gehört, auch wenn die Kurve inzwischen auf einen anderen Regler zeigt.
- Eine laufende Rampe, deren Ende FoF schon kennt, hört an der Stoppstelle auf.
- Eine Rückgabe, die nicht sofort angenommen wird, bleibt auch bei mehrfachem Song aus und an erhalten.
- DAWproject: Hüllkurven gehen nur mit eingeschaltetem Song mit, weil sie auf seiner Zeitachse liegen. Jede Kurve beginnt ausdrücklich am Songanfang.
- DAWproject: Je Regler geht eine Kurve mit. Regler, die eine CC-Spur schreibt, und Kurven eines vorher geladenen anderen Instruments fallen weg.
- DAWproject: Sehr große Regleradressen werden ohne Kennung geschrieben, damit die Datei gültig bleibt. Ist dein Wert unbekannt, steht keiner da.

## [1.20.255] — 2026-12-08

Hüllkurven im DAWproject-Export, Nachbesserung Codex 29:
- Der Export als DAWproject (Cubase, Bitwig, Studio One) nimmt die eingeschalteten Hüllkurven mit: Lautstärke, Panorama und Plug-in-Regler. Plug-in-Regler stehen am Gerät mit ihrer Adresse und deinem Wert. Sends fehlen weiter, weil der Export noch keine Busse kennt.
- Stoppst du kurz bevor der Song ausgeht, springt ein automatisierter Plug-in-Regler an der Stoppstelle auf deinen Wert. Vorher liefen bis zum Songende noch Kurvenwerte.
- Eine Rückgabe, die nicht sofort angenommen wird, geht beim nächsten Song-Start nicht mehr verloren.
- Vor dem Einfrieren bleiben überbrückte Effekte und Regler, die eine CC-Spur schreibt, unberührt.

## [1.20.254] — 2026-12-08

Nachbesserung Automation von Plug-in-Reglern nach Codex-Prüfung 28:
- Schaltest du den Song in derselben Wiedergabe aus, wieder an und erneut aus, kehrt der Regler jedes Mal auf deinen Wert zurück. Vorher blieb er beim zweiten Mal auf dem letzten Kurvenwert.
- Beim Start mit externer Clock geht der erste Kurvenwert nicht mehr verloren.
- Folgt eine neue Wiedergabe direkt auf einen Stopp, endet die alte Kurve zuerst an ihrer Kante.
- Zwei Rückgaben verdrängen sich nicht mehr gegenseitig, auch wenn viele Werte anstehen.
- Werte gehen erst an das Plug-in, wenn alle Befehle des Blocks gelesen sind. Ein später gelesener Schnitt kommt dadurch nie zu spät.
- Das Songende und der Stopp halten ihre Kante zuverlässig, auch wenn zwei Befehle fast gleichzeitig kommen.
- Die normale CC-Ausgabe eines Effekts geht nur noch an die Instanz, für die sie gedacht war.
- Wartet ein Platz noch auf seine Freigabe, zeigt eine neue Kurve „wird verbunden …“ statt „zu viele“.
- Vor dem Einfrieren setzt FoF nur ausgeschaltete Kurven auf deinen Wert zurück, und nur auf Plug-ins, die eingefroren werden.

## [1.20.253] — 2026-12-08

Nachbesserung Automation von Plug-in-Reglern nach Codex-Prüfung 27:
- Wird ein Plug-in neu geladen, nimmt die alte Instanz der neuen keine Befehle oder Werte mehr weg.
- Die Stoppkante bleibt gültig, bis eine neue Sitzung endet. Der Regler kehrt genau dort zurück, auch wenn der Audio-Thread erst später dazu kommt. Beim lokalen Stopp gilt der Zeitpunkt des Tastendrucks, beim Songende der Endpuls.
- Folgen Ausschalten und eine neue Kurve auf demselben Platz schnell aufeinander, spielt der alte Plan bis zu seiner Kante zu Ende.
- Mehrere überfällige Werte werden je Regler zusammengefasst, nicht mehr je Platz. Eine Rückgabe an einen Regler und der erste Wert an einen anderen kommen beide an.
- Eine Rückgabe findet immer Platz, auch wenn die Liste voll ist.
- Abgelehnte Rückgaben beim Ausschalten des Songs werden mit ihrer ursprünglichen Kante wiederholt.
- Kann FoF eine Kurve nicht sofort verbinden, versucht es das nach kurzer Zeit erneut. Bis dahin steht am Kopf „wird verbunden …“.
- Liegen zwei Kurven auf demselben Regler, bleibt die schon verbundene wirksam. Das Bearbeiten der anderen ändert daran nichts.
- Ändert ein Plug-in seine Reglerliste, wird die Kurve neu verbunden.
- Überbrücken eines Plug-ins beendet seine Kurven sofort. Wieder einschalten verbindet sie sofort.
- Wechsel zwischen interner und externer Clock im Lauf setzt die Kurven neu auf.
- Vor dem Einfrieren bekommen eben ausgeschaltete Kurven ihren Handwert, bevor der Klang gesichert wird.
- Wach bleiben nur Instrumente mit wirksamer Kurve.

## [1.20.252] — 2026-12-08

Nachbesserung Automation von Plug-in-Reglern nach Codex-Prüfung 26:
- Der Eingang je Plug-in liest einen Wert vollständig, bevor er den Platz freigibt. Werte verschiedener Regler konnten sich vorher bei vollem Speicher vermischen.
- Wird ein Plug-in neu geladen oder getauscht, bekommt das neue keinen Wert mehr, der für das alte geplant war.
- Jede Kurve behält ihren festen Platz am Plug-in. Das Bearbeiten einer Kurve verschiebt keine andere mehr.
- Schaltest du eine Kurve aus, löschst sie oder übernimmt eine CC-Spur den Regler, endet die Kurve sofort. Der Regler kehrt auf deinen Wert zurück.
- Beim Stopp kehrt der Regler genau an der Stoppkante zurück, auch bei externer Clock. Das erledigt der Audio-Thread selbst, ohne auf das Programm zu warten.
- Gehen Werte verloren, weil zu viele auf einmal anstehen, sendet FoF die Kurve ab dort neu.
- Bei externer Clock folgt die Kurve dem Takt der eingehenden Clock, ohne geschätzte Zwischenzeiten.
- Kommt ein Block zu spät, setzt eine laufende Rampe an ihrem richtigen Zwischenwert fort.
- Nach dem Laden eines Projekts bekommt der Regler deinen Wert, sobald das Plug-in bereit ist. Vorher konnte der zuletzt von der Kurve gespielte Wert hängen bleiben.
- Zur Auswahl stehen nur Regler, deren Wert FoF lesen kann.
- Eine zweite Kurve auf demselben Regler wirkt nicht. Am Kopf steht „CC-Spur oder andere Kurve steuert ihn“. Ein überbrückter Effekt zeigt „Plug-in überbrückt“.
- Ein Instrument mit Kurve geht nicht in den Ruhezustand, solange der Song spielt.
- Einfrieren prüft nur noch Kurven, die wirklich wirken. Überbrückte Effekte und Kurven im Konflikt halten es nicht mehr auf.
- Learn bricht ab, wenn sich die Kurven seines Kanals ändern.
- Regler ohne Gleiten zeigen ihre Kurve als Stufen, ohne Auswahl „Linear“. Plug-in-Kurven zeigen immer „Read“.

## [1.20.251] — 2026-12-08

Automation von Plug-in-Reglern (Etappe 6, Teil 4):
- Im Arrangement bietet das „+“ der Automation je Kanal „Plug-in-Regler …“ an. Du wählst Instrument oder Effekt und suchst den Regler wie bei den CC-Spuren. Die Kurve läuft von 0 bis 100 % des Reglers.
- Die neue Kurve startet beim aktuellen Wert des Reglers. Diesen Wert merkt sich FoF als deinen eigenen. Beim Stopp und am Song-Ende kehrt der Regler dorthin zurück. Der Wert wird im Projekt gespeichert.
- Kann ein Regler nicht gleiten, springt er an den Punkten. Gleiten kann er nur, wenn das Plug-in es erlaubt.
- Steuert schon eine CC-Spur denselben Regler, wirkt die Kurve dort nicht. Die CC-Spur bleibt, und am Kurvenkopf steht „CC-Spur steuert ihn“. Ebenso gekennzeichnet: Plug-in fehlt, eingefroren, zu viele Kurven an einem Plug-in (höchstens 8).
- Ein Kanal mit aktiver Kurve auf einem Plug-in, das beim Einfrieren eingerechnet würde, wird nicht eingefroren. Ein Hinweis nennt den Grund. „Nur Instrument“ blockieren nur Kurven auf dem Instrument.
- „Learn“ an einer CC-Spur lernt keinen Regler, den eine Kurve bewegt.
- Lineare Spuren anlegen: Im Arrangement gibt es oben neben der Lupe ein „+“ für lineare Audio- und MIDI-Spuren. Legst du eine lineare Audiospur in der Step-Ansicht an, wechselt FoF ins Arrangement, wo sie zu sehen ist (vorher blieb sie scheinbar weg).
- Modi für Plug-in-Regler zunächst nur Aus und Read. Touch, Latch und Write folgen, sobald die Griffe am Plug-in-Fenster sauber erkannt werden.

Technik: eigener Eingang je Plug-in (`ParamAutomationInput`) neben Noten und CC-Parametern, Werte mit Hostzeit, in Zeitordnung je Ziel, verspätete zum jüngsten zusammengefasst, Schnittkante bei Einstieg/Sprung/neuer Kurve, Stoppkante von Main mit Handwert. Neuer optionaler Presetschlüssel `hand` in der Hüllkurve (0 … 1); ältere Versionen ignorieren ihn.

## [1.20.250] — 2026-12-08

Nachbesserung Send-Automation nach Codex-Prüfung 25:
- Entfernst du während der Wiedergabe einen Send mit Kurve, plant die Clock bis zum Stopp mit dem bisherigen Vorlauf weiter. Vorher konnten die Zeitstempel im EXT-Betrieb einen Moment zurückspringen.
- Geht die Verbindung einer Send-Kurve verloren, endet ein gehaltener Griff sofort. Der Schreibdurchgang endet genau an diesem Zeitpunkt.
- Eine Send-Kurvenstufe wird nur noch abgebaut, wenn sicher feststeht, dass nichts mehr in sie hineinspielt. Bis dahin behält sie ihren Platz, kein anderer Send bekommt ihn.
- Rückt im Mixer ein Send auf den freien Platz nach, bleibt seine Zeile dieselbe. Ein gehaltener Zug läuft weiter.

## [1.20.249] — 2026-12-08

Nachbesserung Send-Automation nach Codex-Prüfung 24:
- Die Clock plant um die Verzögerung eines Busses mit Send-Kurve weiter voraus. Der erste Kurvenpunkt kommt damit auch bei langen Bus-Effekten rechtzeitig. Das gilt auch für eingefrorene Kanäle und Kanäle mit Aux-Ausgängen.
- Kann die Send-Kurve nicht an den Bus angeschlossen werden, läuft der Send ohne Unterbrechung mit seinem eigenen Pegel weiter. Ein laufender Schreibdurchgang endet dann wie beim Entfernen des Sends.
- Ein Send, der seinen Bus nicht mehr erreicht, behält keine stumme Kurvenstufe mehr.
- Wird ein Kanal gelöscht, entsteht kein zusätzlicher Rückgängig-Schritt für seine Kurve.
- Rückt nach dem Entfernen eines Sends der nächste auf, läuft ein gerade gehaltener Zug an ihm weiter.
- VoiceOver liest am Send-Regler den eigenen Pegel vor, den es verstellt, und den Kurvenwert dazu.

## [1.20.248] — 2026-12-08

Nachbesserung Send-Automation nach Codex-Prüfung 23:
- Send-Kurven sind jetzt tatsächlich zu hören. Vorher kamen ihre Punkte nicht bei der Send-Stufe an, der Send blieb auf seinem eingestellten Pegel.
- Nach dem Laden eines Projekts oder dem Duplizieren eines Kanals wirkt die Send-Kurve auch auf Kanälen mit Effekten sofort.
- Wird während der Wiedergabe ein Send entfernt, ein Bus oder ein Kanal gelöscht, endet ein laufender Schreibdurchgang an dieser Stelle. Er wird bis dahin in die Kurve übernommen, der Zeitraum ohne Send nicht.
- Ein Zug am Send-Regler bleibt bei seinem Bus. Rückt nach dem Entfernen ein anderer Send auf den Platz, verstellt die alte Geste ihn nicht.
- Fällt eine Send-Kurve weg, zeigt der Regler sofort wieder den eigenen Pegel statt eines alten Kurvenwerts.
- Die Send-Kurve kommt um die Latenz des Busses früher, so dass ihre Änderung zur Musik hörbar wird.
- Ein Send-Pegel aus einer Datei wird wie am Regler auf 0 dB begrenzt.
- Der Send-Regler nennt für VoiceOver seinen Bus und Pre/Post und lässt sich mit VoiceOver verstellen.

## [1.20.247] — 2026-12-08

Automation der Sends:
- Im Arrangement bietet „+“ unter „Automation“ jetzt auch die Sends eines Kanals an („Kanal · Send Bus 1“). Die Hüllkurve steuert den Sendpegel samplegenau, mit denselben Modi wie Lautstärke und Panorama (Aus, Read, Touch, Latch, Write).
- Der kleine Send-Regler im Mixer zeigt während der Wiedergabe den Pegel der Hüllkurve und nimmt Griffe wie der Fader auf.
- Pre und Post bleiben erhalten: Ein Pre-Send folgt der Hüllkurve vor dem Fader, ein Post-Send danach.
- Wird ein Send entfernt, bleibt seine Hüllkurve sichtbar, wirkt aber nicht. Ein neuer Send auf denselben Bus nimmt sie wieder auf.

## [1.20.246] — 2026-12-08

Nachbesserung Automation nach Codex-Prüfung 22:
- Ein gehaltener Fader oder Panoramaknopf bleibt über einen Szenenwechsel bei der Automation. Vorher konnte ein Zug genau dort den eigenen Faderwert verstellen.
- Esc während eines Automationsgriffs schreibt keinen fremden Wert mehr als eigenen Faderwert. Ohne Automation setzt Esc den Fader wie bisher zurück. Hat FoF den Griff beendet (Stopp, Moduswechsel, Song aus), verpuffen weitere Bewegungen bis zum Loslassen.
- Einen Punkt setzen oder verschieben, während Latch oder Write schreibt, überschreibt den Durchgang nicht mehr. Beides bleibt erhalten.
- Auch ein kurzer Sprung im Arrangement trennt die geschriebenen Abschnitte. Write → Read → Write am Anfang schreibt nicht mehr rückwirkend.
- Nahe der Punktgrenze dünnt FoF einen Durchgang gröber aus, statt ihn abzulehnen.
- „Aus“ verwirft auch schon geplante Punkte der Kurve; Punkte eines früher belegten Kanals halten einen neuen Start nicht mehr auf.

## [1.20.245] — 2026-12-08

Nachbesserung Automation nach Codex-Prüfung 21:
- Latch und Write schreiben über einen normalen Szenenwechsel durch. Vorher konnte der Durchgang dort vorzeitig enden und der Griff verloren gehen.
- Ein Wechsel des Modus (z. B. Latch → Touch oder Read) beendet die hörbare Übersteuerung auch ohne laufenden Durchgang. Der alte Latch-Wert bleibt nicht mehr stehen. Übernahme des Takes und Moduswechsel sind zusammen ein Undo-Schritt.
- Aus → Song aus → Read lässt keinen alten Kurvenwert im weiterlaufenden Pattern hörbar werden.
- Speichern übernimmt genau einmal je Speichergrenze; das Projekt gilt danach als gespeichert. Am Punktlimit bleibt beim Speichern der ganze Take erhalten (Hinweis in der Statusleiste); er wird beim Stopp noch einmal versucht. Die Rückwegsicherung beim Wiederherstellen einer Version bricht nicht mehr an der eigenen Sicherung ab.
- Abbruch der Speicherfrage, der Dateiauswahl oder einer KI-Übernahme gibt das Schreiben sofort wieder frei.
- Nur Hüllkurven, die beim Start schon in Write standen, beginnen rückwirkend am Laufeinstieg; ein späterer Wechsel auf Write schreibt ab dem Wechsel.
- Esc und Doppelklick beenden einen Griff am Fader oder Panoramaknopf im selben Moment.
- Ein neu eingebauter Automationsschritt übernimmt bereits fällige Punkte, statt sie zu verwerfen.

## [1.20.244] — 2026-12-08

Nachbesserung Automation nach Codex-Prüfung 20:
- ⌘S während eines Schreibdurchgangs behält das bisher Geschriebene (vorher ging es verloren). Der Durchgang schreibt danach nahtlos weiter, und das Projekt gilt nach dem Speichern als gespeichert.
- Write und Latch enden genau an der Stoppkante, auch am Songende. Write ist vom ersten Puls an mit dem Faderwert zu hören und beginnt beim Einstieg mitten im Stück an der richtigen Stelle.
- Ein Sprung im Arrangement beginnt einen neuen geschriebenen Abschnitt, auch ein Sprung um wenige Pulse.
- Moduswechsel (z. B. Latch → Read) übernimmt zuerst den laufenden Durchgang in die Kurve und ist dann ein eigener Undo-Schritt. Ein gehaltener Griff endet beim Wechsel. Undo einer anderen Änderung während eines Durchgangs mit Moduswechsel beendet den Durchgang.
- Nach der Speicherfrage bei Neu, Öffnen, Beenden oder Übernahme eines KI-Projekts beginnt bis zum nächsten Start kein neuer Schreibdurchgang mehr.
- Die Übernahme ersetzt nur den wirklich geschriebenen Bereich. Punkte direkt davor oder dahinter bleiben, langsame Bewegungen werden nicht mehr zu einer Rampe über eine vorherige Ruhephase verschliffen.
- Eine Änderung am Panorama schneidet nicht mehr in eine laufende Lautstärkerampe desselben Kanals.
- Esc beim Ziehen und Schließen des Mixers beenden den Griff genau einmal. Scrollrad, Pfeiltasten und VoiceOver verstellen während der Automation den eigenen Fader- bzw. Panoramawert, nicht den angezeigten.
- Ein Neustart des Audiogeräts behält den laufenden Automationswert.

## [1.20.243] — 2026-12-08

Automation des Panoramas:
- Im Arrangement unter „Automation“ bietet „+“ je Kanal jetzt Lautstärke und Panorama an. Die Panoramaspur ist türkis, oben ist rechts, die gestrichelte Linie ist die Mitte.
- Alle Modi wie bei der Lautstärke: Aus, Read, Touch, Latch, Write. Geschrieben wird mit dem Panoramaknopf im Mixer (greifen und drehen). Der Knopf dreht sich während der Wiedergabe mit der Automation mit.
- Hat ein Kanal eine Hüllkurve für Lautstärke oder Panorama, sitzen beide im Kanal in der Automationsstufe. Das Panorama wirkt dort als Balance: Die Gegenseite wird abgesenkt, wie bei Stereospuren in Logic. Pre-Sends bleiben vor Lautstärke und Panorama.
- Dateischlüssel unverändert (`automation` mit Ziel `pan` war schon vorgesehen).

## [1.20.242] — 2026-12-08

Nachbesserung Automation nach Codex-Prüfung 19:
- Nur ein Griff am Fader (Ziehen) übersteuert und schreibt. Scrollrad, Pfeiltasten und Doppelklick ändern während der Automation den eigenen Faderwert, ohne die Kurve zu stören. Beim bloßen Greifen gilt sofort der gerade gehörte Wert, ohne Sprung. Schließen des Mixers oder Esc beendet den Griff.
- Song aus, Moduswechsel, Ausschalten oder Entfernen der Hüllkurve und ⌘Z beenden einen laufenden Schreibdurchgang. Das bisher Geschriebene wird übernommen; danach schreibt nichts mehr weiter. Song aus und Songende geben auch einen gehaltenen Latch-Wert frei.
- Write beginnt am Einstieg des Laufs und endet genau an der Stoppkante. Sprünge vor und zurück, Cycle und Song-Loop trennen die geschriebenen Abschnitte, übersprungene Takte bleiben unverändert.
- Die Übernahme lässt die alte Kurve außerhalb des geschriebenen Bereichs in Wert und Art unverändert (Haltestufen bleiben Stufen). Stufen im geschriebenen Verlauf bleiben an ihrer Stelle.
- Würde eine Übernahme die Punktgrenze überschreiten, wird sie mit Hinweis abgelehnt.
- Neu, Öffnen, Beenden und Speichern während eines Schreibdurchgangs nehmen das Geschriebene mit; die Speicherfrage sieht es.
- Beim Laden eines Projekts gilt der gespeicherte Aus/Read-Zustand der Hüllkurve (vorher konnte der des vorigen Projekts hängen bleiben).
- Eine Rampe läuft bis an die Cycle-Kante weiter. Die Änderung einer Kurve wirkt nur auf deren Kanal als Schnitt. Rückgabe beim Stopp zeitgleich mit dem Busausgleich. Neustart des Audiogeräts verwirft keine geplanten Punkte mehr. Sehr dichte Kurven belasten den Takt-Thread nicht mehr.
- Mehrere Kanäle, die beim selben Stopp geschrieben haben, sind zusammen ein Undo-Schritt.

## [1.20.241] — 2026-12-08

Automation wie in Logic: Touch, Latch, Write; Nachbesserung nach Codex-Prüfung 18:
- Modus je Hüllkurve im Kopf der Automationsspur: Aus, Read, Touch, Latch, Write. Read spielt die Kurve, Anfassen des Faders übersteuert bis zum Loslassen, ohne zu schreiben. Touch schreibt, solange der Fader gehalten wird, danach gilt wieder die Kurve. Latch schreibt nach dem Loslassen mit dem letzten Wert weiter bis zum Stopp. Write schreibt ab Play bis Stopp den Faderwert. Jeder geschriebene Durchgang ist ein Undo-Schritt; ein Cycle-Rücksprung beginnt einen neuen Abschnitt. Der Handwert des Faders bleibt dabei unverändert.
- Der Fader im Mixer läuft während der Wiedergabe mit der Automation mit.
- Genauer: Bei Cycle, Sprung und Song-Loop beginnt eine Rampe erst an der Kante (vorher bis zu einem Puls zu früh). Song aus, Songende und Stopp geben den Fader auf ihrer hörbaren Kante zurück. Ein schneller Neustart verliert keinen Startpunkt mehr, und ein neu belegter Kanal übernimmt keine alten Punkte.
- Read/Aus schalten ohne Aussetzer (die Lautstärkestufe bleibt eingebaut, solange die Hüllkurve besteht). Eine Hüllkurve, die während der Wiedergabe neu angelegt oder entfernt wird, greift ab dem nächsten Stopp.
- Die Linie der Hüllkurve zeigt den tatsächlich gespielten Verlauf; senkrechtes Ziehen verschiebt einen Punkt nicht mehr zeitlich; beim Ziehen auf einen anderen Punkt gewinnt der gezogene. Dateischlüssel `mode` je Hüllkurve (fehlt = Read).

## [1.20.240] — 2026-12-08

Automation der Lautstärke, Modus Read (Etappe 6):
- Im Arrangement gibt es unter den Spuren den Bereich „Automation“. Über „+“ bekommt ein Kanal (auch Bus oder Aux) eine Lautstärke-Hüllkurve. Klick setzt einen Punkt, Ziehen verschiebt ihn (Raster eine Sechzehntel, mit ⌥ frei), Doppelklick löscht ihn, Rechtsklick wählt „Linear“ oder „Halten“. Jede Geste ist ein Undo-Schritt, auch während der Wiedergabe.
- Read: Während das Arrangement spielt, folgt die Lautstärke des Kanals der Hüllkurve, samplegenau und ohne Knackser (Sprünge und Halte-Stufen werden in höchstens 5 ms übergeblendet). Vor dem ersten Punkt gilt dessen Wert. In der Pattern-Schleife und im Stillstand gilt der Fader; beim Stopp kehrt der Kanal zum Fader zurück. „Aus“ schaltet die Hüllkurve ab, ohne sie zu löschen.
- Pre-Fader-Sends folgen der Hüllkurve nicht (wie der Fader), Post-Sends schon. Stumm und Solo wirken weiter.
- Dateiformat: optionaler Schlüssel `automation` je Kanal. Ältere Versionen öffnen solche Projekte, verlieren die Hüllkurven aber beim Speichern.
- Noch nicht: Panorama, Sends und Plug-in-Parameter; Touch, Latch und Write; der Fader im Mixer bewegt sich noch nicht mit.

## [1.20.239] — 2026-12-08

Nachbesserung Busausgleich nach Codex-Prüfung 17:
- Send setzen und gleich Play drücken spielt schon mit dem neuen Ausgleich (vorher erst nach dem nächsten Stopp).
- Externe Clock: Im Stillstand wird ein neuer Ausgleich nur am Stopp eingesetzt; ein Start vom Master spielt sonst mit dem bisherigen. Der Vorlauf der Clock wird zusammen mit dem Ausgleich gesetzt, der erste Schlag geht nicht verloren.
- Wechsel der Abtastrate (z. B. 48 → 96 kHz) rechnet die Verzögerungen auf die neue Rate um; die Verzögerungsstufe wird im neuen Format angeschlossen.
- Ein aufgetauter Kanal nimmt wieder am Ausgleich teil.
- Scheitert das Einsetzen oder Entfernen der Verzögerungsstufe, wird der direkte Weg wiederhergestellt, bevor etwas abgelöst wird; beim Löschen eines Busses zeigt keine Verbindung mehr auf ihn.
- Eine nicht mehr gebrauchte Verzögerungsstufe bleibt auf null stehen statt nach dem Stopp einen weiteren Aussetzer zu verursachen. Der Bus zeigt „Ausgleich nach Stopp“, sobald sich irgendetwas am Ausgleich geändert hat.

## [1.20.238] — 2026-12-08

Latenzausgleich für Busse (wie Logic):
- Hat ein Effekt auf einem Bus Verzögerung (z. B. ein Hall oder Kompressor mit Vorausschau), kommt sein Signal jetzt gleichzeitig mit dem trockenen Signal der Kanäle an, die auf ihn senden — für Pre- und Post-Fader-Sends. FoF spielt die sendenden Kanäle um die Verzögerung des langsamsten Busses früher und hält ihr trockenes Signal entsprechend zurück; schnellere Busse warten auf den langsamsten. Kanäle ohne Send bleiben unverändert, ebenso Busse, die nichts miteinander zu tun haben.
- Wie in Logic gilt der Ausgleich auch beim Live-Spielen: ein Kanal, der auf einen Bus mit Verzögerung sendet, klingt beim Spielen auf dem Keyboard um diese Verzögerung später.
- Ein neuer Ausgleich wird nur im Stillstand eingesetzt. Ändert man während der Wiedergabe Sends oder Bus-Effekte, bleibt der bisherige Ausgleich bis zum Stopp; der Bus zeigt „Ausgleich nach Stopp“. Beim ersten Send eines Kanals oder beim Entfernen des letzten setzt der Ton kurz aus (der Kanal bekommt bzw. verliert eine Verzögerungsstufe).
- Noch nicht ausgeglichen (am Bus angezeigt): Busse, auf die ein Instrument mit mehreren Ausgängen (Aux) oder ein eingefrorener Kanal sendet, und Fälle über 250 ms Gesamtvorlauf.

## [1.20.237] — 2026-12-08

Automation, Grundbaustein (Etappe 6, noch ohne hörbare Wirkung):
- Neues Datenmodell für Hüllkurven über das Stück: Ziel (Fader, Panorama, Send-Pegel, Plug-in-Parameter), Punkte mit Lage in Song-Pulsen und Wert in der Einheit des Ziels, je Punkt „Linear“ oder „Halten“. Punkte werden beim Setzen und Laden geordnet, auf den Bereich ihres Ziels begrenzt und je Lage eindeutig; fehlerhafte Angaben in einer Datei werden abgelehnt statt still geändert. Wiedergabe, Bedienung und Dateischlüssel folgen nach der Abstimmung 18 (eigene Gain-Stufe je Kanal, gemeinsamer Schreiber für Automation und CC-Spur).

## [1.20.236] — 2026-12-08

Nachbesserung nach Codex-Prüfung 16:
- DAWproject-Import: FoF liest die Datei erst ganz und fragt danach, ob das offene Projekt gespeichert werden soll; ein später fertiger Import überschreibt nichts mehr ungefragt, und von zwei Importen zählt nur der zuletzt begonnene. Clips ohne Längenangabe (Ende über „playStop“), ausgeschaltete Clips und verknüpfte Clips werden richtig gelesen. Nicht darstellbare Taktarten (z. B. 17/8) werden mit Stelle abgelehnt statt still verkürzt. Gleichbleibende Tempo- und Taktpunkte stören nicht mehr. Stumm und Solo von Ordnern gelten für ihre Spuren. Anfang und Ende jedes Clips werden gemeinsam gerundet, kein Ton am Clipende geht verloren. Zu viele Noten werden schon beim Lesen erkannt.
- Wellenformen: Nach dem Kürzen erscheint keine abgeschnittene Spitze mehr am Regionsrand; über Blenden zeigt die Wellenform den Pegel ihrer lautesten Stelle wie beim Abspielen. Eine im Finder ersetzte oder gelöschte Datei wird innerhalb von zwei Sekunden erkannt. Jede fertig gelesene Datei zeichnet nur ihre eigenen Regionen neu; sehr lange Aufnahmen bekommen eine weitere, gröbere Stufe.

## [1.20.235] — 2026-12-08

- DAWproject importieren (Ablage-Menü): Projekte aus Cubase, Bitwig oder Studio One (Format DAWproject) öffnen sich als neues Projekt. Jede MIDI-Spur wird eine lineare MIDI-Spur mit ihren Clips als Regionen an derselben Stelle; Schleifen in Clips, Clip-Anfänge, verschachtelte Clips und Spuren in Ordnern werden ausgerollt. Tempo und Taktart kommen mit, Taktartwechsel werden Abschnitte im Arrangement. Name, Farbe, Stumm und Solo der Spuren bleiben.
- Grenzen dieser ersten Fassung: Ein Projekt mit Tempowechseln wird abgelehnt (die Töne lägen sonst falsch), ebenso ein Taktartwechsel neben dem Taktstrich. Instrumente, Effekte, Audiospuren, Automation und Controller-Kurven kommen noch nicht mit; FoF sagt nach dem Import, was fehlt.

## [1.20.234] — 2026-12-08

Nachbesserung nach Codex-Prüfung 15 (Abschluss Etappe 5):
- Große Plug-in-Latenz (200–250 ms, CHIMERA): Die interne Uhr läuft jetzt weit genug voraus (bis 400 ms statt 200 ms), damit auch mit negativem Spuroffset jeder Anschlag rechtzeitig beim Plug-in ist. Die Warteschlange je Instrument fasst viermal so viele Ereignisse, damit schnelle Spuren auf latenzfreien Kanälen bei langem Vorlauf keine Töne verlieren.
- Region als Zyklus: nur im Stillstand und nicht während einer Aufnahme (sonst konnte ein Ton doppelt klingen bzw. Rückgängig durcheinandergeraten); Rückgängig/Wiederholen ebenso nur im Stillstand. Regionen, die über ihren Abschnitt hinausragen, werden abgewiesen statt Töne zu verlieren. Der neue Zyklus beginnt im Abschnitt immer am Anfang („Ab Clip“), auch wenn der Song „Durchlaufend“ vorgibt. Stumm und Solo der Spur werden übernommen.
- Abschnitt duplizieren übernimmt die Zeilenbelegung einschließlich „Leer“.
- Piano Roll: Quantisieren schiebt keine Note mehr hinter das Regionsende. Das Taktraster frischt sich nach Song-Änderungen auf; ohne Abschnitte gilt 4/4 wie im Arrangement.

## [1.20.233] — 2026-12-07

- Wellenformen auf der linearen Audiospur: Jede Region im Arrangement zeigt ihren Klangverlauf, mit Pegel und Blenden. Beim Kürzen, Verschieben und Blenden folgt die Wellenform sofort. FoF liest jede Datei einmal im Hintergrund und merkt sich eine Zusammenfassung in drei Feinheitsstufen; auch stundenlange Aufnahmen zeichnen dadurch flüssig, und die Wiedergabe wird davon nicht berührt.

## [1.20.232] — 2026-12-07

- Piano Roll mit richtigem Taktraster bei wechselnden Taktarten: Auf einer linearen MIDI-Spur folgen Taktstriche, Taktnummern und Schläge den Abschnitten des Songs (z. B. zwei Takte 4/4, dann drei Takte 7/8), genau wie im Arrangement. Auf einer Spur im Pattern gilt die Taktart ihres eigenen Patterns statt des gerade gewählten. Das Raster (1/4, 1/8 …) beginnt an jedem Taktstrich neu; „1/1“, Quantisieren, neue Noten und die Längenwahl „Takte“ rasten auf die echten Taktstriche.

## [1.20.231] — 2026-12-06

- Region als Zyklus: Rechtsklick auf eine Region der linearen MIDI-Spur → „Als Zyklus ins Arrangement“. Die Region wird zu einer neuen Pattern-MIDI-Spur, die im Abschnitt, an dessen Anfang sie liegt, als Schleife spielt. Ein Schritt Rückgängig. Im selben Menü: Region entfernen.
- Latenzausgleich bis 250 ms statt 100 ms: CHIMERA meldet im Beatbox-Modus 180 ms, damit jeder Schlag mit seinem Anlauf auf dem Raster landet; FoF gleicht das jetzt ganz aus (vorher fehlten 80 ms). Die Clock nach außen läuft entsprechend weiter voraus.

## [1.20.230] — 2026-12-06

- Eigener Rechenkern nach zweiter Prüfung durch Codex: jeder Bruch (Sprung, anderer Puffer, Rechenfehler, Rückstau) legt den Kern sofort still, statt mit unsicherem Plug-in-Zustand weiterzuspielen; der Zeitvertrag für den Einbau ins Mischpult steht fest. Im Mixer noch nicht eingeschaltet.

## [1.20.229] — 2026-12-06

- Eigener Rechenkern nach Prüfung durch Codex überarbeitet: Blöcke werden streng der Reihe nach gerechnet, Sprünge und Wiederholungen spielen nie alten Klang, das Beenden meldet erst Erfolg, wenn das Plug-in wirklich frei ist. Im Mixer noch nicht eingeschaltet.

## [1.20.228] — 2026-12-06

- Eigener Rechenkern für schwere Instrumente, zweite Stufe: robust gegen hängende Plug-ins, Puffergrößenwechsel und Sprünge. Gemessen: vier Instrumente auf eigenen Kernen brauchen je Block so lange wie eines (vorher viermal so lange). Im Mixer noch nicht eingeschaltet.

## [1.20.227] — 2026-12-06

- Die Einstellungen (Zahnrad, ⌘,) sind ein eigenes Fenster: liegen über den Plug-in-Fenstern, lassen sich verschieben und merken sich ihre Lage. Vorher verschwanden sie hinter den Plug-in-Fenstern, der MIDI-Ausgang war dann nicht wählbar.

## [1.20.226] — 2026-12-06

- Das Bearbeiten-Fenster für markierte Steps liegt jetzt über den Plug-in-Fenstern (lag vorher dahinter).
- Vorbereitung für schwere Instrumente auf eigenem Rechenkern (z. B. zwei CHIMERA): der Rechenkern ist gebaut und geprüft, aber noch nicht im Mixer eingeschaltet.

## [1.20.225] — 2026-12-06

- **Transponieren mit zwei Klicks:** Rechtsklick auf den Spurkopf einer Step-Spur ▸ „Alle Steps transponieren“ (oder „Markierte Steps transponieren“) ▸ ±1 Oktave, ±7, ±5, ±2, ±1 Halbtöne. Ohne Markierung wandert auch ein fester Ton der Spur mit. Ein Schritt mit ⌘Z zurück.
- **Bearbeiten-Fenster** (⌘I, Rechtsklick auf markierte Steps) ist jetzt ein eigenes Fenster: kommt nach vorn wie die Einstellungen, lässt sich verschieben und merkt sich seine Lage. Neu darin: +OKT/−OKT neben dem Transponier-Knopf.
- **Clip ausrollen:** im Arrangement einen Clip anklicken ▸ „Auf lineare MIDI-Spur ausrollen“. Genau die Noten, die der Clip dort spielt (Zufall einmal festgelegt), landen als Region auf einer linearen MIDI-Spur mit demselben Ausgang; der Clip wird leer. Ein Schritt mit ⌘Z zurück.
- Aufnahme auf lineare Spuren: Wiederholen nach einer Aufnahme mit Positionieren bringt die Aufnahmen einzeln zurück; eine zweite über den Taktstrich gehaltene Note klingt voll; die Piano Roll zeigt ohne Song keine Position mehr.

## [1.20.224] — 2026-12-06

- Aufnahme auf lineare MIDI-Spuren, Nachbesserung: eine über den Taktstrich gehaltene Note klingt in voller Länge (gilt für alle MIDI-Aufnahmen); Positionieren auf den nächsten Takt beginnt eine eigene Aufnahme; Aufnahme mit Positionieren hängt nicht mehr; Taste R schaltet die Aufnahme der linearen Spur im Fokus; Verschieben einer Region während einer Aufnahme geht nicht mehr verloren.
- Lineare Spuren: Änderungen kurz vor einem Start der externen Clock gelten sicher; Song aus und sofort wieder an spielt erst ab dem neuen Einstieg; Solo einer stummen Spur wirkt im Export wie beim Abspielen; die Position in der Piano Roll folgt Tempowechseln und verschwindet, wenn der Song aus ist.

## [1.20.223] — 2026-12-06

- Lineare MIDI-Spuren, zweite Nachbesserung: Solo auf einer linearen Spur wirkt erst, wenn der Song tatsächlich läuft — das Pattern davor bleibt hörbar; Song aus und gleich wieder an spielt die linearen Spuren erst ab dem neuen Einstieg; nach dem Löschen eines Kanals im Stillstand startet die externe Clock mit dem richtigen Stand; der Export behandelt Solo für alle Spuren gleich; die Piano Roll zeigt die Position genau dort, wo die Wiedergabe gerade ist.

## [1.20.222] — 2026-12-06

- **Aufnahme auf lineare MIDI-Spuren** (Etappe 5b): die Taste R im Spurkopf schaltet die Aufnahme ein, das Keyboard spielt dann diese Spur. Was du spielst, während der Song läuft, landet an seiner Stelle im Stück — auch ab einer Startposition mitten im Song. Jeder Durchgang (nach Positionieren, im Cycle, bei der Schleife) wird eine eigene Aufnahme mit eigenem Rückgängig-Schritt.

## [1.20.221] — 2026-12-06

- Lineare MIDI-Spuren nachgebessert (Codex-Prüfung): ein Instrument, das nur eine lineare Spur spielt, schläft nicht mehr ein; Änderungen im Stillstand gelten bei externer Clock schon beim ersten Takt; Solo auf einer linearen Spur macht ohne Song nicht mehr alles stumm; Song aus wirkt sofort; ein Einfrieren, während dessen eine lineare Spur dazukommt, wird nicht eingesetzt; der Export folgt Solo je Abschnitt und gibt eingefrorene Ziele mit aus; Rückgängig wartet, bis eine Geste in der Piano Roll fertig ist; die Piano Roll schließt, wenn ihre Spur entfernt wird, und zeigt die Wiedergabeposition; neue Regionen sind über Menü und Doppelklick gleich lang; lange Stücke in großen Taktarten sind ganz erreichbar.

## [1.20.220] — 2026-12-06

- **Lineare MIDI-Spuren** (Etappe 5, erster Teil): „+“ ▸ „Lineare MIDI-Spur“ legt eine MIDI-Spur über das ganze Stück an. Ihre Regionen liegen an fester Stelle im Arrangement, nicht in einer Schleife. Doppelklick in die Zeile legt eine Region von vier Takten an, Ziehen verschiebt sie (⌥ ohne Raster), die rechte Kante ändert die Länge, Doppelklick auf die Region öffnet die Piano Roll, ⌫ entfernt sie. Rechtsklick auf den Spurkopf wählt den Ausgang (Instrument oder externes MIDI mit Kanal), legt eine Region an, benennt um oder entfernt die Spur; M und S schalten Stumm und Solo. Die Spuren spielen, wenn der Song läuft, auch nach Positionieren, im Cycle und in der Schleife. Sie werden im Projekt gespeichert (ältere FoF-Versionen öffnen das Projekt ohne sie) und gehen in den Logic- und den DAWproject-Export ein. Einen Kanal, den eine lineare Spur spielt, kann man vorerst nicht einfrieren. Aufnahme auf die lineare Spur folgt.

## [1.20.219] — 2026-12-06

- DAWproject-Export, zweite Nachbesserung: Patterns nur mit Reglerbewegungen kommen jetzt wirklich mit; gleiche Töne zeitversetzter Spuren auf demselben Ausgang enden wie beim Abspielen (gilt auch für den Logic-Export); Solo auf einem Bus oder einer Audiospur wird als Stumm der übrigen Kanäle übertragen; zwei kurz nacheinander gestartete Exporte schreiben in der Reihenfolge, in der sie bestätigt wurden.

## [1.20.218] — 2026-12-06

- DAWproject-Export nachgebessert (Codex-Prüfung): Spuren, die je Abschnitt woandershin spielen, landen auf dem richtigen Kanal; Loop- und Aux-Kanäle erscheinen nicht mehr als leere Notenspuren; gleiche Töne mehrerer Spuren auf demselben Instrument enden wie beim Abspielen; sehr kurze Noten haben die Mindestlänge der Wiedergabe; Patterns nur mit Reglerbewegungen kommen mit; Solo und Summenpegel werden übernommen; ungewöhnliche Zeichen in Namen machen die Datei nicht mehr unlesbar; eine vorhandene Datei bleibt bei einem Fehler erhalten; der Export läuft im Hintergrund, FoF bleibt bedienbar. CC-Spuren auf Plug-in-Regler werden vorerst nicht übertragen.

## [1.20.217] — 2026-12-06

- **Export als DAWproject** (Menü Datei): eine `.dawproject`-Datei für Cubase (ab 14), Bitwig und Studio One mit allen Noten, wie FoF sie spielen würde, je Instrumentenkanal einer Spur mit Instrument und Effekten samt Einstellungen, Fader, Panorama und Stumm, CC-Spuren als Controller-Kurven, Tempo, Taktart(-wechseln) und den Abschnitten als Marker. Cubase lädt keine AU-Plug-ins; dort kommen Noten, Spuren und Mischung an, die Geräte erscheinen als fehlend. Audio-Loops, lineare Audiospuren und Busse folgen später, ebenso der Import.
- „Clip ausrollen“ und „Region als Zyklus“ kommen mit den linearen MIDI-Spuren (Etappe 5), weil sie diese brauchen.

## [1.20.216] — 2026-12-06

Abschluss Etappe 4a nach Codex-Prüfung 9zm.

- **Externe Clock:** Eine wartende eingefrorene Aufnahme wird erst eine halbe Sekunde nach dem Stopp eingesetzt. Startet der MIDI-Master direkt nach dem Stopp neu, beginnt FoF dadurch pünktlich mit dem ersten Puls.

## [1.20.215] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zl.

- **Einfrieren beim Stopp:** Die wartende Aufnahme wird erst eingesetzt, wenn der Stopp hörbar vollzogen ist (Hallfahnen klingen live aus), und so, dass kein Neustart dazwischenkommt — auch nicht vom externen MIDI-Master. Beim Beenden wird nichts mehr umgeschaltet.

## [1.20.214] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zk.

- **Einfrieren während der Wiedergabe:** Die Aufnahme wird im Hintergrund fertig gerechnet und erst beim nächsten Stopp eingesetzt (wie in Logic); bis dahin spielt der Kanal live weiter, die Statusleiste sagt das. Beim Umschalten im Lauf gingen sonst Töne verloren, die schon unterwegs zum Instrument waren.

## [1.20.213] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zj.

- **Eingefrorene Kanäle:** Beim Wechsel zwischen zwei eingefrorenen Abschnitten bleibt das Ende des alten Abschnitts bis zur Taktgrenze voll hörbar (vorher fehlten bei vorgezogenen Spuren die letzten Millisekunden). Beim Einfrieren während der Wiedergabe gehen die Töne, die schon unterwegs zum Instrument waren, nicht mehr verloren — die Aufnahme übernimmt sie.
- Festgelegt wie in Logic: Ein eingefrorener Kanal ist Audio. Startet man mitten in der Schleife, klingt, was die Aufnahme dort enthält, auch ein schon gehaltener Ton. Gewürfelte Spuren wiederholen eingefroren ihren gerechneten Durchlauf.

## [1.20.212] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zi.

- **Eingefrorene Kanäle:** Beim Wechsel zwischen zwei eingefrorenen Patterns mit Vorlauf setzt die neue Aufnahme nicht mehr kurz aus. Beim Sprung in einen stummen Abschnitt endet die vorige Aufnahme auch bei gleichem Pattern und voller Warteschlange. CC-Automation zählt bei der Lage mit; leere Spuren verlängern die eingefrorene Schleife nicht mehr und verhindern das Einfrieren nicht. Nach einem gerade vollzogenen Szenenwechsel wird freier Spurplatz richtig erkannt.

## [1.20.211] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zh.

- **Eingefrorene Kanäle:** Ist im laufenden Song kein Spurplatz frei, bleibt der Kanal von vornherein live (mit Hinweis), statt kurz einzufrieren. Beim Sprung in einen Abschnitt, dessen Aufnahme per Solo stumm ist, klingt die vorige Aufnahme nicht weiter. Leere Spuren eines eingefrorenen Kanals stören die Lage nicht mehr.

## [1.20.210] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zg.

- **Eingefrorene Kanäle:** Im Pattern ohne eingefrorene Aufnahme klingt der Rest der vorigen Aufnahme nicht mehr nach. Stumme oder nicht-solo Spuren eines eingefrorenen Kanals stören die Lage nicht mehr. Ist im laufenden Song kein Spurplatz frei, taut der Kanal mit Hinweis auf, statt stumm zu bleiben. Ein später neu angelegter Kanal auf demselben Platz wird nicht mehr versehentlich aufgetaut.

## [1.20.209] — 2026-12-06

Umbau nach Codex-Prüfung 9zf.

- **Eingefrorene Kanäle folgen ihren Spuren:** Die eingefrorene Aufnahme richtet sich jetzt bei jedem Puls nach der Lage, in der ihre Spuren tatsächlich laufen, statt sie vorauszuberechnen. Sie bleibt dadurch auch nach Änderungen am Song während der Wiedergabe, nach Rückgängig, bei externer Clock und beim Auftauen im Takt. Die Sperre aus 1.20.208 („erst nach dem nächsten Start einfrieren“) entfällt.
- Laufen die Spuren eines eingefrorenen Kanals in verschiedener Lage, taut der Kanal mit Hinweis auf und spielt live.
- Eingefrorene Spuren laufen immer stumm mit (Lauflichter); bei 128 Spuren im Pattern bleibt deshalb kein Platz für eine eingefrorene Aufnahme.
- **Positionieren mit externer Clock:** Ein Klick ins Lineal im Stillstand gilt jetzt auch für den nächsten Start vom MIDI-Master.

## [1.20.208] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9ze.

- **Einfrieren nach einer Song-Änderung während der Wiedergabe:** Wurde der Song (Phase, Szenen, Zellen) während der Wiedergabe geändert, friert FoF erst nach dem nächsten Start ein und sagt das in der Statusleiste. Die laufenden Spuren spielen bis dahin in ihrer bisherigen Lage weiter, eine jetzt eingesetzte Aufnahme könnte daneben liegen.
- **Modus „Nur Instrument“** wird erst gespeichert, wenn das Einfrieren vollständig gelungen ist.

## [1.20.207] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zd.

- **Einfrieren während der Wiedergabe:** Die neue Aufnahme übernimmt die Lage ihrer laufenden Spur und bleibt auch nach einer Phasenänderung im Takt.
- **Abgelehntes Einfrieren:** Die Einstellung „Nur Instrument“ wird erst gespeichert, wenn das Einfrieren gelingt. Die Spurgrenze wird schon vor dem Rechnen geprüft.

## [1.20.206] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zc.

- **Eingefrorene Kanäle im Arrangement:** Die eingefrorene Aufnahme läuft über Abschnittsgrenzen genauso weiter wie ihre Spuren — kein kurzes Doppeltklingen mehr auf der Grenze, kein Versatz nach einer Phasenänderung während der Wiedergabe. Verschieben von Spuren kann keine Solo-Spur mehr verdrängen. Ein abgelehntes Einfrieren ändert das Projekt in keinem Fall.

## [1.20.205] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9zb.

- **Eingefrorene Kanäle im Arrangement:** Die eingefrorene Aufnahme folgt jetzt der Clip-Phase ihrer Spuren. Sie stimmt dadurch auch, wenn man mitten im Stück startet oder ein Cycle zurückspringt, und der Kanal kann öfter eingefroren bleiben. Mehrere eingefrorene Kanäle an der Spurgrenze verdrängen keine Solo-Spur mehr. Ein abgelehntes Einfrieren markiert das Projekt nicht mehr als geändert.

## [1.20.204] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9za.

- **Einfrieren im Arrangement:** Ein Kanal bleibt auch dann live, wenn seine Spuren in einem Abschnitt an einer anderen Stelle ihres Zyklus stehen als die eingefrorene Aufnahme, oder wenn der Abschnitt mit der Aufnahme zu viele Spuren hätte. „Nur Instrument einfrieren“ wird mit der richtigen Einstellung geprüft. Ändert sich das Arrangement während des Rechnens, wird die Aufnahme nicht eingesetzt.
- **Export:** kein vorgezogener Anschlag mehr beim Taktartwechsel; stumme Spuren verändern den Zufall anderer Spuren nicht mehr.
- **Patternwechsel „Ende Spur 1“:** stimmt auch im Moment des Umschaltens auf „FEST“.

## [1.20.203] — 2026-12-06

- **Eingefrorene Kanäle im Arrangement:** Spielt ein Abschnitt auf einem eingefrorenen Kanal andere Spuren als sein Pattern (eine Zeile aus einem anderen Pattern oder stumm gesetzt), passt die eingefrorene Aufnahme dort nicht. Der Kanal taut dann auf und spielt live; die Statusleiste nennt den Abschnitt. Einfrieren wird in diesem Fall mit demselben Hinweis abgelehnt.

## [1.20.202] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9z (feste Würfelart).

- **Export:** Der Logic-Export rechnet Steps jetzt Puls für Puls genau wie die Wiedergabe. Auch in sehr langen Clips fehlt kein Anschlag mehr.
- **Einfrieren:** Ein vorgezogener Step bekommt bei fester Zufallsrichtung genug Vorlauf und behält seine volle Länge.
- **Umschalten im Lauf:** Wer während der Wiedergabe auf „FEST“ schaltet, hört ab sofort genau die feste Folge.

## [1.20.201] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9y (feste Würfelart).

- **Export:** Eine MIDI-Spur, die erst in einem späteren Abschnitt einsetzt, bekommt im Logic-Export keine Noten mehr davor.
- **Grenzen:** Abspielen, Einstieg mitten im Stück und Export entscheiden bei sehr ungeraden Steplängen gleich, in welchem Abschnitt ein Step liegt.
- **Patternwechsel „Ende Spur 1“:** Bei fester Zufallsrichtung mit Gruppen wechselt das Pattern am richtigen Rücksprung.

## [1.20.200] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9x (feste Würfelart).

- **Logic-Export im Arrangement:** Der Export spielt jetzt je Abschnitt genau die Spuren, die dort klingen, auch eine Zeile aus einem anderen Pattern oder eine stumm gesetzte, und berücksichtigt die Clip-Phase (Ab Clip, Durchlaufend, Fortsetzen). Feste Spuren klingen im Export wie beim Abspielen.
- **Zufallsrichtung mit Gruppen:** Bei „FEST“ bleibt der Rhythmus der Gruppen (z. B. 3/8–4/8), nur welcher Step dort klingt, wird gewürfelt. Dadurch stimmt jeder Einstieg mitten im Stück genau.
- **Gebrochene Steplängen:** Der Einstieg mitten im Zyklus trifft die richtige Stelle auch bei sehr ungeraden Längen.
- **Abschnittsende im Export:** kein zusätzlicher Step mehr genau an der Grenze zum nächsten Abschnitt.
- **CC-Spuren:** In Zufallsrichtung gibt es neben der Richtungswahl den Schalter „LEB./FEST“, Rechtsklick „Neu würfeln“.
- Der Rückgängig-Eintrag heißt auf Deutsch „Würfelart“.

## [1.20.199] — 2026-12-06

Feste Würfelart (Etappe 4, erster Teil).

- **Würfelart je Spur:** Im FEEL-Fenster einer Spur gibt es jetzt „LEBENDIG“ (wie bisher: jedes Abspielen neu gewürfelt) und „FEST“. Bei „FEST“ klingen Zufallsrichtung, Wahrscheinlichkeit und Humanize an derselben Stelle immer gleich, auch nach einem Sprung im Arrangement und beim nächsten Start. Jeder Durchlauf ist trotzdem anders gewürfelt.
- **Neu würfeln:** wechselt bei „FEST“ das Ergebnis; lässt sich rückgängig machen.
- **Export:** Der Logic-Export einer Spur mit „FEST“ enthält genau die Noten, die beim Abspielen klingen.
- **Dateiformat:** neuer optionaler Schlüssel `dice` je Spur. Ältere Versionen ignorieren ihn und spielen lebendig.

## [1.20.198] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9w.

- **Anzeige und VoiceOver:** Sehr kurze Blenden werden mit Nachkommastellen genannt (z. B. „0.33 ms“), eine stumme Region heißt „stumm“, sehr leise Pegel werden genau angezeigt.

## [1.20.197] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9v.

- **Pegel:** Eine Region mit umgekehrter Polarität (negativer Pegel aus älteren Projekten) zeigt ihren Pegel richtig an (mit „Ø“), und „+1 dB“/„−1 dB“ bleiben in den Grenzen. Bei stummer Region (Pegel 0) führt „+1 dB“ auf −60 dB.
- **Kürzen:** Wird eine Region beim Kürzen schmal, verschwinden die Blendgriffe, statt übereinanderzuliegen.
- **VoiceOver:** Eine Region nennt ihre Ein- und Ausblendung in Millisekunden und ihren Pegel.

## [1.20.196] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9u (Blenden und Pegel).

- **Überdeckung:** Liegt eine andere Region über einem Teil einer Region mit Blenden, bleiben deren Blenden an Anfang und Ende der ganzen Region; die freien Teile spielen in voller Lautstärke.
- **Griffe:** Die beiden Blendgriffe bleiben jeder in seiner Hälfte der Region und lassen sich immer getrennt greifen.
- **Kürzen:** Die Vorschau zeigt beim Kürzen schon die Blenden, die danach gespeichert werden.
- **Pegel:** Ein aus einer Datei geladener Pegel außerhalb von −60 … +12 dB bleibt erhalten; „+1 dB“ macht nie leiser, „−1 dB“ nie lauter.
- **Tastatur und VoiceOver:** „Einblendung länger/kürzer“ und „Ausblendung länger/kürzer“ (je eine Sechzehntel) im Rechtsklickmenü und als VoiceOver-Aktionen.

## [1.20.195] — 2026-12-06

Blenden und Pegel für Regionen der linearen Audiospur (Etappe 3b-4).

- **Ein- und Ausblenden:** An den oberen Ecken einer Region sitzt je ein kleiner Griff. Ziehen nach innen blendet ein bzw. aus; die Blende ist als abgedunkeltes Dreieck zu sehen. „Blenden entfernen“ im Rechtsklickmenü setzt beide zurück.
- **Pegel:** Im Rechtsklickmenü „Pegel +1 dB“, „Pegel −1 dB“ und „Pegel 0 dB“; ein geänderter Pegel steht neben dem Namen.
- Alles ist ein Rückgängig-Schritt. Wird eine Region gekürzt, passen sich die Blenden an.
- **Dateiformat:** neue optionale Schlüssel `fadeIn` und `fadeOut` je Region (in Frames). Ältere Versionen öffnen solche Projekte weiter und spielen die Regionen ohne Blenden.

## [1.20.194] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9s.

- **Externe Clock:** Treffen Songende und externer Stopp zusammen, bleibt kein Audioblock mehr unnötig still; die letzten gültigen Frames werden gespielt und aufgenommen.

## [1.20.193] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9r.

- **Externe Clock:** Letzte Lücke in der Reihenfolge geschlossen, in der Wiedergabe und Aufnahme den Endpunkt eines externen Stopps prüfen.

## [1.20.192] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9q.

- **Externe Clock:** Der Endpunkt eines externen Stopps bleibt auch dann durchgehend gültig, wenn gleichzeitig auf Stopp geklickt wird oder genau in diesem Moment ein neuer Takt beginnt.

## [1.20.191] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9p.

- **Externe Clock:** Der Endpunkt eines externen Stopps gilt für die linearen Spuren in dem Augenblick, in dem der Stopp wirksam wird — Wiedergabe und Aufnahme lesen ihn selbst aus dem Transportzustand.

## [1.20.190] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9o.

- **Externe Clock:** Auch wenn ein externer Stopp genau zwischen zwei Prüfschritten beim Start des ersten Takts eintrifft, enden lineare Wiedergabe und Aufnahme an seinem Zeitpunkt.
- **Tests:** Bei einer wiederholten Lastmessung enthält der Bericht beide Messungen.

## [1.20.189] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9n.

- **Externe Clock:** Ob ein Stopp von außen kam, steht jetzt im Transportzustand selbst. Lineare Wiedergabe und Aufnahme enden dadurch immer am Zeitpunkt des externen Stopps — auch wenn gleichzeitig auf Stopp geklickt wird oder der Stopp genau beim ersten Takt eintrifft.
- **Tests:** Die Lastmessung der Loop-Spuren wiederholt sich nur im unoptimierten Build; beide Messungen bleiben im Bericht sichtbar.

## [1.20.188] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9m.

- **Externe Clock:** Nur ein tatsächlich wirksamer externer Stopp setzt den Endpunkt der linearen Spuren; ein Stopp, den ein eigener Stopp überholt hat, bleibt ohne Wirkung. Ein gerade gesetzter Endpunkt gilt auch für den ersten Block der Wiedergabe.
- **Regionen kürzen:** Beim Loslassen wird mit genau der Dateilänge gerechnet, die auch geprüft wird.
- **Wiedergabe:** Die in 1.20.187 eingeführte Eintrittssperre des Wiedergabeknotens ist wieder entfernt; sie konnte im seltenen Fall einen zusätzlichen stillen Block erzeugen.

## [1.20.187] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9l.

- **Externe Clock:** Ein Stopp, der genau beim Start der Wiedergabe eintrifft, beendet lineare Wiedergabe und Aufnahme an seinem Zeitpunkt, auch bevor das Programm den Stopp nachbereitet.
- **Regionen kürzen:** Beim Loslassen wird die Audiodatei erneut gelesen; ein Austausch während des Ziehens führt zur richtigen Länge.
- **Stabilität:** Der Wiedergabeknoten der linearen Spur verträgt einen gleichzeitigen zweiten Aufruf beim Umbau der Audioverbindungen.

## [1.20.186] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9k.

- **Externe Clock:** Der Endpunkt eines externen Stopps gehört fest zu der Wiedergabe, die er beendet — auch wenn zwischen Eintreffen und Wirkung ein Neustart liegt.
- **Regionen kürzen:** Die Länge der Audiodatei wird zu Beginn jedes Ziehens frisch gelesen; Vorschau und Ergebnis stimmen auch nach einem Austausch der Datei überein.

## [1.20.185] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9j.

- **Regionen kürzen:** Wird eine Region beim Ziehen schmaler als die Grenze für Kantengriffe, bleibt der benutzte Griff bis zum Loslassen erhalten. Beim Loslassen wird die tatsächliche Länge der Audiodatei frisch gelesen.
- **Externe Clock:** Ein verspäteter Stopp trifft keine spätere Wiedergabe, auch nicht nach mehreren Neustarts; ein zweiter Stopp kurz hinter dem ersten verschiebt dessen Endpunkt nicht.
- **„Neu“ während einer Aufnahme:** Wird inzwischen ein anderes Projekt geöffnet, ersetzt das wartende „Neu“ es nicht mehr.
- **Tempo:** Auch eine Tempoänderung, die nur die interne Zeitrechnung berührt, beginnt eine neue Fassung der Spur.

## [1.20.184] — 2026-12-06

Nachbesserung nach Codex-Prüfung 9i (Regionen bearbeiten, externe Clock, Projektwechsel).

- **Regionen bearbeiten:** Ein abgebrochenes Ziehen springt zurück und gibt Rückgängig wieder frei. Wird während des Ziehens ein anderes Projekt oder eine Version geladen, ändert das Loslassen nichts. Sehr kurze Regionen lassen sich verschieben; zum Kürzen heranzoomen. ← und → gehen zum nächsten Rasterpunkt in diese Richtung. Eine am selben Ort ersetzte Audiodatei wird mit ihrer neuen Länge berücksichtigt.
- **Externe Clock:** Ein verspäteter Stopp trifft die nächste Wiedergabe auch nicht für einen Augenblick; ein Stopp, der genau beim Start eintrifft, endet am richtigen Zeitpunkt.
- **Projektwechsel während einer Aufnahme:** Laden, Neu, Assistent und Beenden prüfen selbst, ob eine nicht bestätigte Aufnahme läuft — auch wenn sie erst im Dateidialog begann. Version wiederherstellen gilt für das Projekt, in dem sie angestoßen wurde.
- **Tempo:** Auch zwei Tempi, die sich nur minimal unterscheiden, werden nie verwechselt.

## [1.20.183] — 2026-12-06

Regionen der linearen Audiospur bearbeiten; Nachbesserung nach Codex-Prüfung 9h.

- **Verschieben und Kürzen:** Regionen im Arrangement lassen sich ziehen (rastet auf Sechzehntel, mit ⌥ frei) und an der linken oder rechten Kante kürzen oder wieder verlängern, höchstens bis zum Ende der Datei. Klick wählt eine Region aus; ⌫ entfernt sie, ← und → verschieben sie um eine Sechzehntel. Dasselbe im Kontextmenü und für VoiceOver. Jede Bearbeitung ist ein Rückgängig-Schritt nur für diese Region; andere Regionen und die Eingangswahl bleiben unberührt.
- **Wiedergabe beim Bearbeiten:** Ändern von Regionen bei gleichem Tempo unterbricht die laufende Wiedergabe nicht mehr.
- **Reihenfolge der Aufnahmen:** Ein Take wird nie mehr hinter einem später begonnenen eingesetzt.
- **Version wiederherstellen:** Ändert sich das Projekt während des Sicherns (auch durch eine eben fertige Aufnahme), wird nichts ersetzt und FoF sagt es.
- **„Trotzdem fortfahren“** gilt einheitlich für Öffnen, Neu, Version und Beenden: der bestätigte offene Take hält nicht mehr auf, eine danach begonnene Aufnahme schon.
- **Externe Clock:** Ein Stopp von außen trifft nie die nächste Wiedergabe, auch wenn FoF dazwischen die Quelle wechselt.
- **Tempo:** Zwei Tempi, die sich nur in der Länge eines Pulses in Frames unterscheiden, werden nicht mehr verwechselt.
- **Eingang:** Ist die Spur scharf und der Eingang als gestoppt gemeldet, startet FoF ihn wieder.

## [1.20.182] — 2026-12-06

Lineare Audiospur nach Codex-Prüfung 9g.

- **Aufnahmen:** Jede Aufnahmedatei wird sofort nach dem Ende geschlossen; eine hängende Datei blockiert keine anderen Spuren mehr. Takes erscheinen lückenlos in der Reihenfolge, in der sie begonnen wurden.
- **Version wiederherstellen und Beenden:** Beginnt während der Sicherung bzw. des Speicherns eine neue Aufnahme, ersetzt bzw. beendet FoF nichts. Das Versionsfenster bleibt nicht mehr hängen, wenn schon ein Abschluss läuft.
- **Externe Clock:** Ein abgewiesener Stopp von außen beeinflusst die laufende lineare Spur nicht mehr.
- **Tempo:** Auch eine Tempoänderung, die nur die Länge eines Pulses in Frames ändert, gilt als neue Fassung — in Wiedergabe und Aufnahme.
- **Eingang:** Ein stehengebliebener Eingang wird auch bei scharfer Spur vor der ersten Aufnahme erkannt.
- **Sicherheit beim Abbau:** Lässt sich die Audio-Engine nicht nachweislich anhalten, gibt FoF keinen Speicher frei, den sie noch benutzen könnte.
- **Diagnose:** auch stille Blöcke ohne Zeitstempel in der Wiedergabe.

## [1.20.181] — 2026-12-06

Lineare Audiospur nach Codex-Prüfung 9f.

- **Projektwechsel auf allen Wegen:** Auch „Zuletzt geöffnet“, das Wiederherstellen einer Version und der KI-Assistent warten auf eine laufende Aufnahme bzw. lehnen den Wechsel ab, bis sie beendet ist. „Zuletzt geöffnet“ fragt jetzt auch bei ungesicherten Änderungen nach, wie ⌘O.
- **Reihenfolge der Aufnahmen:** Ein Take erscheint erst, wenn alle früher begonnenen fertig sind; nachgereichte Takes laufen in dieselbe Reihenfolge. Ein klemmender Dateischluss hält die anderen nicht mehr auf.
- **Eingang:** Nach dem Entschärfen bleibt der Audioeingang nicht mehr an, nur weil noch eine Datei geschrieben wird. Auch bei scharfer Spur erkennt FoF einen stehengebliebenen Eingang. Ein Wechsel des Eingangs gilt sicher für den nächsten Take.
- **Tempo:** Auch bei einem winzigen Tempowechsel klingt kein Stück der alten Fassung nach.
- **Externe Clock:** Die Stoppkante steht fest, bevor FoF den Stopp weiterverarbeitet.
- **Diagnose:** auch Lesefehler, Ratenkonflikte und Blöcke ohne Zeitstempel.

## [1.20.180] — 2026-12-06

Lineare Audiospur nach Codex-Prüfung 9e.

- **Aufnahme im richtigen Projekt und in der richtigen Reihenfolge:** Auch ein Take, der beim Wiedereinsetzen einer Spur nachgereicht wird, landet nie in einem inzwischen geladenen anderen Projekt. Takes verschiedener Spuren erscheinen in der Reihenfolge, in der sie aufgenommen wurden.
- **Eingang:** Ein Take nimmt immer den Eingang auf, der beim Vorbereiten seiner Datei eingestellt war — nie kurz den vorherigen. Steht der Audioeingang still, ohne einen Fehler zu melden, startet FoF ihn neu und schließt den Take ab.
- **Tempo:** Passt keine Fassung der Regionen zum aktuellen Tempo, bleibt die Spur kurz still, statt eine Fassung in anderem Tempo zu spielen. Bei gleichbleibendem Tempo wird eine Aufnahme nicht mehr grundlos geteilt.
- **Externe Clock:** Ein Stopp von außen beendet die lineare Spur auf dem Zeitpunkt des Befehls, auch wenn FoF den Stopp schneller verarbeitet.
- **Öffnen, Neu, Beenden, Rückgängig:** FoF schließt eine laufende Aufnahme vorher ab, damit die Frage nach dem Speichern die neue Region kennt. Gelingt das nicht rechtzeitig, fragt FoF einmal nach. Rückgängig wartet, bis ein Take geschrieben ist.
- **Regionen:** Rückgängig einer Region lässt die Eingangswahl der Spur in Ruhe; doppelte Regionskennungen aus einer Datei werden beim Laden eindeutig.
- **Diagnose:** Verluste der linearen Spur nach Ursache im Diagnoseprotokoll.

## [1.20.179] — 2026-12-06

Lineare Audiospur nach Codex-Prüfung 9d: Lebenslauf der Takes, Tempo, externe Clock.

- **Takes gehören zu ihrer Aufnahme:** Eine vorbereitete Aufnahmedatei wird nur von der Scharfschaltung benutzt, für die sie geöffnet wurde — nie von einer späteren oder einer anderen Spur. Ein Take, der nach dem Laden eines anderen Projekts fertig wird, landet nicht mehr im neuen Projekt (die Datei bleibt im Ordner). Takes erscheinen immer in der Reihenfolge, in der sie aufgenommen wurden, auch wenn die Spur zwischendurch einen anderen Platz bekommt.
- **Beenden während der Aufnahme:** FoF schließt zuerst alle Takes ab und fragt danach wie gewohnt nach dem Speichern — keine halb geschriebene Aufnahme mehr ohne Region.
- **Audioeingang fällt aus:** Offene Takes werden sauber abgeschlossen, auch wenn der Eingang sofort neu startet oder keine Zeitstempel mehr liefert.
- **Tempowechsel:** Die Spur spielt nie eine Regionenfassung in einem anderen Tempo als dem, mit dem sie rechnet; kleine Schwankungen des Tempos einer externen Clock lassen sie nicht mehr verstummen.
- **Externe Clock:** Stopp und Neustart von außen beenden die lineare Spur genau auf dem Zeitpunkt des Befehls.
- **Neustart an fast gleicher Stelle:** Die Spur setzt sauber neu an.
- **Bedienung:** Löschen im Mixer geht immer über Rückgängig; eine Region wird über ihre Kennung entfernt (eine gleichzeitig eingetroffene Aufnahme bleibt erhalten); Hinweis bei einem Cycle unter 0,25 s; ein abgebrochener Import hinterlässt keine leere Datei; eigene Fehlermeldung, wenn eine Projektdatei eine Spur auf eine lineare Audiospur legt.

## [1.20.178] — 2026-12-06

Vorladen der linearen Audiospur nach Codex-Prüfung 9c.

- **Rückwärtssprung ohne Vorbereitung:** Nach einem Sprung zurück ist nur noch der erste Block still; vorher konnte der Lese-Thread die ersten Pakete der neuen Stelle für veraltet halten und wegwerfen.
- **Kleine Gangkorrekturen:** Pakete, die bei einem Rückschritt um wenige Frames noch gebraucht werden, verfallen nicht mehr zu früh. Von einem fast abgelaufenen Paket liest FoF nur noch die letzten Frames, sodass die Wiedergabe bei knapper Lesezeit nicht dauerhaft ein Paket zurückhängt.
- **Regionenfassungen:** Eine Fassung, die gerade von „neu“ zu „läuft“ wechselt oder gerade gelesen wird, wird nie mehr zu früh freigegeben (auch bei sehr schnellen Änderungen).
- **Lese-Thread:** feste Obergrenze an Aufträgen je Durchgang, auch wenn nur veraltete warten; ein Bereich, der schon geladen ist, wird nicht noch einmal gelesen.
- **Lesefehler:** Nach einem Fehler beim Lesen einer Datei wartet FoF wieder, bevor es sie erneut öffnet, und zählt Fehler nur bis zum Dateiende.

## [1.20.177] — 2026-12-06

Lineare Audiospur nach Codex-Prüfung 9b: genaue Kanten, sichere Takes, Tempo.

- **Start und Stopp auf den Frame genau:** Wiedergabe und Aufnahme der linearen Spur beginnen und enden genau dort, wo der Song beginnt bzw. anhält, auch mitten in einem Audioblock. Am Songende hört die Spur auf demselben Zeitpunkt auf wie MIDI und Plug-ins, statt kurz am Songanfang neu anzusetzen.
- **Takes gehen nicht mehr verloren:** Der Eingang bleibt an, bis jeder Take fertig geschrieben ist. Ein Take gehört immer der Spur, auf der er aufgenommen wurde; wird sie entfernt und mit Rückgängig zurückgeholt, kommt auch der Take zurück. Spätere Durchgänge liegen immer oben. Vier Schreiber je Spur, auch der dritte und vierte Cycle-Durchgang schließen lückenlos an. Scheitert der Audioeingang, wird die Spur entschärft und es erscheint ein Hinweis.
- **Tempowechsel während der Wiedergabe:** Die Regionen bleiben an ihrem Takt. Bis die Spur das neue Tempo übernommen hat (höchstens bis zum nächsten Taktstrich nach etwa 0,1 s), bleibt sie still, statt an falscher Stelle zu spielen; danach setzt sie genau an.
- **Positionieren in den Cycle:** Die laufende Wiedergabe spielt bis zum Taktstrich weiter, statt vorher zu verstummen.
- **Gleichlauf:** Gangunterschiede des Audiogeräts bis etwa 1000 ppm gleicht die Spur bei jeder Puffergröße aus; ein Aussetzer des Geräts lässt sie sauber neu ansetzen.
- **Import:** Zwei Importe mit gleichem Dateinamen überschreiben sich nicht mehr; ein Import, der nach einem Projektwechsel oder Ratenwechsel fertig wird, landet nicht mehr in der falschen Spur. Bei erreichter Höchstzahl an Regionen gibt es einen Hinweis.
- **Hinweise:** Dateien in anderer Abtastrate als das Audiogerät bleiben still, mit Hinweis. Fehlender Eingang, falsche Rate und zu kurze Durchgänge werden getrennt gemeldet.
- **Mixer:** Eine lineare Spur im Mixer zu löschen lässt sich rückgängig machen. Lineare Kanäle sind kein Ziel für Step- und MIDI-Spuren, auch nicht über eine Projektdatei.
- **VoiceOver:** Regionen nennen Name, Lage und Länge und lassen sich per Aktion entfernen.

## [1.20.176] — 2026-12-06

Aufnahme auf die lineare Audiospur; Vorladen nach Codex-Prüfung 9a.

- **Aufnahme:** Taste „R“ im Kopf der linearen Spur schaltet sie scharf. Solange der Song im Arrangement läuft, nimmt sie vom gewählten Eingang auf (Rechtsklick ▸ Eingang: Mono 1–8 oder Stereo-Paare). Jeder Durchgang wird eine eigene Region an seiner Lage im Stück, im Cycle liegt jeder Durchgang obenauf; jeder Take ist ein Rückgängig-Schritt. Die Dateien landen als CAF im FoF-Ordner „Audiodateien“, benannt nach der Spur mit Datum und Uhrzeit. Die Ein-/Ausgangslatenz wird wie bei der Loop-Aufnahme ausgeglichen. Am Rücksprung des Cycles endet der Take auf den Frame genau, der nächste schließt lückenlos an. Noch ohne Mithören.
- **Hinweise:** Läuft der Eingang mit anderer Abtastrate als der Ausgang, fehlt ein Ordner oder ist die Platte zu langsam, erscheint ein Hinweis in der Statusleiste statt einer stillen Lücke.
- **Vorladen (Codex 9a):** Abmelden und Anmelden derselben Dateien schließen sich jetzt aus; Aufträge einer neuen Folge sind sichtbar, bevor der Lese-Thread sie sieht, nicht gefüllte Pakete werden nie als Klang angenommen und neu angefordert; nach einem Kaltstart klingt schon der zweite Block, auch wenn der Lese-Thread nur ein Paket je Durchgang schafft; abgelaufene Aufträge kosten keine Lesezeit; höchstens acht Regionenfassungen bleiben gehalten, auch bei schnellen Änderungen und im Stillstand; ein kurzer Read kennzeichnet nur den fehlenden Teil bis zum Dateiende; die Wartezeit nach einem Lesefehler endet, wenn die Dateien abgemeldet werden.

## [1.20.175] — 2026-12-06

Lineare Audiospur im Programm: anlegen, Audiodatei importieren, im Arrangement abspielen.

- **Neue Spurart „Lineare Audiospur“** (Menü „Spur hinzufügen“): ein eigener Kanal im Mixer, eine eigene Zeile im Arrangement. Rechtsklick auf die Zeile: „Audiodatei importieren…“ legt die Datei als Region an die Startposition; Rechtsklick auf eine Region entfernt sie. Alles mit Rückgängig.
- **Import:** Die Datei wird in der Abtastrate des Audiogeräts als Kopie im FoF-Ordner „Audiodateien“ abgelegt; das Original bleibt unberührt.
- **Wiedergabe:** Die Spur spielt, während der Song im Arrangement läuft, samplegenau an ihrer Lage im Stück — auch nach Positionieren, im Cycle und wenn der Song von vorn beginnt. Der Start an der Startposition, der Cycle-Anfang und der Song-Anfang werden vorab von der Platte geladen. Kleine Gangunterschiede zwischen Audiogerät und Taktgeber gleicht die Spur unhörbar aus.
- **Vorladen nach der Codex-Prüfung 8:** Fassungen der Regionen bleiben erhalten, solange sie noch gespielt werden; Dateinummern gehören fest zu ihrer Spur; nach einem Sprung werden die Pakete der Wiedergabe vor den Vorbereitungen gelesen; der Lese-Thread wechselt sich zwischen den Spuren ab; Fehler werden Frame für Frame genau gezählt.
- Noch nicht: Aufnahme auf die lineare Spur, Regionen ziehen und kürzen (folgen).

---

## [1.20.174] — 2026-12-06

Vorladen der linearen Audiospur nach der Codex-Prüfung 7 umgebaut (noch nicht im Programm angeschlossen).

- **Die Wiedergabe entscheidet allein:** Sie bestellt jedes Paket mit Lage, Länge und Kartenfassung beim Lese-Thread, der nur noch von der Platte liest. Lese-Thread und Wiedergabe können damit nicht mehr aus dem Tritt geraten (z. B. nach einem weiten Rückwärtssprung).
- **Regionen ändern während der Wiedergabe:** Die alte Fassung spielt weiter, bis die neue ab der Kante vollständig vorliegt; kommt sie zu spät, rückt die Kante nach hinten. Nie eine Lücke, nie ein Gemisch zweier Fassungen in einem Paket.
- **Sprungziele:** Ein teilweise vorbereitetes Ziel wird übernommen und sein Rest nachgeliefert; ein nicht vorbereitetes Ziel kostet genau den einen Sprungaufruf Stille. Ankündigungen sind in sich stimmig, auch während sie sich ändern.
- **Fehlerzähler** zählen, was wirklich still ausgegeben wurde (Lesefehler, falsche Abtastrate), nicht was nur vorbereitet war.
- **Größe:** Pakete sind immer voll, der Vorrat reicht nachgemessen bei 44,1–192 kHz für Vorlauf, neue Fassung und vier Ziele. Je Spur und je Dateisatz genau ein Lese-Thread.
- Entscheidungen: Kaltstart ohne Vorrat = kurze Stille, neue Regionen nach 100 ms hörbar, bis 64 lineare Spuren bei 44,1–192 kHz.

---

## [1.20.173] — 2026-12-06

Vorladen der linearen Audiospur neu gebaut (noch nicht im Programm angeschlossen).

- **Pakete statt Blockvorrat:** Ein Lese-Thread schreibt den fertigen Klang jeder Spur in Abspielreihenfolge in Pakete fester Größe; die Wiedergabe liest nur Pakete, die ihr gehören. Jedes Paket hat zu jedem Zeitpunkt genau einen Besitzer, übergeben wird über zwei Warteschlangen. Damit kann nichts mehr verschwinden, was die Wiedergabe schon gefunden hat.
- **Sprünge:** Sprungziele (Start, Cycle, Positionieren) werden vorab gefüllt; übernommen wird genau das Ziel, das der Transport ausführt. Ein Ziel, auf das schon gesprungen wurde, wird zu Ende gefüllt. Über das Ende eines Cycles hinaus wird nicht vorgeladen.
- **Regionen ändern während der Wiedergabe:** Die neue Fassung gilt ab einer festen Stelle (100 ms nach der Spielstelle), lückenlos.
- **Größe je Abtastrate:** Der Vorrat wächst mit der Abtastrate, Vorlauf 0,5 s. Dateien mit anderer Abtastrate bleiben still und werden gezählt.

---

## [1.20.172] — 2026-12-06

Nachbesserung Arrangement nach Codex-Prüfung 6a.

- **Songende:** Spielt die Wiedergabe noch einen Abschnitt aus einem eben abgelösten Plan, beendet der neue Plan das Stück nicht vorzeitig; der ausstehende Sprung spielt vollständig, danach endet das Stück genau einmal.
- **Positionieren nach dem Ende:** Ist das Songende schon ausgegeben, verschiebt ein Klick ins Lineal nur die Startlage für den nächsten Start — keine neuen Noten, kein zweites Stoppsignal.
- **Neustart:** Ein noch wartender Auftrag aus der vorigen Wiedergabe blockiert den der neuen nicht mehr.
- **Taktart:** Ein Sprung, der während eines Wechsels in einen Abschnitt anderer Taktart ansteht, setzt auf dessen Taktstrich ein, nicht mitten im Takt. Der Countdown zeigt bei verspätetem Wechsel den tatsächlichen nächsten Taktstrich.

---

## [1.20.171] — 2026-12-05

Fünfte Nachbesserung nach der Codex-Nachprüfung.

- **Vorladen:** Der Lese-Thread kennt die Regionenkarte des laufenden Wiedergabedurchgangs jetzt über einen eigenen, sicher lesbaren Platz für die vorige Karte statt über den Eintrag der Wiedergabe. Ist die Karte der Wiedergabe gerade unbekannt oder älter als die vorige, ersetzt er in diesem Durchgang keinen Block. Der Schutz des begonnenen Durchgangs hat keine Obergrenze mehr, auch bei sehr dichten Regionen. Ein Sprungziel mit kurzer Lücke vor seiner ersten Region bekommt seinen Startblock wie die anderen.
- **Arrangement:** Setzt ein Abschnitt verspätet ein, rücken die folgenden Wechsel und das Songende um dieselbe Zeit nach — der Abschnitt spielt vollständig, das Stück endet danach genau einmal. Solange der Plan wegen fehlender Wiedergabeplätze gekürzt ist, gibt es kein Songende. Das Warten auf freie Plätze läuft, solange der Transport läuft (erst alle 5 ms, nach einer Sekunde alle 100 ms), und endet mit dem Stopp.

---

## [1.20.170] — 2026-12-05

Vierte Nachbesserung nach der Codex-Nachprüfung.

- **Arrangement:** Ein Abschnitt wird erst dann zum Abspielen freigegeben, wenn alle seine Spuren einen Wiedergabeplatz haben. Halten ein eben abgelöster Plan diese Plätze noch, spielt der laufende Abschnitt am Taktstrich weiter, und der neue setzt einen Takt später vollständig ein — nie mit fehlenden Spuren. Ein abgelöster Plan gilt erst ab seiner tatsächlichen Übergabe an die Wiedergabe als abgelöst; Pläne, die die Wiedergabe noch erreichen kann, gehen auch bei vielen schnellen Änderungen nicht mehr verloren.
- **Vorladen:** Wird die Regionenkarte getauscht, während die Wiedergabe noch einen Block der alten Karte spielt, bleibt dieser Block bis zum Ende des Durchgangs. Mehrere Sprungziele bekommen reihum zuerst ihren Startblock; im Stillstand dürfen Sprungziele alle Plätze nutzen.

---

## [1.20.169] — 2026-12-05

Dritte Nachbesserung nach der Codex-Nachprüfung.

- **Arrangement:** Wird kurz vor einem Wechsel umpositioniert, halten abgelöste Pläne nur noch ihren nächsten Schritt und nur so lange, bis die Wiedergabe sie sicher nicht mehr erreicht; danach bekommt das neue Ziel sofort alle Spuren (neu veröffentlicht nach wenigen Millisekunden). Die Wiedergabe findet einen schon erreichten Abschnitt auch über mehrere schnelle Änderungen und wiederholte Veröffentlichungen. Mit eingefrorener erster Spur zählt die Abschnittsgrenze jetzt genau wie die Bindung. Zwei Sprünge auf denselben Taktstrich: der spätere Wunsch gilt am folgenden Taktstrich statt verloren zu gehen.
- **Vorladen:** Jedes angekündigte Sprungziel bekommt zuerst seinen ersten Block, erst dann wird weiter vorgeladen. Die Schutzprüfung vor dem Ersetzen eines Blocks verwendet die aktuelle Regionenkarte.

---

## [1.20.168] — 2026-12-05

Zweite Nachbesserung nach der Codex-Nachprüfung.

- **Aufnahme auf die Platte:** Jede Aufnahme hat eine eigene Sitzungsnummer; ein später Eingangsaufruf aus der vorigen Aufnahme schreibt nie in die nächste. Nach dem Beenden ist sofort eine neue Aufnahme möglich, egal wer zuerst wartet. Schreibfehler melden genau das geschriebene Anfangsstück.
- **Vorladen:** Unmittelbar vor dem Einbau eines Blocks prüft der Lese-Thread die aktuelle Spielstelle und die Sprungziele neu; ein Block, auf den währenddessen gesprungen wird, bleibt. Doppelte Bedarfe zählen nicht mehr gegen die Plätze. Viele kurze Regionen klingen unabhängig von der Puffergröße gleich (keine feste Obergrenze mehr). Regionen mit unmöglichen Lagen oder Längen werden beim Laden verworfen.
- **Arrangement:** Ein Abschnitt belegt höchstens so viele Spuren wie ein Pattern; zwei Abschnitte passen damit immer gemeinsam in die Wiedergabe. Ändert sich die Quelle einer Zeile, während der Wechsel schon ansteht, behält die laufende Wiedergabe die Spuren, mit denen sie geplant war. Ein schon geplanter späterer Sprung geht beim Nachziehen eines früheren nicht mehr verloren. Song ein während der Wiedergabe startet immer am nächsten Taktstrich mit Abschnitt 1; Song aus beendet die Lage im Stück sofort.

---

## [1.20.167] — 2026-12-05

Nachbesserung nach der Codex-Prüfung von 1.20.165/1.20.166, dazu Vorarbeit für die Audiospur.

- **Aufnahme auf die Platte:** Beim Beenden geht kein schon angenommener Block mehr verloren; danach schreibt kein später Eingangsaufruf mehr in die Datei. Läuft der Zwischenspeicher über, endet die Aufnahme dort sauber (die Datei bleibt lückenlos, die Lage im Stück stimmt) statt still Stücke auszulassen. Schreibfehler (Platte voll) werden gemeldet, die Datei ist beim Abschluss geschlossen. Doppeltes Beenden und Beginnen während einer Aufnahme sind abgesichert.
- **Vorladen:** Es gibt immer nur einen Lese-Thread, auch bei schnellem Stopp und Neustart. Der Block, der gerade spielt, wird nie verdrängt. Sprungziele (Cycle, Positionieren) haben reservierte Plätze. Überlappende Regionen: die zuletzt gelegte deckt ab (wie in Logic); die Arbeit je Audioblock ist begrenzt. Dateiende gilt als Stille, eine fehlende Datei wird nur in Abständen neu versucht.
- **Arrangement:** Zwei Sprünge vor demselben Taktstrich spielen bis dahin den richtigen Abschnitt. Einschalten des Songs mit abweichenden Zeilen im ersten Abschnitt wirkt erst am Taktstrich. Die Vorausplanung zählt die Spuren, die ein Abschnitt wirklich belegt (abweichende Zeilen, Freeze), statt nur seiner Patterns — keine stummen Spuren mehr bei großen Abschnitten. Lauflichter und Notenanzeige folgen den Spuren des Abschnitts. Ein Clip endet am Taktartwechsel; Striche, Einstieg und Wiedergabe rechnen in der Taktart des Abschnitts. Ein geänderter Einstieg auf demselben Puls gilt als neuer Plan.
- **Vorarbeit Audiospur:** Die Taktanker tragen jetzt die Lage im Stück (auch über Cycle-Sprünge). Kanalquelle „lineare Audiospur“ und Regionen im Projektformat (eigener Schlüssel `linearChannels`, ältere Versionen ignorieren ihn); noch ohne Bedienung.

---

## [1.20.166] — 2026-12-05

- **Grundbaustein der linearen Audiospur (Etappe 3a).** Lange Aufnahmen passen nicht in den Speicher wie die Loops. Neu ist ein Lese-Thread, der Blöcke der Audiodateien von der Platte vorlädt: ab der Stelle, die gerade spielt (2 Sekunden voraus), und ab jeder Stelle, an die ein geplanter Sprung führt (Cycle, Positionieren). Die Wiedergabe liest nur aus diesem Vorrat; fehlt ein Block, bleibt es still statt zu stocken, und der Fehlgriff wird gezählt. Umgekehrt schreibt die Aufnahme über einen Ring auf die Platte (CAF, 32 Bit). Noch ohne Bedienung; die Spur selbst folgt in 1.20.167.
- Tests für frame-genaue Wiedergabe, leeren Vorrat, Sprünge, Verdrängung, gleichzeitiges Umbauen und Lesen, Last mit vier Spuren in fünffacher Echtzeit und verlustfreie Aufnahme.

---

## [1.20.165] — 2026-12-05

- **Arrangement: Clips je Spur bearbeiten (Etappe 2b).** Klick in eine Spurzeile öffnet für diesen Abschnitt die Wahl, was die Spur dort spielt: ein anderes Pattern (A–P, soweit es diese Spur hat), „Leer“ (die Spur schweigt) oder „Wie Abschnitt“. So läuft zum Beispiel der Bass aus Pattern B über den ganzen Song, während die Drums von Abschnitt zu Abschnitt wechseln. Ein Clip dauert, solange die Spur in aufeinanderfolgenden Abschnitten dasselbe Pattern spielt; er läuft über Abschnittswechsel ohne Neubeginn durch. Abweichende Clips haben einen gestrichelten Rand. Doppelklick öffnet das klingende Pattern.
- **Phase je Clip** (Entscheidung 1: wählbar). „Ab Clip“: der Zyklus beginnt am Clipanfang. „Durchlaufend“: er rechnet ab Takt 1 des Stücks, als liefe die Spur immer — Phasing bleibt über Lücken und Abschnitte erhalten. „Fortsetzen“: er läuft über direkt folgende Clips der Spur weiter, auch wenn das Pattern wechselt. Die Projektvorgabe steht oben links („PHASE“, ab Werk „Ab Clip“), jeder Clip kann abweichen. Die Striche im Clip zeigen die Durchläufe ab der jeweiligen Phase.
- Neue optionale Schlüssel im Song: `rows` je Szene (Zeile, Pattern oder −1 für leer, Phase) und `phase` (Vorgabe). Ältere Versionen ignorieren sie und spielen die Szenen wie bisher. Eingefrorene Kanäle spielen im Abschnitt den Take seines Patterns.
- Korrektur aus 1.20.164: Bei einem Cycle-Sprung auf dasselbe Pattern blieben die Slots weiterer geplanter Patterns nicht reserviert.

---

## [1.20.164] — 2026-12-05

- **Arrangement: Abspielen ab jedem Takt, Positionieren und Cycle (Etappe 2a).** Klick ins Lineal setzt den Startpunkt (gelbes Dreieck); Play spielt den Song ab diesem Takt. Während der Wiedergabe springt ein Klick am nächsten Taktstrich dorthin. Ziehen im Lineal legt einen Cycle-Bereich fest (gelbes Band), die Taste mit den zwei Pfeilen schaltet ihn ein und aus: die Wiedergabe wiederholt den Bereich wie in Logic. Startet man hinter dem Cycle, spielt der Song normal weiter.
- **Spuren steigen an ihrer Lage ein.** Beginnt die Wiedergabe mitten in einer Szene (Startpunkt, Sprung, Cycle-Anfang), spielt jede Spur so, als liefe sie seit dem Szenenanfang: eine 5er-Spur, die in Takt 2 einsetzt, trifft dieselben Stellen wie beim Durchspielen. Das gilt für Step-, CC- und MIDI-Spuren und eingefrorene Kanäle. Audio-Loops folgen wie bisher den Takten.
- Ein Sprung auf dasselbe Pattern (Cycle innerhalb einer Szene) ist ein echter Wechsel: alle Spuren beginnen an der Lage neu.
- Neuer optionaler Schlüssel `cycle` im Song (`startBar`, `endBar`, `enabled`); ältere Versionen ignorieren ihn. Der Startpunkt wird nicht gespeichert.

---

## [1.20.163] — 2026-12-05

- **Arrangement: das Stück auf einem Zeitstrahl (Etappe 1 der FoF-DAW)** (Stephan: „FoF soll mittelfristig eine eigene DAW werden“; Konzept `Docs/KONZEPT_LOOP_UND_LINEAR_2026-12-04.md`). Neue Taste in der Transportleiste schaltet zwischen Pattern-Ansicht und Arrangement um. Das Arrangement zeigt oben ein Taktlineal, darunter die Abschnitte (die Szenen des Songs) und je Spur eine Zeile mit Clips: Jede Spur des Abschnitts-Patterns ist ein zyklischer Clip, Striche zeigen, wo ihr Zyklus neu beginnt (eine 5er-Spur zeigt ihre eigenen Durchläufe gegen den Takt). Folgen gleiche Patterns direkt aufeinander, läuft der Clip durch, wie beim Abspielen. Abschnitte bearbeiten wie in der Song-Spur: + hängt einen an, Klick wählt Pattern und Länge, Rechtsklick dupliziert, verschiebt und löscht (mit Undo). ON spielt das Arrangement, ein gelber Abspielpunkt läuft mit. Lupen vergrößern und verkleinern. Doppelklick auf einen Clip öffnet sein Pattern in der Pattern-Ansicht.
- **Neue Projekte starten im Arrangement** (Entscheidung 3). Die Ansicht wird im Projekt gespeichert, neuer optionaler Schlüssel `view` (`arrangement`/`pattern`). Dateien ohne Schlüssel öffnen in der Pattern-Ansicht; ältere FoF-Versionen ignorieren ihn.
- Abspielen und Song-Planer bleiben unverändert; der Zeitstrahl wird aus Song und Patterns abgeleitet und nicht gespeichert.

---

## [1.20.162] — 2026-11-30

- **Kein Tremolo mehr auf Audio-Spuren mit Send** (Stephan: „wenn ich Busse mit einer Audio-Spur verwende, gibt's einen Tremolo-Effekt, Post und Pre-Fader“). Ein Bus, der bei laufender Wiedergabe angelegt wurde, hing mit 44,1 kHz statt mit der Frequenz des Audiogeräts an der Summe: macOS übernimmt beim Anschluss an mehrere Ziele (Summe und Sends) das angegebene Format nicht. Die Summe rechnete den Bus um und fragte dabei die Quellen davor rund 35 % öfter ab, als das Gerät spielt. Der Loop-Spieler rückte bei jeder Abfrage weiter, sprang also ständig ein Stück vor — das klang wie Tremolo. Instrumente rechneten ebenso 35 % zu viel (mehr Last, gleiches Hörbild). Jetzt bekommt ein neu angeschlossener Kanal zuerst einen einfachen Anschluss im richtigen Format, danach die Sends. Die Pegelanzeige eines Kanals setzt erst nach dem Anschluss an.
- **Kopierter Kanal sendet sofort mit:** Die Kopie eines Kanals ohne Instrument (etwa einer Audio-Spur) schloss ihre Sends erst nach einem Neuaufbau an, weil sie angeschlossen wurde, bevor sie in der Kanalliste stand.
- Prüfung der Epic-Hall-Meldung: Entfernen eines Halls aus dem Effektplatz schaltet ihn in FoF sofort stumm, live, im Hilfsprozess und eingefroren (neue Tests).

---

## [1.20.161] — 2026-11-30

- **KI-Assistent baut Cardinal-Patches** (Stephan: „KI-Assistent auch für Cardinal — wer soll da durchblicken?“). Im Wunsch etwa „ein warmer Sägezahn-Bass in Cardinal mit Filterhüllkurve“: die KI beschreibt den Patch mit Modulen, Reglern und Kabeln, FoF baut daraus den Cardinal-Patch und lädt ihn in den Kanal. Dazu schreibt die KI eine kurze Erklärung, was der Patch tut und welche Regler wichtig sind; sie steht in der Vorschau im Chat. Verfügbar sind die gängigen Module: Oszillator (VCO), Filter (VCF), Hüllkurve (ADSR), Verstärker (VCA-1, VCA), LFO, Delay, Mixer, VCMixer, Rauschen, Oktave und der Hall Plateau, dazu fest die Noten von FoF und der Ausgang. Mehrstimmig bis 16 Stimmen. Filter in Hz, Hüllkurven und Delay in Sekunden, Tonhöhe in Halbtönen. FoF prüft jedes Kabel und jeden Regler gegen eine Tabelle aus dem Quellcode der Module, die Cardinal mitbringt; falsche Namen gehen mit der Liste der richtigen an die KI zurück. Nur mit installiertem „Cardinal Synth“. Rezeptschlüssel `cardinal` im Instrumenteneintrag (`voices`, `modules`, `cables`, `about`). Anleitung der KI Version 14.

---

## [1.20.160] — 2026-11-30

- **KI-Assistent legt Busse und Sends an** (Stephan: „KI und Sends bitte umsetzen“). Im Wunsch reicht etwa „Pad und Lead mit etwas Hall“: die KI legt einen Bus mit einem installierten Hall an (oder nimmt einen vorhandenen) und schickt die Kanäle mit einem Pegel in dB darauf, wahlweise Pre-Fader. Die KI sieht die Busse des Projekts samt Effekten und die Sends jedes Kanals. Die Vorschau im Chat zeigt Busse und Sends, bevor du übernimmst. Gilt für neue Projekte, ein Pattern und das Erweitern eines Patterns; im neuen Projekt bleiben vorhandene Busse wie bisher. Rezeptschlüssel `busses` (Name, Effekte; ein neuer Bus braucht seine Effekte) und `sends` (`from`, `to`, `level` −60 … 0 dB, `pre`); höchstens zwei Sends je Kanal, vorhandene eingerechnet, ein Send auf denselben Bus ersetzt den alten. Anleitung der KI Version 13.

---

## [1.20.159] — 2026-11-29

- **Pre-Fader-Sends** (Stephan: „bau mal ein, bevor uns noch jemand Unprofessionalität vorwirft“). Im Menü jedes Sends „Post-Fader (folgt dem Fader)“ und „Pre-Fader (unabhängig vom Fader)“, wie Logic. Ein Pre-Send greift vor Fader und Panorama ab: Fader ganz zu, der Bus bekommt trotzdem das volle Signal (nur Hall, Kopfhörermix, Parallelbearbeitung). Mute und Solo wirken weiter auf ihn. Der Ring am Sendregler ist gelb statt rot. Technisch eine zusätzliche Stufe zwischen Gain und Kanalmixer, nur solange der Kanal einen Pre-Send hat. Logic-Export schreibt „(Pre Fader)“ dazu.
- **Plug-ins ziehen auf dem iMac** (Stephan: geht nicht, weder auf einen anderen Kanal noch im selben; das Namensschild hing an der Maus, Loslassen tat nichts). Unter macOS 12 kam das Ablegen beim SwiftUI-Ablageziel unter der AppKit-Ansicht des Platzes nie an. Ziehen und Ablegen laufen jetzt beide in AppKit; während eines Ziehens nimmt jeder Effektplatz Treffer an, auch ein leerer. Verschieben, Tauschen und Kopieren mit ⌥ wie bisher.
- **Fehler beim Löschen eines Busses behoben (aus 1.20.158):** Die Sends auf den Bus wurden nicht gelöst, weil FoF den Bus schon aus seiner Liste genommen hatte, bevor es sie suchte. Der Bus wurde abgebaut, während Kanäle noch auf ihn zeigten; danach warf jede Abfrage der Verbindungen dieser Kanäle (macOS fing das still ab, der Vorgang brach mittendrin ab — etwa ein späterer Send am selben Kanal). Jetzt bekommt das Lösen den Bus direkt mit. Alle Abfragen der Verbindungen laufen zusätzlich über eine Fehlergrenze und werden gezählt.
- Presetformat: optionaler Schlüssel `pre` je Send (`{"bus":"<uuid>","level":0.5,"pre":true}`, nur geschrieben, wenn wahr). Ältere Versionen lesen ihn als Post-Send.

---

## [1.20.158] — 2026-11-29

- **Bus-Kanäle mit Sends** (Send/Return wie in Logic; Stephan: „Busspuren wären gut, dann müsste man nicht überall einen Hall reinladen“). Neuer Knopf „BUS“ links im Mixer legt einen Bus-Kanal an; er hat vier Effektplätze, EQ, Panorama, Fader, Mute/Solo wie jeder Kanal, sein Eingang ist die Summe der Sends („2 Sends“, das Menü nennt die Quellen). Jeder andere Kanal hat zwei Send-Plätze unter den Effekten: Regler für den Pegel (ziehen, ⌥ fein, Doppelklick 0 dB, bis 0 dB) und Bus-Wahl („Kein Send“, alle Busse, „Neuer Bus“). Sends liegen nach Fader und Panorama (Logic „Post“); Stummschalten nimmt sie mit. Solo wie Logic: Solo auf einem Kanal lässt seine Busse klingen, Solo auf einem Bus seine Quellen. Keine Spur spielt auf einen Bus. Pegeländerungen bauen nichts um; neue Ziele werden verdrahtet (bei Plug-ins im Hilfsprozess mit kurzer Pause wie beim Aux). Löschen eines Busses entfernt die Sends darauf. Duplizieren übernimmt die Sends. KI-Projekte behalten die Busse. Logic-Export nennt Busse und Sends in der Übersicht.
- **Farben der Kanalzüge:** Bus tiefrot eloxiert, Aux orange (auch ihr Eingangsplatz), Master golden, eingefroren weiter hellblau. Der Auswahlrahmen ist auf eingefärbten Zügen weiß.
- **Absturzschutz:** AVAudioEngine stürzte ab, wenn ein Knoten mit mehreren Zielen ganz getrennt und danach ein früheres Ziel abgelöst wurde (gemessen). FoF nimmt Mehrfachziele vor dem Trennen auf eines zurück und löst die Sends eines Busses, bevor er abgelöst wird.
- Presetformat: Quelle `{"bus":{}}` und optionaler Schlüssel `sends` je Kanal (`[{"bus":"<uuid>","level":0.5}]`, nur geschrieben, wenn belegt). Ältere Projekte laden unverändert; Projekte mit Bussen laden in älteren Versionen nicht (unbekannte Quelle).

---

## [1.20.157] — 2026-11-28

- **FoF-Ordner** (Stephan: „Standard-Ordner für FoF-Dateien, gerade ein riesiges Durcheinander“). Ein Ordner für alles, was FoF schreibt, voreingestellt `Dokumente/FIRSTofFIFTH`, in den Einstellungen unter „FoF-Ordner“ änderbar (Ändern…, Im Finder zeigen, Standard). Speichern und Öffnen beginnen im Unterordner „Projekte“ (liegt das offene Projekt schon im FoF-Ordner, in dessen Ordner), Loop-Import und WAV-Export in „Loops“, der Logic-Export in „Logic-Export“. Unterordner entstehen erst bei Bedarf; ein Unterordner in der anderen Sprache (Projects, Logic Export) gilt weiter. Vorhandene Dateien werden nicht verschoben. Einstellung `fofFolderPath` (nur gespeichert, wenn vom Standard abweichend).

---

## [1.20.156] — 2026-11-28

- **Einfrieren „nur Instrument“** (wie Logic „Source Only“). Stephan: Xenia mit UADx Galaxy Tape Echo und Pure Plate klang eingefroren stark übersteuert; ohne die Effekte sauber. Neuer Menüpunkt „Einfrieren (nur Instrument)“ am Instrumentenfeld (bei Kanälen mit eingeschalteten Effekten): offline gerechnet wird nur das Instrument, die Effekte bleiben live hinter der Freeze-Quelle — sie klingen wie vorher, ihre Editoren und Regler lassen sich öffnen, ohne aufzutauen, CC-Spuren auf Effekte spielen weiter. Die Effektlatenz gleicht FoF aus (der Take startet um sie früher). Kanäle mit UADx-Effekten frieren über „Einfrieren“ automatisch so ein. Optionaler Schlüssel `freezeSource` je Kanal (nur bei eingefrorenem Kanal geschrieben); ältere Projekte laden unverändert.

---

## [1.20.155] — 2026-11-28

- **Absturz beim Laden eines Projekts behoben** (iMac, macOS 12). Seit dem Laden der Reihe nach (1.20.151) spielten die Instrumente schon, während ihre Effekte nachluden; das Einhängen eines Effekts trennte dabei kurz eine rechnende Kette, und macOS stürzte ab (`AUAudioUnit_XPC internalDeallocateRenderResources`, wie beim „+“ in 1.20.149). Jetzt hängt ein Kanal beim Laden und Duplizieren erst an der Summe, wenn sein Instrument und alle seine Effekte geladen (oder als fehlend erkannt) sind — vorher läuft durch seine Kette kein Ton. Geladen wird wieder Kanal für Kanal (Instrument, dann seine Effekte), so wird jeder Kanal möglichst früh vollständig.
- **Pin statt Schloss** an der Song-Spur; „verriegeln“ heißt jetzt „anpinnen“.

---

## [1.20.154] — 2026-11-28

- **Lauflichter auf eingefrorenen Kanälen:** Spuren eines eingefrorenen Kanals behielten keinen Runtime-Platz (R29-08) und liefen deshalb nicht mehr mit — ihre Lauflichter blieben stehen. Jetzt laufen sie stumm mit, solange das Pattern samt Freeze-Spuren in die Grenze von 128 Spuren passt (sonst wie bisher ohne Platz).
- **Einfrieren der Reihe nach:** Mehrere Kanäle frieren nacheinander ein statt gleichzeitig (Ankunftsreihenfolge); wartende Kanäle beginnen erst, wenn der vorige fertig ist. Auftauen eines wartenden Kanals bricht ihn ohne Laden ab.
- **Song während der Wiedergabe einschalten:** Bisher übernahm FoF den Song-Modus nur beim Start, das laufende Pattern spielte weiter in Schleife. Jetzt steigt der Song am nächsten Taktstrich (mindestens 100 ms Abstand, sonst am übernächsten) mit Szene 1 ein und läuft dann wie gewohnt weiter.
- Ladeprotokoll: Zeitgrenzen-Meldungen nur noch, wenn ein Ladeauftrag wirklich nicht antwortet.
- Angepinnte Song-Spur behält ihre Höhe (vorher nahm sie den ganzen freien Platz).
- **Einfrieren der TUS-Synths in Echtzeit-Tempo:** Osirus, OsTIrus, Xenia, Vavra und JE8086 (Hersteller „TusP“) betreiben den nachgebildeten Chip auf eigenem Strang; schneller als Echtzeit (und unter Last) klang der eingefrorene Kanal verzerrt (Xenia mit UADx-Effekten). Ist ein solches Plug-in in der Kette, rechnet FoF nie schneller als die Wanduhr; das Einfrieren dauert dann so lange wie die Schleife.

---

## [1.20.153] — 2026-11-28

- **Eingefrorene Kanalzüge hellblau eloxiert:** Der ganze Kanalzug bekommt eine hellblaue Eloxalschicht über dem gebürsteten Aluminium (Bürstung sichtbar, Schrift dunkel). Beim Einfrieren steigt das Blau von unten nach oben als Fortschrittsbalken; der Prozent-Text im Instrumentplatz entfällt (VoiceOver nennt Zustand und Fortschritt weiter). Grundlage `AnodizedLayer` mit den Farben für die kommenden Bus- (rot) und Master-Kanalzüge (gold).

---

## [1.20.152] — 2026-11-28

- **Einfrieren verliert die ersten Töne nicht mehr.** Zum Einfrieren legt FoF eine eigene Instanz des Plug-ins an und rendert schneller als Echtzeit. Viele Plug-ins laden nach dem Setzen ihres Klangs in Echtzeit nach (Decent Sampler die Samples, die TUS-Synths ihre Firmware); das kurze Einschwingen (0,25 s Audio) war im Offline-Rendern sofort vorbei, die ersten Noten trafen ein noch stummes Plug-in. Jetzt spielt FoF vor jedem Pattern die erste Note zur Probe, bis sie klingt (höchstens 10 s), lässt sie ausklingen, setzt zurück und friert dann ein.
- **Eingefrorene Kanäle ohne Schriftzusatz:** „· eingefroren“ hinter dem Plug-in-Namen entfällt (im schmalen Platz unlesbar); das Eisblau zeigt den Zustand. Der Fortschritt beim Einfrieren bleibt als Text.

---

## [1.20.151] — 2026-11-28

- **Projekte mit vielen Plug-ins laden ohne Hänger.** Gemessen auf dem iMac (9 Instrumente, 16 Effekte, 13 s): macOS legt Plug-ins im Hilfsprozess nacheinander an; FoF stieß alle zugleich an, und das Setzen jedes gespeicherten Klangs wartete, während der Hilfsprozess schon das nächste Plug-in anlegte, die Zeitgrenze von 1 s ab — zehnmal hintereinander, FoF war so lange eingefroren. Jetzt lädt FoF Plug-ins im Hilfsprozess der Reihe nach (anlegen, Klang setzen, einhängen, dann das nächste), Instrumente vor den Effekten. Das Setzen des Klangs dauert so Millisekunden, FoF bleibt bedienbar, Instrumente spielen früher. Antwortet ein Plug-in nicht, geht es nach 30 s mit dem nächsten weiter. Plug-ins im eigenen Prozess laden wie bisher sofort.

---

## [1.20.150] — 2026-11-28

- **Eingefrorene Kanäle in Eisblau:** Instrument- und Effektplätze eines eingefrorenen Kanals sind hellblau statt lila/blau; der Kanal ist auf einen Blick als eingefroren erkennbar. Während des Einfrierens bleiben die Farben, der Text zeigt den Fortschritt.
- **Song-Spur verriegeln:** Schloss im Kopf der Song-Spur. Verriegelt steht sie fest unter der Transportleiste, die Spuren scrollen darunter. Einstellung je Rechner (`songLanePinned`), nicht im Projekt.
- **Schmalere Steps:** Die Step-Breite reicht jetzt von 16 bis 120 Punkt (bisher ab 30). Eine Spur mit 64 Steps passt damit auch auf dem iMac ganz ins Fenster. Der Schieber startet weiter in der Mitte (jetzt 68 statt 75).

---

## [1.20.149] — 2026-11-28

- **Absturz beim „+“ am Kanalzug behoben** (iMac, macOS 12). „+“ legt bei Instrumenten mit mehreren Ausgängen einen Aux-Kanal an; der erste Aux baut den Hauptzweig um. Dabei trennte FoF bei laufender Audio-Engine ein Plug-in im Hilfsprozess kurz vom Ausgang; rechnete der stark ausgelastete Hilfsprozess gerade, stürzte FoF in macOS ab (`AUAudioUnit_XPC internalDeallocateRenderResources`). Jetzt hält FoF für einen solchen Umbau den Renderweg kurz an (ohne Ressourcen freizugeben) und startet ihn danach wieder. Gilt für jeden Umbau eines Kanals, der ein rechnendes Plug-in im Hilfsprozess trennen würde (Aux anlegen, entfernen, anderen Ausgang wählen); hörbar höchstens als kurzer Aussetzer. Effekte einfügen und Instrumente laden bleiben ohne Aussetzer.
- **Ladezeiten im Systemprotokoll:** Je Plug-in Anlegen im Hilfsprozess, Wartezeit bis zum Hauptthread, Zustand, Einhängen und Parameter (Kategorie `load`). Grundlage für die Messung der langen Ladezeiten auf dem iMac.

---

## [1.20.148] — 2026-11-28

- **Klangsuche lädt auch Surge XT und Odin 2.** Katalogklänge ohne SysEx tragen jetzt ihren Plug-in-Zustand (Feld `zustand`, Datei im Katalogordner); FoF ersetzt damit im Zustand der Audio Unit nur den Eintrag `jucePluginState`. Ist das Plug-in schon auf dem Kanal, wechselt der Klang sofort; sonst lädt der Kanal das Plug-in und setzt den Klang vor dem ersten Abspielen. Gilt für Klangsuche und KI-Assistent (Rezeptschlüssel `sound`). Plug-ins ohne diesen Eintrag melden den Klang als nicht angekommen.
- **Katalogformat:** optionales Feld `zustand` (Pfad relativ zum Katalogordner, höchstens 8 MB); `laden` (SysEx) geht vor. Ältere Kataloge laden unverändert.
- **Klangkatalog (außerhalb von FoF):** Odin 2 mit Zustandsdateien; Surge XT wird aufgenommen (signiertes VST3 aus dem offiziellen Installer, nur im Arbeitsordner ausgepackt).

---

## [1.20.147] — 2026-11-28

- **Klangsuche: Aufbau aus den Reglern.** Jeder gemessene Klang trägt jetzt, was in ihm steckt: Oszillatorform (Sägezahn, Puls, Sinus, Dreieck, Wavetable, Supersaw, FM, Sync, Ringmodulation, Rauschgenerator, Suboszillator …), Filter (Tiefpass, Hochpass, Bandpass, Kerb-, Kammfilter, hohe Resonanz), Spielweise (monophon, Unisono, Glide, Arpeggiator) und Effekte (Chorus, Flanger, Phaser, Delay, Hall, Verzerrung). Gelesen aus den Reglern, nicht geraten; die Bedeutung jedes Reglers stammt aus den Beschreibungen in den Plug-ins selbst. Suchbar („Sägezahn Bass“, „supersaw“, „unison pad“) und in der Trefferliste in einer eigenen Zeile.
- **Katalogformat:** optionales Feld `aufbau` [Begriffe] je Zeile (`werkzeuge/aufbau.py`); jeder Begriff ist auch ohne `begriffe.json` ein Suchwort. Ältere Kataloge laden unverändert.
- **Klangkatalog (außerhalb von FoF):** Odin 2 aufgenommen und ausgewertet (260 Klänge, ohne Echtzeit über die VST3-Fassung), mit Messwerten, Klangbegriffen, Aufbau und Platz auf der Karte (jetzt 9.193 Klänge).

---

## [1.20.146] — 2026-11-28

- **Klangkarte und Schieber in „Klang suchen“** (Stephan: bessere Übersicht, Weltkarte wie in Absynth). Umschalter Liste/Karte: Auf der Karte liegen ähnliche Klänge nah beieinander (aus den Abdrücken des Hörmodells), farbig nach Gruppe; Treffer von Suche und Schiebern leuchten, die übrigen bleiben grau. Klick spielt den Klang auf dem Kanal, Ziehen verschiebt, Zwei-Finger-Zoom oder +/− vergrößert. Sechs Schieber mit zwei Griffen (von–bis): dunkel–hell, schneller–langsamer Einsatz, kurz–gehalten, ruhig–bewegt, mono–breit, sauber–rauschig, als Rang unter allen gemessenen Klängen; sie grenzen Liste, Karte und „Ähnliche Klänge“ ein.
- **Katalogformat:** optionale Felder `karte` [x, y] und `werte` {hell, einsatz, laenge, bewegung, breite, rauschen} je Zeile, erzeugt mit `werkzeuge/karte.py` im Katalogordner. Ältere Kataloge laden unverändert (keine Karte, Schieber wirkungslos); ältere FoF-Fassungen ignorieren die Felder.
- **Klangkatalog (außerhalb von FoF, beide Rechner):** Ladedateien für Osirus berichtigt (spielten fast immer „MS-99 RP“), doppelte Bankdateien von Vavra, Xenia und die Init-Bank des Virus nach `presets-doppelt` verschoben (siehe PROTOKOLL.md im Katalogordner).

---

## [1.20.145] — 2026-11-28

- **KI-Assistent: geführte Einrichtung der Verbindung** (Stephan: „da sollte eine Anleitung in dem KI-Bereich von FoF liegen, oder ein Assistent, der hilft, die Verbindung herzustellen“). Im Assistenten Zahnrad → „Verbindung einrichten …“, im leeren Chat ein Hinweis, solange der Weg nicht bereit ist. Schritte mit Haken: passendes macOS, Programm installiert, mit dem Abo angemeldet. Zu jedem offenen Schritt der offizielle Befehl des Anbieters (Claude Code, Codex, Mistral Vibe) zum Kopieren oder „Im Terminal ausführen“, dazu die Anleitung des Anbieters; erneute Prüfung auf Knopfdruck und von selbst, sobald FoF wieder nach vorn kommt. Eigener Server und Kopieren und Einfügen sind beschrieben. FoF installiert nichts selbst; ins Terminal gehen nur die festen Befehle. Benutzerhandbuch: Abschnitt 21.

---

## [1.20.144] — 2026-11-28

Nachprüfung 30 durch Codex: **statische Abnahme erteilt**, Geräteabnahme am vollständigen Audio-Aufbau offen. Die drei Testhinweise sind eingearbeitet — nur Tests, kein geändertes Verhalten:
- Rückzug eines vorgemerkten Klangs zählt Veröffentlichungen an den Audio-Durchlauf; mit der früheren Reihenfolge scheitert der Test (R30-01).
- Die Byte-Grenze wird mit einem sonst gültigen Paket von 32 769 Bytes geprüft (R30-02).
- Das Test-Instrument prüft die Reihenfolge in seiner Ereignisliste: kein Note-On vor einem SysEx-Ereignis; mit vertauschter Zustellung scheitert der Test (R30-03).

---

## [1.20.143] — 2026-11-28

Nachprüfung 29z durch Codex — Klangpakete:
- **Rückzug eines wartenden Klangs:** Wird ein nur vorgemerktes Klangpaket zurückgezogen, erreicht es den Audio-Durchlauf nie — der Rückzug entfernt es, bevor ein Abgleich es veröffentlichen könnte (R29z-01).
- **Feste Arbeitsgrenze je Block:** Ein Klangpaket hat höchstens 128 Nachrichten und 32 KB (bisher 64 KB ohne Nachrichtengrenze) und wird in einem Block vollständig vor den Noten zugestellt. Der Katalog braucht höchstens 88 Nachrichten und 13,7 KB (nachgemessen an allen 9079 Klängen). Gemessen am echten Plug-in-Adapter, optimiert: ein Block mit dem größten erlaubten Paket und 512 Noten 0,07 ms, nur Noten 0,035 ms (R29z-02).

---

## [1.20.142] — 2026-11-28

Nachprüfung 29y durch Codex — Klangpakete:
- **Vorgemerkte Klänge gelten wie abgelegte:** Ein vorgemerktes Klangpaket merkt sich Belegung und Generation seiner Annahme. Ein Stopp oder Aus/Ein dazwischen lässt es ausfallen wie ein schon abgelegtes Paket; ein danach angenommenes kommt an (R29y-01).
- **Alte Vormerkung blockiert den neuen Klang nicht:** Eine Vormerkung des alten Instruments wird bei jedem Abgleich geprüft und verworfen, auch wenn der Audio-Durchlauf das vorige Paket gerade hält; der Klang des neuen Instruments wird angenommen (R29y-02).
- **Klangpaket und Noten in einem Eintritt:** Der Empfänger eines Instruments holt Klangpaket und Noten unter derselben Eintrittsmarke ab; ein überlappender Aufruf erreicht keins von beiden. Das Paket kommt im ersten zugelassenen Block vor dessen Noten (R29y-03).
- **Rückmeldungen gehen nicht verloren:** Jeder angenommene Auftrag hat seinen Ergebnisplatz sicher; ist der Speicher voll, wird nicht angenommen statt ein Ergebnis still zu verwerfen (R29y-04).
- Freeze-Durchlauftest mit begrenztem Aufbau und Nachweis beider Abweisungen (R29y-05). Lastmessung nach der Eintrittsmarke: gebunden 0,015/0,042 ms, ungebunden 0,009/0,027 ms (Median/Max, 512 Meldungen je Block, optimiert).

---

## [1.20.141] — 2026-11-28

Nachprüfung 29x durch Codex:
- **Klangpakete mit Auftragsnummer:** Jedes SysEx-Paket eines Katalogklangs bekommt eine eigene Nummer; Status und Rückzug gelten nur für diese Nummer. Beim Instrumentwechsel blockiert ein noch offenes Paket des alten Instruments das neue nicht mehr (es wird zurückgezogen, das neue kommt genau einmal an), eine verspätete Abfrage oder Frist des alten Pakets quittiert oder zieht das neue nicht mehr zurück. Steht ein Paket aus, wird ein weiteres vorgemerkt statt abgelehnt (R29x-01).
- **Ein Empfänger zur Zeit:** Die Warteschlange eines Instruments lässt nur einen abholenden Render-Durchlauf zur Zeit zu; ein überlappender kehrt sofort zurück und wird gezählt — ohne Warten, ohne Lock (R29x-02).
- **Tests:** Wechsel am echten Plug-in-Adapter mit fester Reihenfolge (A vor B und B vor A), je Block geprüft; Freeze-Wiederholung durch den echten Takt-Thread mit vollem Ring, eingereihter Lage und Host-Zeit — mit Gegenprobe (scheitert, wenn abgelehnte Meldungen nicht wiederholt werden) (R29x-03).

---

## [1.20.140] — 2026-11-28

Testprüfung 29 durch Codex:
- **Not-Aus-Kennung ohne Zusammenstoß:** Der Not-Aus trägt die volle Generation statt einer gekürzten. Bisher konnte nach 65 536 Generationen ein neuer Not-Aus für schon erledigt gehalten oder nach 32 768 Belegungen einem anderen Instrument zugeordnet werden. Ein Instrumentwechsel löscht jetzt den offenen Not-Aus des alten Instruments; der Render liest Belegung, Zustand und Belegung, damit ein Not-Aus nur der Belegung gilt, für die er gedacht war.
- **Neue Tests:** Gegenprobe zweier Not-Aus und der Kennung gegen 1.20.138/1.20.139 (scheitern dort, bestehen jetzt), Wechsel des Empfängers am echten Plug-in-Adapter mit zwei Test-Instrumenten (Anschlag, 16 × CC123, SysEx), Last des gebundenen Empfängers (gemessen, optimiert: Median 0,011 ms, Max 0,026 ms bei 512 Meldungen je Block; ungebunden 0,009/0,026 ms), Wiederholung abgelehnter Freeze-Meldungen im Takt-Thread (`TickKernel.freezeStep`, Verhalten unverändert).

---

## [1.20.139] — 2026-11-28

Nachprüfung 29w durch Codex:
- **Zwei Not-Aus kurz hintereinander verdecken sich nicht mehr:** Not-Aus und Verwerfen der geplanten Noten stehen jetzt in einem einzigen Wert und werden in einem Schritt gültig. Ein Audioblock sieht immer den Not-Aus, der zu seinem Stand gehört — nie einen, der erst noch kommt (R29w-01).
- **Auslaufender Empfänger rührt nichts Neues an:** Der Empfänger eines abgelösten Instruments holt keine Meldungen für das neue mehr aus der Warteschlange; sie bleiben für den neuen Empfänger liegen. Die Regel, wem Warteschlange und Warteliste gehören, steht in ENGINEERING (R29w-02).
- **Klänge (SysEx) mit derselben Bindung:** Ein Klangpaket für das neue Instrument wird vom alten Empfänger weder gesendet noch abgehakt, sondern zurückgelegt; das neue Instrument bekommt es genau einmal (R29w-03).
- Tests in `AUHostTests` und `SoundCatalogTests`.

---

## [1.20.138] — 2026-11-28

Nachprüfung 29v durch Codex — Not-Aus in einem Schritt, Empfänger fest gebunden:
- **Not-Aus und Entwerten in einem Schritt:** Stopp und Abschalten legen den Not-Aus-Auftrag ab, bevor die neue Generation gilt. Eine Note, die danach geplant wird, kommt deshalb immer erst nach dem Not-Aus und wird von ihm nicht abgeschnitten; ältere Noten kommen nur davor (R29v-01).
- **Jedes Instrument hört nur auf seine eigene Belegung:** Der Empfänger im Render-Durchlauf ist fest an die Belegung gebunden, für die er eingerichtet wurde. Ein alter Empfänger holt nichts mehr ab und hakt keinen Not-Aus ab; beim Neuladen gilt die neue Belegung, bevor der neue Empfänger hängt — ein alter Not-Aus erreicht das neue Instrument nicht (R29v-02).
- Tests prüfen den genauen Block der Zustellung (R29v-03).

---

## [1.20.137] — 2026-11-28

Nachprüfung 29u durch Codex — Not-Aus und Gültigkeit an einer Grenze:
- **Kein alter Ton nach dem Not-Aus:** Jeder Audioblock liest zuerst den Not-Aus-Auftrag und danach den abschließenden Stand von Generation und Belegung; beides gilt gemeinsam für den Not-Aus und alle übrigen Meldungen. Ein vor dem Not-Aus geplanter Anschlag erklingt nicht mehr hinter ihm (R29u-01).
- **Not-Aus eines eben geladenen Instruments geht nicht verloren:** Ein Auftrag für eine Belegung, die der Block noch nicht übernommen hat, bleibt offen; nur ein Auftrag einer abgelösten Belegung verfällt (R29u-02).
- Mehrere Aufträge derselben Belegung vor dem nächsten Block fallen zu einem zusammen. Der alte Not-Aus-Weg über die Warteschlange ist entfernt; Tests prüfen die Reihenfolge Not-Aus → neue Note im selben Block (R29u-03).

---

## [1.20.136] — 2026-11-28

Nachprüfung 29t durch Codex — Not-Aus der Instrumente auf einem Weg:
- Stopp und Abschalten schicken „All Notes Off“ nur noch über den Aufräumauftrag ohne Warteschlangenplatz — keine halb eingereihten Meldungen, keine doppelten (R29t-02).
- Der Auftrag gehört zum geladenen Instrument, nicht zum Ein-/Ausschalten: Aus und sofort wieder Ein behält ihn, ein neu geladenes Instrument bekommt ihn nicht. Er kommt genau einmal, am Blockanfang vor neuen Noten (R29t-01).
- Die Spitzenzahl der Zustellungen je Block zählt den Not-Aus mit (R29t-03).
- Tests in `AUHostTests`.

---

## [1.20.135] — 2026-11-28

Nachprüfung 29s durch Codex:
- **Not-Aus geht nicht verloren:** Ist die Warteschlange eines Instruments nach einem Stau voll, legen Stopp und Abschalten zusätzlich einen Aufräumauftrag ab, der keinen Platz in der Warteschlange braucht; der nächste Audioblock schickt „All Notes Off“ auf allen 16 Kanälen genau einmal (R29s-03). Abgewiesene Not-Aus-Meldungen werden gezählt.
- **Zustellgrenze festgelegt:** Im selben Block kommt an, was bis zum letzten Abholdurchgang eingereiht war und in Platz und Budget passt; der letzte Zählerstand entscheidet nur noch, was gültig ist. Später Eingereihtes folgt im nächsten Block (R29s-01).
- **Tests geschärft:** Wechsel und Panik erst mitten im Block, gemeinsames Budget über beide Durchgänge, Budget genau ausgeschöpft, voller Ring (R29s-02, R29s-04).

---

## [1.20.134] — 2026-11-28

Nachprüfung 29r durch Codex — Warteschlange der Instrumente:
- **Panik auf allen Kanälen in einem Block:** Maßgeblich für das Aufräumen ist jetzt der Stand nach dem ersten Leeren, auch wenn ihn eine eben entnommene Meldung vorgezogen hat. Die 16 „All Notes Off“ eines Abbruchs kommen auch bei fast voller alter Warteliste im selben Block an — soweit das gemeinsame Entnahmebudget reicht; der Rest folgt im nächsten Block (R29r-01).
- **Zweiter Wechsel im Block:** Nach dem zweiten Leeren gilt ein abschließender Zählerstand für die Ausgabe; eine dabei schon abgelöste Meldung wird nicht mehr gespielt (R29r-02).
- **Diagnose:** Entnahmezahl nach beiden Durchgängen, Rückstau höchstens einmal je Block (R29r-03).
- Tests in `AUHostTests`.

---

## [1.20.133] — 2026-11-28

Nachprüfung 29q durch Codex:
- **Messung korrigiert:** Im Lasttest aus 1.20.132 fiel der rückwärts sortierte Teil vor der Sortierung weg. Jetzt kommen die verbleibenden 64 Meldungen in umgekehrter Zeitfolge an (teure Sortierung), Füllstand und genau 64 Verdrängungen je Kanal und Zyklus werden außerhalb der Zeitmessung geprüft. Optimiert: Median 0,08 ms, Maximum 0,10 ms; ohne Überlauf Maximum 0,11 ms bei 1,33 ms Blockzeit (R29q-01).
- **Panik im selben Block:** Wechselt die Belegung eines Instruments mitten im Audioblock, während die Warteliste mit alten, zukünftigen Einträgen voll ist, fallen diese sofort, und ein zweites Leeren holt die eben eingereihte Panik (All Notes Off) noch in diesen Block (R29q-02).
- Doppelte Prüfungen bei der Zulassung entfernt (R29q-03).
- Tests in `FreezeReview5Tests`, `AUHostTests`.

---

## [1.20.132] — 2026-11-28

Nachprüfung 29p durch Codex:
- **Eine Prüfung für alle Meldungen:** Neu abgeholte Freeze-Meldungen kommen zuerst hinter den Vorrat; dann prüft FoF alte und neue Meldungen mit demselben Stand von Abspieldurchgang, Stoppzeit und eingefrorenem Audio und behält erst danach höchstens 64. Ein Stopp zwischen zwei Prüfungen oder eine schon gespeicherte, inzwischen unzulässige Meldung verdrängt keinen gültigen Start mehr (R29p-01).
- **Warteschlange der Instrumente:** Veraltete Einträge werden bei jedem Wechsel von Belegung oder Generation entfernt, nicht erst bei voller Liste (R29p-02).
- **Messung (Sortierlast nicht erreicht, siehe 1.20.133):** kombinierte Last (acht Kanäle, voller Vorrat in umgekehrter Zeitfolge plus 64 Neuankünfte über den Block verteilt, laufende Ausklänge, 50 Zyklen) im optimierten Lauf: Median 0,07 ms, Maximum 0,09 ms bei 1,33 ms Blockzeit — der umgekehrte Teil fiel vor der Sortierung weg. Der optimierte Lauf ist im Test beschrieben (R29p-03). Die Messung auf dem iMac mit dem ganzen Audiograph steht aus.
- Tests in `FreezeReview5Tests`.

---

## [1.20.131] — 2026-11-28

Nachprüfung 29o durch Codex:
- **Messung korrigiert und Last begrenzt:** Die Messung aus 1.20.130 erfasste nur 64 statt 256 Meldungen. Richtig gemessen (acht Kanäle mit vollem Vorrat im selben Audiozyklus) war die Arbeit zu groß: 0,78 ms, mit Überlauf 1,34 ms bei 1,33 ms Blockzeit (optimierter Code). Der Vorrat fasst jetzt 64 Meldungen — so viel, wie die Warteschlange je Block liefert —, und bei vollem Vorrat wird nur einmal je Block aufgeräumt. Neu gemessen: 0,10 ms, mit Überlauf 0,09 ms (R29o-01). Bei sehr langen Unterbrechungen ohne Ausgabe weichen die ältesten Meldungen.
- **Unzulässige Meldung verdrängt nichts:** Bei vollem Vorrat wird eine neue Meldung, die ohnehin verworfen würde (alter Durchgang, abgelöstes Audio, ab dem Stopp), aussortiert, bevor sie einen Platz beansprucht (R29o-02).
- **Volle Warteliste der alten Belegung:** Die Warteschlange der Instrumente entfernt bei voller Warteliste zuerst veraltete Einträge; zukünftig datierte alte Meldungen halten den ersten Start nach dem Einfrieren nicht mehr auf (R29o-03).
- Tests in `FreezeReview5Tests`.

---

## [1.20.130] — 2026-11-28

Nachprüfung 29n durch Codex:
- **Voller Vorrat:** Veraltete Freeze-Meldungen (abgelöstes Audio, beendeter Durchgang) werden vor dem Abholen entfernt, auch in Blöcken ohne Ausgabe; ist der Vorrat nur mit gültigen Meldungen voll, weicht die älteste, nicht der neue Einstieg (R29n-01).
- **Abgelehnte Meldung:** Nimmt die Warteschlange einen Start oder Schnitt nicht an (z. B. ganz ohne Audioblöcke), wiederholt der Takt-Thread ihn beim nächsten Puls — ein Start dann mit der aktuellen Lage in der Schleife.
- **Gemessen (fehlbefüllt, siehe 1.20.131):** Der erste Audioblock nach vollem Rückstand (angegeben 256 Meldungen, tatsächlich nur 64 im gemessenen Aufruf; 64 Frames, acht Kanäle nacheinander) brauchte im Debug-Build höchstens 0,34 ms bei 1,33 ms Blockzeit (R29n-02).
- Tests in `FreezeReview5Tests`.

---

## [1.20.129] — 2026-11-28

Nachprüfung 29m durch Codex — Freeze-Starts warten in einem eigenen Vorrat:
- Jeder Audioblock holt die Freeze-Meldungen ab und legt sie in einen Vorrat; die Warteschlange davor läuft auch bei langen Unterbrechungen nicht voll, ein neuer Start geht nicht verloren (R29m-03).
- Stimmen verteilt nur ein Block, der das passende eingefrorene Audio hält — und nur mit Meldungen genau dieses Audios. Meldungen für ein eben neu eingefrorenes Audio warten im Vorrat, bis es da ist (R29m-01).
- Nachgeholte Meldungen liegen auf demselben Sample-Raster wie pünktliche; mehrere Nachholschritte verschieben nichts, Starts im selben Sample gelten als gleichzeitig (R29m-02).
- Tests in `FreezeReview5Tests`.

---

## [1.20.128] — 2026-11-28

Nachprüfung 29l durch Codex:
- **Ende genau am nächsten Start:** Eine Stimme, die genau dort endet, wo der nächste Start liegt, macht ihren Platz frei (R29l-01).
- **Starts auf halben Frames:** einmal gerastert, überall gleich (halbe Frames runden nach oben) — kein übersprungenes erstes Sample, auch an Blockgrenzen (R29l-02).
- **Gleichzeitige Starts:** Wird eine noch stumme Stimme am eigenen Beginn verdrängt, erklingt sie nicht (R29l-03).
- **Blöcke ohne Ausgabe** (anderes Audiogerät, noch kein Take) holen keine Starts mehr ab; der nächste ausgebende Block führt die Stimmen bis zu jedem verspäteten Start nach und entscheidet dann über Plätze — gleich wie ohne den stillen Block (R29l-04).
- Tests in `FreezeReview4Tests`/`FreezeReview5Tests`.

---

## [1.20.127] — 2026-11-28

Nachprüfung 29k durch Codex — Freeze spielt jeden Audioblock abschnittsweise:
- Der Block wird bis zum jeweils nächsten Start oder Schnitt gespielt; erst dort entscheidet FoF über Plätze und Verdrängung — mit den Stimmen, die zu diesem Zeitpunkt noch klingen. Eine Stimme, die kurz davor natürlich endet, macht ihren Platz frei; auch wenn alle Reserveplätze belegt sind, bleibt alles bis zum auslösenden Start hörbar (R29k-01, R29k-02).
- Tests in `FreezeReview5Tests` (neun Starts, natürliches Ende vor einem Start, jeweils mit verschiedener Blockaufteilung).

---

## [1.20.126] — 2026-11-28

Nachprüfung 29j durch Codex:
- **Start nach dem Stopp:** Ein Freeze-Start am oder nach dem bekannten Stopp wird verworfen, bevor er eine klingende Stimme verdrängt oder schneidet (R29j-01).
- **Verdrängung zur richtigen Zeit:** Sind alle vier Stimmen belegt, blendet die früheste erst ab dem Zeitpunkt des neuen Starts aus — nicht schon ab Beginn des Audioblocks. Dafür gibt es doppelt so viele Plätze wie Stimmen; das Ergebnis hängt nicht mehr von der Blockaufteilung ab (R29j-02).
- Tests in `FreezeReview5Tests`.

---

## [1.20.125] — 2026-11-28

Nachprüfung 29i durch Codex — Freeze: erst sammeln, dann zulassen, dann in Zeitordnung anwenden:
- **Sitzung und Stoppzeit als Paar:** FoF liest Abspieldurchgang und dessen Ende gemeinsam. Ein alter Start hinter seinem Stopp erklingt auch dann nicht, wenn der Neustart mitten in den Audioblock fällt (R29i-01).
- **Alte Meldungen wirken nicht auf neue Stimmen:** Schnitte und Starts eines beendeten Durchgangs werden verworfen, bevor sie eine Stimme berühren oder einen Platz belegen (R29i-02).
- **„Schon erklungen“ heißt jetzt wirklich erklungen:** Nur eine Stimme, die mindestens ein Sample ausgegeben hat, wird an der Sitzungsgrenze ausgeblendet; eine noch stumme endet (R29i-03).
- **Mehr als vier Starts:** Platzvergabe nach Zeit, nicht nach Ankunft (R29i-04).
- Tests in `FreezeReview5Tests`; `stopReleasesThePublishedSongPlan` prüft jetzt auch, dass kein Bundle mehr veröffentlicht ist.

---

## [1.20.124] — 2026-11-28

Nachprüfung 29h durch Codex:
- **Stopp und Neustart im selben Audioblock:** Ob ein Freeze-Start zur alten oder neuen Sitzung gehört, entscheidet FoF erst nach dem Abholen. Der erste Start der neuen Sitzung geht nicht verloren; ein wartender Start der alten bleibt stumm (R29h-01).
- **Reihenfolge von Schnitt und Start:** Schnitte wirken nach ihrer Zeit, nicht nach der Reihenfolge, in der sie ankommen (R29h-02).
- **Schnitt am Inhaltsende:** Ob ein Schnitt den Ausklang trifft, rechnet FoF ab der tatsächlichen Abspielstelle — schwankende Gerätezeit verschiebt die Entscheidung nicht mehr (R29h-03).
- **Speicher beim Stopp:** Nachgewiesen, dass ein Stopp ohne Folgestart den abgespielten Songplan bereits freigibt (R29h-04, Test).
- Tests in `FreezeReview5Tests`.

---

## [1.20.123] — 2026-11-28

Nachprüfung 29g durch Codex — Freeze: Startzeit, Sitzung und Ausblenden als eine Zeitachse:
- **Block ohne Zeitangabe:** gibt Stille aus und verändert nichts; der nächste Block mit Zeit spielt an der richtigen Stelle weiter (R29g-01).
- **Stopp und sofortiger Neustart:** Jeder Freeze-Start trägt seine Transportsitzung. Ein noch wartender Start der alten Sitzung erklingt in der neuen nie; ein Start hinter dem Stopp- oder Songende beginnt nicht (R29g-02).
- **Ausblenden über Lücken:** Eine begonnene Ausblendung läuft in der Zeit weiter, auch wenn Audioblöcke ausbleiben — ein ausgeklungener Kanal kehrt nicht zurück (R29g-03).
- **Startzeit:** Die Lage eines Starts richtet sich nach seiner geplanten Zeit, nicht danach, welcher Audioblock ihn zuerst abholt (R29g-04).
- **Speicher beim Stopp:** Nach dem Stopp hält nur noch das aktuelle Pattern seine MIDI-Zwischenspeicher (R29g-05).
- Tests in `FreezeReview5Tests` (Suite `FreezeTests`).

---

## [1.20.122] — 2026-11-28

Nachprüfung 29f durch Codex — Freeze-Stimmen in Systemzeit:
- **Kein Start geht beim Quellwechsel verloren:** Eine Freeze-Stimme ist an die Systemzeit ihres Starts gebunden, nicht an die Audioblöcke einer Quelle. Ein Block, der nicht ausgeben kann (anderer Take, andere Abtastrate, alte Quelle), ändert keine Stimme; der nächste passende Block spielt sie an der richtigen Stelle. Beim Quellwechsel enden keine Stimmen mehr (R29f-01).
- **Ausklang:** Ob ein Folgestart den vorigen noch im Inhalt trifft (ausblenden) oder schon im Ausklang (weiterklingen), entscheidet die Lage zum Zeitpunkt des Folgestarts — auch wenn beide Starts gewartet haben (R29f-02).
- **Zwischenspeicher:** gilt nur für die gerade gespielten Patterns; die übrigen geben ihn beim nächsten Abspielstand frei. Freeze prüft MIDI-Spuren über einen Änderungszähler, ohne Noten aufzubauen. Längenänderungen leeren ihn sofort (R29f-04).
- Tests `FreezeReview5Tests` (Suite `FreezeTests`).

---

## [1.20.121] — 2026-11-28

Nachprüfung 29e durch Codex:
- **Freeze nach Gerätewechsel:** Nur die zuletzt angelegte Abspielquelle eines eingefrorenen Kanals darf Starts entnehmen und Stimmen weiterspielen; eine auslaufende alte Quelle (andere Abtastrate) gibt Stille aus und berührt nichts. Beim Quellwechsel enden die Stimmen der alten (R29e-01).
- **Ausklang:** Liegen zwei Starts im selben Audioblock, klingt der erste im Ausklang weiter — wie bei zwei Blöcken (R29e-02).
- **MIDI-Spuren:** Noten hinter dem Ende einer Region oder der Schleife zählen nicht zur Lesegrenze und verdrängen keine hörbare Note. Gemessen: gut eine Million verdeckte Noten und eine hörbare: 95 ms Aufbau im Debug-Build, einmal je Änderung (R29e-03).
- **Speicher:** Der Zwischenspeicher der MIDI-Spuren gilt nur für die Wiedergabe (teilt sich das Array mit dem Abspielstand); der Export füllt ihn nicht, eine Änderung leert ihn (R29e-04).
- Tests `FreezeReview4Tests` erweitert (u. a. A-Start nach dem Annehmen, dann Bind B).

---

## [1.20.120] — 2026-11-28

Nachprüfung 29d durch Codex — Freeze-Wiedergabe neu geordnet:
- **Jeder Start gehört zu seinem Take:** Ein Start trägt die Kennung des Takes, für den er gemeldet wurde. Lage (Vorlauf, Einstieg mitten in der Schleife) und Audio bestimmt erst dieser Take. Ein alter Start kann keinen neuen Take starten; ein neuer Start wird weder gegen den alten Take geprüft noch verworfen, auch wenn gerade kein Take gehalten wird (R29d-01, R29d-02).
- **Spurplätze im ersten Abspielstand:** Plätze, die keine Spur mehr braucht (z. B. die Freeze-Spur eines eben aufgetauten Kanals), werden vor dem Bau freigegeben; wieder gebrauchte Spuren bekommen sofort ihren Platz (R29d-03).
- **Gezieltes Auftauen:** Wird die Spurgrenze überschritten, taut nur der Kanal auf, der im betroffenen Pattern Plätze spart (R29d-04).
- **MIDI-Bau:** Das Ergebnis je Spur wird bis zur nächsten Änderung zwischengespeichert. Erreicht FoF die Lesegrenze (rund eine Million Noten), meldet die Statusleiste das eigens, nicht als ausgelassene Noten (R29d-05).
- **Anzeige:** Ein Paket gilt nur als Fortsetzung, wenn das vorige Paket desselben Pulses angekommen ist (R29d-06).
- Tests `FreezeReview4Tests` (Suite `FreezeTests`).

---

## [1.20.119] — 2026-11-28

Nachprüfung 29c durch Codex:
- **Freeze beim Wechsel des Takes:** Kommt der Start des neuen Takes, während ein Audioblock noch den alten hält, klingt er nicht aus dem alten und geht nicht verloren; er beginnt still und klingt ab dem nächsten Block aus dem neuen (R29c-01).
- **Spurgrenze auf jedem Weg:** Würde ein Pattern durch Verschieben, Rückgängig, Wiederholen oder Einfügen mehr Plätze im Takt-Thread brauchen als erlaubt, taut vor dem nächsten Abspielstand ein eingefrorener Kanal auf; die Bearbeitung bleibt (R29c-02).
- **Speicher nach dem Löschen:** Der Take eines gelöschten eingefrorenen Kanals wird freigegeben, sobald ihn die Audioausgabe losgelassen hat, auch ohne neuen Kanal auf diesem Platz (R29c-03).
- **Meldung „Noten nicht gespielt“:** zählt nur Noten, die sonst klingen würden; Noten hinter dem Schleifenende zählen nicht. Beim Bau sieht FoF höchstens rund eine Million Noten je Spur an (R29c-04).
- **Anzeige:** Ein Folgepaket gespielter Töne schließt nur an das Paket desselben Pulses an (R29c-05).
- Tests `FreezeReview3Tests` (Suite `FreezeTests`).

---

## [1.20.118] — 2026-11-28

Nachprüfung 29b durch Codex:
- **Learn:** Nach vielen Reglerbewegungen auf einmal (voller Puffer) lernt Learn wieder weiter. Jede Learn-Sitzung hat ihren eigenen Puffer; eine späte Meldung einer alten Sitzung kann nichts Falsches zuweisen (R29b-01, R29b-08).
- **Freeze-Speicher:** Die Grenze von 1,5 GB zählt, was wirklich belegt ist: ein abgebrochenes Einfrieren, bis seine Berechnung zurück ist, und ein alter Take, bis er freigegeben ist (R29b-03).
- **Spurplätze:** Nach dem Einfrieren lässt FoF nur so viele neue Spuren zu, wie Plätze im Takt-Thread frei sind; die Prüfung läuft vor dem Umschalten (R29b-04).
- **Abspielen:** Jede Freeze-Quelle hat ihre eigene Uhr; eine alte Quelle desselben Kanals stört die neue nicht. Neue Auslöser treffen nur den neuen Take (R29b-02).
- **Klangkatalog:** Ändert ein Katalogklang das Instrument erst kurz nach dem SysEx-Paket, gilt diese Änderung als Klangänderung (Freeze bricht ab oder taut auf) (R29b-05).
- **Notenregeln:** Freeze setzt die Mindestdauer (MIDI 5 ms, Steps 10 ms wie der Takt-Thread) vor dem Notenbuch, ein Neuanschlag kürzt also endgültig. Export: Controller hinter dem Songende fallen weg (R29b-06, R29b-07).
- **Grenzen:** Ist das Gesamtbudget eines Pulses erschöpft, zählt der Takt-Thread den Rest auf einmal. Beim Bau hört FoF nach 131 072 Noten je Spur auf zu lesen; die Meldung nennt beide Grenzen (R29b-09).
- **Anzeige:** Mehr als acht Töne eines Pulses: die Anzeige hält bis zum spätesten Ende (R29b-10).
- Tests `FreezeReview2Tests` (Suite `FreezeTests`), `Review29bTests`.

---

## [1.20.117] — 2026-11-28

Übrige Punkte der Codex-Prüfung 29:
- **Export für Logic:** Loop-Dateien mit gleichem Kanalnamen überschreiben sich nicht mehr (`Drums.caf`, `Drums 2.caf`); die Übersicht nennt die Datei (R29-06).
- **Gleiche Notenregeln überall** (R29-07): Export und Freeze spielen überlappende gleiche Töne wie die Wiedergabe (Neuanschlag, der spätere Schluss bleibt). Drones werden im Export nicht neu angeschlagen. Noten enden spätestens am Songende. Kürzeste Note 5 ms wie im Takt-Thread.
- **Taktart** (R29-09): Auch sehr kurze MIDI-Schleifen (z. B. ein Takt 1/8) folgen beim Wechsel der Taktart. Ist Spur 1 eine MIDI-Spur, wechselt das Pattern „am Ende von Spur 1“ dort, wo ihre Schleife von vorn beginnt, auch wenn du sie im Lauf verkürzt.
- **Freeze und Spur 1:** Ist der Kanal von Spur 1 eingefroren, behält Spur 1 ihren Platz, damit der Patternwechsel am Ende von Spur 1 weiter stimmt. Freeze wird abgelehnt, wenn sonst die Spurgrenze überschritten würde.
- **Gesamtgrenze** (R29-10): Höchstens 1024 MIDI-Noten je Zeitpunkt über alle Spuren; die Statusleiste meldet Ausgelassenes. Gemessen mit 20 Spuren × 64 Noten: 0,9 ms im Takt-Thread. Mehr als acht Töne eines Pulses gehen bei Stopp alle aus. Beim Bau sammelt FoF höchstens 131 072 Noten je Spur.
- **Learn** (R29-12): Die Plug-ins melden in einen festen Puffer (auch aus dem Audio-Thread sicher). Tauscht du währenddessen ein Plug-in oder den Ausgang, bricht Learn ab; nach einem Projektwechsel wird nichts mehr zugewiesen.
- Tests `Review29Tests`, `MeterLoopTests` (zwei neue).

---

## [1.20.116] — 2026-11-28

Nachbesserung Freeze nach Codex-Prüfung 29:
- **Klang:** Vor dem Einfrieren schließen sich die Plug-in-Fenster des Kanals. Öffnest du während des Einfrierens oder danach einen Editor oder setzt die KI einen Klang, bricht das Einfrieren ab bzw. der Kanal taut auf (R29-02).
- **Projektwechsel:** Laden oder Neu bricht laufendes Einfrieren ab; nichts landet im neuen Projekt (R29-02).
- **Solo:** Ist eine von mehreren Spuren desselben Instruments solo, rechnet Freeze nur diese, wie beim Hören. Ein anderes Solo taut auf (R29-03).
- **Gerätewechsel:** Nach einem Wechsel der Abtastrate wird die Freeze-Quelle neu angelegt; erneutes Einfrieren klingt wieder. Kanäle mit eigener Abtastrate lassen sich nicht einfrieren (R29-04).
- **Speicher:** Höchstens 1,5 GB für alle eingefrorenen Kanäle zusammen, vorher geprüft, mit Meldung. Das Audio wird ohne zweite Kopie übernommen. Eine ungültige Latenzangabe eines Plug-ins bricht nicht mehr ab (R29-05).
- **Abspielen:** Fester Rechenaufwand je Audioblock, Stille statt Warten, wenn der Take gerade wechselt. Ein zweiter gleichzeitiger Leser spielt Stille. Stopp und sofortiger Neustart: der Ausklang der alten Wiedergabe blendet aus (R29-01, R29-08).
- **Spurplätze:** Spuren eines eingefrorenen Kanals belegen keinen Platz im Takt-Thread; eine Freeze-Spur gibt es nur in Patterns mit Audio. Freeze kann die Grenze von 256 Spuren so nicht mehr reißen (R29-08).
- **Aux und CC:** Ein neuer Aux-Ausgang taut den Kanal auf. Eine CC-Spur hält ihr Instrument wach, damit seine Regler ankommen (R29-13).
- Human Feel plant den Vorlauf nach der tatsächlichen Länge jedes Steps (lange Gruppen) und Freeze nach dem frühesten Nudge (R29-11, Teil von R29-07).
- Die Offline-Berechnung startet sich einmal neu, wenn die Audio-Engine sie unterbricht.
- Tests `FreezeReviewTests` (in der Suite `FreezeTests`).

---

## [1.20.115] — 2026-11-28

- **Budget je Puls für MIDI-Spuren** (Codex R28-05):
  - Höchstens 64 Noten je Spur auf einem Zeitpunkt (Puls).
  - Gleiche Töne zur selben Zeit (überlappende Regionen, „Schleife füllen“, Overdub) werden zusammengelegt; der längere bleibt.
  - Was darüber liegt, wird nicht gespielt, und die Statusleiste sagt es mit Spur und Anzahl.
- **Gemessen** (ungünstigster Fall): 16 Spuren mit je 64 Noten auf demselben Puls, also 1024 Anschläge. Der Takt-Thread braucht dafür 1,2 ms (Debug-Build, MacBook), ein Puls dauert bei 120 BPM 20,8 ms. Jedes Anschlagen bekommt sein Loslassen.
- Technisch:
  - Flacher Ereignissatz mit skalarem Ton (`MIDIEventSnapshot.pitch` statt Liste je Note).
  - Die Anzeige sammelt die Töne eines Pulses zu Einträgen mit je acht Tönen (`FiredNotes`).
  - Grenzen `MIDITime.maxNotesPerPulse`/`maxEventsPerLane`, `LaneData.midiEventsBudgeted`.
  - Tests `PulseBudgetTests`.

---

## [1.20.114] — 2026-11-28

- **Human Feel:**
  - **Nudge je Step:** neuer Regler NUDGE% im Step-Fenster und im Mehrfacheditor. Er setzt den Step früher oder später, um bis zu einen halben Step. Früher als 50 ms vor dem Step geht nicht (so weit plant der Takt voraus — wie beim Spurversatz).
  - **Humanize je Spur:** im FEEL-Fenster zwei Regler, ±ms (bis 30 ms) und ±VEL (bis 40). Jeder Anschlag weicht zufällig in beide Richtungen ab. Die Taste zeigt „~“, wenn Humanize an ist. Mit Undo.
  - Gilt für Step-Spuren; MIDI-Aufnahmen bleiben, wie gespielt.
  - Export für Logic und Freeze übernehmen Nudge und Humanize (einmal ausgewürfelt).
- Projektformat: optionale Schlüssel `nudge` (Step) und `humanize` (Spur), nur geschrieben, wenn gesetzt; ältere Versionen ignorieren sie.
- Technisch: `StepSnapshot.nudge`, `TrackSnapshot.humanTime/humanVelocity`, Tick-PRNG nur bei eingeschaltetem Humanize (Zufallsfolge sonst unverändert), Clock-Vorlauf aus `earliestFeel()` (Versatz, negativer Nudge, Humanize). Tests `HumanFeelTests`.

---

## [1.20.113] — 2026-11-28

- **Freeze wie in Logic** (Stephan: „freeze in fof integrieren? also freeze wie in logic“): im Kanalzug im Menü des Instruments **Einfrieren**. FoF lädt eine Kopie von Instrument und eingeschalteten Effekten mit demselben Klang und berechnet je Pattern die Noten aller Spuren dieses Kanals schneller als in Echtzeit — die laufende Wiedergabe merkt davon nichts. Danach spielt der Kanal das berechnete Audio, das Plug-in rechnet nicht mehr. Fader, EQ, Panorama, Stumm/Solo des Kanals bleiben live.
  - Je Pattern eine Schleife, so lang, bis alle Spuren des Kanals wieder gemeinsam am Anfang stehen (16 gegen 15 Steps: 15 Takte; höchstens 64 Takte). Ausklänge (Hall, Release) laufen unter der nächsten Schleife weiter wie beim Plug-in.
  - **Auftauen** von Hand im selben Menü — und automatisch, sobald sich etwas am Klang des Kanals ändert (Noten, Steps, Spuren, Stumm, Tempo, Swing, Taktart, Effektkette, Überbrücken, Audiogerät) oder das Plug-in gebraucht wird (Editor öffnen, Vorhören, MIDI-Aufnahme, KI-Klang, Klangsuche). Eine Meldung sagt es.
  - Eingefrorene Kanäle spielen nicht vom Keyboard. Wahrscheinlichkeit und Zufall sind einmal ausgewürfelt (wie in Logic).
  - Das Projekt merkt sich den Zustand (optionaler Schlüssel `frozen` am Kanal); nach dem Laden friert FoF den Kanal wieder ein, sobald das Instrument bereit ist.
  - Nicht einfrierbar: Kanäle mit Aux-Ausgängen und Aux-Kanäle.
- **MIDI-Spur beim Taktartwechsel** (Codex R28-09, Stephans Entscheidung): die Schleife behält die Zahl der Takte (vier Takte 4/4 → vier Takte 3/4). Was danach hinter dem Ende liegt, bleibt erhalten, wird abgedunkelt gezeichnet (Regionsspur, Piano Roll) und klingt nicht; zurück auf die alte Taktart klingt es wieder. Die Lage der Schleife folgt immer der Zeit seit Patternbeginn — auch, wenn man die Länge während der Wiedergabe ändert (vorher lief die alte Lage weiter, und eine danach eingefügte Spur stand anders).
- Behoben (Export für Logic, 1.20.112): der Export belegte Wiedergabeplätze für die Spuren aller Patterns; bei sehr vielen Spuren konnten danach Spuren stumm bleiben.
- Technisch: `FreezeRenderer` (Offline-AVAudioEngine, eigene Host-Blöcke, Latenz vorn abgeschnitten), `FreezeTake`/`FreezeCore` je Kanal-Slot (Stimmen, Hazard, Warteschlange), Lane-Payload `.frozen`, Fingerabdruck je Pattern (`validateFreezes` vor jedem Snapshot). Tests `FreezeTests`.

---

## [1.20.112] — 2026-11-27

- **Für Logic exportieren…** (Ablage-Menü, Stephan): legt einen Ordner an mit
  - einer **MIDI-Datei**: je FoF-Spur eine benannte Spur, Tempo, Taktart je Abschnitt, Patternnamen als Marker; Reihenfolge wie der Song (ohne Song jedes Pattern mit Inhalt, bis alle Spuren einmal durch sind, höchstens 16 Takte). Die Noten folgen den Regeln der Wiedergabe: Steplängen und Gruppen, Richtung, Swing, Spurversatz, Ratchets, Gate, Halten, Drone, Akkorde, MIDI-Regionen, Stumm/Solo; Zufall und Wahrscheinlichkeit einmal ausgewürfelt. CC-Spuren als Controller-Daten;
  - je Plug-in dem Klang als **`.aupreset`** (in Logic im Plug-in-Kopf „Laden…“);
  - den **Audio-Loops** als CAF;
  - einer **Übersicht**: Kanäle, Instrument, Effekte, Fader, Panorama, Spuren, und für CC-Spuren auf Plug-in-Reglern, welche CC-Nummer in Logic welchem Regler zuzuweisen ist (eine MIDI-Datei kann keine Plug-in-Automation tragen).
- Technisch: `LogicExport` (reine Berechnung aus `PatternSnapshot`, Standard-MIDI-Datei Typ 1, 960 Ticks/Viertel), `SequencerEngine.exportForLogic(into:name:)`, `buildPatternSnapshot` intern. Tests `LogicExportTests`.

---

## [1.20.111] — 2026-11-27

- **Messung Plug-in-Hosting** (Leistungspaket, Teil 3): Hilfsprozess gegenüber eigenem Prozess, Surge XT ohne Noten, 256 Frames @ 48 kHz, MacBook: 1 Instanz 24 gegen 17 µs je Block, 4 Instanzen 87 gegen 67 µs, 8 Instanzen 183 gegen 127 µs (Blockzeit 5333 µs). Der Prozessaustausch kostet rund 7 µs je Plug-in und Block.
- **Entscheidung:** keine Verteilung des Mixers auf mehrere Kerne. Sie senkt die Gesamtlast nicht, die schweren Plug-ins (Emulatoren) rechnen schon mehrfädig, und sie würde den Kern der Audioausgabe und das Timing berühren. Wirksam sind ruhende Instrumente (1.20.109) und wahlweise der eigene Prozess (1.20.110).
- Technisch: `PluginHostingCostBenchmark` (nur mit `TEST_RUNNER_FOF_BENCH=1`), Ergebnis `fof-plugin-hosting-cost.txt`.

---

## [1.20.110] — 2026-11-27

- **Plug-ins im eigenen Prozess (je Plug-in, je Rechner):** Im Auswahlmenü eines Instrument- oder Effektplatzes „Im eigenen Prozess laden“. Dann läuft das Plug-in direkt in FoF statt im Hilfsprozess von macOS — ohne Austausch zwischen zwei Prozessen bei jedem Audioblock, auf älteren Macs spürbar leichter. Preis: stürzt das Plug-in ab, schließt sich FoF. Instrumente laden beim Umschalten sofort neu (Klang bleibt), Effekte ab dem nächsten Laden (CC-Ziele bleiben gültig). Standard bleibt der Hilfsprozess.
- Signatur: `com.apple.security.cs.disable-library-validation` (fremd signierte Plug-ins), `allow-jit` und `allow-unsigned-executable-memory` (Emulatoren wie Osirus, Xenia, JE8086 übersetzen zur Laufzeit).
- Technisch: `PluginLifecycle.runsInProcess/setRunsInProcess` (UserDefaults `pluginsInProcess`, `componentKey`), `instantiate` ohne `.loadOutOfProcess`, `InstrumentRack.setRunsInProcess`. Tests `InProcessPluginTests` (AUReverb2, Surge XT falls installiert).

---

## [1.20.109] — 2026-11-27

- **Ruhende Instrumente (wie Logic):** Ein Instrument, das keine Spur im laufenden oder vorgemerkten Pattern oder im Song spielt, rechnet nach 3 s Stille nicht mehr. Im Kanalzug steht dann „ruht“. Es wacht sofort auf, sobald es gebraucht wird: Patternwahl, Song, Stummschaltung aufheben, Keyboard-Fokus, Vorhören, Editor öffnen. Spart vor allem bei Emulatoren (Osirus, Xenia, JE8086) viel Rechenleistung. Abschaltbar in den Einstellungen („Unbenutzte Instrumente ruhen lassen“).
- Hinweis: „Instrument ausschalten“ im Kanalzug sperrt nur die Noten, das Plug-in rechnet weiter; ruhen lässt es FoF, wenn keine Spur es braucht.
- Technisch: `Live.sleeping`, `rewire` trennt Instrument und Kette vom Gain, `InstrumentRack.updateSleep(wakeOnly:)` im Wächter (4 Hz) und vor jedem Snapshot, `wake` beim Vorhören/Editor, `SequencerEngine.instrumentChannelsInUse` (Spuren mit Inhalt, nicht stumm; aktuelles, vorgemerktes Pattern, Song; Keyboard-Fokus). Kanäle mit Aux-Abgängen ruhen nicht. Tests `InstrumentSleepTests`.

---

## [1.20.108] — 2026-11-27

- **Learn für CC-Spuren** (Stephan): Taste „Learn“ im Kopf einer CC-Spur auf einem Instrumentenkanal. Danach einfach den gewünschten Regler im Plug-in bewegen — er wird das Ziel der Spur, ein Undo-Schritt. Ist kein Editor des Kanals offen, öffnet sich das Instrument. Regler, die sich von selbst bewegen (LFO, Hüllkurve), und die Ziele der CC-Spuren dieses Kanals zählen nicht. Esc, ein zweiter Klick oder 30 s ohne Bewegung brechen ab. Instrument und Effekte des Kanals gehen beide.
- **„NEU“ heißt jetzt „MITTE“** (EN „CENTER“) und erklärt sich im Tooltip: alle Steps auf den Mittelwert 64.
- Technisch: `ParameterLearn` (eigenes Zustandsobjekt, Beobachter der Parameterbäume, Anfangsruhe 0,4 s, Sitzungsnummer), `SequencerEngine.toggleParameterLearn`, `InstrumentRack.learnSources/anyEditorOpen`, `CCLearnButton`, `showTransportHint(_:beep:)`. Tests `ParameterLearnTests`.

---

## [1.20.107] — 2026-11-27

- **Effekte ziehen unter macOS 12:** Auf dem iMac begann das Ziehen eines Effektplatzes nie; Verschieben und Tauschen im Kanalzug gingen deshalb nicht. Jetzt beginnt das Ziehen in AppKit selbst, auf allen Systemen gleich. Klick auf das linke Feld schaltet weiter ein/aus, Klick in die Mitte öffnet den Editor, das rechte Feld öffnet die Auswahl.
- **Klänge durchsuchen:** Ohne laufende Audio-Diagnose fragt FoF bei einem Klangwechsel im Plug-in nichts mehr beim Plug-in nach (jede Rückfrage ging an den Hilfsprozess).
- Technisch: `HoverTracker` mit Nutzlast übernimmt Klick und Ziehen (`NSDraggingSource`, Schwelle 3 pt); `.onDrag` am Effektplatz entfällt, das Ablageziel bleibt `EffectDropDelegate`. Test `MixerSlotDragTests`.

---

## [1.20.106] — 2026-11-27

- **Projekt mit fehlendem Plug-in:** Ein auf diesem Rechner nicht installiertes Plug-in bleibt nur selbst grau. Bisher konnte es unter macOS 12 das Laden aller folgenden Plug-ins und die Wiedergabe blockieren (iMac, Projekt mit „UADx Lion 68“, das dort fehlt).
- Technisch: `PluginLifecycle.instantiate` prüft vorher mit `AudioComponentFindNext`, ob die Komponente registriert ist; sonst sofort nil ohne Auftrag an `AUHostingServiceXPC`. Diagnose `loadError` „not installed“. Test `missingPluginFailsAtOnceWithoutLoading`.

---

## [1.20.105] — 2026-11-26

Abschluss Paket 2 nach Codex-Prüfung 28j:
- **Aufnahmespur während der Wiedergabe wechseln:** Die erste Note auf der neuen Spur geht nicht mehr verloren. Der Abschluss der alten Spur nimmt nur noch deren eigene Tasten.
- **Ganz kurzer Start und Stopp:** Die Stoppgrenze bleibt erhalten, bis alle Pulse dieser Wiedergabe verarbeitet sind. Ein Puls nach dem Stopp öffnet keine Aufnahme mehr, und die Aufnahme bleibt nicht offen hängen.
- **Aus- oder Umschalten unter starker Last:** Der letzte Puls der alten Spur wird im selben Durchgang mit abgeholt.
- Bekannte Grenzen (dokumentiert in ENGINEERING): Spielen während eines Pulsverlusts, Noten im Fenster eines negativen Spurversatzes beim Stoppen, Hinweis „vor dem hörbaren Beginn“ bei abgebrochenem Start.
- Technisch: feste Kante eines abgeschlossenen Schlüssels nur für dessen Generationen (`stepFinished`), Stoppeinträge bleiben bei wartenden Pulsen der Sitzung, `tickDone` vor dem Abholen gelesen (`tickDoneSeen`). Tests `MIDITakeContractTests` (37).

---

## [1.20.104] — 2026-11-25

Nachbesserung Paket 2 nach Codex-Prüfung 28i — der Takt-Thread meldet, wie weit er ist:
- **Keine Zuordnung nach der Uhr:** Eine Note wird erst eingeordnet, wenn der nächste Puls gemeldet ist. Auch ein kurz hängender Takt-Thread kann eine Note nicht mehr ins falsche Pattern legen.
- **Echter Pulsabstand:** Bei externer Clock zählt der tatsächliche Abstand zweier Pulse, nicht der erwartete.
- **Pulsverlust:** Fehlt ein Puls, endet die Aufnahme genau dort; danach beginnt eine neue, mit Hinweis.
- **Kurz vor dem Ausschalten gespielt:** Wird jetzt zuverlässig geschrieben, die Aufnahme arbeitet weiter, bis alles erledigt ist. Bleibt die externe Clock aus, schließt sie nach einer halben Sekunde.
- **⌘Z genau beim externen Stopp:** wartet mit Hinweis, bis der Stopp übernommen ist.
- **Taktzahl während der Aufnahme geändert:** davor und danach je eine eigene Aufnahme, Lage nach der neuen Länge.
- **Spurversatz:** Die Aufnahme beginnt dort, wo die Spur hörbar wird (Stephan).
- Technisch: `MIDIPulseRecord.seq`, `MIDIRecordLink.tickStarted/tickDone`, Lauf mit Klangzeit des Folgepulses und Schleifenlänge, feste Kanten (Ruhe, Tick nach dem Zurückziehen, 500 ms), `transportIdle`/`transportStopping`. Tests `MIDITakeContractTests` (35).

---

## [1.20.103] — 2026-11-25

Nachbesserung Paket 2 nach Codex-Prüfung 28h — MIDI-Aufnahme entscheidet nur über bekannte Zeit:
- **Rückgängig während der Aufnahme:** Auch eine noch nie abgeholte Aufnahme wird zuerst sauber abgeschlossen und dann zurückgenommen. Während ein Stopp noch abgeschlossen wird, wartet Rückgängig mit Hinweis.
- **Ausschalten:** Schon vorausgeplante Pulse öffnen danach keine neue Aufnahme; die Aufnahme schließt auch, wenn die externe Clock ausbleibt.
- **Keine Zuordnung über eine unbekannte Grenze:** Eine Note wird erst eingeordnet, wenn feststeht, zu welchem Pattern ihre Zeit gehört. Verspätete oder rückläufige Pulse und Verluste melden „unvollständig“, statt zu raten.
- **Schneller Neustart:** Gleiche Taste in zwei Aufnahmen kurz hintereinander bleibt getrennt; Rückgängig nimmt immer zuerst die jüngere.
- **Notenlänge über Tempowechsel und Schleifenende** stimmt jetzt (gezählt in Pulsen).
- **Beginn:** Aufgenommen wird ab dem hörbaren Beginn; Noten davor werden gemeldet (Stephan).
- Speicher bleibt bei stundenlang scharfer Spur klein; Spurerkennung über die volle Kennung.
- Technisch: bestätigte Zeit t − 30 ms (Pulse liegen auf `outTime ≥ jetzt`), Empfangsgrenze `closedAt` je Schlüssel, Lauf ohne Pulshistorie mit fortlaufender Pulsnummer, gehaltene Tasten je Lauf, Take beim Öffnen des Laufs reserviert, Undo-Schnitt als definierte Ausnahme, `TrackSnapshot.recordHi/Lo`, Aufräumen von Schlüsseln und Sitzungen. Neue Hinweise `midiRecordBeforeStart`, `undoWhileRecordingSettles`. Tests `MIDITakeContractTests` (28).

---

## [1.20.102] — 2026-11-25

Abschluss Paket 2 nach Codex-Prüfung 28g — der Takt-Thread bestimmt, wohin eine gespielte Note gehört:
- **Song mit A → B → A:** Was während B gespielt wird, landet nicht in A; die beiden Durchläufe von A werden zwei getrennte Aufnahmen.
- **Start vom externen Gerät:** Auch die allererste Note direkt nach dem Start zählt.
- **Stopp, der kurz warten muss:** Die Aufnahme wird erst nach dem echten Stoppabschluss fertig, mit der Zeit des Stoppbefehls.
- **Taste genau beim Stopp losgelassen:** Kommt das Loslassen bis zu 30 ms zu spät an, zählt es noch; noch später wird es gemeldet.
- **Tempowechsel und Spurversatz:** Jede Note wird mit dem Tempo eingeordnet, das beim Spielen galt; der Spurversatz verschiebt nur die Lage, nicht die Grenze beim Patternwechsel.
- **Mehrere wartende Aufnahmen derselben Spur** werden in der richtigen Reihenfolge geschrieben; jede ist ein eigener Rückgängig-Schritt.
- Technisch: `MIDIPulseRecord` je Puls (Sitzung, Aktivierung, Transport- und Klangzeit, Pulsdauer, Lage) über `MIDIRecordLink.records`; Spurerkennung über `TrackSnapshot.recordIdent`; Läufe statt Abschnitte, Nachfrist 30 ms, Stoppgrenze erst nach `completeStop`; Takes je Lane in Reihenfolge, ein Abschluss je Durchgang, höchstens 64 offen. Tests `MIDITakeContractTests` (17), u. a. Start vom MIDI-Eingang vor dem ersten Abholen, aufgeschobener Stopp mit festgehaltenem Tick, A→B→A mit Tempowechsel und Versatz, Reihenfolge wartender Takes.

---

## [1.20.101] — 2026-11-25

Nachbesserung Paket 2 nach Codex-Prüfung 28f — die MIDI-Aufnahme schließt an festen Grenzen ab:
- **Stopp:** Alles, was bis zum Druck auf Stopp gespielt wurde, kommt in die Aufnahme, auch die letzten Millisekunden. Eine gehaltene Taste endet genau dort. Beim Songende gilt dessen geplante Zeit.
- **Patternwechsel während der Aufnahme:** Die Aufnahme endet an der Taktgrenze des Wechsels, in der Taktart des alten Patterns. Noten, die schon ins neue Pattern fielen, landen nicht mehr im alten.
- **Aufnahme auf eine andere Spur umschalten**, während die erste noch bearbeitet wird: Die Noten bleiben jeweils in ihrer Spur. Eine wartende Aufnahme wird auch nach dem Ausschalten fertig geschrieben.
- **Rückgängig während einer Mausbewegung** in Regionsspur oder Piano Roll tut nichts und sagt „Rückgängig wartet“, statt die Bewegung zu stören. Danach wirkt es normal.
- **Verlorene Tasten** (sehr dichtes Spiel) werden gemeldet, auch wenn noch keine Note fertig war.
- Technisch: `MIDIRecorder.Section` mit Sitzung, Spurinstanz, Bindung, Dokument, Generation, Taktart und 64-Bit-Nummer; `MIDIRecordLink` (zwei Sequenzschlösser) statt `midiRecordKey`/`midiRecordLoopStart` mit 8-Bit-Marke; Einordnen erst nach Bestätigung durch den Tick; Grenzen aus `stop`/Songende/`finishStop`, Versiegeln am Ende von `completeStop`; Patternwechsel nach dem Setzen des Index; `MIDIRecordRing.token` vor der Empfangszeit; `prepareDocumentUndo`; `registeredTakes` im Transport-Undo. Tests `MIDITakeContractTests` (13) über echten EXT-Transport ohne vorgetäuschte Wiedergabe.

---

## [1.20.100] — 2026-11-25

- **Auf einen KI-Vorschlag antworten:** Unter einem Vorschlag kann man jetzt schreiben, was anders sein soll („Kick doppelt so oft“, „Bass tiefer“). Die KI überarbeitet dann genau diesen Vorschlag, statt neu zu planen; Übernehmen und Verwerfen bleiben. Ein Hinweis unter dem Vorschlag sagt das.
- Technisch: `AssistantModel.reviseProposal` — bisheriger Wunsch plus Änderung, letztes Rezept als Grundlage, ohne Planungsschritt. Test `ProposalReplyTests`.

---

## [1.20.99] — 2026-11-25

Rückmeldungen von Stephan zu MIDI-Spuren:
- **MIDI-Spur löschen:** Der Spurkopf hat jetzt das Kreuz oben links wie Step- und CC-Spuren.
- **Taste R:** Ist eine MIDI-Spur ausgewählt, schaltet R ihre Aufnahme ein und aus wie die Aufnahmetaste im Spurkopf. Bei einer Audio-Loop-Spur oder ohne passende Auswahl wie bisher der Audio-Loop. Menü „Sequencer › Aufnahme / Ende“.
- **Keyboard sofort spielbar:** Wer einer Spur einen Ausgang gibt, wählt sie damit aus; das Keyboard spielt sofort deren Instrument. Auch ein im Stillstand geladenes Instrument ist ohne Spurwechsel spielbar.
- Technisch: `SequencerEngine.toggleRecordingForFocus`; `setOutput` setzt `laneFocus` und das Keyboard-Ziel; `rack.onRoutingChange` führt im Stillstand `updateLiveKeys` nach (vorher nur im Lauf über den Snapshot). Tests `MIDIHeaderAndKeysTests` (3).

---

## [1.20.98] — 2026-11-25

Paket 2 nach Codex-Prüfung 28: Aufnahme, Bearbeiten und Rückgängig überschreiben sich nicht mehr.
- **Ein Take gehört zu genau einer Aufnahme.** Stopp und schneller Neustart ergeben zwei getrennte Takes; Tasten, die vor dem Neustart gedrückt oder verspätet gemeldet wurden, landen nicht im neuen Take.
- **Gehaltene Taste beim Stopp** endet zur Stoppzeit; das spätere Loslassen schreibt nichts mehr.
- **Bearbeiten während der Aufnahme:** Eine laufende Geste in Regionsspur oder Piano Roll und die Aufnahme warten aufeinander statt sich zu überschreiben. Solange ein Take schreibt, lehnen Regionsspur und Piano Roll eigene Änderungen ab und zeigen „Diese MIDI-Spur nimmt gerade auf“.
- **Rückgängig während der Aufnahme** schließt den Take zuerst als eigenen Schritt ab und nimmt ihn dann zurück; die Aufnahme bleibt eingeschaltet.
- **Patternwechsel, Laden, Neues Projekt:** Der Take schließt gegen die Spur, auf der er begonnen hat, oder wird beim Projektwechsel verworfen — nie in eine fremde Spur.
- **Audio-Loop-Kanäle** bekommen auch nach einem Patternwechsel verschiedene Namen; die Spur trägt in jedem Pattern den Namen ihres Kanals.
- Technisch: `MIDIRecorder.Take` an `documentEpoch`, Spurinstanz, Transportsitzung und Ring-Generation gebunden; `TickKernel.midiRecordKey` (gültig, Marke, Slot, Epoche) statt `midiRecordSlot`, Anker mit Marke; Abschluss über `completeStop`, `cancelInteractionSession`, Laden/Neu und `settleBeforeDocumentUndo`; Schreibautorität `LaneData.regionsOwner` mit `claimRegions`/`releaseRegions`; `freshCopy` klemmt Regionen. Neue Tests `MIDITakeContractTests` (9) sowie Ende-zu-Ende-Tests für fehlgeschlagenes Kopieren/Einfügen und Loop-Namen über Patterns.

---

## [1.20.97] — 2026-11-25

Abschluss Paket 1 nach Codex-Nachprüfung 28d:
- **Zu kurze Steps aus einer Datei** werden genau auf einen Puls verlängert. 1.20.96 machte daraus je nach gespeicherter Zahl 1,5 oder fast 2 Pulse.
- **„Schleife füllen“ auf voller MIDI-Spur** ändert nichts mehr am Projekt: kein leerer Rückgängig-Schritt, keine Änderungsmarke, nur der Hinweis „MIDI-Spur voll“.
- **Audio-Loop-Spuren** bekommen bei ausgeschöpftem Spurzähler auch im Mixer verschiedene Namen, gleich wie die Spur.
- **Fehlgeschlagenes Einfügen** eines Patterns heißt jetzt „Pattern nicht eingefügt“.
- Technisch: `normalizedLength` begrenzt zuerst nach oben und liefert unter einem Puls `(1, 6)` (ein neuer Test fand dabei einen Überlauf in der Zwischenfassung); `Pattern.ordinalForNewTrack` für Spur und Kanal; exakte Grenztests für `HostTime.scaled`; Test für „Schleife füllen“ bei 1023 und 1024 Regionen über das echte Kontextmenü.

---

## [1.20.96] — 2026-11-25

Nachbesserung nach Codex-Nachprüfung 28c (Absturzteil war geschlossen, offen waren Vertragsreste):
- **Swing aus einer Datei** wird in der richtigen Einheit begrenzt: gespeichert sind 50 bis 75, was der Regler als 0 bis 100 % zeigt. 1.20.95 erlaubte versehentlich bis zum doppelten Höchstwert und auch Swing in die Gegenrichtung.
- **Volle MIDI-Spur, Doppelklick und ⌥-Ziehen:** Ist die Grenze erreicht, entsteht keine Auswahl auf eine nicht angelegte Region oder Note mehr. Die Meldung „MIDI-Spur voll“ erscheint auch bei diesen Gesten, höchstens alle zwei Sekunden statt bei jeder Mausbewegung. „Schleife füllen“ füllt bewusst bis zur Grenze und meldet dann.
- **Aufnahme am Limit:** Eine gehaltene Note, die beim Stoppen nicht mehr passt, meldet sich wie jede andere.
- **Abgelehnte Dateien nennen den Grund** samt Grenze (z. B. „more than 1024 regions in one MIDI track“). Pattern kopieren oder einfügen zeigt einen Fehler an, statt still den alten Inhalt zu behalten.
- **Steplängen:** Ältere eigene Brüche mit fünfstelligen Zahlen (bis 1.20.93 eingebbar) laden exakt; Längen unter einem Puls sind in Datei, Eingabe und KI gleichermaßen ungültig.
- **Zeitumrechnung** bei Extremwerten exakt statt nur absturzsicher.
- **Spurnamen:** Ist der Spurzähler ausgeschöpft, bekommt die neue Spur die kleinste freie Nummer statt eines doppelten Namens.

---

## [1.20.95] — 2026-11-25

Nachbesserung nach Codex-Nachprüfung 28b:
- **Tempo und Swing aus einer Datei** werden auf die Bereiche der Bedienung gebracht (20 bis 300 BPM, Swing 0 bis 100). Ein Projekt mit Tempo 0 konnte FoF beim Abspielen beenden.
- **Eigene Steplängen bleiben exakt.** 1.20.94 hatte den Nenner einer Steplänge auf 96 begrenzt und damit selbst eingegebene Werte wie „7/97“ einer ganzen Note beim Laden verändert. Jetzt gilt ein gemeinsamer Vertrag für Bedienung, KI und Datei (Nenner bis 9999, höchstens 8 Takte 16/16). Gültige Brüche bleiben unverändert, nur unsinnige Werte werden angepasst. Das Eingabefeld nimmt höchstens vier Ziffern je Zahl und stürzt bei riesigen Zahlen nicht mehr ab.
- **Nichts wird mehr still gekürzt.** 1.20.94 hatte Regionen über 256 und Noten über 8192 beim Laden weggeschnitten. Jetzt dürfen es 1024 Regionen je MIDI-Spur (so viele erzeugt „Schleife füllen“ höchstens) und 16384 Noten je Region sein. Eine Datei darüber öffnet nicht und meldet den Grund; das offene Projekt bleibt. Bearbeiten, „Schleife füllen“ und Aufnahme über die Grenze hinaus zeigen „MIDI-Spur voll“ in der Statusleiste statt Material zu verlieren.
- **Spurzähler** aus alten Dateien kann nicht mehr überlaufen (Name „Track“ mit riesiger Zahl).
- Technisch: `PresetManager.validTempo`, `TrackData.isValidLength`/`normalizedLength` (gültige Brüche exakt), `parseFraction` mit Ziffernbegrenzung, `MIDIRegion.fitsLimits`, Ablehnung im Decoder statt `prefix`, `.setRegions` schreibt keine Überfüllung, `MIDIRecorder.insert` wirft `MIDIRecordFull`, `Pattern.maxTrackOrdinal`, `HostTime` mit begrenztem Zahlenraum und sättigend. Tests für INT und EXT (On-Verschiebung 50 ms, Off-Abstände), Tempo 0, Bruch 112/97, Mengen an und über der Grenze, Spurzähler.

---

## [1.20.94] — 2026-11-25

- **Kein Absturz mehr bei kurzen Noten mit negativem Spurversatz** (Codex-Prüfung 28, R28-01). Eine sehr kurze Note auf einer MIDI-Spur oder ein Step mit kleinstem Gate auf einer Spur mit Versatz nach vorn (bis −50 ms) konnte FoF während der Wiedergabe beenden. Grund: Die Wartezeit, nach der die Anzeige die gespielten Noten wieder löscht, wurde negativ und ließ sich nicht in eine vorzeichenlose Zahl umwandeln. Die Wartezeit ergibt sich jetzt aus dem tatsächlich geplanten Off-Zeitpunkt und ist nach unten und oben begrenzt.
- **Projektdateien mit unsinnig großen Zahlen öffnen sicher** (R28-02). Steplängen, Schleifenlänge, Lage und Länge von Regionen und Noten werden schon beim Lesen der Datei auf ihre fachlichen Grenzen gebracht, bevor Wiedergabe oder Anzeige sie sehen. Grenzen: Nenner der Steplänge höchstens 96, Zähler höchstens die längste Steplänge (8 Takte 16/16) in diesem Nenner; Lage und Länge von Regionen und Noten höchstens 64 Takte 4/4 (245.760 Ticks); höchstens 256 Regionen je MIDI-Spur und 8192 Noten je Region. Dieselben Grenzen gelten beim Einfügen, für Versionen, für den KI-Assistenten und für jede Änderung der Regionen in der Bedienung.
- Technisch: `HostTime.displayDelayMs(from:to:)` (Ganzzahl, sättigend) im Step- und MIDI-Zweig des Tick-Kerns; `HostTime.machToNanos` sättigt statt abzubrechen, `HostTime.shifted` lässt nicht endliche Sekunden unverändert. `LaneData.init(from:)` ruft `clampToValidRanges()`; `replaceProject` klemmt vor `patterns = …` und damit vor dem ersten Snapshot; `ModelWriter` `.setRegions` klemmt über `MIDIRegion.clamped`. Format unverändert; gültige Dateien laden wie bisher.

---

## [1.20.93] — 2026-11-24

- **MIDI-Spuren mit Regionen wie in Logic.** Neue Spurart „MIDI-Spur“ (Plus-Menü und Spurmenü „Spur darunter einfügen“). Statt Steps liegen darin Regionen mit frei gesetzten Noten. Die Spur läuft wie jede FoF-Spur in ihrer eigenen Schleife, anfangs vier Takte; die Länge (1 bis 64 Takte) wählt man im Spurkopf.
- **Regionen bearbeiten:**
  - Doppelklick auf eine leere Stelle legt eine Region über einen Takt an.
  - Ziehen verschiebt die Region taktweise, mit ⌘ in Sechzehnteln, mit ⌥ als Kopie.
  - Der rechte Rand ändert die Länge.
  - Rechtsklick: In Piano Roll öffnen, Duplizieren, Schleife füllen, Stummschalten, Löschen; auf leerer Fläche „Neue Region“.
- **Piano Roll.** Doppelklick auf eine Region öffnet ein eigenes Fenster mit Klaviatur, Raster und Anschlagsleiste:
  - Doppelklick oder ⌘-Klick setzt eine Note in Rasterlänge.
  - Ziehen verschiebt (Zeit im Raster, Tonhöhe in Halbtönen), der rechte Rand ändert die Länge, ⌥-Ziehen kopiert, Ziehen auf leerer Fläche wählt mit einem Rechteck aus.
  - ⌫ löscht, ↑↓ transponiert (mit ⇧ um eine Oktave), ←→ verschiebt ums Raster, ⌘A wählt alles, Q quantisiert.
  - Raster: 1/1 bis 1/32, Triolen, aus. „Quantisieren“ setzt die gewählten Noten (ohne Auswahl alle) aufs Raster.
  - Anschlag: in der unteren Leiste zeichnen.
  - Klick auf die Klaviatur spielt den Ton an. Scrollen verschiebt, ⌘-Scrollen oder Zwei-Finger-Zoom zoomt.
  - Der Wiedergabeort läuft mit.
- **Aufnahme vom MIDI-Keyboard.** Die Aufnahmetaste im Spurkopf schaltet die Aufnahme ein. Während der Wiedergabe kommen die gespielten Noten in die Spur, in die Region an ihrer Stelle oder in eine neue Region „Aufnahme“, die taktweise wächst. Das ist ein Overdub in der Schleife: Was man einspielt, klingt ab dem nächsten Durchlauf mit. Eine Aufnahme endet mit einem zweiten Klick oder dem Stopp und lässt sich mit ⌘Z in einem Schritt zurücknehmen. Das Keyboard spielt dabei das Instrument der Spur.
- Alle Bearbeitungen haben Undo, je Geste ein Schritt.
- **Dateiformat:** Die Spurart `"kind": "midi"` ist neu. Dazu kommt der Schlüssel `regions` mit den Noten als `[Beginn, Länge, Ton, Anschlag]` in Ticks (960 je Viertel). Projekte mit MIDI-Spuren laden in älteren Versionen nicht. Projekte ohne MIDI-Spuren bleiben unverändert.
- Technik: Der Taktgeber bekommt die Noten vorberechnet und nach Zeit sortiert im Wiedergabestand. Je Puls sucht er die fälligen Noten, ohne Speicher anzulegen. Noten zwischen zwei Pulsen klingen mit genauem Zeitversatz. Die Aufnahme läuft über einen eigenen Ring vom Keyboard-Eingang. Die Lage in der Schleife rechnet Main aus dem Schleifenbeginn, den der Taktgeber für die aufnehmende Spur meldet.

## [1.20.92] — 2026-11-24

- **Erst planen, dann bauen.** Für ein neues Projekt schreibt die KI zuerst einen kurzen Plan und noch keine Noten. Im Chat erscheint er als Karte mit:
  - Stil, Tempo und Taktart.
  - Den Patterns mit Idee und Akkorden je Takt.
  - Dem Ablauf des Songs.
  - Den Spuren mit Instrument und Klangwunsch.
- **Rückfragen und Änderungen:** Ist etwas Wichtiges unklar, stellt die KI im Plan bis zu drei Rückfragen. Antworten und Änderungen schreibt man einfach ins Eingabefeld. Die KI schreibt den Plan dann neu.
- **Bauen:** „Bauen“ setzt den Plan um. Auf Wunsch geschieht das Pattern für Pattern. Dann prüft FoF jedes Pattern sofort, ein Fehler betrifft nur dieses Pattern, und am Ende setzt FoF alles zum Projekt mit Ablauf zusammen. Mit „Plan verwerfen“ fängt man neu an.
- **Klangvorschläge je Spur:** Zu jeder Spur, deren Instrument im Klangkatalog steht, sucht FoF bis zu fünf passende Klänge zum Klangwunsch des Plans. Die Karte zeigt sie, und die KI wählt beim Bauen daraus. Bisher musste sie aus einer langen Liste nach dem Namen raten.
- **Arbeitsweise einstellbar:** In den Einstellungen gibt es „Arbeitsweise“ mit vier Möglichkeiten:
  - Automatisch: Der eigene Server plant und baut Pattern für Pattern. Claude, Codex und Mistral planen und bauen in einem Zug.
  - Rezept in einem Zug: wie bisher.
  - Erst Plan, dann bauen.
  - Erst Plan, dann Pattern für Pattern.
  - Patterns entstehen immer in einem Zug, ebenso beim Weg „Kopieren“.
- **Kurze Planungsanfrage:** Die Planungsanfrage enthält nicht die ganze Rezeptanleitung, nur das Nötige und die Akkordfolgen aus Lizzio und Callipari. Das schont lokale Modelle wie Qwen.

## [1.20.91] — 2026-11-24

- **Neues Projekt mit eigenen Kanälen.** Ein neues Projekt vom KI-Assistenten übernimmt nicht mehr einfach die Kanäle des alten Projekts. Die KI legt die Instrumente neu an, passend zur Musik. Wer die alten Kanäle behalten will, schaltet in den Einstellungen „Neues Projekt: Kanäle des offenen Projekts weiterverwenden“ ein.
- **Drums wählbar.** In den Einstellungen gibt es die Auswahl „Drums“ mit drei Möglichkeiten:
  - „KI entscheidet“.
  - Ein vorhandener Kanal: Er bleibt auch im neuen Projekt, mit seinem Kit, z. B. Shortcircuit. Die KI spielt alle Drum-Spuren darauf und lädt dort nichts anderes.
  - Ein installiertes Instrument: Es kommt in einen neuen Kanal „Drums“.

## [1.20.90] — 2026-11-24

- **Die KI kennt die Akkordfolgen aus Lizzio und Callipari.** Die 17 Folgen, mit denen der Würfel der Pad-Spuren arbeitet, stehen jetzt auch in der Anleitung für den KI-Assistenten. Zu jeder Folge stehen Name, Buch mit Seiten und die Stufen, z. B. „Andalusian (Lizzio, Chord Progression Codex, S. 93–94, 236): i – bVII – bVI – V“. Man kann also schreiben „Pad mit der Neapolitaner-Folge in d-Moll“ oder „die Folge von Lizzio S. 290“. Die Liste entsteht aus denselben Daten wie der Würfel, Anleitung und App laufen also nie auseinander.

## [1.20.89] — 2026-11-24

- **Richtige Akkordnamen auf den Step-Tasten.** Anlass war Stephans Hinweis zu „Cantaloupe Island“: Dort stand „G#maj7“, gemeint war Fm9.
  - **Vorzeichen nach der Tonart:** Hat die Spur eine Skala eingestellt, gilt die. Sonst nimmt FoF die Dur-Tonart, zu der die meisten Töne des Patterns passen. Danach heißen die schwarzen Tasten mit b (As, Des, Es …) oder mit Kreuz (Fis, Cis …). Ist das nicht eindeutig, gelten die üblichen Leadsheet-Namen: Db, Eb, F#, Ab, Bb.
  - **Grundton vom Bass:** Spielt das Klavier ohne Grundton, wie im Jazz üblich, nimmt FoF den Basston dazu. Als Bass gilt eine Spur mit „Bass“ im Namen, sonst die tiefste Notenspur unter dem Akkord. Ist der Akkord derselbe wie auf der Eins des Takts, zählt der Bass auf der Eins. Ein neuer Akkord mitten im Takt nimmt den Bass bei seinem Anschlag. Ergibt sich so ein bekannter Akkord, heißt er so: As C Es G über F wird Fm9, F Ces Es As über Des wird Db9, F A C E über D wird Dm9. Durchgangstöne des Basses, die zum Akkord gehören, ändern den Namen nicht. Einen Schrägstrich gibt es nur für einen Basston außerhalb des Akkords.
  - Dazu kommen neue Akkordarten: m11, 11, 7♭9, 7♯9, 7♯11, 9sus4, 7sus4, 6/9, m(maj7) und weitere. Eine fehlende Quinte zählt nicht als Unterschied.
  - Die Namen gelten auf den Tasten und in der Step-Karte. An den Noten und an der Projektdatei ändert sich nichts.

## [1.20.88] — 2026-11-24

- **Codex nimmt wieder seine eigene Einstellung.** Neuer Schalter „Modell und Nachdenken wie in Codex eingestellt“, von Anfang an eingeschaltet. FoF liest dann Modell und Nachdenken aus der Codex-Einstellung des jeweiligen Macs (`~/.codex/config.toml`) und zeigt beide an. Andere Teile dieser Datei (Werkzeuge, Regeln, Zusatzdienste) nutzt FoF weiterhin nicht. Wer Modell und Nachdenken selbst wählen will, schaltet den Schalter aus. Anlass: Auf dem iMac kannte die ältere Codex-Fassung das Modell vom MacBook nicht.

## [1.20.87] — 2026-11-24

- **Modell für Claude und Codex wählbar.** In den Einstellungen des KI-Assistenten gibt es bei „Claude-Abo“ und bei „ChatGPT-Abo/Codex“ ein Feld „Modell“. Leer heißt: das Standardmodell des Programms, wie bisher. Bei Claude gehen zum Beispiel „opus“, „sonnet“ oder ein vollständiger Name, bei Codex ein Codex-Modellname. Die Zeile „Aktiv“ zeigt das eingestellte Modell.
- **Codex: Nachdenken einstellbar.** Es gibt vier Stufen: kurz, mittel (Vorgabe wie bisher), lang und sehr lang. Länger dauert länger und verbraucht mehr vom Abo, gibt aber meist sauberere Rezepte.

## [1.20.86] — 2026-11-24

- **Eindeutigere Anleitung für die KI.** Ein Modell musste bisher an mehreren Stellen raten, und denkende Modelle wie Qwen grübelten dort lange. Jetzt steht ausdrücklich da:
  - „bars“ im Song zählt Takte, keine Wiederholungen. Ein Pattern hat keine feste Länge, jede Spur läuft in ihrer eigenen Schleife. Dazu ein Rechenbeispiel: 64 Sechzehntel dauern 4 Takte, „bars: 8“ spielt sie zweimal.
  - Wie man eine viertaktige Akkordfolge schreibt.
  - Dass „events“ allein reichen, damit eine Spur spielt.
  - Dass eine Spur pausieren darf.
  - Außerdem steht die Zeichenerklärung für „hits“ wieder an der richtigen Stelle.
- **Spur mit fehlendem Instrumentenkanal (Codex R27-01).** Eine solche Spur zählt nicht mehr zu Solo. Bisher konnte sie auf Solo alle anderen Spuren stummschalten. Beim Stoppen, beim Vorhören und beim Ziehen der Tonhöhe sendet sie auch nichts mehr an externes MIDI. FoF unterscheidet jetzt an einer Stelle drei Fälle: externes MIDI, Kanal im Rack, Kanal fehlt.
- **Gespeicherter Klang bleibt bei KI-Rezepten (Codex R27-02).** Nennt ein Rezept für einen Kanal dasselbe Plug-in, das dort schon liegt, lädt FoF es nicht mehr aus dem leeren Katalogeintrag neu, auch nicht, wenn es gerade noch lädt oder das Laden gescheitert war. Kit, Drum-Zuordnung und Aus-Schalter bleiben erhalten. Ein Klangauftrag hängt sich an den laufenden Ladevorgang. Ließ sich das Instrument nicht laden, meldet der Chat: „das Instrument ließ sich nicht laden, der Klang wurde nicht eingestellt“.
- **Eigener Server: Rezeptform erzwingen (Schalter, zunächst aus).** In den Einstellungen des eigenen Servers lässt „Rezeptform erzwingen (Ollama, llama.cpp)“ das Modell nur noch Text in der Bauform eines Rezepts schreiben, über ein JSON-Schema. Das Schema legt Bau und Arten fest. Die strenge Prüfung von FoF bleibt.

## [1.20.85] — 2026-11-24

- **Ausgang, Name und Farbe gelten für die Spur in allen Patterns.** Leitest du in Pattern A die Drums auf ein AU-Instrument, spielen sie in allen Patterns darüber. Das gilt genauso für externes MIDI mit Kanal, für den Namen und für die Farbe. Rückgängig nimmt die Änderung in allen Patterns in einem Schritt zurück. Steps, Länge, Skala und Drum-Zuordnung bleiben je Pattern. Verbunden sind die Spuren einer Zeile, die gleich heißen und dieselbe Art haben. In älteren KI-Projekten, in denen Zeilen nach Position verbunden waren (Spur 1 in A „Kick“, Spur 1 in B „Bass“), bleiben verschieden benannte Spuren getrennt.
- **KI-Spuren nach Namen verbunden.** In neuen KI-Projekten und KI-Patterns ist „Kick“ in A und B dieselbe Spurzeile, unabhängig von der Position. Die Anleitung sagt der KI, dass gleichnamige Spuren eine Spur sind.

## [1.20.84] — 2026-11-24

- **Chat breiter, Breite ziehbar.** Der KI-Chat ist 480 statt 380 Punkte breit. Am linken Rand lässt er sich zwischen 320 und 1200 Punkten ziehen, und FoF merkt sich die Breite. Reicht der Platz nicht, scrollen die Kanalzüge daneben waagrecht.
- **Mitlesen größer und in der Höhe ziehbar.** Das Fenster beim Mitlesen ist jetzt 260 statt 160 Punkte hoch. Mit dem Griff darunter lässt es sich zwischen 120 und 1000 Punkten ziehen, und FoF merkt sich die Höhe. Nach oben begrenzt die Höhe des Mixers den sichtbaren Teil, der Chat scrollt dann.
- **Uhr vorn in der Warteanzeige.** „12:34 · Eigener Server: schreibt die Antwort (5566 Zeichen) …“. Bei schmalem Chat wird hinten gekürzt, die Zeit bleibt sichtbar.

## [1.20.83] — 2026-11-24

- **FoF korrigiert eindeutige Zählfehler selbst.** Schreibt die KI am Ende einer Taktschrift überzählige Pausen, schneidet FoF sie ab. Fehlen am Ende höchstens zwei Schritte, füllt FoF sie mit Pausen auf. Die Vorschau nennt jede Korrektur, z. B. „Von FIRSTofFIFTH korrigiert: Hat (Pattern A) hatte 18 statt 16 Schritte – überzählige Pausen am Ende entfernt“. Alles, was nicht eindeutig ist (überzählige Schläge, drei oder mehr fehlende Schritte), geht wie bisher an die KI zurück. Das spart Korrekturrunden.
- **Schläge als Nummern.** Statt der Taktschrift darf die KI die Schläge als Stepnummern schreiben: `"on": [1, 5, 9, 13]`, Akzente mit `"accents": [1, 9]`. Dabei muss sie keine Zeichen zählen. Die Anleitung empfiehlt das für lange Spuren und ungerade Takte. `"on": []` heißt: die Spur pausiert in diesem Pattern. Neue optionale Rezeptschlüssel `on`/`accents`, ältere Rezepte bleiben gültig.

## [1.20.82] — 2026-11-24

- **Rezepte mit weniger Zählfehlern.** Die Anleitung für die KI verlangt die Taktschrift „hits“ jetzt in kleinen Gruppen: Vierer in geraden Takten („X... x... X... x...“), in ungeraden die Taktgruppierung (11/8 als 3+3+3+2: „x.. x.. x.. x.“). Alle Beispiele sind so geschrieben. Bei einem Längenfehler meldet FoF der KI ihre Gruppen mit den Größen zurück („= 3+3+3+3 = 12; muss 11 ergeben“). Mit Mistral probiert: 4/4, 11/8 und 7/4 kamen auf Anhieb fehlerfrei an. Beim Erweitern stehen die vorhandenen Spuren auch gruppiert da. Anlass: Mistral schrieb oft 17 oder 18 statt 16 Zeichen. Mit der neuen Anleitung kam seine Probeantwort fehlerfrei an.
- **Eine Spur darf pausieren.** Steht in „hits“ ausdrücklich nur Pause, z. B. der Bass im Break, ist das kein Fehler mehr. Ein Pattern, in dem gar nichts spielt, bleibt ein Fehler.
- **Eigener Server: „Antwort zu groß“ behoben.** Seit 1.20.79 kommt die Antwort stückweise, und FoF zählte die Verpackung jedes Stücks mit (rund 200 Bytes je Wort, dazu das Nachdenken von Qwen). Jetzt zählt nur der Antworttext. Die Antwort darf außerdem bis zu 32 768 statt 8192 Tokens lang sein, weil Qwens Nachdenken davon mit abgeht.

## [1.20.81] — 2026-11-24

- **Wer gerade aktiv ist.** Unter der Kopfzeile des KI-Chats steht „Aktiv: …“ mit dem gewählten Weg und, soweit bekannt, dem Modell. Bei Claude Code und dem eigenen Server ist es das Modell, das der Dienst selbst meldet (bis zur ersten Antwort beim Server das eingestellte), bei Mistral Vibe das in Vibe eingestellte. Codex nennt sein Modell nicht. Ein Klick darauf öffnet die Einstellungen. Die Warteanzeige beginnt mit dem Namen, z. B. „Mistral Vibe: Denkt nach … 0:42“.

## [1.20.80] — 2026-11-24

- **Mistral als vierter Weg des KI-Assistenten.** In den Einstellungen des Chats „Mistral-Abo (Vibe)“. FoF startet dafür das installierte Programm Mistral Vibe (`vibe`) mit deiner Anmeldung, in einem leeren Ordner, ohne Werkzeuge und für genau eine Antwort. Die Anfrage geht über die Eingabe des Programms, nicht über die Befehlszeile. Für diesen Lauf bleibt das Sitzungsprotokoll von Vibe aus, die Zwischenablage unberührt, und es gibt keinen Projektkontext, keine Verbinder und keine Telemetrie. An deiner Vibe-Einstellung ändert sich nichts. Angemeldet gilt Vibe, wenn sein Schlüssel im Schlüsselbund oder in `~/.vibe/.env` steht. FoF prüft nur, ob er da ist, und liest ihn nie. Sonst steht im Chat: einmal `vibe --setup` im Terminal. Mitlesen zeigt das Nachdenken von Mistral und dann die Antwort.

## [1.20.79] — 2026-11-24

- **Kanalzüge ohne Knacksen.** Fader von Kanal und Summe setzten die Lautstärke bisher sprunghaft (von einer Probe zur nächsten, gemessen: 0,500 → 0,126). Beim Ziehen gab das hörbare Stufen. Jetzt gleitet die Lautstärke über rund 20 ms; Stumm und Solo gleiten mit. Pan glitt schon vorher.
- **KI ohne Zeitgrenze.** Claude Code, Codex und der eigene Server arbeiten, bis sie fertig sind oder „Abbrechen“ gedrückt wird. Die Einstellung „Warten bis“ aus 1.20.78 entfällt.
- **Mitlesen.** Während die KI arbeitet, zeigt der Chat, was sie gerade tut („Denkt nach …“, „Schreibt die Antwort (1234 Zeichen) …“) und seit wann. „Mitlesen“ klappt darunter ihren Text auf: das Nachdenken grau, die entstehende Antwort darunter. Die Wahl bleibt gespeichert. Claude Code liefert dazu einen Ereignisstrom, Codex seine Zwischenschritte, der eigene Server (Ollama/Qwen) die Antwort Stück für Stück samt Nachdenken.

## [1.20.78] — 2026-11-24

- **Pattern erweitern.** Im KI-Chat gibt es für jedes belegte Pattern das Ziel „Pattern X erweitern“. Die KI sieht dessen Spuren in Rezeptform und schreibt nur, was dazukommt oder sich ändert: eine Spur mit neuem Namen kommt hinzu, eine mit gleichem Namen ersetzt die bestehende an ihrer Stelle, mit `"remove"` genannte Spuren entfallen. Alle anderen Spuren bleiben genau so, wie sie sind. Rückgängig (⌘Z) holt das Pattern zurück. Hat sich das Pattern inzwischen geändert, wird nichts übernommen.
- **Versionen (Total Recall).** Vor jeder Übernahme durch den KI-Assistenten sichert FIRSTofFIFTH den ganzen Stand als Version: Patterns, Song, Mixer, Instrumente mit ihrem Klang, Effekte, Loops. Ablage ▸ „Version sichern“ (⌥⌘S) tut das von Hand, Ablage ▸ „Versionen …“ zeigt die Liste (Zeit, Anlass, Projekt) und stellt einen Stand wieder her. Vor dem Wiederherstellen wird der jetzige Stand selbst gesichert, man kommt also immer zurück. Die Versionen liegen in `~/Library/Application Support/FIRSTofFIFTH/Versionen`, die ältesten fallen nach 100 weg.
- **Eigener Server: Wartezeit einstellbar.** In den Einstellungen des Assistenten „Warten bis“ 5–60 Minuten (Vorgabe 15, vorher fest 5). Anlass: Qwen braucht für große Anfragen länger.

## [1.20.77] — 2026-11-24

- **Hinweise für die KI.** In den Einstellungen des Assistenten (Zahnrad) gibt es ein Feld „Hinweise für die KI“. Was dort steht, geht mit jedem Wunsch mit, etwa welches Instrument die Drums spielt oder wofür ein Plug-in nicht taugt. Anlass: Die KI wählte Krummbeat als Drum-Maschine.
- **Drums auf vorhandenen Drum-Kanälen.** Die Anleitung bittet die KI, für Drums einen Kanal zu nehmen, der schon Drums spielt, und ein Plug-in nur dann als Drum-Maschine zu wählen, wenn sein Name oder die Hinweise das sagen. Anleitung Version 5.

## [1.20.76] — 2026-11-24

- **Klangsuche mit mehr Eigenschaften.** Der Katalog bringt jetzt rund 30 weitere Eigenschaften mit, die das Klangmodell aus den Aufnahmen hört (komplex, entwickelnd, aggressiv, warm, kalt, sanft, hart, metallisch, gläsern, luftig, verzerrt, druckvoll, fett, dünn, tief, schimmernd, verträumt, sphärisch, filmisch, düster, retro, digital, perkussiv, Filterfahrt, Wobble, schwebend, resonant, Chiptune, industriell), samt deutscher und englischer Suchwörter (Datei `begriffe.json` im Katalog).
- **Vertipper werden verziehen.** Ab vier Buchstaben ein falscher, fehlender, überzähliger oder vertauschter Buchstabe, ab sieben zwei, bei Begriffen und bei Klangnamen („agressiv“, „komplx“, „Wobbel“).
- **Bessere Reihenfolge.** Zuerst die Klänge, die die meisten Suchwörter erfüllen; ein Wort zählt, wenn der Klang die gemeinte Eigenschaft hat oder es im Namen steht.
- Technik: Suche und „Ähnliche Klänge“ laufen im Hintergrund auf einem unveränderlichen Katalogstand (`CatalogIndex`); Ähnlichkeit als ein Matrix-Vektor-Produkt (Accelerate).

## [1.20.75] — 2026-11-24

- **Klangsuche.** Mit einem Klangkatalog im Ordner „Dokumente/FoF Klangkatalog“ zeigt der Instrument-Platz jedes Kanals (und das Kontextmenü des Kanalzugs) „Klang suchen …“. Ein Fenster sucht nach Synth, Gruppe (Bass, Pad, Lead …), Eigenschaft (hell, dunkel, breit, rhythmisch …) oder Namen, deutsch oder englisch. Mit den Pfeiltasten klingt jeder Treffer sofort auf dem Kanal an; ist dort ein anderer Synth geladen, lädt FoF den passenden. „Ähnliche Klänge“ sucht nach dem Klangabdruck der Aufnahme. Ohne Katalog ändert sich nichts.
- **Klänge kommen als SysEx an.** FoF schickt dem Plug-in das Datenpaket des Klangs, wie es der echte Synth über MIDI empfängt, und sichert danach seinen Zustand im Projekt. Geprüft mit Osirus, OsTIrus, Vavra, Xenia und JE-8086 (Part 1). Surge XT und Odin 2 sind nur suchbar.
- **KI-Assistent nutzt den Katalog.** Zu jedem Wunsch bekommt die KI die passenden Klänge aus dem Katalog (höchstens 24, nur installierte Plug-ins) und kann sie mit dem neuen Rezeptschlüssel `"sound"` laden. Anleitung Version 4.
- Technik: Ein SysEx-Paket zur Zeit je Instrument, abgelegt von Main, zugestellt im Render-Observer vor den Ereignissen des Blocks (Austausch eines Zeigers, kein Heap, kein Lock), an Belegung und Generation gebunden; Main gibt den Puffer erst nach der Rückmeldung frei.

## [1.20.74] — 2026-11-23

- **Mixer flackert nicht mehr unter der Maus.** Die Plätze für Instrument und Effekte verfolgen die Maus jetzt mit einer einzigen AppKit-Verfolgung statt mit verschachtelten SwiftUI-Hover- und Hilfetext-Bereichen, die sich beim Umschalten neu aufbauten. Die Pegelanzeige zeigt ihren Hilfetext ebenfalls über AppKit.

## [1.20.73] — 2026-11-23

- **KI über Codex auch mit älteren Codex-Fassungen.** FoF schaltet bei Codex nur noch die Werkzeuge ab, die die installierte Fassung kennt (`codex features list`). Vorher brach Codex 0.153 unter macOS 12 mit „Unknown feature flag: unified_exec_tty“ ab.
- **KI-Antworten kopieren.** Alle Antworten im Chat lassen sich markieren und kopieren; Rechtsklick auf einen Vorschlag kopiert das Rezept.
- **Claude-Abo unter macOS 12** heißt in der Auswahl „Claude-Abo (braucht macOS 13)“, weil Claude Code dort nicht läuft.

## [1.20.72] — 2026-11-23

- **KI über Codex/Claude Code: Fehler mit Grund.** Endet das Programm mit einem Fehler, nennt der Chat jetzt den Fehlercode und die aussagekräftige Zeile seiner Meldung statt nur „hat mit einem Fehler aufgehört“. Die vollständige Meldung (ohne den Text deiner Anfrage) steht im Systemprotokoll unter „com.firstoffifth.sequencer / assistant“. Anlass: unter macOS 12 bricht Codex aus FoF heraus ab, während derselbe Aufruf im Terminal funktioniert.

## [1.20.71] — 2026-11-23

Codex-Prüfung 26: KI-Instrumente sicher übernehmen; Modelle des Servers zur Auswahl.

- **Pattern mit neuem Kanal übernehmen:** Kanäle, Pattern und Wiedergabestand werden in einem Schritt eingesetzt, während FoF den ruhenden Transport hält. Ein externer Clock-Start in diesem Moment sieht nie das Pattern ohne seinen Kanal. Kann eine Belegung nicht eingesetzt werden (Kanal fehlt, kein Platz, zu viele Effekte), ändert sich nichts.
- **Spur auf fehlendem Kanal ist stumm:** Zeigt eine Spur auf einen Instrumentenkanal, den es (noch) nicht gibt, spielt sie nichts – früher ging sie an externes MIDI. Nur „Externes MIDI“ spielt nach außen.
- **KI-Klang gehört zu seinem Ladevorgang:** Wechselst du das Instrument, während der KI-Klang noch lädt, landet der Klang nicht auf dem neuen Instrument. Der angewandte Klang wird sofort im Kanal gesichert, ein Plug-in-Wiederanlauf stellt ihn wieder her. Der Chat meldet ihn erst, wenn das Instrument wirklich spielt, und nur für eigene Übernahmen.
- **Eindeutige Namen:** Preset und Regler nur bei genau einem Treffer, sonst Meldung im Chat. CC-Spuren binden einen Regler nicht im selben Rezept, das ein Preset lädt (das Preset kann die Regler ändern), und nicht bei gleichnamigen Reglern.
- **Effekte:** höchstens vier je Kanal, wie im Rack (vorher erlaubte das Rezept acht).
- **Projektwechsel:** Ein Vorschlag gehört zu dem Projekt, in dem er erfragt wurde; nach Laden oder Neu ist er nicht mehr übernehmbar, das alte Rezept gilt nicht mehr als Grundlage.
- **Modelle des Servers:** Hinter dem Zahnrad prüft „Verbindung prüfen“ den eigenen Server und bietet seine Modelle per Pfeil zur Auswahl. Der Hinweis nennt mindestens 32k Kontext.
- **Mixer-Taste:** blendet den Mixer-Bereich samt Chat aus; die Chat-Taste blendet den Mixer bei Bedarf mit ein.

## [1.20.70] — 2026-11-23

KI-Assistent als Chat neben dem Mixer; die KI lädt Instrumente und Effekte und stellt den Klang ein.

- **Chat neben den Kanalzügen:** Der Assistent ist kein eigenes Fenster mehr, sondern klappt rechts im Mixer-Bereich auf (Sprechblasen-Taste in der Transportleiste oder Menü „KI-Assistent“). Er sieht aus wie ein gewöhnlicher Chat: deine Nachrichten rechts, Antworten links, Eingabe unten. **Return sendet**, ⇧Return macht eine neue Zeile. Weg und Server stehen hinter dem Zahnrad, „Neuer Chat“ leert den Verlauf. Der Verlauf bleibt beim Zuklappen erhalten.
- **Keine Rückfrage beim Senden:** Die Zustimmung vor dem ersten Senden entfällt. Fehlerhafte Rezepte korrigiert die KI selbst, höchstens dreimal je Nachricht. Folgewünsche („Bass eine Oktave tiefer“) bauen auf dem letzten Vorschlag auf. Geladen wird weiterhin erst mit „Übernehmen“.
- **Instrumente und Klang:** Die KI kennt die installierten AU-Instrumente und Effekte, die Kanäle mit ihren Werks-Presets und Reglern. Sie kann neue Kanäle anlegen oder bestehende umbelegen, ein Werks-Preset wählen, Regler setzen und eine Effektkette einsetzen. Was FoF nach dem Laden nicht findet (Preset- oder Reglername), meldet der Chat. Neu installierte Plug-ins erscheinen ohne Neustart.
- **CC-Spuren steuern Regler:** Eine CC-Spur kann direkt einen benannten Regler eines schon geladenen Instruments bewegen (zum Beispiel „Cutoff“). Bei einem Instrument, das erst mit dem Vorschlag dazukommt, geht das im nächsten Chat-Schritt.
- **Codex-Prüfung 25:** Das Note-off einer vorgehörten Note geht an das MIDI-Gerät, das das Note-on bekam, auch nach einem Gerätewechsel – beim normalen Off und beim Beenden, für Klaviatur- und Zieh-Vorhören. Die Testnaht für Loop-Aufnahmen gibt es nur noch im Debug-Build.
- Projektformat unverändert. Beim Übernehmen eines Patterns angelegte oder umbelegte Kanäle haben kein Rückgängig (wie alle Rack-Änderungen).

## [1.20.69] — 2026-11-23

Codex-Prüfung 24: Beenden und Undo nach Aufnahme.

- **Beenden (⌘Q):** Die Antwort an macOS kommt jetzt immer erst, nachdem FoF „später beenden“ gemeldet hat – auch wenn der Abbau sofort fertig ist oder das Speichern sofort antwortet. Die 3-Sekunden-Grenze läuft ab dem Beginn des Beendens.
- **Vorhören beim Beenden:** Eine eben vorgehörte Note auf einer externen Spur bekommt ihr Note-off vor dem Abbau; nach dem Beginn des Beendens spielt kein Vorhören mehr.
- **Undo während eine Loop-Aufnahme abschließt:** auch im Stillstand gesperrt, mit eigenem Hinweis („wird noch abgeschlossen“); ein zweites Undo oder Redo überholt die Aufnahme nicht.
- **Externes Tempo:** eine beim Beenden schon eingereihte Tempo-Schätzung wird verworfen.

## [1.20.68] — 2026-11-23

Codex-Prüfung 23: geordnetes Beenden.

- **Beenden (⌘Q):** Erst wird das Speichern geklärt, dann hält FoF an, schickt Note-offs und Stopp und baut MIDI ab – auch wenn ein externer Master in diesem Moment neu startet (er wird erneut angehalten, danach startet nichts mehr). Erst dann endet das Programm, spätestens nach 3 Sekunden.
- Das Schließen des Fensters hält nur an; MIDI bleibt bis zum Beenden bestehen.
- **Rückgängig während einer Loop-Aufnahme:** auch eine Aufnahme, die beim Anhalten noch abschließt, beendet den Befehl mit Hinweis.
- Generischer Plug-in-Editor mit derselben Größenprüfung.

## [1.20.67] — 2026-11-23

Codex-Prüfung 22: Beenden, Rückgängig-Menü, Plug-in-Fenster.

- **Beenden:** FoF hält an, schickt alle ausstehenden Note-offs und den Stopp noch über die gültigen MIDI-Anschlüsse und baut MIDI erst danach ab. Danach startet keine Wiedergabe mehr; auch spätere Geräte- oder Auswahländerungen tun nichts mehr.
- **Rückgängig-Menü** frischt sich nur nach echten Änderungen auf (vorher konnte es sich im Hintergrund immer wieder selbst anstoßen).
- **Rückgängig während einer Loop-Aufnahme:** Beendet das Anhalten eine Aufnahme, ist sie der neueste Schritt. FoF hält dann nur an und meldet es; erneut Rückgängig nimmt die Aufnahme zurück.
- **Plug-in-Fenster:** gleiche Größenprüfung schon beim ersten Öffnen; nach dem Vollbild wird die gemeldete Größe nachgeholt.

## [1.20.66] — 2026-11-23

Codex-Prüfung 21: MIDI-Abbau, Rückgängig-Menü, Plug-in-Fenster.

- **MIDI beim Beenden:** FoF klemmt zuerst Senden und Empfangen ab und entfernt die Anschlüsse erst danach, in fester Reihenfolge auf dem Hauptfaden.
- **Rückgängig-Menü:** Titel aktualisieren sich gesammelt nach jeder Änderung; ein Befehl entscheidet genau einmal (Loop-Aufnahmen werden vorher abgeschlossen, auch die, die erst der Stopp beendet). Mit leerem Verlauf gibt es einen Signalton.
- **Plug-in-Fenster** übernehmen eine Größenänderung, die das Plug-in gemeldet hat, während das Fenster zu war, beim nächsten Öffnen; unsinnige Größen werden ignoriert.

## [1.20.65] — 2026-11-23

Codex-Prüfung 20, Entscheidung Stephan „ganzes Pattern nur im Stillstand“, Plug-in-Fenster.

- **Plug-in-Fenster folgen dem Plug-in:** Verkleinert oder vergrößert ein Plug-in seine Oberfläche selbst, passt FoF das Fenster an (obere linke Ecke bleibt stehen). Vorher blieb das Fenster groß (Stephan, iMac).
- **Ganzes Pattern einfügen (⌘V) oder vom KI-Assistenten übernehmen** geht nur noch bei angehaltener Wiedergabe – auch bei gleicher Taktart. Im Lauf zeigt die Statusleiste einen Hinweis. Steps, Längen, Noten usw. bleiben im Lauf voll bearbeitbar.
- **Eigener Rückgängig-Verlauf für das Projekt:** Bearbeiten ▸ Widerrufen/Wiederholen, ⌘Z und ⇧⌘Z gehen an das Projekt; in einem Textfeld weiterhin an das Textfeld. Ein Schritt, der eine Taktart oder ein ganzes Pattern betrifft, wird vorher geprüft – auch wenn er zusammen mit anderen Änderungen in einem Schritt steckt. Läuft die Wiedergabe, hält FoF an und nimmt den ganzen Schritt zurück; startet oder stoppt sie gerade, passiert nichts (Hinweis, Verlauf unverändert).
- Umschalten eines Loop-Ausgangs heißt im Rückgängig-Menü jetzt „Spurausgang“.
- **MIDI-Anschlüsse beim Beenden:** FoF konnte sich beim Abbau verklemmen, wenn genau dann eine Taste vom MIDI-Keyboard ankam. Behoben.

## [1.20.64] — 2026-11-23

Codex-Prüfung 19: Rückgängig der Taktart ohne Warten.

- **Rückgängig/Wiederholen einer Taktänderung** (oder eines eingefügten Patterns mit anderer Taktart) prüft jetzt vorher: Läuft die Wiedergabe, hält FoF an und führt den Schritt sofort vollständig aus. Startet oder stoppt die Wiedergabe genau in diesem Moment, passiert nichts – der Rückgängig-Verlauf bleibt unverändert, die Statusleiste bittet, noch einmal Rückgängig zu wählen.
- Nichts wartet mehr im Hintergrund: Ein neues oder geladenes Projekt, spätere Eingaben und Speichern können nicht mehr von einem alten Rückgängig-Schritt überschrieben werden.
- Ein Pattern gleicher Taktart lässt sich während der Wiedergabe weiter einfügen (auch Rückgängig ohne Anhalten), aber nicht im Moment des Startens oder Stoppens.

## [1.20.63] — 2026-11-23

Codex-Prüfung 18: Taktart nur im Stillstand – auch für Rückgängig und Patternwahl.

- **Rückgängig/Wiederholen einer Taktänderung** hält die Wiedergabe an und wirkt erst, wenn sie wirklich steht – nie mehr nebenbei. Startet ein externer Master im selben Moment, wartet der Schritt auf den Stopp und gilt dann schon für den nächsten Start.
- **Patternwahl im Stillstand** wird nur übernommen, wenn die Wiedergabe nicht gerade startet oder stoppt; sonst nichts gewählt und ein Hinweis.
- **Hinweise sichtbar:** Abgelehnte Taktwahl, Patternwahl und Pattern-Einfügen zeigen einen kurzen Hinweis in der Statusleiste. Der Gruppierungsdialog bleibt mit deinem Text offen und zeigt den Hinweis.
- Eine abgelehnte Eingabe lässt Rückgängig und Wiederholen unberührt.

## [1.20.62] — 2026-11-23

Codex-Prüfung 17 und Entscheidung Stephan: Taktart nur im Stillstand.

- **Taktart ändern geht nur bei angehaltener Wiedergabe.** Während der Wiedergabe zeigt das Taktmenü den Hinweis „Bitte zuerst die Wiedergabe anhalten“. Es gibt keine Vormerkung mehr.
- **Pattern einfügen (⌘V) oder vom KI-Assistenten übernehmen** geht während der Wiedergabe nur, wenn das Pattern dieselbe Taktart hat wie der Platz; sonst kommt derselbe Hinweis, nichts wird ersetzt.
- **Rückgängig/Wiederholen einer Taktänderung** während der Wiedergabe hält die Wiedergabe zuerst an und wirkt dann.
- Projekt, Wiedergabe, Raster, Laufbalken, Plug-in-Takt und gespeicherte Datei haben damit immer dieselbe Taktart und dieselben Steplängen (Noten- und CC-Spuren).

## [1.20.61] — 2026-11-23

Codex-Prüfung 16: Taktart während der Wiedergabe – einfache Regel.

- **Deine Eingabe gilt sofort im Projekt:** Taktwahl samt Umrechnung langer Steps, eingefügtes oder übernommenes Pattern und Rückgängig wirken direkt – genau so, wie sie im Stillstand wirken würden. Speichern, Kopieren und Rückgängig sehen immer denselben Stand.
- **Nur die Wiedergabe wartet:** Bis zum Stopp spielt FoF für dieses Pattern weiter die bisherige Taktart (und die bisherigen Längen der umgerechneten Steps); die Anzeige zeigt die gewählte als vorgemerkt. Der Stopp ändert am Projekt nichts mehr.
- **Eigene Längenwahl spielt sofort,** auch während eine Taktart vorgemerkt ist.
- Damit entfallen die Unterschiede zwischen gespeicherter Datei und Stand nach dem Stopp, und Rückgängig hängt nicht mehr davon ab, ob inzwischen gestoppt wurde.

## [1.20.60] — 2026-11-23

Codex-Prüfung 15: Taktart-Vormerkung neu gebaut.

- **Deine spätere Längenwahl gewinnt:** Eine vorgemerkte Taktart merkt sich keine Step-Längen mehr. Lange Steps werden erst beim Stopp aus dem dann gültigen Stand umgerechnet; was du inzwischen selbst eingestellt hast, bleibt.
- **Zurück zur alten Taktart ändert nichts:** Wählst du während der Wiedergabe erst 3/4 und dann wieder 4/4, bleiben alle Längen genau wie vorher.
- **Kein Zwischenstand mehr:** Beim Ersetzen eines Patterns im Lauf sieht die Wiedergabe nie kurz die neue Taktart.
- **Sofort nur im echten Stillstand:** Eine Taktwahl wird nur sofort eingesetzt, wenn FoF den ruhenden Transport sicher hat; startet die externe Clock genau dann oder läuft ein Stopp noch, wird sie bis zum Stopp gehalten.
- **Gesichert bleibt gesichert:** Hast du während der Wiedergabe gespeichert, zeigt der Stopp danach nicht mehr „ungesichert“ an.
- **Pattern kopieren** nimmt eine vorgemerkte Taktart mit. Umgerechnete Längen bleiben in der Grenze, die auch beim Öffnen gilt.

## [1.20.59] — 2026-11-23

Codex-Prüfung 14: eine Regel für Taktartwechsel während der Wiedergabe.

- **Taktart gilt beim Stopp – für alle Wege:** Wählst du während der Wiedergabe eine andere Taktart, fügst du ein Pattern in anderer Taktart ein oder übernimmt der Assistent eines, gilt die neue Taktart erst beim Stopp. Bisher galt eine von Hand gewählte schon, sobald ihr Pattern nicht mehr lief. Die Spuren eines eingefügten oder übernommenen Patterns spielen weiter sofort.
- **Speichern während der Wiedergabe** sichert die gewählte Taktart samt umgerechneter langer Steps, auch wenn sie erst beim Stopp gilt.
- **Rückgängig/Wiederholen** gehören zur Eingabe, nicht zum Stopp: Der Stopp legt keinen eigenen Schritt mehr an und löscht kein Wiederholen. Rückgängig beim Einfügen eines Patterns stellt auch dessen vorgemerkte Taktart wieder her.
- **„Neu“** ersetzt das Projekt nur im Stillstand wie Öffnen; startet der Clock-Master genau dann, bleibt alles wie es war, mit Meldung.
- **Einfügen eines Patterns bei externer Clock** bereitet den nächsten Start mit dem neuen Pattern vor.
- Ein alter Speichervorgang ändert nach dem Öffnen eines anderen Projekts auch die Fehlermeldung nicht mehr; die Vorberechnung der Loops rechnet nach dem Stopp mit der endgültigen Taktart.

## [1.20.58] — 2026-11-23

Codex-Prüfung 13 des KI-Assistenten.

- **Taktart erst nach dem Stopp:** Ersetzt der Assistent während der Wiedergabe ein Pattern mit anderer Taktart, spielen die neuen Spuren sofort, die Taktart des Platzes wechselt aber erst beim Stopp – für jeden Platz, nicht nur den laufenden. So kann kein Takt in einer anderen Taktart beginnen, als FoF gerade abspielt.
- **Stopp übernimmt Vormerkungen sofort:** Auch eine von Hand vorgemerkte Taktart gilt direkt mit dem Stopp; Speichern danach enthält sie.
- **Rückgängig behält die Herkunft:** Hattest du vor der Übernahme selbst eine Taktart vorgemerkt, kommt nach Rückgängig genau diese zurück, mit Umrechnung und eigenem Rückgängig-Schritt. Ein normales Einfügen eines Patterns verwirft die Vormerkung des ersetzten.
- **Projektwechsel nur im Stillstand:** Startet der Clock-Master genau beim Öffnen oder Übernehmen eines Projekts, ersetzt FoF nichts und meldet das; einfach noch einmal versuchen.
- **Speichern:** Ein alter Speichervorgang schreibt nach dem Öffnen eines anderen (oder desselben) Projekts nichts mehr in die Datei und zeigt keine alten Fehler. Auch „Neu“ und „Öffnen“ gehen nach „Sichern“ nur weiter, wenn danach nichts Neues ungesichert ist.
- **Eigener Server:** Jede Anfrage gibt ihre Verbindung danach frei; nur Antworten mit der Rolle „assistant“ zählen.

## [1.20.57] — 2026-11-23

Codex-Prüfung 12 des KI-Assistenten.

- **Taktgruppierung absturzsicher:** riesige Zahlen oder leere Teile wie „3++4“ sind ein Rezeptfehler statt eines Absturzes – auch beim Öffnen fremder Dateien.
- **Eigener Server:** FoF zählt die Antwort beim Empfang mit und bricht bei mehr als 1 MB sofort ab; große Fehlerseiten landen nicht mehr ganz im Speicher. Nur reiner Text des Assistenten zählt. Die Zustimmung zeigt die genaue Adresse samt Port und Pfad.
- **Speichern gehört zum richtigen Projekt:** Wird während des Speicherns ein anderes Projekt geöffnet, ändert der alte Speichervorgang am neuen nichts mehr (weder Dateiadresse noch „gesichert“). Ein Vorschlag, den du verwirfst oder dessen Sitzung du änderst, ersetzt danach nichts mehr.
- **Externe Clock:** Patterntausch und Projektwechsel durch den Assistenten bereiten den nächsten Start erst mit dem fertigen Stand vor; ein Start vom Master genau in diesem Moment spielt schon den neuen Stand. Startet der Master unmittelbar vorher, wird eine andere Taktart vorgemerkt statt mitten im Takt gewechselt.
- **Rückgängig mit vorgemerkter Taktart:** Rückgängig nach zwei Übernahmen auf das laufende Pattern stellt auch dessen vorgemerkte Taktart wieder her. Eine eigene Taktwahl danach rechnet lange Steps wie gewohnt um.

## [1.20.56] — 2026-11-23

Codex-Prüfung 11 des KI-Assistenten.

- **Absturzsicher:** unsinnige Zahlen in einem Rezept (riesige Werte, Oktave 999, Brüche wie 1//16) sind jetzt Fehler, die an die KI zurückgehen, statt FoF zu beenden. Je Step höchstens ein Ereignis; dieselbe Note zweimal in einem Akkord wird abgelehnt.
- **Neues Projekt sicher übernehmen:** Speicherst du in der Rückfrage und änderst währenddessen etwas, bleibt dein Projekt offen und nichts geht verloren. Haben sich die Instrumente seit der Prüfung geändert, ersetzt FoF nichts und bittet um eine neue Anfrage. Das neue Projekt beginnt mit Pattern A.
- **Pattern während der Wiedergabe:** Ersetzt der Vorschlag das gerade laufende Pattern in anderer Taktart, spielen die neuen Spuren sofort, die Taktart wechselt aber erst, wenn das Pattern nicht mehr läuft – wie beim Ändern der Taktart von Hand. Gilt auch für Rückgängig und Wiederholen.
- **Taktart des Ziels:** Ein Pattern-Vorschlag übernimmt ohne eigene Angabe die Taktart seines Platzes, nicht die des gerade offenen Patterns.
- **Prüfen im Hintergrund:** Prüfung und Vorschau laufen nicht mehr auf dem Hauptthread. Eine alte Antwort verschwindet, wenn du Wunsch, Ziel oder Weg änderst.
- **Zustimmung:** Der Text nennt jetzt genau, was gesendet wird (auch Plug-in-Namen und beim Zurückschicken die vorige Antwort), und du kannst die Zustimmung je Empfänger zurücknehmen.
- **Claude Code:** nur bekannte Abo-Arten (Pro, Max, Team, Enterprise) zählen. Der Programmstart prüft jede Vorbereitung und bricht vor dem Start ab, wenn die Zeit abgelaufen ist.

## [1.20.55] — 2026-11-23

- **KI-Assistent mit mehr Wegen:** neben dem Claude-Abo jetzt auch das **ChatGPT-Abo** über das Programm Codex (läuft auch unter macOS 12, also auch am iMac) und ein **eigener Server**, zum Beispiel Ollama mit Qwen. Für den Server trägst du Adresse und Modell im Assistenten ein. Verschlüsselt (https) geht jede Adresse, unverschlüsseltes http nur auf diesem Mac. FoF fragt je Empfänger einmal um Zustimmung und wartet beim Server bis zu fünf Minuten.

## [1.20.54] — 2026-11-23

- **KI-Assistent (Ablage ▸ KI-Assistent …):** Du beschreibst in Worten, was du willst, zum Beispiel „Techno mit 128 BPM in A-Moll, Bassline in Achteln, zwei Patterns und ein Song“. Die KI schreibt daraus ein Rezept, FoF prüft es streng und zeigt eine Vorschau mit allen Spuren und Steps. Ist etwas falsch, schickt FoF der KI die Fehler zurück, höchstens dreimal je Wunsch. Geladen wird erst, wenn du auf „Übernehmen“ klickst.
- **Ziel wählbar:** als neues, ungesichertes Projekt mit den Instrumentenkanälen des offenen Projekts, oder als Pattern A–P im offenen Projekt. Das Pattern lässt sich mit ⌘Z zurückholen, Tempo und Swing bleiben.
- **Weg:** über dein Claude-Abo mit dem Programm Claude Code (macOS 13 oder neuer; FoF prüft vorher, dass Claude Code mit dem Abo angemeldet ist, und fragt einmal um Zustimmung). Ohne Claude Code, etwa am iMac mit macOS 12, geht Kopieren und Einfügen in eine beliebige KI.
- An die KI gehen nur der Wunsch, Tempo, Taktart und die Namen der Instrumentenkanäle und Plug-ins. Dateipfade und Klänge bleiben auf dem Mac.
- Das Projektformat ändert sich nicht.

## [1.20.53] — 2026-11-22

- **Puffergröße einfacher:** FoF speichert deine Wahl und stellt sie im Stillstand einmal ein. Die Anzeige zeigt immer, was das Gerät tatsächlich nutzt, auch wenn es die Größe erst später übernimmt; der Vorlauf der Clock folgt diesem Wert. Keine Rückstellautomatik mehr.
- **Keyboard beim Ausschalten:** Schaltest du ein Instrument genau beim Anschlag aus, klingt die Note danach nicht mehr.
- **Diagnose:** zählt die Grenzfälle der Plug-in-Zustellung jetzt auch bei Effekten.

## [1.20.52] — 2026-11-22

- **Plug-in-Zustellung:** leere Renderblöcke bekommen keine MIDI-Daten mehr, und Zeitangaben bleiben in dem Bereich, den macOS für Plug-ins erlaubt. Beides wird in der Audio-Diagnose gezählt (Spur des iMac-Absturzes).

## [1.20.51] — 2026-11-22

- **Puffergröße:** Wechselt während des Umstellens das Eingangs- oder Ausgangsgerät oder dessen Abtastrate, gilt die Umstellung als abgebrochen und die Geräte gehen auf die gespeicherte Wahl zurück. Bestätigt wird nur, wenn Ein- und Ausgang die neue Größe melden. Ein schneller zweiter Klick bricht den ersten sauber ab.

## [1.20.50] — 2026-11-22

Codex-Prüfung 9.

- **Keyboard:** Ist ein Instrument ausgeschaltet, merkt sich FoF keine gehaltenen Tasten mehr dafür; nach dem Einschalten kommen keine überflüssigen Noten-Aus.
- **Loop-Aufnahme:** Stopp und Neustart beenden eine Aufnahme auch dann, wenn der neue Lauf im selben Takt weitergeht; eine geänderte Abtastrate schließt die Aufnahme sauber ab statt sie zu verwerfen.
- **Pegelanzeigen:** bleiben auch stehen, wenn alle gleichzeitig kurz umgehängt werden.

## [1.20.49] — 2026-11-22

Rest der Codex-Prüfung 8.

- **Loop-Aufnahme:** eine Aufnahme gehört zu ihrem Transportlauf. Stopp und Neustart zwischen zwei Audioblöcken beenden sie sauber, bevor etwas aus dem neuen Lauf hineingeschrieben wird. Der Rückgängig-Schritt zählt den ganzen Take, nicht nur die letzte Runde.
- **Puffergröße:** gilt nur für die Geräte, die beim Umstellen beteiligt sind (Ausgang und Eingang); gespeichert wird erst, wenn alle bestätigen; wechselt das Gerät währenddessen, wird nichts gespeichert.

## [1.20.48] — 2026-11-22

- **Pegelanzeigen fallen nicht mehr auf null** (Stephan: „wenn ich die Maus schnell bewege, verschwinden die Pegelanzeigen“). Die Audio-Diagnose zeigte die Ursache: bei Mausbewegungen hängt SwiftUI die Anzeigen bis zu 20-mal je Viertelsekunde kurz aus dem Fenster und wieder ein, und jedes Mal setzte sich die Anzeige zurück. Jetzt bleibt ihr Stand stehen.
- **Keyboard-Abschlüsse über einen festen Vorrat** (Codex-Prüfung 8): Noten-Aus, Pedal-Aus und Tonhöhen-Mitte haben im Live-Puffer immer Platz, kommen in Reihenfolge nach ihrem Anschlag an und nur beim Instrument, das die Note bekam — auch das echte Loslassen des Pedals.

## [1.20.47] — 2026-11-22

Codex-Prüfung 7 eingearbeitet (Stephan: „ja“).

- **MIDI an Plug-ins wieder vollständig:** Die Obergrenze je Block aus 1.20.45/46 ist entfernt — sie beruhte auf einer Vermutung und konnte Noten und Pedal vertauschen. Alles geht wieder vollständig und in Reihenfolge hinaus. Bleiben: genaue Länge der Befehle, Ausdünnen von Tonhöhenrad/Druck/Modulationsrad vom Keyboard, Messung je Instrument (`peakEmits`, `peakFrames`).
- **Keyboard:** Noten-Aus, Pedal-Aus und Tonhöhen-Mitte kommen garantiert an — auch wenn danach keine Taste mehr gespielt wird — und nur an das Instrument, das die Note bekam.
- **Puffergröße:** gespeichert wird nur, was das Gerät bestätigt; keine Wartezeit der Oberfläche; „Gerät“ vergisst den Ursprungswert erst nach gelungener Rückstellung.
- **Loop-Aufnahme:** fehlen Taktmarken länger als einen Takt oder springt der Takt zurück, endet die Aufnahme sauber (Diagnose `recAborts`).
- **Pegelanzeigen:** neue Messwerte in der Audio-Diagnose (`meters`), um das kurze Fallen auf null zu finden.

## [1.20.46] — 2026-11-22

Codex-Prüfung 6 eingearbeitet (Stephan: „ja“).

- **MIDI an Plug-ins:** Die Grenze je Block zählt jetzt die tatsächlich übergebenen Ereignisse (auch Schlagzeug-Gruppen), gilt nur für Plug-in-Instrumente (nicht für Slice-Spuren) und hält Noten-Aus, Pedal-Aus und Modusbefehle nie zurück; ein zurückgestelltes Noten-An, das sein Noten-Aus überholt, entfällt. Messwerte je Instrument in der Audio-Diagnose (`peakEmits`, `peakFrames`).
- **Ausdünnen** nur noch für Tonhöhenrad, Druck, Modulationsrad, Blaswandler und Expression vom Keyboard; Bankwechsel, RPN/NRPN und Pedale bleiben vollständig.
- **Keyboard:** ein abgewiesenes Noten-Aus wird nachgereicht, keine hängenden Töne.
- **Loop-Aufnahme:** Beginn und Ende gelten an der echten Taktmarke, auch wenn sie ein paar Samples später kommt.
- **Puffergröße:** Umstellung unter dem Besitz des ruhenden Transports (ein Start vom Master wartet), bestätigter Wert vom Gerät, Ursprungswert je Gerät dauerhaft gemerkt.

## [1.20.45] — 2026-11-22

- **Plug-in-Absturz beim Live-Spiel** (Stephan, iMac: „AU Instrumente kurz grau geworden und verstummt“): Der Plug-in-Host stürzte zweimal beim Lesen der MIDI-Daten ab. Jetzt bekommt ein Instrument höchstens 128 MIDI-Ereignisse je Block (der Rest folgt im nächsten Block in derselben Reihenfolge), Tonhöhenrad/Druck/Regler vom Keyboard werden wie in Logic ausgedünnt, Programmwechsel und Kanaldruck mit genauer Länge übergeben. Neue Diagnosewerte `midiDeferred`, `liveThinned`. Ursache noch nicht belegt.

## [1.20.44] — 2026-11-22

Codex-Prüfung 5 der Audio-Zeitachse eingearbeitet (Stephan: „bitte wie vorgeschlagen umsetzen“).

- **Loop-Naht beim Overdub:** Positionen vor dem Taktbeginn gehören dem alten Durchlauf. Loop-UNDO nimmt genau den letzten Durchlauf zurück, auch den Frame vor der Naht; beim Beenden fehlt dort kein Frame mehr.
- **Geräteuhr stetig:** Jeder Block beginnt genau am Ende des vorigen; die Korrektur geht in die Geschwindigkeit. Setzt die Uhr neu auf, wird nicht über die Lücke interpoliert und die Wiedergabe setzt sauber neu an.
- **Taktanker:** Kommt ein Taktbeginn einige Frames zu spät oder zu früh, entsteht weder Lücke noch doppelter Frame. Neue Messwerte in der Audio-Diagnose (`recGap`, `recHeld`, `barJumpMax`, verspätete Ticks, Neuverankerungen).
- **Puffergröße:** nur bei gestopptem Transport; FoF hält dafür kurz die Engines an, liest den Wert vom Gerät zurück und zeigt die bestätigte Größe. „Gerät“ stellt den ursprünglichen Wert wieder her.
- **Abspielarten:** Rückwärts, Pingpong und Zufall lesen bei Gangabweichung weich wie Vorwärts; neue Länge oder Abspielart setzt den Lesepunkt neu.
- **Mithören:** beginnt erst, wenn der Vorrat wirklich da ist; Leerlaufen blendet aus statt hart abzubrechen; gelernter Zusatz geht nach längerer Ruhe zurück.
- **Latenz:** Eingangslatenz bei unterschiedlichen Raten richtig umgerechnet.
- **Effekte ziehen:** nur noch FoF-eigene Nutzlast; hat sich der Zielplatz bis zum Ablegen geändert, passiert nichts.

## [1.20.43] — 2026-11-22

- **Effekte ziehen** (Stephan: „FX verschieben geht nicht, es wird ein Plus angezeigt“): eigener Ablage-Vertreter meldet Verschieben (ohne Plus), mit ⌥ Kopieren; die Nutzlast wird in jeder Textform gelesen (Daten oder Zeichenkette), nicht nur als `NSString`.

## [1.20.42] — 2026-11-22

- **Plug-in-Fenster schweben wie in Logic** (Stephan: „AU-FX-Fenster verschwinden, wenn man auf FoF klickt“): Editorfenster liegen über dem Hauptfenster (`level = .floating`) und treten nur beim Wechsel in ein anderes Programm zurück (`hidesOnDeactivate`).

## [1.20.41] — 2026-11-22

Audio-Zeitachse der Loop-Spur wie in Logic (Stephan: Knackser in der Aufnahme, Latenz beim
Mithören; iMac-Diagnose: Aufnahme setzte etwa einmal je Takt neu an und glich vier Frames je
Sekunde aus).

- **Geglättete Geräteuhr** (`DeviceClock`): Ein- und Ausgang zählen Samples und glätten die
  Zuordnung Sample → Hostzeit mit einer Regelschleife 2. Ordnung (0,25 Hz) statt jedem zitternden
  Zeitstempel zu folgen; Lücke im Sample-Zähler oder > 2 ms Abweichung setzt neu auf.
- **Aufnahme nach Loop-Positionen:** jede Position zwischen zwei Eingangsframes bekommt genau einen
  Wert, linear umgerechnet — keine verdoppelten oder ausgelassenen Frames mehr; neu angesetzt wird
  nur bei echten Sprüngen (≥ 64 Frames), dann mit Einblenden.
- **Wiedergabe folgt weich** (`ChaseIndex` statt `LockedIndex`): innerhalb eines Frames
  samplegenau, darüber mit höchstens 0,1 % veränderter Lesegeschwindigkeit (≈ 1,7 Cent) und
  interpoliertem Bruchteil statt Sprung; im Betrieb nur die echte Gangabweichung des Geräts.
- **Puffergröße einstellbar** (Einstellungen › AUDIO: Gerät, 64, 128, 256, 512, 1024), wie die
  E/A-Puffergröße in Logic; gilt für Aus- und Eingabegerät.
- **Mithören:** Grundvorrat = das größere der beiden Pakete statt deren Summe; gelernt wird erst,
  wenn der Eingang geliefert hat (vorher 832 Frames ≈ 17 ms fälschlich gelernt).

## [1.20.40] — 2026-11-22

- **Mithören ohne Knackser** (Stephan: „Knackser“): Vorrat = größtes Eingangspaket + größter
  Ausgangsaufruf + gelernter Zusatz; läuft der Speicher leer, steigt der Zusatz um 256 Frames (bis
  4096) und bleibt. Stau gilt erst oberhalb Vorrat + Eingangspaket + Spielraum — große
  Eingangspakete lösten in 1.20.39 bei jedem Paket einen Sprung aus. Ein Sprung blendet vom
  letzten Ausgabewert über statt aus der Stille (Codex R4-05/06).
- **Rechtsklick auf die Loop-Spur: „Aufnahme löschen“** (wie CLR, mit ⌘Z zurück).
- **Audio-Diagnose:** je Loop-Kanal Neuansätze der Aufnahmeposition (`recResyncs`), ausgelassene
  Frames (`recSkipped`), Mithör-Sprünge (`monSkips`) und gelernter Zusatzvorrat (`monExtra`) —
  zur Suche der Knackser in der Aufnahme.

## [1.20.39] — 2026-11-22

Dritte Codex-Nachprüfung (Urteil „rot“) eingearbeitet, dazu zwei Meldungen von Stephan.

- **Mithören ohne angestaute Verzögerung** (Stephan: „Audio Latenz zu groß“): der Sollwert des
  Mithör-Zwischenspeichers war max(gemittelter Füllstand, Reserve) — lief er beim Start voll,
  blieb diese Verzögerung (bis etwa 170 ms) und baute sich höchstens langsam ab. Jetzt gilt die
  kleinste sichere Reserve (ein Eingangs- plus ein Ausgangsblock und 32 Frames); beim Start und
  bei grobem Überschuss springt der Ausgang einmal dorthin und blendet 64 Frames ein.
- **Loop-Kopf:** Gate-Platz flacher und schmaler (Höhe der kleinen Tasten), Tasten Eingang und
  Mon behalten ihre Breite und bleiben lesbar.
- **Kein Absturz beim Verkürzen während des Dehnens** (R3-01): alle Abspielparameter werden je
  Renderblock einmal gelesen; der Kopierhelfer begrenzt zusätzlich seinen Startpunkt.
- **Aufnahmeabschluss als Transaktion** (R3-02/03/06): eine beendete Aufnahme wird vor jedem
  neuen Aufnahme- oder Materialbefehl und vor ⌘Z/Redo als eigener Schritt abgeschlossen, nicht
  erst durch die Anzeige-Abfrage; Kanalabbau und Projekt-Neuladen verwerfen eine ausstehende
  Aufnahme (Belegung geprüft). UNDO-Taste: gilt für den letzten Durchlauf der zuletzt
  aufgenommenen Fassung; Abbrechen vor dem Schreiben stellt sie wieder her, jeder Materialtausch
  (⌘Z/Redo, Laden, CLR) schaltet sie ab. Laden prüft zusätzlich Aufnahmezähler, Materialstand
  und Belegung.
- **Verkürzter Loop:** Durchlaufnummer beim Neuaufsetzen der Dehnung aus derselben Lage und Länge
  (Pingpong-Richtung, Zufall/Glitch gleich, R3-07); im samplegenauen Weg folgt die Lage der
  Tempoveröffentlichung des Host-Takts, auch bei Tempowechsel mitten im Takt (R3-08).
- **Learn** (R3-04/09/10): Überlauf der Übergabe verwirft alles Anstehende und beendet die
  Sitzung; Geräteverlust beendet die Sitzung; Panik gilt nur für die laufende Sitzung; Übergabe
  sicher für mehrere gleichzeitige Quellen (begrenzte Warteschlange ohne Lock).
- **Effekte ziehen** (R3-05): ein Transfer bricht ab, sobald eine neue Instanz scheitert oder
  verschwindet (auch Kanalabbau), und prüft vor dem Entfernen der Originale alle neuen Instanzen.
- Zähler übergelaufener Auslöser atomar (R2-11).

## [1.20.38] — 2026-11-22

Zweite Codex-Nachprüfung (Urteil „gelb“) in einem Paket eingearbeitet.

- **Aufnahmen mit voller Rückgängig-Historie** (R2-01/07): jede Aufnahme schreibt in eine Kopie des
  bisherigen Materials, beide Stände bleiben unverändert; ⌘Z geht über beliebig viele Aufnahmen
  zurück (erste: leer), Redo wieder vor — solange das Loop-Speicherbudget die Stände hält (sonst
  meldet das Scharfschalten „Speicher“). Ein Rückgängig-Schritt entsteht nur, wenn die Aufnahme
  geschrieben hat (Aufnahmezähler im Kern); Scharfschalten und Abbrechen bindet wieder das alte
  Material, ältere Schritte bleiben gültig.
- **Laden überschreibt keine neue Aufnahme** (R2-02): die geladene Datei wird nur eingesetzt, wenn
  seit dem Start nichts aufgenommen wurde (jede Aufnahme bindet eine Kopie) und die Ausgaberate
  gleich ist.
- **Feste Loop-Länge auf allen Wegen** (R2-03/05/06): verkürzte Länge in Sechzehnteln des
  Materials; Ort aus Pulsen seit Start mit echter Pulsdauer (Taktanker trägt das Tempo) statt aus
  Materialframes; gedehnt wird ein verkürzter Loop nur nach Tempo (Taktart des Materials), in
  Vorberechnung, Echtzeitdehnung und Granular gleich. Stretcher setzt bei Material-, Art- oder
  Längenwechsel neu auf; Durchlaufzähler beim Neuaufsetzen über die Loopgrenze korrigiert.
- **Learn als Sitzung** (R2-04/08/09): Ziel an Pattern und Spur gebunden (Patternwechsel bei
  gehaltener Taste schreibt nicht ins neue Pattern); Tasten je Gerät, Kanal und Ton gezählt;
  Panik (CC 120/123), Geräteverlust, neues Ziel und Learn aus/an verwerfen die Sammlung; Übergabe
  vom MIDI-Eingang über einen festen Ring mit einer Weckquelle statt einer Aufgabe je Note. Drum-
  Spur: die zuerst gedrückte Taste zählt.
- **Effekte ziehen ohne Verlust** (R2-10): zwischen Kanalzügen wird zuerst die neue Instanz
  geladen; erst wenn alle bereit sind, verschwinden die Originale, sonst bleiben sie und die neuen
  gehen wieder. Die Ziehnutzlast trägt das Token des Effekts (Kette darf sich ändern).

## [1.20.37] — 2026-11-22

- **Loop-Aufnahme ist ein Rückgängig-Schritt** (Stephan: ⌘Z nach der Aufnahme löschte die ganze
  Loop-Spur). ⌘Z nach der ersten Aufnahme leert den Loop, nach einem Overdub nimmt es den letzten
  Durchgang zurück (wie UNDO); die Spur bleibt. Versionsgebunden: greift nur, solange der Loop
  noch genau dieses Material trägt.
- **Learn über das Keyboard, mit Akkorden** (Stephan: Learn ging nicht): Learn hörte nur auf den
  in den Einstellungen gewählten MIDI-Eingang, das Keyboard spielte über den eigenen Eingang nur
  das Instrument. Jetzt lernt Learn vom Keyboard-Eingang (alle Geräte). Zusammen gehaltene Tasten
  werden beim Loslassen der letzten als Akkord gespeichert, der Step eingeschaltet, der stärkste
  Anschlag übernommen; das Ziel rückt weiter. Learn-Ziel in der Markierungsfarbe (blau statt weiß),
  die Learn-Taste blinkt, solange Learn an ist.
- **Gate im Loop-Kopf wie ein Effektplatz:** links Ein/Aus, Mitte Einstellungen, rechts Ort
  (Eingang/Pre/Post); Aus merkt sich den Ort. Optionaler Presetschlüssel `gate.resume`.
- **Effekte ziehen wie in Logic:** im Mixer einen Effekt auf einen anderen Platz ziehen —
  leerer Platz: verschieben, belegter: tauschen, mit ⌥: kopieren; auch zwischen Kanalzügen (mit
  aktuellem Klangzustand; dort neue Instanz, CC-Ziele auf die alte zeigen ins Leere wie beim
  Entfernen). Kein Dokument-Undo (wie jede Effektwahl).

## [1.20.36] — 2026-11-22

- **Klick markiert jede Spur** (Stephan, iMac: „Track anklicken zum Markieren geht nicht“): bisher
  bekamen nur Step-Spuren durch einen Klick den blauen Rahmen; CC-Spuren, Loop-Spuren und
  eingeklappte Spuren nie. Jetzt markiert ein Klick irgendwo in die Spur sie — der Rahmen zeigt
  die Spur, die das MIDI-Keyboard spielt (bei einer Loop-Spur als Slice-Spur ihre Stücke). ⌘A
  wirkt weiter nur auf Step-Spuren.

## [1.20.35] — 2026-11-22

Aufräumpaket nach der Codex-Prüfung der Loop-Erweiterungen (Urteil „gelb“), dazu Stephans
Rückmeldungen vom iMac.

- **Abspielarten auch beim Dehnen** (Stephan: Modi „funktionieren nicht mehr“): lief der Loop in
  der Echtzeit-Zeitdehnung (Tempo ≠ Aufnahme, Vorberechnung erst im Stillstand), spielte er
  vorwärts. Jetzt gehen Rückwärts/Pingpong/Zufall/Glitch über dieselbe Abbildung in den
  Eingang des Stretchers; Granular liest ohne Stretcher an der Stelle des Host-Takts (dehnt von
  selbst).
- **Dehnbereich ½…2×** (Stephan: „kackt bei extrem langsamer Abspielgeschwindigkeit ab“): vorher
  ¼…4×. Außerhalb schweigt der Loop mit Hinweis in der Wellenform.
- **Eingeklappte Loop-Spur zeigt ihre Wellenform** mit Wiedergabeort.
- **Slice-Spur zeitgenau** (Codex LR-01/02/03/05): Auslöser als Frame-Offsets der Warteschlange
  (vorher über die um die Kettenlatenz vorgezogene Host-Zeit — doppelt vorgezogen), stabil nach
  Offset sortiert, Platz für alles, was die Warteschlange je Block abgibt (512); Überlauf beendet
  die Stimme statt sie hängen zu lassen (Zähler). Note-Off gilt nur für denselben MIDI-Kanal und
  Ton.
- **Neuer Abspielbesitzer `LoopPlaybackDSP`** (LR-04/10): Körner, Slice-Stimmen und Auslöser in
  einem nur vom Ausgangs-Render veränderten Objekt; Rücksetzen bei neuer Belegung, neuem Material
  und Wechsel der Abspielart (kein Rest des alten Klangs); Speicher vorab belegt; Abspielart ohne
  `allCases` im Render.
- **Stücklänge in der Taktart des Materials** (LR-06): 1/4 ist auch in 6/8 ein Viertel
  (`AudioLoopStorage.sixteenthsPerBar`, die Vorberechnung übernimmt ihn).
- **Verkürzung mit fester Länge** (Stephans Entscheidung): Taktanker tragen Puls und Pulse je
  Takt; der verkürzte Loop zählt Pulse seit Start, 5/8 bleibt 5/8 auch über Taktartwechsel.
- **Rückgängig vollständig** (LR-08): Undo des Ausgangs nimmt die automatische Umschaltung auf die
  Slice-Spur zurück; Undo von „Audiodatei laden“ stellt Taktzahl und Verkürzung wieder her.
- **Laden im Hintergrund** (LR-09): Lesen und Umrechnen blockieren die Bedienung nicht, liest nur
  so viel, wie 16 Takte brauchen; Arbeitspuffer vorher im Speicherbudget.
- Kein neuer Presetschlüssel.

## [1.20.34] — 2026-11-22

- **Loop verkürzen** (Stephan: „von 6/8 auf 5/8“). Im Längenmenü der Loop-Spur: „Ganze Länge“
  oder „Verkürzen auf ▸“ in Achteln (in x/16-Takten Sechzehnteln), auch mit Material. Der
  verkürzte Loop läuft in seiner eigenen Länge gegen den Takt — 5/8 in einem 6/8-Projekt
  verschiebt sich jeden Takt um ein Achtel, wie die polyrhythmischen Spuren. Ort aus der
  absoluten Lage seit Start (Takt × Taktlänge + Abstand) modulo Länge; Naht 1 ms geblendet.
  Die Abspielarten wirken innerhalb der verkürzten Länge. Wellenform: nicht gespielter Rest
  abgedunkelt mit Endlinie; Taste zeigt z. B. „5/8“. Material bleibt unverändert.
- **Behoben (1.20.33):** Eine geladene Datei mit z. B. 3 Takten zeigte nach dem Laden des
  Projekts 4 Takte — erlaubt ist jetzt jede Taktzahl 1…16.
- **Presetformat:** optionaler Schlüssel `trim` je Loop-Kanal (`units`, `perBar` in
  Sechzehnteln; als Anteil gedeutet, ein Taktartwechsel verschiebt die Länge nicht). Ältere
  Versionen ignorieren ihn (ganze Länge). Grenzen: Slice-Spur und Echtzeit-Zeitdehnung nutzen die
  ganze Länge; bei Taktartwechseln im Song gilt die Taktlänge des Materials.

## [1.20.33] — 2026-11-22

- **Audiodatei in die Loop-Spur laden und als WAV sichern.** Neue Taste FILE neben CLR:
  „Audiodatei laden …“ (WAV, AIFF, CAF, MP3, M4A …) und „Loop als WAV sichern …“ (24 Bit, Rate
  des Materials). Eine Datei lässt sich auch auf die Wellenform ziehen. Der Loop übernimmt die
  Länge der Datei in Takten (gerundet, 1…16) und spielt sie im Projekttempo (Aufnahmetempo so
  gesetzt, dass die Datei die Takte genau füllt; die vorhandene Zeitdehnung passt sie an).
  Länger als 16 Takte: im Projekttempo abgeschnitten. Mono auf beide Seiten. Laden ist mit
  ⌘Z rückgängig zu machen (versionsgebunden wie Löschen); die Taktzahl folgt dem Material.
- Kein neuer Presetschlüssel; geladenes Material wird wie aufgenommenes im Projekt gespeichert.

## [1.20.32] — 2026-11-22

- **Slice-Spur:** Eine Step-Spur kann eine Loop-Spur als Ausgang wählen (Ausgangsmenü, Eintrag
  „<Name> (Stücke)“). Der Loop schaltet dann auf die Abspielart „Stücke per Step-Spur“ (STP) und
  spielt nur noch auf Steps: Ton C1 = Stück 1, C#1 = Stück 2 … (umlaufend), Anschlag =
  Lautstärke, Note-Off blendet aus; Stücklänge im Menü der Abspielart (1/16 … 1/2). Ein neues
  Stück blendet das laufende in 1 ms aus. Zeitgenau über die Warteschlange des Loop-Kanals
  (dieselben Zeitstempel wie bei Instrumenten); auch das MIDI-Keyboard spielt Stücke, wenn die
  Spur im Fokus auf den Loop geht. Stücke laufen im Aufnahmetempo.
- Ausgangsregel geändert: Notenspuren erreichen jetzt auch Loop-Kanäle (`TrackOutput.instrument`
  mit Loop-Kanal-ID); kein neuer Presetschlüssel, `play.mode` kennt `steps`.

## [1.20.31] — 2026-11-22

- **Abspielart Granular (GRN)** für die Loop-Spur (Paket 2, Abschluss der Abspielarten). Der
  Loop klingt als Wolke aus Körnern: Länge 30/60/120/250 ms (±25 %, Menü „Korngröße“), Hann-
  Fenster, vier überlappend, gestreut um die laufende Stelle um bis zu ±¼ Loop (Menü
  „Streuung“, 25…100 %), ab 75 % Streuung spielt jedes achte Korn rückwärts. Höchstens 16 Körner,
  feste Plätze im Kern, Zufall aus Hash (keine Allokation, kein Zufallsgenerator im Render).
  Pegel bleibt etwa beim Original. Wie die anderen Arten nicht während der Echtzeit-Zeitdehnung.
- Presetschlüssel `play.mode` kennt `granular`; ältere Versionen laden dann Vorwärts.

## [1.20.30] — 2026-11-22

- **Abspielarten der Loop-Spur** (Stephan: „Könnte man die Loop auch vorwärts/Rückwärts oder
  Glitchy oder Granular oder Random … ablaufen lassen?“; Paket 1 von 3, Granular folgt).
  Neue Taste neben GATE mit Menü: Vorwärts ▶, Rückwärts ◀, Pingpong ◀▶ (Durchläufe im
  Wechsel), Zufällige Stücke RND, Glitch GLT (Stottern mit Viertel/Halbe des Stücks,
  Stück rückwärts, Sprung in ein anderes Stück); dazu Stücklänge (1/16 … 1/2) und Stärke
  (25 … 100 % der Stücke). Immer im Takt: jeder Durchlauf beginnt auf der Taktgrenze, der
  Zufall ist je Durchlauf, Stück und Kanal fest gewürfelt (zustandslos, `LoopPlayMap`, im
  Render keine Zufallszahlen und kein Zustand). Versetzte Stücke werden an ihren Rändern 1 ms
  ein-/ausgeblendet; unveränderte Stücke nur an Rändern zu einem versetzten Nachbarn. Die
  Aufnahme bleibt unverändert. Grenze: während der Echtzeit-Zeitdehnung (Tempo weicht ab, bis
  die Vorberechnung fertig ist) spielt der Loop vorwärts.
- **Presetformat:** optionaler Schlüssel `play` je Loop-Kanal (`mode`, `slice`, `amount`);
  ältere Dateien laden mit Vorwärts, ältere Versionen ignorieren den Schlüssel.

## [1.20.29] — 2026-11-22

- **Taktzahl der Loop-Spur als Auswahlfeld wie der MIDI-/Instrument-Wähler** (Stephan: „Dann
  sieht es konsistenter aus“): farbiges Feld in Spurfarbe mit Pfeil, gleiche Breite; mit
  Material grau (Länge gesperrt, wie bisher). Nur Darstellung.

## [1.20.28] — 2026-11-22

- **Wellenform der Loop-Spur in Bildpunktauflösung** (Stephan: am iMac gröber als am MacBook).
  Bisher immer 400 Abschnitte, auf dem breiten 5K-Fenster grob. Jetzt so viele wie die Anzeige
  Bildpunkte breit ist (100…4096, `AudioLoopDisplay.setWantedBuckets`); schmale Abschnitte ohne Fuge.
- **Spurfarbe als Farbfeld-Fenster** (Stephan: „Die Farben sollten beim Dropdownmenü zu sehen
  sein und nicht nur Color 1,2,3,4“). macOS 12 zeigt in SwiftUI-Menüs keine Symbole. Der
  Menüeintrag „Spurfarbe …“ öffnet an der Maus ein kleines Fenster mit den 16 Farben als Feldern
  (aktuelle umrandet, Name als Hilfetext) und dem Farbrad; Klick setzt die Farbe (Undo) und
  schließt, Esc oder Klick daneben schließt (`TrackColorPalette`).
- **Audiospur zeigt ihre Farbe im Kopf** (Farbpunkt wie bei den anderen Spuren).

## [1.20.27] — 2026-11-22

- **Mithören ohne Knarzen** (Stephan, iMac: „der Monitor knarzt, wenn nichts läuft und ich
  Gitarre spiele“). Audio-Diagnose: rund 94 Korrekturen je Sekunde, also bei jedem Block. Die
  Taktbrücke zwischen Eingangs- und Ausgangs-Engine verwarf bzw. wiederholte höchstens einen
  Frame je Block (deckt 0,2 % ab) mit einer Hysterese von 48 Frames. Jetzt liest der Ausgang mit
  veränderlicher Rate und interpoliert linear: Sollrate Eingangs-/Ausgangsrate, PI-Regelung auf
  den gemittelten Füllstand (±1 %), Sollwert mit Reserve von einem Eingangs- plus Ausgangsblock;
  Notgrenze der Tiefe 8192 statt 2048 Frames (Eingänge mit großen Blöcken wurden gekappt).
  Simuliert: gleiche Takte, ±0,3 %, 4096er-Eingangsblöcke, 441/480 — ohne Bruch.
- Diagnose je Loop-Kanal zusätzlich: `monCorrPPM`, `monFill`, `inRate`, `inFrames`, `outFrames`;
  `monitorSlips` zählt jetzt hörbare Brüche (Ring leer oder zu tief).
- **Absturz beim Abbau einer Engine mit MIDI-Eingang** (Keyboard-Weg aus v1.20.23, im
  Testvolllauf): `LiveKeys` hält das Rack am Leben; `MIDIManager` schließt seine Anschlüsse in
  `deinit`, `cleanup` ist einmalig.

## [1.20.26] — 2026-11-22

- **FoF läuft ohne Sandbox — der Dialog „Sicherheitseinstellungen senken“ kommt nicht mehr**
  (Stephan: „diese Meldung bitte endgültig deaktivieren“). Der Dialog gehörte zur
  Sandbox-Ausnahme `temporary-exception.audio-unit-host`; macOS merkt sich die Zustimmung je
  Code-Hash und fragte nach jeder neuen Version erneut. Gemessen: ohne die Ausnahme, aber in der
  Sandbox lädt Odin2 nicht (`userCanceledErr`); ohne Sandbox laden und klingen Odin2 und Surge XT.
  Plug-ins laden weiter out-of-process. Entitlements: nur noch `device.audio-input` (gehärtete
  Laufzeit bleibt, Notarisierung unverändert).
- **Übernahme beim ersten Start** (`SandboxMigration`): Einstellungen (Sprache, letzte Dateien,
  Fenstergröße, MIDI-Kennungen, Sample-Ordner …) aus `~/Library/Containers/<Kennung>/Data`,
  Notizen nach `~/Library/Application Support/FIRSTofFIFTH`. Einmalig, Container hat Vorrang.
- **Lesezeichen** (letzte Dateien, Sample-Ordner) über `Bookmarks`: mit Sicherheitsbereich, sonst
  einfach — alte Lesezeichen aus der Sandbox-Zeit lösen weiter auf.
- Audio-Diagnose liegt jetzt in `~/Library/Application Support/FIRSTofFIFTH/Diagnostics`.

## [1.20.25] — 2026-11-22

- **Fortschrittsbalken unter macOS 12 wirklich an seinem Step** (Stephan, Bildschirmfoto iMac:
  Am spielt, der Balken läuft ab der Mitte von F). Ursache war nicht die Animation: LED und Balken
  lagen als zwei Ansichten ohne eigenen Stapel im Overlay; macOS 12 stapelte sie senkrecht und
  mittig, der Balken eines Takt-Steps stand damit (Reihenbreite − Stepbreite) / 2 = 1,5 Steps
  rechts. Jetzt ein ausdrücklicher `ZStack(alignment: .topLeading)`. Neuere macOS legten sie
  übereinander, dort war es schon richtig. Die Ebenen-Animation aus v1.20.23 bleibt.

## [1.20.24] — 2026-11-22

- **Breite langer Steps: 1:1, halb oder Auto** (Stephan: „wählbar zwischen normal (1:1), halb
  so breit und auto“; 1:1 heißt zeitgetreu). Die Taste ↔ im Spurkopf bietet nur noch diese drei:
  1:1 — so breit wie die Zeit (ein Takt-Step = 16 Sechzehntel-Steps, passt unter die anderen
  Spuren), ½ — halb so breit, Auto — kompakt nach Länge wie bisher. Steps mit Länge „Gruppe“
  (verschieden lang) bleiben Auto, 1:1 und ½ sind dort gesperrt. Rasterlinien langer Steps
  rechnen mit gebrochenen Breiten. **Presetformat:** Schlüssel `width` kann jetzt −1 (1:1) und
  −2 (halb) tragen; feste Breiten 1…8 älterer Dateien gelten weiter. Ältere FoF-Versionen
  lesen −1/−2 als Auto.

## [1.20.23] — 2026-11-22

- **MIDI-Keyboard spielt das Instrument der Spur im Fokus** (Stephan: „Das Instrument des
  markierten Tracks müsste man mit einem angeschlossenen MIDI Keyboard spielen können.“). Alle
  angeschlossenen MIDI-Quellen hängen an einem eigenen Eingang „FIRSTofFIFTH Keys“ (getrennt vom
  Clock-Eingang der Einstellungen); Noten, Pedal, Modulation, Pitchbend und Aftertouch gehen an
  das Instrument der Spur mit dem blauen Rahmen, immer auf Kanal 1. Externe MIDI-Spuren und
  Spuren ohne Fokus spielen nicht. Ein Note-Off geht an das Instrument, das das Note-On bekam;
  beim Fokuswechsel werden Pedal und Pitchbend am alten Instrument zurückgesetzt. Ausgenommen
  sind die eigene virtuelle Quelle und die Quellen des gewählten MIDI-Ausgangsgeräts (ein
  IAC-Bus als Ausgang käme sonst zurück). Technisch: `LiveKeys` (Empfangsthread, Notentabelle
  ohne Heap), dritter Ring `AUEventQueue.pushLive` je Instrument, Ziel als Atomic von Main.
- **Fortschrittsbalken als Core-Animation-Ebene** (Stephan, iMac/macOS 12: der Balken der
  Akkordspur begann im ersten Takt mitten unter dem zweiten Step). Die SwiftUI-Animation aus
  v1.20.21 lief unter macOS 12 weiter in die Lage. Jetzt streckt eine `CABasicAnimation`
  (`transform.scale.x`) eine am linken Rand verankerte Ebene; SwiftUI animiert nichts mehr.

## [1.20.22] — 2026-11-22

- **Fortschrittsbalken erst ab einem Takt Steplänge** (Stephan: „Ab einem Takt bitte erst“).
  Bisher ab jedem langen Step (länger als eine Achtel). Maß ist der Takt der Projekt-Taktart,
  je Step geprüft (Gruppen-Spuren haben verschiedene Längen): `PadProgressBar.shows`. Kürzere
  Steps zeigen nur die LED. Die übrige Darstellung langer Steps (Längenangabe, Raster) bleibt.

## [1.20.21] — 2026-11-22

- **Fortschrittsbalken langer Steps stand nach rechts versetzt** (Stephan, Bildschirmfoto Spur
  „Lange Steps“: beim zweiten Akkord begann der Balken mitten in der Taste). `PadProgressBar`
  animierte eine Breite im `GeometryReader`; beim Einsetzen an einer neuen Taste lief die Lage
  mit. Jetzt eine volle Leiste mit `scaleEffect(x:anchor: .leading)` — die Animation berührt nur
  die Zeichnung, nicht das Layout. Nur Anzeige.

## [1.20.20] — 2026-11-22

Stephan: „die Dateien sollten nicht .json sondern .fof heißen, damit sie mit fof assoziiert werden
können.“

- **Projektdateien heißen `.fof`.** Eigener Dateityp `com.firstoffifth.project` (Endung `fof`,
  Inhalt unverändert JSON), angemeldet in `Support/Info.plist` (`CFBundleDocumentTypes` mit
  FoF als Besitzer, `UTExportedTypeDeclarations`, Dokumentsymbol vom System aus dem App-Symbol).
  Das Projekt nutzt dafür `INFOPLIST_FILE` zusätzlich zur erzeugten Info.plist.
- **Doppelklick im Finder öffnet das Projekt in FoF** (`AppDelegate.application(_:open:)` →
  `openProject(at:)`, bei ungesicherten Änderungen dieselbe Nachfrage wie ⌘O). Startet FoF erst
  durch den Doppelklick, wird die Datei geladen, sobald das Fenster steht. Die Szene nimmt selbst
  keine Dateien an (`handlesExternalEvents(matching: [])`), sonst öffnete sich ein zweites Fenster.
- Speichern schlägt `.fof` vor; Öffnen nimmt `.fof` und ältere `.json`-Dateien. Eine geöffnete
  `.json`-Datei speichert ⌘S weiter an dieselbe Stelle; „Speichern unter“ legt `.fof` an.
- Presetformat unverändert. Tests `ProjectFileTypeTests`.

## [1.20.19] — 2026-11-22

Offene Punkte aus der Codex-Prüfung (R15-04, R15-06, `.agent_handoff/latest_codex_review_1_20_15.md`):

- **VoiceOver für die gezeichneten Reihen** (R15-04). Läuft VoiceOver, liegt über jeder sichtbaren
  Step-Taste und jedem CC-Knopf ein unsichtbares Element (`LaneA11yElements`): Name „Step 3“,
  Wert „On, E4, velocity 90“ bzw. „Off“; Standardaktion schaltet an/aus, Erhöhen/Verringern
  ändert die Tonhöhe um einen Halbton (mit Undo; nicht bei festem Ton der Spur), benannte Aktionen
  „Edit“ (Edit-Card) und „Select“ (markieren). CC-Knopf: Wert, Erhöhen/Verringern in Achterschritten,
  Standardaktion Mitte (63). Ohne VoiceOver entstehen diese Ansichten nicht — jede Zelle als Ansicht
  kostete wieder Layout bei Scroll und Zoom. Nicht enthalten: eigene Tastaturnavigation zwischen
  Steps (Pfeiltasten). Den Bedienbaum selbst baut SwiftUI im Testlauf nicht auf; geprüft sind
  Inhalte (`LaneA11yItem.steps/knobs`) und die Kopplung an VoiceOver. Mit eingeschaltetem
  VoiceOver am Gerät noch nicht ausprobiert.

- **Fortschritt langer Steps nach Anschlag statt nach Stepnummer.** Der Playhead einer Spur trägt
  jetzt den ganzen Anschlag (`TrackPlayhead.Hit`: Step, Beginn in Hostzeit, laufende Nummer).
  Wiederholt eine Spur denselben Step (Ein-Step-Spur), beginnt der Balken neu; vorher blieb er
  voll stehen. Scrollt ein laufender langer Step ins Bild, beginnt der Balken beim schon
  verstrichenen Anteil statt bei null (`PadProgressBar.elapsedFraction`).
- Veröffentlicht wird weiter nur bei Änderung: ohne Beginn (Stop, Patternwechsel) nur bei anderem
  Step, mit Beginn auch bei gleichem Step und neuem Beginn.
- Tests `PlaybackDisplayStateTests.repeatedStepIsANewHit`, `progressStartsAtElapsedFraction`,
  `LaneAccessibilityTests`.

## [1.20.18] — 2026-11-22

Stephan: „wenn man in die Spur klickt, sollte die auch optisch markiert sein.“

- **Berührte Spur mit Rahmen:** Ein Klick in eine Step-Spur (Taste, Lücke, Spurkopf, Rechtsklick)
  oder eine Markierung darin legt einen blauen Rahmen in der Farbe markierter Steps um die Zeile.
  Das ist die Spur, auf die ⌘A wirkt. CC- und Loop-Spuren werden nicht Ziel.
- Technik: `LaneFocus` (eigenes Objekt an `StepSelectionState`, ändert sich nur beim Spurwechsel),
  gelesen nur vom Blatt `LaneFocusRing` je Zeile. Die Berührung zählt schon beim Drücken
  (`StepGridView`, Lane-Geste). Wird die Zeile neu gebaut (faule Liste), ist die neue Zeile wieder
  Ziel. Tests in `StepSelectionTests`.

## [1.20.17] — 2026-11-22

Stephan: „Es muss eine einfache Möglichkeit geben, alle Steps einer Lane auf die gleiche
Tonhöhe einzustellen.“

- **⌘A markiert alle Steps** der Spur, in der gerade markiert ist (⇧-Klick) oder zuletzt geklickt
  wurde. Danach öffnet **⌘I** den Mehrfacheditor (Tonhöhe, Velocity, Gate … für alle auf einmal).
  ⌘I folgt „Informationen“ im Finder; ⌘E ist bei Apple „Auswahl für Suche“.
- **Spurmenü** (Rechtsklick auf den Spurkopf): „Alle Steps markieren“ und „Markierte Steps
  bearbeiten …“.
- **Rechtsklick auf einen markierten Step** öffnet den Mehrfacheditor der Markierung; auf einen
  nicht markierten wie bisher die Edit-Card dieses Steps.
- **Keine Leiste mehr über den Steps.** Die Markierung steht in der Statusleiste unten:
  „3 steps selected — ⌘C copy · ⌘V paste · ⌫ clear · ⌘I edit · ⌘A all · esc deselect“.
  Neu: ⌫ leert die markierten Steps (mit Undo).
- Technik: höchstens eine Spur trägt eine Markierung (`StepSelectionState` an der Engine, Leser
  Statusleiste und `StepSelectionCommands`); die Zeilen beobachten ihn nicht. Die Tastenbefehle
  liegen einmal je Fenster statt je Zeile (vorher meldete jede markierte Zeile ⌘C/⌘V an).
  Bearbeitet man Text, gehen ⌘A/⌘C/⌘V/⌫ an das Textfeld. `StepSelectionToolbar` entfällt.
  Tests `StepSelectionTests`.

## [1.20.16] — 2026-11-18

Codex-Prüfung von v1.20.10–v1.20.15 (`.agent_handoff/latest_codex_review_1_20_15.md`):

- **Ziel beim Drücken festgehalten** (R15-01): Die Lane-Geste bestimmt die Taste beim Drücken,
  nicht erst nach 8 pt Bewegung; Scrollen oder Zoomen während des Drucks lenkt ihn nicht auf eine
  andere Taste um. Ein Klick zählt nur, wenn auf derselben Taste losgelassen wird. Ein neuer
  Startpunkt beginnt einen neuen Druck, auch wenn der alte nie sauber endete.
- **Doppelklick am CC-Knopf über die Klickzahl des Systems** (R15-02) statt eigener Zeitmessung.
- **Laufender Step: nur LED und Fortschritt über der Reihe** (R15-03, `StepPlayheadLED`); vorher
  lag ein zweites Tastenbild darüber, halbtransparente Zustände (Drag-Quelle) deckten doppelt.
- **Abbruch beim Verschwinden** (R15-05): Verschwindet eine Zeile mitten in einer Geste, bricht
  sie ihre Sitzung (Tonhöhe mit Vorschau aus, Tausch, Rubber-Band) ab; CC-Drehen ebenso.
- Edit-Card einer weggefallenen Taste wird geschlossen (Stepzahl verkleinert).
- Tests: Playhead-Zähler auf `StepPlayhead`, Tastenreihe folgt dem Playhead nicht (`StepRow` = 0).
- Offen: Bedienungshilfe (VoiceOver) für gezeichnete Reihen (R15-04), Fortschritt langer Steps
  nach Anschlagszeit statt Index (R15-06, teils älter).

## [1.20.15] — 2026-11-18

- **CC-Lanes: Knopfreihe als eine Zeichnung** (`CCKnobRowCanvas`, `CCKnobLayout`): Bisher war
  jeder Knopf samt LED, Bögen, Kappe und Beschriftung eine eigene Ansicht mit eigener Geste, und
  alle Knöpfe der Lane existierten, auch außerhalb des Bilds. Jetzt nur der sichtbare Ausschnitt
  (`StepWindow`), in einem Canvas gezeichnet; Drehen (140 pt = ganzer Bereich) und Doppelklick
  (Mitte) wertet die Lane aus, Trefferfläche wie bisher der Bogenkreis. Nur die LED des
  laufenden Steps folgt dem Playhead. Messung 16 CC-Spuren × 64 (Debug): Hauptthread bei
  Wiedergabe 35 → 14 %, Scrollbild 65 → 9 ms, Zoombild 150 → 29 ms. Pixelvergleich mit der
  bisherigen Zelle (`CCKnobRowTests`).
- **Knopfkappe gezeichnet** (`KnobFace`, überall wo Drehknöpfe sitzen): fünf Formen mit
  gemeinsamem Schatten wurden je Bild einzeln beschattet, auch der gestrichelte Rand; jetzt ein
  Durchgang. Bild gleich (`KnobFaceTests` gegen `KnobFaceReference`, nur DEBUG).
- **Wächter der Audioausgabe fragt jede Plug-in-Latenz nur einmal je Durchlauf.** Ein Plug-in in
  eigenem Prozess antwortet über XPC (gemessen ~40 µs je Abfrage, in-process 0,2 µs); Kette,
  Effektvorlauf und Zweigplan lasen dieselbe Einheit bis zu dreimal, viermal je Sekunde.
- Gemessen, nicht geändert: Wellenform der Loop-Spur während der Aufnahme (2–4 ms in Debug,
  höchstens viermal je Sekunde je Loop); eingeklappte Spuren sind bereits ein Canvas.

## [1.20.14] — 2026-11-18

- **Tastenreihe je Spur als eine Zeichnung** (`StepRowCanvas`): Bisher war jede sichtbare
  Step-Taste eine eigene Ansicht mit Klick-, Zieh-Geste, Popover und Tooltip. Beim Zoomen
  ändern sich alle Breiten, und SwiftUI verwaltete je Bild Hunderte Ansichten neu (Messung
  32 × 64: ~85 % der Zeit Verwaltung). Jetzt zeichnet ein Canvas je Spur alle sichtbaren Tasten;
  der laufende Step liegt als eigene Taste darüber und folgt allein dem Playhead.
  Zoombild 54 → 30 ms, Scrollbild ~10 ms (Debug).
- **Eine Geste je Lane:** Klick (an/aus, ⌥ Edit-Card, ⇧ markieren, Learn-Ziel), Ziehen an einer
  Taste (senkrecht Tonhöhe bzw. ⌥ Velocity, waagerecht Tausch/⌥ Kopie) und Rubber-Band aus einer
  Lücke laufen über eine Geste; der Startpunkt entscheidet (`LaneGeometry.stepIndex`).
  Verhalten unverändert; Eck- und Streckgriffe behalten eigene Gesten.
- Edit-Card hängt an einem festen Anker, der auf die offene Taste rückt.
- `StepButtonView` ist nur noch Anzeige (laufender Step, Bild-Tests); Tastenbild aus
  `StepFaceModel.make`. Beschriftungs-Zwischenspeicher mit der Farbe als Schlüssel.
- `MixerObservationTests` wartet das Einschwingen ab (Plug-in-Liste/Audiostart unter Last).

## [1.20.13] — 2026-11-18

- **Mixer: Faderziehen baut nur den eigenen Kanalzug neu.** Jede Fader-, Pan-, Mute- oder
  Solo-Änderung ändert die Kanalliste des Racks; bisher lief dabei jeder Kanalzug neu. Jetzt
  bekommt der Kanalzug seinen Rack-Zustand als Werte (Status, Effektstatus, Pegel, Aux-Angebot,
  Spuren) und vergleicht sie (`ChannelStrip: Equatable`); er beobachtet die Engine nicht mehr
  (`\.sequencerEngine`). Messung 16 Kanäle (Debug): Faderbild 61 → 19 ms, Summenfader 58 → 14 ms.
- Abtastrate des Ausgangs für Anzeigen gemerkt (`AudioGraph.displaySampleRate`, bis zum nächsten
  Gerätewechsel); bisher fragte der Mixer das Audiogerät bei jedem Faderbild. Die Verdrahtung
  fragt weiter frisch.
- Test `MixerObservationTests`.

## [1.20.12] — 2026-11-18

- **Beschriftung der Step-Tasten zwischengespeichert** (`StepFaceText`): Zoomen ändert nur die
  Breite, nie den Text; gesetzte Zeilen (CoreText, SF Mono wie SwiftUI) werden je Text/Größe/
  Farbe einmal erzeugt und danach nur gezeichnet. Zoombild 59 → 54 ms (Debug, 32 × 64).
- Zusatzzeilen (HOLD/DRONE/Ratchet/Wahrscheinlichkeit) liegen jetzt auf ganzen Punkten wie bei
  SwiftUI; Pixelabweichung zur bisherigen Taste halbiert.

## [1.20.11] — 2026-11-18

- **Step-Tasten gezeichnet statt zusammengesetzt** (`StepFace`): Jede Taste bestand aus rund
  15 SwiftUI-Ansichten (Kunststoffkörper mit Verläufen und Kante, LED mit Fassung und Leuchten,
  Beschriftungen, Velocity-Streifen), die SwiftUI bei jedem Scroll- und Zoombild neu platzierte.
  Jetzt zeichnet ein `Canvas` dasselbe Bild in einem Durchgang; Bedienung, Hilfe-Text und
  Learn-Ring bleiben außen. Messung 32 × 64: Scrollbild 27 → 11 ms, Zoombild 83 → 59 ms,
  Hauptthread bei Wiedergabe ~30 → ~21 % (Debug).
- Bild gleich: `StepFaceTests` vergleicht die gezeichnete Taste Pixel für Pixel mit der bisherigen
  (`StepFaceReference`, nur DEBUG) in zwölf Zuständen und drei Breiten. Einzige Abweichung: eine
  übervolle Taste (Ratchet + Wahrscheinlichkeit) wuchs bisher über ihren Rahmen hinaus; jetzt
  bleibt sie darin, der Notenname wird verkleinert und der Velocity-Streifen liegt unter dem Text.
- Learn-Ring nur noch gebaut, wenn er sichtbar ist.
- Die geplante eigene AppKit-Ebene je Spur (Codex LH-01) ist damit für flüssiges Scrollen nicht
  mehr nötig und zurückgestellt.

## [1.20.10] — 2026-11-18

Stephan: „Wir bauen alles um, was bremst.“ Messung (Debug, Fenster 2300×1300, 32 Spuren ×
64 Steps): Wiedergabe lastete den Hauptthread voll aus (99 %, Bild 79 ms).

- **Positionsanzeige auf Ebenen** (größter Einzelposten): Die 30-Hz-`TimelineView` weckte bei
  jedem Bild den Layout-/Render-Durchlauf des ganzen Fensters; ein eigenes `NSHostingView` half
  nicht. Jetzt Textebenen am Anzeigetakt des Fensters (`MeterTicker`), geschrieben nur bei
  geändertem Text, feste Feldbreiten (Takt bis 9999), Bedienungshilfe liest den aktuellen Wert.
  Wiedergabe: Hauptthread 99 % → ~30 %.
- **Laufanzeigen der Loop-Spur** ebenso: Eingangspegel und Wiedergabeort als Ebenen am
  Anzeigetakt, Blinken der Aufnahmetaste als Ebenen-Animation des Render-Servers
  (beleuchtet/unbeleuchtet im Gegentakt, Bild wie vorher).
- **Nur sichtbare Spuren werden gebaut** (faule Spurliste). Die Scrollbreite kommt aus dem
  Modell (`LaneShapes`) statt aus den gezeichneten Zeilen; Inhaltsänderungen (auch Rückgängig
  an einer weggescrollten Spur) und Einklappen meldet die Engine. Spurziehen leitet Zeilen
  außerhalb des Bildes aus der Reihenfolge ab und merkt sich deren zuletzt gemessene Höhe.
- **Nur sichtbare Steps je Spur** (`StepWindow`, Blöcke zu 8 Steps plus Rand); eine offene
  Edit-Card und ein laufender Step-Drag bleiben gebaut.
- **LED-Zustellung** höchstens alle 16 ms (Polyrhythmik: Spuren mit eigenen Zeitpunkten ergaben
  sonst Hunderte Fensterdurchläufe pro Sekunde); reine Anzeige, Timing unberührt; neue Sitzung
  beginnt ohne Wartezeit.
- Gesamt in der Messszene: Bild bei Wiedergabe 79 → ~1 ms, Scrollbild 215 → 27 ms, Zoombild
  472 → 83 ms. Scrollen/Zoomen bleiben der nächste Umbau (Spurinhalt als eigene Ebene,
  Prototyp nach Codex LH-01…).
- Tests `VisibleContentTests`, `PositionTextTests`; Codex-Review LH-02…LH-06 eingearbeitet.

## [1.20.9] — 2026-11-17

Codex-Abschlussreview der Nacht (`.agent_handoff/latest_codex_abschlussreview_2026-11-17.md`).

- **Gespielte Noten an der richtigen Spur** (AR-01): Die Meldung „Noten gespielt“ trägt jetzt
  Slot und Epoche der Spur statt ihrer Position, wie die LEDs. Wurde zwischen Anschlag und
  Anzeige eine Spur eingefügt oder verschoben, landeten die Noten bisher bei der Nachbarspur —
  und damit auch deren sofortige Note-Offs beim Entfernen/Patternwechsel.
- **Gleicher Akkord zweimal** (AR-02): Das Ausblenden nach Gate-Dauer trifft nur den Anschlag,
  der es geplant hat (Generation am ViewModel), nicht einen gleichen späteren.
- **LED-Zustellung** (AR-03/04): Gelöschte Spuren verlieren auch ihre noch ausstehenden
  Updates; bei Überlauf der Warteschlange fällt das älteste Update weg, statt vorzeitig zu
  leuchten.
- **MIDI-Kennung** (AR-05): Gespeichert wird nur eine Kennung, die CoreMIDI angenommen hat;
  eine belegte gespeicherte Kennung (zweite Instanz) wird nicht überschrieben, sondern gemeldet.
- `StepButtonView` vergleicht zusätzlich die ViewModel-Identität (Wiederherstellen mit gleicher
  UUID). Doku angeglichen (Fensteranteil je Seite, Scheduler-Vertrag, veraltete Kommentare).
- Tests `pruneAlsoDropsPendingUpdates`, `queueIsBounded` (nichts vorgezogen),
  `FiredNotesGenerationTests`.

## [1.20.8] — 2026-11-17

- **Spur einfügen ohne Hänger** (Stephan: „Beim Einfügen eines neuen Tracks hakt die Optik
  auch“; Codex GUI-P04 und Nachanalyse IR-01–IR-04). Gemessen mit 18 Spuren à 32 Steps:
  bisher liefen beim Einfügen alle rund 480 Step-Tasten und alle Zeilen neu, jetzt nur die
  16 Tasten der neuen Spur und zwei, drei Zeilen; Layout+Zeichnen ~200 → ~125 ms (Debug).
- Ursache 1: Jede Strukturänderung setzte das leere MIDI-Learn-Ziel erneut auf „leer“ — das
  weckte jede Taste. `SequencerEngine.learnTarget` schreibt jetzt nur bei echter Änderung.
- Ursache 2: Zeilen, Spurköpfe, Raster und Griffe beobachteten die ganze Engine. Sie holen sie
  jetzt nur als Aktionsziel (`\.sequencerEngine`), die Taktart kommt als Umgebungswert
  (`\.projectMeter`). `TrackRowView` hat eine Vergleichsgrenze (ViewModel, Position, „letzte
  Spur“, „einzige Spur“). Ein Engine-Signal ohne Strukturänderung lässt keine Zeile mehr neu
  laufen (~100 → ~25–40 ms).
- `StepButtonView` vergleicht die Spurposition mit (Learn-Ring und -Aktion nach Verschieben).
- Test `ObservationHygieneTests.insertingATrackRunsOnlyTheNewTracksButtons`.

## [1.20.7] — 2026-11-17

- **Step-LEDs nur noch je Spur** (Stephan: „LEDs? Beim Einfügen eines neuen Tracks hakt die
  Optik auch“; Codex-Review GUI-Performance). Bisher horchten alle LEDs aller Spuren auf eine
  gemeinsame Liste; schaltete eine Spur weiter, prüfte FoF die LEDs aller Spuren. Jetzt hat jede
  Spur ihren eigenen Playhead, gebunden an die Spur selbst statt an ihre Position.
- **Zustellung zum Tick-Zeitpunkt** über eine begrenzte Warteschlange mit einem einzigen Wecker
  statt eines eigenen Auftrags je Ereignisgruppe. Kommt Main ins Hintertreffen, wird je Spur nur
  der neueste Stand gezeigt.
- **Spur einfügen während der Wiedergabe:** Die LEDs der übrigen Spuren bleiben an (bisher
  wurden alle kurz dunkel geschaltet); die neue Spur leuchtet ab ihrem ersten Step mit.
- Tests `PlaybackDisplayStateTests`, `PlaybackDisplayEngineTests`, `ObservationHygieneTests`
  (eine Spur weckt nur ihre Zellen).

## [1.20.6] — 2026-11-17

- **Pegelanzeigen im Mixer neu gebaut** (Stephan: „Das soll professionell werden“; Vorbild XAir,
  Codex-Review GUI-Performance). Balken und Übersteuerungsfeld liegen jetzt auf eigenen
  Core-Animation-Ebenen statt in einem SwiftUI-Bild, das 30-mal pro Sekunde je Kanal neu
  gezeichnet wurde und dabei das ganze Fenster mitzog. Ein gemeinsamer Takt je Fenster treibt alle
  Anzeigen; er ruht, wenn das Fenster verdeckt oder im Dock ist. Nach dem Abklingen ändert sich
  nichts mehr. Aussehen, Abfall (20 dB/s), Übersteuerungshalten (2 s) und Klick zum Löschen
  bleiben. Tests `MeterLayerTests` (auch Bildprüfung).

## [1.20.5] — 2026-11-17

- **Pegelanzeigen im Mixer entlastet** (Stephan: „GUI fühlt sich leicht sediert an“). Messung am
  iMac (5K, vier Kerne, macOS 12): der Hauptthread war zu rund 86 % mit Zeichnen beschäftigt, der
  größte Einzelposten waren die dB-Ziffern der Kanalmeter, die 30-mal pro Sekunde je Kanal neu
  gesetzt wurden. Die Ziffern liegen jetzt auf einer eigenen, ruhenden Ebene; animiert werden
  nur Balken und Übersteuerungsfeld. Erster Schritt; geplant ist der Umbau der Meter auf
  Core-Animation-Ebenen wie in XAir.

## [1.20.4] — 2026-11-17

- **MIDI-Anschlüsse heißen „FIRSTofFIFTH“** (Stephan: „die alten Namen müssen weg“). Der
  virtuelle Ein- und Ausgang hieß bisher „Vintage Sequencer“; auch Client und interne Ports
  tragen jetzt den Produktnamen. Beide virtuellen Anschlüsse bekommen eine feste Kennung
  (beim ersten Start gewählt, in den Einstellungen gespeichert), damit Logic sie nach einem
  Neustart von FoF wiedererkennt. **Folge:** In bestehenden Logic-Projekten muss das Clock-Ziel
  bzw. der MIDI-Eingang einmal neu auf „FIRSTofFIFTH“ gesetzt werden. Presetformat unverändert.

## [1.20.3] — 2026-11-17

- **Größeres Fenster beim Start** (Stephan: „bitte die Fenstergröße beim Start deutlich größer
  machen“). Ohne gespeicherte Größe füllt das Hauptfenster jetzt 92 % von Breite und Höhe der
  sichtbaren Bildschirmfläche, mittig, wie DAWs beim ersten Start (bisher 1200 × 700). Danach merkt sich
  FoF die eingestellte Größe und Position (`MainWindowFrame`, Autosave-Name `FoFMainWindow`);
  die bisher gespeicherte kleine Größe wird dabei einmalig abgelöst. Vollbild bleibt unberührt.
  Test `MainWindowFrameTests`.

## [1.20.2] — 2026-11-16

- **Neue Spur während der Wiedergabe läuft synchron mit** (Stephan: „Wenn ich während der
  Wiedergabe eine neue Lane anlege, sollte die synchronisiert mitlaufen“). Bisher begann eine
  neue Spur sofort mit Step 1, egal wo die anderen standen. Jetzt steigt sie an der Stelle ein,
  an der sie stünde, liefe sie seit Beginn des Patterns mit (vorwärts, rückwärts, Ping-Pong,
  Gruppenlängen; Zufall auf dem Raster). Gilt auch für duplizierte und per Undo
  zurückgeholte Spuren. Gerechnet im Tick ohne Allokation, höchstens ein Durchlauf.

## [1.20.1] — 2026-11-16

- Test „Quellenwechsel vor dem ersten INT-0xFA“ deterministisch (Codex R5, Hinweis): die
  ClockSource wird im Test zurückgehalten (`_holdClockSource`, nur DEBUG); geprüft wird, dass ein
  nur vorgemerktes 0xFA keinen Startbeleg erzeugt. Kein geändertes Programmverhalten.

## [1.20.0] — 2026-11-16

- **Start/Stopp neu gebaut: ein Transportbesitzer** (Stephan: „ziel ist eine professionelle
  software“). Bisher entschieden mehrere Schalter (`ExtStart`, `isPlayingRT`, aufgeschobenes
  Aufräumen) gleichzeitig über „läuft / läuft nicht“; daraus kamen die seltenen Fehler beim Start
  über externe Clock. Jetzt gibt es einen gepackten Transportwert (Phase, Quelle, Folgestart mit
  Herkunft, Aktivierung, Sitzung); jeder Befehl — 0xFA/0xFB/0xFC vom Master auf dem MIDI-Thread,
  Play/Stop/Quelle/Songende/Planinstallation auf Main — ist ein CAS darauf. Main bereitet nur nach.
  Entwurf in fünf Codex-Runden, reiner Kern mit Modellprüfung (Breitensuche über erreichbare
  Zustände, Gegenprobe mit eingebauten Fehlern), Integration in vier Codex-Runden.
- **Spürbar:** Start und Stopp vom Master greifen sofort, auch wenn FoF gerade beschäftigt ist.
  Umschalten INT/EXT während der Wiedergabe lässt die Sitzung weiterlaufen. Alte Clock-Pulse aus
  einer früheren Aktivierung (Neustart, Quellenwechsel) werden abgewiesen.
- **Geändertes Verhalten:** 0xFA vom Master während der Wiedergabe beendet die Sitzung geordnet
  (Noten aus) und startet neu ab Anfang (vorläufige Entscheidung A, Bestätigung durch Stephan
  ausstehend). Externer Stopp/Neustart gibt keine eigenen 0xFA/0xFC aus (FoF spiegelt den Master
  nicht); eigenes 0xFC nach lokalem Stopp und für jede Sitzung, deren 0xFA FoF selbst sendete.
  Quellenwechsel während eines Abschlusses verwirft einen gemerkten Start. Stopp kurz nach dem
  geplanten Songende: kein zweites 0xFC. Aufgeschobener Abschluss (Tick hing > 150 ms): Flush und
  Offs erst nach dem Tick.
- Diagnose `transportRetries` (größte Zahl verlorener CAS eines Befehls).
- Tests: zwei transportfremde Flatterer robust gemacht (Speicherzähler, Ladezeit des DLS).
- Offen: CoreMIDI-Eingang seriell (Annahme), Laufzeitmessung unter Konkurrenz, virtuelle Quelle
  beim Flush, Hardwaretest (Logic als Master, SCXT/Multi-Out, iMac).

## [1.19.1] — 2026-11-16

- **Ausgleichsanzeige auch am Instrument-Kanalzug:** steht der Zweigausgleich aus („Ausgleich nach
  Stopp“) oder ist er nicht möglich („nicht ausgeglichen …“), zeigt das jetzt auch der
  Instrument-Platz, nicht nur der Aux. Im Normalfall keine Anzeige.
- Test `loadingDuringPlaybackKeepsAudioRunning` meldet bei einem Fehlschlag Wartezeit und
  Wiederanlauf (einmaliger Flatterer im Volllauf, Ursache offen).

## [1.19.0] — 2026-11-15

- **Multi-Out wie in Logic** (Stephan: „Multi Out wie in logic“). Instrumente mit mehreren
  Ausgängen (z. B. SCXT, Kontakt-artige Sampler) bekommen je Ausgang einen eigenen Aux-Kanalzug.
  „+“ im Kanalzug des Instruments legt den Aux für den nächsten freien Ausgang an, rechts neben dem
  Instrument; Name aus dem Plug-in (sonst „Out 3-4“). Statt des Instrument-Slots zeigt der Aux sein
  Eingangsfeld „SCXT ▸ Out 1“ mit Auswahl der freien Ausgänge aller Instrumente und „Erneut
  verbinden“ nach einem Fehler. Aux haben Fader, Pan, Mute/Solo, EQ und Effekte wie jeder Kanal;
  Spuren spielen nie auf einen Aux. Verwaiste Aux (Instrument entfernt) bleiben mit „kein Eingang“.
- **Latenzausgleich zwischen den Ausgängen** (Entscheidung Stephan: voller Ausgleich je Zweig,
  Knackser beim Wechsel zulässig). Jeder Ausgang eines Instruments mit Aux bekommt eine
  Verzögerungsstufe vor dem Fader; alle Ausgänge kommen gleichzeitig an, auch mit Effekten
  unterschiedlicher Latenz. Ein neuer Ausgleich greift nur bei stehendem Transport; während der
  Wiedergabe zeigt der Aux „Ausgleich nach Stopp“. Unterschied über 250 ms: kein Ausgleich für das
  Instrument, Anzeige „nicht ausgeglichen (+x ms)“ (Entscheidung Stephan); ungültige Latenzangaben
  eines Plug-ins: „nicht ausgeglichen (Latenz ungültig)“.
- **Robuster Aufbau:** busgenaues Verbinden über die Fehlergrenze; ein abgelehntes Format an einem
  Ausgang trennt bei AVAudioEngine auch die anderen Ausgänge — FoF prüft danach alle Abgänge und
  verbindet fehlende neu; gescheiterte Aux werden genau einmal versucht.
- **Externe Clock:** Startschalter als exklusiver Zustand zwischen MIDI-Thread und Main (Start,
  Vorbereitung, Planinstallation schließen sich aus); ein Start, der nach einem Wechsel auf INT
  verwaist, wird über den regulären Stopp beendet (Notenabschluss).
- **Presetformat:** Kanalquelle `{"aux":{"channel":"<uuid>","bus":n}}` (n ≥ 1). Ältere FoF-Versionen
  laden Projekte mit Aux-Kanälen nicht (strikte Kanalquelle). Projekte ohne Aux unverändert. Laden
  lehnt mehr als 64 Kanäle und Spuren mit Ausgang auf einen Aux ab.
- Offen: Anzeige des Ausgleichs am Kanalzug des Instruments selbst; Ausgleichswechsel während der
  Wiedergabe; Neuentwurf des EXT-Startablaufs als Ganzes (nächstes Paket); Hardwaretest mit SCXT.

## [1.18.42] — 2026-11-15

- **Eingangspegel der Loop-Spur senkrecht im Spurkopf** (Stephan: „die Pegelanzeige sollte am
  Header der Spur sein. Am besten senkrecht, dann nimmt sie nicht so viel Platz weg“). Der Balken
  lag waagerecht über der Wellenform und verdeckte sie. Jetzt ein schmaler senkrechter Balken am
  rechten Rand des Spurkopfs, über die volle Kopfhöhe: von unten grün, gelb ab −12 dB, rot ab
  −1 dB, Spitzenhalter als Strich. Die Zahl der gehaltenen Spitze entfällt. Abfrage weiter nur,
  solange der Kanal den Eingang braucht. Presetformat unverändert.

## [1.18.41] — 2026-11-15

- **Rasterlinien folgen langen Steps** (Stephan: „wenn ich 5/4 als Takt wähle, sollten auch 4 5er
  Takte markiert sein und nicht 5 4er Takte“). Lange Steps (länger als eine Achtel, z. B. Viertel)
  stehen im Raster in eigener Breite, die Linien liefen aber im Sechzehntelraster weiter: Bei 5/4 mit
  Viertel-Steps kam der Taktstrich erst nach 20 Steps, dazwischen eine Linie alle 4 Steps — es sah
  aus wie fünf 4er-Takte. Jetzt sitzen die Linien in solchen Spuren an den Stepgrenzen, die auf einen
  Schlag oder eine Gruppengrenze fallen, kräftig am Taktstrich: 5/4 mit Vierteln zeigt vier Takte zu
  je fünf Steps. Zeitgetreue Spuren (Sechzehntel, Achtel, Triolen) und CC-Lanes unverändert.
- Test `BeatLinesTests`. Presetformat unverändert.

## [1.18.40] — 2026-11-15

- **Loop-Spur zeigt das echte Audiogerät statt „CADefau…“.** Sind Ein- und Ausgabe verschiedene
  Geräte, legt macOS für die Audio-Engine ein privates Sammelgerät
  „CADefaultDeviceAggregate-…“ an. Dessen Name stand bisher im Spurkopf, und die Warnung „anderes
  Gerät als Systemstandard“ war dabei immer an. Angezeigt wird jetzt je Richtung das Gerät
  dahinter (`AudioDevices.resolved`: erstes aktives Untergerät mit Kanälen in dieser Richtung).
- Test `plainDevicesResolveToThemselves`; `runningOutputReportsEngineDevice` prüft, dass nie der
  Name des Sammelgeräts erscheint. Das Sammelgerät selbst ist im Test nicht nachstellbar, weil der
  Testprozess keinen Eingang öffnet (1.18.39). Presetformat unverändert.

## [1.18.39] — 2026-11-15

- **Tests öffnen das Mikrofon nicht mehr** (Stephan: „ich bekomme feedbacks vom Mikrofon. Bist du
  das mit FoF?“). Einige Tests schalteten an einer Loop-Spur „Mithören“ ein; dann öffnete FoF das
  Mikrofon und gab es über die Lautsprecher aus. Im Testprozess bleibt der Eingang jetzt zu.
  Die App selbst ist unverändert.
- Test `InputHardwareGateTests`. Die Zählhaken der Wiederanlauf-Tests (1.18.38) zählen nur noch Knoten der eigenen Engine; parallel laufende Tests anderer Racks machten `outOfServiceGraphIsNeverRebuilt` sonst rot. Presetformat unverändert.

## [1.18.38] — 2026-11-15

- **Zweite Sicherung gegen Abstürze durch tote Plug-ins** (Stephan: „ja zu allem“; offener
  Punkt aus dem Codex-Review zu 1.18.37).
  - Stirbt ein Plug-in und FoF verbindet seinen Kanal, bevor macOS den Tod meldet, warf die
    Audio-Engine eine Ausnahme, die FoF beendete. Jetzt fängt FoF sie direkt an der Engine ab:
    der Kanal wird getrennt, seine Plug-ins werden abgebaut und laden nach (wie nach einer
    Meldung). Scheitert es kurz danach erneut, zeigt der Platz „fehlt“ statt in einer Schleife
    zu laden.
  - Scheitert danach sogar das Aufräumen, ist der Zustand der Audio-Engine unbekannt. Dann
    schaltet FoF das Audio ab und zeigt den Fehler im Mixer; FoF bleibt bedienbar, Speichern
    geht. Audio kommt nach einem Neustart von FoF zurück.
  - Ebenso beim Start der Engine: eine Ausnahme dort hält die Engine an und zeigt den Fehler.
  - Viermal von Codex geprüft. Nicht real gemessen: das Verhalten an einem echten toten
    Plug-in; im Test wird die Ausnahme an derselben Stelle eingespeist.
- Tests `PluginRecoveryTests.connectFaultTearsDownTheChannelAndReloads`,
  `repeatedConnectFaultGivesUp`, `failedCleanupTakesTheGraphOutOfService`,
  `outOfServiceGraphIsNeverRebuilt`, `failedCleanupMidChannelStopsRecovery`,
  `failedStopIsReportedNotHidden`, `outOfServiceDuringReloadStopsTheLoop`,
  `removingAChannelWithAnUnremovablePluginStopsAtTheFault`. Presetformat unverändert.

## [1.18.37] — 2026-11-15

- **FoF stürzt nicht mehr ab, wenn ein Plug-in-Prozess abstürzt** (iMac, 17:18, beim Laden und
  Ersetzen eines Kits in Shortcircuit XT).
  - Ablauf: SCXT stürzte ab (Fehler in SCXT, siehe unten). macOS meldet jede Instanz des
    Prozesses einzeln. FoF lud den zuerst gemeldeten Effekt neu und verband ihn dabei mit dem
    Instrument desselben Kanals, das ebenfalls tot war, aber noch nicht gemeldet. Das Verbinden
    einer toten Einheit bricht FoF ab.
  - Jetzt löst jede Meldung ihre Einheit sofort aus der Audio-Engine, ohne etwas zu verbinden;
    der Platz zeigt „lädt“. Bis alle Meldungen da sind (0,3 s Ruhe), startet FoF die Engine
    nicht automatisch neu. Dann verbindet es jeden betroffenen Kanal einmal und lädt die Plätze
    nach. Gesunde Plug-ins bleiben unberührt, auch wenn sie in der Zwischenzeit geladen wurden.
  - Unabhängig geprüft von Codex in zwei Runden. Offen: Trifft eine Bedienung den Kanal einer
    toten Einheit, bevor ihre Meldung da ist, kann das Verbinden weiterhin scheitern.
- **Shortcircuit XT (lokaler Build):** Nach dem Ersetzen eines Kits behielt SCXT beendete
  Stimmen im Pool, ohne Zone, aber als „spielt“ markiert. Das nächste Note-On mit Sperrgruppe
  (Hi-Hat) griff darauf zu und brachte den Plug-in-Prozess zum Absturz. Behoben im lokalen
  SCXT-Build (Prüfung auf zugewiesene Stimmen, beendete Stimmen gelten nicht mehr als
  spielend), mit Tests; Vorschlag für Upstream folgt.
- Tests `PluginRecoveryTests.deadUnitsLeaveTheEngineAtOnceAndAreNeverWired`, Mehrkanaltest
  verschärft. Presetformat unverändert.

## [1.18.36] — 2026-11-15

- **Keine Notenlawine mehr nach Solo, Mute oder dem Laden eines Kits** (Stephan: „solo schalten
  und solo entfernen gibt es massive übersteuerungen, diese +19 db sache vermutlich“, mit dem Jazz
  Brush Kit in Shortcircuit XT).
  - Wurde ein Instrument eine Weile nicht gerendert, sammelten sich die Noten des Sequencers in
    FoFs Warteschlange und kamen im nächsten Block alle gleichzeitig. Das passiert beim Solo eines
    anderen Kanals (stumme Kanäle werden nicht abgefragt) und während SCXT ein Kit lädt (Render
    blockiert mehrere Sekunden). Gemessen im SCXT-Test: +19 dBFS.
  - Jetzt verwirft die Warteschlange Note-Ons, die mehr als 4096 Samples (≈ 85 ms) überfällig
    sind. Note-Offs, CCs und Parameter gehen weiter hinaus, damit nichts hängt und der letzte
    Stand gilt. Pünktliche und knapp verspätete Noten sind unberührt.
  - Damit war ein Teil von #2810 (Shortcircuit XT) ein FoF-Fehler.
  - Diagnose: je Kanal `staleOn` (verworfene Note-Ons).
- Befund Shortcircuit XT: Das Laden per Doppelklick im Browser hängt das Kit an das vorige an.
  Nach mehreren Kits lagen auf dem iMac 3,2 GB und 150–300 % CPU im Plug-in-Prozess, die
  Hi-Hat-Sperre wirkte nicht mehr (Kits ohne Sperrgruppe klangen weiter). Neues leeres Patch: 2 %.
- Tests `StaleNoteOnTests`. Presetformat unverändert.

## [1.18.35] — 2026-11-15

- **Swing wieder als Drehregler, aber zurückhaltend** (Stephan zu 1.18.34: „bitte einen Regler für
  Swing, nur nicht mehr so optisch dominant“). Kleiner Regler (22 statt 36 Punkte) direkt auf der
  dunklen Leiste, ohne Alu-Platte; darunter „SWING“ und der Wert. Doppelklick setzt auf 0 %.
  Das Wertfeld aus 1.18.34 entfällt.
- Presetformat unverändert.

## [1.18.34] — 2026-11-15

- **Swing als kleines Wertfeld** (Stephan: „der swing regler ist übrigens mit seinem
  alu-hintergrund prominenter gefeatured, als seine funktion es wert ist“). Die Alu-Platte mit
  Drehregler entfällt; in der Transportleiste steht wie bei PATTERN und LEARN oben „SWING“, darunter
  der Wert („32 %“, bernsteinfarben, sobald Swing wirkt). Bedienung wie das Tempo: senkrecht ziehen
  (1 % je 2 Punkte, ⇧ fein 0,1 %), Doppelklick zum Eintippen. Wertebereich und Wirkung unverändert.
- Presetformat unverändert.

## [1.18.33] — 2026-11-15

- **Instrumente hören unabhängig vom MIDI-Kanal der Spur** (Stephan: „die Snare höre ich nicht,
  weil da der MIDI Kanal auf 5 stand. Das sollte eigentlich keine Rolle spielen, wenn AU
  ausgewählt ist“).
  - Spuren auf einem Instrumentenkanal spielen jetzt immer auf Kanal 1. Bisher ging der
    Spurkanal an das Instrument: Ein Instrument, das nur auf Kanal 1 hört, blieb für andere
    Kanäle stumm.
  - Behebt auch die Hi-Hat-Sperre (Vintage Kit auf dem iMac, gespielt über Shortcircuit XT):
    Lagen offene und geschlossene Hi-Hat auf Spuren mit verschiedenen Kanälen, landeten sie in
    getrennten Stimmen bzw. Parts, und die geschlossene beendete die offene nicht. Shortcircuit XT
    ordnet MIDI-Kanäle seinen Parts zu — eine Spur auf Kanal 5 traf einen leeren Part (Snare
    stumm). Im Apple Sampler ging das Sperr-Note-Off von FoF auf den Kanal der neuen Note. Auf
    einem Kanal schneidet SCXT die offene Hi-Hat selbst ab (gemessen im SCXT-Test, Punkt 4).
  - Gilt für Steps, CC-Spuren mit MIDI-CC, Vorhören und Stop-Offs. Der gespeicherte MIDI-Kanal
    bleibt erhalten und gilt wieder, sobald die Spur auf externes MIDI geht.
- **Ausgangswahl in einem Menü** (Stephan: „Alles im Drop-Down Menü: External Midi > Channel 01
  etc, Inst 1, Inst 2, + New Inst…“).
  - Ausgangstaste im Spurkopf (auch CC-Spuren) zeigt „MIDI 05“ bzw. den Namen des
    Instrumentenkanals und ist breiter. Menü: „Externes MIDI ▸ Kanal 01 … 16“, Trennlinie,
    Instrumentenkanäle, Trennlinie, „Neuer Instrumentenkanal …“. Ebenso im Spur-Kontextmenü.
  - Die eigene Kanalwahl daneben entfällt.
- Befund Basic Kit (Battery 3): die EXS-Datei hat keine Sperrgruppe, die offene Hi-Hat schneidet
  dort nirgends ab (auch nicht in Logic). Die übrigen 23 Acoustic Kits haben sie.
- Tests `OutputChannelTests`. Presetformat unverändert.

## [1.18.32] — 2026-11-15

- **Wiederanlauf nach Absturz eines Plug-in-Prozesses** (Stephan: „ja mach", nach dem
  Shortcircuit-XT-Test).
  - Alle Plug-ins, die FoF außerhalb des eigenen Prozesses lädt, laufen in einem gemeinsamen
    AU-Host-Prozess. Stürzt einer ab, waren bisher alle übrigen Kanäle dieses Prozesses still
    (Fehler in jedem Block), bis man das Preset neu lud.
  - Gemessen mit Shortcircuit XT 0.9.316: Entfernen des Instruments nach geöffnetem Editor bringt
    den Host-Prozess zum Absturz (Fehler in SCXT/clap-wrapper, ohne FoF reproduziert). Ein
    unbeteiligter DLSMusicDevice-Kanal blieb danach still.
  - Jetzt lädt FoF jeden betroffenen Platz (Instrument oder Effekt) neu, sobald macOS die
    Instanz als beendet meldet. Er bekommt den zuletzt geladenen bzw. gespeicherten Klangzustand.
    Den Zustand der toten Instanz kann niemand mehr lesen; vorher ging er beim Speichern ebenso
    verloren. Gemessen: Absturz 14:07:07,9, Meldung 14:07:10,4, Kanal klingt um 14:07:10,8 wieder.
  - Stürzt derselbe Platz innerhalb von 10 s nach einem Neustart erneut ab, gibt FoF auf (Anzeige
    „Name !"), damit ein Plug-in, das beim Laden abstürzt, keine Schleife erzeugt.
  - Diagnose: `invalidated` nennt den Platz, neues Ereignis `pluginRecovery`.
- Tests `PluginRecoveryTests` (Instrument neu und Aufgeben, Effekt am selben Platz, alle Kanäle
  eines Prozesses).
- Presetformat unverändert.

## [1.18.31] — 2026-11-15

- **Gruppen je Spur** (Stephan: „sollten die Gruppierungen nicht je Track gelten?"; Vorschlag
  mit „ja" angenommen).
  - Längen-Popover, Zeile **Gruppe**: eigene Aufteilung der Spur in Achteln, z. B. 3+4 in 7/8
    oder 3+3+2 (Tresillo) in 4/4. Leer = Gruppierung der Taktart des Patterns (ohne Gruppierung
    ein Takt). Die Summe ist frei; FoF zeigt „passt in einen Takt", „passt in n Takte" oder
    „läuft gegen den Takt". 1–8 Gruppen, je 1–64 Achtel.
  - Die Gruppierung der Taktart (v1.18.30) bleibt Vorgabe und Raster; Spuren mit eigenen
    Gruppen behalten sie beim Taktartwechsel.
- **Steplängen als Notenwerte** (Stephan: „Die Step-Längen in Quick-Select sind für Normalos
  nicht intuitiv, da müssen wir mit brüchen arbeiten").
  - Popover in Zeilen: **gerade** 1/32…1/1, **punktiert** 3/32…3/4, **Triole** 1/24…1/3,
    **Quintole** 1/20…1/5, **Septole** 1/28…1/7, **Takte** 1/2/3/4/8, **Gruppe**, **eigener
    Wert** als Bruch einer ganzen Note (z. B. 5/16, 2/3; mindestens ein Puls, höchstens 8 Takte).
  - Anfasser, Spurangabe und Step-Beschriftung zeigen den Notenwert (1/16, 1/8., 1/12) statt
    des Verhältnisses zur Sechzehntel. Die Infozeile nennt Notenwert und Dauer in ms.
  - Taste „Zurück 1/16". Längenwahl, Gruppe und Gruppen sind ein Undo-Schritt
    (`ModelCommand.setLength`).
- **Presetformat (additiv):** je Spur optional `groups` („3+3+2"). Ungültig → Vorgabe der
  Taktart. Ältere FoF-Versionen spielen eigene Gruppen als gleich lange Steps der ersten Gruppe.
  Die Steplänge bleibt als Zähler/Nenner einer Sechzehntel gespeichert.
- Tests: `GroupingTests.groupsPerTrack`, Taktartwechsel mit eigenen Gruppen, Notenwerte in
  `PadLaneTests`.

## [1.18.30] — 2026-11-15

- **Gruppierung ungerader Takte** (Stephan: „bei 7/8 müsste man das aufteilen können 3+4 oder
  4+3 etc..." und „dann muss man halt noch 5+2 4+3 etc wählen können"; Konzept §10 L5/L6).
  - Taktart-Menü in der Positionsanzeige: unter den Taktarten **Gruppierung** mit „Keine",
    den gängigen Aufteilungen (7/8: 2+5, 3+4, 4+3, 5+2, 2+2+3, 2+3+2, 3+2+2 …) und
    „Eigene …" zum Eintippen (z. B. 5+2; 2–8 Gruppen, Summe = Zähler). Anzeige „7/8 (3+4)".
    Gilt je Pattern wie die Taktart; während der Wiedergabe vorgemerkt (E2).
  - Raster: Linien an den Gruppengrenzen statt je Schlag.
  - Neue Steplänge **Gruppe** (Popover, unter den langen Steps): Step 1 dauert die erste Gruppe,
    Step 2 die zweite … reihum (3+4: 3/8, 4/8, 3/8 …), zwei Steps füllen einen Takt. Jeder Step
    zeigt seine Länge. Ohne Gruppierung dauert ein Step einen Takt.
  - Tick: Länge je Step für Weiterschalten, Überschusskorrektur, Gate, Swing, Ratchets; Halten
    verlängert um die Länge der gehaltenen Steps, Drone um den ganzen Durchlauf. Alle anderen
    Längen unverändert (ein Wert je Spur).
  - **Presetformat (additiv):** je Pattern `grouping` („3+4"), je Spur `stepGroup`.
    `timeSignature` bleibt „7/8". Ältere FoF-Versionen spielen „Gruppe" als gleich lange Steps
    der ersten Gruppe.
- Tests `GroupingTests` (Modell, Format, Undo, Anschläge 0/36/84/120 bei 3+4, Halten).

## [1.18.29] — 2026-11-15

- **Lange Steps für jede Spur, keine eigenen Pad-Spuren mehr** (Stephan: „die steps einer
  normalen spur müssen länger eingestellt werden können, dann brauchts auch keine pad-spuren";
  Konzept §10 L1–L4, „ja, umsetzen").
  - Längen-Popover jeder Spur: die Verhältnisse wie bisher und darunter **Lange Steps** in der
    Taktart des Patterns (1–3 Schläge, 1/2/3/4/8 Takte). Der untere Anfasser zieht kurze Längen
    zeitgetreu wie bisher und geht danach in Stufen (eine Stepbreite je Stufe) bis 8 Takte.
  - Lange Steps stehen in eigener Breite: automatisch nach Länge (bis zwei Schläge 1, ein Takt 2,
    länger 3) oder fest 1–8 über die Taste ↔ im Spurkopf.
  - RND auf langen Steps würfelt wie früher die Pads (jeder Step klingt, legato, Akkordfolge);
    Einzeltöne/Akkorde/gemischt jetzt je Spur (▾ neben RND, mit Undo) statt je Spurart.
  - Taktartwechsel rechnet die langen Steps jeder Spur um (bisher nur Pads).
  - „Pad-Spur hinzufügen" entfällt in beiden Menüs. Vorhandene Pad-Spuren laden als normale
    Spuren mit ihrer Länge, Breite und Akkord-RND und klingen gleich.
  - **Presetformat (additiv):** optionale Spurschlüssel `width` (Breite, fehlt = automatisch) und
    `rnd` (`chords`/`mixed`, fehlt = Einzeltöne). `pad`/`padWidth` werden gelesen, nicht mehr
    geschrieben — ältere FoF-Versionen zeigen frühere Pads dann als normale Spuren mit langen,
    zeitgetreu breiten Steps (Klang gleich).
- Tests `PadLaneTests` neu gefasst (Lesen alter Pads, Längen, Breite, Ziehen, RND).

## [1.18.28] — 2026-11-15

- **Drum-Gruppen für EXS-Kits im Apple Sampler** (Stephan: „bei den exs- Dateien fehlt die
  "Interaktion" zwischen HH closed/ped und open"). Ursache: der Import des AUSampler verwirft
  die Exclusive-Gruppe der EXS-Gruppen und One-Shot der Zonen; das offene Becken klang mit dem
  Ausklang seiner Hüllkurve weiter (Jazz Brush Kit: 0,89 s), auch nach Closed/Pedal.
  - FoF liest beides beim Laden selbst aus der EXS-Datei. Eine Note in einer Sperrgruppe beendet
    alle klingenden Noten der Gruppe (Closed/Pedal schneiden Open ab, wiederholtes Open
    schneidet sich selbst), samplegenau im selben Renderblock.
  - One-Shot-Tasten spielen ihr Sample aus; Note-Offs vom Gate erreichen sie nicht mehr (wie im
    EXS). „Alle Noten aus" wirkt weiter.
  - Layer in Sperrgruppen bekommen 10 ms Ausklang, damit das Abschneiden hörbar ist.
  - Wirkt für neu geladene EXS-Kits. Bereits geladene Kits einmal neu laden.
  - Mehrere EXS-Kits kurz nacheinander laden stürzt nicht mehr ab: die Umwandlungen laufen
    nacheinander (zwei gleichzeitige brachen in CoreAudio ab).
  - **Presetformat (additiv):** optionaler Instrumentschlüssel `drumMap` (128 Werte). Ältere
    FoF-Versionen ignorieren ihn.
- Tests `DrumMapTests` (EXS lesen, Hüllkurve, Warteschlange, Format, echtes Kit, Hörtest im Rack).

## [1.18.27] — 2026-11-15

- **Audio-Loop-Spur: Wellenform überhöht, Eingangspegel sichtbar** (Stephan: „die
  Wellenform-Anzeige der Audiospur sollte überhöht dargestellt werden und der eingangspegel
  sollte angezeigt werden").
  - Wellenform auf die lauteste Stelle normiert (höchstens +36 dB) und mit Quadratwurzel
    gezeichnet: leise Aufnahmen füllen die Höhe, leise Anteile werden sichtbar. Nur Anzeige,
    das Material bleibt unverändert.
  - Eingangspegel als Balken oben rechts in der Loop-Fläche: −60…0 dBFS, grün/gelb ab −12/rot ab
    −1 dB, Abfall 24 dB/s, Spitzenhalter 1,5 s mit Zahlenwert. Ersetzt die kleine LED im Kopf
    (dort ist jetzt wieder Platz für Eingang/MON/GATE). Aktiv, solange der Kanal den Eingang
    braucht (Mithören, scharf, Aufnahme), sonst gedimmt.
- Tests `AudioLoopDisplayScaleTests`.

## [1.18.26] — 2026-11-15

- **Pad-Spur in ungeraden Taktarten** (Stephan: „Die Pad Spur zählt hier immer 8/8, beim ersten
  Durchgang hatte ich allerdings den Eindruck, dass es passt"). Ursache: eine neu angelegte
  Pad-Spur bekam fest 16 Sechzehntel (einen 4/4-Takt), ebenso „Zurücksetzen" im
  Längen-Popover. Bestehende Pads wurden beim Taktartwechsel richtig umgerechnet — daher passte
  es beim ersten Durchgang. Jetzt ist ein neuer Pad (und das Zurücksetzen) einen Takt in der
  Taktart seines Patterns lang (7/8 → 7 Achtel).
- Test `TimeSignatureTests.newPadTrackIsOneBarOfItsPattern`.

## [1.18.25] — 2026-11-15

- **Spurfarbe repariert, 16 Farben und Farbrad** (Stephan: „Track: Farbe auswählen geht nicht. da
  wollte ich auch mehr farben + Farbrad haben.").
  - Ursache 1: die Farbe wurde gesetzt, aber `MainView` löste sie auf und reichte sie als festen
    Parameter weiter — bei einer reinen Spuränderung zeichnet `MainView` nicht neu. Jetzt löst
    `TrackRowView` (beobachtet das TrackViewModel) sie selbst auf; ebenso der Mixer.
  - Ursache 2: macOS färbt Menüsymbole als Vorlage ein — alle Farbkreise sahen gleich aus.
    Jetzt farbige Nicht-Vorlagen-Bilder mit Markierung der gewählten Farbe.
  - Palette von 8 auf 16 Farben (die ersten acht unverändert, alte Presets behalten ihre Farbe).
  - „Farbrad …" öffnet das System-Farbfenster (Rad); jede abgeschlossene Wahl ein Undo-Schritt.
  - Befehl `ModelCommand.setTrackColor` (Palette/eigene Farbe als Paar, ein Undo-Schritt).
  - **Presetformat (additiv):** optionaler Spurschlüssel `color` ("#RRGGBB"); fehlt oder
    unlesbar → Palette. Ältere FoF-Versionen ignorieren ihn (zeigen die Palettenfarbe).
- **Anfasser an der Lane getauscht** (Stephan: „Die anfasser sind falsch rum: der obere muss die
  Step-Anzahl, der untere die Step-Length beeinflussen, das entspricht dann auch der angabe am
  rechten rand der lane"). Oben weißer Punkt = Step-Anzahl (neben „16"), unten Spurfarbe =
  Step-Länge (neben „1/1").
- **Farbwechsel sofort an aktiven Steps und am Anfasser:** `StepButtonView` vergleicht im
  `Equatable` jetzt auch die Spurfarbe (vorher wurde ein aktiver Step erst beim nächsten Aufleuchten
  neu gezeichnet); `CornerDotHandle` setzt bei Farb-/Lagewechsel `needsDisplay`.
- Tests `TrackColorTests`.

## [1.18.24] — 2026-11-15

- **Taktart je Pattern** (Stephan: „Ich möchte die Taktart pro Pattern auswählen können."; Konzept
  Taktart und Zeit, Paket 3, Entscheidungen E1–E3 „wie empfohlen").
  - Jedes Pattern hat seine Taktart (`Pattern.timeSignature`). Die Taste in der Positionsanzeige
    stellt die des aktuellen Patterns; Raster, Pad-Längen und Anzeige folgen dem aktuellen
    Pattern. Pad-Längen werden nur im betroffenen Pattern umgerechnet (mit Undo).
  - **Während der Wiedergabe** wird eine Änderung am laufenden Pattern vorgemerkt („4/4 ▸ 7/8")
    und gilt, sobald dieses Pattern nicht mehr läuft — beim Wechsel oder beim Stop (E2). So
    passen Taktraster und Pad-Längen eines laufenden Abschnitts immer zusammen (Codex KT-02).
  - **Song:** eine Szene zählt ihre Takte in der Taktart ihres Patterns (`SongPlanner` je Pattern).
  - **Tick:** jeder Patternwechsel öffnet einen Abschnitt in der Taktart des neuen Patterns; ein
    Wechsel mitten im Takt (Ende Spur 1) beginnt einen neuen Takt, der alte ist verkürzt.
    Plug-ins, Taktanker und Loops folgen ab dort (Grundlage v1.18.23).
  - **Patternwechsel ohne Song** (E3): Menü an „PATTERN" — am nächsten Taktstrich (▸|, Vorgabe
    neuer Projekte) oder am Ende von Spur 1 (▸1, bisheriges Verhalten; Dateien ohne Schlüssel).
  - **Presetformat (additiv):** je Pattern `timeSignature` (immer geschrieben), oben
    `patternSwitch` ("bar"/"track1"). Ältere Dateien: Patterns ohne Schlüssel übernehmen einmalig
    die Projekttaktart der Datei (E1), ohne `patternSwitch` gilt „Ende Spur 1" — sie spielen wie
    bisher. Der Projektschlüssel `timeSignature` trägt die Taktart des aktuellen Patterns (für
    ältere FoF-Versionen). Ältere FoF-Versionen ignorieren die neuen Schlüssel.
  - Noch offen (Paket 4): Vorberechnung der Loop-Dehnung je Taktart (bis dahin dehnt der
    Echtzeitweg in Patterns anderer Taktart), Abschnittsgrenze innerhalb eines Audio-Blocks
    samplegenau, laufende Aufnahme über einen Taktartwechsel.
- Tests: Wechsel auf Puls 30 nach 7/8 → nächster Takt auf Puls 114 (Codex-Prüffall), Wechsel am
  nächsten Taktstrich, Song 4/4 → 7/8 (2 Takte) mit Szenenlängen je Taktart, Vormerkung während
  der Wiedergabe mit Übernahme beim Stop und Undo, Preset neu/alt.

## [1.18.23] — 2026-11-15

- **Abschnittsschema für Taktart je Pattern** (Konzept Taktart und Zeit, Paket 2; Codex KT-01,
  KT-03, KT-04). Ohne Verhaltensänderung, alle Timing-Tests unverändert grün.
  - **Tick:** führt einen musikalischen Abschnitt (Taktart, Ursprungspuls, absoluter Takt am
    Ursprung, Aktivierung, Pattern). Taktgrenzen liegen bei Ursprung + k · Taktlänge, nicht mehr
    `pulse % ppb` ab Sitzungsbeginn. Ein Patternwechsel auf einer Taktgrenze öffnet einen neuen
    Abschnitt (Takt zählt einmal weiter); ein Wechsel mitten im Takt (Ende Spur 1) behält bis
    Paket 3 das Raster.
  - **Reihenfolge des Grenzticks umgekehrt:** erst Songende bzw. Wechsel entscheiden, dann
    Taktanker, Host-Takt, Loop-Fenster und Noten mit demselben `outTime` veröffentlichen.
  - **HostSync:** jeder Anker trägt den Abschnitt; `state(at:)` liefert Taktart, Takt, Taktbeginn,
    Aktivierung, laufendes/nächstes Pattern und Wechselpuls aus demselben Anker wie Position und
    Tempo. Die Host-Blöcke lesen Taktart und Downbeat daraus, nicht mehr aus einer globalen
    Taktart. Im Stillstand gilt die Projekttaktart.
  - **Loops:** Taktlänge der Dehnung aus dem Abschnitt; Materialposition = absoluter Takt plus
    Phase im Takt (statt globale Viertel / jetzige Taktlänge).
  - `PatternSnapshot` trägt Taktart (bis Paket 3 = Projekttaktart) und Pattern-Platz.
- **Anzeige:** laufendes Pattern neben der Position, bei geplantem Wechsel „▸ B · 2" (nächstes
  Pattern, Takte bis zum Wechsel; ohne Zahl am Ende von Spur 1) — aus demselben Anker.
- Tests `SectionTests`: 4/4 → 7/8 → 5/4 aus Ankern (Startpulse 0, 96, 180; Downbeats 0, 4,
  7,5), Host-Blöcke im 7/8-Abschnitt, Song A→B→C in 3/4 im echten Tick (Takte, Aktivierungen,
  nächster Wechsel, Taktanker), Wechsel mitten im Takt, Countdown.

## [1.18.22] — 2026-11-15

- **Tempo und Taktart in der Positionsanzeige** (Stephan: „der analoge drehregler für bpm wirkt
  jetzt ästhetisch deplatziert"). Die BPM-Platte mit Drehregler entfällt. Tempo wie in Logic:
  senkrecht ziehen (1 BPM je 4 Punkte, ⇧ fein 0,1), Doppelklick zum Eintippen, ▲▼ um ganze BPM,
  TAP daneben. Taktart als Taste in der Anzeige (Auswahl im Stillstand, Tooltip nennt die
  Zähleinheit). Bedienweg unverändert `engine.setBPM` bzw. `setTimeSignatureUndoable`.

## [1.18.21] — 2026-11-15

- **Positionsanzeige wie in Logic** (Stephan: „Eine Anzeige wie bei Logic bezüglich Taktart und
  Position (in Sekunden oder in Beats) brauchen wir noch."): neben Play/Stop. Takt . Schlag .
  Teil . Tick (240 Ticks je Sechzehntel), Klick schaltet auf Laufzeit h:mm:ss.mmm (gemerkt).
  Darunter Taktart und Tempo der klingenden Stelle. Quelle ist `HostSync.state(at: jetzt)`,
  dieselbe Position, die Plug-ins bekommen; die Anker liegen schon auf den Ausgabezeiten, kein
  zweiter Vorlaufabzug (Codex KT-04). Schlag in Nennereinheiten (6/8 = sechs Achtel, E5). Nach
  Stop bleibt die Endposition stehen. Blatt-View `PositionDisplayView`, 30 Hz nur bei laufendem
  Transport, liest nur Atomics.
- **Spurangaben im Step-Längen-Popover:** Notenwert mit Namen, Bruch und Dauer
  („16t·Triole · 1/24 · 83,3 ms"), Spurlänge in Steps, Takten/Schlägen und Sekunden — beim
  aktuellen Tempo, ohne Swing und Versatz. Keine Wiederkehranzeige (E6).
- **Konzept:** Entscheidungen E1–E6 wie empfohlen festgehalten.
- Rechnung in `Models/TimingInfo.swift`, Tests `TimingInfoTests` (4/4, 7/8, 6/8, 15/16,
  Notenwerte, Spurlängen, Position gegen HostSync-Anker samt Stop).

## [1.18.20] — 2026-11-15

- **Hänger beim Instrumentwechsel behoben** (Stephan: „wieder ein sat1 rad hänger beim imac unter
  1.18.17"). Stichprobe auf dem iMac: Main stand in `detach` beim Ersetzen eines Instruments, in
  einem synchronen XPC-Aufruf an den Plug-in-Prozess. Das Plug-in (FSVR, CLAP als AUv2) stürzte
  dabei im Abbau seines Editors ab (SIGILL im `AUHostingServiceXPC`). Die XPC-Warteschlange meldete
  die Invalidierung und wartete auf Main, weil FoF den Beobachter mit `queue: .main` angemeldet
  hatte — Main wartete auf dieselbe Warteschlange. Jetzt kehrt der Beobachter sofort zurück und
  reicht die Meldung asynchron an Main. Ebenso die beiden Beobachter für Konfigurationswechsel der
  Audio-Engines. Test `PluginInvalidationTests` (scheitert mit dem alten Beobachter nach 2 s).
- **Konzept Taktart je Pattern, Fassung 2** nach Codex-Review (KT-01…08):
  `Docs/KONZEPT_TAKT_UND_ZEIT.md` — Abschnitt mit Ursprung und Aktivierung, Revisionen,
  Loop-Phase, Anzeigezeit, sechs offene Entscheidungen. Noch kein Code.

## [1.18.19] — 2026-11-15

- **Restpunkte aus Codex' Bericht** (`latest_codex_review_v1.18.15.md`): Spitzenbedarf der
  Vorberechnung gemessen (120-s-Loop: 432 MiB; Reserve der Bibliothek von 8 auf 16 MB, weil die
  Messung genau am alten Wert lag); Fensterschluss (Stumm/Songende) mitten in der Überblendung
  geprüft — danach still; Test, dass jede Skala einen eigenen Dreiklang hat (sonst bräche der
  Akkord-Rückfall die Skala).
- **Steplängen gemessen** (Stephan: „Wenn ich 16el Noten wähle, bekomme ich tatsächlich was?“):
  echte INT-Clock bei 120 BPM — 16tel 125,0 ms, 32tel 62,5 ms, Achtel 250,0 ms, 16tel-Triole
  83,3 ms, ohne Streuung. Dauerhafter Test `StepTimingTests`.

## [1.18.18] — 2026-11-15

- **SoundFont und DLS im Apple Sampler laden:** der Sampler nennt deren Bänke als `file://`-URL
  (EXS-Samples als Pfad); FoF prüfte sie als Pfad und lehnte sie als „Samples fehlen“ ab. Jetzt
  werden beide Schreibweisen gelesen und beim Umbiegen erhalten. Für SoundFont/DLS fragt FoF keinen
  Sample-Ordner mehr ab (die Samples stecken in der Datei). Nachweis: Apples `gs_instruments.dls`
  über das Rack geladen und hörbar (auf jedem Mac vorhanden).

## [1.18.17] — 2026-11-15

- **Codex-Nachprüfung eingearbeitet** (Nachtrag in `.agent_handoff/latest_codex_review_v1.18.15.md`):
  - R15-02 (Rest): Jeder Loop-Speicher wird im Initialisierer atomar gegen das Projektbudget
    zugelassen, bevor er allokiert (vorher Prüfung und Zählung getrennt: Main und Vorberechnung
    konnten gemeinsam überziehen). Die C++-Puffer der Vorberechnung entstehen ohne temporäre
    Kopiervorlage; der Spitzenbedarf ist damit vollständig im reservierten Arbeitsspeicher.
    Nachweis: acht parallele Anleger knapp am Budget, genau einer zugelassen.
  - R15-05 (Rest): jeder Samplepfad durchläuft die Eindeutigkeitsregel einzeln; die Abkürzung
    über ein schon gefundenes Präfix entfällt (konnte einen Gleichstand übergehen).
  - R15-04 (EXT): die Aufnahme meldet atomar, bevor sie schreibt (`writeGeneration`); eine
    Vorberechnung gilt nur, wenn seit ihrem Beginn keine Aufnahme schreiben durfte — auch wenn der
    Transport auf dem MIDI-Thread startete und Main davon noch nichts weiß.

## [1.18.16] — 2026-11-15

- **Apple Sampler als Instrument** (Stephan: „Battery ist gestorben, das muss mit anderen
  samplern gehen. also wird zukünftig apple sampler genommen."): Im Instrumentmenü des
  Kanalzugs „Apple Sampler: Instrument laden …" wählt eine EXS-, SoundFont-, DLS- oder
  aupreset-Datei; Rechtsklick auf einen Kanalzug mit Apple Sampler lädt ein anderes. FoF wandelt
  das Instrument im App-Prozess mit einer kurzlebigen Sampler-Instanz um (Systembestandteil) und
  übergibt den Zustand an den Sampler außerhalb des Prozesses — dort lädt er Instrumente nicht
  selbst (gemessen: −10879). Der Zustand reist mit dem Projekt (`PluginRef.state`, kein neuer
  Presetschlüssel).
- **Sample-Ordner freigeben** (Kanalzug-Rechtsklick bzw. automatisch beim ersten Laden): die
  Sandbox lässt FoF nur in freigegebene Ordner sehen; die Freigabe bleibt als Lesezeichen je
  Rechner. Beim Laden eines Projekts biegt FoF Samplepfade eines anderen Rechners auf die
  freigegebenen Ordner um (gemeinsames Pfadende, z. B. iMac `/Volumes/DATEN/Music/…` ↔
  `~/Music/…`).
- Der Apple Sampler hat einen Stereo-Ausgang (kein Multi-Out); getrennte Kanäle für Kick/Snare
  … entstehen über mehrere Kanäle mit demselben Kit.
- **Korrekturen nach Codex-Zweitmeinung** (`.agent_handoff/latest_codex_review_v1.18.15.md`):
  - R15-01: Überblendung Echtzeit → Vorberechnung läuft über Blockgrenzen bis zum Ende beider
    128-Frame-Rampen (vorher brach der ausblendende Teil am Blockende ab: Pegelloch bei kleinen
    Blöcken). Nachweis mit Blockgrößen 32–1000 und Gegenprobe.
  - R15-03: Taktgrenze auf Frame 0 eines Blocks wird übernommen (vorher nie bei blockbündigen
    Takten). Nachweis mit Gegenprobe.
  - R15-02: Vorberechnung reserviert ihren Arbeitsspeicher (≈ 32 B je Quell- und Zielframe +
    8 MB) atomar im Projektbudget; Speichermangel in der Bibliothek ergibt sauber „keine
    Vorberechnung".
  - R15-04: ein Ergebnis gilt nur, wenn der Transport während der Berechnung nie lief (nur dann
    kann keine Aufnahme Material geschrieben haben).
  - R15-05: Samplepfade werden nur eindeutig zugeordnet (längstes Pfadende über alle Ordner,
    Gleichstand = keine Zuordnung, Präfixe an Pfadkomponenten, nur lesbare Dateien); beim Import
    werden gelistete, nicht lesbare Verweise ebenfalls umgebogen.
  - R15-06: Freigaben zählen nur, wenn der Ordner danach lesbar ist; übergeordnete ersetzen
    innere, Zugriffe werden ausgeglichen geschlossen.

## [1.18.15] — 2026-11-14

- **Vorberechnete Zeitdehnung der Audio-Loops:** Im Stillstand wird jeder Loop, dessen Taktlänge
  nicht zu Tempo und Taktart des Projekts passt, im Hintergrund hochwertig gedehnt (feineres
  Analyseraster als in Echtzeit, drei Umläufe, mittlerer mit Überblendung an der Naht) und neben
  dem Material gebunden. Passt die Taktlänge beim Abspielen, spielt er samplegenau aus dieser
  Vorberechnung — ohne Stretcher im Audio-Thread. Ändert sich das Tempo im Lauf, übernimmt die
  Echtzeitdehnung; zurück im passenden Tempo wird auf der nächsten Taktgrenze getauscht (128 Frames
  Überblendung). Neue Aufnahme, Undo, Laden oder Umrechnung lösen die Vorberechnung; sie gilt nur
  für dasselbe Material im selben Stand (`prerenderSource`/`prerenderVersion`).
  Nachweise: Tonhöhe, Loop-Naht, Taktlage ohne Drift, Echtzeit gegen Offline (Hüllkurven-
  Korrelation > 0,95, Pegel ±1 dB bei 90 und 150 BPM), Tausch auf einem Taktanker, Steuerung
  (nur im Stillstand, folgt Tempo/Taktart, löst sich im Aufnahmetempo).
- **Clock-Vorlauf vom tatsächlichen Gerät:** Der Puffer für den Vorlauf kommt bei laufender
  Engine vom Gerät, an dem ihre Ausgabe hängt (`InstrumentRack.outputBufferSeconds`), nicht mehr
  vom Systemstandard; neu gesetzt bei jedem Start und Stopp der Engine.
- **Erste Note nach dem Laden (Decent Sampler) geklärt:** dieselbe Verspätung von 4,48 ms tritt
  an einer nackten AVAudioEngine ohne FoF auf (`DecentSamplerProbeTests.bareFirstNote`); sie
  liegt im Plug-in, FoF plant richtig.
- **Lizenz:** GPL-3.0-or-later (Hinweise, Copyright-Zeile); keine Kopfzeilen je Datei.

## [1.18.14] — 2026-11-14

- **Gewürfelte Akkorde bleiben in der Skala**, wenn eine eingestellt ist (Stephan: „gewürfelte
  akkorde auch auf Skala begrenzen wenn ausgewählt"). Quelle „Bücher": nur Folgen, deren Akkorde
  vollständig in der Skala liegen — die fest gewählte Familie, wenn sie passt, sonst eine
  passende; passt keine (Terzkette, Pentatonik, Blues, Ganzton), leitereigen. Quelle „frei":
  Septakkord-/add9-Farben nur, wenn ihre Töne in der Skala liegen; Skalen ohne sieben Stufen
  bekommen Akkorde aus ihren eigenen Tönen (`PadChords.scaleChordWalk`) statt aus Dur/Moll.
  Chromatisch bleibt alles wie bisher. Kern testbar als `SequencerEngine.rolledChords(scaleIndex:…)`.
- **Lizenzangaben vervollständigt:** `LICENSE` (GPLv3, identisch mit dem öffentlichen Stand) jetzt
  auch im Entwicklungsrepo. Neuer Ordner `Licenses/` im App-Bundle: GPL-Text,
  `LICENSE-swift-atomics.txt` (Apache 2.0 mit Runtime Library Exception, unverändert aus 1.3.0)
  und `THIRD_PARTY_NOTICES.md` (FoF, swift-atomics 1.3.0, Signalsmith Stretch/Linear MIT,
  Abgrenzung: Plug-ins und Sample-Inhalte sind nicht Teil von FoF). Copyright-Zeile im
  Info.plist (`NSHumanReadableCopyright`). Keine Rechtsberatung, keine pauschale Freigabe.

## [1.18.13] — 2026-11-14

- **Audio-Loops folgen dem Tempo ohne Tonhöhenänderung** (Time-Stretching): spielt der
  Sequencer schneller oder langsamer als bei der Aufnahme — oder in einer anderen Taktart —,
  wird der Loop gedehnt bzw. gestaucht, die Tonhöhe bleibt. Bisher blieb bei langsamerem Tempo
  der Rest des Takts still, bei schnellerem fehlte das Taktende.
- **Timing:** Die Leseposition wird in jedem Audioblock aus der Musikposition (pulsgenau)
  berechnet, nie aufsummiert — keine Drift, auch nicht über Tempo-Rampen. Gemessen: Taktbeginn
  im Loop höchstens 0,9 ms neben dem Taktanker über 12 Takte, auch bei 100 → 150 BPM während der
  Wiedergabe. Tonhöhe gemessen gleich (480 Hz bleibt 480 Hz bei 100 und 140 statt 120 BPM).
- Im Aufnahmetempo bleibt die Wiedergabe samplegenau wie bisher (ohne Stretcher); der
  Übergang zwischen beiden Wegen blendet über 128 Samples.
- Verhältnis 1:4 bis 4:1. Stretcher: Signalsmith Stretch 1.4.0 (MIT), mitgeliefert unter
  `ThirdParty/`; Speicher wird beim Anlegen des Loop-Kanals belegt, im Audio-Thread nichts
  (gemessen: keine Allokation in Verarbeitung und Neuaufsetzen).
- **Overdub nur im Tempo und in der Taktart des Loops:** während er gedehnt wird, weist die
  Aufnahmetaste mit Hinweis ab (das Eingespielte würde sonst zeitversetzt landen).
- Noch nicht enthalten: hochwertige Vorberechnung im Stillstand mit Tausch auf der Taktgrenze.

---

## [1.18.12] — 2026-11-14

- **Taktart des Projekts** (Transportleiste, Taste unter TAP): 2/4 bis 7/4, 3/8 bis 13/8, 15/16.
  Änderbar im Stillstand, mit Undo.
- Was ihr folgt:
  - **Song:** Szenenlängen in Takten der Taktart; Wechsel genau auf dem Taktstrich (7/8: alle
    84 Pulse statt 96).
  - **Audio-Loops:** Taktanker und Loop-Länge (ein Takt 7/8 bei 120 BPM = 1,75 s). Schon
    aufgenommenes Material behält seine Länge.
  - **Plug-ins:** bekommen Zähler, Nenner und den Taktbeginn (Arpeggiatoren, Sync-Delays,
    taktbezogene LFOs).
  - **Pad-Spuren:** Längen in Schlägen und Takten der Taktart; beim Wechsel bleiben ganze Takte
    ganze Takte (2 Takte 4/4 → 2 Takte 3/4), ganze Schläge bleiben Schläge.
  - **Raster:** Linie je Schlag, kräftiger auf dem Taktstrich.
- **Pad-Längen beschriftet in Schlägen und Takten** („1 Sl.", „2 T", „1 T 1 Sl.") statt
  Notenwerten — „3/4" stand bisher für eine punktierte Halbe und las sich wie eine Taktart.
- **Presetformat (additiv):** optionaler Schlüssel `timeSignature` (z. B. "7/8"), nur bei ≠ 4/4
  geschrieben; ungültige Angabe → 4/4. Ältere Projekte laden in 4/4; ältere FoF-Versionen
  ignorieren den Schlüssel (und spielen in 4/4). Pad-Längen, die keine 4/4-Auswahl sind
  (z. B. 14 Sechzehntel aus 7/8), lädt FoF jetzt unverändert statt auf 1 Takt zu setzen.
- Unverändert: MIDI-Clock und Song Position Pointer (in Sechzehnteln, ohne Takt), Steplängen
  der normalen Spuren.

---

## [1.18.11] — 2026-11-14

- **Kanal-EQ in jedem Kanalzug** (nach Logic Channel EQ): acht Bänder — Low Cut, Low Shelf,
  vier Glocken, High Shelf, High Cut. Im Kanalzug zeigt ein kleines Kurvenbild über dem
  Panorama den EQ; ein Klick öffnet den Editor mit großer Kurve.
- Bedienung im Editor: Punkt ziehen = Frequenz (waagerecht) und Pegel (senkrecht), ⌘-Ziehen =
  Güte, ⌥ = fein, Doppelklick = Band ein/aus, ⌥-Klick = Band zurücksetzen; Ziehen an einem
  ausgeschalteten Band schaltet es ein. Unter der Kurve je Band: Ein/Aus, Frequenz, Pegel bzw.
  Flanke (12/24/36/48 dB/Okt.), Güte — ziehen, Scrollrad, Doppelklick = Grundwert. Ein/Aus des
  ganzen EQ und Zurücksetzen oben.
- Bereiche: 20 Hz – 20 kHz, ±24 dB, Güte 0,1 – 12. Die angezeigte Kurve ist gemessen gleich dem,
  was der Kanal hört (Abweichung unter 0,5 dB). Low/High Cut liegen bei jeder Flanke genau mit
  −3 dB auf der eingestellten Frequenz.
- Kein zusätzlicher Audioknoten: der EQ sitzt in der Pegelstufe des Kanals, die schon den
  Fader trägt. Ausgeschaltete Bänder kosten nichts.
- Der Mixer ist 34 Punkte höher, damit der Fader seine Länge behält.
- **Presetformat (additiv):** optionaler Schlüssel `eq` je Kanal, nur geschrieben, wenn er von
  der Grundeinstellung abweicht. Ältere Projekte laden mit neutralem EQ; ältere FoF-Versionen
  ignorieren ihn.
- Nicht enthalten: Analyzer, MIDI-Learn/CC-Ziel auf EQ-Parameter, Undo (Mixer hat keins).

---

## [1.18.10] — 2026-11-14

- **Kein Stocken mehr beim Laden während der Wiedergabe:** Instrument laden, Effekt einfügen oder
  tauschen, neuen Kanal oder Audio-Loop-Spur anlegen startete bisher die Audio-Engine kurz neu —
  alle Kanäle setzten hörbar aus. Jetzt wird nur der betroffene Kanal umgebaut; alle übrigen
  laufen lückenlos weiter (gemessen: kein Neustart, kein fehlender Block im Strom eines
  unbeteiligten Kanals).
- Technisch: AVAudioEngine nimmt einen Kanal bei laufender Engine nur auf, wenn er beim
  Anhängen an die Summe schon eine Quelle hat. Ein leerer Kanal hängt deshalb erst an der
  Summe, sobald Instrument oder Loop-Quelle da sind (`InstrumentRack.hook`); der Neustart
  (`AudioGraph.adopt`) bleibt nur Rückfall. Unverändert mit kurzem Neustart: Abtastrate eines
  Plug-ins umstellen.

---

## [1.18.9] — 2026-11-14

- **Absturz beim Wechseln von Effekten während der Wiedergabe behoben** (iMac, macOS 12; drehendes
  Rad): FoF setzte die Takt-/Transport-Anbindung eines Instruments neu, während es im
  Plug-in-Prozess renderte; Plug-ins wie Odin2 brachten den Prozess dabei zum Absturz. Die
  Anbindung wird jetzt nur noch gesetzt, wenn niemand sie gleichzeitig benutzt.
- **Abtastrate des Plug-ins je Kanal** (Rechtsklick auf den Kanalzug): ein Instrument kann mit
  44,1, 48, 88,2 oder 96 kHz rendern, FoF rechnet sauber auf das Ausgabegerät um. Für Decent
  Sampler mit 44,1-kHz-Samples an einem 48-kHz-Gerät: auf 44,1 kHz stellen — DS rechnet selbst nur
  grob um (gemessen), das waren die Artefakte. Das Timing bleibt samplegenau (gemessen).
- **Presetformat (additiv):** optionaler Schlüssel `renderRate` je Kanal; ältere Projekte laden
  unverändert, ältere FoF-Versionen ignorieren ihn.

## [1.18.8] — 2026-11-14

- **RND mit Skala:** Würfeln auf einer Einzelton-Spur nimmt bei eingestellter Skala nur
  leitereigene Töne (Grundton der Spur), gleich verteilt über alle Stufen. Vorher kam der Ton
  chromatisch aus C2–C6 — die Skala wirkt nur beim Eingeben, nicht beim Abspielen, deshalb
  blieben falsche Töne stehen. Akkorde folgen weiter der im RND-Menü gewählten Quelle.

## [1.18.7] — 2026-11-14

### Audio-Loop-Spur: Ein- und Ausgabegerät sichtbar

- **Spurkopf:** neben dem Eingangspegel steht das Gerät, von dem gerade aufgenommen wird —
  oder „Eingang aus", solange der Eingang nicht läuft. Orange, wenn der Systemstandard
  inzwischen ein anderes Gerät ist. Die Hilfe nennt Eingang und Ausgang.
- **Eingangs-Popover:** getrennte Blöcke „Aufnahme von (Eingang)" und „Wiedergabe über
  (Ausgang)" mit Gerätename, Zustand, Kanalzahl und Abtastrate sowie der gewählten Spur
  („Kanal 1 · Mono", „Kanäle 1–2 · Stereo"). Ist der Eingang aus, steht dort, wann er startet
  und welchen Systemstandard er dann nimmt. Fehler (kein Zugriff, kein Eingang) mit Text.
  Warnung, wenn der gewählte Kanal am Gerät nicht existiert. Die Kanalknöpfe richten sich nach
  dem tatsächlichen Gerät.
- Gezeigt wird immer das Gerät der laufenden Engine, nicht bloß der Systemstandard; bei
  Gerätewechsel aktualisiert sich die Anzeige.
- **Latenzausgleich:** nutzt jetzt die Latenz der tatsächlich benutzten Geräte statt der
  Standardgeräte.

## [1.18.6] — 2026-11-14

### Spuren haben über alle Patterns eine feste Zeile (Codex A17-12)

Verschieben, Einklappen, Löschen, Duplizieren und „Spur danach einfügen" treffen in jedem
Pattern dieselbe Spur — auch wenn ein Pattern seine Spuren anders angeordnet oder weniger
Spuren hat. Bisher galt „gleiche Zeilennummer"; bei unterschiedlich aufgebauten Patterns
konnte so in einem anderen Pattern eine falsche Spur verschoben oder gelöscht werden.

- **Presetformat (additiv):** neuer Schlüssel `row` je Spur. Ältere Projekte laden
  unverändert; ihre Spuren bekommen die Zeile beim Laden nach Zeilennummer, also mit der
  bisherigen Bedeutung. Ältere FoF-Versionen ignorieren den Schlüssel.

## [1.18.5] — 2026-11-14

### Zerlegung des Racks, Schritt 5: Plug-in-Lebenszyklus

Laden, Klangzustand, Host-Takt-Bindung, Render-Observer und Editorfenster gehören
`PluginLifecycle` (Engine/Rack/). Er kennt weder Kanäle noch Engine; das Rack übergibt je
Aufruf Einheit, Warteschlange und Bindung. Damit ist die Zerlegung des Racks abgeschlossen.

- **Editorfenster:** Wird ein Kanal oder Effekt entfernt, während sein Editor noch geöffnet
  wird, erscheint das Fenster nicht mehr verwaist. Ein schneller Doppelklick öffnet nur ein
  Fenster.

## [1.18.4] — 2026-11-14

### Zerlegung des Racks, Schritt 4: Loop-Steuerung

Keine sichtbare Änderung. Loop-Kerne, Taktanker, Material, Eingang, Anzeigen und
Latenzmessung gehören `AudioLoopController` (Engine/Rack/). Er liest das Rack nur über
`AudioLoopHost` (Loop-Kanäle, Abtastrate, Lauf) und meldet zurück, wenn ein Kanal neu
eingestellt ist (das Rack setzt Gates und Routenlatenz) oder eine Messung neue Einstellungen
ergibt. Die Audioknoten der Kanäle bleiben beim Rack.

- **Abbau-Reihenfolge:** Beim Freigeben des Racks halten Audio-Engine und Eingang jetzt an,
  bevor Warteschlangen und Loop-Kerne freigegeben werden. In 1.18.3 stoppte die Engine erst
  danach (nur beim Beenden bzw. in Tests relevant).

## [1.18.3] — 2026-11-14

### Zerlegung des Racks, Schritt 3: Audiograph

Keine sichtbare Änderung. Die Audio-Engine gehört jetzt `AudioGraph` (Engine/Rack/): Anlegen,
Start, Stop, Neustart beim Aufnehmen neuer Plug-in-Knoten, Rücksetzen durch den Wächter, die
Summe (Gain-Stufe, Lautstärke, Summen-Tap), das Mischformat und die Beobachtung von Geräte- und
Formatwechseln. Das Rack reicht nur noch Ketten und Knoten weiter. Jeder Start meldet sich über
einen einzigen Rückruf, an dem das Rack Fehler und Laufzustand veröffentlicht und die
Host-Blöcke der Plug-ins bestätigt (A17-09) — vorher an drei Stellen von Hand.

## [1.18.2] — 2026-11-14

- **Spur loslassen:** Die gezogene Spur gleitet direkt in die offene Lücke und bleibt dort.
  Vorher sprangen beim Loslassen alle Spuren kurz in die alte Ordnung zurück und tauschten dann
  animiert die Plätze (wirkte wie ein Drehen mit der ersetzten Spur). Jetzt wird das Modell erst
  umgestellt, wenn die Spur liegt — ohne Animation, weil alles schon am neuen Platz steht.

## [1.18.1] — 2026-11-14

### Zerlegung des Racks, Schritt 2: Diagnose

Keine sichtbare Änderung. Kopf und Messproben der Audio-Diagnose sowie die Beobachtung der
Instrumente gehören `RackDiagnostics` (Engine/Rack/). Er bekommt je Probe eine schreibgeschützte
Momentaufnahme (`Probe`/`ChannelProbe`) und schreibt nur in den Rekorder `AudioDiagnostics`;
die Vergleichsstände der Proben und die KVO-Beobachtungen sind aus dem Rack bzw. `Live` entfernt.

## [1.18.0] — 2026-11-14

### Zerlegung des Racks, Schritt 1: Parameterkatalog (Codex A17-10)

Keine sichtbare Änderung. Parameterlisten, Baumbeobachtung, Quellen und Auflösung der CC-Ziele
gehören jetzt einem eigenen Besitzer `ParameterCatalog` (Engine/Rack/). Er liest das Rack nur
über die schmale Schnittstelle `ParameterCatalogHost` (Kanaldaten, geladene Einheiten, Status,
Effekt-Warteschlange) und verändert keinen Rack-Zustand; Baumwechsel meldet er über `onChange`.
Das Rack ruft ihn an festen Lebenszykluspunkten (Instrument/Effekt geladen/entfernt) und
reicht die bisherige Schnittstelle durch. Caches und Baumbeobachtungen sind aus `Live` entfernt.

## [1.17.10] — 2026-11-14

### Spuren ziehen auf allen Systemen, animiert; Plug-in-Fenster im Vollbild

- **Verschieben unter macOS 12:** Das Ziehen am Griff (≡) nutzt jetzt eine eigene Geste statt
  System-Drag-and-drop (lief unter macOS 12 nicht, unter Tahoe schon).
- **Animiert:** Die gezogene Spur folgt dem Zeiger (mit Schatten), die anderen rücken weich zur
  Seite und öffnen die Lücke, in die sie kommt; beim Loslassen gleitet alles an seinen Platz.
- **Plug-in-Fenster im Vollbild:** Unter macOS 12 öffnete ein Plug-in-Editor bei FoF im
  Vollbild einen eigenen Schreibtisch. Er erscheint jetzt als Fenster über FoF.
- **Host-Takt (A17-09) belegt behoben:** Die Ursache des gelegentlich ausbleibenden Host-Takts
  beim ausgelagerten Instrument ist gefunden — die Audio-Engine startet beim Laden eines
  weiteren Plug-ins neu, dabei verlor das Instrument seine Blöcke (Getter leer, rendert, 0
  Aufrufe). Nach jedem Engine-Start, Neustart, Neuverdrahten und jeder Wiederherstellung
  werden fehlende Blöcke derselben Bindung neu gesetzt (Diagnose `hostBlocksReaffirmed`).
  Im Testbericht: 1 Neusetzen, danach 2850 Aufrufe; 4 Volläufe grün.

**Technisch:** `TrackDragState` (gehört der MainView als `@State`, nicht beobachtet; nur die
Blätter `TrackDragOffset` und der Griff lesen es), Zeilenlage per `TrackRowFramesKey` im Raum
`fofTrackList`. `onDrag`/`onDrop`, `TrackDropTarget`, `TrackDragSession` entfernt. Editorfenster:
`collectionBehavior` `.fullScreenAuxiliary`/`.moveToActiveSpace`, im Vollbild Kindfenster des
Hauptfensters. `reaffirmHostBindings()` an allen Engine-Lebenszykluspunkten.

## [1.17.9] — 2026-11-14

### Bereinigung 4: aktuelle Verträge statt überholter Erklärungen (Codex A17-11, A17-13)

- ENGINEERING: neuer Abschnitt „Schreibwege und Undo-Vertrag" — je Aktion Weg, Undo, Dirty,
  Snapshot. CLAUDE.md-Regel 3 beschreibt jetzt die tatsächlichen Schreibwege statt „einziger
  ModelWriter".
- AGENTS.md: Produktbeschreibung aktualisiert (AU-Hosting, Clock-Thread, Host-Blöcke).
- Kommentar zum Songende in der Engine beschreibt den Abschluss im Tick.
- Test des echten Plug-ins schreibt mehr Zustand in seinen Bericht (Renderdurchläufe, Getter,
  Prozess, Renderressourcen). **Offener Befund:** Das ausgelagerte DLS-Instrument rief die
  Host-Blöcke in 1 von 5 Volläufen seit v1.17.6 nicht auf (Effekt daneben versorgt); der
  zweite Installationspunkt nach dem Verdrahten verhindert das nicht sicher. Ursache offen.

## [1.17.8] — 2026-11-14

### Bereinigung 3: CC-Ziele auf Effekte bleiben beim richtigen Effekt

- **Zwei gleiche Effekte im Kanal:** Ein CC-Ziel auf den ersten bleibt beim ersten, auch wenn
  man die Reihenfolge ändert. Entfernt man ihn, bleibt das Ziel offen („?") und steuert nicht
  unbemerkt den anderen (Codex A17-04; vorher an die laufende Nummer gebunden).
- Ändert ein Plug-in seinen Parameterbaum (manche Plug-ins tun das je Preset), liest FoF die
  Parameter neu und löst die CC-Ziele neu auf — für Instrumente und Effekte (A17-08).

**Presetformat:** zwei neue optionale Schlüssel — `instance` je Effekt (`PluginRef`) und
`effectInstance` im CC-Ziel (`ParameterRef`). Ältere Dateien laden: fehlende Instanzen vergibt
das Laden, Ziele mit laufender Nummer werden dabei einmal der bezeichneten Instanz zugeordnet.
Ältere Versionen ignorieren die Schlüssel; `effect` (laufende Nummer) wird weiter geschrieben.

**Technisch:** `PluginRef.instance` (neu bei jeder Einfügung, beim Laden fehlende/doppelte neu),
`ParameterRef.effectInstance`, `parameterSource(of:)` nach Instanz, `bindEffectInstance`,
`bindLegacyEffectTargets` direkt nach `replaceAll`. Baumbeobachtung je Effekt
(`effectTreeObservations`), Instrument über die bestehende KVO — leeren den Cache und rufen
`onRoutingChange`. Ein echter Baumwechsel ist im Test nicht nachgestellt.

## [1.17.7] — 2026-11-14

### Bereinigung 2: Spurbefehle mit Identität, Speicher bei 64 Kanälen

- **Undo von Verschieben ist exakt**, auch wenn Patterns unterschiedlich viele Spuren haben
  (vorher konnte Undo eine Spur in einem kürzeren Pattern stehen lassen; Codex A17-05).
- **Undo von Einklappen** stellt den vorherigen Zustand jeder Spur her — eine in einem anderen
  Pattern schon eingeklappte Spur bleibt eingeklappt (A17-06).
- Verschieben und Spuren anlegen/löschen bauen die internen Abos einmal statt einmal je Pattern
  neu auf (A17-07). Einklappen löst keinen Playback-Neuaufbau mehr aus (A17-08, Ansicht).
- **Speicher:** Seit 64 Kanälen belegte jede Engine rund 39 MB für Kanäle, die nie benutzt
  werden (Speichertest rot). Die festen Puffer je Kanal (Ereignisringe, Loop-Arbeitspuffer,
  Loop-Ring) werden jetzt nur reserviert und erst beim Anlegen des Kanals auf Main real belegt —
  Engine ohne Kanäle wieder im Bereich weniger MB, Echtzeit-Threads ohne erste Seitenberührung.

**Technisch:** `TrackOrder` (Vorher/Nachher-Instanzfolgen je Pattern), `applyTrackOrders`,
`CollapseChange`, `withStructureTransaction` (ein Abo-Neuaufbau), `TrackData.viewChanged`.
`ZeroedMemory` (anonyme `mmap`-Seiten, `prefault` auf Main in `install`/`reserveEffectQueue`);
Notenbuch bleibt fest belegt (3,2 MB).

## [1.17.6] — 2026-11-14

### Host-Takt: Zeitvertrag geschlossen (Codex-Architekturprüfung A17-01, -02, -03, -09)

- **Songende stoppt Plug-ins auf dem geplanten Zeitpunkt**, auch wenn die Oberfläche hängt:
  der Tick setzt das Transport-Ende selbst (bisher erst über Main). Spätere Ticks bewegen die
  Position nicht weiter. Ein Stop der alten Sitzung kann eine neue nicht anhalten.
- **Sample-Position ist echte Zeit seit dem Start** — Tempowechsel und Tempo-Regler im
  Stillstand verschieben sie nicht mehr (vorher aus Viertel × aktuellem Tempo zurückgerechnet).
- **Vorausgeplante Pulse gelten erst ab ihrem Zeitpunkt:** Ring von 32 Ankern; ein früher
  gemeldeter Tempowechsel gilt nicht rückwirkend, vor dem Start steht der Transport.
- **Nachweis statt Reparatur:** Jede Plug-in-Installation hat eine eigene Bindung mit
  Aufrufzählern (Diagnose `hostCalls`). Der periodische Wächter, der fehlende Blöcke neu setzte,
  ist entfernt. Stattdessen ein fester zweiter Installationspunkt nach dem Verdrahten: im
  Volllauf hatte das ausgelagerte DLS-Instrument vor dem Einhängen gesetzte Blöcke nicht
  aufgerufen (0 Aufrufe, Effekt daneben versorgt); mit dem zweiten Punkt in zwei Volläufen
  versorgt.

**Technisch:** `HostSync` mit Sitzungsnummer, fester Startzeit, Ankerring, Ende nur früher
(CAS), `end(at:)` im Tick, `stop(at:session:)` von Main. `HostBinding` je Installation, von
Blöcken und Observer stark gehalten — keine rohen Rack-Speicher mehr in Plug-in-Blöcken
(Lebensdauerfrage aus dem Review). `.changed` auch bei Sitzungswechsel, threadsicher.

## [1.17.5] — 2026-11-14

- **Eingeklappte Spur mit LEDs:** Jeder Step trägt eine LED wie im großen Raster — aktive Steps
  leuchten in Spurfarbe, der gespielte Step hell mit Schein; kein Rahmen mehr. Velocity als
  schmaler Streifen unter der LED. CC-Spuren bleiben bei Balken.

## [1.17.4] — 2026-11-14

### Eingeklappte Spuren zeigen ihre Steps, Verschieben mit Einfügelinie

- **Eingeklappte Spur zeigt die Steps** in klein, an derselben Stelle wie im großen Raster
  (gleiche Step-Breite, scrollt mit): aktive Steps in Spurfarbe, Velocity als Helligkeit, der
  gespielte Step umrandet; CC-Spuren zeigen ihre Werte als Balken. Nur Anzeige.
- **Pfeil und Ziehgriff** stehen in der eingeklappten Zeile nebeneinander und werden nicht
  mehr abgeschnitten.
- **Verschieben:** Beim Ziehen erscheint eine Linie in der Lücke zwischen zwei Spuren, in die
  die Spur kommt (obere/untere Hälfte einer Spur = Lücke darüber/darunter), statt eines Rahmens
  um eine Spur. Kein Plus mehr am Zeiger (Ablegen ist Verschieben, nicht Kopieren). Lücken
  direkt an der gezogenen Spur zeigen keine Linie.

**Technisch:** `CollapsedLaneStrip` (Canvas, `CollapsedStripLayout` = Zelllage des
Step-Rasters), Playhead als eigenes Blatt (`CollapsedPlayhead`), Scroll über `laneScrollShift`.
`TrackDropTarget` mit `DropDelegate` (`DropProposal(.move)`), `moveDestination(from:gap:count:)`,
`moveTrackUndoable(id:toGap:)`.

## [1.17.3] — 2026-11-14

### Spuren umbenennen, verschieben, einklappen; bis zu 64 Instrumentenkanäle

- **Audio-Loop-Spuren lassen sich umbenennen** — mit demselben Namensfeld wie alle anderen
  Spuren (Enter, Esc oder Klick daneben übernimmt, mit Undo).
- **Spuren verschieben:** Ziehgriff (≡) am rechten Rand jeder Spur auf eine andere Spur ziehen,
  oder im Spurmenü „Nach oben"/„Nach unten". Die Reihenfolge ändert sich in allen Patterns
  gleich (Zeile n ist überall dieselbe Spur), mit Undo. Hinweis: ohne Song bestimmt die oberste
  Spur die Länge eines Patterns.
- **Spuren einklappen:** Pfeil am rechten Rand oder Spurmenü. Eine eingeklappte Spur ist eine
  schmale Leiste mit Name und m/s und spielt weiter. Gilt für die Zeile in allen Patterns, mit
  Undo, wird im Preset gespeichert.
- **Mehr Spuren mit Instrumenten:** Das Instrumenten-Rack hat jetzt 64 Kanäle statt 16
  (Instrumente, Audio-Loops). Die Spurzahl selbst war schon bis 128 offen; begrenzt hat die
  Kanalzahl.

**Presetformat:** neuer optionaler Schlüssel `collapsed` je Spur (nur geschrieben, wenn
eingeklappt). Ältere Presets laden unverändert; ältere Versionen ignorieren den Schlüssel.

**Technisch:** `moveTrack(from:to:)` / `setTrackCollapsed` über alle Patterns, Undo per
`registerReversibleUndo`. `AUEventQueue` mit wählbarer Ring-/Wartelistengröße: Instrumente
1024/512 wie bisher, Effekt-Warteschlangen 256/128 (Speicher bei 256 Effektplätzen ≈ 6,5 MB
statt 26 MB). Loop-Markierung im Tick als 64-Bit-Maske.

## [1.17.2] — 2026-11-14

### Plug-ins laufen im Takt von FoF

- AU-Instrumente und -Effekte bekommen Tempo, Taktart, Position und Play/Stop von FoF — so,
  wie Logic es Plug-ins bereitstellt. Tempo-synchrone LFOs, Delays, Arpeggiatoren und
  Sequenzer in Plug-ins folgen damit dem Sequencer statt ihrem eigenen Standardtempo; im
  Stillstand sehen sie das eingestellte Tempo. Mit externer Clock folgt die Position den
  empfangenen Pulsen.
- Die Position ist auf denselben Zeitpunkt geplant wie die Noten (inklusive Latenzausgleich
  des Kanals).

## [1.17.1] — 2026-11-14

### CC-Spur: Ziel in Instrument und Effekten, mit Suche

- Die Zieltaste einer CC-Spur öffnet ein Auswahlfenster: oben MIDI-CC, darunter erst das
  Plug-in (Instrument oder Effekt 1–4 des Kanals), dann die Parameter — alphabetisch sortiert
  („Osc 2" vor „Osc 10"), Gruppe klein daneben, mit Suchfeld (mehrere Wörter, ohne Groß-/
  Kleinschreibung). Ersetzt das lange Menü mit den Gruppen des Plug-ins.
- **Effekte als Ziel:** Eine CC-Spur kann jetzt auch Parameter eines Effekts im Kanal steuern,
  sample-genau wie beim Instrument (eigene Ereigniswarteschlange je Effekt). Entfernt man den
  Effekt, sendet die Spur nichts und zeigt „?".
- **Gate-Anzeige:** Der Gate-Regler zeigt echte Notenlängen. Auf Pad-Spuren (und Spuren mit
  anderer Steplänge als 1/16) stimmte die Beschriftung nicht — Gate 1.0 auf einer 1-Takt-Pad
  stand als „1/16" da und klang einen Takt. Gespeicherte Werte bleiben unverändert. Der Dialog
  für mehrere Steps zeigt das Gate des ersten markierten Steps.

**Presetformat:** `ccParameter` bekommt den optionalen Schlüssel `effect` (Effekt-Ziel).
Versionen vor 1.17.1 ignorieren ihn; das Ziel löst dort nicht auf, die Spur sendet nichts.

## [1.17.0] — 2026-11-14

### Einzeltöne und Akkorde auf allen Spuren

- **RND würfelt Einzeltöne, Akkorde oder gemischt** — auf normalen und auf Pad-Spuren. Die
  Wahl steht im ▾-Menü neben RND, das jetzt alle Step-Spuren außer Drum-Spuren haben, getrennt
  je Spurart (normal startet mit Einzeltönen, Pad mit Akkorden wie bisher). Akkorde kommen aus
  derselben Quelle wie bei Pads: Folgen aus Lizzio/Callipari oder leitereigen, mit Stimmführung.
- **Mehrere Steps bearbeiten:** der Dialog hat jetzt die Klaviatur mit Einzelton/Akkord und
  setzt die ganzen Töne aller markierten Steps (vorher nur den Grundton).
- **Fester Akkord:** „FEST" (vorher „EIN TON") hält auf Wunsch einen ganzen Akkord für die
  Spur. Einschalten übernimmt die Töne des Steps, die Klaviatur bearbeitet ihn danach.
- Die kleine Duplizieren-Taste „⎘" im Spurkopf entfällt; Duplizieren steht im Kontextmenü.
- Korrektur: RND mit Einzeltönen auf einer Spur, die Akkorde enthielt, ließ deren übrige
  Töne stehen; jetzt wird der ganze Step gesetzt.

**Presetformat:** neuer optionaler Schlüssel `fixedNotes` für einen festen Akkord. Ein
einzelner fester Ton wird wie bisher als `fixedNote` gespeichert. Versionen vor 1.17.0
ignorieren `fixedNotes` und spielen dann die Töne der Steps.

## [1.16.2] — 2026-11-14

### Step-Breite startet in der Mitte

- Der Step-Breiten-Schieber in der Transportleiste steht bei jedem Start auf der Mitte (75 px,
  50 %). Der zuletzt benutzte Wert wird nicht mehr gespeichert und nicht mehr übernommen.
  Pinch-Zoom und Schieber wirken während der Sitzung wie bisher.

### Menütasten mit voller Klickfläche

- Alle Tasten, die ein Menü öffnen, reagieren auf ihrer ganzen Fläche, nicht nur beim Treffen
  der Beschriftung: „MIDI"/„AU" im Spurkopf und im CC-Lane-Kopf, Akkordquelle „▾" neben RND,
  Auswahlfeld im Mixer-Platz, „+ Spur", Taktzahl der Loop-Spur. Alle übrigen Tasten wurden
  geprüft und hatten die volle Fläche schon.
- Intern: ein Test des Snapshot-Erwerbs startet seinen Reader auf einem eigenen Thread; im
  parallelen Volllauf konnte die globale Queue belegt sein.

## [1.16.1] — 2026-11-14

### Nachprüfung 1.16.0 eingearbeitet (V16-1 bis V16-6)

**Songende ohne Main (V16-1)**
- Am Songende beendet der Tick selbst alle Wege auf dem geplanten Zeitpunkt: klingende Noten
  (MIDI und Instrumente) enden spätestens dort, auch über das Ende gehaltene Gates und Drones;
  MIDI-Stop (0xFC) folgt direkt danach. Main hält danach nur noch Anzeige und Transport an —
  auch wenn die Oberfläche eine Sekunde hängt, klingt nichts nach.

**Speichern ohne Hänger (V16-2)**
- Speichern kodiert Loop-Material im Hintergrund. Der Stand beim Speicherbeginn wird
  gespeichert; Änderungen während des Kodierens bleiben als ungespeichert markiert. Gemessen
  (Debug, 4 Loops à 4 Takte): synchron 1168 ms, Main-Anteil jetzt 4,4 ms.
- „Sichern" vor Laden, Neu und Beenden wartet auf den Abschluss.

**Timing (V16-3)**
- Negative Spuroffsets bis −50 ms wirken auch mit externer Clock vollständig (der EXT-Vorlauf
  enthält jetzt die Offsetreserve). Spuroffsets sind auf ±50 ms begrenzt, auch beim Laden.

**Messungen und Tests (V16-4, V16-5)**
- Renderkosten-Test trennt Arbeitskosten (Thread-CPU-Zeit: p95 < 500 µs, Maximum unter der
  Blockzeit) von Scheduler-Störungen (Wandzeit, Überschreitungen gezählt) und legt p95/p99/max
  immer als Messdatei ab.
- Ursache der drei roten Tests im Volllauf behoben: Tests hielten Main im parallelen Lauf
  bis zu 20 s fest (verschachtelte RunLoops in Main-Jobs, ein 60-s-Schlaf). Sie suspendieren
  jetzt; die Stop-Tests messen stop() selbst. Volllauf erstmals vollständig grün (614/0).
- Loop-Renderkosten optimiert gemessen wie bisher (p99 ≈ 640 µs). Offen: parallel zu den
  Speichertests steigen sie auf p99 ≈ 4,5 ms, Ursache nicht belegt.

**Fehlerbehebung**
- Der Positionskopf der Loop-Spur läuft jetzt auch bei Wiedergabe, nicht nur bei Aufnahme
  (Stephan-Meldung). Beim Start hatte der erste Tick den Wiedergabeort noch nicht gesetzt; die
  Anzeige hielt das für Leerlauf und fragte nicht weiter ab.

**Zerlegung (V16-6)**
- Der Tick-Kern erreicht vom Rack nur noch Warteschlangen, Loop-Kerne und Taktanker
  (`TickOutputs`); Zeitumrechnung als eigener Typ `HostTime`.

## [1.16.0] — 2026-11-14

### Zerlegung von Engine und Rack, neues Presetformat, macOS 12

Schließt M4 und einen wesentlichen Teil von M6 des Codex-Reviews (Engine und Rack bleiben
breit verantwortlich, siehe 1.16.1). Verhalten im Betrieb unverändert; Details und Verträge: ENGINEERING „Zerlegung und Presetformat".

**Presetformat (bricht ältere Presets)**
- Der Ausgang einer Spur ist ein einziger Fall: MIDI, Instrumentenkanal oder Audio-Loop-Kanal
  (`output`, Pflicht). Die Quelle eines Kanals ist Instrument oder Audio-Loop (`source`,
  Pflicht). Ungültige Kombinationen (Loop-Spur an einem Instrument, Instrument mit
  Loop-Einstellungen) sind nicht mehr darstellbar.
- Loop-Spuren speichern keine Step-Lane mehr.
- **Presets und Projekte vor 1.16.0 laden nicht mehr** (bewusste Entscheidung, kein Migrator).

**Zerlegung**
- `SequencerEngine` gibt Tick-Pfad (`TickKernel`), Snapshot-Publikation (`SnapshotPublisher`),
  Notenbuch und Ausgabe (`NoteOutput`) sowie Songplanung (`SongPlanner`, `PlanLedger`) an
  eigene Besitzer ab.
- `InstrumentRack` gibt den Wächter der Audioausgabe an `OutputWatchdog` ab; das Routing einer
  Spur prüft der Rack über den Ausgangsfall (`route(for:)`).

**macOS 12**
- Mindestsystem bleibt macOS 12. Neuere SwiftUI-Aufrufe laufen über kleine Ausweichstellen
  (`onValueChange`, `hiddenScrollBackground`, Tippen per Ziehgeste, Fenstergröße über
  Idealmaß, Tastenkürzel ⌥1–⌥9).

**Tests**
- Formatvertrag und Routingprüfung (`outputAndSourceAreExplicitCases`); Renderkosten-Test
  prüft p95 statt des schlechtesten Blocks (Ausreißer unter Last).

## [1.15.2] — 2026-11-14

### Nachprüfung eingearbeitet, offene Review-Punkte

Arbeitet die Codex-Nachprüfung von 1.15.1 (R1–R8) und die dort offenen Timing- und
Architekturbefunde ab. Details und Verträge: ENGINEERING „Nachprüfung und offene Punkte".

**Transport und Song**
- Jeder Start ist eine eigene Sitzung: Puls 0 und neue Taktanker, auch wenn der Song ohne
  Main bereits weitergeschaltet hatte (R1).
- Songwechsel werden der tatsächlich verwendeten Planlinie zugeordnet; ändert sich der Plan,
  während der Tick noch den alten spielt, hält er definiert an (R6). Song ohne Loop wird bis
  zum Ende vorausgeplant, mit Loop 16 Wechsel; ein erschöpfter Horizont wird gemeldet (R7).
- Songende stoppt MIDI, Instrumente und Loops gemeinsam zum geplanten Zeitpunkt (R2).
- Externer Start (0xFA) startet direkt auf dem MIDI-Thread — der erste Clock-Puls spielt
  Puls 0, auch wenn die Oberfläche gerade beschäftigt ist.

**Timing**
- Eine Verspätungsregel für alle Wege: verspätete Ticks verschieben Noten, CCs, MIDI-Clock,
  Taktanker und Loop-Fenster gemeinsam; MIDI-Clock-Pulse werden nicht mehr verworfen (T2).
- Negative Spuroffsets wirken richtig (T8); der Vorlauf der internen und externen Clock
  deckt Ausgabepuffer, negative Offsets und Plug-in-Latenz ab und folgt Gerätewechseln (T3, R8).
- Plug-in-Latenz je Kanal wird ausgeglichen (Instrument, Effekte, Gate; bis 100 ms): ein
  Kanal mit Lookahead-Effekt klingt nicht mehr später als ein trockener (T7).
- Audiogerät und Hostuhr driften: Aufnahme und Wiedergabe folgen dem tatsächlichen
  Gerätetakt, Drift wird in Einzelschritten ausgeglichen — keine doppelt addierten oder
  leeren Samples mehr; Mithören regelt seinen Füllstand (T5).

**Audio-Loops**
- **Latenz messen** (Eingangs-Popover → MESSEN): Klick über ein Kabel vom Ausgang zum
  Eingang; der Ausgleich wird aus den Gerätezeitstempeln gesetzt (T4/M1).
- Loop-Zeilen beobachten nur ihren Kanal; im Leerlauf läuft keine Abfrage; Fehler erscheinen
  nur am betroffenen Kanal (M5).
- Loop löschen und Durchlauf zurücknehmen sind über Bearbeiten → Widerrufen rückgängig zu
  machen, gebunden an genau dieses Material (M2).
- Eingangsblöcke über einen Belegungswechsel schreiben nicht mehr in den neuen Speicher (R3).
- Loop-Dateien, deren CAF-Format den Metadaten widerspricht, werden abgelehnt (R4).
- Speicherbudget gilt vor jeder Allokation (Aufnahme, Duplizieren, Undo, Laden, Umrechnen) und
  zählt jeden lebenden Speicher (R5).
- Speichern kodiert nicht mehr auf Main: ruhendes Material wird im Hintergrund vorkodiert.

**Oberfläche**
- Gemeinsame Mute/Solo-Tasten für alle Spurköpfe; Pad-Längen auf Englisch „2 bars" statt
  „2 T" (N2).

**Architektur**
- Loop-Material, Kodierung und Wellenform haben einen eigenen Besitzer (`AudioLoopAssets`),
  Anzeigezustand je Kanal (`AudioLoopDisplay`); das Rack wird schmaler (M6, Teil).

**Tests und Messung**
- Neu: `TransportPlanTests`, `AudioLoopDriftTests`, weitere Fälle in `AudioLoopSafetyTests`
  und `AUHostTests`.
- Gemessen (optimiert, arm64): 16 Loops, 512 Frames bei 48 kHz — median 0,43 ms, p99 0,62 ms
  je Block (Blockzeit 10,7 ms).
- Behoben: ein Debug-Prüfpunkt beim Stopp meldete einen harmlosen, sofort abbrechenden Tick
  als Fehler und brachte den Testlauf zum Absturz.
- Offen: Gerätenachweise per Kabel-Loopback (Aufnahmelatenz, Plug-in-Latenz, gemeinsamer
  Onset MIDI/AU/Loop) und Drift über Stunden mit zwei Geräten; M4 (Spurinhalt als eigener Typ,
  Presetformat) und die Zerlegung von `SequencerEngine` als eigene Pakete.

---

## [1.15.1] — 2026-11-14

### Konsolidierung nach dem Architekturreview

Arbeitet den kritischen Codex-Review vom 14.11.2026 ein (Architektur und Timing). Keine neuen
Funktionen. Speicher-, Zeit- und Persistenzverträge der Audio-Loops und des Songs sind
weitgehend festgelegt und getestet; die Nachprüfung fand noch Lücken (Sitzung, Songende,
Belegungswechsel, CAF, Budget) — geschlossen in 1.15.2.

**Audio-Loops — Speichersicherheit**
- Freigabe des Loop-Speichers nach demselben Protokoll wie der Playback-Snapshot (S01): kein
  vorzeitiges Freigeben, kein Retain/Release auf dem Audio-Thread.
- Mithör-Ring ist ein echter Ein-Schreiber/Ein-Leser-Ring: atomare Indizes, kein Überschreiben
  ungelesener Daten, verworfene Samples gezählt.
- Samples atomar: Aufnahme, Wiedergabe, Wellenform und Speichern greifen ohne Datenrennen zu.
  Undo und Löschen tauschen den Speicher aus statt in den abgespielten Speicher zu schreiben.
- Undo-Kopie abschnittsweise (1024 Frames) mit festem Budget je Block; nach einem
  Eingangsaussetzer wird die Lücke weder kopiert noch beim Undo getauscht.
- Belegungsepoche je Loop-Kanal: Meldungen und Zustände einer früheren Belegung des Slots
  wirken nicht mehr.

**Timing**
- Taktanker beginnen je Sitzung im Tick-Thread neu — auch bei MIDI-Start aus dem Stopp und bei
  Neustart durch den externen Master. MIDI-Start beginnt einen aktiven Song wie Play.
- Loops verstummen exakt auf dem Puls von Mute, Patternwechsel und Songende (vorher bis zu
  ¼ Puls Überhang); am Songende enden die Taktanker zur geplanten Zeit, nicht wenn Main reagiert.
- Song plant bis zu acht Szenenwechsel voraus; der Tick-Thread wechselt ohne Main weiter
  (vorher nur einen Wechsel). Ein zurückkehrendes Pattern beginnt frisch.
- Externe Clock: Zeitbezug ist der Zeitstempel des MIDI-Pakets, jeder Puls — auch der erste —
  mit demselben Vorlauf (10 ms + ein Ausgabepuffer). Vorher Callbackzeit plus geschätztes
  Pulsintervall und erster Puls ohne Vorlauf.
- Eingangs- und Ausgangs-Render verarbeiten beliebige Blocklängen.

**Geräte**
- Eingang startet bei Geräte-/Formatwechsel neu; Status zeigt den echten Zustand.
- Mikrofonfreigabe: ein verspätet bestätigter Dialog startet den Eingang nur, wenn er noch
  gebraucht wird.
- Wechselt die Ausgaberate, wird ruhendes Loop-Material umgerechnet; Material mit falscher
  Rate spielt nicht (statt falsch schnell).

**Projekt**
- Loop-Metadaten werden vor jeder Speicheranlage geprüft (keine Abstürze/Riesenallokationen
  bei manipulierten Dateien); Gesamtbudget 1 GB Loop-Speicher je Projekt.
- Kann Loop-Material nicht kodiert werden, schlägt das Speichern sichtbar fehl.
- Nicht ladbares Loop-Material bleibt erhalten, wird gemeldet und beim Speichern unverändert
  zurückgeschrieben.
- Überpegel aus Overdub wird vor der 24-Bit-Speicherung skaliert statt abgeschnitten
  (neuer optionaler Schlüssel `scale` in `audioLoops`; ältere Versionen spielen solches Material
  leiser). NaN/∞ werden als Stille gespeichert.
- Undo von „Audio-Loop-Spur hinzufügen" entfernt auch den angelegten Kanal; Redo bringt ihn mit
  Material zurück.

**Tests und Messung**
- Neue `AudioLoopSafetyTests` (15) und `AudioLoopRenderCostTests`, Song über mehrere Grenzen
  ohne Main, EXT-Paketzeit. Playback-Baseline zählt jetzt unabhängig die gespielten Noten.
- Gemessen (optimiert, arm64): 16 gleichzeitig aufnehmende Loops, 512 Frames bei 48 kHz —
  median 0,44 ms, p99 0,67 ms je Block (Blockzeit 10,7 ms).
- Offen: Messung mit Kabel-Loopback am Interface (Aufnahmelatenz), Drift getrennter Geräte,
  Latenz je Route, gemeinsame Überlastpolitik für Noten/Clock/Anker.

---

## [1.15.0] — 2026-11-14

### Audio-Loop-Spur

**Neu**
- **Audio-Loop-Spur** („Audio-Loop-Spur hinzufügen" im Plus- und im Spurmenü): nimmt vom
  Audioeingang einen Loop fester Länge auf (1, 2, 4, 8 oder 16 Takte), taktgenau zum Sequencer.
  Jede Audio-Loop-Spur bekommt einen eigenen Mixer-Kanal mit Effekten, Fader, Panorama,
  Solo und Pegelanzeige; der Loop gilt für alle Patterns, je Pattern über Mute schaltbar.
- **Aufnahme während der Wiedergabe:** REC oder Taste **R** schaltet scharf; die Aufnahme
  beginnt am nächsten Takt und schichtet in jedem Durchlauf weiter (Overdub), bis sie beendet
  wird — erneut REC/R beendet sie am Ende des laufenden Durchlaufs. Ein- und Ausblenden an den
  Rändern, kein Knacken.
- **UNDO** nimmt den letzten Durchlauf zurück (erneut: wiederherstellen), **CLR** löscht den Loop.
- **Eingang:** Kanal (Mono) oder Kanalpaar (Stereo) des Audiogeräts, **MON** zum Mithören über
  den Kanalzug, Latenzausgleich (Gerätelatenz automatisch, dazu ein Feinwert in ms).
- **Gate** gegen Störgeräusche, wahlweise am Eingang (vor Mithören und Aufnahme), vor oder
  nach dem Fader; Schwelle, Ausklingen, Halten einstellbar.
- Das Mikrofon ist nur aktiv, solange eine Spur scharf ist, aufnimmt oder mithört. Beim ersten
  Mal fragt macOS nach der Freigabe.

**Grenzen**
- Keine Zeitdehnung: läuft der Sequencer langsamer als bei der Aufnahme, bleibt der Rest jedes
  Takts still; schneller, entfällt das Taktende. Länge höchstens 120 s.
- Ein- und Ausgang müssen mit derselben Abtastrate laufen.

**Presetformat:** neue optionale Schlüssel `audioLoop` (Spur, Kanal-Einstellungen) und
`audioLoops` (Material, Apple Lossless 24 Bit als Base64). Ältere Versionen laden solche
Dateien; die Audio-Loop-Spur erscheint dort als leere Step-Spur, der Kanal ohne Instrument.

---

## [1.14.0] — 2026-11-14

### Song-Lane und 16 Patterns

**Neu**
- **Song-Lane** über den Spuren: Szenen aneinanderreihen, je Szene ein Pattern und eine Länge
  in Takten (1–64). Klick auf eine Szene wählt Pattern und Länge, Rechtsklick dupliziert,
  verschiebt oder löscht; alles mit Undo. Die laufende Szene leuchtet.
- **Song-Modus** (ON/OFF): Play beginnt mit der ersten Szene; die Patterns wechseln exakt auf
  dem Taktstrich, unabhängig von der Länge von Track 1. Folgen zwei Szenen mit demselben
  Pattern, läuft es ohne Neustart durch. **LOOP/ENDE** je Song: am Ende von vorn oder anhalten.
- **16 Patterns (A–P)** statt 4; in der Transportleiste in zwei Reihen. ⌘1 … ⌘9 wählen A … I,
  J … P stehen im Menü *Sequencer*.

**Geändert**
- Pattern-Wechsel per CC in Achterschritten: 0–7 = A, 8–15 = B … 120–127 = P (bisher 0–31 = A
  … 96–127 = D). Wer A–D über einen Controller umschaltet, muss die Werte anpassen.
- Während der Song läuft, sind die Pattern-Tasten ohne Wirkung — die Szenen bestimmen das
  Pattern.

**Presetformat:** neuer optionaler Schlüssel `song`; Dateien enthalten jetzt 16 Patterns.
Ältere Versionen laden sie, ignorieren den Song und zeigen nur A–D.

---

## [1.13.19] — 2026-11-14

### Pad-Spuren: eigene Breite, eigene Optik

**Neu**
- Pad-Spuren haben eine eigene Rasterbreite: ↔-Taste im Spurkopf, 1 bis 8 Step-Breiten je
  Pad-Step, mit Undo. Die Breite ist nur Anzeige — die Steplänge bleibt, wie sie ist. Neue
  Pad-Spuren starten mit doppelter Breite.
- Pad-Spuren sehen anders aus als Step-Spuren: PAD-Schild im Spurkopf, Pad-Steps mit Verlauf
  in Spurfarbe nach rechts (der Klang hält an) und farbiger Kontur.

**Presetformat:** neuer optionaler Schlüssel `padWidth` (nur bei Pad-Spuren mit Breite ≠ 1).
Ältere Versionen ignorieren ihn.

---

## [1.13.18] — 2026-11-14

### Pad-Länge ziehen mit Anzeige

**Behoben**
- Pad-Tracks: Die Steplänge ließ sich am oberen Anfasser (Punkt) nicht ziehen — der Ziehweg
  war in echter Dauer gerechnet und für 1 → 2 Takte unerreichbar lang. Jetzt wechselt je
  Step-Breite Ziehweg eine Längenstufe (1/4 … 8 Takte).

**Neu**
- Jeder Pad-Step zeigt seine Länge („2 T“) oben rechts; sie folgt dem Ziehen live. Beim Ziehen
  am Anfasser erscheint die Länge zusätzlich groß am Anfasser.

---

## [1.13.17] — 2026-11-14

### Spurkopf: ganze Tasten klickbar, Rechtsklick überall

**Behoben**
- Tasten im Spurkopf reagierten nur auf ihre Beschriftung. Jetzt nimmt die ganze Taste Klicks an.
- Rechtsklick öffnete das Spurmenü nur auf Tasten. Jetzt öffnet es sich auf jeder Stelle des
  Spurkopfs, auch auf freien Flächen; ebenso bei CC-Spuren.
- Beim Laden mancher Instrumente (z. B. UADx Opal, Odin 2) fragte macOS, ob die
  Sicherheitseinstellungen für FIRSTofFIFTH gesenkt werden sollen. Ursache: FoF läuft in der
  App-Sandbox, und diese Plug-ins erklären sich nicht als sandbox-tauglich. FoF trägt jetzt das
  dafür vorgesehene Recht für Plug-in-Hosts (`temporary-exception.audio-unit-host`).

**Geändert**
- Pad-Tracks: RND würfelt sofort; die Akkordquelle wählt die kleine Taste ▾ daneben (vorher
  RND gedrückt halten).

---

## [1.13.16] — 2026-11-14

### Pad-Tracks für Flächen und Drones, Akkorde würfeln, Halten, ein Ton pro Spur

**Neu**
- **Pad-Track** („Pad-Track hinzufügen“ im Plus-Menü und im Spur-Kontextmenü): Steps von einer
  Viertel bis zu 8 Takten (1/4, 1/2, 3/4, 1, 2, 3, 4, 8 Takte), legato, für Pads, Drones und
  sphärische Klänge. Polyrhythmus bleibt möglich, z. B. 3 Steps à 3 Takte gegen 4 Takte. Die
  Steps stehen kompakt im Raster; ein Balken zeigt, wie weit der laufende Step ist. Neuer
  Pad-Track: 4 Steps à 1 Takt.
- **Akkorde würfeln:** RND auf einem Pad-Track würfelt Akkorde in der Tonart des Tracks (SCL-Grundton),
  mit Bass und weicher Stimmführung. Gedrückt halten öffnet die Auswahl: zufällige Folge aus
  den Büchern von Lizzio („Chord Progression Codex“) und Callipari („Illustrierte Harmonie“),
  eine bestimmte Folge (u. a. Pop-Netz, Andalusisch, Episch, Götterakkorde, Spuk, Line-Klischee,
  Quintfall, Neapolitaner, Hexatonik, Zwölftakt-Blues; Quelle mit Seitenangabe im Tooltip)
  oder leitereigene Akkorde aus der Skala des Tracks.
- **Halten** (Edit-Card eines Steps): Der Step schlägt nichts an, sondern verlängert den Ton
  des vorherigen Steps um seine Länge. So klingt ein Akkord z. B. zwei Steps lang und der
  nächste nur einen. Gilt auf allen Step-Tracks.
- **Ein Ton** (Edit-Card): Alle Steps der Spur spielen denselben Ton, z. B. eine Kick. Die
  Tonwahl in der Karte gilt dann für die ganze Spur; die eigenen Noten der Steps bleiben
  erhalten und kommen beim Ausschalten zurück.

**Presetformat:** drei neue optionale Schlüssel (`pad`, `hold`, `fixedNote`). Ältere Versionen
laden solche Dateien, spielen Pad-Tracks aber als normale Spur mit langen Steps, Halte-Steps
mit ihren eigenen Noten und ohne festen Ton.

---

## [1.13.15] — 2026-11-13

### Neues App-Icon

**Geändert**
- **App-Icon:** zeigt jetzt den Sequencer selbst – drei Spuren aus Step-Tasten in Bernstein, Blau und Magenta mit
  4, 5 und 3 Steps auf derselben Breite; die erste Taste jeder Spur leuchtet. Erzeugt von
  `VintageSequencer/Tools/make_app_icon.swift`.

---

## [1.13.14] — 2026-11-12

### Audio-Diagnose zum Aufzeichnen im Betrieb, Wächter überarbeitet, Step-Anzeige schmaler

**Neu**
- **Audio-Diagnose** (Menü „Hilfe"): „Audio-Diagnose aufzeichnen" schreibt viermal je Sekunde Messwerte und jedes
  Ereignis des Audiowegs in eine Datei – Pegel jedes Kanals und der Summe als Rohwerte (auch weit über Vollaussteuerung),
  Gleichanteil, ungültige Werte, Lebenszeichen der Engine und jedes Instruments, Zustand des Ausgabegeräts (läuft,
  stumm, Lautstärke, Abtastrate), Laden, Neuaufbau, Gerätewechsel, Presetwechsel im Plug-in, Absturz eines
  Plug-in-Prozesses, Start/Stop. „Diagnose-Markierung setzen" (⌥⌘M) setzt eine Marke („jetzt Sound gewechselt").
  „Diagnose-Ordner zeigen" öffnet den Ablageort. Die Aufzeichnung bleibt über einen Neustart eingeschaltet.
  Anlass: der Tonausfall nach einem Soundwechsel in Odin 2 ist noch nicht erklärt; die Aufzeichnung soll ihn belegen.

**Geändert**
- **Wächter der Audioausgabe:** prüft viermal je Sekunde statt einmal; ungültige Werte, die während der Sperrfrist
  auftreten, gehen nicht mehr verloren; das Log unterscheidet „versucht", „erholt" und „ohne Erfolg". Der Wächter
  erkennt nach wie vor nur eine stehende Engine, ausbleibende Audioblöcke und NaN/∞ – nicht einen zu hohen, aber
  gültigen Pegel.
- **Step-Länge und Step-Anzahl** rechts neben jeder Spur: kleiner und untereinander (Anzahl oben, Länge als „3/2"
  unten) in einer halb so breiten Spalte. Bedienung unverändert: Klicken öffnet die Eingabe, Ziehen ändert den Wert.

**Behoben**
- Mixer: Die Beschriftung „0.0" bei 0 dB wurde mit einer falschen Formatangabe erzeugt (Laufzeitwarnung).

## [1.13.13] — 2026-11-12

### Ereignisübergabe an Instrumente abgesichert (Codex-Prüfung H1–H5, H7)

**Behoben**
- **Überlast:** Ist die Warteschlange eines Instruments voll, wird nichts mehr vorgezogen (vorher konnten Ereignisse zu
  früh erklingen). Ein dabei abgewiesenes Note-Off geht nicht mehr verloren, sondern im nächsten Tick hinaus.
- **Panik/Stop während eines Audioblocks:** Ein „Alle Noten aus", das genau in diesem Moment eingereiht wurde, konnte
  verworfen werden. Es kommt jetzt immer an.
- **Instrument getauscht oder Kanal neu belegt:** Noten, Offs und Vorhör-Offs, die für das vorige Instrument geplant
  waren, erreichen das neue nicht mehr.
- **Projekt laden während ein Plug-in lädt:** Ein verspätet fertig gewordenes Plug-in des alten Projekts kann nicht mehr
  in den gleichnamigen Kanal des neuen Projekts geraten.

**Geändert**
- **CC-Spur mit Parameterziel:** Das Ziel merkt sich, zu welchem Plug-in es gehört. Ist ein anderes Instrument geladen,
  das Instrument noch nicht bereit oder der Parameter verschwunden, zeigt die Taste den Namen mit „?" und die Spur
  sendet nichts – vorher sendete sie dann stillschweigend MIDI-CC. Ziele aus v1.13.9 … v1.13.12 (ohne Plug-in-Angabe)
  gelten weiter für das geladene Instrument.

**Preset-Format**
- `ccParameter` hat das optionale Feld `component` (Plug-in-Kennung). Fehlt es, gilt das Ziel ungebunden.

---

## [1.13.12] — 2026-11-12

### Drone-Steps

**Neu**
- **Drone:** In der Edit-Card eines Steps (Rechtsklick) gibt es den Schalter **DRONE**. Ein Drone-Step hält seinen
  Ton (oder Akkord) über die ganze Länge der Spur und wird im nächsten Durchlauf nicht neu angeschlagen – der Ton
  steht, bis der Step ausgeschaltet oder der Sequencer gestoppt wird. Gate und Ratchet gelten für ihn nicht. Die
  Step-Taste zeigt „DRONE".
- Ändert sich der Step (Tonhöhe, aus, kein Drone mehr) oder fällt er per Wahrscheinlichkeit aus, endet der alte Ton
  einen halben Step nach dem Ende des Durchlaufs.

**Preset-Format**
- Neuer optionaler Schlüssel `drone` im Step, nur geschrieben, wenn gesetzt. Ältere Versionen ignorieren ihn und
  spielen den Step mit seinem Gate.

---

## [1.13.11] — 2026-11-12

### Wächter für die Audioausgabe

**Neu**
- **Audioausgabe erholt sich selbst:** Bleibt der Ton aller Instrumente weg (gemeldet: nach einem Soundwechsel in
  Odin 2; bisher half nur, das Ausgabegerät in den Systemeinstellungen umzuschalten), baut die App den Renderweg
  innerhalb von ein bis drei Sekunden selbst neu auf. Erkannt werden: Engine angehalten, Engine liefert keine
  Blöcke mehr, ungültige Samples (NaN/∞) im Signal. Der Anlass steht im Systemprotokoll (Kategorie „audio").

---

## [1.13.10] — 2026-11-12

### Fensterkopf, Transportleiste aufgeräumt, App-Menü

**Behoben**
- **Titelleiste verdeckte den oberen Rand der App:** Der Inhalt rückt um das gemessene Maß unter die Titelleiste.
- **Programmname im Menü:** Die Menüleiste zeigt „FIRSTofFIFTH" statt „VintageSequencer".
- **Zwei „View"-Menüs:** Tooltips und Sprache stehen jetzt im vorhandenen Darstellungsmenü.

**Geändert**
- **WIDTH** ist ein kleiner Schieber rechts neben den Symboltasten statt einer hellen Platte in der Mitte.
  Standardwert für neue Installationen: 57 (30 % des Bereichs); ein gespeicherter Wert bleibt.
- **Clock INT/EXT** sitzt in den Einstellungen (Abschnitt „Clock"). Die Statuszeile zeigt die Quelle weiterhin.
- **Einstellungen** haben ein Zahnrad als Symbol und einen Eintrag im App-Menü („Einstellungen …", ⌘,).

---

## [1.13.9] — 2026-11-12

### CC-Spur steuert Instrument-Parameter, Tasten mit voller Klickfläche

**Neu**
- **CC-Spur mit Ziel im Instrument:** Geht eine CC-Spur auf einen Instrumentenkanal, sitzt im Kopf (dritte Zeile)
  die Taste **„CC ▾"**. Ihr Menü listet die Parameter des Instruments (nach den Gruppen des Plug-ins, sonst in
  Blöcken zu 40) und „MIDI-CC n". Mit gewähltem Parameter zeigt die Taste dessen Namen in Spurfarbe; die Werte
  0 … 127 der Spur werden auf den Wertebereich des Parameters abgebildet und samplegenau gesetzt. Ohne Wahl sendet
  die Spur wie bisher MIDI-CC an das Instrument (was das Plug-in daraus macht, bestimmt es selbst – CC 74 ist
  z. B. per Konvention die Filterfrequenz).
- Rückgängig-Schritt für die Zielwahl.

**Behoben**
- **Tasten reagierten nur auf der Beschriftung:** Alle Tasten nehmen Klicks jetzt auf ihrer ganzen Fläche an
  (kleine Tasten wie FEEL/SCL/RND/CLR/m/s, Pattern-Tasten, Play/Stop, Richtungstasten, Symboltasten).

**Preset-Format**
- Neuer optionaler Schlüssel `ccParameter` (`address`, `name`) in CC-Lanes. Dateien ohne ihn laden unverändert;
  ältere Versionen ignorieren ihn und senden MIDI-CC.

---

## [1.13.8] — 2026-11-12

### Step: Tonhöhe ziehen ohne Sprung, ⌥+Ziehen für Velocity

**Behoben**
- **Tonhöhe sprang beim Anziehen um zwei Halbtöne:** Das Ziehen zählt jetzt ab dem Punkt, an dem es erkannt
  wird. Der erste Schritt ist ein Halbton.

**Neu**
- **⌥ + senkrecht ziehen ändert die Velocity** des Steps (hoch = lauter, 1 Punkt je Stufe, 1 … 127). Ein
  Undo-Schritt. ⌥ muss beim Beginn des Ziehens gehalten sein. ⌥ + Klick öffnet weiterhin die Edit-Card,
  ⌥ + waagerecht ziehen kopiert weiterhin.

---

## [1.13.7] — 2026-11-12

### Zweiter Instrumentenkanal stumm, unscharfe UADx-Editoren, Ausgangstaste

**Behoben**
- **Kanal blieb stumm, wenn schon ein anderer lief:** Ein Instrument (oder Effekt), das bei laufender Audio-Engine
  geladen wurde, kam nicht in den Renderweg. Betroffen war jeder Kanal ab dem zweiten. Die Engine wird nach dem
  Einsetzen eines Plug-ins jetzt neu gestartet; der Ton der übrigen Kanäle setzt dabei kurz aus (nur beim Laden).
- **Editoren von UADx-Plug-ins blieben unscharf:** Folge desselben Fehlers. UADx schaltet sich erst frei, wenn der
  Host Render-Ressourcen anlegt; ohne das blieb der Lade-/Lizenzbildschirm stehen.
- **Systemdialog „Sicherheitseinstellungen senken":** Plug-ins werden nur noch im eigenen Hilfsprozess geladen. Der
  Rückfall auf das Laden im App-Prozess, der diesen Dialog auslöst, ist entfernt. Ein Plug-in, das sich so nicht
  laden lässt, zeigt „Name !".
- **Doppelte Einträge in der Plug-in-Auswahl:** Mehrfach installierte Plug-ins (System- und Benutzerordner)
  erscheinen einmal.

**Geändert**
- **Ausgangswahl im Spurkopf** ist jetzt als Taste gezeichnet (Tastenfläche, Rand in Spurfarbe, Pfeil):
  „MIDI ▾" bzw. „AU ▾" in Spurfarbe. Der Kanalwähler daneben ist dafür 6 pt schmaler.

---

## [1.13.6] — 2026-11-12

### Ausgangswahl im Spurkopf erkennbar

**Behoben**
- **Ausgang einer Spur war nicht zu finden:** Die Ausgangswahl stand als unscheinbares „CH" neben dem
  MIDI-Kanalwähler und sah wie dessen Beschriftung aus. Sie ist jetzt eine Taste: **„MIDI"** (externes MIDI) bzw.
  **„AU"** in Spurfarbe (Instrumentenkanal).
- **CC-Lanes** hatten im Kopf keine Ausgangswahl (nur im Kontextmenü). Sie haben jetzt dieselbe Taste.

**Neu**
- **„Neuer Instrumentenkanal"** im Ausgangsmenü (Spurkopf und Kontextmenü „Ausgang"): legt einen Kanal an, weist
  ihn der Spur zu und blendet den Mixer ein. Das Instrument wird dort im obersten Platz des Kanalzugs gewählt.
  Undo nimmt die Zuweisung zurück, der Kanal bleibt.

---

## [1.13.5] — 2026-11-12

### Kanalzug: Bedienung wie in Planarium, Editoren von Apple-Effekten

Alle Elemente, die es in beiden Programmen gibt, bedienen sich jetzt gleich.

**Behoben**
- **Editor von Apple-Effekten öffnete nicht:** Effekte ohne eigene Oberfläche (z. B. AUMatrixReverb) lieferten ein
  1 × 1 Punkt großes Fenster. Sie bekommen jetzt die Parameteransicht des Systems (scrollbar); alle Editor-Fenster
  öffnen in der Größe ihres Editors.

**Geändert — Kanalzug**
- **Reihenfolge** von oben nach unten: Instrument, vier Inserts, Panorama, dB-Feld, Skala · Fader · Pegelanzeige,
  Mute · Solo, Kanalnummer, Name (unten). Züge 72 pt breit, bündig nebeneinander.
- **Plätze (Instrument/Insert):** In Ruhe steht der Name. Unter dem Mauszeiger teilt sich der Platz in drei Felder:
  links Ein/Aus, Mitte Editor öffnen, rechts Auswahl. Die Auswahl ist eine Liste „Hersteller · Name" mit „Leer" als
  erstem Eintrag; die Wahl ersetzt, was an dieser Stelle sitzt, und öffnet den Editor, sobald das Plug-in geladen ist.
  Anzeige: „—" leer, „Name …" lädt, „Name !" nicht ladbar; ausgeschaltet = grau.
- **Instrument Ein/Aus (neu):** Aus beendet klingende Noten und verwirft neue; das Plug-in bleibt geladen.
- **Fader:** gleiche Skala wie Planarium (−∞ … +6 dB, 0 dB bei drei Vierteln des Wegs), aufgedruckt links vom
  Fader. Ziehen relativ zum Greifpunkt (kein Sprung beim Anfassen), ⌥ = fein, Esc bricht ab, Doppelklick = 0 dB,
  Scrollrad, Pfeiltasten. **Pegel über 0 dB sind jetzt möglich** (Kanäle und Summe).
- **Panorama:** senkrecht ziehen (⌥ = fein), Doppelklick = Mitte, Scrollrad; Anzeige „C", „L37", „R100" im Knopf.
- **Pegelanzeige:** dB-Ziffern, Farbverlauf nach Höhe (grün bis −12, orange ab −6, rot ab −3 dBFS), Abfall 20 dB/s,
  Übersteuerungsfeld oben (hält 2 s, Klick löscht sofort).
- **Mute/Solo:** Symboltasten (Lautsprecher/Kopfhörer), Mute orange, Solo gelb.
- **Name:** Doppelklick benennt um (Eingabetaste oder Verlassen übernimmt, Esc verwirft); auch über das Kontextmenü des
  Zugs (Umbenennen …, Kanal duplizieren, Kanal löschen). Unter dem Namen die Farben der Spuren, die den Kanal spielen.
- **Summe:** dB-Feld, Fader, Pegelanzeige, PANIC an der Stelle von Mute/Solo, „Master".
- Der Mixer gibt bei kleinem Fenster in der Höhe nach (nur der Faderweg), die Spuren behalten mindestens 150 pt.

**Entfallen**
- Insert umsortieren per Menü (in Planarium nicht vorhanden; Platz neu belegen ersetzt an Ort und Stelle).

**Nicht übernommen** (gibt es in FIRSTofFIFTH nicht): MIDI-Effekt-Plätze, Sends, Ausgabegerät-Taste, Kanal-Presets,
Kanalfarbe, Perform-Sperre. Die Kopfzeile des Mixers bleibt die schmale Leiste links mit „+".

**Preset-Format** (dokumentationspflichtig)
- `volume` (Kanal) und `masterVolume` reichen jetzt bis ≈ 1,995 (+6 dB) statt 1,0. Ältere Versionen begrenzen beim
  Laden auf 1,0.
- `bypassed` am Instrument bedeutet jetzt „Instrument aus" (bisher ohne Wirkung).

Geprüft: Logik und Audioweg durch Tests, das Layout an einem gerenderten Bild. Zeigerverhalten (Hover-Felder,
Ziehen, Scrollrad) ist nicht in der laufenden App abgenommen.

---

## [1.13.4] — 2026-11-12

### Step: ganze Taste klickbar, Rechtsklick öffnet die Edit-Card

- **Behoben:** Nur LED, Beschriftung und Farbstreifen eines Steps reagierten auf Klicks; die Tastenfläche dazwischen
  nicht (seit dem Materialumbau GUI-01: der Tastenkörper ist Dekor und nicht treffbar). Jetzt ist die ganze Taste
  Klickfläche — für An/Aus, Markieren, Tonhöhe ziehen und Verschieben.
- **Geändert:** Rechtsklick (auch ctrl+Klick) auf einen Step öffnet direkt die Edit-Card. Das Kontextmenü entfällt.
  ⌥+Klick öffnet die Card weiterhin.
- Aus dem früheren Menü: „Step löschen" sitzt jetzt als Taste im Kopf der Edit-Card. „Max. Velocity", „Gate: voll" und
  „Gate: kurz" entfallen — Velocity und Gate stehen in der Card als Regler.
- Folge der vollen Klickfläche: Ziehen, das auf einer Taste beginnt, ändert immer Tonhöhe (senkrecht) oder verschiebt
  den Step (waagerecht). Das Auswahlrechteck startet in den Lücken, über/unter den Tasten und rechts der Steps;
  ⇧+Klick markiert einzelne Steps.

Nicht in der laufenden App geprüft: Die Zuordnung Punkt → Step ist getestet, das Abfangen des Rechtsklicks selbst nicht.

---

## [1.13.3] — 2026-11-12

### Lesbarkeit: Textkontrast auf dunklen Flächen

Anlass: Die Schnellwahl im Popover „Step-Länge / Ratio" war kaum zu lesen. Ursache waren nicht einzelne Karten, sondern
zwei Textfarben des Themes, die überall auf dunklen Flächen stehen.

- **Nebentext** (`textSecondary`: Abschnittstitel, Beschriftungen, Symbole der Transportleiste) heller:
  Kontrast auf Popover-Flächen von 3,6:1 auf 7,9:1.
- **Gedämpfter Text** (`textDim`: Statusleiste, Zeitstempel und Hinweise im Notizbuch, Schnellnotiz) heller:
  von 1,7:1 auf 4,8:1.
- **Beschriftung nicht aktiver Tasten** (kleine Tasten in allen Popovern, Pattern A–D, Richtungstasten im Spurkopf,
  Mute/Solo im Mixer) nutzt jetzt die Haupttextfarbe: auf der Taste von 2,0:1 auf 6,2:1.
- Zähler im Bruch der Popover „Step-Länge / Ratio" und „Step-Anzahl" nicht mehr abgeblendet.
- Betroffen sind damit alle Karten: Ratio, Step-Anzahl, Step-Detail, Mehrfacheditor, Feel, Tonart, Schnellnotiz,
  Notizbuch, Einstellungen sowie Transport- und Statusleiste.
- Neu: `ThemeContrastTests` sichern die Mindestkontraste (4,5:1 Nebentext und Tastenbeschriftung, 3:1 gedämpft).

Schriftgrößen sind unverändert. Die Werte sind berechnet, nicht am Bildschirm abgenommen.

---

## [1.13.2] — 2026-11-12

### App-Icon

- **Neu:** FIRSTofFIFTH hat ein eigenes Icon: fünf Tasten auf einer Kreisbahn in dunklem Metall, die erste leuchtet
  bernsteinfarben („first of fifth"); innen vier Punkte als Gegenrhythmus (5 gegen 4).
- Das Icon wird von `Tools/make_app_icon.swift` gezeichnet (`swift Tools/make_app_icon.swift <ziel.png>` → 1024 px);
  die Größen im Asset-Katalog sind daraus verkleinert. Kein Programmcode geändert.

---

## [1.13.1] — 2026-11-12

### Mixer: Kanalzüge am unteren Fensterrand

Das Instrumenten-Rack ist kein Dialog mehr, sondern ein Mischpult nach dem Vorbild von Planarium (Anordnung wie in
Logic), gebaut aus den vorhandenen Materialbausteinen.

**Neu**
- **Mixer-Bereich** am unteren Fensterrand über die volle Breite, ein- und ausblendbar mit dem Regler-Symbol in der
  Transportleiste (ersetzt das Klaviatur-Symbol und den Rack-Dialog). Der Zustand bleibt über Neustarts erhalten.
- **Kanalzüge** nebeneinander, von oben nach unten: Name (Glasanzeige, editierbar), Instrument-Platz (violett), vier
  Insert-Plätze (blau) in Signalfolge, Panorama-Knopf, dB-Anzeige, senkrechter Fader mit Stereo-Pegelanzeige, Mute und
  Solo. Klick auf einen belegten Platz öffnet den Plug-in-Editor; der Pfeil daneben öffnet das Menü.
- **Inserts:** An/Aus je Effekt (Punkt links im Platz), Umsortieren innerhalb der Kette (Menü → nach oben / nach unten).
- **Solo** je Kanal: steht ein Kanal auf Solo, sind nur Solo-Kanäle hörbar. Mute gewinnt gegen Solo.
- **Summe** fest ganz rechts: Master-Fader, Stereo-Pegelanzeige, **PANIC** (beendet alle Noten auf allen Instrumenten
  und auf allen 16 MIDI-Kanälen; die Wiedergabe läuft weiter).
- **Stereo-Pegelanzeigen** je Kanal und für die Summe, mit Spitzenhaltung.
- **Kanal duplizieren** (Kontextmenü des Zugs): gleiches Instrument samt aktuellem Klang, gleiche Effekte und
  Einstellungen, eigene Plug-in-Instanzen. Spuren bleiben beim Original.
- **Ausgangswahl im Spurkopf:** Die Taste „CH"/„AU" vor dem MIDI-Kanal öffnet die Auswahl (Externes MIDI oder ein
  Instrumentenkanal), rücknehmbar. Das Kontextmenü der Spur bleibt als zweiter Weg.
- **Zuordnung sichtbar:** Jeder Zug zeigt unten Punkte in den Farben der Spuren des aktuellen Patterns, die ihn spielen.
  Klick in einen Spurkopf oder eine Ausgangswahl hebt den zugehörigen Zug hervor.

**Verhalten**
- Fader: Stellung 0…100 wirkt quadratisch auf den Pegel (feiner im oberen Bereich), oben = 0 dB. Verstärkung über 0 dB
  gibt es nicht.
- Kanal löschen fragt nach, wenn Spuren (in irgendeinem Pattern) den Kanal spielen; sie fallen auf externes MIDI zurück.
- Behoben (nie ausgeliefert): Nach dem Löschen des einzigen Solo-Kanals blieben die übrigen stumm.

**Preset-Format** (dokumentationspflichtig)
- Neue optionale Keys: `masterVolume` (Datei), `isSoloed` (Instrumentenkanal), `bypassed` (Plug-in-Verweis).
  Projekte aus v1.13.0 laden unverändert (Vorgaben: 1,0 / false / false). v1.13.0 ignoriert die neuen Keys beim Laden
  und verliert sie beim erneuten Speichern.

**Grenzen**
- Rack- und Mixer-Änderungen (Pegel, Plug-ins, Kanäle) sind weiterhin nicht rücknehmbar; nur die Ausgangswahl der Spur.
- Kein Tastaturkürzel für den Mixer, keine Kanal-Presets, keine Wahl des Ausgabegeräts, keine MIDI-Effekt-Plätze.
- Die Oberfläche ist übersetzt und durch Unit-Tests der Logik abgesichert, aber noch nicht in der laufenden App
  gesehen oder gehört worden — Abstände, Faderbedienung und Meter-Ballistik brauchen eine Sichtprüfung.

---

## [1.13.0] — 2026-11-12

### AU-Hosting: Instrumenten-Rack mit Effektkette und Mixer

Erster Schritt der Standalone-Vision (`Docs/STANDALONE_VISION_UND_AU_HOSTING.md`): FIRSTofFIFTH kann installierte
AU-Instrumente selbst spielen. Externe MIDI-Ausgabe bleibt unverändert und ist weiter der Standard jeder Spur.

**Neu**
- **Instrumenten-Rack** (Klaviatur-Symbol in der Transportleiste): bis zu 16 Kanäle, je ein AU-Instrument, bis zu vier
  AU-Effekte in Reihe, Pegel, Panorama, Mute. Plug-in-Editoren öffnen in eigenen Fenstern; Plug-ins ohne eigenen Editor
  bekommen die Parameteransicht des Systems.
- **Ausgang je Spur** (Kontextmenü der Spur → „Ausgang", rücknehmbar): „Externes MIDI" oder ein Instrumentenkanal.
  Mehrere Spuren dürfen denselben Kanal spielen, auch CC-Spuren. Der Spurkopf zeigt dann „AU" statt „CH"; der
  MIDI-Kanal gilt innerhalb des Instruments.
- **Gleiche Zeitbasis für innen und außen:** Gehostete Instrumente bekommen ihre Noten samplegenau zum selben
  Zeitpunkt, zu dem externe Geräte ihre MIDI-Events erhalten. Gemessen mit Apples DLS-Synthesizer: Klangeinsatz
  0,11 … 0,15 ms nach dem geplanten Zeitpunkt.
- **Projekt speichert das Rack:** Kanäle, Plug-ins, deren vollständigen Klangzustand, Pegel und das Routing der Spuren.
- **Fehlende Plug-ins** werden als „FEHLT" angezeigt; ihr gespeicherter Klang bleibt erhalten und wird beim Speichern
  unverändert wieder geschrieben. Nichts wird stillschweigend ersetzt.
- Vorhören (Klaviatur, Drum-Auswahl, Ziehen der Tonhöhe) erklingt am Ausgang der Spur.

**Verhalten**
- Ohne Instrumentenkanäle öffnet die App weiterhin kein Audiogerät.
- Plug-ins laufen in einem eigenen Prozess (Sandbox-Vorgabe; ein abstürzendes Plug-in reißt die App nicht mit).
- Wird ein Kanal entfernt, spielen seine Spuren wieder über externes MIDI.
- Änderungen im Rack (Plug-in-Wahl, Pegel …) sind nicht rücknehmbar; das Routing einer Spur ist es.

**Preset-Format**
- Neue optionale Keys: `instruments` (Projektebene) und `instrumentID` (Spur). Presets ohne Rack sehen aus wie bisher.
  Ältere App-Versionen ignorieren beide Keys und spielen alles über MIDI.

**Bekannte Grenzen**
- Getestet mit Apples DLS-Synthesizer. Fremd-Plug-ins, Gerätewechsel im Betrieb und Sleep/Wake sind nicht geprüft.
- Kein Latenzausgleich zwischen internem Audio und externen MIDI-Geräten (Ausgangs- und Plug-in-Latenz).
- Kein Audio- oder MIDI-Export, kein Solo im Rack, keine Pegelanzeige, Effekte nicht umsortierbar.
- Hostkontext für tempo-synchrone Plug-ins (Tempo, Taktposition) wird noch nicht geliefert.

---

## [1.12.23] — 2026-11-12

### GUI-Revision (Codex-Durchsicht 2026-11-12): Auto-Scroll, Undo, Tonzuordnung, Drum-Modus, Anfasser

**Behoben**
- **Auto-Scroll beim Ziehen** setzte viel zu früh ein: Die Randzonen waren je 300 px breit und überlappten in schmalen
  Lanes, sodass schon ein ruhender Zeiger in der Lane-Mitte scrollte. Jetzt 80 px je Seite, höchstens ein Viertel der
  Breite; die mittlere Hälfte ist immer scrollfrei. Ein über den Rand hinaus gezogener Zeiger scrollt weiter (vorher
  hielt das Scrollen dort an). Die Eck-Anfasser rechnen den Spurkopf nicht mehr als Scrollbereich.
- **Mehrfacheditor ist rücknehmbar:** alle Änderungen eines Dialogs ergeben einen Undo-Schritt. Auch die
  Ratio-Schnellwahl und „Reset 1:1" sind jetzt rücknehmbar.
- **Klaviatur spielt den Ton vor, der gespeichert wird.** Bei aktiver Skala war der angeklickte Ton zu hören, gespeichert
  wurde der auf die Skala gezogene.
- **Rubberband ohne Breite** wählt keinen Step mehr. Die Auswahlleiste erscheint erst nach dem Loslassen und verschiebt
  die Lane nicht mehr während des Ziehens. Wird die Spur kürzer, fallen nicht mehr vorhandene Steps aus der Auswahl.

**Neu**
- **Klaviatur mit zwei Modi:** TON (Klick ersetzt den Ton) und AKKORD (Klick fügt einen Akkordton hinzu oder entfernt
  ihn). ⇧-Klick wirkt immer als Akkord. Der Startmodus folgt dem Step. Vorher fügte jeder Klick einen Akkordton hinzu.
- **Drum-Spur als eigener Modus** (Kontextmenü der Spur, rücknehmbar), unabhängig vom MIDI-Kanal. Die Drum-Auswahl
  spielt den Klang beim Anklicken vor.
- **Step-Anzahl direkt eingeben:** Klick auf die Zahl öffnet Eingabefeld, ± und Schnellwahl (4 … 64).
- **Verhältnis immer als Zahl sichtbar** (auch 1:1, gedämpft) statt eines namenlosen Griffs.

**Preset-Format**
- Neuer optionaler Key `isDrum` je Spur. Fehlt er (Presets bis 1.12.22), gilt wie bisher „Kanal 10 = Drum-Spur".
  Ältere App-Versionen ignorieren den Key und zeigen wieder die Kanal-10-Regel.
- **Verhaltensänderung:** Eine Spur nachträglich auf Kanal 10 zu stellen schaltet nicht mehr automatisch die
  Drum-Ansicht ein.

**Tests**
- Die vier Legacy-Preset-Tests (Format vor 1.5.0, lädt seit dem Lane-Umbau nicht mehr) sind gestrichen
  (Stephan-Entscheid 2026-11-12). Der RubberBand-Nullbreite-Test ist durch die Korrektur grün. Die Suite hat keine
  bekannten roten Tests mehr.

---

## [1.12.22] — 2026-11-12

### Note-Offs aus dem Notenbuch, Mute-Menü, Spurgrenze

Kein Eingriff in Modell oder Preset-Format.

**Behoben**
- **Gleiche Note überlappt sich selbst:** Folgt dieselbe Tonhöhe, während die vorige noch klingt (Gate über 100 %, oder zwei
  Spuren auf demselben Kanal), schnitt das Ende der ersten Note die zweite ab. Jetzt wird die Note auf dem neuen Anschlag
  neu ausgelöst und klingt bis zum späteren der beiden Enden.
- **Stopp bei noch geplanten Noten** (Ratchet, Swing, Offset): Das Note-Off wird hinter den geplanten Anschlag datiert.
  Empfänger am virtuellen Ausgang behielten sonst eine hängende Note.
- **Mute-Menü** (Menü „Sequencer"): Die Einträge zeigen den aktuellen Mute-Zustand; vorher blieb die Beschriftung stehen.

**Geändert**
- Note-Offs werden nicht mehr zusammen mit dem Anschlag vorausgeplant, sondern kurz vor ihrem Zeitpunkt gesendet. Am
  Zeitpunkt selbst ändert sich nichts.
- Bleibt die externe Clock ohne Stop-Nachricht aus, beendet die App nach 0,3 s alle Noten, deren Ende überschritten ist.
- Höchstens 128 Spuren je Pattern; darüber legen „Neue Spur", „Einfügen" und „Duplizieren" nichts mehr an. (Vorher blieben
  Spuren jenseits der internen Grenze stumm.)

---

## [1.12.21] — 2026-11-12

### Clock-Quelle: Echtzeit-Thread statt AVAudioEngine-Tap (Review 2026-11-12, Paket 4)

Kein Eingriff in Modell, Preset-Format oder Oberfläche. Der Tick-Pfad selbst ist unverändert, nur sein Wecker ist neu.

**Geändert**
- **Kürzere Reaktionszeit im INT-Modus:** Noten, CCs und Clock werden nur noch ein Tick-Intervall plus 10 ms vorausgeplant
  (bei 120 BPM rund 31 ms) statt fest 120 ms. Start, Stopp, Mute, Step-Änderungen und Patternwechsel greifen entsprechend früher.
- **Gleichmäßige Ausgabe:** Die interne Clock weckt einmal pro Tick auf einem eigenen Echtzeit-Thread. Vorher lieferte das
  Audiosystem die Ticks in Schüben von etwa fünf alle 100 ms.
- **Unabhängig vom Audiogerät:** Die App öffnet kein Audiogerät mehr (kein stummer Ausgang, kein Einfluss durch Wechsel von
  Abtastrate oder Ausgabegerät, keine Wartezeit beim ersten Start).

**Messwerte (120 BPM, gleicher Rechner)**

| | vorher (Tap) | jetzt (Echtzeit-Thread) |
|---|---|---|
| Vorlauf eines Ticks (Ausgabe → Zeitpunkt) | 47 … 151 ms | 30,7 … 30,8 ms |
| Abstand der Tick-Ausgaben | Schübe alle ~104 ms | 20,79 … 20,89 ms |
| Größte Weckverspätung | 76 … 87 ms | 0,08 ms |

**Hinweis**
- Bei sehr langsamem Tempo wächst der Vorlauf mit dem Tick-Intervall (20 BPM: 135 ms).
- Die Zeitstempel der Events lagen schon vorher auf einem exakten Raster; hörbar ändert sich die Latenz, nicht das Raster.

---

## [1.12.20] — 2026-11-12

### Oberfläche: Beobachtungshygiene, Lokalisierung, Aufräumen (Review 2026-11-12, Paket 3)

Kein Eingriff in Tick-Pfad, Modell oder Preset-Format. Aussehen unverändert.

**Flüssigkeit**
- Playhead-, Scroll- und Drag-Updates lassen die Lanes nicht mehr komplett neu aufbauen: pro Tick laufen nur noch die zwei
  betroffenen Step-Taster je Spur neu, beim Scrollen und bei gespielten Noten gar keine Lane-Inhalte (gemessen offscreen an der
  echten Hauptansicht: Lane-Body 0 Läufe bei 24 Playhead- bzw. 20 Scroll-Updates).

**Behoben**
- **Hängende Drag-Session:** Verschwindet die Spur oder das Pattern unter einer laufenden Geste (Löschen, Undo, Patternwechsel,
  Laden), wird die Session abgebrochen; vorher blieben danach alle Gesten wirkungslos.
- **MIDI-Learn-Markierung** folgt jetzt sofort dem angetippten bzw. weitergerückten Step.
- **Klick in ein aktives Textfeld** beendet die Bearbeitung nicht mehr.
- **BPM-Doppelklick** setzt auf 120 statt auf 160 (Bereichsmitte).
- **Step-Breite** bleibt in jedem Build im Bereich 30…120 (Debug-Builds konnten größere Werte speichern).

**Lokalisierung (EN/DE)**
- Einstellungen, Notizen, Schnellnotiz, Schnellwahl der Step-Längen samt Erklärungen, Farbnamen sowie die Fehlermeldungen beim
  Laden/Speichern und bei getrenntem MIDI-Ausgang. Panel-Beschriftungen in Versalien (BPM, TAP, PATTERN, CLOCK, GATE …) bleiben englisch.

**Entfernt**
- Ungenutzter Code: `BPMGridView`, `EdgeAutoScroller` (Platzhalterdatei), Step-Zelle ohne Geste (Debug-Variante),
  sechs ungenutzte Theme-Konstanten, `TrackViewModel.isExpanded`, Debug-Ausgaben pro gespielter Note.

---

## [1.12.19] — 2026-11-12

### Engine-Kern: Patterngrenze, Stop-Offs, Tick-Zutritt (Review 2026-11-12, Paket 1)

Kein Eingriff in Preset-Format, Views oder Hazard-Pointer-Protokoll des Snapshot-Erwerbs.

**Hörbar geändert**
- **Start liegt auf dem ersten Clock-Puls:** Der erste Step erklingt zusammen mit MIDI-Start und dem ersten Clock-Puls.
  Vorher kam er eine volle Step-Länge später (bei 1/16 und 120 BPM ≈ 104 ms hinter Beat 1 eines mitlaufenden Geräts).
- **Quantisierter Patternwechsel sitzt auf der Grenze:** Das neue Pattern beginnt exakt an der Track-1-Grenze. Vorher
  spielte dort noch einmal Step 1 des alten Patterns, das neue startete einige Ticks versetzt zum Clock-Raster.
- **Das aktuelle Pattern erneut wählen** hebt eine Vormerkung auf (vorher: Neustart des Patterns an der Grenze).

**Behoben**
- **Hängende Noten beim Stopp:** Jede Note, deren Note-Off noch aussteht, bekommt beim Stopp ein sofortiges Note-Off auf
  ihrem ursprünglichen Kanal — aus einer Sendebuchhaltung im Tick-Pfad statt aus verzögertem UI-Zustand. CC 123 bleibt zusätzlich.
- **Externe Clock:** Nach einem externen Start blieb die Step-Anzeige stehen und der Display-Lebenszyklus geriet aus dem
  Gleichgewicht. MIDI-Start bei laufender Wiedergabe beginnt von vorn, Continue bei laufender Wiedergabe ist wirkungslos.
- **Spur einfügen/löschen im Playback:** kein Tick mehr mit vertauschter Zuordnung zwischen Spur und Abspielposition.
- **Verlorene Anzeige-/Wechselereignisse:** Die Ringpuffer zwischen Tick-Thread und Oberfläche sind jetzt lock-frei und größer;
  ein Patternwechsel kann nicht mehr verloren gehen.
- **Interne Clock:** Start/Stop ohne Lock; ein noch laufender Clock-Callback trifft beim Stopp nie auf zurückgesetzten Zustand.

---

## [1.12.18] — 2026-11-12

### Command-Schicht mit Identität: Struktur, Undo, Preset-IO (Review 2026-11-12, Paket 2)

Kein Eingriff in Tick-Pfad, Snapshot-Protokoll oder Preset-Format.

**Behoben**
- **Absturz ab 10 Spuren:** Das Mute-Menü vergibt Kürzel nur noch für ⌥1…⌥9.
- **Undo nach Spur-Löschen/-Wiederherstellen:** Undo setzt dieselbe Spur wieder ein; ältere Undo-Schritte (Step-Edits dieser Spur)
  funktionieren danach weiter. Bei Patterns mit unterschiedlicher Spurzahl landet jede Spur wieder in ihrem Pattern.
- **Undo über Projektgrenzen:** Öffnen und „Neu“ leeren den Undo-Verlauf; ⌘Z verändert nicht mehr das neu geladene Projekt.
- **Pattern einfügen:** erzeugt eigene Spur-Identitäten (vorher zeigten Quell- und Ziel-Pattern dieselben Spuren an; Edits waren
  sichtbar, aber unhörbar und ungespeichert), markiert das Projekt als geändert, ist rückgängig machbar und passt im Playback
  Spurzahl und Anzeige an.
- **Erneutes Öffnen derselben Datei:** Die Oberfläche bindet an die neu geladenen Spuren statt an die alten.
- **Neue Spur im letzten Pattern:** Edits setzen wieder das Änderungs-Flag und wirken im Playback sofort.
- **Tempoänderung im Playback:** Gate-Längen, Swing und Feinraster rechnen mit dem neuen statt dem vorherigen Tempo.
- **Speichern-Dialog bei ungespeicherten Änderungen:** Wird das Speichern abgebrochen oder schlägt es fehl, bleibt das Projekt
  erhalten (vorher wurde trotzdem geladen bzw. geleert). „Speichern“ schreibt in die aktuelle Datei, falls vorhanden.
- **Speichern ist atomar:** Ein Abbruch mitten im Schreiben lässt die bisherige Datei intakt.
- **Preset mit weniger als vier Patterns:** fehlende Slots werden leer aufgefüllt; ein Preset ohne Pattern wird abgelehnt.
- **Fehlermeldung beim Laden** nennt den Grund (z. B. fehlender Pflicht-Key samt Pfad).
- **MIDI-Learn:** kein Absturz mehr, wenn die Zielspur gelöscht wurde; die gelernte Note geht nur ins sichtbare Pattern
  (vorher in alle vier) und ist rückgängig machbar.
- **Externe Clock:** Die Tempo-Schätzung markiert das Projekt nicht mehr als geändert.

**Geändert**
- RND, CLR (Spur und Auswahl), Steps einfügen und Pattern einfügen sind einheitlich rückgängig machbar.
- Knob-Drags im Step-Editor erzeugen einen Undo-Schritt pro Drag statt einen pro Mausbewegung.
- Performance im Playback: Eine gespielte Note invalidiert nicht mehr die gesamte Spurzeile (`lastFiredNotes` ist nicht mehr `@Published`).

---

## [1.12.17] — 2026-10-20

### GUI-02 — Ruhigere, gleichmäßig beleuchtete Step-Taster (Round FOF-CX-2026-10-20-007)

Rein Darstellung. Keine Änderung an Geometrie, Clipping, Scrollgrenzen, Trefferflächen, Gesten, Bindings, Undo, Engine/MIDI,
Farbzuordnung oder Zustandslogik (Auftrag Stephan: Verlauf von Highlight/Schatten zu heftig, rechts zu dunkel).

- `PlasticKeyBackground` bekommt das Profil `.step` (Default `.standard` unverändert für alle anderen Taster): enger Helligkeitsbereich,
  gleichmäßige Track-Tönung, dezente obere Lichtkante und schmale weiche Unterkante statt Eck-zu-Eck-Diagonale. Nur `StepButtonView` nutzt `.step`.
- Aktiv/inaktiv, Notentext, Velocity, Ratchet/Probability, Auswahl, Learn und Playhead-LED bleiben unverändert und getrennt erkennbar.
- Bilder vorher/nachher bei 100 %: `Docs/GUI_REFERENCES/GUI-02/`; Evidenztest `GUI02StepMaterialEvidenceTests` nur im Evidenzlauf.
- `Docs/GUI_DESIGN_SYSTEM.md`: Muster „dezente, gleichmäßige Kunststoffbeleuchtung“ für dichte Taster-Raster (Planarium).
- Doku-Korrekturen aus dem Review -006: `G01R1ZoomBoundTests` hat sieben (nicht acht) Tests (R1-01); ENGINEERING G01 nennt nicht mehr den
  skalierten Slotanteil (R1-02); R1-03 (zwei identische Rundungsstellen) bleibt als Wartungsrisiko in der ROADMAP.

---

## [1.12.16] — 2026-10-20

### G01-R1 — Zoom-Grenze bei mehreren Updates konsistent (Round FOF-CX-2026-10-20-006, Review H1)

Rein Geometrie/Controller. Keine Engine-/Modell-/MIDI-Änderung, Zoom-Ankerformel und sichtbare G01-Korrektur unverändert.

- Behoben: Bei mehreren Pinch-Updates vor der nächsten Lane-Messung schrumpfte die Scrollgrenze (gemeldete Ausdehnung × inkrementelles
  Verhältnis; Review-Beispiel 1507 statt 1717), und `maxScrollOffset` blieb auf dem alten Wert und klemmte Folge-Schreiber zurück.
- Die Lanes melden jetzt Viewport und Topologie (`LaneShape`: Stepzahl, Ratio) statt einer Ausdehnung; die Ausdehnung wird für die
  jeweils wirksame WIDTH exakt aus Topologie und realer Rundung berechnet. Der Controller führt die wirksame WIDTH (`stepWidth`);
  alle Offset-Schreiber, Zoom-Kompensation und Scrollbar-Dokument nutzen dieselbe Grenze (`effectiveMaxOffset`).
- Tests: `G01R1ZoomBoundTests` (Review-Rechnung rot→grün, 4+ Updates, hinein/heraus/Richtungswechsel, Trackpad/Thumb/scroll dazwischen,
  verspätete Messungen, Resize/Count/Ratio danach, alle sortedRatios × gerundete WIDTH, gebrochene Pinch-Breiten); G01-Tests auf Topologie umgestellt.
- Bilder: `Docs/GUI_REFERENCES/G01-R1/` (repräsentativ, Scrollende).

---

## [1.12.15] — 2026-10-20

### G01 — Lane-Viewport und konsistente horizontale Scrollgrenzen (Round FOF-CX-2026-10-20-005)

Schließt GR-01 und GR-02 aus Revisorbericht `FOF-RV-2026-10-20-001`. Rein Layout/Geometrie — keine Engine-, Modell-,
Command-, MIDI- oder Dateiformat-Änderung, kein Handle-Redesign, Lane-Material und Zoom-Ankerformel unverändert.

- **GR-01:** Der scrollende Bereich von Step- und CC-Lane wird auf die gemessene Größe des Lane-GeometryReaders
  gelayoutet (`.frame(width:height:)` vor `.clipped()`/`.contentShape`). Zuvor wuchs der ZStack auf die Inhaltsbreite
  (z. B. 1884 pt bei 551 pt Viewport), Steps/Knobs malten in die feste 80-pt-Zone und den Außenrand.
- **GR-02:** Eine Scrollgrenze `max(0, Inhalt − Viewport)` (`LaneGeometry.maxOffset`) für Trackpad, Edge-Scroll,
  Scrollbar-Sync und Zoom-Kompensation. Inhaltsbreite aus den real gerenderten `distributedStepWidth`-Zellen
  (`LaneGeometry.contentExtent`); die frühere Schätzung `VintageTheme.laneContentWidth` (+80/+0 Buffer) entfällt.
- **Viewport-Quelle:** Die Lanes melden Viewport-Beginn/-Breite und Inhaltsausdehnung per Preference
  (`LaneViewportKey`, `LaneExtentKey`); `MainView` leitet sie an `ViewportController.reportLaneViewport/-Extent`.
  Angewendet wird gebündelt auf der nächsten Main-Queue-Runde (`applyLaneMetrics`): setzt `maxScrollOffset` und klemmt
  einen ungültigen Offset nach (Resize, WIDTH, Ratio, Stepzahl). Kein synchrones Published-Schreiben im View-Update.
- **Scrollbar:** `NativeHScrollbar` erhält Clip = Lane-Viewport (Beginn und Breite gemessen) und Dokument = Inhaltsausdehnung;
  das native Maximum (Dokument − Clip) ist damit exakt das gemeinsame Maximum. `GlobalHScrollbar` beobachtet jetzt
  `ScrollState` (Blattview), damit der Thumb Trackpad-, Edge-Scroll- und Zoom-Offsets folgt (zuvor nur bei zufälligem
  Neuaufbau). Pinch-Anker nutzt den gemessenen Viewport-Beginn.
- `VintageTheme.cornerHandlesWidth` (12 pt) benennt die bisher in `CornerHandlesView` fest codierte Breite; Wert unverändert.
- Tests: `G01LaneGeometryTests` (alle sortedRatios × WIDTH 30/54/120 × Count 1/16/64 gegen explizite Zellsumme),
  `G01ViewportControllerTests` (gemeinsame Grenze aller Schreibpfade, Nachklemmen, Koaleszierung),
  `G01ScrollbarBridgeTests` (echter NSScrollView), `G01LaneRenderTests` (gerenderte Breite == Formel, Clip == Viewport),
  Evidenzlauf `G01LaneViewportTests` (nur mit `TEST_RUNNER_G01_PREFIX`: 18 Bilder + Messwerte).
- Bilder: `Docs/GUI_REFERENCES/G01/`.
- Bekannt/unverändert: Edge-Scroll-Zonen und Handle-Koordinaten (G03), Session-Abbruch (G02), Mute-/Stop-Befunde.

---

## [1.12.14] — 2026-10-20

### GUI-01-R1 — Transportkorrektur (Round FOF-CX-2026-10-20-004)

Kleine Korrektur auf Stephans Rückmeldung zu GUI-01. Rein visuell — keine Engine-, Modell-, Command-, MIDI-,
Binding- oder Dateiformat-Änderung; Material und Patina unverändert.

- Die drei hellen Transportplatten (BPM, SWING, WIDTH) haben dieselbe sichtbare Außenhöhe
  (`TransportView.plateHeight`, 84 pt, gemeinsame obere/untere Flucht); Transporthöhe bleibt 100 pt.
- BPM und SWING zeigen unter dem Knopf nur noch das Label. `KnobView` hat den rein visuellen Parameter
  `showsValue` (Standard `true`); nur die beiden Transport-Aufrufe setzen `false`. Bei ausgeblendeter Zahl bleibt der
  aktuelle Wert für Accessibility (Label + Wert) erhalten. Andere Knobs und GateKnob-Labels unverändert.
- „FIRSTofFIFTH“ steht bei 920 pt (DE/EN) vollständig auf einer Zeile (feste Größe, höchste Layoutpriorität);
  Untertitel kürzt zuerst. Schriftgröße und Mindestbreite unverändert. Kompaktere Abstände im Transport;
  Labels PATTERN/CLOCK/LEARN/WIDTH, INT/EXT, ON/OFF, TAP und ▲▼ werden nicht mehr gestaucht (zuvor bei 920 pt
  umgebrochen bzw. ▲▼ verdrängt).
- Tests: `GUI01SceneRenderTests` rendert jetzt 920/1600 pt × DE/EN × WIDTH 30/120. Keine neuen Gradient-/Frame-Tests.
- Bilder: `Docs/GUI_REFERENCES/GUI-01-R1/`.

---

## [1.12.13] — 2026-10-20

### GUI-01 — Materialsystem und Bedienelemente als FoF-Pilot (Round FOF-CX-2026-10-20-003)

Sichtbarer Pilot in der normalen App (Transport, Step- und CC-Spuren, Taster, WIDTH-Fader),
Richtung: Re-Rebirth-Materialwirkung + Sick-Griffwirkung, dazu dezente Patina (gebrauchtes,
gepflegtes Studiogerät). Rein visuell — keine Engine-, Modell-, Command-, MIDI- oder Dateiformat-Änderung.

- Neu `Theme/VintageMaterials.swift`: gebürstetes Anthrazit-Metall, helles (leicht warmes, nachgedunkeltes)
  Aluminium, ruhige Grid-Fläche, Anzeigeglas, Kunststofftaster, geriffeltes Knopf-Face, Materialfader.
  Bürstungstextur einmalig erzeugt (`static let`, deterministisch), Patina statisch.
- Transport: Metallgehäuse, Parameterflächen (BPM/SWING/WIDTH) auf hellem Aluminium mit dunkler Schrift,
  BPM-Anzeigeglas, Gravurtrenner, plastische Tasten.
- WIDTH: horizontaler Materialfader (Griff 35×17, Riffelzonen, dunkler Mittelindex, Führungsschlitz,
  Marken 30/75/120), Hit-Fläche 30 pt hoch; gleiche Binding-Strecke (`StepWidthState.size`, 30…120, Schritt 1),
  Keyboard (←/→) und Accessibility (adjustable, Wert).
- Spuren: gleicher Modulrahmen für Step- und CC-Lane, versenktes Namensfeld, Richtungstasten und
  `VintageSmallButtonStyle`/`VintagePatternButtonStyle` als Kunststoff.
- Step-Taster: Kunststoff mit Aktivitäts-Tönung; Auswahl/Learn getrennte Überlagerung; Playback bleibt LED.
- Tests: `MaterialFaderMathTests` (5), `GUI01PlaybackLoadTests`, `GUI01SceneRenderTests` (Offscreen-Bilder).
- Bekannt/unverändert: Transport bricht bei 920 pt Mindestbreite Logo-/PATTERN-Text um (bestand vorher).

---

## [1.12.12] — 2026-10-20

### S01-R1 — Fehlerzustellung und Verifikation des Snapshot-Fixes (Round FOF-CX-2026-10-20-002)

- **StatusBar-Hinweis (H1):** Wird ein Tick wegen nicht erwerbbarem Snapshot abgebrochen,
  zeigt die Statusleiste orange „TIMING: n dropped“ / „TAKT: n ausgelassen“ (seit dem letzten
  Start). Im Normalbetrieb unsichtbar; kein Dialog, keine Eingabesperre. Der erste Fehler
  erscheint sofort, weitere Änderungen höchstens 1×/s (Zähler je Sitzung zurückgesetzt).
- **Tests (H2/M1):** `liveSwingRepublishDuringPlayback` auf Main-Writer-Vertrag umgestellt
  (@MainActor, beobachtet das publizierte Bundle, begrenzt 5 s, Diagnose in der Meldung).
  S01-Hooks werden nach jedem Test abgebaut, alle Semaphore-Waits sind begrenzt.
  Neu: `S01ErrorDeliveryTests` (echter Clock-Reader → StatusBar).
- DEBUG-Injektion `_s01ForceExhaustion` im unveränderten Erwerbsprotokoll.
- Release-Erwerb: Aufrufziel der swift-atomics-Accessoren geprüft (siehe ENGINEERING).

---

## [1.12.11] — 2026-10-20

### S01 — Snapshot-Lesepfad auf jedem Ausgang absichern (Round FOF-CX-2026-10-20-001)

Schließt Befund B1: Nach mehr als acht gescheiterten Hazard-Revalidierungen
dereferenzierte `advanceSteps` den zuletzt gelesenen, nicht im Hazard
gemeldeten Pointer (Use-after-free-Fenster bei Publish-Bursts).

- Erwerb als eigene, beschränkte Funktion `acquireSnapshot()`: höchstens
  9 Durchläufe, Dereferenzierung nur nach Melden + Validieren. Erschöpfung
  ist ein definierter Erwerbsfehler, kein Fall-through.
- Erwerbsfehler (und fehlendes Bundle) brechen den Gesamttick ab: kein
  Mailbox-Drain, kein Pulse-/Step-/PRNG-Fortschritt, kein 0xF8/0xFA
  (`midiStartPending` bleibt gesetzt). Fehler werden atomar gezählt und im
  Display-Drain nach `clockDiagnostics.snapshotAcquireFailures` gespiegelt (ab 1.12.12 in der StatusBar sichtbar).
- Speicherordnung: Hazard-Store/Validate-Load (Reader) und Publish-Store/
  Hazard-Load (Writer) sind jetzt `seq_cst` (Store-Buffering-Lücke von
  Release/Acquire geschlossen). `superseded` wird bis nach dem Hazard-Load gehalten.
- Verhaltensfolge: Drain läuft nach dem Erwerb; die Richtung des bekannten
  Ein-Tick-Versatzes Snapshot/Runtime (B3, S03) kehrt sich um.
- Kein Preset-Format- oder Clock-Quellen-Eingriff. Ungelöst: B2–B5.
- Tests: `S01SnapshotAcquireTests` (13 Testfälle).

---

## [1.12.10] — 2026-07-15

### RT-4c — sendRTSafe: atomarer Endpoint-Snapshot statt Trylock-Drop

Dritter Teil-Slice von RT-4, von Stephan per AskUserQuestion gewählt.
`MIDIManager.sendRTSafe()` las den gewählten Output-Endpoint über
`os_unfair_lock_trylock`. Scheiterte der Trylock (Main-Thread schreibt
gerade `selectedOutput`, Mikrosekunden-Fenster), wurde der Send für dieses
eine Event still übersprungen — bislang als „acceptable" hingenommener,
aber real stiller Datenverlust ohne Diagnose.

**Entscheidung:** `ManagedAtomic<MIDIEndpointRef>` statt Lock — ein
einzelnes 32-Bit-Wort kann nicht zerreißen, Store/Load sind wait-free und
schlagen nie fehl. Der Drop-Pfad ist damit kategorisch eliminiert, nicht
nur gezählt: `out == 0` bedeutet danach ausschließlich „kein Output-Gerät
gewählt", nie mehr „Lock war kurz contended". Selbes Muster wie RT-1
(`isPlaying`/`clockMode`/`queuedPatternIndex`).

**Geändert:**
- `Engine/MIDIManager.swift`: `import Atomics` statt `import os`;
  `_rtOutput`/`_rtOutputLock` → `rtOutputAtomic`; `selectedOutput`s
  `didSet` und `sendRTSafe()` auf Store/Load umgestellt. DEBUG-Hook
  `_rt4cReadOutputAtomic()`.
- `MIDIManagerRTSafeTests.swift` (neu, 3 Tests): Atomic-Mirror-
  Synchronität, Zero-Erhalt bei keinem gewählten Gerät, und der
  eigentliche Regressionstest — unter paralleler Schreiblast auf
  `selectedOutput` (nie 0) liefert der atomare Read über 5000 Iterationen
  nie fälschlich 0.

**Scope-Fence:** `outPort`/`virtSrc`/`virtDst` (effektiv unveränderlich
nach `setup()`) und `send()` (Main-Thread-only, kein Kontentionsproblem)
unangetastet.

**Verifikation:** build-for-testing SUCCEEDED · `MIDIManagerRTSafeTests`
(3) grün · TSan über MIDIManagerRTSafeTests + RT-4b/RT-4a/RT-3b/RT-3a/
RT-3/RT-2/RT-1a sauber · voller Unit-Lauf: 395 passed, unverändert nur die
5 bekannten roten Tests · `git diff --check` sauber.

**Offen (Rest von RT-4, eigene Freigabe nötig):** `EngineEventBuffer` —
garantierte Zustellung von `patternSwitch`; RT-Nachweis für
DispatchSource-Wakeup dokumentieren.

---

## [1.12.9] — 2026-07-14

### RT-4b — RT-sicherer PRNG statt Int/Double.random im Tick-Pfad

Zweiter Teil-Slice von RT-4 (Hot-Path-Audit), von Stephan per
AskUserQuestion als nächster Teilschritt gewählt. Zwei Aufrufstellen von
Swifts Standard-Zufallszahlengenerator liefen unconditional auf jedem Tick
im RT-Pfad (`advanceRuntime()` — Random-Step-Direction; `advanceSteps()` —
Per-Step-Trigger-Probability). `Int/Double.random(in:)` nutzt implizit
`SystemRandomNumberGenerator`, auf Darwin über `arc4random_buf` — ein CSPRNG
ohne dokumentierte Alloc-/Lock-Freiheits-Garantie.

**Entscheidung:** eigener alloc-freier PRNG (xorshift64*, neue Datei
`Engine/RTRandom.swift`) statt CSPRNG-Wrapper oder eigenem Lock-freien Pool
— einfachster Ansatz ohne kryptografische Anforderungen, deterministisch
seedbar (test-freundlich), kein Heap, kein Syscall.

**Geändert:**
- `Engine/RTRandom.swift` (neu): xorshift64*-Struct (`next()`,
  `nextUnitDouble()`, `nextInt(bound:)`).
- `SequencerEngine.swift`: neues Feld `rtRandom` (Seed einmalig bei
  Konstruktion auf dem Main-Thread gezogen — nicht RT); Zeile 1454
  (`advanceRuntime`, `.random`-Zweig) und Zeile 1673 (`advanceSteps`,
  Probability-Gate) nutzen jetzt `rtRandom` statt `Int/Double.random`.
  Invariante wie `trackRuntimes` (RT-2): ausschließlich vom Audio-/
  MIDI-Read-Thread innerhalb des `activeTick`-Fensters mutiert, kein
  Atomic nötig. DEBUG-Hook `_rt4bSetRandomSeedForTest(_:)`.
- `RTRandomTests.swift` (neu): isolierte Struct-Tests (Bound-Einhaltung,
  Determinismus bei gleichem Seed, Seed-0-Sonderfall).
- `WorkflowEngineTests.swift`: neue `struct RT4bSeededRandomTests` (2
  Tests) — beweist über die echte Engine, dass beide Aufrufstellen
  konsistent dieselbe seedbare Quelle nutzen.

**Scope-Fence:** sechs weitere Random-Aufrufe im Projekt (Main-Only-Button-
Callbacks „Randomize CC Lane"/„Randomize Track") bleiben unangetastet —
nicht RT-pfad-erreichbar. `MockAdvanceRuntimeSource.swift` (Test-Doppel für
`AdvanceRuntimeTests.swift`) bleibt unverändert.

**Verifikation:** build-for-testing SUCCEEDED · `RTRandomTests` (6) +
`RT4bSeededRandomTests` (2) grün · `AdvanceRuntimeTests`-Familie unverändert
grün · TSan über RT-4b/RT-4a/RT-3b/RT-3a/RT-3/RT-2/RT-1a sauber · voller
Unit-Lauf: 392 passed, unverändert nur die 5 bekannten roten Tests · ein
transienter Malloc-Crash im ersten Vollauf (direkt nach dem TSan-Pass,
kaskadierte auf ~390 unbeteiligte Tests) reproduzierte sich im sofortigen
Wiederholungslauf nicht — deckt sich mit dem bestehenden PROJECT_LOG-Eintrag
zu Test-Artefakten nach TSan-/Host-Last, kein Codebug · `git diff --check`
sauber.

**Offen (Rest von RT-4, eigene Freigabe nötig):** `sendRTSafe` — atomarer
Endpoint-Snapshot statt Trylock-Drop; `EngineEventBuffer` — garantierte
Zustellung von `patternSwitch`; RT-Nachweis für DispatchSource-Wakeup
dokumentieren.

---

## [1.12.8] — 2026-07-14

### RT-4a — Catch-up-/Resync-Strategie formalisiert (intern vs. ausgehende 0xF8)

RT-3, RT-3a und RT-3b sind final abgenommen (Codex-Rücklauf Round
`FOF-CX-2026-07-14-007`: RT-3b akzeptiert, kein neuer Blocker). Erster
Teil-Slice von RT-4 (Hot-Path-Audit): die Catch-up-/Resync-Strategie für
verspätete Audio-Callbacks — bislang nur im Code kommentiert (Arch-Slice-15/
16b), jetzt als verbindliche Entscheidung getestet und dokumentiert.

**Entscheidung:** Kommt der Audio-Callback zu spät und `AudioClockSource`
feuert mehrere Catch-up-Ticks in einem Callback (Timestamps in der
Vergangenheit), gilt:
1. Der interne Step-/Note-Fortschritt (`advanceSteps()`) driftet nie — jeder
   Catch-up-Tick zählt, unabhängig davon, ob sein Timestamp geclampt wird.
2. Die ausgehende MIDI-Clock (0xF8) für geclampte Pulse wird still verworfen,
   nicht als Burst nachgeholt — ein kurzer ~100ms-Aussetzer beim
   Empfängergerät ist unauffälliger als ein hörbares Einhaken von dessen
   Arp-/LFO-/Delay-Takt beim gleichzeitigen Eintreffen mehrerer Pulse.

**Geändert:**
- `SequencerEngine.swift`: neuer DEBUG-Hook `_rt4ClampCountClock` (Test-Fenster
  auf den bestehenden `clampCountClock`-Zähler). Kein Produktionscode-Verhalten
  geändert — die Strategie war bereits implementiert (Arch-Slice-15/16b).
- `WorkflowEngineTests.swift`: neue `struct RT4ResyncStrategyTests` (2 Tests) —
  verifiziert beide Hälften der Entscheidung direkt über `clockTick(at:)`
  (deterministisch, ohne `AudioClockSource`).

**Testfund (Testcode, kein Produktionsbug):** Die feste `futureTick`-Konstante
(`1_000_000_000_000`) aus den bestehenden RT-1a-Tests ist auf Apple Silicon
(`mach_absolute_time()` ≈ ns seit Boot) nach ausreichender Systemlaufzeit
tatsächlich in der Vergangenheit — für die RT-1a-Tests irrelevant (die prüfen
nur, dass `advanceSteps()` unabhängig vom Clamp-Status läuft), hätte aber den
neuen Clamp-Zähler-Test verfälscht. `RT4ResyncStrategyTests` berechnet den
Future-Timestamp deshalb relativ zur echten `mach_absolute_time()` zur
Laufzeit.

**Verifikation:** build-for-testing SUCCEEDED · `RT4ResyncStrategyTests` (2)
grün · TSan über RT-4a/RT-3b/RT-3a/RT-3/RT-2/RT-1a sauber · voller Unit-Lauf:
381 passed, unverändert die 5 bekannten roten Tests plus 3 dokumentierte
spuriöse `measure`-Baseline-Artefakte unter Parallel-Last (kein Codebug,
s. bestehender PROJECT_LOG-Eintrag) · `git diff --check` sauber.

**Offen (Rest von RT-4, eigene Freigabe nötig):** eigener PRNG statt
`Int/Double.random`; `sendRTSafe` — atomarer Endpoint-Snapshot statt
Trylock-Drop; `EngineEventBuffer` — garantierte Zustellung von
`patternSwitch`; RT-Nachweis für DispatchSource-Wakeup dokumentieren.

---

## [1.12.7] — 2026-07-14

### RT-3b — Fail-Safe Deferred Cleanup (Korrektur zu RT-3a, schließt Codex-Befund H3)

Codex-Rücklauf (Round `FOF-CX-2026-07-14-006`): RT-3a (v1.12.6, Commit
`60ab41b`) war **nicht abgenommen** — Blocker H3. Der 2-Sekunden-Backstop im
Sync-Spin führte den Teardown (`atomicBundleRaw`/`bundleCurrent`/
`bundleDeferred`/`trackRuntimes`/`runtimeCommands`) trotzdem durch, sobald er
erreicht wurde — auch wenn `activeTick` zu diesem Zeitpunkt noch `true` war.
Das ist Codex-Befund H2 in anderer Form: ein Tick, der (Scheduler-Preemption,
Debugger-Pause, Host-Last) länger als 2 s braucht, ließ `stop()` genau die
Strukturen freigeben, die RT-3a eigentlich schützen sollte.

**Fail-Safe statt Backstop-Durchbruch:** `activeTick == true` bedeutet jetzt
hart, auf jedem Pfad — auch dem Timeout-Pfad —, dass Main nichts freigibt.
Ein neuer Sync-Spin (150 ms, deutlich kürzer als der frühere 2-s-Wert, weil
die genaue Dauer jetzt unkritisch für die Sicherheit ist) deckt den
Normalfall ab; erreicht er seine Deadline, wird der Teardown auf einen
Main-seitigen Async-Retry (`DispatchQueue.main.asyncAfter`, ~20-ms-Takt)
verschoben, bis `activeTick` wirklich `false` ist. `play()`/
`startFromExternal()` dürfen währenddessen keine neue Session starten (sonst
überlappt sie mit dem noch laufenden alten Tick — dieselbe Race eine Ebene
höher) und lehnen einen Start ab, statt RT-State zu korrumpieren.

**Geändert:**
- `stop()`: Inline-Teardown ersetzt durch `awaitActiveTickQuiescence()` (150 ms
  Sync-Spin) → `teardownRTState()` bei Erfolg, sonst
  `scheduleDeferredRTStateCleanup()` (Fail-Safe).
- `play()`/`startFromExternal()`: Guard gegen einen noch ausstehenden
  Deferred-Cleanup aus einem vorherigen `stop()`.
- Neues `stopCleanupPending`-Feld (Main-only, GCD-serialisiert — kein Atomic
  nötig, da alle Aufrufer auf Main laufen).

**RT-Pfad-Bestätigung:** unverändert — `advanceSteps()` selbst (activeTick-
Store/Defer aus RT-3a) wurde nicht angefasst; der Fix ist rein Main-seitig,
kein Lock/Alloc/Retain im Tick-Pfad.

**Tests:** `RT3bDeferredCleanupTests` (2: `stop()` kehrt über den Fail-Safe-
Pfad zurück, ohne die RT-Strukturen unter einem noch aktiven Tick
freizugeben; `play()` lehnt einen Start ab, solange ein Cleanup aussteht,
und startet normal, sobald er abgeschlossen ist). `RT3aStopQuiescenceTests.
stopBlocksUntilInFlightExternalTickExits` umgebaut: prüft jetzt den Zustand
direkt statt sich auf `stop()`s Rückkehr-Timing zu verlassen — robust
gegenüber der genauen Backstop-Dauer. TSan über RT-3b/RT-3a/RT-3/RT-2/RT-1a/
Pattern sauber (mehrfach wiederholt). Dabei zwei **vorbestehende**,
unabhängige TSan-Funde in `RT1aModeSwitchTests` behoben
(`liveSwingRepublishDuringPlayback`, `rapidModeToggleUnderPlayback`): beide
riefen `engine.stop()` direkt aus einem Nicht-Main-Testkontext auf, was mit
Main-seitiger Publish-Aktivität (Swing-Republish bzw. clockMode-Sink)
kollidieren kann — `activeTick` deckt nur den RT-/MIDI-Reader ab, nicht einen
zweiten Main-Schreiber. Beide Tests dispatchen `stop()` jetzt korrekt auf
Main. Voller Unit-Lauf: 382 passed, unverändert 5 bekannte rote Tests.

**Unverändert / bewusst außerhalb:** RT-4-Hot-Path-Audit, UI-/Usability-
Redesign, MIDIManager-/AudioClockSource-Redesign, PRNG/Random-Mode,
Preset-Format.

---

## [1.12.6] — 2026-07-14

### RT-3a — Stop-/External-Clock-Quieszenz (Korrektur zu RT-3, schließt Codex-Befund H2)

Codex-Rücklauf (Round `FOF-CX-2026-07-14-005`): RT-3 (v1.12.5, Commit
`5c0bb94`) war **nicht abgenommen** — Blocker H2. `stop()` riss Hazard-Pointer,
Bundle-Box-Referenzen und `trackRuntimes` bedingungslos ab. Das
Sicherheitsargument („`audioClock.stop()` hat synchron geblockt") gilt nur für
den **internen** Clock-Thread. Ein externer MIDI-Tick
(`tick(scheduledAt:)`, direkt aus `midi.onClockPulse` auf dem CoreMIDI-Read-
Thread, nicht über Main dispatcht) kann den `isPlayingRT`-Guard schon
passiert haben und noch in `advanceSteps()` laufen, während `stop()`
gleichzeitig auf Main den Hazard fremd löscht, die Bundle-Box dealloziert und
`trackRuntimes` leert → Use-after-free bzw. Data-Race auf dem externen Pfad.

**Quieszenz-Beweis statt Zeitannahme:** neues `activeTick`-Atomic
(`ManagedAtomic<Bool>`), das die **gesamte** `advanceSteps()`-Funktion umschließt
(Mailbox-Drain + Hazard-Fenster) — unabhängig vom internen oder externen
Clock-Pfad. `stop()` wartet per bounded Spin (`sched_yield()`, Backstop 2 s) auf
`activeTick == false`, bevor es Snapshot-Box/`trackRuntimes`/Mailbox anfasst.
`stop()` schreibt `hazardBundleRaw` nicht mehr selbst — nur der Reader löscht
seinen eigenen Hazard; nach bewiesener Quieszenz ist er ohnehin bereits 0
(DEBUG-`assert` prüft das).

**Geändert:**
- `advanceSteps()`: `activeTick.store(true, .releasing)` + `defer { … false }`
  als allererste Zeilen — läuft dank Swift-Defer-LIFO garantiert nach dem
  bestehenden Hazard-Clear.
- `stop()`: bounded Spin-Wait auf `activeTick`, kein `hazardBundleRaw.store(0)`
  mehr (nur DEBUG-Assert).
- DEBUG-Hooks `_rt3aPausePoint`, `_rt3aActiveTick`,
  `_rt3aDriveOneExternalTick(at:)`.

**RT-Pfad-Bestätigung:** 2 zusätzliche atomare Bool-Stores pro Tick, kein
Lock/Alloc/Retain — gleiche Kategorie wie der bestehende Hazard-Mechanismus.

**Tests:** `RT3aStopQuiescenceTests` (2: `stop()` blockt, solange ein
geparkter externer Tick aktiv ist — Snapshot-Box und `trackRuntimes` bleiben
währenddessen unangetastet; `stop()` kehrt ohne aktiven Tick praktisch sofort
zurück). Thread-Sanitizer über RT-3a/RT-3/RT-2/RT-1a/Pattern/Transport inkl.
des neuen, echten externen Stop-Races: sauber.

**Unverändert / bewusst außerhalb:** RT-4-Hot-Path-Audit, UI/Usability,
MIDIManager-/AudioClockSource-Redesign, PRNG/Random-Mode, Preset-Format,
`publishSnapshot()` und der bestehende Hazard-Mechanismus für Bundle-Boxen.
Die 5 bekannten roten Legacy-/RubberBand-Tests bleiben unverändert.

---

## [1.12.5] — 2026-07-14

### RT-3 — Snapshot-Lebensdauer formal garantiert (Hazard-Pointer)

Schließt Codex-Befund #2. Der Audio-Thread liest den Playback-Zustand lock-frei
über einen rohen Pointer auf eine `PlaybackBundleBox` und hält ihn über den
**ganzen Tick**. Die Lebensdauer sicherte bisher ein Triple-Slot-ARC-Fenster,
dessen Garantie rein **zeitlich** war („älteste Box frühestens nach ≥33 ms
frei"). Wird der Audio-Thread mitten im Tick preemptiert und publiziert der
Main-Thread in diesem Fenster ≥3-mal, konnte die gehaltene Box freigegeben
werden, während sie noch dereferenziert wird → Use-after-free.

**Formale Absicherung (harte Garantie):** Es gibt genau einen Audio-Leser
(`advanceSteps`). Er meldet die aktuell benutzte Box vor dem Dereferenzieren in
einem Hazard-Pointer (mit Re-Validierung gegen den publizierten Pointer) und
gibt sie am Tick-Ende frei. `publishSnapshot()` dealloziert eine Box nie,
solange der Hazard auf sie zeigt — sie wird höchstens einen Zyklus aufgeschoben.
Die Garantie ist damit preemptions-unabhängig statt zeitbasiert.

**Geändert:**
- Triple-Slot-Fenster (`bundleSlot0/1/2`) ersetzt durch `hazardBundleRaw`
  (Atomic) + `bundleCurrent`/`bundleDeferred` (max. eine aufgeschobene Box, da
  Single-Reader).
- `advanceSteps`: Announce + Re-Validate am Tick-Anfang, Hazard-Clear per `defer`.
  Audio-Kosten: 2 atomare Stores + 1 Re-Validate-Load pro Tick, kein Lock/Alloc/
  Retain.
- `publishSnapshot`/`stop`: aufgeschobene Freigabe bzw. Aufräumen.

**Verhalten:** unverändert. Publish-Aufrufstellen und -Timing bleiben gleich —
der Hazard-Pointer macht auch rapide Publish-Bursts sicher.

**Tests:** `RT3SnapshotLifetimeTests` (5: aufgeschobene Freigabe bei aktivem
Hazard via weak-Sonde; sofortige Freigabe ohne Hazard; Tick dereferenziert die
aktuelle Box und räumt den Hazard; rapide Publishes gegen den echten
AudioClock-Thread; stop()-Cleanup). Thread-Sanitizer über RT-3/RT-2/RT-1/
Pattern/Transport inkl. echtem Audio-Thread-Race: sauber.

**Unverändert / bewusst außerhalb:** Snapshot-Inhalt/D9-Immutabilität,
RT-2-Mailbox, Ring-Buffer/Display-Wakeup, MIDIManager, AudioClockSource, RNG,
Preset, UI. Das Koaleszieren-Alternativ aus Codex #2 wurde bewusst nicht
genommen (der Hazard-Pointer gibt eine harte Garantie, Koaleszieren nur eine
Wahrscheinlichkeitssenkung). Die 5 bekannten roten Legacy-/RubberBand-Tests
bleiben unverändert.

---

## [1.12.4] — 2026-07-14

### RT-2 — `trackRuntimes`-Ownership: Struktur-Mutation während Playback ist race-frei

Schließt Befund K1 (Code-Review 2026-07-13), den nächsten crashfähigen
Release-Blocker nach RT-1/RT-1a. Bisher fasste der Main-Thread das
`trackRuntimes`-Array beim Hinzufügen/Einfügen/Duplizieren/Wiederherstellen/
Entfernen von Tracks und beim quantisierten Patternwechsel direkt an —
während der Audio-Thread dasselbe Array in jedem Tick liest und fortschreibt.
Das konnte zu Use-after-free (Array-Reallokation unter dem Audio-Thread),
Index-Verschiebung (Cursor am falschen Track) und Snapshot-Mismatch führen.

**Owner-Regel (neu, code-durchgesetzt):** Ab `play()` ist der Audio-Thread
alleiniger Mutator von `trackRuntimes`. Main/UI schreibt es während Playback
nicht mehr direkt, sondern reicht Strukturänderungen als RT-sichere Commands
über eine lock-freie SPSC-Mailbox (`RuntimeCommandBuffer`) ein; der
Audio-Thread wendet sie am Tick-Anfang selbst an.

**Geändert:**
- Neue Datei `RuntimeCommandBuffer.swift` (lock-freier Main→Audio-SPSC-Ring,
  atomare Head/Tail-Indizes, `insert`/`remove`/`resetAll`).
- `advanceSteps` drained die Mailbox vor dem Snapshot-Read. `play()`/
  `startFromExternal()` reservieren die Runtime-Kapazität vor — die
  Anwendung im RT-Pfad ist so realloc- und allokationsfrei.
- Alle Struktur-Mutatoren und `applyPatternSwitch` reihen Commands ein statt
  `trackRuntimes` direkt zu mutieren.

**Verhalten:** unverändert. Worst Case beim Umbau ist ein Ein-Tick-Versatz
zwischen Snapshot und Runtime-Zahl — nie ein Crash, nie ein Cursor am
falschen Track; im Folgetick konsistent.

**Tests:** `RT2RuntimeOwnershipTests` (5: Add konsistent; Insert/Remove an
korrekter Position mit erhaltenen Nachbar-Cursorn; Patternwechsel baut
Runtimes konsistent neu auf; schnelle Strukturmutation unter laufender
interner Clock). Thread-Sanitizer über RT-2/RT-1/Pattern/Transport inkl.
echtem Audio-Thread-Race: sauber.

**Unverändert / bewusst außerhalb (siehe ROADMAP Phase 1):**
Triple-Slot-Lifetime (RT-3), Display-Wakeup/Ring-Buffer, MIDIManager,
AudioClockSource, RNG, UI, Preset-Format. Die 5 bekannten roten Legacy-/
RubberBand-Tests bleiben unverändert.

---

## [1.12.3] — 2026-07-14

### RT-1a — Atomare Modusumschaltung: Clock und Steps bleiben auf einer Pulsfolge

Folge-Slice zu RT-1 (Codex-Befund H1). Beim Clock-Moduswechsel konnte der
interne Sequencer einen Puls fortschreiten, den das externe Gerät nie
erhielt: Die Computed-Setter schrieben zuerst das `@Published`-Objekt und
erst danach den atomaren Spiegel. Der `$clockMode`-Sink startet die
AudioClock aber synchron im `willSet` — ein erster `clockTick` konnte so
`clockIsInternal` noch im alten Zustand sehen und `advanceSteps` ausführen,
während der ausgehende 0xF8-Puls verworfen wurde. Kein hörbares Verhalten
im stationären Betrieb; die Änderung schließt das Umschalt-Zeitfenster.

**Geändert:**
- Computed-Setter `isPlaying`, `clockMode`, `queuedPatternIndex` schreiben
  den atomaren Spiegel jetzt VOR dem `@Published`-Write
  (Producer-before-observer). Für `clockMode` ist die Reihenfolge zwingend.
- `clockTick` wertet den INT-Guard VOR `advanceSteps` aus: ein verspäteter
  Tap nach INT→EXT schreitet weder den Step fort noch sendet er MIDI.

**Tests:** `RT1aModeSwitchTests` (5 Tests: clockTick advanciert nur im
INT-Modus; verspäteter Tap nach EXT advanciert nicht; Atomic-Konsistenz
über beide Richtungen; Live-Swing-Republish während Playback, async).
Thread-Sanitizer über schnelle INT→EXT→INT-Wechsel unter Playback: sauber.

**Unverändert / bewusst außerhalb (siehe ROADMAP Phase 1):**
`trackRuntimes`-Ownership (K1 / RT-2), Triple-Slot-Lifetime (RT-3),
Ring-Buffer, MIDIManager, RNG, Display-Wakeup, UI, Preset-/Clock-Quelle.
Die 5 bekannten roten Legacy-/RubberBand-Tests bleiben unverändert.

---

## [1.12.2] — 2026-07-14

### RT-1 — Playback-State-Ownership: keine @Published-Reads mehr im Audio-Thread

Der Audio-/Clock-Thread las bisher `swing`, `clockMode`, `isPlaying` und
`queuedPatternIndex` direkt aus den `@Published`-Objekten — Cross-Thread-
Datenrennen. Diese Reads laufen jetzt über das atomar publizierte
`PlaybackStateBundle` bzw. dedizierte Atomics. Kein hörbares Verhalten
ändert sich; die Änderung schließt formale Races im Tick-Pfad.

**Geändert:**
- `PlaybackStateBundle` trägt neu `swing`; `advanceSteps` liest
  `bundle.swing`. Republish bei Swing-Änderung über neuen
  `presetEditorState.$swing`-Sink (koalesziert).
- Atomare Spiegel `queuedPatternAtomic` (Sentinel −1), `clockIsInternal`,
  `isPlayingRT` — geschrieben ausschließlich über die Computed-Setter,
  gelesen im Audio-/MIDI-Read-Thread (`advanceSteps`, `clockTick`,
  `tick`, `onClockPulse`, `onStop`, `startFromExternal`).
- Toter Zweig `if clockMode == .internal { midi.clock() }` in `tick()`
  entfernt (unerreichbar — `tick()` läuft nur im EXT-Pfad).

**Tests:** `RT1PlaybackStateOwnershipTests` (5 Tests: Bundle trägt
bpm/swing, Atomic-Spiegel für isPlaying/clockMode/queuedPatternIndex).
Thread-Sanitizer-Lauf über Transport-/Pattern-/RT-1-Tests: sauber.

**Unverändert / bewusst außerhalb (siehe ROADMAP Phase 1):**
`trackRuntimes`-Ownership (K1), Triple-Slot-Lifetime, Ring-Buffer,
MIDIManager, RNG im Hot-Path, UI, Preset-Format. Die 5 bekannten roten
Legacy-/RubberBand-Tests bleiben unverändert (Entscheidung offen,
ROADMAP Phase 0.2).

---

## [1.12.1] — 2026-04-18

### Track-Farben — UX-Korrektur: Farbwahl im Kontextmenü

Der farbige 6×6-Punkt im Track-Header ist als Klickziel zu klein und
verhielt sich bei CC-Tracks nicht zuverlässig. Die Farbwahl wandert
in das bestehende Track-Kontextmenü; der Header-Punkt bleibt reine
Anzeige.

**Geändert:**
- `TrackHeaderView`: Farbpunkt wieder als reine `Circle()`-Anzeige
  (kein Menu, kein Button). `TrackColorMenu`-Sub-View entfernt.
- `TrackRowView.trackContextMenu`: neuer Untermenü-Eintrag
  „Track Color" mit den 8 Paletteneinträgen, Checkmark auf der
  aktuellen Farbe. Funktioniert für Step- und CC-Tracks gleich,
  da das Kontextmenü bereits über `TrackSideHeaderView` für beide
  Lane-Typen am Spurkopf liegt.
- `Str.trackColorMenu` hinzugefügt (EN: „Track Color",
  DE: „Spurfarbe").

**Unverändert:** `TrackData.colorIndex`, `ModelCommand.setTrackColorIndex`,
`ModelWriter`, `VintageTheme.color(forTrack:)`,
`SequencerEngine.firstFreeColorIndex(in:)`, alle Tests — reiner UI-Umbau.

---

## [1.12.0] — 2026-04-18

### Track-Farben-Slice — Persistente, frei wählbare Track-Farbe

Die Track-Akzentfarbe (bisher rein aus dem Index abgeleitet, nicht persistent
und nicht änderbar) ist jetzt ein benutzersteuerbares, gespeichertes Attribut
des Tracks. Die Farbe ist Eigenschaft des Tracks; Lanes haben **keine** eigene
Farbe und erben die Track-Farbe ausschließlich per Parameter-Durchreich.

**Hinzugefügt:**
- `VintageTheme.color(forTrack:)` — einziger Resolver-Ort für
  `colorIndex → Color`, aufgerufen ausschließlich in `MainView`.
- `ModelCommand.setTrackColorIndex` + `ModelWriter`-Handler mit Undo/Redo.
- `TrackColorMenu` in `TrackHeaderView`: der vorhandene 6×6-Farbpunkt ist
  jetzt ein Menu-Trigger mit 8 Paletteneinträgen, Checkmark markiert die
  aktuelle Farbe; das Layout bleibt unverändert.
- `SequencerEngine.firstFreeColorIndex(in:)` — neue Tracks bekommen die
  kleinste freie Palettenfarbe statt `count % palette`; `addTrack` und
  `insertTrack` nutzen den Helfer.

**Geändert:**
- `MainView` reicht `accentColor: Color` (bereits aufgelöst) an
  `TrackRowView` durch — keine weitere Stelle löst den Index selbst auf.

**Tests:**
- `UndoRedoTests.setTrackColorIndexUndoRedo` — Undo/Redo-Symmetrie.
- `UndoRedoTests.addTrackPicksSmallestFreeColorSlot` — Slot-Allokation
  nach Löschungen deterministisch kleinster freier Index.
- `TrackCodableTests.roundtrip` — `colorIndex` überlebt JSON-Roundtrip.

**Preset-Format:**
- `colorIndex` ist seit v1.9.1 Bestandteil von `TrackData` (Codable);
  kein Format-Bruch, keine Migration nötig.

---

## [1.11.0] — 2026-04-18

### Step-Lane-Purify P3 — Codable-Altlasten aus dem Modell entfernt

Abschluss der Step-Lane-Purify-Serie. **Preset-Format-Änderung (vorwärts
bereinigt, rückwärtstolerant).** Alte Presets laden weiterhin fehlerfrei —
die entfernten Keys werden beim Decodieren stillschweigend ignoriert.

**Removed (Modell):**
- `Step.cc1Value`, `Step.cc2Value` (Felder + `CodingKeys` + Encode/Decode).
- `TrackData.cc1Number`, `cc2Number`, `cc1Label`, `cc2Label`,
  `cc1IsMuted`, `cc2IsMuted` (Felder + `CodingKeys` + Encode/Decode).
- Zugehörige Propagation in `TrackData.freshCopy()` und
  `clampToValidRanges()`.

**Removed (Tests):**
- `PresetIOTests.roundtrip()` — direkte Property-Zugriffe auf die
  entfernten Felder (`cc1Number`, `cc2Number`, `cc1Label`, `cc2Label`,
  `cc1IsMuted`, `cc2IsMuted`, `step.cc1Value`, `step.cc2Value`).
- `PresetIOTests.outOfRangeValuesAreClamped()` +
  `validValuesAreUnchangedByClamp()` — `cc1Number`/`cc2Number`-Zweige
  entfernt.

**Geändert (Tests, Scope-Creep aus P2):**
- `MockAdvanceRuntimeSource.TrackSnapshot.forTest` — Aufruf an die
  aktuelle `LaneSnapshot`-API angepasst (`payload: .step(steps:)` statt
  veralteter `steps:`/`stepCount:`-Flachform aus der Zeit vor Lane
  Slice 6) und die vier Legacy-CC-Argumente an `TrackSnapshot(...)`
  (seit P2 nicht mehr vorhanden) entfernt. Das Test-Target war seit
  P2 (bzw. teilweise seit Lane Slice 6) nicht mehr kompilierfähig —
  wurde mit P3 zusammen reaktiviert, damit `xcodebuild test`
  wieder läuft.

**Bewusst beibehalten (Backward-Compat):**
- JSON-Fixture-Strings in `PresetIOTests` und `WorkflowEngineTests`,
  die die Legacy-Keys `cc1Number`/`cc2Number`/… enthalten, bleiben
  unverändert. Da Swifts `KeyedDecodingContainer` unbekannte Keys
  default-mäßig ignoriert, laden diese Fixtures weiterhin fehlerfrei
  — und dokumentieren genau diese Rückwärtstoleranz.

**Explizit nicht Teil von P3 (eigene UX-Slice):**
- `CCRowView`-Speaker-Symbol (Lane-scoped Mute-Toggle auf
  `lane.ccIsMuted`). Bleibt bewusst unangetastet — redundant zur
  Track-Mute-Schaltfläche im 1-Track-1-Lane-Modell, semantisch aber
  nicht deckungsgleich (Lane-Scope vs. Track-Scope). Entscheidung
  über Entfernung/Umbenennung gehört in eine saubere UX-Slice, nicht
  in einen Codable-Purify.

**Preset-Kompatibilität:**
- Neue Writes enthalten die entfernten Keys nicht mehr.
- Alte Reads funktionieren unverändert (unbekannte Keys werden
  ignoriert, keine Migration nötig).

**Version:** 1.10.1 → 1.11.0 (MINOR — Preset-Format entwickelt sich,
bleibt aber rückwärtskompatibel).

---

## [1.10.1] — 2026-04-18

### Step-Lane-Purify P2 — Abbau toter Read-/Command-/UI-Pfade

Rein interne Bereinigung. **Keine Verhaltens- oder Preset-Format-Änderung.**
Entfernt werden ausschließlich Pfade, die nach P1 bereits wirkungslos waren.

**Removed (Runtime / Snapshot):**
- `TrackSnapshot.cc1Number`, `cc2Number`, `cc1IsMuted`, `cc2IsMuted`
  (aus `PlaybackSnapshot.swift`).
- Entsprechende Argumentübergabe in `SequencerEngine.buildPatternSnapshot()`.

**Removed (Command-Schicht):**
- `ModelCommand.setCC1Muted`, `ModelCommand.setCC2Muted`
  (inklusive `undoActionName`-Einträge).
- Zugehörige Handler in `ModelWriter.apply(_:undoManager:)`.

**Removed (ViewModel):**
- `TrackViewModel.cc1IsMuted`, `cc2IsMuted`
- `TrackViewModel.cc1Label`, `cc2Label`
- `TrackViewModel.cc1Number`, `cc2Number`

**Removed (UI):**
- `SettingsView` → „CC ASSIGNMENTS (per track)"-Sektion vollständig
  entfernt inkl. privatem `TrackCCRow` (Labels + Stepper auf
  `track.cc1Number`/`cc2Number`). Die Bedienelemente hatten seit P1
  keine Wirkung mehr.
- Datei `Views/CCLabelRowView.swift` gelöscht (seit P1 ohne Caller).
- Veralteter Kommentarverweis in `TrackRowView.swift` entfernt.

**Bewusst nicht entfernt (bleibt für P3 — Codable-Purify):**
- `Step.cc1Value`, `Step.cc2Value` (Modellfelder + Codable-Keys).
- `TrackData.cc1Number/cc2Number/cc1Label/cc2Label/cc1IsMuted/cc2IsMuted`
  (Modellfelder + Codable-Keys).
- `PresetIOTests`-Pfade, die genau diese Felder prüfen.

**Preset-Kompatibilität:** unverändert. Das On-Disk-Format ist
bitgleich zu v1.10.0 — alle bestehenden Presets laden und speichern
ohne Migration.

**Version:** 1.10.0 → 1.10.1 (PATCH, reine interne Bereinigung ohne
funktionale Änderung).

---

## [1.10.0] — 2026-04-18

### Step-Lane-Purify P1 — Per-Step-CC aus Step-Lanes entfernt

**Breaking change im Produktverhalten.** Step-Lanes (`LaneKind.step`)
sind ab dieser Version reine Noten-/Step-Lanes. Die bisherige
Möglichkeit, pro Step zwei CC-Werte (CC1/CC2) einzuzeichnen und
mitzusenden, wurde ersatzlos entfernt.

**Vorgesehener Ersatzpfad:** CC-Verläufe werden ausschließlich über
eigene CC-Lanes (`LaneKind.cc`) modelliert. Diese stehen seit 1.8.0
zur Verfügung und sind jetzt der einzige CC-Pfad.

**Nutzerseitig sichtbar:**
- Step-Lanes senden keine CCs mehr — auch nicht aus Presets, die
  noch Per-Step-CC-Daten enthalten. Die Daten werden geladen, aber
  nicht mehr interpretiert (tote Altlast, Entfernung in P2 geplant).
- Die zwei CC-Knob-Reihen rechts unter der Step-Lane sind entfernt.
- Die zwei CC-Label-/Mute-Reihen links unter dem Track-Header sind
  entfernt.
- Der Expand/Collapse-Chevron an der rechten Track-Seite ist entfernt
  (es gibt nichts mehr zum Expanden).
- Im Step-Editor (`StepDetailView`) sind die CC1/CC2-Knobs entfernt.
- „Randomize" erzeugt keine zufälligen CC-Werte mehr in Step-Lanes.

**Code / Technik:**
- `SequencerEngine.advanceSteps()`: Per-Step-CC-MIDI-Emission im
  Step-Zweig entfernt. Der CC-Lane-Zweig ist unverändert.
- `SequencerEngine.buildPatternSnapshot()`: befüllt die Step-CC-
  Felder nicht mehr.
- `PlaybackSnapshot.swift`: `StepSnapshot.cc1Value` / `cc2Value`
  entfernt. RT-Snapshot ist jetzt strukturell frei von Step-CC.
- `SequencerEngine+MIDILearn.swift`: `randomize()` setzt keine
  Step-CC-Werte mehr.
- Views entfernt: `TrackCCKnobSectionView.swift`, `CCRowView.swift`
  (enthielt `CCKnobRowView`), `TrackCCSectionView.swift`.
- `TrackRowView`, `TrackSideHeaderView`, `LaneBodyView`, `StepGridView`:
  `cc1DrawMode` / `cc2DrawMode` Bindings + CC-Sektionen entfernt.
- Tests: `StepSnapshot.testDefault` ohne CC-Felder;
  `PresetIOTests` bleibt unverändert (verifiziert weiterhin
  Codable-Round-Trip der noch erhaltenen Step-CC-Datenfelder).

**Bewusst NICHT in P1 enthalten:**
- `Step.cc1Value` / `cc2Value` bleiben im Modell und Codable → keine
  Preset-Formatänderung. Altpresets laden ohne Throw.
- `TrackData.cc1Number/Label/IsMuted`, `cc2*` bleiben auf dem
  Container.
- `TrackSnapshot.cc1Number/cc2Number/cc1IsMuted/cc2IsMuted` bleiben.
- `LaneData.ccValues/ccNumber/ccLabel/ccIsMuted` bleiben (Slice-6-
  Übergangsform).
- `ModelCommand.setCC1Muted` / `.setCC2Muted` und zugehörige Writer-
  Pfade bleiben.
- `CCLabelRowView.swift` **bleibt**, ist nach P1 aber ungenutzt.

Der Abbau dieser toten Datenschicht erfolgt planmäßig in P2/P3.

---

## [1.9.1] — 2026-04-18

### Slice A — Persistente Trackfarbe + monotone Tracknamen

Bugfamilie „Position statt Identität" behoben: Trackfarben und
Track-Namen hingen bisher an der Array-Position und wanderten beim
Löschen/Einfügen anderer Tracks. Beide Größen sind jetzt an die
Track-Identität gebunden.

- **`Models/TrackData.swift`**: neues persistentes Feld
  `colorIndex: Int`. Wird beim Erzeugen eines Tracks gesetzt und
  bleibt über Löschen/Einfügen anderer Tracks stabil. Codable
  rückwärtskompatibel: fehlt das Feld in Legacy-Presets, wird
  Sentinel `-1` dekodiert und im Pattern-Decoder positionsbasiert
  nachgepatcht.
- **`Models/Pattern.swift`**: neuer monotoner Zähler
  `nextTrackOrdinal: Int`. Wird bei jeder Track-Erzeugung gelesen
  und inkrementiert. Keine `count+1`-Ableitung mehr → keine
  Namenskollisionen nach Löschungen. Codable: Legacy-Default
  `max(maxExtractedOrdinal, tracks.count) + 1`.
- **`Engine/SequencerEngine.swift`** — `addTrack` / `insertTrack`:
  nutzen `pattern.nextTrackOrdinal` für den Namen und
  `pattern.tracks.count % palette` für `colorIndex`.
- **`Views/MainView.swift`**: `accentColor` liest jetzt
  `td.colorIndex` statt des laufenden `idx`.
- **`freshCopy()`**: übernimmt `colorIndex` — der Duplikat-Track
  behält bewusst die Farbe des Originals (visuelle Gruppierung).
- **Scope-Fence eingehalten**: Mute-Pfade unberührt. Solo, Theme,
  Lane-Farben, Preset-Format (strukturell), Undo/Redo,
  `ModelWriter`, `ModelCommand` und Views jenseits von MainView
  nicht angetastet.

---

## [1.9.0] — 2026-04-18

### Lane Slice 6 — Snapshot-Payload als discriminated union

Typsichere Umstellung der RT-Boundary. Kein UI-Impact, kein Preset-
Impact, keine Undo-/Redo-Änderung, kein Umbau von `LaneData`,
`ModelCommand`, `ModelWriter` oder Views. Die pragmatische Payload-
Mischform auf `LaneData` bleibt bewusst bestehen — sie ist nicht mehr
auf den Audio-Thread durchgereicht.

- **`Engine/PlaybackSnapshot.swift`**: neuer Enum
  `LaneSnapshotPayload` mit Cases `.step(steps:)` und
  `.cc(values:number:isMuted:)`. `LaneSnapshot` schlank umgebaut:
  trägt nur noch `kind`, `stepCount`, `direction`, `pulsesPerStep`,
  `payload`. Flache Sentinel-Felder (`steps`, `ccValues`, `ccNumber`,
  `ccIsMuted`) entfernt. D9-Immutabilität strukturell erhalten — alle
  assoziierten Werte sind Werttypen mit `let`-Semantik.
- **`Engine/SequencerEngine.swift`** — `buildPatternSnapshot()`: beide
  Kind-Cases konstruieren jetzt das passende `payload`. Clamp-Logik
  unverändert.
- **`Engine/SequencerEngine.swift`** — `advanceSteps()`: switcht auf
  `trackSnap.lane.payload`. CC-Zweig liest CC-Werte direkt aus dem
  Case-Binding; Sentinel-Guards gegen leere `ccValues`/`steps`-Arrays
  entfallen. Step-Zweig strukturell unverändert — nur ein
  `guard case let .step(laneSteps) = …`-Auspack-Einstieg, restlicher
  Step-Pfad 1:1 wie vorher.
- **`LaneSnapshot.kind`** bleibt bewusst erhalten als schneller
  Diskriminator für Nicht-Hot-Path-Code (Display/Logging).
- **`VERSION`**: 1.8.2 → 1.9.0 (MINOR — strukturelle RT-Boundary-Änderung,
  auch wenn nach außen unsichtbar).

---

## [1.8.2] — 2026-04-18

### CC-Lane Slice 1.2 — Kurven-Visual-Refinement

Rein visuelle Nachschärfung der CC-Kurve. Kein Funktionsumfang, kein
Datenmodell, kein Draw-/Knob-/Undo-Verhalten geändert.

- **`Views/CCLaneBodyView.swift`**: `curveCanvas` verankert Kurven-
  Geometrie jetzt an Slot-KANTEN statt an Knob-Mitten.
  - Erste Stützstelle beginnt am linken Rand des ersten Slots, letzte
    endet am rechten Rand des letzten Slots — Kurve läuft sauber über
    die gesamte Lane-Breite.
  - Marker pro Step sind jetzt kurze waagerechte Linien auf dem
    Wertniveau (Slot-Innenbreite, lineWidth 2) statt isolierter Punkte.
  - Übergänge zwischen Slots = dünne Diagonalen von Slot-Ende zu
    Slot-Anfang (lineWidth 1, leicht transparent).
  - Flächen-Fill als step-hold-Shape mit Gap-Überbrückung auf gleichem
    Niveau + vertikalem Sprung auf den nächsten Wert.

---

## [1.8.1] — 2026-04-18

### CC-Lane Slice 1.1 — UI-Refinement (Geometrie-Angleichung)

Nachschärfung der CC-Lane-UI. Kein neues Verhalten, keine Modell-/Audio-/
Snapshot-Änderungen, keine neuen Editier-Tools und keine CC-Funktionen —
rein visuelle und geometrische Angleichung an die Step-Lane, damit
CC- und Step-Lanes sich bei Scrolling, Pinch-Zoom, Ratio- und
Step-Count-Änderungen gleich anfühlen.

- **`Views/CCLaneBodyView.swift`**: Geometrie spiegelt jetzt
  `StepGridView`:
  - Outer `HStack { GeometryReader { ZStack … }.clipped(); StretchHandleView }`.
  - Horizontales Scrolling über `scrollState.hScrollOffset` — CC- und
    Step-Lanes teilen exakt dasselbe Scroll-Verhalten.
  - `CornerHandlesView` liegt INNERHALB der gescrollten Knob-Row nach
    dem letzten Knob. Die Handles sitzen am realen Content-Edge und
    bewegen sich mit Scroll und Step-Count-Drag.
  - `StretchHandleView` (80 pt) liegt wie in Step-Lane außerhalb des
    Scroll-Bereichs, stabil am rechten Fenster­rand.
  - `StepBeatLinesView` als Hintergrund wiederverwendet — Raster,
    Ratio und rhythmische Struktur sind in der CC-Lane sichtbar.
  - Playback-Highlight ist pro Zelle als kleine LED oberhalb des Knobs
    realisiert (`amberBright` + Glow, identisches Muster zu
    `StepButtonView`). Das frühere springende Rechteck-Overlay
    entfällt.
- **`Views/StepGridView.swift`**: `StepBeatLinesView` von `private` auf
  internal-`struct` angehoben. Kein Verhalten geändert; nur Sichtbarkeit
  für die Wiederverwendung in `CCLaneBodyView`.
- **`VERSION`**: 1.8.0 → 1.8.1.

---

## [1.8.0] — 2026-04-17

### CC-Lane Slice 1 — Erster echter zweiter Lane-Typ

Erste Extraktion des CC-Subsystems in einen eigenständigen Lane-Typ
`LaneKind.cc`. CC-Lanes sind vollwertige Tracks mit eigener MIDI-Channel,
Playback-Richtung, Step-Anzahl, Ratio und einer Knob-Reihe pro Step für
eine einzelne CC-Controller-Nummer. Vertikaler Durchstich durch Model,
Snapshot, RT-Pfad, ModelWriter und UI.

- **`Models/LaneKind.swift`**: `.cc`-Case ergänzt.
- **`Models/LaneData.swift`**: CC-Payload-Felder (`ccValues`, `ccNumber`,
  `ccLabel`, `ccIsMuted`) in `LaneData` ergänzt — als **pragmatische
  Übergangsform** kind-abhängig befüllt. Strict-Codable kind-geschaltet;
  kein `decodeIfPresent`-Fallback.
- **`Engine/PlaybackSnapshot.swift`**: `LaneSnapshot` trägt zusätzlich
  `ccValues`, `ccNumber`, `ccIsMuted` — alle `let`, D9 bleibt gewahrt.
- **`Engine/SequencerEngine.swift`**:
  - `buildPatternSnapshot()` kind-geschaltet (Exhaustiveness-Anker).
  - `advanceSteps()` kind-geschaltet: `.cc` sendet genau einen
    `midi.cc(...)` pro aktivem Step.
  - `addTrack(kind:)` / `insertTrack(after:, kind:)` erhalten
    `LaneKind`-Parameter (Default `.step`).
- **`Engine/ModelCommand.swift`** / **`ModelWriter.swift`**: fünf neue
  CC-Lane-Commands; Undo an den Stellen registriert, an denen Step-
  Lanes Undo haben, Mute ohne Undo (konsistent zu CC1/CC2).
- **`Engine/InteractionController.swift`**: `requireStepLane(_:)` auf
  `beginPitchDrag` + `beginStepSwap` beschränkt — die vier lane-
  neutralen Corner-Handle-Einstiege lassen den Guard fallen.
- **`Views/CCLaneBodyView.swift`** (neu): Knob-Reihe pro Step, Canvas-
  Kurve (abschaltbar), Draw-Overlay mit Interpolation, Playback-
  Cursor, `CornerHandlesView`.
- **`Views/CCLaneHeaderView.swift`** (neu): linker Spurkopf für CC-Lanes.
- **`Views/TrackSideHeaderView.swift`** (neu): Dispatch-Shell der
  linken Spalte (vierter Exhaustiveness-Anker auf der UI-Seite).
- **`Views/LaneBodyView.swift`**: `.cc`-Case ergänzt.
- **`Views/TrackRowView.swift`**: nutzt `TrackSideHeaderView`;
  Expand-Chevron nur bei `.step`-Lanes; Kontext-menü „Insert Track
  Below" als Untermenü Step/CC.
- **`Views/MainView.swift`**: Plus-Button zur Menü-Auswahl Step/CC.
- **`Str.swift`**: `addStepTrack`, `addCCTrack`, `ccNumberLabel`,
  `undoCCLaneDraw`, `undoCCLaneRandomize`, `undoCCLaneReset`.
- **`VERSION`** / **`MARKETING_VERSION`** (Debug + Release):
  1.7.0 → 1.8.0.

### Nicht enthalten (bewusst)

- Keine Enum-Payload-Migration — Payload bleibt pragmatisch
  kind-abhängig auf einer gemeinsamen `LaneData`.
- Kein Legacy-Fallback für Presets ohne `kind`-Feld.
- Keine Horizontal-Scroll-Kopplung von CC-Lane mit `StepGridView`.
- Kein dedizierter Drag-Undo-Punkt für Knob-Drag — Live-Writes ohne
  Undo; Reset/Randomize/Draw liefern Undo.
- Keine Umstellung der Track-internen CC1/CC2-Reihen auf Step-Lanes.

---

## [1.7.0] — 2026-04-17

### Lane Slice 5 — Interaktions-Dispatch `requireStepLane(_:)`

Fünfter Schritt der Lane-Migration: `LaneKind` wirkt jetzt auch strukturell
in der Interaktionsschicht. `InteractionController` hält einen privaten
Helper `requireStepLane(_:)` mit `switch lane.kind { case .step: break }`.
Jeder step-lane-spezifische `begin*`-Einstieg ruft ihn auf und bildet damit
den dritten Exhaustiveness-Anker (nach `buildPatternSnapshot()` auf der
Daten-Seite und `LaneBodyView` auf der UI-Seite).

- **`Engine/InteractionController.swift`**: privater Helper
  `requireStepLane(_ lane: LaneData)` ergänzt. Aufruf in sechs
  Session-Öffnern, jeweils unmittelbar nach dem modalen
  `guard _session == nil else { return }`:
  `beginHandleDrag`, `beginRatioDrag`, `beginPitchDrag`, `beginStepSwap`,
  `beginStretchRatioDrag`, `beginStretchCountDrag`. Gruppiert unter neuem
  MARK-Header „Step-Lane Sessions (Lane Slice 5)". Keine Verhaltens-
  änderung — der Switch trifft heute ausschließlich `.step`.
- **`VERSION`** / **`MARKETING_VERSION`** (App-Target Debug + Release):
  1.6.0 → 1.7.0. GUI-Versionsanzeige synchronisiert über
  `CFBundleShortVersionString` automatisch.
- **`ENGINEERING.md`**: Abschnitt „Interaktions-Dispatch (ab Lane Slice 5,
  v1.7.0)" im Lane-Modell-Kapitel ergänzt; Nicht-Ziele-Liste um
  Slice-5-Abgrenzungen erweitert.
- **`PROJECT_LOG.md`**: Phase, Versionshistorie und Aufgabenliste auf
  Slice 5 / v1.7.0 aktualisiert.

### Nicht enthalten (bewusst)

- Kein Guard in Update-/Commit-/Cancel-Pfaden — das modale Modell
  garantiert, dass eine Session nur fortgesetzt wird, wenn sie zuvor
  erfolgreich geöffnet wurde.
- Kein Guard für `beginRubberBand` — Rubber-Band ist lane-kind-agnostisch
  (reine Selektionsgeometrie).
- Keine Umbenennungen, keine Signaturänderungen, keine neuen LaneKind-Fälle,
  keine Änderungen an View-, Model- oder Command-Schicht.

---

## [1.6.0] — 2026-04-17

### Lane Slice 4 — View-Shell `LaneBodyView` mit lane-kind-Dispatch

Vierter Schritt der Lane-Migration: `LaneKind` wirkt zum ersten Mal strukturell
in der View-Schicht. Eine dünne View-Shell trennt den lane-kind-neutralen
Track-Rahmen (Header, CC-Panels, Expand-Button, Selection-Toolbar) vom
lane-kind-abhängigen Body. Damit sitzt der zweite Exhaustiveness-Anker nach
`buildPatternSnapshot()` nun auf der UI-Seite.

- **`Views/LaneBodyView.swift`** (neu): View-Shell mit exakt einem
  `switch track.lane.kind`; Case `.step` rendert `StepGridView`. Kein
  `default`, kein `AnyView`, kein eigener State, keine Gesten —
  Pass-Through-Parameter identisch zu `StepGridView`.
- **`Views/TrackRowView.swift`**: der einzige direkte `StepGridView(...)`-
  Aufruf ersetzt durch `LaneBodyView(...)`. Kommentar an der Call-Site auf
  Slice 4 aktualisiert. Kein Signatur- oder Umbau-Change.
- **`MARKETING_VERSION`** (App-Target Debug + Release): 1.5.0 → 1.6.0.
  GUI-Versionsanzeige synchronisiert über `CFBundleShortVersionString`
  automatisch.
- **`ENGINEERING.md`**: Abschnitt „UI-Dispatch (ab Lane Slice 4, v1.6.0)" im
  Lane-Modell-Kapitel ergänzt; Nicht-Ziele-Liste um Slice-4-Abgrenzungen
  erweitert.

Rein strukturell: keine Verhaltensänderung, keine UI-Änderung, keine
Performance-Auswirkung, keine angefassten Tests. Bewusst nicht Teil dieses
Slices: zweiter `LaneKind`-Case, Interaction-Shell, `LaneViewModel`,
Umbau/Umbenennung von `StepGridView`, Command-/Writer-Änderungen.

---

## [1.5.0] — 2026-04-17

### Lane Slice 3 — Lane-Typ-Enum (`LaneKind`) eingeführt

Dritter Schritt der Lane-Migration: das Lane-Modell bekommt einen expliziten
Typ-Diskriminator. Heute existiert genau ein Case (`.step`) — der Enum ist
dennoch bereits eingeführt, damit das Persistenzschema gesperrt ist und
künftige Lane-Typen mechanisch an allen Exhaustiveness-Stellen vom Compiler
markiert werden, statt sich in Default-Zweigen zu verstecken. Rein strukturell:
null Verhaltensänderung, null UI-Änderung, null Performance-Impact.

- **`Models/LaneKind.swift`** (neu): `enum LaneKind: String, Codable, Sendable`
  mit genau einem Case `.step`.
- **`Models/LaneData.swift`**: `let kind: LaneKind` als Pflichtfeld; `init`
  mit Default `.step`; JSON kodiert `kind` immer, dekodiert mit `decode` (nicht
  `decodeIfPresent`) — **kein Legacy-Fallback**. Preset-Dateien aus v1.4.0 und
  älter schlagen bewusst sauber fehl und werden bei Bedarf manuell konvertiert.
- **`Engine/PlaybackSnapshot.swift`**: `LaneSnapshot.kind: LaneKind` als
  Diskriminator im RT-Pfad; `let`, `Sendable`, D9-konform.
- **`Engine/SequencerEngine.swift`**: `buildPatternSnapshot()` enthält den
  einzigen Exhaustiveness-Anker (`switch lane.kind`) — ohne `default`. Baut den
  Step-Snapshot im `.step`-Case; `advanceSteps(tickTime:)` bleibt bewusst
  step-only, die Weiche sitzt im Publish-Pfad, nicht im Hot-Path.
- **`Models/TrackData.swift`**: `freshCopy()` übernimmt `lane.kind`.
- **`VintageSequencerTests/MockAdvanceRuntimeSource.swift`**: `LaneSnapshot`-
  Test-Fabrik um `kind: .step` ergänzt.
- **`MARKETING_VERSION`** (App-Target Debug + Release): 1.4.0 → 1.5.0. GUI-
  Versionsanzeige synchronisiert über `CFBundleShortVersionString` automatisch.
- **`ENGINEERING.md`**: Abschnitt „Lane-Typisierung (ab Slice 3)" ergänzt;
  Nicht-Ziele um explizite Einträge erweitert.

Bewusst nicht Teil dieses Slices: kein JSON-Migrationspfad, keine View-
Änderungen, kein `InteractionController`-Touch, keine ModelCommand-Umbenennung,
keine Varianten-Aufspaltung von `LaneSnapshot`.

---

## [1.4.0] — 2026-04-17

### Lane Slice 2 — View-Layer auf `track.lane.*` umgestellt

Zweiter Schritt der Lane-Migration: die View-Schicht greift jetzt lane-explizit
auf Sequenzfelder zu. Die fünf Komfort-Forwardings auf `TrackViewModel`
(`steps`, `stepCount`, `direction`, `stepLengthNumerator`, `stepLengthDenominator`)
sind ersatzlos entfernt — Views lesen diese Felder ausschließlich über
`track.lane.xxx`.

- **`Models/TrackViewModel.swift`**: die fünf Lane-Forwardings entfernt.
  Container-Forwardings (`name`, `midiChannel`, `isMuted`, `isSolo`,
  `timingOffset`, `scaleRoot`, `scaleIndex`, `cc1/cc2`-Felder) und der Accessor
  `lane: LaneData` bleiben unverändert; Doku-Kommentar nachgezogen.
- **Views (10 Dateien)** auf `track.lane.*` umgestellt:
  `TrackHeaderView`, `TrackCCKnobSectionView`, `TrackCCSectionView`,
  `StepGridView`, `StepButtonView`, `StepDetailView`, `StepSelectionToolbar`,
  `StretchHandleView`, `CornerHandlesView`, `CCRowView`.
- **`MARKETING_VERSION`** (App-Target Debug + Release in
  `FIRSTofFIFTH.xcodeproj/project.pbxproj`): 1.1.2 → 1.4.0. Die GUI-Versions­anzeige
  (`VintageTheme.appVersion` liest `CFBundleShortVersionString`) synchronisiert
  damit automatisch.
- **`ENGINEERING.md`**: Hinweis ergänzt, dass `track.lane` die kanonische
  Zugriffsform für Sequenzdaten in Views ist.

Keine Semantik- oder Verhaltensänderung: reine Mechanik-Umstellung, keine
Init-Signaturen angefasst, keine Commands oder Mutations-Pfade berührt.

---

## [1.3.1] — 2026-04-17

### Bugfix — Redo-Pfad: symmetrische Undo-Registrierung

Redo war systemweit nie operativ: Undo-Closures stellten den alten Zustand
wieder her, registrierten aber kein Counter-Undo. Der `NSUndoManager` baut
seinen Redo-Stack jedoch ausschließlich dadurch auf, dass eine laufende
Undo-Operation erneut `registerUndo` aufruft (Cocoa leitet diese Registrierung
bei `isUndoing == true` automatisch in den Redo-Stack um).

- **`Engine/ModelWriter.swift`** (neu): Hilfsfunktion `registerReversibleUndo`
  auf Dateiebene — registriert eine Undo-Closure, die sich bei ihrem Aufruf
  mit getauschtem `forward`/`backward` selbst erneut registriert und so einen
  vollständigen Undo/Redo-Zyklus aufbaut.
- **`Engine/ModelWriter.swift`**: Die Cases `.setStepCount`, `.setRatio`,
  `.setPitchNotes`, `.setSteps`, `.setName` auf die neue Hilfsfunktion
  umgestellt.
- **`Views/TrackHeaderView.swift`**: RND/CLR erfassen den Post-Mutation-Zustand
  (`new`) nach der Aktion und registrieren zustandsbasiert — damit Redo nach
  RND exakt den zuvor erzeugten Random-Zustand wiederherstellt statt neu zu
  würfeln.
- **`Views/MainView.swift`**, **`Views/TrackRowView.swift`**:
  Add-/Insert-/Duplicate-/Delete-Track ebenfalls zustandsbasiert (via
  `snapshotTracks`/`restoreTracks`) über die neue Hilfsfunktion registriert.

### Unverändert (bewusst nicht undo-fähig, bleibt auch nicht redo-fähig)

`.setDirection`, `.setMuted`, `.setSolo`, `.setMIDIChannel`,
`.setTimingOffset`, `.setScaleRoot`, `.setScaleIndex`, `.setCC1Muted`,
`.setCC2Muted`. Dieser Slice erweitert die Undo-Menge nicht.

---

## [1.3.0] — 2026-04-17

### Architektur — Lane-Modell v1 (TrackData/LaneData-Split)

Struktureller Umbau: `TrackData` wird zum reinen Container; der Sequenzkern
zieht in eine neue `LaneData`-Klasse um. Verbindliche 1:1-Beziehung.

- **`Models/LaneData.swift`** (neu):
  Trägt `steps`, `stepCount`, `direction`, `stepLengthNumerator/Denominator`.
  Eigenes `changed`-Subject für Sequenz-Mutations-Signale.

- **`Models/TrackData.swift`**:
  Beibehaltene Container-Felder: `name`, `midiChannel`, `isMuted`, `isSolo`,
  `timingOffset`, `scaleRoot/Index`, `cc1/cc2`-Routing, `isExpanded`.
  Neues Feld: `let lane: LaneData`.

- **`Models/TrackViewModel.swift`**:
  Zwei Subscriptions (`dataSub` + `laneSub`) — Views sehen einen einheitlichen
  Invalidierungsstrom unabhängig davon, ob Container- oder Sequenzfeld mutiert.
  Sequence-Forwarding (`steps`, `stepCount`, …) delegiert auf `data.lane.*`.

- **`Engine/PlaybackSnapshot.swift`**:
  Neuer `LaneSnapshot`-Typ. `TrackSnapshot` hält `lane: LaneSnapshot` statt
  Sequenz-Felder direkt.

- **`Engine/ModelWriter.swift`**:
  Sequence-Cases (`.setSteps`, `.setStepCount`, `.setRatio`, `.setPitchNotes`,
  `.setDirection`) schreiben auf `td.lane`; Container-Cases bleiben auf `td`.

- **Engine / IC / Views**: Alle direkten Sequenz-Zugriffe auf `td.lane.*`
  migriert. IC, MIDILearn, Randomize, Paste vollständig umgezogen.

- **Vor-Lane-Stabilisierungsslices** (1–5) in dieser Version enthalten:
  Track-Identity/vmCache, NotesStore async, Snapshot-Coalescing,
  MIDI-RT-Verifikation, Mutations-Invariante dokumentiert.

---

## [1.2.1] — 2026-04-17

### Feature — Notizfunktion

- **Quick Capture** (`pencil.circle`-Button in der Toolbar):
  Schnelle Eingabe von Notizen, Ideen und Bug-Reports als Popover.
  Typ-Auswahl (NOTE / IDEA / BUG), ⌘↩ speichert und leert das Feld.
  Popover bleibt offen für mehrere Einträge hintereinander.

- **Notes Reader** (`note.text`-Button mit Badge in der Toolbar):
  Separates Sheet mit Zwei-Panel-Layout (Liste + Editor).
  Alle Einträge sichtbar, bearbeitbar und löschbar.
  Badge zeigt Anzahl vorhandener Einträge.

- **NotesStore** (`Notes/NotesStore.swift`):
  Vollständig von SequencerEngine entkoppelt.
  Speichert JSON-Datei unter `~/Library/Application Support/FIRSTofFIFTH/notes.json`.
  Atomares Schreiben nach jeder Mutation.

- **NoteEntry** (`Notes/NoteEntry.swift`):
  Datenmodell mit `id`, `createdAt`, `updatedAt`, `kind`, `text`.

- Debug-Panels nach links gerückt (`.padding(.trailing, 60)`) —
  überdecken nicht mehr den Notiz-Bereich.

---

## [1.2.0] — 2026-04-17

### Architektur — Slice G: TrackData / TrackViewModel Split

- **`Track` aufgeteilt in `TrackData` + `TrackViewModel`** (Pre-Lane-Umbau).
  `TrackData` ist ein reines Datenmodell (`Codable`, kein `ObservableObject`),
  `TrackViewModel` ist der View-Layer-Wrapper (`ObservableObject`, hält `let data: TrackData`).
- **`Pattern.tracks: [TrackData]`** — strukturelle Änderungen feuern `@Published`.
- **`TrackData.changed: PassthroughSubject`** — feuert nach jedem Feldschreiben
  durch `ModelWriter`; bewusst nicht Codable (kein CodingKey).
- **`TrackData.id: UUID` ist persistent Codable** — Backward-Compat-Fallback
  `(try? decode) ?? UUID()` für alte Presets ohne `id`-Key.
- **`SequencerEngine.vmCache: [UUID: TrackViewModel]`** — lazy, per `viewModel(for:)`,
  wird nach Preset-Load und `newProject` via `pruneVMCache(keeping:)` bereinigt.
- **`ModelWriter`** schreibt auf `TrackData`, feuert `td.changed.send()` nach
  jeder Mutation und in jedem Undo-Closure.
- **Views**: Alle `@ObservedObject var track: Track` → `TrackViewModel` migriert
  (TrackRowView, TrackHeaderView, StepGridView, StepButtonView, StepDetailView,
  CornerHandlesView, StretchHandleView, CCRowView/CCKnobRowView,
  TrackCCSectionView, TrackCCKnobSectionView, StepSelectionToolbar,
  SettingsView/TrackCCRow).
- **`MainView` ForEach** iteriert `[TrackData]`, holt `TrackViewModel` via
  `engine.viewModel(for: td)`.
- **`Track.swift` gelöscht** — `ScaleDefinition`, `PlayDirection` leben jetzt
  exklusiv in `TrackData.swift`.
- **`TrackViewModel`** ergänzt um read-write Setter für `cc1Label`, `cc1Number`,
  `cc2Label`, `cc2Number` (SettingsView-Bindings) und `isExpanded`.

---

## [1.1.8] — 2026-04-16

### Bugfix

- **Slice F Restfix: Track add/remove während Playback sofort in UI sichtbar.**
  `objectWillChange.send()` in alle 5 strukturellen Track-Methoden eingefügt
  (`addTrack`, `insertTrack`, `duplicateTrack`, `restoreTracks`, `removeTrack`).
  Ursache (Slice-C-Regression): `hasUnsavedChanges` liegt seit Slice C auf
  `presetEditorState` — schreiben dorthin feuert nur `presetEditorState.objectWillChange`,
  nicht `engine.objectWillChange`. `MainView`'s `ForEach(engine.currentPattern.tracks)`
  evaluierte das Array deshalb nicht neu → neue/gelöschte Track-Zeile erst nach
  Stop/Play sichtbar. Expliziter `objectWillChange.send()` unmittelbar nach der
  Array-Mutation behebt dies.

---

## [1.1.7] — 2026-04-16

### Bugfix

- **Slice F Nachtrag: Track add/remove während Playback sofort wirksam.**
  Strukturelle Track-Mutationen (add, insert, duplicate, restore, remove)
  synchronisieren jetzt `trackRuntimes` und `playbackDisplay.steps` vor
  `publishSnapshot()`. Vorher: neuer Track spielte erst nach Stop/Play mit
  (`trackRuntimes`-Guard in `advanceSteps` hat neuen Index übersprungen).
  Pre-existing-Bug; nicht durch Slice F eingeführt.

---

## [1.1.6] — 2026-04-16

### Architektur

- **Slice F: Reaktive Track-Subscription (Pre-Lane-Umbau).**
  `resubscribeTrackChanges()` vollständig entfernt. Track-Subscriptions werden
  jetzt automatisch reaktiv aus der aktuellen `patterns`-/`tracks`-Struktur
  abgeleitet. Keine manuellen Call-Sites mehr erforderlich.

  **Zwei reaktive Ebenen:**
  - `$patterns` (Engine) — reagiert auf Preset-Load, `newProject()`, `pasteToCurrentPattern()`
  - `pattern.$tracks` (je Pattern) — reagiert auf `addTrack()`, `removeTrack()`,
    `insertTrack()`, `duplicateTrack()`, `restoreTracks()`

  **Timing-Fix im Track-Sink:** `hasUnsavedChanges = true` wird jetzt synchron
  gesetzt statt via `DispatchQueue.main.async`. Dadurch kann `loadData()` →
  `hasUnsavedChanges = false` die Schreibung korrekt überschreiben, ohne eine
  deferred-write Race Condition. `publishSnapshot()` bleibt weiterhin deferred
  (liest den Wert nach dem `@Published`-Write).

  **9 Call-Sites entfernt:** `init()`, `addTrack()`, `insertTrack()`,
  `duplicateTrack()`, `restoreTracks()`, `removeTrack()` (Engine.swift),
  `loadData()`, `newProject()`, `pasteToCurrentPattern()` (PresetIO.swift).

  **Keine semantischen Änderungen** an Live-Edits, Playback, Undo, MIDI.

---

## [1.1.5] — 2026-04-16

### Architektur

- **Slice E: View→Track-Mutations auf ModelWriter vereinheitlicht (Pre-Lane-Umbau).**
  Alle direkten View→Track-Schreibzugriffe laufen jetzt über `ModelWriter`.
  Kein View-Code mutiert mehr `track.*` oder `track.steps` direkt.

  **Neue ModelCommand-Cases:** `setName`, `setMuted`, `setSolo`, `setDirection`,
  `setMIDIChannel`, `setTimingOffset`, `setScaleRoot`, `setScaleIndex`,
  `setCC1Muted`, `setCC2Muted`.
  Bestehende Cases `setSteps` und `setRatio` für alle Bulk-Step- und
  Ratio-Presets-Mutations wiederverwendet.

  **Undo-Regel eingehalten:** Was heute Undo hat (StepButton, StepDetail,
  CC-Draw, CC-Randomize/Reset, RND/CLR-Button), behält es.
  TrackHeader-Zustandsfunktionen (Mute, Solo, Direction, MIDI-Channel,
  TimingOffset, ScaleRoot, ScaleIndex) landen **nicht** im Undo-Stapel —
  das sind Routing-/Zustandsaktionen, keine Pattern-Inhalt-Edits.

  **`$track.name` TextField:** Umgestellt auf lokales `@State nameEdit`.
  Commit über `ModelWriter.apply(.setName)` beim Focus-Out. Undo bleibt.
  Externe Änderungen (Paste-Pattern, Undo) werden per `onChange(of: track.name)`
  in den lokalen State synchronisiert.

  **`$track.midiChannel` Picker:** Direktes Binding durch manuelles
  `Binding(get:set:)` ersetzt, set-Pfad über `ModelWriter`.

### Betroffene Dateien
- `Engine/ModelCommand.swift` — 10 neue Cases
- `Engine/ModelWriter.swift` — 10 neue apply-Branches
- `Views/StepButtonView.swift` — `modifyStep()` → `writer.apply(.setSteps)`
- `Views/StepDetailView.swift` — `modify()` + MultiStep + Transpose → `writer.apply`
- `Views/StepSelectionToolbar.swift` — CLR → `writer.apply(.setSteps)`
- `Views/CCRowView.swift` — Knob-Binding + applyDraw → `writer.apply(.setSteps)`
- `Views/TrackCCSectionView.swift` — CC1/CC2 Randomize/Reset/Mute → `writer.apply`
- `Views/MainView.swift` — `onClear` → `writer.apply(.setSteps)`
- `Views/TrackHeaderView.swift` — Name/Mute/Solo/Direction/Channel/Feel/Scale
- `Views/StretchHandleView.swift` — Ratio-Preset-Buttons → `writer.apply(.setRatio)`
- `VintageSequencerApp.swift` — Mute-CommandMenu → `ModelWriter().apply(.setMuted)`

---

## [1.1.4] — 2026-04-16

### Architektur

- **Slice D: MIDILearnState-Isolation (Pre-Lane-Umbau).**
  `patternSwitchCC`, `trackMuteCCs`, `learnMode` (@Published) und
  `learnTarget` (plain var) aus `SequencerEngine` in neues
  `MIDILearnState: ObservableObject` ausgelagert.
  CC-Remote-Control-Schreibzugriffe und Learn-Mode-Toggles feuern nur
  noch `midiLearnState.objectWillChange` — nicht mehr `engine.objectWillChange`.
  Eliminiert spurious StepButton-/TrackRow-/TrackHeader-Rebuilds beim
  Aktivieren/Deaktivieren des Learn-Modus.
  `TransportView`, `StepButtonView` und `SettingsView` subscriben direkt
  via `@EnvironmentObject MIDILearnState`.
  `SequencerEngine+MIDILearn.swift` bleibt unverändert — Computed-Accessors
  auf der Engine machen den Übergang für Extensions transparent.
  `learnTarget` bewusst NICHT @Published: schrittweise Advances während
  einer aktiven Learn-Session feuern kein objectWillChange (identisch
  zum bisherigen Verhalten).

### Betroffene Dateien
- `Engine/MIDILearnState.swift` (NEU)
- `Engine/SequencerEngine.swift` — 4 Deklarationen → `let midiLearnState` + Computed-Accessors
- `Engine/BodyRunCounter.swift` — Subscription auf `engine.midiLearnState.$learnMode`
- `Views/TransportView.swift` — `@EnvironmentObject mls: MIDILearnState`
- `Views/StepButtonView.swift` — `@EnvironmentObject mls: MIDILearnState`
- `Views/SettingsView.swift` — `@EnvironmentObject mls: MIDILearnState`
- `VintageSequencerApp.swift` — `.environmentObject(engine.midiLearnState)` ergänzt

---

## [1.1.3] — 2026-04-16

### Architektur

- **Slice C: PresetEditorState-Isolation (Pre-Lane-Umbau).**
  `swing`, `hasUnsavedChanges`, `currentPresetURL`, `recentFiles`,
  `lastErrorMessage`, `clipboard`, `stepClipboard` aus `SequencerEngine`
  in neues `PresetEditorState: ObservableObject` ausgelagert.
  Preset-I/O-Writes, Track-Edit-Marks (`hasUnsavedChanges = true`) und
  Swing-Knob-Drehungen feuern nur noch `presetEditorState.objectWillChange` —
  nicht mehr `engine.objectWillChange`. Eliminiert spurious StepButton-/
  TrackRow-/TrackHeader-Rebuilds bei Track-Edits und Swing-Änderungen.
  `TransportView` und `StepSelectionToolbar` subscriben direkt via
  `@EnvironmentObject PresetEditorState`.
  Fünfter Schritt der State-Isolation-Reihe nach PlaybackDisplayState,
  ScrollState, StepWidthState, TransportState, ClockDiagnosticsState.

  Gezielte Forwarding-Sinks für `recentFiles` und `clipboard` halten
  VintageSequencerApp-Commands (Open Recent, Paste Pattern `.disabled`)
  reaktiv — diese ändern sich nur bei expliziten Benutzeraktionen.

### Betroffene Dateien
- `Engine/PresetEditorState.swift` (NEU)
- `Engine/SequencerEngine.swift` — 7 @Published-Felder → `let presetEditorState`,
  Computed-Accessors, Forwarding-Sinks für recentFiles + clipboard
- `Engine/BodyRunCounter.swift` — `engine.$hasUnsavedChanges` → `engine.presetEditorState.$hasUnsavedChanges`
- `Views/TransportView.swift` — `@EnvironmentObject pes: PresetEditorState`,
  swing/hasUnsavedChanges/currentPresetURL → `pes.*`
- `Views/StepSelectionToolbar.swift` — `@EnvironmentObject pes: PresetEditorState`,
  `engine.stepClipboard` → `pes.stepClipboard`
- `VintageSequencerApp.swift` — `.environmentObject(engine.presetEditorState)` ergänzt

---

## [1.1.2] — 2026-04-16

### Architektur

- **Slice B: midi.objectWillChange-Forwarding entfernt (Pre-Lane-Umbau).**
  `midi.objectWillChange.sink { self?.objectWillChange.send() }` aus `SequencerEngine`
  entfernt. `MIDIManager` ist jetzt als eigenes `.environmentObject(engine.midi)`
  injiziert. `SettingsView` und `StatusBar` subscriben direkt via
  `@EnvironmentObject private var midi: MIDIManager`. MIDI-Device-Änderungen
  (Port-Discovery, Output-/Input-Selektion) feuern nicht mehr `engine.objectWillChange`
  und invalidieren keine Engine-Subscriber-Views mehr.

### Betroffene Dateien
- `Engine/SequencerEngine.swift` — Forwarding-Sink entfernt
- `VintageSequencerApp.swift` — `.environmentObject(engine.midi)` ergänzt
- `Views/SettingsView.swift` — `@EnvironmentObject midi: MIDIManager`, alle `engine.midi.*`-Reads → `midi.*`
- `Views/MainView.swift` — StatusBar: `@EnvironmentObject midi: MIDIManager`, MIDI-Out-Anzeige → `midi.*`

---

## [1.1.1] — 2026-04-16

### Architektur

- **Slice A: ClockDiagnosticsState-Isolation (Pre-Lane-Umbau).**
  `clockJitterAvgUs`, `clockJitterMinUs`, `clockJitterMaxUs`, `clockJitterOuts`
  aus `SequencerEngine` in neues `ClockDiagnosticsState: ObservableObject` ausgelagert.
  Engine hält jetzt `let clockDiagnostics = ClockDiagnosticsState()`.
  Sobald Jitter-Writes aktiviert werden (~1×/s während Playback), feuert nur noch
  `clockDiagnostics.objectWillChange`, nicht mehr `engine.objectWillChange`.
  Alle Engine-Subscriber (TrackRowView ×8, StepGridView, TransportView etc.)
  werden damit von Jitter-Updates vollständig entkoppelt.

### Betroffene Dateien
- `Engine/ClockDiagnosticsState.swift` (NEU)
- `Engine/SequencerEngine.swift` — 4 @Published-Felder → `let clockDiagnostics`
- `Views/MainView.swift` — StatusBar: `engine.clockJitter*` → `clockDiagnostics.*`
- `Engine/BodyRunCounter.swift` — Subscription: `engine.$clockJitterAvgUs` → `engine.clockDiagnostics.$avgUs`
- `VintageSequencerApp.swift` — `.environmentObject(engine.clockDiagnostics)` ergänzt

---

## [1.1.0] — 2026-04-16

### Architektur

- **Arch-Slice-19: TransportState-Isolation.**
  `bpm`, `isPlaying`, `clockMode`, `currentPatternIndex`, `queuedPatternIndex` aus
  `SequencerEngine` in neues `TransportState: ObservableObject` ausgelagert.
  BPM-Knob-Drehungen lösen keine StepButton-/StepGrid-/TrackRow-/TrackHeader-
  Rebuilds mehr aus. Eliminiert ~6.700 StepButton-body-Evaluierungen pro
  BPM-Tick-Burst. Vierter und letzter Schritt der State-Isolation-Reihe
  (nach PlaybackDisplayState, ScrollState, StepWidthState).

- **Arch-Slice-20: GlobalPinchZoomModifier.**
  Per-Lane `PinchZoomModifier` aus `StepGridView` entfernt und durch einen
  einzigen `GlobalPinchZoomModifier` auf dem ScrollView in `MainView` ersetzt.
  Erstmalige Anbindung der vollständig implementierten, aber bisher verwaisten
  `InteractionController`-Pinch-API (`beginPinchZoom` / `updatePinchZoom` /
  `endPinchZoom`). Ankerstabiler Scroll-Offset-Ausgleich via
  `ViewportController.adjustScroll` — der Zoom-Pivot bleibt am Finger fixiert.

### Behoben

- **`hasUnsavedChanges`-Leak über `engine.objectWillChange`.**
  Combine-Sink in `SequencerEngine` für `transportState.$bpm` schrieb
  `hasUnsavedChanges = true` bei jedem BPM-Tick — auch wenn bereits `true`.
  `@Published` hat kein Gleichheits-Gate, daher feuerte `engine.objectWillChange`
  bei jedem Tick und invalidierte alle Engine-Subscriber. Behoben:
  `if !self.hasUnsavedChanges { self.hasUnsavedChanges = true }`.

- **"Publishing changes from within view updates" — Cursor-Freeze bei Pinch/Width.**
  `NativeHScrollbar.updateNSView`: `sv.documentView?.frame.size.width = contentWidth`
  lief vor dem `isSyncingScrollbar`-Guard. Frame-Resize löste synchron
  `boundsDidChangeNotification` → `syncFromScrollbar` → `@Published`-Schreibzugriff
  innerhalb des SwiftUI-Update-Passes → Feedback-Loop → Cursor-Freeze.
  Behoben: Document-Resize in den `defer`-geschützten `isSyncingScrollbar`-Block
  verschoben.

### Verbessert

- **Pinch-Quantisierung.**
  `stepWidthState.size` wird nur noch bei ganzzahligem Pixelwechsel geschrieben
  (entspricht dem `step: 1`-Verhalten des Width-Sliders). Reduziert Schreibrate
  von ~120/s auf ~10–15/s.

- **`adjustScroll`-Gate.**
  `updatePinchZoom` (und damit `ViewportController.adjustScroll`) wird nur
  aufgerufen, wenn tatsächlich eine ganzzahlige Layout-Grenze überschritten wird.
  Verhindert Scroll-Offset-Divergenz (bis >1.000 px) bei langsamen Pinch-Gesten.

- **`syncFromScrollbar` Equality-Gate.**
  `abs(clamped - scrollState.hScrollOffset) > 0.5` verhindert spurious
  `objectWillChange`-Fires, wenn NSScrollView nach programmatischem Scroll
  dieselbe Position meldet.

- **`StepWidthState`-Kommentar aktualisiert.**
  Schreiber: `GlobalPinchZoomModifier (MainView)` statt veraltetem `PinchZoomModifier`.

### Bekannte Einschränkungen

- Bei sehr langsamen Pinch-Gesten (eine Umdrehung ≈ 1 px/Commit) ist ein leichtes
  LED-Stocken sichtbar — eine StepButton-Reihe wird pro 1-px-Layout-Commit neu
  evaluiert. Legitime Restlast, kein kaputter Pfad. Separater Optimierungsslice
  geplant.

### Betroffene Dateien
- `Engine/TransportState.swift` (NEU)
- `Engine/SequencerEngine.swift` — 5 Properties delegiert, Combine-Sink-Guard
- `Engine/ViewportController.swift` — `syncFromScrollbar` Equality-Gate
- `Engine/StepWidthState.swift` — Schreiber-Kommentar aktualisiert
- `Engine/BodyRunCounter.swift` — Subscriptions auf `transportState.*`
- `Views/TransportView.swift` — alle Transport-Lesezugriffe → `ts.*`
- `Views/MainView.swift` — StatusBar `@EnvironmentObject ts`, GlobalPinchZoomModifier,
  NativeHScrollbar-Fix
- `Views/StepGridView.swift` — PinchZoomModifier entfernt (42 Zeilen)
- `VintageSequencerApp.swift` — `.environmentObject(engine.transportState)`

---

## [1.0.20] — 2026-04-15

### Geändert
- **`stepWidthSize` aus SequencerEngine isoliert.** Neues `StepWidthState` ObservableObject (analog zu `PlaybackDisplayState`, `ScrollState`). Width-/Pinch-Änderungen feuern nicht mehr `engine.objectWillChange` — nur noch `stepWidthState.objectWillChange`. Eliminiert ~40–50 unnötige View-Invalidierungen pro Frame bei Width-Änderung (TransportView, TrackRowView ×8, TrackHeaderView ×8, StepSelectionToolbar ×8, StretchHandleView ×8, SettingsView).

### Betroffene Dateien
- `StepWidthState.swift` (NEU)
- `SequencerEngine.swift` — `@Published var stepWidthSize` → computed `var stepWidthSize` (Convenience-Accessor, kein @Published)
- `VintageSequencerApp.swift` — `.environmentObject(engine.stepWidthState)` ergänzt
- `StepGridView.swift` — `@EnvironmentObject stepWidthState` + 7 Lesezugriffe umgestellt
- `PinchZoomModifier` — `engine` → `stepWidthState` (liest/schreibt nur noch `stepWidthState.size`)
- `TransportView.swift` — Slider-Binding auf `$stepWidthState.size`
- `MainView.swift` — `laneContentWidth` + scrollMonitor auf `stepWidthState.size`
- `CCRowView.swift` — 4 Lesezugriffe umgestellt

---

## [1.0.19] — 2026-04-15

### Geändert
- **Display-Drain: Timer → Event-Signal.** `displayDrainTimer` (16ms-Polling-Timer) ersetzt durch `displaySignal` (DispatchSource.makeUserDataOrSource). Signal feuert nur wenn advanceSteps tatsächlich neue Display-Events produziert hat. Eliminiert Timer-Moiré-Interferenz.
- **Debug-Instrumentierung:** Temporäre Messpunkte für `lastFiredNotes`-Hypothese (notesFired/Clear-Logging, Drain-Dauer, silenceFiredNotes-Flag). Nur in DEBUG-Builds aktiv.

### Bekannte Probleme
- Cursor verharrt subjektiv auf Step 0 ("der 1") — vermutlich Main-Thread-Last durch Track.objectWillChange-Broadcasts (lastFiredNotes set/clear)
- Width-Änderung während Playback blockiert Cursor-Updates (engine.objectWillChange-Kaskade)

---

## [1.0.18] — 2026-04-15

### Behoben
- **Pinch-Zoom-Desync** behoben: scaleEffect komplett entfernt, Pinch schreibt jetzt direkt in engine.stepWidthSize (identisch zum Width-Slider)
- **PlaybackCursorOverlay Y-Offset:** Korrekte vertikale Zentrierung statt hardcodiertem y:6
- **Hit-Testing:** .contentShape(Rectangle()) für Pinch-Geste über gesamte Grid-Fläche

### Geändert
- PinchZoomModifier auf 7 Zeilen reduziert (MagnifyGesture → stepWidthSize, kein Sonderweg)
- VintageTheme.stepGridLeadingPad als zentrale Konstante (ersetzt hardcodierte 8)

---

## [1.0.15] — 2026-04-12

### Behoben
- Alle 5 Critical-Blocker geschlossen (B1–B6)
- Timing-Korrektheit intern + extern (T2: Overshoot-Korrektur, EMA-Lookahead)

### Hinzugefügt
- Performance Baseline Tests (Arch-Slice-11)
- 36 Unit-Tests (PresetIO, DisplayEventBuffer, EngineEventBuffer)
- 32 AdvanceRuntime-Tests

---

## [1.0.14] — 2026-04-11

### Behoben
- 14/25 Review-Issues geschlossen
- MIDI Device Disconnect Handling (C1)
- Track.Codable: isSolo + isExpanded ergänzt (C2)
- MIDI-In modernisiert (C3)
- quantizedNote O(1) Lookup (C4)

---

## [1.0.13] — 2026-03

### Status
- Erste reviewte Version
- 5 Critical-Blocker identifiziert
- Bewertung: 3.5/5

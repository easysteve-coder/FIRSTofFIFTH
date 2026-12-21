# FIRSTofFIFTH — Lizenz und Drittkomponenten / License and third-party notices

Stand: v1.20.330 (12.12.2026). Diese Datei liegt im Quellcode und im App-Bundle
(`FIRSTofFIFTH.app/Contents/Resources/`). Sie dokumentiert die Lizenzlage nach bestem Wissen; sie
ist keine Rechtsberatung und keine rechtliche Freigabe.

## FIRSTofFIFTH

Copyright © 2026 Stephan Schmitt

FIRSTofFIFTH is free software: you can redistribute it and/or modify it under the terms of the
GNU General Public License as published by the Free Software Foundation, either version 3 of the
License, or (at your option) any later version (GPL-3.0-or-later). FoF verzichtet auf Kopfzeilen je
Quelldatei; diese Angabe gilt für den gesamten eigenen Quellcode.
Full text: `LICENSE` (repository root) and `LICENSE-FIRSTofFIFTH-GPL-3.0.txt` (this folder, app
bundle). Source code: https://github.com/easysteve-coder/FIRSTofFIFTH

## Mitgelieferte bzw. eingebundene Komponenten / Bundled components

### swift-atomics

- Version 1.3.0, revision `b601256eab081c0f92f059e12818ac1d4f178ff7`
  (gepinnt in `FIRSTofFIFTH.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`;
  Anforderung im Projekt: „up to next major" ab 1.x).
- https://github.com/apple/swift-atomics
- Copyright (c) 2020–2025 Apple Inc. and the Swift project authors
- License: Apache License 2.0 with Runtime Library Exception. Full text:
  `LICENSE-swift-atomics.txt` (this folder, app bundle; unverändert aus dem Paket 1.3.0).
- Einbindung: nicht im Repository enthalten, Swift Package Manager lädt den Quellcode beim Bauen.
  In der App ist er in die ausführbare Datei kompiliert. Für diesen Fall erlaubt die Runtime
  Library Exception die Weitergabe ohne die Attribution nach Abschnitt 4(a), 4(b) und 4(d) der
  Apache-Lizenz. FoF legt Lizenztext und Hinweis trotzdem bei (freiwillig, schadet nicht).

### Signalsmith Stretch

- Version 1.4.0, commit `a670068d9aeb64913331d5cc29337b19a457a7df` — Zeitdehnung der Audio-Loops
  (seit v1.18.13).
- https://github.com/Signalsmith-Audio/signalsmith-stretch
- Copyright (c) 2022 Geraint Luff / Signalsmith Audio Ltd.
- License: MIT. Full text: `ThirdParty/signalsmith-stretch/LICENSE-signalsmith-stretch.txt`
  (Quellcode) bzw. `LICENSE-signalsmith-stretch.txt` (App-Bundle).
- Einbindung: Header unverändert im Repository (`ThirdParty/`), in die App kompiliert. MIT
  verlangt den Copyright- und Erlaubnishinweis in allen Kopien — deshalb in Quellcode und Bundle.

### Signalsmith Linear

- Version 0.6.4, commit `de55e6a50ffcf6f8f43f649692d94691c7025151` (Abhängigkeit von Signalsmith
  Stretch).
- https://github.com/Signalsmith-Audio/linear
- Copyright (c) 2025 Signalsmith Audio
- License: MIT. Full text: `ThirdParty/signalsmith-linear/LICENSE-signalsmith-linear.txt`
  (Quellcode) bzw. `LICENSE-signalsmith-linear.txt` (App-Bundle).

### Groove MIDI Dataset

- Version 1.0.0 — echte Schlagzeug-Grooves und Fills für den KI-Assistenten (seit v1.20.327).
- https://magenta.tensorflow.org/datasets/groove
- Copyright Google LLC.
- License: Creative Commons Attribution 4.0 International (CC BY 4.0),
  http://creativecommons.org/licenses/by/4.0/. Hinweis und Angabe der Änderungen:
  `ThirdParty/groove-midi-dataset/LICENSE-groove-midi-dataset.txt` (Quellcode) bzw.
  `LICENSE-groove-midi-dataset.txt` (App-Bundle).
- Einbindung: umgewandelt in `Grooves.json` (Raster, Nudge, General-MIDI-Noten, Auswahl von Takten); das
  Werkzeug liegt in `Tools/grooves/`. Quelle: Gillick, Roberts, Engel, Eck, Bamman, „Learning to Groove with
  Inverse Sequence Transformations“, ICML 2019.

### McGill Billboard Project (Statistik)

- Akkord-Annotationen von 739 US-Chart-Hits 1958–1991, als Zählungen in Stufen (seit v1.20.329):
  `ThirdParty/billboard-statistics/ChartHarmony.json` und `ChartHarmony.txt`. Keine Songs, nur Häufigkeiten.
- https://ddmal.music.mcgill.ca — veröffentlicht unter CC0 1.0 (gemeinfrei). Auf Wunsch der Autoren zitiert:
  John Ashley Burgoyne, Jonathan Wild, Ichiro Fujinaga, „An Expert Ground-Truth Set for Audio Chord Recognition and
  Music Analysis“, ISMIR 2011. Werkzeug: `Tools/harmony/`.

### ChoCo — Chord Corpus (Statistik)

- Version 1.0.0, Teile iReal Pro und Real Book — Harmonie je Stil als Zählungen in Stufen (seit v1.20.330):
  `ThirdParty/choco-statistics/StyleHarmony.json` und `StyleHarmony.txt`. Keine Stücke, nur Häufigkeiten.
- https://github.com/smashub/choco — License: Creative Commons Attribution 4.0 International (CC BY 4.0),
  http://creativecommons.org/licenses/by/4.0/. Die Teile unter CC BY-NC-SA 4.0 (Chordify, Mozart Piano Sonatas,
  JAAH) werden nicht verwendet.
- Änderungen: aus den Charts wurden nur Häufigkeiten von Stufen, Übergängen und Folgen je Stil und Tonart gezählt
  (Werkzeug `Tools/harmony/choco_stats.py`). Quelle: Jacopo de Berardinis et al., „ChoCo: a Chord Corpus and a Data
  Transformation Workflow for Musical Harmony Knowledge Graphs“, Scientific Data 10, 641 (2023).

### Systembibliotheken

Apple-Frameworks (SwiftUI, AVFoundation, CoreMIDI, AudioToolbox, Accelerate …) gehören zum
Betriebssystem und werden nicht mitgeliefert.

## Nicht Teil von FIRSTofFIFTH / Not part of FIRSTofFIFTH

Audio-Unit-Plug-ins (z. B. Odin 2, Decent Sampler, UAD), Sample-Bibliotheken und Instrumente
(z. B. Battery-, EXS- oder Decent-Sampler-Inhalte) sowie mit FoF erstellte Projekte und Presets
der Nutzer sind nicht Bestandteil von FIRSTofFIFTH, nicht im Repository und nicht in den
Veröffentlichungsartefakten. FoF lädt Plug-ins, die auf dem jeweiligen Rechner installiert sind;
für sie gelten deren eigene Lizenzen.

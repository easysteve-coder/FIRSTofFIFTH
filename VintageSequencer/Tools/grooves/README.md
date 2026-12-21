# Groove-Bibliothek

`Grooves.json` (in `VintageSequencer/ThirdParty/groove-midi-dataset/`) entsteht aus dem Groove MIDI Dataset von
Google (CC BY 4.0):

```bash
curl -LO https://storage.googleapis.com/magentadata/datasets/groove/groove-v1.0.0-midionly.zip
shasum -a 256 groove-v1.0.0-midionly.zip   # 651cbc524ffb891be1a3e46d89dc82a1cecb09a57c748c7b45b844c4841dcc1e
unzip groove-v1.0.0-midionly.zip -d gmd
python3 -I convert.py <Ordner dieses Werkzeugs> gmd/groove Grooves.json
```

Beats: zweitaktige Phrasen ab Takt 2, 6, 10; Fills: der Takt mit den meisten Schlägen. Raster je Aufnahme 1/16 oder
1/12 (Triolen), Gesamtversatz der Aufnahme unter einem halben Rasterschritt herausgerechnet, Rest als Nudge in
Prozent. Noten auf General MIDI (Kick 36, Snare 38/37, Hi-Hat 42/44/46, Toms 50/47/43, Crash 49, Ride 51/53),
gruppiert zu den Spuren Kick, Snare, Hat, Toms, Crash, Ride. Gleiche Muster nur einmal.

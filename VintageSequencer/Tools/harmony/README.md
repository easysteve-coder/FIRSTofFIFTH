# Harmonie-Statistik

`ChartHarmony.json` (Ketten für den Akkord-Würfel) und `ChartHarmony.txt` (Text für den KI-Assistenten) in
`VintageSequencer/ThirdParty/billboard-statistics/` entstehen aus den Akkord-Annotationen des McGill Billboard
Project (CC0). Ins Repository kommen nur Zählungen in Stufen, keine Songs.

```bash
curl -L -o salami.tar.gz "https://www.dropbox.com/s/2lvny9ves8kns4o/billboard-2.0-salami_chords.tar.gz?dl=1"
md5 salami.tar.gz          # 6954a6fad962a111e69c9c80cb87d3a5
mkdir x && tar -xzf salami.tar.gz -C x
python3 -I billboard_stats.py x/McGill-Billboard ChartHarmony.json ChartHarmony.txt
```

Tonart je Song: Moll, wenn der Akkord auf der Tonika öfter Moll als Dur ist. Jeder Song zählt einmal (gleicher Titel
und Interpret). Vierer-Folgen mit mindestens drei verschiedenen Akkorden aus mindestens drei Songs.

## Harmonie je Stil (ChoCo)

`StyleHarmony.json`/`.txt` in `VintageSequencer/ThirdParty/choco-statistics/` entstehen aus ChoCo v1.0.0 (CC BY 4.0),
nur die Teile iReal Pro und Real Book; die Teile unter CC BY-NC-SA (Chordify, Mozart, JAAH) werden nicht gelesen.

```bash
curl -L -o choco.zip "https://zenodo.org/records/7706751/files/smashub/choco-v1.0.0.zip?download=1"
md5 choco.zip              # c26f23805e0f6beef7a0624df6be1ed0
unzip -q choco.zip "*/partitions/ireal-pro/choco/*/jams-converted/*" "*/partitions/real-book/choco/jams-converted/*" -d x
python3 -I -B choco_stats.py x/smashub-choco-*/partitions StyleHarmony.json StyleHarmony.txt
```

Stil aus der Stilangabe der Charts (Gruppen in `STYLE`), Tonart aus `key_mode`; jedes Stück zählt gleich viel, jedes
nur einmal (Titel und Interpret). Stile mit mindestens 60 Stücken je Tonart.

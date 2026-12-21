# ChoCo (CC BY 4.0; Teile iReal Pro und Real Book) -> Harmonie-Statistik je Stil für FIRSTofFIFTH. Ins Repo kommen nur
# Zählungen in Stufen, keine Stücke. Die drei Teilsammlungen unter CC BY-NC-SA (Chordify, Mozart, JAAH) werden nicht gelesen.
import sys, os, json, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from billboard_stats_core import pc, quality, roman
root, out_json, out_txt = sys.argv[1], sys.argv[2], sys.argv[3]
DIRS = ['ireal-pro/choco/forum/jams-converted', 'ireal-pro/choco/playlists/jams-converted', 'real-book/choco/jams-converted']
STYLE = {
    'jazz': ['medium swing', 'medium up swing', 'up tempo swing', 'slow swing', 'jazz', 'swing two-four', 'jazz waltz',
             'gypsy swing', 'gypsy jazz', 'dixieland', 'latin-swing', 'medium up', 'up tempo', 'swing'],
    'jazz ballad': ['ballad', 'slow ballad', 'medium ballad', 'ballad even'],
    'bossa & latin': ['bossa nova', 'samba', 'latin', 'bolero', 'choro', 'tango', 'afro', 'bossa', 'salsa', 'cha cha'],
    'pop': ['pop', 'pop ballad', 'medium pop', 'worship', 'even 8ths', "even 8th's"],
    'rock': ['rock', 'pop rock', 'rock pop', 'medium rock', 'slow rock', 'rock ballad', 'folk rock'],
    'funk, soul & r&b': ['funk', 'soul', "r'n'b", 'rnb', 'soul ballad', 'disco', 'gospel ballad', 'funk rock', 'r&b', 'gospel'],
    'blues': ['blues', 'medium blues', 'slow blues', 'shuffle', 'medium shuffle'],
    'country & folk': ['country', 'pop - country', 'bluegrass', 'pop - bluegrass', 'fiddle tune', 'old-time', 'clawhammer'],
    'reggae': ['reggae'],
}
G2S = {g: s for s, gs in STYLE.items() for g in gs}
stats = {}; seen = set(); tunes = collections.Counter(); skipped = collections.Counter()
def S(k):
    return stats.setdefault(k, {'uni': collections.Counter(), 'bi': collections.Counter(), 'four': collections.Counter(),
                                'fourSongs': collections.defaultdict(set), 'start': collections.Counter(), 'n': 0})
for sub in DIRS:
    for i, f in enumerate(sorted(os.listdir(os.path.join(root, sub)))):
        d = json.load(open(os.path.join(root, sub, f)))
        meta = d.get('file_metadata', {})
        key = (str(meta.get('title')).lower().strip(), str(meta.get('artist')).lower().strip())
        if key in seen: continue
        genre = str((d.get('sandbox') or {}).get('genre', '')).strip().lower()
        style = G2S.get(genre)
        if not style: continue
        chords = next((a['data'] for a in d['annotations'] if a['namespace'] in ('chord_harte', 'chord')), None)
        keys = next((a['data'] for a in d['annotations'] if a['namespace'] == 'key_mode'), None)
        if not chords or not keys: continue
        kv = str(keys[0]['value'])
        if ':' not in kv: continue
        tname, mode = kv.split(':', 1)
        mode = 'minor' if mode.startswith('min') else 'major' if mode.startswith('maj') else None
        try: tonic = pc(tname)
        except Exception: continue
        if mode is None: continue
        seq = []; dur = collections.Counter()
        for c in chords:
            v = str(c['value'])
            if ':' not in v or v.startswith('N'): continue
            name, q = v.split(':', 1)
            try: ch = ((pc(name) - tonic) % 12, quality(q))
            except Exception: continue
            dur[ch] += float(c.get('duration') or 1)
            if not seq or seq[-1] != ch: seq.append(ch)
        if len(seq) < 4: continue
        seen.add(key); tid = len(seen); tunes[(style, mode)] += 1
        st = S((style, mode)); st['n'] += 1
        # Jedes Stück zählt gleich viel: Anteile statt Dauer bzw. Anzahl.
        total = sum(dur.values())
        for c, v in dur.items(): st['uni'][c] += v / total
        pairs = list(zip(seq, seq[1:]))
        for a, b in pairs: st['bi'][(a, b)] += 1 / len(pairs)
        for j in range(len(seq) - 3):
            four = tuple(seq[j:j + 4])
            if len(set(four)) >= 3: st['four'][four] += 1; st['fourSongs'][four].add(tid)
        st['start'][seq[0]] += 1
R = lambda c: roman(*c)
pct = lambda c, t: round(100 * c / max(1, t))
lines = [f"## Harmony by style: {len(seen)} tunes (ChoCo: iReal Pro and Real Book charts, CC BY 4.0)",
         "Counted in scale degrees per style and key; typical choices, not rules."]
out = {'source': 'ChoCo v1.0.0 (iReal Pro, Real Book partitions), CC BY 4.0', 'chains': {}}
for style in STYLE:
    for mode in ('major', 'minor'):
        s = stats.get((style, mode))
        if not s or s['n'] < 60: continue
        tot = sum(s['uni'].values())
        lines.append(f"### {style}, {mode} ({s['n']} tunes)")
        lines.append("- Chords: " + ", ".join(f"{R(c)} {pct(n, tot)}%" for c, n in s['uni'].most_common(10)))
        nxt = collections.defaultdict(collections.Counter)
        for (x, y), n in s['bi'].items(): nxt[x][y] += n
        lines.append("- Follows: " + "; ".join(
            f"{R(c)} → " + ", ".join(f"{R(y)} {pct(n, sum(nxt[c].values()))}%" for y, n in nxt[c].most_common(3))
            for c, _ in s['uni'].most_common(6) if nxt[c]))
        min_songs = max(5, s['n'] // 50)
        runs = sorted((f for f in s['four'] if len(s['fourSongs'][f]) >= min_songs),
                      key=lambda f: (-len(s['fourSongs'][f]), -s['four'][f]))[:6]
        if runs: lines.append("- Runs: " + " | ".join(" – ".join(R(c) for c in f) for f in runs))
        # Kette für den Würfel
        chords = [c for c, n in s['uni'].most_common() if n / tot >= 0.01][:16]
        idx = {c: i for i, c in enumerate(chords)}
        rows = [[0] * len(chords) for _ in chords]
        for (x, y), n in s['bi'].items():
            if x in idx and y in idx: rows[idx[x]][idx[y]] += n
        start = [s['start'].get(c, 0) for c in chords]
        out['chains'][f"{style}|{mode}"] = {
            'chords': [[c[0], c[1]] for c in chords],
            'start': [round(1000 * v / max(1, sum(start))) for v in start],
            'next': [[round(1000 * v / sum(r)) if sum(r) > 0 else 0 for v in r] for r in rows]}
open(out_txt, 'w').write("\n".join(lines) + "\n")
json.dump(out, open(out_json, 'w'), separators=(',', ':'))
print(len(seen), 'tunes', dict(tunes), dict(skipped))

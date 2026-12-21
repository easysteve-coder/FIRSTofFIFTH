# McGill Billboard (CC0) -> Harmonie-Statistik in Stufen für FIRSTofFIFTH. Ins Repo kommt nur die Statistik,
# keine Songs: Häufigkeiten von Stufen, Übergängen, Vierer-Folgen, Anfängen und Enden je Tonart und Songteil.
import sys, os, re, json, collections
root, out_json, out_txt = sys.argv[1], sys.argv[2], sys.argv[3]
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from billboard_stats_core import NOTES, DEG, pc, quality, SUFFIX, roman
SECTIONS = {'intro': 'intro', 'pre-intro': 'intro', 'verse': 'verse', 'pre-verse': 'verse', 'chorus': 'chorus',
            'refrain': 'chorus', 'pre-chorus': 'pre-chorus', 'prechorus': 'pre-chorus', 'pre chorus': 'pre-chorus',
            'bridge': 'bridge', 'solo': 'solo', 'instrumental': 'solo', 'interlude': 'interlude', 'trans': 'interlude',
            'transition': 'interlude', 'outro': 'outro', 'fadeout': 'outro', 'coda': 'outro', 'ending': 'outro'}
def section_of(parts):
    for p in parts:
        p = p.strip().lower()
        for k, v in SECTIONS.items():
            if p == k or p.startswith(k + ' ') or p.startswith(k + '-') and k != 'pre': return v
    return None
songs = []; seen = set()
for d in sorted(os.listdir(root)):
    path = os.path.join(root, d, 'salami_chords.txt')
    if not os.path.exists(path): continue
    tonic = None; metre = None; sec = 'other'; items = []   # (section, [bars of [(root,q)]], tonic)
    text = open(path, encoding='utf-8', errors='replace').read()
    key = tuple(re.findall(r'^# (?:title|artist): (.*)$', text, re.M))
    if key in seen: continue                                  # dieselbe Single aus mehreren Chartwochen nur einmal
    seen.add(key)
    for line in text.splitlines():
        if line.startswith('# tonic:'): tonic = pc(line.split(':')[1].strip()); continue
        if line.startswith('# metre:'): metre = line.split(':')[1].strip(); continue
        if line.startswith('#') or '\t' not in line: continue
        content = line.split('\t', 1)[1]
        if '|' not in content:
            continue
        head = content[:content.index('|')]
        s = section_of(head.split(','))
        if s: sec = s
        body = content[content.index('|'):content.rindex('|') + 1]
        tailtext = content[content.rindex('|') + 1:]
        m = re.search(r'x(\d+)', tailtext)
        rep = int(m.group(1)) if m else 1
        bars = []; prev = None
        for bar in body.strip('|').split('|'):
            chords = []
            for tok in bar.split():
                if tok.startswith('('): continue
                if tok == '.':
                    if prev: chords.append(prev)
                    continue
                if ':' not in tok or tonic is None: prev = None; continue
                name, q = tok.split(':', 1)
                if name[0] not in NOTES: continue
                prev = ((pc(name) - tonic) % 12, quality(q)); chords.append(prev)
            if chords: bars.append(chords)
        if bars: items.append((sec, bars * min(rep, 8)))
    if items: songs.append(items)
# Tonart je Song: Moll, wenn der Akkord auf der Tonika öfter Moll als Dur ist.
stats = {}
def S(mode, sec):
    return stats.setdefault((mode, sec), {'uni': collections.Counter(), 'bi': collections.Counter(), 'four': collections.Counter(),
                                          'start': collections.Counter(), 'end': collections.Counter(), 'bars': 0, 'chords': 0,
                                          'fourSongs': collections.defaultdict(set), 'vamp': collections.defaultdict(set)})
into_chorus = collections.Counter(); into_chorus_minor = collections.Counter()
for song_id, items in enumerate(songs):
    t = collections.Counter(q for _, bars in items for b in bars for (r, q) in b if r == 0)
    mode = 'minor' if t['min'] + t['min7'] > t['maj'] + t['dom7'] + t['maj7'] else 'major'
    prev_sec_last = None; prev_sec = None
    for sec, bars in items:
        seq = []
        for b in bars:
            for c in b:
                if not seq or seq[-1] != c: seq.append(c)
        for st in (S(mode, sec), S(mode, 'all')):
            st['bars'] += len(bars); st['chords'] += sum(len(set(b)) for b in bars)
            for b in bars:
                for c in b: st['uni'][c] += 1
            for a, b in zip(seq, seq[1:]): st['bi'][(a, b)] += 1
            for i in range(len(seq) - 3):
                four = tuple(seq[i:i + 4])
                if len(set(four)) >= 3: st['four'][four] += 1; st['fourSongs'][four].add(song_id)
            for a, b in zip(seq, seq[1:]):
                st['vamp'][tuple(sorted([a, b]))].add(song_id) if (b, a) in zip(seq, seq[1:]) else None
            if seq: st['start'][seq[0]] += 1; st['end'][seq[-1]] += 1
        if sec == 'chorus' and prev_sec in ('verse', 'pre-chorus') and prev_sec_last:
            (into_chorus if mode == 'major' else into_chorus_minor)[prev_sec_last] += 1
        prev_sec_last = seq[-1] if seq else prev_sec_last; prev_sec = sec
R = lambda c: roman(*c)
def pct(c, total): return round(100 * c / max(1, total))
# ---- Text für die KI ----
modes = collections.Counter('minor' if any(True for _ in []) else 'x' for _ in [])
nmaj = sum(1 for k in stats if k == ('major', 'all')); 
lines = [f"## Harmony statistics of {len(songs)} US chart hits 1958–1991 (McGill Billboard, CC0)",
         "Counted in scale degrees (I = key, lower case = minor, 7 = seventh chord). Use them as typical choices, not rules."]
for mode in ('major', 'minor'):
    a = stats.get((mode, 'all'))
    if not a: continue
    tot = sum(a['uni'].values())
    lines.append(f"### {mode.capitalize()} keys ({'most songs' if mode == 'major' else 'fewer songs'})")
    lines.append("- Most used chords (share of chord time): " + ", ".join(f"{R(c)} {pct(n, tot)}%" for c, n in a['uni'].most_common(12)))
    nxt = collections.defaultdict(collections.Counter)
    for (x, y), n in a['bi'].items(): nxt[x][y] += n
    lines.append("- What usually follows (top 4):")
    for c, _ in a['uni'].most_common(9):
        row = nxt[c]; t = sum(row.values())
        if t: lines.append(f"  {R(c)} → " + ", ".join(f"{R(y)} {pct(n, t)}%" for y, n in row.most_common(4)))
    for sec in ('verse', 'pre-chorus', 'chorus', 'bridge'):
        s = stats.get((mode, sec))
        if not s or s['bars'] < 200: continue
        runs = sorted((f for f in s['four'] if len(s['fourSongs'][f]) >= 3), key=lambda f: (-len(s['fourSongs'][f]), -s['four'][f]))
        top = [f"{' – '.join(R(c) for c in four)}" for four in runs[:6]]
        vamps = sorted((v for v in s['vamp'] if len(s['vamp'][v]) >= 3), key=lambda v: -len(s['vamp'][v]))[:3]
        st = sum(s['start'].values())
        lines.append(f"- {sec}: {s['chords'] / max(1, s['bars']):.1f} chords per bar; starts on "
                     + ", ".join(f"{R(c)} {pct(n, st)}%" for c, n in s['start'].most_common(3))
                     + ("; frequent 4-chord runs: " + " | ".join(top) if top else "")
                     + ("; two-chord vamps: " + ", ".join(f"{R(v[0])}–{R(v[1])}" for v in vamps) if vamps else ""))
    ic = into_chorus if mode == 'major' else into_chorus_minor
    if sum(ic.values()) > 30:
        t = sum(ic.values())
        lines.append("- Last chord before the chorus: " + ", ".join(f"{R(c)} {pct(n, t)}%" for c, n in ic.most_common(4)))
open(out_txt, 'w').write("\n".join(lines) + "\n")
# ---- Ketten für den Würfel ----
def chain(mode, sec):
    s = stats.get((mode, sec))
    if not s: return None
    tot = sum(s['uni'].values())
    chords = [c for c, n in s['uni'].most_common() if n / tot >= 0.01][:16]
    idx = {c: i for i, c in enumerate(chords)}
    nxt = [[0] * len(chords) for _ in chords]
    for (x, y), n in s['bi'].items():
        if x in idx and y in idx: nxt[idx[x]][idx[y]] += n
    start = [s['start'].get(c, 0) for c in chords]
    rows = [[round(1000 * v / max(1, sum(r))) for v in r] for r in nxt]
    st = [round(1000 * v / max(1, sum(start))) for v in start]
    return {'chords': [[c[0], c[1]] for c in chords], 'start': st, 'next': rows}
out = {'source': 'McGill Billboard Project, chord annotations (CC0)', 'chains': {}}
for mode, sec in [('major', 'all'), ('major', 'verse'), ('major', 'chorus'), ('major', 'bridge'), ('minor', 'all')]:
    c = chain(mode, sec)
    if c: out['chains'][f'{mode}-{sec}'] = c
json.dump(out, open(out_json, 'w'), separators=(',', ':'))
print(len(songs), 'songs', {k: v['bars'] for k, v in stats.items() if k[1] == 'all'})

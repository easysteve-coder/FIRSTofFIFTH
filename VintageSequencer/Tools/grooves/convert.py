# Groove MIDI Dataset (Google, CC BY 4.0) -> kompakte Groove-Bibliothek für FIRSTofFIFTH.
import sys, csv, json, collections
sys.path.insert(0, sys.argv[1]); import midiread
root, out = sys.argv[2], sys.argv[3]
GROUP = {36:('Kick',36), 38:('Snare',38), 40:('Snare',38), 37:('Snare',37),
         42:('Hat',42), 22:('Hat',42), 44:('Hat',44), 46:('Hat',46), 26:('Hat',46),
         48:('Toms',50), 50:('Toms',50), 45:('Toms',47), 47:('Toms',47), 43:('Toms',43), 58:('Toms',43),
         49:('Crash',49), 55:('Crash',49), 57:('Crash',49), 52:('Crash',49),
         51:('Ride',51), 59:('Ride',51), 53:('Ride',53)}
def quant_err(beats, per_beat, off=0.0):
    return sum(abs((b-off)*per_beat - round((b-off)*per_beat))/per_beat for b in beats)/max(1,len(beats))
def best_offset(beats, per_beat):
    """Gesamtversatz der Aufnahme (Aufnahmelatenz), unter einem halben Rasterschritt (sonst wäre er mehrdeutig und
    verschöbe das Muster um einen ganzen Schritt); das Gefühl bleibt relativ."""
    lim = int(0.4/per_beat*400)
    cands = [i/400 for i in range(-lim, lim + 1)]
    return min(cands, key=lambda o: (quant_err(beats, per_beat, o), abs(o)))
def build(hits, per_beat, first_bar, bars, bar_beats=4):
    """hits: (beat, note, vel). Steps je Takt = bar_beats*per_beat. Liefert {track: [[step, notes, vel, nudge%, ratchet]]}."""
    spb = int(round(bar_beats*per_beat)); lo = first_bar*bar_beats; hi = lo + bars*bar_beats
    cells = collections.defaultdict(list)
    for b, n, v in hits:
        if n not in GROUP: continue
        pos = (b - lo)*per_beat
        step = int(round(pos))
        if step < 0 or step >= bars*spb: continue
        if not (lo - 0.5/per_beat <= b < hi): continue
        tr, gm = GROUP[n]
        cells[(tr, step)].append((gm, v, pos - step))
    tracks = collections.defaultdict(list)
    for (tr, step), hs in sorted(cells.items(), key=lambda kv: (kv[0][0], kv[0][1])):
        notes = sorted(set(h[0] for h in hs))
        loud = max(hs, key=lambda h: h[1])
        per_note = collections.Counter(h[0] for h in hs)
        rep = max(per_note.values())
        ratchet = 1 if rep == 1 else (2 if rep == 2 else 4)
        nudge = max(-50, min(50, int(round(loud[2]*100))))
        if ratchet > 1: nudge = int(round(min(h[2] for h in hs)*100)); nudge = max(-50, min(50, nudge))
        tracks[tr].append([step, notes, max(1, min(127, loud[1])), nudge, ratchet])
    return dict(tracks)
lib = []; skipped = collections.Counter()
for r in csv.DictReader(open(root + '/info.csv')):
    num, den = (int(x) for x in r['time_signature'].split('-'))
    bar_beats = num*4/den                                   # Viertel je Takt (6/8 = 3, 5/8 = 2,5)
    div, tempos, notes = midiread.read(root + '/' + r['midi_filename'])
    if len(set(t for _, t in tempos)) > 1: skipped['tempo'] += 1; continue
    hits = [(t/div, n, v) for t, n, v in notes]
    if not hits: skipped['empty'] += 1; continue
    beats = [h[0] for h in hits]
    core = [h[0] for h in hits if h[1] in (36, 38, 40, 37)] or beats
    o3, o4 = best_offset(core, 3), best_offset(core, 4)
    per_beat = 3 if quant_err(beats, 3, o3) < 0.6*quant_err(beats, 4, o4) else 4
    if abs(bar_beats*per_beat - round(bar_beats*per_beat)) > 1e-9: per_beat = 4    # 5/8 nur im Sechzehntelraster
    off = o3 if per_beat == 3 else o4
    hits = [(b - off, n, v) for b, n, v in hits]
    beats = [h[0] for h in hits]
    style, sub = (r['style'].split('/') + [''])[:2]
    cym = 'ride' if sum(1 for h in hits if h[1] in (51, 59, 53)) > sum(1 for h in hits if h[1] in (42, 22, 44, 46, 26)) else 'hat'
    total_bars = int(max(beats)//bar_beats) + 1
    grid = int(round(bar_beats*per_beat))
    base = {'style': style, 'name': sub, 'bpm': int(r['bpm']), 'meter': f'{num}/{den}', 'unit': 4*per_beat,
            'grid': grid, 'cymbal': cym, 'drummer': r['drummer']}
    if r['beat_type'] == 'fill':
        counts = collections.Counter(int(b//bar_beats) for b in beats)
        bar = max(counts, key=lambda k: (counts[k], k))
        t = build(hits, per_beat, bar, 1, bar_beats)
        if sum(len(v) for v in t.values()) < 3: skipped['thin fill'] += 1; continue
        lib.append(dict(base, kind='fill', bars=1, tracks=t))
    else:
        # 4/4: drei Phrasen je Aufnahme; die wenigen anderen Taktarten: bis zu acht, damit es Varianten gibt.
        starts = ([1, 5, 9] if num == 4 and den == 4 else list(range(1, 33, 4))) if total_bars >= 4 else [0]
        took = 0
        for s in starts:
            if s + 2 > total_bars: break
            if 2*grid > 64: break
            t = build(hits, per_beat, s, 2, bar_beats)
            core = [x for x in t.get('Kick', []) + t.get('Snare', [])]
            if len(core) < 4 or 'Kick' not in t: continue
            if not any(h[0] >= grid for h in core): continue
            lib.append(dict(base, kind='beat', bars=2, tracks=t)); took += 1
        if not took: skipped['no beat phrase'] += 1
# Gleiche Muster (gleiche Schläge auf gleichen Steps) nur einmal: Varianten sollen verschieden klingen.
seen = set(); uniq = []
for e in lib:
    key = (e['style'], e['kind'], e['meter'], e['grid'], tuple(sorted((t, h[0], tuple(h[1])) for t, hs in e['tracks'].items() for h in hs)))
    if key in seen: skipped['duplicate'] += 1; continue
    seen.add(key); uniq.append(e)
lib = uniq
lib.sort(key=lambda e: (e['style'], e['meter'], e['kind'], e['bpm'], e['name'], e['drummer']))
json.dump({'source': 'Groove MIDI Dataset v1.0.0 (Google LLC, CC BY 4.0)', 'grooves': lib},
          open(out, 'w'), separators=(',', ':'))
c = collections.Counter((e['style'], e['kind']) for e in lib)
print(len(lib), 'entries', dict(skipped))
print('triplet', sum(1 for e in lib if e['unit'] == 12), 'ride', sum(1 for e in lib if e['cymbal'] == 'ride'))
print('meters', dict(collections.Counter(e['meter'] for e in lib)))
for k in sorted(c): print(k, c[k])

# Gemeinsame Teile der Harmonie-Werkzeuge: Tonhöhe, Klangart, Stufe.
NOTES = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}
DEG = ["I", "bII", "II", "bIII", "III", "IV", "#IV", "V", "bVI", "VI", "bVII", "VII"]
def pc(name):
    v = NOTES[name[0]]
    for ch in name[1:]: v += 1 if ch == '#' else -1 if ch == 'b' else 0
    return v % 12
def quality(q):
    q = q.split('/')[0]
    if q.startswith('hdim') or q.startswith('dim'): return 'dim'
    if q.startswith('aug'): return 'aug'
    if q.startswith('minmaj'): return 'min'
    if q.startswith('min7') or q.startswith('min9') or q.startswith('min11') or q.startswith('min13'): return 'min7'
    if q.startswith('min') or q.startswith('1(b3'): return 'min'
    if q.startswith('maj7') or q.startswith('maj9') or q.startswith('maj13'): return 'maj7'
    if q.startswith(('7', '9', '11', '13')) or 'b7' in q: return 'dom7'
    return 'maj'
SUFFIX = {'maj': '', 'min': '', 'dim': '°', 'aug': '+', 'dom7': '7', 'min7': '7', 'maj7': 'maj7'}
def roman(root, q):
    d = DEG[root]
    if q in ('min', 'min7', 'dim'): d = d.replace('I', 'i').replace('V', 'v')
    return d + SUFFIX[q]

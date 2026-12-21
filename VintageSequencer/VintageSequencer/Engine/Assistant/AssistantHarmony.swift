import Foundation

// MARK: - Harmonie aus den Büchern für die KI (v1.20.326)
//
// Regeln aus Lizzio („Chord Progression Codex“) und Callipari („Illustrierte Harmonie“) in eigenen Worten, mit
// Seiten der gedruckten Ausgaben. Die Folgen, die der Würfel kennt, stehen in `PadChords` (eine Quelle für
// Würfel und Anleitung); hier nur Regeln und Folgen mit Umkehrungen oder Tonartwechsel.

enum AssistantHarmony {
    static let text = #"""
## Harmony rules from the books (apply them when writing chords, bass lines, melodies and pads)
"X/n" = chord X with scale degree n in the bass.

Functions and tension
- Three families: tonic I, iii, vi (each shares two notes with I); subdominant ii, IV (contain scale degree 4); dominant V7, vii° (contain both 4 and 7, the tension pair). Chords of one family can stand in for each other (Callipari p. 42-44; Lizzio p. 62-72).
- Tell a story: subdominant to build tension, dominant to raise it, tonic to rest. Chords that share many notes with I sound near and calm, chords that share none sound far and tense (Callipari p. 24-33, 44).
- Start a loop on I (or i) so the key is clear; put IV or V in the last bar to pull back to the start (Lizzio p. 73, 91). In minor, bVII in the last bar works well (Lizzio p. 91).
- Do not dwell on vi in major or on bIII in minor: the ear starts hearing it as the new tonic (Lizzio p. 69, 84-85, 104).
- Vary harmonic rhythm: split some bars into two chords, and sometimes keep one chord for several bars; changing every bar can sound busy (Lizzio p. 76-77). Many grooves are one- or two-chord vamps (Lizzio p. 237).
- A long, predictable chain of dominants gets boring; keep detours short (Callipari p. 68).

Cadences (phrase endings)
- Authentic V(7)-I: final, firm. vii°-I counts as the same (Lizzio p. 63, 72).
- Plagal IV-I: soft, "amen" landing (Lizzio p. 64). Minor plagal iv-I and Hollywood cadence IV-iv6-I: bittersweet, regretful (Lizzio p. 271).
- Deceptive: V goes to vi, IV or bVI instead of I; keeps the section open (Lizzio p. 63-64, 276).
- Backdoor bVII-I and Billy Shears bVI-bVII-I: triumphant, big ending (Lizzio p. 88, 274-276).
- Suspended landings: Vsus4-V-I builds suspense; IV-V-Isus4-I delays the arrival, hymn-like (Lizzio p. 124-127).
- Cadential 6/4: I/5-V-I, smooth and classical; ii/4-V-I gives a stepwise bass 4-5-1 (Lizzio p. 116, 118).

Song sections
- Verse: loop that starts on the tonic. B section / pre-chorus: start on IV or another chord and avoid the tonic for a while; several bars of V build the pull into the chorus (Lizzio p. 77-78).
- Verse in the relative minor, chorus in the relative major: same notes, sudden relief (Lizzio p. 105-107).
- Verse and chorus can switch between parallel minor and major (light vs. dark) (Lizzio p. 198).
- Final chorus lift: move the whole chorus up a semitone, a whole step or even a major third, without preparation (Lizzio p. 196-197).
- Chorus lift without a key change: bring in a borrowed bIII or bVI, a Lydian II, or play the verse loop with fuller voicings/power chords (Lizzio p. 188, 270, 273, 312).
- Endings: Picardy third (major I at the end of a minor piece), deceptive V-bVI-bVII-I, or a common-tone dim7 before the last tonic (Lizzio p. 213, 276, 278).

Borrowed chords (modal interchange)
- In major you may borrow ii°, bIII, iv, v, bVI, bVII from the parallel minor. Keep the major I; borrow one chord at a time and confirm I again with V7 or IV afterwards (Lizzio p. 266-267).
- Colours: iv = heartbreaking; bVI = epic, wonder; bIII = bold surge; bVII = confident, comfortable; v = lethargic, bittersweet; ii°(m7b5) = soft, uncertain (Lizzio p. 269-275).
- In minor, borrow from Dorian (IV, natural 6) or Phrygian (bII); avoid chords with a major 3rd of the tonic except as a Picardy moment (Lizzio p. 303, 307, 319, 322).
- In major you can borrow from any parallel mode; Lydian and Mixolydian change only one note and flow in gently (Lizzio p. 322-323).
- Over a borrowed chord, change the melody/bass note that the chord changes (e.g. 6 becomes b6 over iv) and keep the rest of the major scale (Lizzio p. 267-268).

Secondary dominants and approach chords
- To land on any diatonic chord with weight, put its own V7 before it: V7/ii, V7/iii, V7/IV (= I7), V7/V (= II7), V7/vi (= III7). Either replace the chord before the target or squeeze it into half a bar (Lizzio p. 170-178; Callipari p. 67).
- The 7th is optional; secondary dominants may also move elsewhere (II7-IV, III7-IV) (Lizzio p. 176, 178).
- In minor the useful ones are V7/V (II7), V7/bVI (bIII7) and IV7 (Lizzio p. 179-180).
- Any chord can be approached by the same chord a semitone below or above (chromatic approach), e.g. #IV between IV and V (Lizzio p. 164, 259).
- A dim7 a semitone below a target chord pulls into it (passing diminished between chords a whole step apart, put it in the last beats of the bar) (Lizzio p. 209-211).
- V+ (raised 5th) between V and I adds a magic, nostalgic pull; I+ pulls toward IV, ii or vi (Lizzio p. 165-166; Callipari p. 120-121).
- bVI7 before V (augmented sixth) and bII7 instead of V7 (tritone substitution) give a chromatic bass into V or I (Lizzio p. 284-289; Callipari p. 129-131).
- A whole ii-V of another chord can be inserted to briefly tonicise it (secondary cadence) (Lizzio p. 199-200).

Key changes
- Pivot chord: one triad belongs to three major keys (I, IV, V); stop on it and continue in the new key (Callipari p. 123-125; Lizzio p. 198-199).
- Turn a chord into a dominant 7th (raise the 3rd if minor, add b7) and resolve it: that opens the new key (Callipari p. 83-86; Lizzio p. 197).
- A dim7 can be re-read from any of its four notes and resolve a semitone up to eight different chords (Lizzio p. 207-208; Callipari p. 90-94).
- Neighbour keys on the circle of fifths share six of seven notes and modulate smoothly (Callipari p. 49; Lizzio p. 323).

Pedal points
- Hold the tonic in the bass while chords change above (e.g. i, bVI/1, bVII/1): the key stays clear and stranger chords become possible (Lizzio p. 232).
- High pedal: keep one or two top notes fixed through the progression (pads, guitar-like) (Lizzio p. 233-234).
- Chords that all contain one shared note can be chained even outside the key when that note is held (Lizzio p. 234-235; Callipari p. 35-36).
- Line cliché: keep the triad, move one inner voice by semitones (1-7-b7-6, or 5-#5-6-b7) (Lizzio p. 224, 235-236).

Pads: voice leading
- Keep voices in a narrow range and move each by the smallest step; hold common tones in the same voice (Lizzio p. 160-161; Callipari p. 34-36, 62).
- Chords a third apart share two notes: the smoothest changes (Callipari p. 62).
- Approach chord tones from a half or whole step; ascending motion is heard as rising tension, descending as release (Lizzio p. 161-162; Callipari p. 34).
- V7-I: resolve the tritone (4 and 7) by contrary motion, 7 up to 1 and 4 down to 3; dim7 voices also resolve outward by steps (Lizzio p. 163, 208).
- Use inversions to smooth the bass and soften: I/3 is less stable, V/7-I is a gentler authentic cadence, I-IV/1 keeps the bass (Lizzio p. 113-117).
- Thin out big chords: drop the 5th first; leave the root to the bass; keep 3rd and 7th (guide tones) (Lizzio p. 184-185).
- Colours that stay in key: add9 on I, IV, V; m(add9) on ii and vi (not iii); in minor on i and iv. A 9th voiced as a 2nd next to the 3rd rubs on purpose (Lizzio p. 241-243).
- sus2/sus4 alternating with the plain triad on I or V keeps a long chord alive (Lizzio p. 124-128).
- Major 11th or dominant 11th: the 11 clashes with the 3rd; drop the 3rd or use #11 on major chords (Lizzio p. 339-347).

Bass lines
- Default: the chord root; bass players also alternate root and 5th (Lizzio p. 120).
- Use inversions to walk by step: I-V/7-vi, ii/4-V-I, lament bass from 1 stepwise down to 5 (Lizzio p. 114-118, 236-237).
- Reharmonise by bass alone: under a major triad, the bass a minor 3rd below makes a m7 (C over A = Am7); under a minor triad, the bass a major 3rd below makes a maj7 (Lizzio p. 237-238; Callipari p. 42).
- Blues/boogie bass: outline the dominant 7th and add the 6th (Lizzio p. 260).
- Phrygian or trance bass may sit on the tonic and touch b2 (Lizzio p. 305).

Melody over chords
- Base melodies on the tones of the chord sounding now; avoid big leaps, especially at a chord change; a shared note held across the change links two chords ("magic bond") (Callipari p. 11, 34-35).
- Over V in minor use the raised 7th (harmonic minor); over a secondary dominant raise the note it raises (e.g. #1 over V7/ii, #4 over V7/V, #5 over V7/vi); over I7/V7/IV use b7 (Lizzio p. 96, 173-176).
- A minor chord is diatonic in six keys (as vi, ii, iii of three major keys, i, iv, v of three minor keys); over it, a melody may use any of those scales (Callipari p. 109, 127).
- Major-key rock/blues may sing b3 and b7 over a major tonic (minor pentatonic); the major 3rd over a minor tonic usually spoils the mood (Lizzio p. 260-261, 317).
- Characteristic notes: Dorian 6, Phrygian b2, Lydian #4, Mixolydian b7; to stay between minor and Dorian, leave the 6th out of the melody (Lizzio p. 298-315, 302).
- Diatonic 7th/9th colours per mode are listed in Lizzio p. 324 (e.g. major: Imaj7/9, ii m7/9, iii m7(b9), IVmaj7/9, V7/9, vi m7/9).

Moods
- Major I-IV-V: bright, can get overly sweet; vi sad; ii light melancholy; iii the saddest (Lizzio p. 69-71).
- Minor: i dark; ii° medieval; bIII relief; iv calm prolongation; v the saddest; bVI epic; bVII confident (Lizzio p. 83-88). V (major) adds fire and drama (Lizzio p. 92-94).
- Dorian = brighter minor, cool, folk/funk (i-IV) (Lizzio p. 298-301). Phrygian = dark, threatening, Spanish, trance (i-bII) (Lizzio p. 304-306). Lydian = dreamy, floating, film (I-II) (Lizzio p. 309-312). Mixolydian = rough, fun, rock/Celtic (I-bVII) (Lizzio p. 314-316). Avoid Locrian (Lizzio p. 320).
- Harmonic minor = fiery, neoclassical, flamenco; mMaj7 = spy/mystery; m(b6) arpeggio = cosmic dread (Lizzio p. 217-219, 228).
- Major chords a third apart (chromatic mediants) = cinematic, "space"; minor ones = spooky; doubly chromatic pairs shock or confuse (Lizzio p. 290-292).

More progressions from the books that use inversions or change key (write the bass notes as given):
- Phrygian half cadence | Lizzio p. 118-119 | i – iv/b3 – V (iv with its 3rd, scale degree b6, in the bass) | brooding minor verse, sounds close to i – bVI – V
- Descending-bass cadence | Lizzio p. 114-115 | I – V/7 – vi  or  vi – V/7 – I | graceful, somber, bass steps down
- Lament bass | Lizzio p. 236-237 | i – bVII – IV/3 – bVI – V  or  I – V/7 – vi – I/5 – IV – vi/5 – ii7 – I | bass walks down by step; elegiac, baroque
- Tonic pedal in minor | Lizzio p. 232 | i – bVI/1 – bVII/1 – i | driving rock verse, bass stays on the tonic
- Suspension cadences | Lizzio p. 124-127 | IV – V – Isus4 – I  or  I – IV – Vsus4 – V – I  or  I – Isus2 – I – Isus2 – ii – vi – V – V | hymn/folk endings, keeps long chords moving
- Modulating turn | Lizzio p. 197-199; Callipari p. 85 | I – IV – ii – V – III7 – VI (VI becomes V of the new key a whole step up)  or  I – iii – III – III7 – VI (new key on VI)  or  I – IV – V – II7 – V (V becomes the new I) | bridge into a new key or a final chorus
"""#
}

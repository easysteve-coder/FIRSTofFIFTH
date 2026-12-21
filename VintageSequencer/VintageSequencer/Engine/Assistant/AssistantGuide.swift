import Foundation

// MARK: - Anleitung für die KI (v1.20.54)
//
// Beschreibung des Rezepts (Version 1) und Beispielrezepte. Ändert sich etwas daran,
// steigt `ProjectAssistant.guideVersion`. Die Beispiele werden in den Tests gebaut — sie
// müssen immer gültig sein.

enum AssistantGuide {
    static var text: String {
        base.replacingOccurrences(of: "{maxEffects}", with: "\(InstrumentRack.maxEffectsPerChannel)") + "\n" + GrooveLibrary.guideText + "\n" + PadChords.guideText + "\n" + AssistantHarmony.text + "\n" + ChordChain.guideText
    }
    private static let base = #"""
    # FIRSTofFIFTH recipe, version 1

    ## Top level
    - "version": 1 (required)
    - "name": short project name, at most 60 characters (optional)
    - "tempo": BPM 20–300 (required for a new project; leave out for a single pattern)
    - "swing": 0–100 like the SWING knob, 0 = straight, 100 = strongest (optional, default 0; not for a single pattern)
    - "patterns": list of patterns (1–16 for a new project; exactly 1 for a single pattern). Patterns are named A, B, C … in order.
    - "song": optional list of scenes, e.g. [{"pattern": 1, "bars": 8}, {"pattern": 2, "bars": 4}]. "pattern" is the
      1-based position in "patterns", "bars" 1–64. With a song the project plays the scenes in order and loops.
      "bars" counts BARS OF THE METER, not repeats of the pattern: in 4/4 one bar lasts 16 steps of "1/16". A pattern
      has no fixed length — every track loops on its own length. A scene simply lasts "bars" bars, whatever is in it.
      Example: a 64-step "1/16" bass line lasts 4 bars; "bars": 8 plays it twice, "bars": 2 only its first half.
      Song length in seconds = total bars × beats per bar × 60 / tempo (4/4 at 82 BPM: 1 bar ≈ 2.93 s).

    - "instruments": optional list that loads AU instruments into instrument channels and sets their sound:
      {"channel": name (an existing instrument channel, or a new one that is created; 1–40 characters),
       "plugin": an installed instrument exactly as listed ("Manufacturer: Name"),
       "preset": optional factory preset name (use one listed for that channel if possible),
       "sound": optional sound from the user's sound catalog, exactly as listed, with the plugin named there
                (only when a catalog list is given; not together with "preset"),
       "parameters": optional object of parameter names and values 0–1 of their range, e.g. {"Cutoff": 0.35, "Resonance": 0.2},
       "effects": optional list of installed effects exactly as listed, in signal order (0–{maxEffects}); it replaces the channel's effects}
      An existing channel with another instrument gets the new one (its old sound is replaced). Tracks use the
      channel name as "output". Preset and parameter names that FIRSTofFIFTH cannot find are reported, not guessed.

    - "busses": optional list of bus channels (send/return, like an aux bus in Logic). Several channels share one
      reverb or delay instead of loading it into each channel:
      {"name": an existing bus listed above, or a new one (1–40 characters, not the name of an instrument channel),
       "effects": installed effects exactly as listed, in signal order (0–{maxEffects}); required for a new bus,
                  for an existing bus it replaces its effects}
      A reverb or delay on a bus should be fully wet (its mix at 100 %): the dry signal comes from the channel itself.
    - "sends": optional list that sends instrument channels to busses:
      {"from": an instrument channel (listed or created in "instruments"),
       "to": a bus (listed or created in "busses"),
       "level": send level in dB, −60 to 0 (e.g. −12 for a little reverb, −6 for more),
       "pre": optional true = taken before the channel fader (the bus still sounds with the fader down; default false = after the fader)}
      At most 8 sends per channel, counting its existing sends to other busses; one send per channel and bus. A send to a bus
      the channel already sends to replaces that send. Example:
      "busses": [{"name": "Reverb", "effects": ["Apple: AUMatrixReverb"]}],
      "sends": [{"from": "Pad", "to": "Reverb", "level": -6}, {"from": "Lead", "to": "Reverb", "level": -14}]

    ## Pattern
    - "timeSignature": "4/4" (optional; numerator 1–16, denominator 2, 4, 8 or 16)
    - "grouping": optional for odd meters, e.g. "3+4" for 7/8 or "3+3+2" for 8/8; the groups add up to the numerator
    - "tracks": 1–32 tracks
    - Length: tracks loop independently, each on "steps" × "stepLength". In 4/4 one bar = 16 steps of "1/16" =
      8 of "1/8" = 4 of "1/4". For a 4-bar chord progression write "steps": 64 with "1/16" (or 16 with "1/4");
      drums may stay 16 steps and repeat four times meanwhile.

    ## Track (all types)
    - "name": 1–40 characters (required)
    - "type": "notes" (melody, bass, chords), "drums" (one or more drum sounds), "groove" (a real drummer from the
      groove library, see below) or "cc" (a controller curve)
    - "output": "midi" or the exact name of an instrument channel of the project (required)
    - "midiChannel": 1–16, only with "output": "midi" (default 1, drums 10)
    - "steps": number of steps 1–64 (required). Tracks may have different lengths: 16 against 12 or 7 gives polyrhythms.
    - "stepLength": note value of one step as a fraction of a whole note: "1/16" (default), "1/8", "1/4", "1/2", "1",
      triplets "1/12", "1/24", "1/6", quintuplets "1/20", dotted "3/16", "3/8". Numerator and denominator 1–128;
      from 1/96 up to "8" (eight whole notes = 128 sixteenths).
    - "direction": "forward" (default), "reverse", "pingpong", "random"

    ## Notes and drums
    - Tracks with the same name in different patterns are ONE track: they share output, name and colour. Give the
      same instrument the same name in every pattern ("Kick" in A and B), and different instruments different names.
    - "hits": one character per step, exactly "steps" characters. ALWAYS write them in small groups separated
      by a space, so you can count: groups of 4 in even meters (16 steps = "X... x... X... x..."), and in odd
      meters the beat groups, e.g. 11 eighths as 3+3+3+2 = "x.. x.. x.. x.", 7/4 in 16ths (28 steps) as
      7 groups of 4. Spaces and | are ignored. Check before answering: the group sizes add up to "steps".
      x = hit, X = accent (velocity 127), g = ghost note (quiet, velocity "ghost"), - = hold the previous note one
      more step, . = rest
    - "on": instead of "hits", the hit steps as numbers, e.g. "on": [1, 5, 9, 13] (steps count from 1). No counting
      of characters: prefer it for long or odd tracks. "accents": [1, 9] = those steps at velocity 127,
      "ghosts": [4, 7] = quiet ghost notes on those steps.
      "on": [] = the track rests in this pattern. Use either "hits" or "on", not both.
    - "note": the note of every hit in "hits": MIDI number 0–127 or a name like "C2" (C4 = 60, middle C).
      Default 60, drums 36. A drum track usually plays one drum sound (General MIDI numbers below).
    - "velocity": 1–127 for "x" (default 100); "ghost": 1–127 for "g" and "ghosts" (default 35)
    - "offsetMs": the whole track early (−) or late (+) in milliseconds, −50…50, e.g. 12 = a laid-back snare
    - "humanizeMs": 0–30 random timing per hit in milliseconds, "humanizeVelocity": 0–40 random velocity per hit
    - "gate": note length of every hit as a note value, e.g. "1/32" (short), "1/16", "1/8" (default: half a step).
      At most 8 steps of the track.
    - "scale": optional {"root": "A", "mode": "minor"}; modes: chromatic, major, minor, dorian, phrygian, lydian,
      mixolydian, harmonicMinor, pentaMajor, pentaMinor, blues, wholeTone. The scale guides the random note button
      in the app; write the notes themselves in the scale.
    - "events": optional list of single steps with their own values, at most one event per step; an event overrides
      the same step of "hits". A chord is ONE event with several different notes:
      {"step": 1-based step, "notes": ["A2"] or ["A3","C4","E4"] (a chord, 1–8 notes), "velocity": 1–127,
       "gate": "1/8", "probability": 0–100 (percent chance to play, default 100), "ratchet": 1, 2 or 4 (repeats in the step),
       "nudge": −50…50 (percent of a step early − or late +, e.g. 15 = a little behind)}
      Missing values come from the track ("note", "velocity", "gate"). Use events for melodies, bass lines and chords.
      The gate is the written note length; the sequencer may shorten it for ratchets.
    - "repeat": 2–64, plays the phrase ("steps" long) that many times in a row on the same track; the track is then
      steps × repeat long (at most 64 steps). "variations": replaces single repeats, each
      {"bar": n (1…repeat), and "hits" or "on"/"accents"/"ghosts" and/or "events" for that repeat, steps counted
      inside the repeat (1…steps)}. Typical: a one-bar groove "steps": 16, "repeat": 4, with a fill in
      "variations": [{"bar": 4, "hits": "x.x. x.g. xxxx XxXx"}] — a four-bar phrase with a fill, in ONE pattern.
    - A notes or drums track plays what "hits", "on" and "events" give it; "events" alone are enough (no "hits"
      needed), as in the bass and chord examples. Only rests ("hits" of dots or "on": []) = the track pauses in
      this pattern. Every pattern needs at least one track that plays.

    ## CC
    - "controller": MIDI CC number 0–127 (e.g. 74 cutoff, 1 modulation, 7 volume, 10 pan), or instead
    - "parameter": the exact name of a parameter listed for the track's instrument channel; the track then moves that
      control directly (values 0–127 cover its range). Only for channels whose instrument is already loaded and keeps
      its instrument and preset in this recipe; ask for the binding in a later message after a new instrument or preset.
    - "values": exactly "steps" numbers 0–127, one per step

    ## General MIDI drums (for "output": "midi" or a General MIDI drum kit)
    35 Kick 2, 36 Kick, 37 Side stick, 38 Snare, 39 Clap, 40 Snare 2, 41 Low floor tom, 42 Closed hi-hat,
    43 High floor tom, 44 Pedal hi-hat, 45 Low tom, 46 Open hi-hat, 47 Low-mid tom, 48 High-mid tom, 49 Crash,
    50 High tom, 51 Ride, 52 China, 53 Ride bell, 54 Tambourine, 55 Splash, 56 Cowbell, 57 Crash 2, 59 Ride 2,
    60 Bongo high, 61 Bongo low, 62 Conga mute, 63 Conga open, 64 Conga low, 69 Cabasa, 70 Maracas, 75 Claves

    ## Good practice
    - For drums use an instrument channel that already plays drums (marked "drum kit" or named for drums) instead of
      loading a new instrument; only choose a plug-in as a drum machine if its name clearly says so or the user's notes do.
    - Give each drum sound its own track ("Kick", "Snare", "Hat"), so the user can mute and edit them one by one.
    - A bass line or melody is a "notes" track with "events"; chords are events with several notes.
    - Keep velocities alive: accents on main beats, softer ghost notes.

    ## Groove tracks: real drummers
    - {"type": "groove", "output": "midi" or a drum channel, "style": "funk", "tempo": 95, "variant": 1} is ONE line
      in "tracks" that becomes the tracks Kick, Snare, Hat, Toms, Ride and Crash (those the groove plays), played by a
      real drummer: real velocities, ghost notes and timing. Prefer it for acoustic, band-like styles (rock, funk,
      soul, jazz, latin, hip-hop, reggae …); write "drums" tracks yourself for electronic styles and odd meters.
    - "style": one from the groove library list below; "tempo": the song tempo (the closest recordings come first);
      "variant": 1 = closest, 2, 3 … = other drummers and grooves of that style. Use different variants for verse and
      chorus. Optional: "cymbal": "hat" or "ride", "feel": "straight" or "shuffle".
    - "bars": 1–4 (default 2), the groove repeats over them; "fill": {"variant": 1} replaces the last bar with a fill
      of the same style (optional "style" of the fill); "crash": true puts a crash on step 1 (start of a section).
    - "parts": e.g. ["Kick", "Snare"] keeps only those tracks, so you can write your own hat or percussion. A track of
      your own may not have the same name as a groove track in the same pattern.
    - Any meter works. Recordings in the pattern's meter are used when the style has them (most are 4/4, a few 3/4,
      6/8, 5/4, 5/8, listed below). Otherwise FIRSTofFIFTH builds the bar from a real straight 4/4 groove along the
      pattern's "grouping" (e.g. 7/8 as 2+2+3): each group starts with the drummer's downbeat, backbeat or beat 3 and
      continues as he played it, with his velocities and timing; a fill uses the end of a real fill. Set "grouping"
      for the feel you want (7/8 "2+2+3" or "3+2+2", 11/8 "3+3+3+2" …); without it: 2s with a 3 at the end, threes
      when divisible by three, quarter meters 3+2+2…. Built grooves are straight (no "feel": "shuffle"). Names are
      fixed, so the same drums continue across patterns.

    ## Play drums like a drummer, not a drum machine
    - Dynamics carry the groove. Hi-hats: strong on the beats, softer in between (e.g. velocity 100 on beats via "X" or
      events, 60–75 between). Snare: backbeat 110–127, ghost notes 25–45 around it ("g"), most often on the 16th just
      before or after a backbeat. Kick: steady, 100–120.
    - Pocket: funk, soul, hip-hop and neo-soul sit back — snare "offsetMs" 8–20 (later), hats slightly late or straight,
      kick straight. Rock and punk push: hats or ride "offsetMs" −2…−6. Electronic styles stay straight (0).
    - A live feel: "humanizeMs" 2–6 and "humanizeVelocity" 6–14 on hats, ride and ghost notes; 0–3 ms on kick and
      backbeat. Leave electronic and techno parts without humanize unless the user asks for it.
    - Variation without losing the groove: give extra ghost notes and hat embellishments "probability" 50–85, so
      repeats differ a little; never on kick and backbeat.
    - Use "nudge" for single flams, drags and pushes (e.g. a ghost note 10–20 late), not for the main beats.
    - Think in phrases. A drummer plays 4- or 8-bar phrases: the groove for 3 (or 7) bars, then a variation or fill in
      the last bar. Write that with "repeat" and "variations" on every drum track that changes in the fill (snare,
      toms, hats dropping out), not as extra patterns. Small fills (a pickup of 2–4 sixteenths, an open hat) at the
      end of 4 bars, a bigger fill (a whole bar, toms, rising velocities, ratchets for rolls) before a new section.
    - Think in song sections. Give each part its own groove and energy: intro and verse lighter (closed hat, side
      stick, fewer kicks), pre-chorus building, chorus fuller (open hat or ride, more kick, louder backbeat), bridge
      different (half time, toms, ride), outro thinning out. Start a new section with a crash on its first step:
      a "Crash" track with "repeat" and the crash only in bar 1 ("hits" with the crash on step 1, the other repeats
      as "variations" of rests, or "on": [1] with "steps" = the whole phrase).
    - Lock with the bass: put kicks where the bass line plays its main notes, and leave room where the bass is busy.
    - Keep track names the same across patterns ("Kick", "Snare", "Hat"), so the user mixes them as one instrument.
    """#

    static let examples: [String] = [
        #"""
        {
          "version": 1,
          "name": "Four on the floor",
          "tempo": 124,
          "swing": 20,
          "patterns": [
            {
              "timeSignature": "4/4",
              "tracks": [
                {"name": "Kick", "type": "drums", "output": "midi", "steps": 16, "note": 36, "hits": "X... x... X... x..."},
                {"name": "Clap", "type": "drums", "output": "midi", "steps": 16, "note": 39, "velocity": 110, "hits": ".... x... .... x..."},
                {"name": "Hat", "type": "drums", "output": "midi", "steps": 16, "note": 42, "velocity": 70, "gate": "1/32",
                 "hits": "..x. ..x. ..x. ..xx"},
                {"name": "Bass", "type": "notes", "output": "midi", "midiChannel": 2, "steps": 16, "gate": "1/16",
                 "scale": {"root": "A", "mode": "minor"},
                 "events": [{"step": 3, "notes": ["A1"]}, {"step": 7, "notes": ["A1"]}, {"step": 11, "notes": ["C2"]},
                            {"step": 15, "notes": ["G1"], "velocity": 80}]},
                {"name": "Cutoff", "type": "cc", "output": "midi", "midiChannel": 2, "steps": 8, "stepLength": "1/8",
                 "controller": 74, "values": [20, 40, 60, 80, 100, 80, 60, 40]}
              ]
            },
            {
              "timeSignature": "4/4",
              "tracks": [
                {"name": "Kick", "type": "drums", "output": "midi", "steps": 16, "note": 36, "hits": "X... x... X... x.x."},
                {"name": "Clap", "type": "drums", "output": "midi", "steps": 16, "note": 39, "hits": ".... x... .... x..x"},
                {"name": "Hat", "type": "drums", "output": "midi", "steps": 12, "note": 42, "velocity": 70, "hits": "x.xx .xx. xx.x"},
                {"name": "Bass", "type": "notes", "output": "midi", "midiChannel": 2, "steps": 16,
                 "events": [{"step": 1, "notes": ["F1"]}, {"step": 5, "notes": ["F1"]}, {"step": 9, "notes": ["G1"]},
                            {"step": 13, "notes": ["E1"], "ratchet": 2}]},
                {"name": "Cutoff", "type": "cc", "output": "midi", "midiChannel": 2, "steps": 8, "stepLength": "1/8",
                 "controller": 74, "values": [100, 90, 80, 70, 60, 50, 40, 30]}
              ]
            }
          ],
          "song": [{"pattern": 1, "bars": 8}, {"pattern": 2, "bars": 8}]
        }
        """#,
        #"""
        {
          "version": 1,
          "name": "Seven against four",
          "tempo": 96,
          "patterns": [
            {
              "timeSignature": "7/8",
              "grouping": "3+4",
              "tracks": [
                {"name": "Kick", "type": "drums", "output": "midi", "steps": 14, "note": 36, "hits": "x..... x.......", "stepLength": "1/16"},
                {"name": "Rim", "type": "drums", "output": "midi", "steps": 7, "stepLength": "1/8", "note": 37, "hits": "..x .x.x"},
                {"name": "Chords", "type": "notes", "output": "midi", "midiChannel": 3, "steps": 2, "stepLength": "1/2",
                 "gate": "1/2", "velocity": 75,
                 "events": [{"step": 1, "notes": ["D3", "F3", "A3", "C4"]}, {"step": 2, "notes": ["G3", "B3", "D4", "F4"], "probability": 80}]},
                {"name": "Arp", "type": "notes", "output": "midi", "midiChannel": 4, "steps": 4, "stepLength": "1/8",
                 "direction": "pingpong", "gate": "1/16", "hits": "xxxx",
                 "events": [{"step": 1, "notes": ["D4"]}, {"step": 2, "notes": ["F4"]}, {"step": 3, "notes": ["A4"]}, {"step": 4, "notes": ["C5"]}]}
              ]
            }
          ]
        }
        """#,
        #"""
        {
          "version": 1,
          "name": "Laid-back soul with fills",
          "tempo": 88,
          "swing": 30,
          "patterns": [
            {
              "timeSignature": "4/4",
              "tracks": [
                {"name": "Kick", "type": "drums", "output": "midi", "steps": 16, "repeat": 4, "note": 36, "velocity": 112,
                 "humanizeMs": 2, "hits": "x... ...x ..x. ....",
                 "variations": [{"bar": 4, "hits": "x... .... x... ...."}]},
                {"name": "Snare", "type": "drums", "output": "midi", "steps": 16, "repeat": 4, "note": 38, "velocity": 118,
                 "ghost": 32, "offsetMs": 14, "humanizeMs": 3, "humanizeVelocity": 8, "hits": "...g x..g .g.. x.g.",
                 "events": [{"step": 4, "velocity": 30, "probability": 70}, {"step": 12, "velocity": 28, "probability": 60}],
                 "variations": [{"bar": 4, "hits": ".... x... ..xx xxxx",
                                 "events": [{"step": 11, "velocity": 70}, {"step": 12, "velocity": 80},
                                            {"step": 13, "velocity": 90}, {"step": 14, "velocity": 100},
                                            {"step": 15, "velocity": 112, "ratchet": 2}, {"step": 16, "velocity": 124}]}]},
                {"name": "Hat", "type": "drums", "output": "midi", "steps": 16, "repeat": 4, "note": 42, "velocity": 66,
                 "gate": "1/32", "offsetMs": 4, "humanizeMs": 5, "humanizeVelocity": 12, "hits": "Xxxx Xxxx Xxxx Xx.x",
                 "events": [{"step": 15, "notes": [46], "velocity": 80}],
                 "variations": [{"bar": 4, "hits": "Xxxx Xxxx .... ...."}]},
                {"name": "Toms", "type": "drums", "output": "midi", "steps": 16, "repeat": 4, "note": 48, "velocity": 100,
                 "hits": ".... .... .... ....",
                 "variations": [{"bar": 4, "hits": ".... .... x.x. ....", "events": [{"step": 11, "notes": [45]}]}]}
              ]
            },
            {
              "timeSignature": "4/4",
              "tracks": [
                {"name": "Kick", "type": "drums", "output": "midi", "steps": 16, "note": 36, "velocity": 115,
                 "humanizeMs": 2, "hits": "x... ..x. x.x. ...."},
                {"name": "Snare", "type": "drums", "output": "midi", "steps": 16, "note": 38, "velocity": 124, "ghost": 34,
                 "offsetMs": 14, "humanizeMs": 3, "humanizeVelocity": 8, "hits": "...g x..g .g.. x.g."},
                {"name": "Ride", "type": "drums", "output": "midi", "steps": 16, "note": 51, "velocity": 82,
                 "offsetMs": 3, "humanizeMs": 5, "humanizeVelocity": 12, "hits": "X.x. X.x. X.x. X.xx"},
                {"name": "Crash", "type": "drums", "output": "midi", "steps": 64, "note": 49, "velocity": 112, "on": [1]}
              ]
            }
          ],
          "song": [{"pattern": 1, "bars": 8}, {"pattern": 2, "bars": 8}]
        }
        """#,
        #"""
        {
          "version": 1,
          "name": "Funk with a real drummer",
          "tempo": 96,
          "patterns": [
            {
              "timeSignature": "4/4",
              "tracks": [
                {"type": "groove", "output": "midi", "style": "funk", "tempo": 96, "variant": 1, "cymbal": "hat",
                 "bars": 4, "fill": {"variant": 2}},
                {"name": "Bass", "type": "notes", "output": "midi", "midiChannel": 2, "steps": 16, "gate": "1/16",
                 "events": [{"step": 1, "notes": ["E1"]}, {"step": 4, "notes": ["E2"], "velocity": 70},
                            {"step": 7, "notes": ["G1"]}, {"step": 11, "notes": ["A1"]}, {"step": 15, "notes": ["B1"]}]}
              ]
            },
            {
              "timeSignature": "4/4",
              "tracks": [
                {"type": "groove", "output": "midi", "style": "funk", "tempo": 96, "variant": 3, "bars": 4,
                 "crash": true, "fill": {"variant": 5}},
                {"name": "Bass", "type": "notes", "output": "midi", "midiChannel": 2, "steps": 16, "gate": "1/16",
                 "events": [{"step": 1, "notes": ["A1"]}, {"step": 7, "notes": ["C2"]}, {"step": 11, "notes": ["D2"]}]}
              ]
            }
          ],
          "song": [{"pattern": 1, "bars": 8}, {"pattern": 2, "bars": 8}]
        }
        """#,
    ]
}

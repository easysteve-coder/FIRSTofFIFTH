import Foundation

// MARK: - Anleitung für die KI (v1.20.54)
//
// Beschreibung des Rezepts (Version 1) und Beispielrezepte. Ändert sich etwas daran,
// steigt `ProjectAssistant.guideVersion`. Die Beispiele werden in den Tests gebaut — sie
// müssen immer gültig sein.

enum AssistantGuide {
    static var text: String {
        base.replacingOccurrences(of: "{maxEffects}", with: "\(InstrumentRack.maxEffectsPerChannel)") + "\n" + PadChords.guideText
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

    ## Pattern
    - "timeSignature": "4/4" (optional; numerator 1–16, denominator 2, 4, 8 or 16)
    - "grouping": optional for odd meters, e.g. "3+4" for 7/8 or "3+3+2" for 8/8; the groups add up to the numerator
    - "tracks": 1–32 tracks
    - Length: tracks loop independently, each on "steps" × "stepLength". In 4/4 one bar = 16 steps of "1/16" =
      8 of "1/8" = 4 of "1/4". For a 4-bar chord progression write "steps": 64 with "1/16" (or 16 with "1/4");
      drums may stay 16 steps and repeat four times meanwhile.

    ## Track (all types)
    - "name": 1–40 characters (required)
    - "type": "notes" (melody, bass, chords), "drums" (one or more drum sounds) or "cc" (a controller curve)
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
      x = hit, X = accent (velocity 127), - = hold the previous note one more step, . = rest
    - "on": instead of "hits", the hit steps as numbers, e.g. "on": [1, 5, 9, 13] (steps count from 1). No counting
      of characters: prefer it for long or odd tracks. "accents": [1, 9] = those steps at velocity 127.
      "on": [] = the track rests in this pattern. Use either "hits" or "on", not both.
    - "note": the note of every hit in "hits": MIDI number 0–127 or a name like "C2" (C4 = 60, middle C).
      Default 60, drums 36. A drum track usually plays one drum sound (General MIDI numbers below).
    - "velocity": 1–127 for "x" (default 100)
    - "gate": note length of every hit as a note value, e.g. "1/32" (short), "1/16", "1/8" (default: half a step).
      At most 8 steps of the track.
    - "scale": optional {"root": "A", "mode": "minor"}; modes: chromatic, major, minor, dorian, phrygian, lydian,
      mixolydian, harmonicMinor, pentaMajor, pentaMinor, blues, wholeTone. The scale guides the random note button
      in the app; write the notes themselves in the scale.
    - "events": optional list of single steps with their own values, at most one event per step; an event overrides
      the same step of "hits". A chord is ONE event with several different notes:
      {"step": 1-based step, "notes": ["A2"] or ["A3","C4","E4"] (a chord, 1–8 notes), "velocity": 1–127,
       "gate": "1/8", "probability": 0–100 (percent chance to play, default 100), "ratchet": 1, 2 or 4 (repeats in the step)}
      Missing values come from the track ("note", "velocity", "gate"). Use events for melodies, bass lines and chords.
      The gate is the written note length; the sequencer may shorten it for ratchets.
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
    ]
}

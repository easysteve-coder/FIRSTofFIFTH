# Changelog (English)

Notable changes per version. The detailed German changelog, including technical notes, is
[`CHANGELOG.md`](CHANGELOG.md). Versioning: [Semantic Versioning](https://semver.org/).

---

## [1.20.148] — 2026-11-28

- Find sound now also loads Surge XT and Odin 2 sounds: catalog entries without SysEx carry the plug-in state (`zustand`), which FoF applies through the Audio Unit's `jucePluginState`. Works in sound search and for the AI assistant.

---

## [1.20.147] — 2026-11-28

- Find sound: each measured sound now lists how it is built — oscillator (saw, pulse, sine, triangle, wavetable, supersaw, FM, sync, ring mod, noise, sub), filter (low-, high-, band-pass, notch, comb, high resonance), playing (mono, unison, glide, arpeggiator) and effects (chorus, flanger, phaser, delay, reverb, distortion). Read from the patch, searchable and shown on its own line. Odin 2 sounds are now recorded and on the map.

---

## [1.20.146] — 2026-11-28

- Sound map and sliders in “Find sound”: switch between list and map. Similar sounds lie close together, coloured by group; click plays a sound on the channel, drag to move, pinch or +/− to zoom. Six from–to sliders (dark–bright, fast–slow attack, short–sustained, static–moving, mono–wide, clean–noisy) narrow the list, the map and similar sounds. Catalogs gain optional `karte`/`werte` fields; older catalogs still load.

---

## [1.20.145] — 2026-11-28

- AI assistant: guided connection setup (gear → “Set up connection…”, or the hint in the empty chat). Checks macOS, program installed and subscription sign-in step by step, shows the provider’s official command to copy or run in Terminal, and checks again when FIRSTofFIFTH comes back to the front.

---

## [1.20.144] — 2026-11-28

- Codex review 30: static acceptance; three test refinements (withdraw publication count, isolated byte limit, SysEx-before-note order at the adapter), each with a failing counter-check.

---

## [1.20.143] — 2026-11-28

- Catalog SysEx: withdrawing a queued packet never publishes it; packets limited to 128 messages and 32 KB per block (adapter measured: 0.07 ms with 512 notes).

---

## [1.20.142] — 2026-11-28

- Catalog SysEx: queued packets keep their generation and occupancy, stale queued packets are dropped independently, SysEx shares the consumer entry with MIDI, result slots are reserved per ticket.

---

## [1.20.141] — 2026-11-28

- Catalog sound SysEx packets carry a ticket (state and withdraw per ticket, one queued packet); one consumer at a time per instrument queue; adapter and freeze tick integration tests.

---

## [1.20.140] — 2026-11-28

- Instrument queue: the all-notes-off tag uses the full generation (no collision after 65 536 generations or 32 768 occupancies) and is cleared on an instrument change; new adapter, load and freeze-retry tests.

---

## [1.20.139] — 2026-11-28

- Instrument queue: generation and all-notes-off live in one atomic value; a bound receiver never takes MIDI or SysEx meant for a newer instance.

---

## [1.20.138] — 2026-11-28

- Instrument all-notes-off is published before its new generation in one step; render observers are bound to their occupancy and never drain or acknowledge for another instance.

---

## [1.20.137] — 2026-11-28

- Instrument queue: the all-notes-off request is read before the final counter read, so stale note-ons never follow the panic and a request for a not-yet-seen occupancy stays pending.

---

## [1.20.136] — 2026-11-28

- Instrument all-notes-off uses a single occupancy-bound request (no ring entries): kept across bypass off/on, dropped on a new instance, delivered exactly once at block start.

---

## [1.20.135] — 2026-11-28

- Instrument queue: lossless all-notes-off request when the main ring is full; same-block delivery contract documented; mid-block tests sharpened.

---

## [1.20.134] — 2026-11-28

- Instrument queue: pruning compares the effective counters after the first drain, so a 16-channel panic arrives in one block within the shared budget; a final counter read guards output after the second drain; diagnostics counted once per block.

---

## [1.20.133] — 2026-11-28

- Load test now reaches the expensive sort (max 0.10 ms of 1.33 ms, optimized); a panic queued during a block after an occupancy change is delivered in the same block even with a full stale pending list.

---

## [1.20.132] — 2026-11-28

- Freeze: stored and newly drained events are admitted together with one view of session, stop and take; the instrument queue drops stale entries on every occupancy change; combined load measured (max 0.09 ms of 1.33 ms, optimized).

---

## [1.20.131] — 2026-11-28

- Freeze: reserve bounded to 64 events (measured return callback 0.10 ms for eight channels, optimized); inadmissible incoming events no longer evict valid ones; a full pending list drops stale entries before draining.

---

## [1.20.130] — 2026-11-28

- Freeze: stale events are pruned from the reserve before draining; a rejected start or cut is retried on the next pulse; the return callback after a full backlog was measured (0.34 ms of a 1.33 ms block, debug build).

---

## [1.20.129] — 2026-11-28

- Freeze events are drained into a persistent reserve every block; only an output block with the matching take applies them; late events are caught up on the block's sample raster.

---

## [1.20.128] — 2026-11-28

- Freeze: voices ending exactly at an event free their slot; event times are rastered once; a silent voice stolen at its own start never sounds; blocks that cannot output leave events queued and the next output block catches up.

---

## [1.20.127] — 2026-11-28

- Freeze mixes each audio block in segments up to the next event; slot allocation and stealing use the voices still sounding at that sample offset, independent of block size.

---

## [1.20.126] — 2026-11-28

- Freeze: starts at or after a known stop are dropped before touching voices; voice stealing fades the oldest voice from the new start's sample offset, independent of block size.

---

## [1.20.125] — 2026-11-28

- Freeze: events are collected, admitted against a consistent session/end pair, then applied in time order; old-session events never touch new voices; only voices that actually sounded fade at a session boundary.

---

## [1.20.124] — 2026-11-28

- Freeze: session decided after the queue drain, cuts applied in time order and against the actual playback cursor. Test confirms that a stop without a follow-up start already releases the song plan.

---

## [1.20.123] — 2026-11-28

- Freeze: blocks without host time change nothing, starts are bound to their transport session and anchored at their scheduled time, fades keep running across gaps. MIDI caches trimmed at stop.

---

## [1.20.122] — 2026-11-28

- Freeze voices are anchored in host time: no start is lost when the source changes, and tails are judged at the time of the following start. MIDI cache only for playing patterns.

---

## [1.20.121] — 2026-11-28

- Freeze: only the latest source node of a frozen channel renders; a second start in the same block keeps the first one's tail. MIDI: hidden notes no longer use up the read limit; the snapshot cache is playback-only.

---

## [1.20.120] — 2026-11-28

- Freeze playback reworked: every start carries its take; position and audio come from that take only. Slots freed before building the first snapshot; only the channel that saves slots thaws. MIDI snapshot cached per lane; read limit reported separately.

---

## [1.20.119] — 2026-11-28

- Freeze: a start arriving while the old take is still rendering plays from the new take; the slot limit is enforced on every edit path (move, undo) by thawing; takes of deleted channels are released. Dropped-note reports count only audible notes.

---

## [1.20.118] — 2026-11-28

- Follow-up review fixes: Learn keeps working after a burst of parameter changes; freeze memory counted until really released; slot limit kept after freezing; per-source clock for frozen playback; delayed catalog sounds thaw; minimum gates before the note book; export drops controllers past the song end.

---

## [1.20.117] — 2026-11-28

- Logic export: unique loop file names. Export and freeze follow the playback note rules (retrigger, drones, song end). Short MIDI loops follow meter changes; a leading MIDI track switches patterns where its loop restarts. At most 1024 MIDI notes per moment across all tracks. Learn is audio-thread safe and cancels when plug-ins change.

---

## [1.20.116] — 2026-11-28

- Freeze hardened after review: editors close before freezing and any sound change thaws; loading or New cancels running jobs; solo within a channel is respected; works again after a sample-rate change; 1.5 GB memory budget; bounded audio-thread work; frozen tracks no longer use sequencer slots; new Aux outputs thaw; CC tracks keep their instrument awake.

---

## [1.20.115] — 2026-11-28

- MIDI tracks: at most 64 notes per moment and track, duplicates merged; anything beyond is reported in the status bar. Worst case measured: 1024 notes on one pulse take 1.2 ms in the clock thread.

---

## [1.20.114] — 2026-11-28

- Human Feel: NUDGE% per step (earlier/later by up to half a step) and Humanize per track (± ms timing, ± velocity) in the FEEL popover. Applied in playback, Logic export and freeze.

---

## [1.20.113] — 2026-11-28

- Freeze like in Logic: freeze an instrument channel from its menu in the mixer. FoF renders the channel per pattern offline with copies of its plug-ins; the plug-in then stops computing. It unfreezes by itself when anything that affects the sound changes, or when the plug-in is needed (editor, preview, recording). The frozen state is saved with the project.
- MIDI tracks keep their number of bars when the time signature changes; regions beyond the new end are kept, shown dimmed and not played. Changing the loop length while playing follows the time since the pattern started.
- Fixed: Export for Logic could use up playback slots in projects with very many tracks.

---

## [1.20.112] — 2026-11-27

- File ▸ Export for Logic…: a folder with a MIDI file (one track per FoF track, tempo, meters, song order, swing/offset/ratchets baked in, CC lanes as CC), an .aupreset per plug-in, the audio loops and an overview.

---

## [1.20.111] — 2026-11-27

- Measured plug-in hosting cost (separate host vs. in process, about 7 µs per plug-in and block); no multi-core mixer — resting instruments and the in-process option are the effective levers.

---

## [1.20.110] — 2026-11-27

- Per plug-in option “Run in FoF's process”: faster on older Macs, but a crash of that plug-in quits FoF. Default stays the separate system host.

---

## [1.20.109] — 2026-11-27

- Unused instruments rest like in Logic: an instrument no track plays in the current/queued pattern or the song stops computing after 3 s of silence and wakes instantly when needed (setting in Preferences).

---

## [1.20.108] — 2026-11-27

- Learn for CC lanes: press Learn, move the control you want in the plug-in, and it becomes the lane's target (undoable; Esc cancels).
- The CC lane's "NEU" button is now "CENTER" (sets all steps to 64).

---

## [1.20.107] — 2026-11-27

- Dragging effect slots now works on macOS 12 too (move and swap within and between channel strips).

---

## [1.20.106] — 2026-11-27

- A plug-in that is not installed on this Mac now only stays grey itself; on macOS 12 it could block loading of all following plug-ins and playback.

---

## [1.20.105] — 2026-11-26

- Switching the recording track during playback no longer loses the first note on the new track.
- A very short start/stop keeps its stop boundary: pulses after the stop never open a take, and the recorder no longer stays open.

---

## [1.20.104] — 2026-11-25

- MIDI recording now waits for the sequencer to report each pulse instead of trusting the clock; external clock uses the real pulse spacing, a missing pulse ends the take right there.
- Notes played just before disarming are always written; Undo waits while an external stop is taken over; changing the bar count mid-take starts a new take; recording starts where the track becomes audible (track offset).

---

## [1.20.103] — 2026-11-25

- MIDI recording only decides with known timing: Undo during a take first completes it, disarming never opens a new take, notes wait until their pattern is certain; late or out-of-order clock data is reported instead of guessed.
- Note lengths are correct across tempo changes and loop wraps; quick restarts keep their notes and undo order.
- Recording starts when playback becomes audible; earlier notes are reported.

---

## [1.20.102] — 2026-11-25

- MIDI recording follows the sequencer clock exactly: song runs A → B → A keep B's time out of A, the first note after an external start counts, a delayed stop closes with the stop command time.
- A key released right at Stop still counts if it arrives up to 30 ms late; later ones are reported.
- Notes keep the tempo that was playing; waiting takes on one track are written in order, each its own undo step.

---

## [1.20.101] — 2026-11-25

- MIDI recording keeps everything played up to the moment you press Stop; a held key ends there.
- A pattern switch during recording ends the take at the switch, in the old pattern's time signature.
- Switching recording to another track while the first is being edited keeps notes in their own tracks.
- Undo during a drag in the region lane or piano roll waits and says so.
- Lost key events are reported even before the first note is finished.

---

## [1.20.100] — 2026-11-25

- You can reply to an AI proposal with what should change; the AI revises that proposal instead of planning from scratch.

---

## [1.20.99] — 2026-11-25

- MIDI tracks have the delete cross in the track header.
- R toggles recording on the selected MIDI track (audio loop otherwise, as before).
- Choosing an output selects the track, and the keyboard plays the new instrument right away, also after loading an instrument while stopped.

---

## [1.20.98] — 2026-11-25

- MIDI recording, editing and undo no longer overwrite each other.
- Stop and a quick restart give two separate takes; late key events do not leak into the new take.
- A key held at stop ends at the stop time.
- While a take is writing, the region lane and piano roll refuse edits and say so; a gesture in progress and the recording wait for each other.
- Undo during recording first closes the take as its own step.
- Pattern switch, load and new project close the take on its own track or discard it.
- Audio loop channels keep distinct names after a pattern switch.

---

## [1.20.97] — 2026-11-25

- Steps shorter than one pulse in a file are lengthened to exactly one pulse.
- Fill Loop on a full MIDI track no longer marks the project as changed or adds an empty undo step.
- Audio loop tracks keep distinct names in the mixer when the track counter is exhausted.
- A failed pattern paste now says "Pattern not pasted".

---

## [1.20.96] — 2026-11-25

- Swing from a file is limited in the correct unit (the knob's 0–100 %).
- On a full MIDI track, double-click and ⌥-drag no longer select regions or notes that were not created; "MIDI track full" also appears there (at most every two seconds). Fill Loop fills up to the limit and then reports it.
- A held note that no longer fits when recording stops is reported too.
- Rejected files state the reason including the limit; copying or pasting a pattern reports a failure instead of silently keeping the old content.
- Older custom step lengths with five-digit numbers load exactly; lengths shorter than one pulse are invalid everywhere.
- New tracks get the lowest free number when the track counter is exhausted.

---

## [1.20.95] — 2026-11-25

- Tempo and swing from a project file are kept within the ranges of the controls (20–300 BPM, swing 0–100); a file with tempo 0 could crash playback.
- Custom step lengths such as 7/97 of a whole note now load exactly as saved (1.20.94 altered them). The custom length field rejects oversized numbers instead of crashing.
- Nothing is silently cut anymore: up to 1024 regions per MIDI track and 16384 notes per region. A file beyond that does not open and says why; editing, Fill Loop and recording beyond the limit show "MIDI track full".
- The track counter from old files can no longer overflow.

---

## [1.20.94] — 2026-11-25

- Fixed a crash during playback with very short notes (MIDI tracks) or the smallest gate (step tracks) on a track with a negative timing offset.
- Project files with absurdly large numbers now open safely: step lengths, loop length, region and note positions and lengths are brought into range while reading the file, before playback or display see them (at most 256 regions per MIDI track, 8192 notes per region, 64 bars of 4/4 per position or length).

---

## [1.20.93] — 2026-11-24

- MIDI tracks with regions, Logic style: a new track type holding regions with freely placed notes, looping like every FoF track (1–64 bars). Double-click to create a region, drag to move (⌘ finer, ⌥ copy), drag the right edge for length, right-click for Piano Roll, duplicate, fill loop, mute, delete.
- Piano Roll window: keyboard, grid with snap (1/1–1/32, triplets), draw notes with double-click or ⌘-click, move/resize/copy, rubber-band select, delete, transpose, nudge, select all, quantize (Q), velocity lane, note preview, zoom.
- Record from the MIDI keyboard into a MIDI track while playing (overdub in the loop); each take is one undo step.
- File format: new track kind `midi` with `regions`; projects containing MIDI tracks do not open in older versions.

## [1.20.92] — 2026-11-24

- AI assistant plans first: a short plan (style, tempo, patterns with chords, song, tracks with instrument and sound), with questions when needed; answer or change it in the chat, then build it in one go or pattern by pattern. Each track gets up to five matching sounds from the sound catalog. New setting “Way of working”.

## [1.20.91] — 2026-11-24

- AI assistant: a new project gets its own channels (switch to reuse the open project's channels), and the drums can be set to a channel (keeps its kit) or an instrument.

## [1.20.90] — 2026-11-24

- The AI assistant knows the 17 chord progressions from Lizzio and Callipari used by the pad chord dice (name, book and page, degrees).

## [1.20.89] — 2026-11-24

- Chord names on step buttons follow the key (flats or sharps) and take the root from the bass track, so rootless voicings read correctly (e.g. Ab C Eb G over F = Fm9).

## [1.20.88] — 2026-11-24

- Codex uses the model and thinking set in Codex itself by default (switch; off = choose them in FIRSTofFIFTH).

## [1.20.87] — 2026-11-24

- AI assistant: choose the model for Claude Code and Codex (empty = program default), and how long Codex thinks (short, medium, long, very long).

## [1.20.86] — 2026-11-24

- Clearer AI guide (song bars, pattern length, events-only tracks, pausing tracks).
- A track whose instrument channel is missing no longer silences others via solo and never sends to external MIDI.
- AI recipes naming the plug-in a channel already has keep its stored sound, even while it is still loading.
- Own server: optional “Force the recipe form” (JSON schema).

## [1.20.85] — 2026-11-24

- Output, name and colour of a track now apply to that track in every pattern; undo restores all patterns at once.
- AI tracks with the same name in different patterns are now one track row.

## [1.20.84] — 2026-11-24

- The AI chat is wider and its width can be dragged at its left edge; the “Watch” area is larger and can be resized by dragging; the elapsed time now comes first in the waiting line.

## [1.20.83] — 2026-11-24

- FIRSTofFIFTH fixes unambiguous counting mistakes in AI recipes itself and says so in the preview.
- The AI may write hits as step numbers (“on”: [1, 5, 9, 13]) instead of counting characters.

## [1.20.82] — 2026-11-24

- AI recipes write step patterns in groups of four, so models miscount far less; a track may rest for a whole pattern.
- Own server: fixed “answer too large” with streamed answers; answers may now use up to 32k tokens.

## [1.20.81] — 2026-11-24

- The AI chat shows who is active (“Active: Claude Code · claude-opus-5-5”), and the waiting line names who is working.

## [1.20.80] — 2026-11-24

- Mistral joins the AI assistant: choose “Mistral subscription (Vibe)” to send requests through your installed Mistral Vibe.

## [1.20.79] — 2026-11-24

- Moving channel strip and master faders no longer crackles: volume now glides instead of jumping.
- No time limit for the AI any more; it works until it is done or you cancel.
- Watch the AI work: the chat shows what it is doing and for how long, and “Watch” shows its thinking and the answer as it is written.

## [1.20.78] — 2026-11-24

- The AI can extend a pattern: it adds or changes tracks and leaves the others untouched.
- Versions (total recall): before every AI change the whole project is saved as a version; File ▸ Versions … restores any of them.
- The wait for your own AI server can be set (5–60 minutes, default 15).

## [1.20.77] — 2026-11-24

- Assistant settings have a "Notes for the AI" field that goes with every wish (e.g. which instrument plays drums).
- For drums the AI prefers a channel that already plays drums.

## [1.20.76] — 2026-11-24

- Sound search knows about 30 more characteristics heard by the sound model (complex, evolving, aggressive, warm, metallic, glassy, distorted, fat, dreamy, cinematic, retro, …).
- Typos are forgiven in characteristics and sound names; results that match the most words come first.

## [1.20.75] — 2026-11-24

- Sound search: with a sound catalog in "Documents/FoF Klangkatalog", every instrument slot offers "Find sound …". Search by synth, group, character or name; arrow keys play each result on the channel, "Similar sounds" finds sounds that sound alike.
- Catalog sounds reach the plug-in as SysEx (tested with Osirus, OsTIrus, Vavra, Xenia, JE-8086).
- The AI assistant gets matching catalog sounds for each wish and can load them (recipe key "sound").

## [1.20.74] — 2026-11-23

- Mixer slots and level meters no longer flicker when the mouse moves over them.

## [1.20.73] — 2026-11-23

- Codex works with older Codex versions too (fixes "Unknown feature flag" on macOS 12).
- Assistant answers can be selected and copied; right-click a proposal to copy its recipe.
- On macOS 12 the Claude route is labelled as needing macOS 13.

## [1.20.72] — 2026-11-23

- When Codex or Claude Code stops with an error, the chat shows the error code and its message.

## [1.20.71] — 2026-11-23

Codex review 26: safe adoption of AI instruments; server models to choose from.

- Adopting a pattern with new channels sets channels, pattern and playback in one step; nothing changes if a channel cannot be set up.
- A track pointing to a missing instrument channel stays silent instead of playing external MIDI.
- An AI sound only applies to the instrument it was loaded with and survives a plug-in restart.
- Preset and control names must match exactly one item; at most four effects per channel.
- "Check connection" lists the models of your own server to pick from.
- The mixer button hides the chat together with the mixer.

## [1.20.70] — 2026-11-23

AI assistant as a chat next to the mixer; the AI loads instruments and effects and sets the sound.

- The assistant opens as a chat to the right of the channel strips (speech bubble button in the transport bar). Return sends, Shift-Return adds a line.
- No consent prompt before sending. The AI fixes refused recipes by itself, and follow-up messages build on the last proposal.
- The AI knows your installed AU instruments and effects plus the presets and controls of loaded instruments. It can add or re-assign channels, choose a factory preset, set controls and insert effects. Anything FoF cannot find is reported in the chat.
- CC tracks can move a named control of an instrument that is already loaded.
- A note you just auditioned gets its note-off on the MIDI device that got its note-on, even after switching devices.

## [1.20.69] — 2026-11-23

Codex review 24: quitting and undo after a recording.

- Quit answers macOS only after FoF has asked to quit later, also when teardown or saving finishes at once.
- A note you just auditioned on an external track gets its note-off before MIDI is torn down.
- Undo and redo wait while a loop recording is still being finished, also when stopped, with their own hint.

## [1.20.68] — 2026-11-23

Codex review 23: orderly quit.

- Quit (⌘Q) resolves saving first, then stops, sends note-offs and stop and tears MIDI down, even if an external master restarts at that moment; the app ends afterwards (at most after 3 s). Closing the window only stops.
- Undo during a loop recording also ends with a hint while the take is still finishing.
- Generic plug-in editor uses the same size check.

## [1.20.67] — 2026-11-23

Codex review 22: quitting, Undo menu, plug-in windows.

- On quit FoF stops, sends pending note-offs and the stop over the still valid MIDI ports, then tears MIDI down; nothing plays or reconnects afterwards.
- The Undo menu refreshes only after real changes.
- Undo during a loop recording: if stopping finishes the take, FoF only stops and tells you; Undo again removes the take.
- Plug-in windows use the same size check on first open and catch up after full screen.

## [1.20.66] — 2026-11-23

Codex review 21: MIDI teardown, Undo menu, plug-in windows.

- MIDI teardown first disconnects sending and receiving, then removes ports in a fixed order on the main thread.
- Undo menu titles update after each change; each command decides exactly once (loop takes are finished first).
- Plug-in windows apply a size reported while closed when reopened; invalid sizes are ignored.

## [1.20.65] — 2026-11-23

Codex review 20, whole patterns only while stopped, plug-in windows.

- Plug-in windows follow the plug-in when it resizes its own interface.
- Pasting a whole pattern (⌘V) or adopting one from the assistant now requires stopped playback, also with the same meter; steps, lengths, notes etc. stay fully editable during playback.
- The project has its own Undo history: Edit ▸ Undo/Redo, ⌘Z and ⇧⌘Z go to the project (text fields keep their own). Steps touching a meter or a whole pattern are checked first, even inside a combined step: during playback FoF stops and undoes the whole step; while starting or stopping nothing happens (hint, history unchanged).
- Toggling a loop output is named "Track Output" in the Undo menu.
- Fixed a possible hang when tearing down MIDI ports while a MIDI keyboard was sending.

## [1.20.64] — 2026-11-23

Codex review 19: meter Undo without waiting.

- Undo/Redo of a meter change (or of a pasted pattern with another meter) checks first: during playback FoF stops and applies the step at once. If playback is starting or stopping at that very moment, nothing happens, the Undo history stays as it was and the status bar asks to choose Undo again.
- Nothing waits in the background any more: a new or loaded project, later edits and saving can no longer be overwritten by an old Undo step.
- Same-meter patterns can still be pasted during playback (Undo without stopping), but not while starting or stopping.

## [1.20.63] — 2026-11-23

Codex review 18: stopped-only time signature also for Undo and pattern choice.

- Undo/Redo of a meter change stops playback and applies only once it has really stopped; if an external master starts at that moment, it waits for the stop and already applies to the next start.
- Choosing a pattern while stopped is refused (with a hint) while playback is starting or stopping.
- Refused meter, pattern choice and paste show a short hint in the status bar; the grouping dialog stays open with your text.
- A refused edit leaves Undo and Redo untouched.

## [1.20.62] — 2026-11-23

Codex review 17: time signature only while stopped.

- The time signature can only be changed while playback is stopped; during playback the menu says to stop first. No more queued meters.
- Pasting (⌘V) or adopting an assistant pattern during playback works only with the slot's time signature; otherwise nothing is replaced.
- Undo/Redo of a meter change during playback stops first, then applies.
- Project, playback, grid, playhead, plug-in host tempo and saved file always share the same meter and step lengths.

## [1.20.61] — 2026-11-23

Codex review 16: time signature during playback, simple rule.

- Your edit applies to the project at once (meter with converted long steps, pasted/adopted pattern, Undo), exactly as when stopped; save, copy and undo always see the same state.
- Only playback waits: until stop the pattern keeps playing its previous meter and previous converted lengths; the display shows the new one as queued. Stopping no longer changes the project. Own length edits play at once.

## [1.20.60] — 2026-11-23

Codex review 15: queued time signatures rebuilt.

- A queued time signature no longer stores step lengths; long steps are converted at stop from the then current state, so later length edits win. Choosing 3/4 and back to 4/4 during playback leaves all lengths unchanged.
- Replacing a pattern during playback never publishes the new meter, not even briefly.
- A meter is applied at once only when FoF owns the stopped transport; otherwise it is held until stop.
- Saving during playback stays saved after the stop. Copy Pattern includes a queued meter.

## [1.20.59] — 2026-11-23

Codex review 14: one rule for time-signature changes during playback.

- A time signature chosen during playback, from a pasted pattern or from the assistant, takes effect at stop (before, a manual one applied once its pattern stopped playing). Pasted/adopted tracks still play at once.
- Saving during playback stores the chosen time signature and converted long steps.
- Undo/Redo belong to the edit; the stop no longer adds a step or clears Redo. Undoing a paste restores its queued meter.
- "New" replaces the project only while stopped, like Open. Pasting a pattern with external clock arms the next start with it.

## [1.20.58] — 2026-11-23

Codex review 13 of the AI Assistant.

- A pattern replaced during playback plays its tracks at once; its time signature changes at stop, for every slot.
- Queued time signatures (also manual ones) apply in the stop itself, so saving right after contains them. Undo restores a manual queued meter with its own undo step; a normal paste drops the queued meter of the replaced pattern.
- Opening or adopting a project while the clock master is just starting is refused instead of half done.
- A stale save no longer writes the file after another (or the same) project was opened.
- Server requests release their connection; only answers with role "assistant" count.

## [1.20.57] — 2026-11-23

Codex review 12 of the AI Assistant.

- Huge or empty time-signature groupings are recipe errors instead of a crash, also in project files.
- Own server: the answer is counted while it arrives and stopped above 1 MB; only plain assistant text counts; consent shows the full address.
- A save that finishes after another project was opened no longer changes that project. A withdrawn proposal replaces nothing.
- External clock: pattern and project replacement arm the next start only with the finished state; a meter change during a start is queued.
- Undo after two pattern replacements on the playing pattern restores its queued time signature.

## [1.20.56] — 2026-11-23

Codex review 11 of the AI Assistant.

- Out-of-range numbers in a recipe are errors sent back to the AI instead of a crash; one event per step, no duplicate chord notes.
- Adopting a new project re-checks after the save prompt; edits made meanwhile keep the open project. The new project starts on pattern A.
- Replacing the playing pattern with another time signature: tracks switch at once, the meter follows when the pattern stops playing (also for Undo/Redo).
- A pattern proposal defaults to its slot's time signature. Checking runs off the main thread; old answers are cleared when the session changes.
- Consent text lists exactly what is sent and can be revoked per recipient. Only known Claude plans count; process setup is checked before launch.

## [1.20.55] — 2026-11-23

- AI Assistant: new ways — the ChatGPT subscription through Codex (also on macOS 12) and your own OpenAI-compatible server such as Ollama with Qwen (https anywhere, http only on this Mac, consent once per recipient, up to five minutes).

## [1.20.54] — 2026-11-23

- AI Assistant (File ▸ AI Assistant …): describe a project or pattern in words; the AI writes a recipe, FIRSTofFIFTH checks it strictly, shows a preview and sends errors back (at most three requests per wish). Nothing loads before you click Adopt.
- Destination: a new unsaved project with the current instrument channels, or one pattern slot A–P with Undo.
- Way: your Claude subscription through Claude Code (macOS 13+, subscription login checked, consent asked once), or copy and paste into any AI.
- Only the wish, tempo, time signature and channel/plug-in names leave the Mac. The project format is unchanged.

## [1.20.53] — 2026-11-22

- Buffer size simplified: the choice is saved and applied once while stopped; the display always shows the device's actual value.
- A note struck exactly while switching an instrument off no longer sounds afterwards.
- Diagnostics also count plug-in delivery edge cases for effects.

## [1.20.52] — 2026-11-22

- Plug-in delivery: no MIDI in empty render blocks, event offsets kept within the range macOS allows; both counted in diagnostics.

## [1.20.51] — 2026-11-22

- Buffer size: a device or sample-rate change during the switch cancels it cleanly; both input and output must confirm.

## [1.20.50] — 2026-11-22

- Disabled instruments no longer collect held keys.
- Stop/restart ends a loop take even within the same bar; a sample-rate change closes the take cleanly.
- Level meters keep their state when all are re-hosted at once.

## [1.20.49] — 2026-11-22

- A loop take belongs to its transport run; stop/restart ends it cleanly.
- Buffer size changes are bound to the devices involved and saved only when all confirm.

## [1.20.48] — 2026-11-22

- Level meters no longer drop to zero while moving the mouse quickly.
- Keyboard note-offs, pedal release and pitch-bend center always have room and arrive in order.

## [1.20.47] — 2026-11-22

- MIDI to plug-ins is delivered completely and in order again (the per-block limit is removed).
- Keyboard note-offs, pedal-off and pitch-bend center always arrive, only at the instrument that got the note.
- Buffer size is saved only once the device confirms it; no UI stall.
- Loop recording ends cleanly if bar markers stop.
- New level meter diagnostics.

## [1.20.46] — 2026-11-22

- MIDI to plug-ins: the per-block limit counts real deliveries, never holds back note-offs or pedal releases, and applies only to plug-in instruments.
- Only pitch bend, pressure, mod wheel, breath and expression from the keyboard are thinned; bank select, RPN/NRPN and pedals stay complete.
- Loop recording starts and ends exactly at the bar start the sequencer publishes.
- Buffer size changes wait for an incoming start and show the value the device confirmed.

## [1.20.45] — 2026-11-22

- Safer MIDI delivery to plug-ins: at most 128 events per audio block, keyboard pitch bend/pressure/controllers thinned like in Logic (after a plug-in host crash while playing live).

## [1.20.44] — 2026-11-22

- Loop overdub: undo removes exactly the last pass, also at the loop seam.
- Smoother audio timeline: continuous device clock, no gaps or doubled samples when a bar starts slightly early or late; more audio diagnostics.
- Buffer size can only be changed while stopped and shows the size the device confirmed; "Device" restores the original value.
- Reverse, ping-pong and random playback follow device drift smoothly.
- Input monitoring starts only once its buffer is filled and fades out instead of clicking on dropouts.
- Effect drag and drop accepts only FoF's own drags.

## [1.20.43] — 2026-11-22

- Dragging an effect shows a move cursor (copy only with ⌥), and drops are read reliably.

## [1.20.42] — 2026-11-22

- Plug-in editor windows float above the main window like in Logic and only hide when you switch to another app.

## [1.20.41] — 2026-11-22

- Loop recording and playback now follow a smoothed device clock like Logic: no more clicks from timestamp jitter or drift correction. Recording writes every loop position exactly once, playback follows drift smoothly (at most 0.1 %). New setting: I/O buffer size (64–1024 samples). Monitoring uses less buffering.

## [1.20.40] — 2026-11-22

- Input monitoring no longer clicks: the buffer adapts to the devices' packet sizes and learns a little more headroom after a dropout. Right-click on a loop track: Delete Recording. Audio diagnostics now log loop recording resyncs, skipped frames and monitoring jumps.

## [1.20.39] — 2026-11-22

- Input monitoring no longer builds up delay: it starts with the smallest safe buffer and drops any backlog once. Loop header: smaller gate slot, readable Input and Mon buttons. No crash when shortening a loop while it is time-stretched. Finished recordings become their own undo steps before any other command. Learn survives overflow, device loss and multiple keyboards cleanly. Effect drags abort safely if a new instance disappears.

## [1.20.38] — 2026-11-22

- Undo now goes back through any number of loop recordings. Loading a file never overwrites a newer recording. A shortened loop keeps its exact length in every playback path. Learn is bound to the pattern and track and counts keys per device. Dragging an effect to another channel strip only removes the original once the copy has loaded.

## [1.20.37] — 2026-11-22

- A loop recording is now its own undo step (⌘Z no longer removes the whole loop track). Learn listens to the MIDI keyboard and stores chords; the learn target is blue and the Learn button blinks while active. The loop gate has an on/off area like an effect slot. Effects can be dragged between mixer slots: move, swap, ⌥ copy, also between channel strips.

## [1.20.36] — 2026-11-22

- A click anywhere on a track now selects it (blue frame), including CC, loop and collapsed tracks; the MIDI keyboard plays the selected track.

## [1.20.35] — 2026-11-22

- Loop play modes now also work while the loop is time-stretched to a different tempo. Stretching is limited to half to double speed; beyond that the loop is silent with a hint. A collapsed loop track shows its waveform. Slice track triggers are sample-accurate and never hang. Slice lengths follow the loop's time signature; a shortened loop keeps its length across time signature changes. Undo restores all side effects; loading audio files no longer blocks the app.

## [1.20.34] — 2026-11-22

- Shorten a loop in eighths (e.g. 5/8 in a 6/8 project): it then runs in its own length against the bar. Fixed: a loaded file with e.g. 3 bars showed 4 bars after reopening the project.

## [1.20.33] — 2026-11-22

- Load an audio file into a loop track (button FILE, or drop the file onto the waveform) and save the loop as WAV. The loop takes the file's length in bars and plays it in the project tempo. Undoable.

## [1.20.32] — 2026-11-22

- Slice track: a step track can use an audio loop as its output. Each step plays a slice of the loop (C1 = slice 1, C#1 = slice 2 …), velocity sets the level.

## [1.20.31] — 2026-11-22

- Audio loop play mode Granular: a cloud of short grains around the play position, with grain size and spread.

## [1.20.30] — 2026-11-22

- Audio loop play modes: forward, reverse, ping-pong, random slices and glitch (stutter, reverse, jump), with slice length and amount. Always in time; the recording is unchanged.

## [1.20.29] — 2026-11-22

- Audio loop track: the bar count is a drop-down like the MIDI/instrument selector.

## [1.20.28] — 2026-11-22

- Audio loop waveform drawn at full screen resolution.
- Track color: a small window with all 16 colors as swatches (also on macOS 12, where menus showed only names).
- The audio loop track shows its color in the header.

## [1.20.27] — 2026-11-22

- Input monitoring of the audio loop track no longer crackles.
- Fixed a rare crash when MIDI arrived while the engine shut down.

## [1.20.26] — 2026-11-22

- No more “lower security settings” prompt when loading plug-ins: FIRSTofFIFTH now runs outside the app sandbox, like other music apps. Settings and notes are carried over on first launch.

## [1.20.25] — 2026-11-22

- macOS 12: the progress bar of long steps now sits under its own step.

## [1.20.24] — 2026-11-22

- Long steps: choose the display width 1:1 (true to time), ½ or Auto with the ↔ button in the track header.

## [1.20.23] — 2026-11-22

- Play the instrument of the focused track (blue frame) from any connected MIDI keyboard.
- Long steps: the progress bar no longer drifts to the right on macOS 12.

## [1.20.22] — 2026-11-22

- The progress bar now appears only on steps of one bar or longer.

## [1.20.21] — 2026-11-22

- Long steps: the progress bar starts at the left edge of every step again (it was shifted to the right).

## [1.20.20] — 2026-11-22

- Projects are saved as `.fof` files; double-clicking one in the Finder opens it in FIRSTofFIFTH. Older `.json` projects still open.

## [1.20.19] — 2026-11-22

- VoiceOver: each visible step and CC knob is an element with number and value; steps toggle, change pitch (adjust) and offer Edit/Select actions, knobs adjust in steps of 8.
- Long steps: the progress bar restarts on every hit (also when a one-step lane repeats) and, when scrolled into view mid-step, starts at the time already elapsed.

## [1.20.18] — 2026-11-22

- The step lane you click into gets a blue frame; ⌘A acts on that lane.

## [1.20.17] — 2026-11-22

- ⌘A selects all steps of the lane you are working in; ⌘I then edits them together (e.g. set all to one pitch).
- Track header menu: "Select All Steps" and "Edit Selected Steps…".
- Right-clicking a selected step opens the editor for the whole selection.
- The selection bar above the steps is gone; the status bar shows the count and shortcuts (⌘C copy, ⌘V paste, ⌫ clear, ⌘I edit, esc deselect).

## [1.20.16] — 2026-11-18

- Step and CC lanes: the step under the pointer is fixed when you press, so scrolling or zooming during a press can't redirect it; a click counts only when released on the same step.
- CC knobs use the system double-click.
- The playing step only lights its LED over the row (no double-darkened drag source).
- Gestures interrupted by a row disappearing are cancelled cleanly.

## [1.20.15] — 2026-11-18

- CC lanes draw their knob row in one pass and only build what is visible: playback, scrolling and zooming with many CC lanes are several times lighter. Turning a knob and double-click reset work as before.
- Knob caps everywhere are drawn in one pass (same look).
- The audio watchdog asks each plug-in for its latency only once per check, which matters for plug-ins running in their own process.

## [1.20.14] — 2026-11-18

- Each track now draws its row of step buttons in one pass, with one shared click and drag handler; zooming is considerably smoother. Clicking, Option-click, Shift-click, dragging and rubber-band selection work as before.

## [1.20.13] — 2026-11-18

- Mixer: moving a fader, pan knob, mute or solo now only redraws that channel strip instead of all of them — noticeably smoother with many channels.

## [1.20.12] — 2026-11-18

- Step button labels are typeset once and reused, which makes zooming a little lighter.

## [1.20.11] — 2026-11-18

- Step buttons are now drawn in one pass instead of being assembled from many small views: same look, much smoother horizontal scrolling and zooming in large projects.

## [1.20.10] — 2026-11-18

- Much lighter playback display: the position readout and the loop track's live displays no longer redraw the whole window, and only the visible tracks and steps are built. In a 32-track test project the main thread went from fully busy to about a third during playback.

## [1.20.9] — 2026-11-17

- Played-note bookkeeping stays with the right track when tracks are inserted or moved during playback, and MIDI port identities are only remembered once macOS has accepted them.

## [1.20.8] — 2026-11-17

- Adding a track no longer redraws every existing step and row, so the display stays smooth when inserting tracks into a large pattern.

## [1.20.7] — 2026-11-17

- Step LEDs now update per track: a step change on one track no longer re-checks every other track, and adding a track during playback no longer blanks the other LEDs.

## [1.20.6] — 2026-11-17

- Mixer level meters rebuilt on Core Animation layers: much less work per frame, and they pause while the window is hidden or minimized.

## [1.20.5] — 2026-11-17

- Mixer level meters use less CPU: the dB scale is no longer redrawn on every frame.

## [1.20.4] — 2026-11-17

- FoF's virtual MIDI ports are now called "FIRSTofFIFTH" (previously "Vintage Sequencer") and keep a stable identity across launches. Existing Logic projects need the clock destination or MIDI input set to "FIRSTofFIFTH" once.

## [1.20.3] — 2026-11-17

- The main window now opens nearly full screen when no size has been saved yet, and remembers the size you set.

## [1.20.2] — 2026-11-16

- A lane added during playback now joins in sync with the others instead of starting at step 1.

## [1.20.1] — 2026-11-16

- Test-only change; no change in behaviour.

## [1.20.0] — 2026-11-16

- Start/stop rebuilt around a single transport owner: start and stop from an external MIDI clock
  master take effect immediately, even while FoF is busy; switching INT/EXT during playback keeps
  playing.
- A MIDI Start from the master while FoF is playing now stops cleanly (all notes off) and restarts
  from the beginning.
- FoF no longer echoes the master's Start/Stop to its own MIDI output.

## [1.19.1] — 2026-11-16

- The instrument channel strip also shows when output latency compensation is pending or not possible.

## [1.19.0] — 2026-11-15

- Multi-out like Logic: instruments with several outputs get one aux channel strip per output
  ("+" on the instrument's strip). Aux strips have fader, pan, mute/solo, EQ and effects.
- Latency compensation between the outputs of an instrument: all outputs arrive together, also with
  effects of different latency. A new compensation applies when the transport stops.
- Projects with aux channels do not open in older FIRSTofFIFTH versions.

## [1.18.42] — 2026-11-15

- The audio loop track's input level meter is now a slim vertical bar in the track header instead
  of a horizontal bar over the waveform.

## [1.18.41] — 2026-11-15

- Grid lines follow long steps: in 5/4 with quarter-note steps the lane now shows bars of five steps
  instead of what looked like bars of four.

## [1.18.40] — 2026-11-15

- The audio loop track shows the real audio device instead of "CADefau…" when input and output
  are different devices.

## [1.18.39] — 2026-11-15

- Internal: the test suite no longer opens the microphone (it caused audible feedback). The app
  itself is unchanged.

## [1.18.38] — 2026-11-15

- A second safeguard against crashes caused by dead plug-ins: if connecting a channel or starting
  the audio engine fails because a plug-in has died, FoF disconnects that channel and reloads its
  plug-ins instead of quitting. If even the cleanup fails, FoF switches audio off and shows the
  error in the mixer; FoF stays usable and audio returns after a restart.

## [1.18.37] — 2026-11-15

- FoF no longer crashes when a plug-in process crashes: each crashed plug-in is removed from the
  audio engine as soon as macOS reports it, and the affected channels are reconnected and
  reloaded together once all reports are in. Healthy plug-ins are left alone.

## [1.18.36] — 2026-11-15

- No more burst of notes after solo, mute or loading a kit: when an instrument was not rendered
  for a while (another channel soloed, or a plug-in busy loading), the queued notes played all at
  once. Note-ons more than about 85 ms late are now dropped; note-offs, CCs and parameters still
  go out.

## [1.18.35] — 2026-11-15

- Swing is a knob again, but small and without the aluminium plate. Double-click resets it to 0%.

## [1.18.34] — 2026-11-15

- Swing is now a small value field in the transport bar instead of a knob on an aluminium plate:
  drag up or down (Shift: fine), double-click to type.

## [1.18.33] — 2026-11-15

- Tracks playing an instrument channel now always send on MIDI channel 1; the track's MIDI
  channel only applies to external MIDI. Before, an instrument listening on channel 1 stayed
  silent for tracks on other channels, and hi-hat choke groups failed when open and closed
  hi-hat were on tracks with different channels.
- One output menu in the track header: "External MIDI ▸ Channel 01 … 16", the instrument
  channels, and "New Instrument Channel…". The button shows "MIDI 05" or the channel name; the
  separate channel picker is gone.

## [1.18.32] — 2026-11-15

- If a plug-in crashes its out-of-process host, FoF reloads every instrument and effect that was
  running in that process, with its last loaded or saved sound. Before, those channels stayed
  silent until the preset was reloaded. If the same slot crashes again within 10 seconds, FoF
  gives up on it and marks it.

## [1.18.31] — 2026-11-15

- Groupings can now be set per track: in the step-length popover, "Group" takes the track's own
  split in eighths (e.g. 3+3+2 in 4/4); empty means the pattern's grouping. The sum is free, and
  FoF tells you whether it fits the bar or runs against it.
- Step lengths are shown and chosen as note values (1/16, 1/8., 1/12 …) in rows for straight,
  dotted, triplet, quintuplet and septuplet values, bars, group, and a custom fraction field.

## [1.18.30] — 2026-11-15

- Odd time signatures can be grouped freely per pattern, e.g. 7/8 as 3+4, 4+3, 5+2 or 2+2+3
  (common groupings in the time-signature menu, or "Custom…"). The grid shows the groups, and the
  new step length "Group" makes steps follow the grouping in turn (3/8, 4/8, 3/8 …).

## [1.18.29] — 2026-11-15

- Every track can now use long steps (1–3 beats, 1/2/3/4/8 bars in the pattern's time
  signature) from the step-length popover or by dragging the lower handle. Long steps get their
  own display width (automatic or 1–8). Separate pad tracks are gone; existing pad tracks load as
  normal tracks with long steps and sound the same. RND notes (single/chords/mixed) are now set
  per track.

## [1.18.28] — 2026-11-15

- EXS drum kits in the Apple Sampler now honor their exclusive groups and one-shot zones:
  closed and pedal hi-hat cut off the open hi-hat, and one-shot sounds play out regardless of
  the step gate. Reload kits that were loaded before. Loading several EXS kits in quick
  succession no longer crashes.

## [1.18.27] — 2026-11-15

- Audio loop track: the waveform is scaled up (normalized to its loudest point, quiet parts
  lifted) and the input level is shown as a meter with peak hold in the loop area — active while
  monitoring, armed or recording.

## [1.18.26] — 2026-11-15

- New pad tracks (and "Reset" in the step-length popover) are now one bar long in the pattern's
  time signature — in 7/8 a pad step lasts seven eighths instead of a 4/4 bar.

## [1.18.25] — 2026-11-15

- Fixed choosing a track color: the new color now shows right away, and the menu shows the real
  colors. 16 colors instead of 8, plus "Color Wheel…" for any color. Active steps and the lane
  handle take the new color immediately.
- Lane handles swapped: the top handle sets the step count, the bottom one the step length —
  matching the labels at the right edge of the lane.

## [1.18.24] — 2026-11-15

- Each pattern now has its own time signature. Changing it for the playing pattern is queued
  ("4/4 ▸ 7/8") and applies when that pattern starts again. Song scenes count bars in their
  pattern's time signature.
- New option at "PATTERN": switch patterns at the next bar line (default for new projects) or at
  the end of track 1 (as before; older projects keep this).

## [1.18.23] — 2026-11-15

- The position display shows the playing pattern and, when a change is planned, the next pattern
  and the bars until it ("▸ B · 2").
- Groundwork for a time signature per pattern; playback is unchanged.

## [1.18.22] — 2026-11-15

- Tempo and time signature now live in the position display; the BPM knob is gone. Drag the
  tempo up or down (Shift: fine), double-click to type it, or use ▲▼ and TAP.

## [1.18.21] — 2026-11-15

- Position display next to Play/Stop, as in Logic: bar . beat . division . tick, or elapsed time
  (click to switch). Shows the time signature and tempo of what is playing.
- The step-length popover now shows the note value with its duration (e.g. "1/24 · 83.3 ms") and
  the track length in bars, beats and seconds at the current tempo.

## [1.18.20] — 2026-11-15

- Fixed a hang (spinning wheel) when replacing an instrument whose plug-in crashes while being
  unloaded. FoF now survives the plug-in process going away.

## [1.18.19] — 2026-11-15

- Internal checks: measured memory peak of loop pre-stretching, step lengths verified with the
  real clock (16th at 120 BPM = 125 ms).

## [1.18.18] — 2026-11-15

- SoundFont and DLS files now load in the Apple Sampler (they were wrongly reported as missing
  samples); no sample folder is needed for them.

## [1.18.17] — 2026-11-15

- Robustness fixes from a second review: the loop memory budget is enforced atomically, sample
  paths from another Mac are only remapped when the match is unambiguous, and pre-stretched loops
  are discarded if a recording wrote during their computation (also with external clock).

## [1.18.16] — 2026-11-15

- Apple Sampler as instrument: “Apple Sampler: load instrument…” in a channel’s instrument menu
  loads EXS, SoundFont, DLS or aupreset files; the instrument is saved with the project.
- Share sample folders once per Mac (sandbox); projects from another Mac find their samples in
  the shared folders automatically.
- The Apple Sampler has one stereo output (no multi-out).

## [1.18.15] — 2026-11-14

- Audio loops are pre-stretched in high quality while stopped and then play back sample-exact
  without real-time stretching; tempo changes during playback fall back to real-time stretching and
  swap back on the next bar line.
- The clock lead now uses the buffer of the device the audio engine actually plays on.
- The late first note after loading Decent Sampler (4.5 ms) comes from the plug-in itself
  (measured without FIRSTofFIFTH).
- License: GPL-3.0-or-later.

## [1.18.14] — 2026-11-14

- Rolled chords stay within the selected scale: book progressions are used only when all their
  chords fit, colour chords only when they fit, and pentatonic/blues/whole-tone scales get chords
  built from their own notes. Chromatic behaves as before.
- License notices: `LICENSE` (GPLv3) in the repository, and a `Licenses` folder in the app with
  the GPL text, the swift-atomics license (Apache 2.0 with Runtime Library Exception) and third-party
  notices (Signalsmith Stretch/Linear, MIT). Plug-ins and sample content are not part of FIRSTofFIFTH.

## [1.18.13] — 2026-11-14

- Audio loops follow the tempo without changing pitch (time-stretching), also when the time
  signature differs from the recording. The read position is derived from the musical position
  in every audio block, so loops don't drift, even across tempo ramps (measured within 0.9 ms of
  the bar). At the recording tempo, playback stays sample-exact as before.
- Overdubbing is only possible at the loop's own tempo and time signature.
- Uses Signalsmith Stretch (MIT), bundled under `ThirdParty/`.

---

## [1.18.12] — 2026-11-14

- Project time signature (transport bar, below TAP): 2/4 to 7/4, 3/8 to 13/8 and 15/16; change it
  while stopped, with undo.
- Song scenes, audio-loop bar anchors and loop length, the plug-in transport (numerator,
  denominator, bar start), pad-track lengths and the grid's bar lines follow it. Pad lengths keep
  whole bars as whole bars when you switch.
- Pad lengths are labelled in beats and bars of the time signature.
- Projects store the time signature only when it isn't 4/4; older projects load in 4/4.

---

## [1.18.11] — 2026-11-14

- Channel EQ on every channel strip, modelled on Logic's Channel EQ: low cut, low shelf, four
  bell bands, high shelf and high cut. A small curve above the pan knob opens the editor.
- In the editor, drag a point for frequency and gain, ⌘-drag for Q, hold ⌥ for fine control,
  double-click toggles a band, ⌥-click resets it. Per-band values below the curve can be dragged
  or scrolled; cut slopes are 12–48 dB/oct.
- The displayed curve matches what the channel actually sounds like (measured within 0.5 dB).
- Projects store the EQ only when it differs from the default; older projects load with a flat EQ.

---

## [1.18.10] — 2026-11-14

- No more stutter when loading during playback: loading an instrument, inserting or swapping an
  effect, or adding a channel or audio-loop track no longer restarts the audio engine. Only the
  affected channel is rebuilt; all other channels keep playing without a gap.

---

## [1.18.9] — 2026-11-14

- Fixed a crash when switching effects during playback (macOS 12): the plug-in host process could
  crash while FoF re-attached tempo/transport information to a rendering instrument.
- Plug-in sample rate per channel (right-click the channel strip): render an instrument at
  44.1/48/88.2/96 kHz with clean conversion to the output device. Use 44.1 kHz for Decent Sampler
  with 44.1 kHz samples on a 48 kHz device — its own resampling is coarse (measured).

## [1.18.8] — 2026-11-14

- RND on single-note tracks now respects the track's scale (only in-scale notes).

## [1.18.7] — 2026-11-14

- Audio loop track: the track header shows the device being recorded from (or "input off");
  the input popover shows input and output separately with device name, state, channels,
  sample rate and the selected channel (mono/stereo). Always the device the running audio
  actually uses, updated on device changes; warns if the system default now differs or the
  selected channel does not exist on the device.
- Latency compensation uses the latency of the devices actually in use.

## [1.18.6] — 2026-11-14

- Tracks keep a fixed row across all patterns: moving, collapsing, deleting, duplicating and
  inserting affect the same track in every pattern, even when patterns are arranged
  differently. Older projects load unchanged (rows assigned by position); new key `row`.

## [1.18.5] — 2026-11-14

- Plug-in editors: removing a channel or effect while its editor is opening no longer leaves an
  orphaned window; a quick double click opens only one window.
- Internal restructuring (plug-in lifecycle as its own component).

## [1.18.4] — 2026-11-14

- Internal restructuring (audio loop control as its own component). No visible change.

## [1.18.3] — 2026-11-14

- Internal restructuring (audio engine and master bus as their own component). No visible change.

## [1.18.2] — 2026-11-14

- Dropping a dragged track: it now slides straight into the open gap instead of swapping places.

## [1.18.1] — 2026-11-14

- Internal restructuring (audio diagnostics as its own component). No visible change.

## [1.18.0] — 2026-11-14

- Internal restructuring (plug-in parameter catalog as its own component). No visible change.

## [1.17.10] — 2026-11-14

- Reordering tracks works on macOS 12 and is animated: the dragged track follows the pointer,
  the others slide aside to open the gap.
- Plug-in editors open above FoF in full screen on macOS 12 instead of on a new desktop.
- Hosted instruments no longer lose tempo/transport after the audio engine restarts.

## [1.17.9] — 2026-11-14

- Documentation: current write/undo contract per action, updated onboarding notes.

## [1.17.8] — 2026-11-14

- CC targets on effects stay with the chosen effect instance when effects are reordered; if it
  is removed, the target stays open instead of controlling another identical effect. Parameter
  lists refresh when a plug-in changes its parameter tree. Older projects are mapped once on load.

## [1.17.7] — 2026-11-14

- Undo of moving and collapsing tracks restores the exact previous state in every pattern.
- Lower memory use: per-channel buffers are only committed when a channel is created.

## [1.17.6] — 2026-11-14

- Plug-in transport stops exactly at song end (also when the UI is busy); sample position is
  real elapsed time and no longer jumps on tempo changes; pre-scheduled tempo changes apply at
  their boundary. Host callbacks are verified by call counters instead of a periodic repair.

## [1.17.5] — 2026-11-14

- Collapsed tracks show a LED per step like the full grid (active steps lit, playing step
  bright) instead of a frame.

## [1.17.4] — 2026-11-14

- **Collapsed tracks show their steps** in a slim strip aligned with the grid (active steps,
  velocity, playhead; CC values as bars).
- Collapse arrow and drag grip no longer cut off in collapsed rows.
- **Reordering** shows an insertion line in the gap between tracks instead of framing a track;
  no more "+" badge while dragging.

## [1.17.3] — 2026-11-14

- **Rename audio loop tracks** like every other track.
- **Reorder tracks:** drag the grip (≡) at the right edge of a track onto another track, or use
  "Move Up"/"Move Down" in the track menu. Applies to all patterns, undoable.
- **Collapse tracks:** arrow at the right edge or track menu; a collapsed track is a slim bar
  with name and mute/solo and keeps playing. Saved in the preset (optional key `collapsed`;
  older presets load unchanged).
- **64 instrument channels** instead of 16, so more tracks can play hosted instruments and
  audio loops.

## [1.17.2] — 2026-11-14

- **Plug-ins follow FoF's clock:** AU instruments and effects now get tempo, time signature,
  position and play/stop from FoF (like in Logic). Tempo-synced LFOs, delays, arpeggiators and
  sequencers inside plug-ins follow the sequencer, also with external clock.

## [1.17.1] — 2026-11-14

- **CC track target picker:** choose MIDI CC, or first the plug-in (instrument or one of the
  channel's effects) and then the parameter — sorted alphabetically, with a search field.
- **Effects as CC targets:** a CC track can now control effect parameters, sample-accurate.
- **Fix:** the gate knob shows real note lengths; on pad tracks (and other step lengths than
  1/16) it showed wrong values. Stored values are unchanged.

## [1.17.0] — 2026-11-14

- **RND rolls single notes, chords or mixed** on normal and pad tracks. Choose with ▾ next to
  RND (now on all step tracks except drum tracks). Chords come from the same sources as pad
  chords: progressions from Lizzio/Callipari or chords from the track's scale.
- **Editing several steps** now offers the keyboard with single note/chord mode.
- **Fixed chord:** "FIXED" (formerly "ONE NOTE") can hold a whole chord for the track.
- The small duplicate button in the track header is gone; use the track's context menu.
- Preset files: a fixed chord is stored under a new key; versions before 1.17.0 ignore it.

## [1.16.2] — 2026-11-14

- The step width slider in the transport bar now starts in the middle (50 %) on every launch
  instead of restoring the last value.
- All buttons that open a menu now respond on their whole area, not only on their label:
  "MIDI"/"AU" output, chord source "▾", the mixer slot chooser, "+ track", loop bar count.

## [1.16.1] — 2026-11-14

### Review follow-up for 1.16.0

- **Song end without the UI:** at the end of a song all held notes (MIDI and instruments, also
  long gates and drones) end exactly at the planned time and MIDI Stop follows immediately —
  even if the UI is busy.
- **Saving without hangs:** audio loop material is encoded in the background. The state at the
  moment you save is written; edits made meanwhile stay marked as unsaved.
- **External clock:** negative track offsets down to −50 ms now work fully with external clock.
  Track offsets are limited to ±50 ms.
- **Fix:** the audio loop playhead now also moves during playback, not only while recording.
- Internal: more precise render cost measurement, fixed cause of unreliable tests, smaller
  interface between tick path and instrument rack.

## [1.16.0] — 2026-11-14

### New preset format, internal restructuring, macOS 12

- **Preset format changed:** a track's output is now exactly one of MIDI, instrument channel or
  audio loop channel; a channel's source is either an instrument or an audio loop. Invalid
  combinations can no longer be stored. **Presets and projects from before 1.16.0 no longer
  load.**
- **Internal restructuring:** the sequencer engine and the instrument rack are split into
  smaller parts (tick path, snapshot publishing, note output, song planning, output watchdog).
  No change in behaviour.
- **macOS 12** remains the minimum system version.

## [1.15.2] — 2026-11-14

### Review follow-up

- **Transport and song:** every start is its own session (pulse 0, fresh bar grid), even if
  the song had already advanced without the UI; scene changes are matched to the plan that was
  actually played; songs without loop are planned to their end; the song end stops MIDI,
  instruments and loops together at the planned time. External MIDI Start now starts directly
  on the MIDI thread — the first clock pulse plays pulse 0 even if the UI is busy.
- **Timing:** one rule for late ticks across notes, CCs, MIDI clock and loops (clock pulses are
  no longer dropped); negative track offsets work; clock lead covers output buffer, negative
  offsets and plug-in latency and follows device changes.
- **Plug-in latency compensation** per channel (instrument, effects, gate; up to 100 ms).
- **Clock drift:** loop recording and playback follow the real device clock; drift is corrected
  one sample at a time without doubled or empty samples; monitoring keeps its buffer level.
- **Measure latency** (loop input popover → MEASURE): a click through a cable from output to
  input sets the recording offset.
- **Loops:** rows only watch their own channel and do no polling when idle; errors show on the
  affected channel only; erasing a loop and undoing a pass are undoable via Edit → Undo;
  damaged/contradictory loop files are rejected; the memory budget is checked before every
  allocation; saving no longer encodes audio on the main thread.
- **UI:** shared mute/solo buttons on all track heads; pad lengths read "2 bars" in English.

---

## [1.15.1] — 2026-11-14

### Consolidation after the architecture review

No new features. Incorporates a critical review of architecture and timing.

- **Audio loops are safer:** recorded audio is never freed while an audio thread still reads it;
  monitoring no longer overwrites unread samples; undo and clear swap the material instead of
  writing into what is playing; undo after an input dropout no longer copies or restores the gap.
- **Tighter timing:** loops stop exactly on the pulse of a mute, pattern change or song end; the
  song plans up to eight scene changes ahead and keeps switching even if the UI is busy; MIDI
  Start from an external master starts the song like Play and resets the loop bar grid.
- **External clock:** timing now follows the MIDI packet timestamps with a constant lead
  (10 ms + one output buffer), including the very first pulse.
- **Devices:** the audio input restarts after device/format changes; a late microphone
  permission no longer starts the input when it is not needed anymore; loops are converted when
  the output sample rate changes.
- **Projects:** damaged or oversized loop data no longer crashes or allocates huge memory;
  1 GB loop memory budget per project; saving fails visibly if loop audio cannot be encoded;
  loop material that cannot be restored is kept and saved back unchanged; overdubs above full
  scale are stored without clipping.
- **Undo** of "Add Audio Loop Track" also removes the created channel; redo brings it back with
  its audio.
- Measured: 16 loops recording at once, 512 frames at 48 kHz — 0.44 ms median, 0.67 ms p99 per
  block (10.7 ms available).

## [1.15.0] — 2026-11-14

### Audio loop track

**New**
- **Audio loop track** ("Add Audio Loop Track" in the plus menu and the track menu): records a
  loop of fixed length (1, 2, 4, 8 or 16 bars) from the audio input, locked to the sequencer.
  Each audio loop track gets its own mixer channel with effects, fader, pan, solo and meter; the
  loop is shared by all patterns and can be muted per pattern.
- **Record while playing:** REC or the **R** key arms the track; recording starts on the next
  bar and keeps overdubbing every pass until you end it — REC/R again stops at the end of the
  current pass. Short fades at the edges, no clicks.
- **UNDO** removes the last pass (again: redo), **CLR** erases the loop.
- **Input:** one channel (mono) or a channel pair (stereo) of the audio device, **MON** to
  monitor through the channel strip, latency compensation (device latency automatically, plus a
  fine offset in ms).
- **Gate** against noise, at the input (before monitoring and recording), before or after the
  fader; threshold, release and hold adjustable.
- The microphone is only active while a track is armed, recording or monitoring. macOS asks for
  permission the first time.

**Limits**
- No time-stretching: if the sequencer runs slower than when recorded, the rest of each bar is
  silent; faster, the end of each bar is cut. At most 120 s.
- Input and output must run at the same sample rate.

**Preset format:** new optional keys `audioLoop` (track, channel settings) and `audioLoops`
(audio, Apple Lossless 24-bit as Base64). Older versions load such files; the audio loop track
appears there as an empty step track, its channel without an instrument.

---

## [1.14.0] — 2026-11-14

### Song lane and 16 patterns

**New**
- **Song lane** above the tracks: chain scenes, each a pattern and a length in bars (1–64).
  Click a scene to choose its pattern and length; right-click to duplicate, move or delete; all
  with undo. The playing scene lights up.
- **Song mode** (ON/OFF): Play starts with the first scene; patterns change exactly on the bar
  line, regardless of how long track 1 is. Two scenes in a row with the same pattern play
  through without restarting it. **LOOP/END** per song: start again or stop at the end.
- **16 patterns (A–P)** instead of 4, in two rows in the transport bar. ⌘1 … ⌘9 select A … I;
  J … P are in the *Sequencer* menu.

**Changed**
- Pattern switching via CC now uses steps of 8: 0–7 = A, 8–15 = B … 120–127 = P (previously
  0–31 = A … 96–127 = D). If you switch A–D from a controller, adjust its values.
- While the song plays, the pattern buttons have no effect — the scenes choose the pattern.

**Preset format:** new optional key `song`; files now contain 16 patterns. Older versions load
them, ignore the song and show only A–D.

---

## [1.13.19] — 2026-11-14

### Pad tracks: own width, own look

**New**
- Pad tracks have their own grid width: the ↔ button in the track header sets 1 to 8 step widths
  per pad step, with undo. The width only affects the display — the step length stays as it is.
  New pad tracks start at double width.
- Pad tracks look different from step tracks: a PAD badge in the track header, pad steps with a
  gradient in the track colour fading to the right (the sound sustains) and a coloured outline.

**Preset format:** new optional key `padWidth` (only on pad tracks with a width other than 1).
Older versions ignore it.

---

## [1.13.18] — 2026-11-14

### Drag pad step length with visual feedback

**Fixed**
- Pad tracks: the step length could not be dragged with the top handle (dot) — the drag
  distance was computed in real time and was unreachably long for 1 → 2 bars. Now each step
  width of drag changes one length level (1/4 … 8 bars).

**New**
- Every pad step shows its length ("2 T" = 2 bars) in the top right corner, updated live while
  dragging. While dragging the handle, the length is also shown large next to it.

---

## [1.13.17] — 2026-11-14

### Track header: whole buttons clickable, right-click anywhere

**Fixed**
- Buttons in the track header only reacted to clicks on their label. The whole button now
  responds.
- Right-click opened the track menu only on buttons. It now opens anywhere on the track header,
  including empty areas; the same applies to CC tracks.
- Loading some instruments (e.g. UADx Opal, Odin 2) made macOS ask whether to lower the security
  settings for FIRSTofFIFTH. Cause: FoF runs in the App Sandbox and these plug-ins do not declare
  themselves sandbox-safe. FoF now carries the entitlement Apple provides for plug-in hosts
  (`temporary-exception.audio-unit-host`).

**Changed**
- Pad tracks: RND rolls chords immediately; the small ▾ button next to it selects the chord
  source (previously: press and hold RND).

---

## [1.13.16] — 2026-11-14

### Pad tracks for pads and drones, chord rolling, hold, one note per track

**New**
- **Pad track** ("Add Pad Track" in the plus menu and in the track context menu): steps from a
  quarter note up to 8 bars (1/4, 1/2, 3/4, 1, 2, 3, 4, 8 bars), legato, for pads, drones and
  ambient sounds. Polyrhythms still work, e.g. 3 steps of 3 bars against 4 bars. Steps are shown
  compactly in the grid; a bar shows the progress of the playing step. A new pad track has 4
  steps of 1 bar.
- **Roll chords:** RND on a pad track rolls chords in the track's key (SCL root), with a bass
  note and smooth voice leading. The source can be a random progression from the books by
  Lizzio (*Chord Progression Codex*) and Callipari (*Illustrierte Harmonie*), a specific
  progression (e.g. pop net, Andalusian, epic, "god chords", spooky, line cliché, falling
  fifths, Neapolitan, hexatonic, twelve-bar blues; source and page in the tooltip), or chords
  from the track's scale.
- **Hold** (step edit card): the step plays no new note but extends the previous step's sound
  by its length. Works on all step tracks.
- **One note** (step edit card): every step of the track plays the same note, e.g. a kick. The
  steps keep their own notes and get them back when switched off.

**Preset format:** three new optional keys (`pad`, `hold`, `fixedNote`). Older versions still
load such files but play pad tracks as normal tracks with long steps, hold steps with their own
notes, and ignore the fixed note.

---

## [1.13.15] — 2026-11-13

First public release (GPL-3.0).

**Changed**
- **App icon:** shows the sequencer itself — three tracks of step pads in amber, blue and
  magenta with 4, 5 and 3 steps across the same width.

---

## Earlier versions (summary)

### 1.13.0 – 1.13.14 (November 2026): Audio Unit hosting

- **1.13.14** Audio diagnostics recorder (Help menu), output watchdog at 4 Hz, narrower step
  length/count column.
- **1.13.13** Hardened event hand-over to hosted instruments (scheduling contract, work limit,
  occupancy epochs, load tokens, parameter binding).
- **1.13.12** Drone steps: a note holds for the whole track length.
- **1.13.11** Watchdog for the audio output (stopped engine, missing blocks, NaN).
- **1.13.10** Window header and transport bar tidied up; app menu and program name.
- **1.13.9** CC tracks can drive instrument parameters; buttons with full click area.
- **1.13.8** Pitch drag without jumps; ⌥-drag edits velocity.
- **1.13.7** Fixed a silent second instrument channel and blurry UADx editors; output button.
- **1.13.6** Output selection visible in the track header.
- **1.13.5** Channel strip operation as in Planarium; editors of Apple effects.
- **1.13.4** Whole step pad clickable; right-click opens the step edit card.
- **1.13.3** Better text contrast on dark surfaces.
- **1.13.2** App icon.
- **1.13.1** Mixer with channel strips, master bus, meters, solo; output selection per track.
- **1.13.0** Audio Unit hosting: instrument rack with effect chain per channel.

### 1.12 (July – November 2026): real-time engine and interface

Clock on a dedicated real-time thread instead of an AVAudioEngine tap; lock-free playback
snapshot with hazard pointers; real-time-safe random numbers and MIDI sending; deferred
note-offs; command layer with identity-preserving undo; GUI revisions (step lighting, lane
viewport, zoom limits, material design); track colours.

### 1.0 – 1.11 (March – July 2026): foundations

Polyrhythmic step sequencer with per-track step count and step length, patterns A–D, chords,
velocity, gate, probability, ratchets, scale quantisation, internal and external MIDI clock,
MIDI learn, presets as JSON, lane model with CC lanes, English/German interface.

# Changelog (English)

Notable changes per version. The detailed German changelog, including technical notes, is
[`CHANGELOG.md`](CHANGELOG.md). Versioning: [Semantic Versioning](https://semver.org/).

## [1.20.486] — 2026-12-21

- Smaller app bundle: removed a stray profiling file.

## [1.20.485] — 2026-12-20

- Offline bounce (faster than real time) for songs made of linear audio tracks with effects, EQ, fader and pan;
  other material still bounces in real time.

## [1.20.484] — 2026-12-20

- Bounce no longer stops when one track ends earlier than another.

## [1.20.483] — 2026-12-20

- Cycle in the ruler works like Logic: upper half sets, moves, resizes and toggles the cycle; lower half locates.
- The pattern lane's plus button offers shown, new or existing patterns; bounce shows the cycle's bars.
- Narrow regions keep a clickable take counter; sample-rate mismatch hints name both rates.

## [1.20.482] — 2026-12-20

- Fixed a crash after recording on Retina iMacs (oversized drawing surfaces in the arrangement are now tiled).
- Sample rate can be chosen in Settings ▸ Audio.
- Bounce names the reason when it stops, and no longer aborts on small timing jitter of some interfaces at 96 kHz.

## [1.20.481] — 2026-12-20

- Plug-in parameter automation (Off/Read) for a first set of safely restorable targets; hand-set sound is kept on save.
- Region ▸ Tools menu and a Set Up Tools window; drum-to-MIDI results keep channel 10 and pick an instrument before import.
- New MIDI/step tracks choose their instrument when created; linear MIDI headers show an output button.
- Mute a loop in a single pattern from the arrangement loop row; importing over a used loop offers a new track.

## [1.20.480] — 2026-12-20

- Loop tracks keep playing next to backing tracks until the first pattern is placed in the arrangement.
- The record key and R start a free first loop take like the pedal.
- Pattern clips have a context menu (open, rename pattern, duplicate, choose pattern, delete); new clips match the
  pattern length. Set Cycle to Region for MIDI regions.
- Clearer wording (Open Project…, Import Audio File…), no permanently disabled controls, Bounce names the reason.

## [1.20.479] — 2026-12-20

- Save and load channel strip settings (.fofstrip) and plug-in presets (.aupreset, Logic compatible).
- Fixes for beat-length loops: cleared spontaneous takes drop their length, no lost first beat, re-arm after stop,
  restart-at-downbeat records from the downbeat.

## [1.20.478] — 2026-12-20

- Loops with their own length in beats (e.g. 5/4 over 4/4): two pedal taps set start and end on beats, or preset beats
  and repeats in the length menu; free-running or restarting at each downbeat.

## [1.20.477] — 2026-12-20

- The pedal learn window shows a sustain pedal.

## [1.20.476] — 2026-12-20

- With linear audio or MIDI on the timeline, Play always plays the song to the end, also with the editor focused.
- Fixed a freeze after dragging a pattern clip with a mouse (always-visible scroll bars); FoF uses overlay scroll bars.

## [1.20.475] — 2026-12-20

- Effect menu recognises well-known designs (1176, LA-2A, Fairchild, plate, spring, Pultec …); assign your own category per
  plug-in under Assign Category.
- Right-click on a loop track recording (also empty) offers Import Audio File.

## [1.20.474] — 2026-12-20

- Free first loop recording now shows a pulsing red frame with "REC FREE" and elapsed time; the record key lights up.
- Redesigned pedal learn window. Audio diagnostics delete recordings older than 7 days.

## [1.20.473] — 2026-12-20

- Show/hide arrangement (G), pattern editor (E) and mixer (X) individually; unified control-bar icons; draggable dividers
  at six places; consistent menu wording (Codex package 15).
- Deleting the last track that plays an instrument removes its channel strip (undoable with plug-in state); mixer
  deletion is undoable too. New projects start empty instead of with four step tracks.
- Up to 8 sends per channel strip (was 2); the mixer shows used slots plus one free slot. Older versions keep only two.

## [1.20.472] — 2026-12-20

- Arrangement bar below the timeline shows only the hint plus snap and zoom when nothing is selected (no duplicate
  position/cycle fields); the pattern tile column is gone – right-click a free spot in the Patterns row for New Pattern Here, Insert Pattern
  Here and Show Pattern in Editor.
- Zooming no longer stalls playheads: sliders scale the existing view while dragging and lay out once on release
  (per step up to 125 ms → under 16 ms).

## [1.20.471] — 2026-12-20

- Looper revised: one project pedal that drives the selected loop track, learn window from the track context menu
  (repeatable, the learn tap no longer triggers anything), header shows FREE / tempo · bars / PLAY / END, deleting a loop
  track removes its channel (undoable), right-click on the recording to delete it or undo/redo the last pass.
- Step width, zoom and track height sliders coalesce updates; playheads stutter less while dragging.
- File format: optional project key `looperPedal`; older per-channel pedals are migrated on load.

## [1.20.470] — 2026-12-20

- Audio diagnostics log looper pedal taps and loop record toggles with their origin.

## [1.20.469] — 2026-12-20

- Looper pedal: hysteresis and debounce against phantom taps; very short free phrases repeat to fill a bar instead of
  setting a very fast tempo.

## [1.20.468] — 2026-12-20

- Tools: preview before every apply, all-or-nothing apply, times follow the project tempo map, cancel stops child
  processes, working files are removed, programs only from the tool folder.

## [1.20.467] — 2026-12-20

- Tools: MIDI results become a new linear MIDI track; tempo results show a preview (half/double tempo, shift by a beat,
  align the region to the bar). New example tools: drum split (kick, snare, toms, hi-hat, cymbals) and drums to MIDI.

## [1.20.466] — 2026-12-20

- Tool interface 1 (public, `Docs/WERKZEUGE.md`): run user-installed tools such as stem separation or tempo detection
  on an audio region (right-click ▸ Tools); results come back as new tracks, tempo and markers in one undo step.

## [1.20.465] — 2026-12-20

- Looper fixes: free take on a second empty loop track, double-tap stop leaves no overdub, overdub never runs on
  after a delayed second tap and never starts before the tap.

## [1.20.464] — 2026-12-20

- Punch (cycle locators) and selectable cycle takes for linear audio and MIDI tracks.
- Looper pedal: overdub starts and stops exactly on the pedal tap.
- Fixed a crash when loading/creating a project or deleting a bus after routing a sleeping instrument's output and
  send to the same bus.

## [1.20.463] — 2026-12-19

- Looper: free takes record the tapped track's own input; a device dropout discards the take; double tap or hold right
  after closing discards it with its tempo; phrases above 300 BPM are rejected.

## [1.20.462] — 2026-12-19

- File ▸ Bounce… (⌘B) exports the arrangement or active cycle to WAV or AIFF in real time, optionally with stems
  for audible channels, buses and aux returns, normalized to the master peak.

## [1.20.461] — 2026-12-19

- Looper pedal (step 2): free first take without a preset tempo. On an empty project the first tap records at once,
  the second closes the loop exactly there and starts playback; the project tempo adapts (70–140 BPM).

## [1.20.460] — 2026-12-19

- When playback is stopped, you can route instruments, loops, audio tracks and aux channels directly to a bus for
  shared volume control and effects. Deleting the bus routes its channels back to the master; undo restores them.

## [1.20.459] — 2026-12-19

- Looper pedal: learning now remembers device and channel, so a second keyboard's sustain pedal no longer triggers
  it. Holding to clear while stopped no longer starts playback first; hold length follows the pedal's own timing.
  Without a loop track in the playing pattern, the pedal does nothing.

## [1.20.458] — 2026-12-19

- Looper pedal (step 1): control a loop track like a loop pedal – tap to record/play/overdub, double tap to stop,
  hold to clear (undoable). Right-click the loop channel strip ▸ Learn Looper Pedal.
- Plug-ins without their own interface now show grouped knobs, switches and menus. Hold Option while dragging for
  fine adjustments or double-click to restore the default when available.
- The effect menu in the mixer lists effects by type and manufacturer, like Logic.

## [1.20.457] — 2026-12-19

- Editing a hold value while the pedal is down applies the new value at once.

## [1.20.456] — 2026-12-19

- Controller assignment fixes: controllers and notes keep their played order, hold picks up edited values, held pedals
  reset reliably when an assignment changes.

## [1.20.455] — 2026-12-19

- Controller assignment fixes: own event queue (held notes always release), held pedals released when an assignment
  changes, no extra toggle when editing values while the pedal is down.

## [1.20.454] — 2026-12-19

- Controller assignment fixes: no inherited values, duplicated channels control on their own, no stuck notes with
  sostenuto and other switch pedals, button release survives a full queue, learning cancels when its plug-in goes away.

## [1.20.453] — 2026-12-19

- Controller assignments: keyboard pedals and knobs control plug-in parameters live, including effects
  (Window ▸ Controller Assignments…, ⌥⌘K, or right-click a channel strip ▸ Assign Controller). Button, toggle, hold
  and continuous behaviour, several targets per controller, optional pass-through to the instrument, saved with the
  project, undoable.

## [1.20.452] — 2026-12-19

- Group drag never moves regions against the drag direction.

## [1.20.451] — 2026-12-19

- Clipboard and group-drag fixes: a blocked cut keeps the clipboard, context-menu paste goes to the clicked track,
  group-drag preview shows the limit, no region shortcuts while the divider has keyboard focus.

## [1.20.450] — 2026-12-19

- Region snap (Off, 1/16, Beat, Bar) next to the zoom sliders; ⌥ while dragging moves freely.
- Dragging one of several selected regions moves them all, as one undo step.
- Copy, cut and paste regions (⌘C, ⌘X, ⌘V); paste goes to the start position.

## [1.20.449] — 2026-12-19

- Audio splits are frame-exact at every tempo; arrow keys move a region again after undo; clearer hint when a MIDI
  split would leave a part shorter than a sixteenth.

## [1.20.448] — 2026-12-19

- Region editing fixes: right-click acts on the clicked region, no too-short MIDI split parts, no joining of muted
  with unmuted regions, frame-exact audio splits, commands ignore regions that no longer exist.

## [1.20.447] — 2026-12-19

- Region editing on linear audio and MIDI tracks: multi-select with ⇧/⌘-click, new Region menu with Split at Start
  Position (⌘T), Join (⌘J) and Repeat (⌘R); Delete removes the whole selection. Each is one undo step.

## [1.20.446] — 2026-12-19

- Step rows: hidden notes in trimmed MIDI regions no longer push audible notes out of the preview; a rejected click
  ends the click sequence.

## [1.20.445] — 2026-12-19

- Step rows: clicks select only when press and release hit the same alias; double-click opens only on the same alias;
  no marks past a clip's end; VoiceOver focus at the alias position.

## [1.20.444] — 2026-12-19

- Step rows in the arrangement: accurate previews for odd step lengths and trimmed MIDI regions, grouping changes show
  at once, lighter drawing for large arrangements, better VoiceOver labels.

## [1.20.443] — 2026-12-19

- Step tracks in the arrangement: each step track now has its own row below the pattern track, like in Logic. Pattern
  clips appear there as aliases with a preview of their steps or notes and follow every pattern edit. Click selects,
  double-click opens the pattern; the arrow in the pattern track header hides the rows.

## [1.20.442] — 2026-12-19

Internal: stricter tests for pattern switching from an empty pattern and for the audio track minimum height.

## [1.20.441] — 2026-12-19

- Very short regions no longer overlap at the smallest zoom; the MIDI trim handle stays until release.
- Audio tracks keep at least their normal height so their header controls stay visible.

## [1.20.440] — 2026-12-19

- Arrangement track height: a second slider (up/down arrow) makes tracks lower or up to four times taller.
- "End of track 1" with an empty pattern: a cued pattern switch now happens at the next bar line.
- The last track can also be deleted from its context menu.
- "Fit the whole piece" always scrolls back to the start.
- At the smallest zoom, short regions no longer overlap.
- An open color window no longer changes a track that was deleted in the meantime.

## [1.20.439] — 2026-12-19

- Linear audio and MIDI tracks have a selectable color (click the color strip or use "Color …" in the context menu).
- The arrangement width is adjustable: slider, "Fit the whole piece" button and trackpad pinch.
- The last step track can be deleted, leaving a pure audio/MIDI project.

## [1.20.438] — 2026-12-18

Arrangement: the left header column was cut off as soon as a linear audio track existed. The track header now fits; the
load-file key is a folder icon next to m/s.

Internal: audio diagnostics query the output device once per probe.

## [1.20.437] — 2026-12-18

Audio diagnostics attribute overloads to the correct device after a device switch.

## [1.20.436] — 2026-12-18

A late device notification for a previous audio input no longer interrupts the current input (and a running recording).
Audio diagnostics stay off after being switched off.

## [1.20.435] — 2026-12-18

Fixed a hang that could occur when an audio device changed (for example after waking from sleep) while FIRSTofFIFTH was
tearing down an audio engine.

Internal: end-to-end tests check both exports track by track.

## [1.20.434] — 2026-12-17

Internal: further end-to-end checks (audio file reference, export contents independent of the renderer, focus after
loading).

## [1.20.433] — 2026-12-17

Internal: stronger end-to-end tests for saving, reopening and exporting arrangement projects.

## [1.20.432] — 2026-12-17

Internal: end-to-end tests for opening, editing, saving and exporting converted and new arrangement projects.

## [1.20.431] — 2026-12-17

The growing waveform of a running linear audio recording keeps pace with the playhead, also under external clock.

## [1.20.430] — 2026-12-17

Linear audio regions in the arrangement are drawn and edited with the written tempo points and the project tempo, also
under external clock.

## [1.20.429] — 2026-12-17

The arrangement timeline is always as wide as the project including linear tracks, regardless of focus or armed
recording.

## [1.20.428] — 2026-12-17

The old section-based arrangement view (section strip, per-track rows and cells, scene editor) has been removed; the
arrangement always shows the new timeline.

## [1.20.427] — 2026-12-17

Only the armed loop tracks that no longer play are disarmed; the others keep recording. If no recording is left, the
count-in is skipped.

## [1.20.426] — 2026-12-17

An armed audio loop track no longer records when nothing that plays still uses its channel (for example after the AI
replaced the pattern); it is disarmed with a notice before playback starts and after a pattern swap.

## [1.20.425] — 2026-12-17

The arrangement is switched on. New projects, app start, opened files, AI projects and DAWproject imports use the new
arrangement view: ruler with cycle, marker, tempo and time signature lanes, linear tracks and a single pattern track
with clips. Older project files are converted when opened, with one notice if anything cannot be carried over. Files
are saved in the new format, which older FoF versions cannot open.

## [1.20.424] — 2026-12-17

Internal: arrangement review fixes (pattern view rows after a pattern loop start, MIDI region at the end of the range).

## [1.20.423] — 2026-12-17

Internal: review fixes for the arrangement (new MIDI regions at the right bar, pattern view rows follow the audible
position, ↑/↓ select existing clips and markers).

## [1.20.422] — 2026-12-17

Internal: linear regions, piano roll, pattern view rows and channel automation follow the arrangement's tempo and time
signature map; arrow keys move the selected clip or marker.

## [1.20.421] — 2026-12-17

Pattern tiles in the arrangement: a dragged tile that returns to its start no longer acts as a click, and a click no longer
blocks the next drag. Internal: bar numbers no longer overlap at very short time signature sections.

## [1.20.420] — 2026-12-17

Internal: third round of review fixes for the new arrangement view (cancelling tile drags from the first click, ruler
draws only the visible part, no invalid drop target at the far end).

## [1.20.419] — 2026-12-17

Internal: second round of review fixes for the new arrangement view (cancelling drags, exact bar hits at any zoom, tempo
field precision, very late cycles, tiny clips, redraw cost, play start for VoiceOver).

## [1.20.418] — 2026-12-17

Internal: review fixes for the new arrangement view (bar hit-testing with mixed time signatures, resize handle, cancelling
gestures, time signature grouping, inspector values after undo, ruler for long pieces, accessibility of position and cycle).

## [1.20.417] — 2026-12-17

Internal: first version of the new arrangement view (ruler with cycle, markers, tempo and time signature lanes, one
pattern track with clips, inspector), shown once the arrangement is switched on.

## [1.20.416] — 2026-12-17

Freeze keeps the playback track order within a pulse (no extra note when two tracks share an instrument and pitch).

## [1.20.415] — 2026-12-17

Export: steps with fractional lengths at a tempo change are placed exactly as played; rolling out a clip no longer loses a
note that is due right before a section change.

## [1.20.414] — 2026-12-17

Export: negative nudge right after a tempo change and delayed CC values across a tempo change land where FoF plays them;
very long pauses are split correctly in MIDI files.

## [1.20.413] — 2026-12-17

Internal: arrangement export for Logic and DAWproject as one finite pass with separate marker, time signature and tempo
lists (active once the arrangement is switched on).

## [1.20.412] — 2026-12-17

DAWproject import: a time signature change extremely far out is refused instead of crashing; clips lost to rounding are
reported.

## [1.20.411] — 2026-12-17

DAWproject import is more robust: extreme values give a message instead of a crash, late note tracks are kept, notes lost
to rounding and invalid MIDI channels are reported, an import without notes is refused.

## [1.20.410] — 2026-12-17

Internal: opening older files, the AI assistant and the DAWproject import can produce the new arrangement (switched on
later together with the new interface).

## [1.20.409] — 2026-12-17

Internal: faster layout of very large arrangements.

## [1.20.408] — 2026-12-17

Internal follow-up fixes: seamless loop setting survives save/load with trailing material, faster resolution of large
arrangements, stricter conversion checks.

## [1.20.407] — 2026-12-17

Internal follow-up fixes to the arrangement file format: full validation before replacing or restoring, limits on tempo
points and tracks, conversion checks.

## [1.20.406] — 2026-12-17

Internal: file format for the arrangement (`arrangement` v1 plus a guard in `song` that older versions refuse); strict
reading; conversion of older songs is built but switched on later.

## [1.20.405] — 2026-12-17

Internal follow-up fixes to the arrangement command path (validation, marker-only undo, start position).

## [1.20.404] — 2026-12-17

Internal: the arrangement gets a single owner and a command path with validated candidates and one undo step per edit.

## [1.20.403] — 2026-12-17

Internal follow-up fixes to locating and song entry during playback.

## [1.20.402] — 2026-12-17

Internal fixes to locating during playback: the path to a jump is replanned from the confirmed position, a jump only
counts as done when its own step played, long finite songs plan to their end.

## [1.20.401] — 2026-12-17

Internal fixes to the technical boundary (Codex review): locating no longer skips an upcoming meter/tempo change, meter
changes in the arrangement are mandatory edges, loop recording checks the playing arrangement.

## [1.20.400] — 2026-12-17

Internal: a meter or tempo change inside a clip is a technical boundary in the playback core; tracks and MIDI recording
continue without a new musical activation.

## [1.20.399] — 2026-12-17

Internal: in the arrangement, each track's position and phase come from the new plan (clip phase, position across a
meter change inside a joined clip). Unchanged for older projects.

## [1.20.398] — 2026-12-17

Internal follow-up: open recording runs count bars on the meter map, a new arrangement model recomputes its end, the
playback version is built once per input state.

## [1.20.397] — 2026-12-17

Internal follow-up: all playback readers use one playback version; independent clips restart their phase on every pass
and inside the cycle; the old endless loop stays separate from the cycle; the end follows all tempo and meter points.

## [1.20.396] — 2026-12-17

Internal: playback can play an arrangement from the new model (clips, gaps, tail, cycle); two adjacent clips of the same
pattern restart like in Logic. Not yet editable or saved.

## [1.20.395] — 2026-12-17

Internal: playback plan derived from the new arrangement model, verified against current playback; not used yet.

## [1.20.394] — 2026-12-16

Internal follow-up on the arrangement model: seam continuation compares tempo per session, cycles inside the silent tail
are kept, tempo points only on representable bar starts.

## [1.20.393] — 2026-12-16

Internal follow-up on the arrangement model: seam continuation only where playback merges today, clips continue across
inner meter/tempo points, linear-only projects keep their meter, stricter validation and full meter encoding.

## [1.20.392] — 2026-12-16

Internal groundwork for the new arrangement (one pattern track with clips, markers, meter and tempo points, cycle) and
the conversion of older projects; not yet visible, file format unchanged.

## [1.20.391] — 2026-12-16

Timeline follow-up: region edits and audio arming are applied atomically against an external start; switching to
external clock during playback extends the end; tempo growth ignores section tempi set during playback; imports read
the output rate fresh; very long timelines are bounded for drawing.

## [1.20.390] — 2026-12-16

Timeline follow-up: under external clock audio length is converted at the fastest tempo so it is never cut; audio edits
reach a master start even when it arrives in between; tempo changes during playback only rescale what existed at start;
switching back to internal clock drops the prepared length; an armed loop recording can always be switched off; imports
after removing the last audio track use the current output rate; very long timelines draw only visible bars.

## [1.20.389] — 2026-12-16

Timeline follow-up: changes to regions, record arming or the song re-prepare a pending external-clock start (fixes a
crash when removing a region behind the last section); a faster tempo extends the end so audio is not cut; cycles may
lie behind the last section; very short audio counts as content; pattern, loop and performance recording are blocked in
a project of linear tracks only; ruler, start marker, cycle band and playhead follow the playback timeline; the first
drop into a fresh project uses the audio engine's own rate.

## [1.20.388] — 2026-12-16

Timeline, step 1: audio and MIDI tracks play in the arrangement without any section. A project made only of linear
tracks plays from the start position and stops at the bar after the last region, with no pattern sounding. Regions
beyond the last section play to their end while patterns stay silent there. With a linear track armed, playback runs until Stop. The first audio file dropped into a fresh project no longer fails
while the audio device is not running yet. Project files are unchanged.

## [1.20.387] — 2026-12-16

Follow-up on MIDI CC curves: a lost value (panic, instrument off/on) is resent once; at most four CC per instrument and
pulse, leaving queue room for notes; curves need a loaded, active instrument; deterministic choice over the limit of 64;
"Clear All Points" empties a CC curve; export dialogs name channels whose CC curves are not exported yet.

## [1.20.386] — 2026-12-16

Plan B3, step 2: MIDI CC curves play back. Add them via "+" → "MIDI CC…" on instrument channels. A CC track in any
pattern sending the same controller to the same instrument takes priority (the curve stays silent, with a hint).
Channels with an active CC curve stay awake and cannot be frozen. Export does not include CC curves yet.

## [1.20.385] — 2026-12-16

Plan B3, step 1: MIDI CC as channel automation (model and file only, no playback or recording yet). Whole values, held
between points, with an "automation ends here" point. New optional project key `ccAutomation`; older versions load such
projects without these curves.

## [1.20.384] — 2026-12-16

Follow-up fixes: a cancelled automation edit stays inert until mouse-up; the versions list shows only written
versions; opening, creating or restoring a project during MIDI recording first writes the running take.

## [1.20.383] — 2026-12-16

Architecture review, part 2 (no audible change): one song position per pulse in the tick thread; the song planner
forgets steps that have already played.

## [1.20.382] — 2026-12-16

Architecture review, part 1: notes end only via the tick thread's note book (no stray note-offs from the UI after a
pattern switch or track removal); automation edits apply only to the curve they started on; fader moves no longer
recompute the automation layout; project versions keep their list consistent with the disk when a write fails.

## [1.20.381] — 2026-12-16

Linear audio and MIDI tracks show their automation underneath as well; which tracks are expanded is saved with the
project.

## [1.20.380] — 2026-12-15

Follow-up fixes: compact loop header in the arrangement that fits the header column and acts on the loop track that
actually sounds; pattern tiles drop only on the target shown; import errors no longer appear in a project loaded later.

## [1.20.379] — 2026-12-15

Linear audio tracks have their own colour (click the colour strip in the header); loop tracks show their full loop
header in the arrangement.

## [1.20.378] — 2026-12-15

Follow-up fixes: track automation follows output changes and undo at once; new buses appear immediately; scrolling while
dragging a pattern tile no longer drops it on another track; sections have VoiceOver labels at any zoom. m4a (AAC) files import onto audio tracks again; a failed import shows a
window with file name and reason.

## [1.20.377] — 2026-12-15

Automation sits under its track in the arrangement (disclosure triangle in the track header) when the track plays one
instrument channel unambiguously; buses, aux and shared channels stay in the block at the end ("Buses & other
channels").

## [1.20.376] — 2026-12-15

Without sections the arrangement no longer shows empty track rows; the song strip above the pattern tracks is gone — the
song is edited only in the arrangement's section strip (same scene editor).

## [1.20.375] — 2026-12-15

The pattern tiles stay fixed at the left edge of the arrangement; while the divider has the arrow keys, step commands
(delete, ⌘A, copy, Escape) are off; tiles refresh at least every 100 ms during continuous recording.

## [1.20.374] — 2026-12-15

The pattern tiles in the arrangement light up as soon as their pattern gets content, also when you only set steps.

## [1.20.373] — 2026-12-15

Follow-up fixes: the divider between arrangement and pattern editor responds to the arrow keys after a click (or Tab);
after loading another project whose tracks sit in different rows, an armed MIDI track records exactly when it plays in
the song.

## [1.20.372] — 2026-12-15

Follow-up fixes: a focus change while stopped is taken at once, or visibly undone with a hint (no start in the old mode);
an armed MIDI track no longer loads the interface in song mode; correct hint when a loop track is disarmed by a focus
change; VoiceOver adjusts the divider from its effective value.

## [1.20.371] — 2026-12-15

Fixes after review: an armed loop track is disarmed when the focus changes what plays (an armed MIDI track only if it no
longer plays); with focus in the editor the edited pattern stays across sections and stop; tiles land only in the
visible timeline; a focus change that could not be taken at once is retried and taken before Play; saving during
playback keeps the last chosen area; undoing a performance shows the playing pattern; launching without a file starts
in song mode like New.

## [1.20.370] — 2026-12-15

Catch: while the song plays and the arrangement has focus, the editor follows the playing pattern at every section
change; with focus in the editor it stays on the pattern being edited. Toggle with the target icon in the arrangement
header.

## [1.20.369] — 2026-12-15

Pattern tiles A–P at the left edge of the arrangement: click shows the pattern in the editor below; drag a tile onto a
track row to place a clip of that pattern (one loop of that row's track, rounded up to bars) into free bars only, with
a dashed preview and one undo step.

## [1.20.368] — 2026-12-15

Play follows focus: click into the arrangement and Play plays the song; click into the pattern and Play loops the
pattern shown there. The ON/OFF switch of the song is gone; the transport bar shows "SONG" or "PATTERN A". A click
during playback takes effect after stop. Without a section, Play loops the pattern and explains how to add one. Undo
and edits no longer switch the mode; the last mode is saved. Export, roll-out and region-to-cycle always use the song
when it has sections. New projects start in song mode.

## [1.20.367] — 2026-12-15

Fixes after review: the detached mixer window no longer crashes when it shows a channel strip, and it closes with the
main window; with too little height for both, FoF shows only the area clicked last; ⌘A and Escape for steps act only
after a click into the pattern; swiping over the song lane no longer moves the steps and a swipe stays with the area it
started in; the steps keep their scroll position while the pattern is hidden; the AI chat always leaves room for the
master and one channel strip; the divider is adjustable with VoiceOver.

## [1.20.366] — 2026-12-15

Arrangement and pattern in one window: the timeline above, the pattern below, with a draggable divider that is
remembered. Three buttons in the transport bar choose arrangement only, both, or pattern only. Double-clicking a clip
shows its pattern below. Step copy, paste, delete and ⌘I act only after a click into the pattern; horizontal trackpad
swipes move the steps only with the pointer over the pattern. New projects and projects saved in the arrangement open
split (new optional key `layout`; `view` is still written for older versions).

## [1.20.365] — 2026-12-14

Mixer in its own window, for example to use it on an iPad via Sidecar: Window ▸ “Mixer in Own Window” or right-click
the mixer button in the transport bar. Closing the window docks the mixer back; size, position and screen are
remembered.

## [1.20.364] — 2026-12-14

Fixes after review of the shown pattern: a refused record click no longer ends a running recording or thaws a frozen
channel; a loop track's record key in a pattern that is only shown no longer arms the shared channel; in the song the
track that actually plays records, even from another pattern; “1 bar” and the length popover use the shown pattern's
time signature; a refused pattern choice leaves the view alone, an AI import with a switch shows the new pattern; chord
names in the shown pattern stay current.

## [1.20.363] — 2026-12-14

First step towards arrangement and pattern in one window: the shown pattern is separate from the playing one. While the
song plays, double-clicking a clip or the A–P keys show that pattern for editing without changing playback; with
SECTIONS on, double-clicking a clip only shows its pattern. When the view shows the playing pattern it follows every
change as before, and editing another pattern is no longer interrupted by a playback change. Track commands, Learn,
pattern copy/paste, the grid and new sections follow the shown pattern. Recording works only in the playing pattern.

## [1.20.362] — 2026-12-14

Pressing Play with SECTIONS off shows “Automation plays only with SECTIONS on” in the status bar when the project has
automation; automation follows the song timeline, the pattern loop does not read it.

## [1.20.361] — 2026-12-14

Automation: placing or dragging a point onto the position of another point makes a jump, as in Logic, instead of
replacing it. Fixed a crash on macOS 12 when right-clicking a mixer channel strip; submenus in context menus
(sample rate, “Split at bar”, linear MIDI output) now open as their own menu at the mouse.

## [1.20.360] — 2026-12-14

Fixes after review: a project whose split clip belonged to a deleted track opens again; “Roll out clip” keeps a last note
that a track offset or nudge pushes past the end of the section; projects with split clips and sections longer than 64
bars or more than 64 sections are refused on opening instead of silently shortening clips; adding a track is refused when a
section with several patterns in a row would exceed the number of tracks FoF can play at once.

## [1.20.359] — 2026-12-13

Clips in the arrangement work like in a DAW: several patterns can share a row and a section; a copy or moved clip right
next to a clip of the same pattern stays its own clip and starts from the top; right-click a clip to “Split at bar” (the
right part starts from the top of its pattern) or “Join with next” (one clip that runs through). Projects with such clips
can be saved and opened; older versions of FIRSTofFIFTH will not open them. The section cell editor locks pattern and
phase choice where a row has several clips; recording a performance leaves other clips of a row untouched. Audio loops
cannot be split.

## [1.20.358] — 2026-12-13

Fixes: “Roll out clip” refuses a section whose clip continues into the next one (the notes there used to shift, also in
existing projects) and keeps a first note moved earlier by a negative track offset; in exports, simultaneous notes of two
tracks on the same output follow the track order as in playback (a note could go missing); MIDI recording also ends the
take at a cut with “Resume” or “Continuous”.

## [1.20.357] — 2026-12-13

Groundwork for several patterns and cuts in one arrangement row (not yet editable): exports play cuts exactly like
playback; MIDI recording ends the take where the recording track restarts at a cut; frozen channels thaw in a section where
only some of their tracks restart; “Roll out clip” refuses a row that plays more than one pattern in the section.

## [1.20.356] — 2026-12-13

Playback fixes: after a song run that merges across the loop seam, tracks playing on both sides of the next change keep
running instead of jumping to a wrong position (also affected existing projects); an audio loop stays silent in a section
where its clip is meant to restart, as it does for partial ranges.

## [1.20.355] — 2026-12-13

Linear basis step R1b: playback handles several patterns in one row (e.g. A–B–A within a section) and clips with their
own restart (a cut restarts the track, also at a section start and at the seam of a looped scene). Not editable yet
(R1d); existing projects sound unchanged.

## [1.20.354] — 2026-12-13

File format fixes: region data where the format does not allow it, or wrongly wrapped rows, are file errors (a row never
falls back to the section pattern); Total Recall checks a version before making its safety copy.

## [1.20.353] — 2026-12-13

Linear basis step R1a: rows store a list of regions per section internally (groundwork, no audible change). Existing
projects keep the old file format. Format decision: once a project has regions the old format cannot express (from R1b),
sections are saved in a new form that older versions reject as a whole instead of silently falling back to the section
pattern.

## [1.20.352] — 2026-12-13

Fixes for clip editing: an external-clock start during an edit can no longer half-apply it; rows playing a frozen
channel anywhere must be unfrozen first; an old selection no longer hits another clip after swapping sections; a solo
track over part of a section is refused (solo applies to the whole section); the drag preview disappears when the song
changes meanwhile; correct help text over empty spots.

## [1.20.351] — 2026-12-13

Linear basis step L5b: edit pattern clips in the arrangement with the mouse — click selects, drag moves (⌥ copies),
edges change length, ⌫ deletes, double-click on an empty spot inserts a bar; snapped to bars, one undo step each,
while stopped. FoF only applies an edit if exactly the dragged clip results and all others stay (no overwriting, no
merging with a neighbour, no target across a time signature change); otherwise the reason appears in the status bar.

## [1.20.350] — 2026-12-13

Fixes for region commands: a live change that splits two sections playing as one run stops a song with section tempi
first instead of ending with an error; an explicit phase brought to a seamless continuation by move, resize or extending
the neighbour is refused; restoring the section pattern checks a returning audio loop's meter; identical moves do nothing.

## [1.20.349] — 2026-12-13

Linear basis step L5a: model commands for pattern regions (place, move on the same row, resize, delete, restore the
section pattern), each one undo step, no UI yet. Only unambiguous edits are allowed (one source and phase per row and
section, deleting leaves silence). Saving as a timeline is postponed until playback reads regions directly.

## [1.20.348] — 2026-12-13

Fixes for export and recording with ranges: clip roll-out in a song with ranges is done under a quiet transport or not
at all; a note just before the first audible pulse of a track with negative offset is no longer lost after a section
where the track is missing; a note after the natural song end is no longer recorded.

## [1.20.347] — 2026-12-13

Linear basis step L3b part 3: MIDI recording onto pattern MIDI tracks with ranges; a recording no longer reports
"incomplete" when the recording track has a timing offset and is missing from a section, silent outside its range, or
playback ends.

## [1.20.346] — 2026-12-13

Linear basis step L3b part 2: Logic and DAWproject export write songs with ranges (notes only inside the ranges, a
range continuing across a section boundary continues in the export too); clip roll-out works for rows with ranges while
stopped.

## [1.20.345] — 2026-12-13

Fixes for ranges per row: a song with ranges also stops correctly when a locate meets a cycle jump; switching a running
track's dice mode no longer restarts it at the next section; a stored empty range list means the row is silent.

## [1.20.344] — 2026-12-13

Linear basis step L3b part 1: a row may have several ranges in a section; a track playing to a section's end and on
from the next section's start is one clip and does not restart. "Continuous" follows the song position in every pass.
Sections with ranges no longer merge into one run. A song with ranges stops if a planned change or cycle jump is
missing. Project format: optional row-cell key `spans` (list of `from`/`to` bars) replaces `from`/`to`.

## [1.20.343] — 2026-12-13

Fixes for partial-section regions: unequal sections no longer restart other tracks at section changes or the song seam;
editing a row's source or phase keeps its range; long MIDI loops' playhead no longer jumps back a quarter at the end;
an armed MIDI track is released when a song with a region on it is loaded or started.

## [1.20.342] — 2026-12-13

Linear basis step L3a: a pattern region may cover only some bars of a section; the row is silent elsewhere and the track
joins at its region start (or at the song phase for “continuous”). No editing UI yet; optional row-cell keys `from`/`to`.
For now such songs change only while stopped, and export, clip roll-out and MIDI recording on such a track are refused.

## [1.20.341] — 2026-12-13

A running or armed loop recording refuses song changes that would change its bar length; changing a pattern's time
signature disarms a waiting loop recording; the section editor locks the tempo while a song with own section time
signatures plays.

## [1.20.340] — 2026-12-13

In songs with sections in their own time signature, timing changes (song on/off, add, delete, move, length, loop,
cycle, tempo) only while stopped, with a hint otherwise; undo/redo of them stops first. Loop recording in a song only
if all sections count in the pattern's time signature. Audio loop tracks are silent in sections counting in another
time signature than their pattern.

## [1.20.339] — 2026-12-13

In a song with a section in its own time signature, any change to the song's time while playing (song on/off, delete,
move, length, loop, cycle, tempo) stops first; armed loop tracks are disarmed when such a song is switched on; export
restarts a track whose grouping changes at a section edge.

## [1.20.338] — 2026-12-13

Section time signature fixes: undo/redo of a time signature stops playback first; editing the song so the running
section would get another time signature stops; a track whose grid changes at a section edge restarts there (also in
export); audio loop tracks are silent in sections with another time signature than their pattern, and loop recording is
refused in such songs.

## [1.20.337] — 2026-12-13

**Own time signature per section.** In the section editor below the tempo: “As pattern” or an own time signature. The
section counts in it (bars, position display, metronome, count-in, plug-ins, export); the tracks keep their own grid
and run against it as a polyrhythm. Change only while stopped. File: optional key `meter` per scene; older versions
ignore it. Plus fixes from Codex' review.

## [1.20.336] — 2026-12-13

Linear base, step 2a: time of the piece (meter per section, length, section bounds, run planning, count-in) now comes
from the timeline instead of the patterns. No audible change.

## [1.20.335] — 2026-12-12

Linear base, step 1: FoF can now express the current song as a timeline (meter and tempo tracks, section markers,
regions per track) and verifies that it resolves to exactly the same piece. Nothing visible changes yet.

## [1.20.334] — 2026-12-12

Metronome and count-in fixes: beats on audio block boundaries no longer drop out; clicks follow tempo changes, new sections and shortened bars (accent on the new one); switching to external clock ends a running count-in, a second Play no longer disturbs it; count-in only when the armed track will actually record; loop record off stops the “only while recording” click at once; live recording waveform placed correctly across tempo changes; switching sends between pre and post now always rewires with audio briefly paused (crash fix).

## [1.20.333] — 2026-12-12

Metronome and count-in, as in Logic. Two new keys next to Play: the metronome clicks on every beat (accented on the one; eighths in 7/8), right-click for “Only while recording” (default) or “Always” and the volume; the count-in (“1234”) counts in one bar at the tempo and time signature of the start position when a track is armed, then playback and recording start exactly on the one (right-click: 1 or 2 bars). The click is FoF's own, straight to the master.

## [1.20.332] — 2026-12-12

Recording on a linear audio track now draws the waveform as it grows (arrangement and pattern view, red outline); after stopping, the finished region takes over. The linear rows in the pattern view show the playhead like the arrangement.

## [1.20.331] — 2026-12-12

Project cleanup; nothing changes in the app. Old manuals, reviews, concept papers, design screenshots and presets from before 1.16 (which no longer load) moved out of the repository; unused code and 43 strings never shown were removed; the playback-direction tests now check the real code. The public source export now includes the Info.plist it needs to build, and release builds run on Intel Macs again.

## [1.20.330] — 2026-12-12

Harmony by style from about 25,000 lead sheets (ChoCo, iReal Pro and Real Book partitions, CC BY 4.0); FoF contains only counts in scale degrees, no tunes. For jazz, jazz ballad, bossa & latin, pop, rock, funk/soul/R&B, blues, country & folk and reggae, in major and minor: which chords occur, what follows what, the most common runs (in jazz e.g. VI7 – ii7 – V7 – I). The AI assistant knows these numbers; the chord dice has “Like the style” in the RND button menu with 16 chains, each next chord as likely as it follows in that style.

## [1.20.329] — 2026-12-12

Harmony statistics from 739 US chart hits 1958–1991 (McGill Billboard, public domain). FoF contains only counts in scale degrees, no songs: which chords occur how often in major and minor and what usually follows what; per section (verse, pre-chorus, chorus, bridge) how often chords change, how the section starts, the most common runs and vamps; and which chord comes before the chorus. The AI assistant knows these numbers when planning and building. The chord dice has “Like chart hits” in the RND button menu: major, verse, chorus, bridge and minor draw the next chord as likely as it follows in the hits; with a scale set, only the chords that fit. “Random from the books” stays with the books.

## [1.20.328] — 2026-12-12

Real drummers in odd meters too. If a style has no recording in the pattern's meter, FoF builds the bar from a real straight 4/4 groove along the grouping, e.g. 7/8 as 2+2+3 or 11/8 as 3+3+3+2. Each group starts with one of the drummer's strokes (downbeat, backbeat or beat three) and continues as he played it, with his velocities and timing; a backbeat never falls in the middle of a group. A fill uses the end of a real fill, as long as the bar. Without a grouping of its own FoF uses a common one: 7/8 as 2+2+3, 5/8 as 3+2, 6/8 and 9/8 in threes, 5/4 as 3+2.

## [1.20.327] — 2026-12-12

Real drummers for the AI assistant. FoF ships a groove library: about 1,800 grooves and fills by ten drummers from Google's free Groove MIDI Dataset (CC BY 4.0), in 18 styles from rock, funk, soul and jazz to afrobeat, latin and New Orleans, with real velocities, ghost notes and the players' timing. The AI chooses by style, tempo, hi-hat or ride, straight or shuffle and variant; one recipe line becomes the tracks Kick, Snare, Hat, Toms, Ride and Crash, optionally over up to four bars with a fill in the last and a crash at the start. Besides 4/4 there are some grooves in 3/4, 6/8, 5/4 and 5/8 (waltz, chacarera, 6/8 rock, Venezuelan merengue).

## [1.20.326] — 2026-12-12

Harmony from the books by Lizzio (“Chord Progression Codex”) and Callipari (“Illustrierte Harmonie”) for the AI assistant. It now knows the rules behind the progressions, with page references: what tonic, subdominant and dominant do and where tension and release sit in a song; cadences, borrowed chords, secondary dominants and key changes; voice leading for pads, bass lines and which melody notes fit over which chord; the moods of modes and progressions, and how to lift a chorus.

The chord dice knows 19 more progressions from both books, in the RND button menu under “More from the books”, e.g. minor loop with iv, harmonic minor, Dorian, Phrygian and Mixolydian loops, key of rock, borrowed chords, augmented and diminished passing chords and a dominant chain. The AI knows them too.

## [1.20.325] — 2026-12-12

The AI assistant now thinks in phrases and song sections when writing drums. A track can repeat its bar several times and play single repeats differently, e.g. four bars of groove with a fill in the fourth, all in one pattern, so fills no longer need patterns of their own. The AI plans verse, chorus and bridge with their own energy, puts a crash at the start of new sections and locks the kick to the bass.

## [1.20.324] — 2026-12-12

The AI assistant plays drums more like a drummer and less like a drum machine. It can now write quiet ghost notes, place a whole track slightly ahead of or behind the beat (a laid-back snare), set humanize per track and nudge single hits. Its guide explains how a drummer uses dynamics, pocket, variation and fills before new sections, with an example including a fill and a crash. When extending a pattern, the AI also sees these values on the existing tracks.

## [1.20.323] — 2026-12-12

The “post-fader” gate now really sits after the fader — on the loop track and on the linear audio track. Before, it saw the level before the fader: pulling the fader down left the gate open. Now it closes when the level after the fader drops below the threshold. If the gate is switched to “post-fader” during playback, the new position applies from the next stop.

## [1.20.322] — 2026-12-12

Fixes after the Codex review (drag and drop, monitoring and gate):
- An audio file dropped below the last track: track and content are now created once the file is converted, as a single undo step. Before, undo and redo during the conversion could leave an empty track.
- If another project is loaded while a drop is in progress, the file no longer lands there.
- MIDI files: damaged files are rejected cleanly instead of being half read; huge or nonsensical times no longer crash FIRSTofFIFTH; files with very many identical notes no longer hang.
- Monitoring: after switching on, after removing and restoring a track or after changing projects, no remainder of the previous input is heard. If the input fails, monitoring restarts it by itself once the device is back.
- Input gate: changing the input during a recording keeps the gate acting on what is recorded.
- Monitoring an input with a much higher sample rate than the output and a large buffer no longer stays silent (also on the loop track).

## [1.20.321] — 2026-12-12

Monitoring and gate on the linear audio track: the track header now has the MON key and the gate, as on the loop track. MON lets you hear the selected input through the track's channel — with its effects, fader and pan — also while stopped and without arming. The gate sits at the input (then it acts before monitoring and recording: what it cuts does not end up in the file), before or after the fader. Clicking its middle opens the settings (threshold, release, hold). The input meter now also measures while monitoring. Monitoring uses the same building block as the loop track, with the same drift control between input and output.

Project file: the linear audio track stores monitoring and gate (new optional keys `monitor` and `gate`). Older versions of FIRSTofFIFTH still read such projects and ignore both values.

## [1.20.320] — 2026-12-12

Section tempo fixes (Codex review):
- Changing a section tempo while a linear audio track records stops playback as before, but the recording now keeps its last part up to the end edge.
- Export for Logic and as DAWproject: a track offset at a tempo change (for example −40 ms on the downbeat of a slower section) and notes reaching across a tempo change are now placed in the file exactly as they sound live.
- Locating during playback: the tempo badge and the section shown in the pattern view change only when the jump actually happens.
- Freeze: a section with a different tempo in which the channel does not sound no longer blocks freezing or thaws the channel.
- Fades in the arrangement: fade triangle and handle sit in the right place when the tempo changes within the region.
- Tempo field in the section editor: a value out of range immediately shows as the valid value (for example 300 instead of 400).

## [1.20.319] — 2026-12-12

Drag and drop files: drag audio files from the Finder onto a linear audio track and MIDI files onto a linear MIDI track, in the arrangement and in the pattern view. The file lands where you drop it (snapped to sixteenths); several files are placed one after another. Below the last track in the arrangement there is a drop area: each audio file dropped there becomes a new audio track, each track of a MIDI file a new MIDI track, named after the file or track. Audio is converted to the output's sample rate and stored in the FoF folder "Audio Files", as with import. MIDI files bring their notes, placed by beats rather than by the file's tempo; the region extends to the next full bar. One drop is one undo step.

## [1.20.318] — 2026-12-12

Linear tracks in the pattern view: linear audio and MIDI tracks now also appear below the pattern's tracks, with the same header as in the arrangement (record, input, M and S). Next to it you see the section of the song that is playing; when stopped, the section at the start position. Audio tracks show their waveform there, MIDI tracks their notes. A new linear track stays in the pattern view instead of jumping to the arrangement.

The linear MIDI track now has the same REC key with lamp as the audio tracks.

## [1.20.317] — 2026-12-12

Record key: REC is now a real key like M and S. Armed it blinks orange, while recording it lights red, while finishing it blinks red with END. The lamp sits separately next to the track name and cannot be clicked, so it is no longer mistaken for a key. Applies to loop tracks and linear audio tracks.

Linear audio track in the arrangement: the row is taller and has a header like the loop track: name with record lamp, M and S, REC key, input choice (mono or stereo), a file menu for importing, and a vertical input level that measures while the track is armed. Monitoring and gate are not yet available on the linear track.

## [1.20.316] — 2026-12-11

Quitting: when FIRSTofFIFTH refuses to quit, it now always says why (for example a recording on a linear track is still running, or the project changed while saving). While quitting waits for a recording to finish, the status bar says so.

Hang watchdog: if FIRSTofFIFTH does not respond for more than 2 seconds, it writes the last user actions and operations (clicks, plug-in windows, effects, audio engine, recording) to the system log, so a hang can be traced afterwards. Read it in Terminal: `log show --predicate 'subsystem == "com.firstoffifth.sequencer" AND category == "hang"' --last 1h`.

## [1.20.315] — 2026-12-10

Tempo track: every section of the song can have its own tempo. The section window (click a section in the arrangement or the song lane) now has a "Tempo" row: "As before" keeps the tempo of the previous section (for the first one the project tempo); with the arrows or a typed value (20 to 300) the section gets its own tempo from there on. Sections with their own tempo show it in the arrangement and the song lane. During playback, the tempo of the section playing now appears next to the tempo field when it differs from the project tempo. The tempo field itself stays the project tempo. A change during playback applies from the next start. With external clock the device sets the tempo and section tempi do not sound. Export for Logic and as DAWproject, freezing, recording and the regions of the linear audio track follow the section tempi.

## [1.20.314] — 2026-12-10

Tempo track, preparation (not yet enabled): with tempo changes between sections, regions of the linear audio track in the arrangement show their real length, as they sound. Moving, trimming, fades and the sixteenth grid work in the tempo of the place being edited.

## [1.20.313] — 2026-12-10

Tempo track, preparation (not yet enabled): recording onto the linear audio track now also works in a song with tempo changes between sections. The recording lands where it was heard in the song and continues as one take across a tempo change. Previously the track recorded nothing in such a run.

## [1.20.312] — 2026-12-10

Tempo track, preparation (not yet enabled): the export for Logic and as DAWproject now writes tempo changes between sections, and notes are computed with each section's tempo. A frozen channel unfreezes and plays live when it sounds in a section with a different tempo; the hint names the section. The Logic export overview names the project tempo instead of a measured external tempo.

## [1.20.311] — 2026-12-09

External clock: only one input drives the clock now. In the settings, FoF's own virtual input "FIRSTofFIFTH" (for example for the clock from Logic) is now a separate choice next to the devices and is selected at startup. If you choose a device or "None", clock and start/stop no longer also come in through the virtual input; notes and controllers there work as before. After changing the input, the project tempo applies until the first measurement instead of the old device's tempo. If the chosen device is unplugged, FoF disconnects it and reconnects it when it is plugged in again.

## [1.20.310] — 2026-12-09

External clock: when changing the MIDI input in the settings, the previous input stayed connected, even with "None". Two devices could thus drive the clock at the same time. Fixed; after the change FoF measures the tempo anew. The tempo measurement also copes again with devices that send their clock pulses unevenly or bundled, and discards only measurements containing a clear pause.

## [1.20.309] — 2026-12-09

External clock: the tempo measurement detects pauses and jumps in the clock signal and measures again afterwards instead of averaging across them, for example when the external device pauses briefly at start. Locating while stopped no longer discards a freshly measured tempo.

## [1.20.308] — 2026-12-09

External clock: the tempo measurement now starts cleanly after every change of clock source and every preparation, also while stopped. A start from the external device, on the other hand, no longer interrupts a valid measurement in progress, so the correct tempo applies sooner after the start.

## [1.20.307] — 2026-12-09

External clock: when switching quickly back and forth between external and internal clock, the tempo measurement could count a pulse from before the switch and show and play a wrong tempo for a few bars. The measurement now starts cleanly after every switch. In addition, changing the project tempo under external clock no longer affects a last beat of the previous internal playback.

## [1.20.306] — 2026-12-09

External clock: if the external device started playback at exactly the moment the clock was switched to internal, playback could continue at the tempo from preparation instead of the set tempo. Fixed.

## [1.20.305] — 2026-12-09

External clock: the fix in 1.20.304 could let an old tempo keep running after switching back and forth between external and internal clock. New approach: every playback state carries the tempo for internal and for external clock, and every beat uses the one of its clock source. Switching in either direction now gets both the last beat of the old source and the first beat of the new one right.

## [1.20.304] — 2026-12-09

External clock: fixed two more edge cases when switching from external to internal clock during playback. The last beat under external clock keeps the master's tempo, and the first beat under internal clock reliably has the set tempo, even if the master's estimate already had exactly that value.

## [1.20.303] — 2026-12-09

- External clock: if the external device started playback and the clock was switched to internal right after, the tempo could follow the old value for a few beats. The set tempo now applies immediately.
- Tempo per section (still switched off): a source change in one internal sequence left the tempo settings of a never-started playback behind while stopped. Fixed.

## [1.20.302] — 2026-12-09

Tempo per section (feature still switched off): a playback prepared for external clock could suddenly pick up section tempi after switching to internal clock while running, although it had started without a tempo map. It now stays at the project tempo until it ends. Nothing changes for users.

## [1.20.301] — 2026-12-09

Tempo per section (feature still switched off): switching the clock source while a playback was winding down took away its tempo map too early. It now keeps its map and section tempi until it has fully finished. Nothing changes for users.

## [1.20.300] — 2026-12-09

Linear audio under changing tempo (feature still switched off): the fix in 1.20.299 was too broad. When a playback with a tempo map was followed by one without, the rest of the previous one could fall silent in an edge case. Now only an older tempo map ends the search, and a playback's map stays valid until it has fully finished. Nothing changes for users.

## [1.20.299] — 2026-12-09

Linear audio under changing tempo (feature still switched off): after a long playback the track counted the intended silence before the first beat of the next start as an aborted search. Fixed; it was not audible. The test bench now covers long predecessors, checks without gaps across several playbacks, and a replaced locate request with two clearly different targets.

## [1.20.298] — 2026-12-09

Extended test bench for linear audio under changing tempo (feature still switched off): several playbacks back to back on the same track, a replaced locate request and one issued just before it takes effect. Nothing changes for users.

## [1.20.297] — 2026-12-09

Stricter test bench for linear audio under changing tempo (feature still switched off). Every message from the clock thread must belong to the playback under test, and the end message is checked in full. Nothing changes for users.

## [1.20.296] — 2026-12-09

Follow-up fix and a stricter test bench for linear audio under changing tempo (feature still switched off). The recorded stop time now belongs firmly to its playback; a delayed stop from an earlier one can no longer change it (limit: only after more than four billion further starts, see 1.20.297). The bench additionally checks every position message from the clock thread without gaps. Nothing changes for users.

## [1.20.295] — 2026-12-09

Extended the test bench for linear audio under changing tempo (feature still switched off). It now also checks 44.1 kHz, large device buffers, starting in the middle of the song and locating during playback across a tempo change. Every sample matches. Nothing changes for users.

## [1.20.294] — 2026-12-09

Completes the work on the end of playback for linear audio under changing tempo (feature still switched off). An edge case with very many consecutive playbacks is ruled out. Nothing changes for users.

## [1.20.293] — 2026-12-09

Follow-up fix for linear audio under changing tempo (feature still switched off). A delayed stop from an earlier playback can no longer overwrite the recorded stop time of the next playback. Nothing changes for users.

## [1.20.292] — 2026-12-09

Follow-up fix for linear audio under changing tempo (feature still switched off). Right after a stop or at the song end, valid audio up to the end is kept, even before the program has recorded the end as final. To make this possible, the winning stop records its time immediately. Nothing changes for users.

## [1.20.291] — 2026-12-09

Simplification in linear audio under changing tempo (feature still switched off). The end of playback now comes from exactly one source. While it runs, the planned song end applies. Afterwards only the end the program records as final after the stop applies, taken from the stop that actually took effect. Nothing changes for users.

## [1.20.290] — 2026-12-09

Follow-up fix for linear audio under changing tempo (feature still switched off). An audio buffer that was interrupted for a very long time and only reaches the output after several further playbacks is now safely discarded, so it can no longer sound past its end. Nothing changes for users.

## [1.20.289] — 2026-12-09

Follow-up fixes for linear audio under changing tempo (feature still switched off). When playback ends through song end and stop in quick succession, the earlier of the two ends now always applies, even if the next playback is already running. If the end keeps changing at exactly that moment, the valid part stays audible instead of going silent. Nothing changes for users.

## [1.20.288] — 2026-12-09

Further follow-up fixes for linear audio under changing tempo (feature still switched off). The end of playback is now read as one consistent snapshot, so a stop arriving at exactly that moment is no longer missed. An edge falling exactly on a sample now hits that sample at 44.1 kHz as well. Nothing changes for users.

## [1.20.287] — 2026-12-09

Follow-up fixes for linear audio under changing tempo (feature still switched off). A stop or the song end is read at a fixed point just before output, so nothing sounds past the end. An edge now hits exactly the right sample even at 44.1 kHz with large device buffers. The test bench is stricter: it checks both channels for silence and requires exactly one end message. Nothing changes for users.

## [1.20.286] — 2026-12-09

Extended the test bench for linear audio under changing tempo (feature still switched off). It now also covers simultaneous meter and tempo changes (4/4 at 120, 3/4 at 97, 7/8 at 140 BPM), a cycle across a tempo edge and a song loop over two sections at different tempi. Every sample matches in all cases. Nothing changes for users.

## [1.20.285] — 2026-12-09

New end-to-end test bench for linear audio playback under changing tempo (feature still switched off). It starts the real program, runs the clock thread and plays the audio track through an artificial device clock, comparing every sample with an independently computed target. Covered: tempo changes 120↔60 and 20↔300 BPM, several buffer sizes, a device clock on and between samples, and a stop mid-bar. Nothing changes for users.

## [1.20.284] — 2026-12-09

Further fixes to linear audio playback under changing tempo (still switched off, test bench only). A quick second stop can no longer void the first one. An end that becomes known while mixing cuts before hand-over. Locating stays a user action even when not all slots are free. Preloading under changing tempo is open-ended, so a slightly deviating device clock never cuts valid samples. Audio blocks larger than 4096 samples use one common time base.

## [1.20.283] — 2026-12-09

Further fixes to linear audio playback under changing tempo (still switched off, test bench only). After stop and a quick restart, pre-scheduled reports of the old run no longer hide the entry of the new one. Preloading always reaches the last valid sample, even at odd tempi such as 97 BPM at 44.1 kHz. Locating during playback no longer ends the run, even when the jump takes effect a bar later. A stop that wins while mixing cuts the audio track before it is handed to the device. Diagnostic values now separate stop, gap, search limit and rebuild.

## [1.20.282] — 2026-12-09

Fixes to linear audio playback under changing tempo (still switched off, test bench only). Starting behind the cycle end no longer aborts by mistake, while a missed cycle jump now ends the run cleanly. An entry in the middle of an audio block plays from exactly that sample, a beat without successor ends exactly at its end, and a prepared jump target no longer shifts playback by a sample. Stop applies to the audio track only once it has actually won. Recording on the linear track is now reliably blocked in such runs, even when armed during playback. New diagnostic values show why a passage stayed silent.

## [1.20.281] — 2026-12-09

Stage 8a, step 3: the linear audio track can play under changing tempo (still switched off, test bench only). Regions sit at their place in the song according to the tempo sequence, playback follows the clock thread's per-beat reports and runs across a tempo edge without jump, gap or doubled samples. It stays silent at song end, on stop and when reports are missing. Recording on the linear track is blocked in such a run for now. Songs without section tempi play exactly as before.

## [1.20.280] — 2026-12-09

After Codex review 46 (per-section tempo, still switched off): if the clock thread cannot carry out a planned section change in a song with section tempi, playback ends cleanly right there instead of continuing at the wrong tempo. The per-beat reports also mark time gaps, and a stop always keeps the earliest valid time.

## [1.20.279] — 2026-12-09

Stage 8a, step 3, second part (not audible yet): the clock thread reports every played song pulse with its time, song position, tempo and kind of transition (section change, jump, end). The linear audio track will compute its position under changing tempo from these reports.

## [1.20.278] — 2026-12-09

After Codex review 45: after the song end FoF sets no further bar marks for loops and audio tracks, and switching the song off and on right after the end still stops cleanly. Section tempi apply only when the song is on at start. Performance recording remembers the tempo actually heard; behind section tempi the appended part gets that tempo, and a take with a tempo change or external clock is refused with a hint.

## [1.20.277] — 2026-12-09

Stage 8a, step 3, first part (not audible yet): for a song with section tempi FoF converts the song position exactly to time and audio frames and back. The conversion is fixed at each start and is the basis for the linear audio track with changing tempo.

## [1.20.276] — 2026-12-09

After Codex review 44 (per-section tempo, still switched off): with section tempi, FoF stops before a change to the song timeline takes effect during playback (order, length, section tempo, song on/off, loop, cycle, also via undo); changes to a section's tracks and sources keep playing. A reached song end stays final. Under external clock a typed tempo only changes the project tempo. A performance appended to a song with section tempi keeps the project tempo it was played in.

## [1.20.275] — 2026-12-09

More fixes after Codex review 43 (per-section tempo, still switched off): during a run the tempo sequence of the sections stays fixed; a changed project tempo, section tempo or section order affects section tempi from the next start, and the tempo only changes at a section boundary. Switching between internal and external clock while playing with section tempi stops first. A pure tempo edge (same pattern) no longer cuts sustained notes. The lead for early (nudged) steps uses the slowest section tempo.

## [1.20.274] — 2026-12-09

After Codex review 43: per-section song tempi are switched off for now; a tempo already stored in a file is kept and saved again, but it only sounds once linear audio, loops, freeze and export can handle it (until then the song plays at the project tempo, without extra changes). At song end the internal clock sends no further clock pulse after the last one. A typed tempo marks the project as changed even if it happens to equal the tempo measured from an external clock.

## [1.20.273] — 2026-12-09

Tempo track, step 2 (foundation, no controls yet): a song section can carry its own tempo; without one it keeps the tempo of the previous section, the first one uses the project tempo. The change sits exactly on the bar line: MIDI clock, notes and plug-in transport follow the new tempo from there. With an external clock the device still sets the tempo. Linear audio, loops, freeze and export follow in the next steps, then the controls in the arrangement. New optional key `bpm` per song section in the project file; older versions ignore it and play the project tempo.

## [1.20.272] — 2026-12-09

Timing test bench (internal, no visible change): a fixed test drives pulses with exact times through FoF and checks that MIDI clock, notes and plug-in transport land exactly on the target time at 20, 60, 120 and 300 BPM. It is the reference for the tempo track.

## [1.20.271] — 2026-12-09

Tempo with external clock: the tempo FoF measures from an external clock no longer changes the project tempo. The set tempo is what gets saved and exported, and it applies again when switching back to the internal clock. A tempo typed in while in EXT mode becomes the project tempo.

## [1.20.270] — 2026-12-09

Record Performance and freeze after Codex review 42 (Codex now considers a first trial acceptable): saved frozen channels freeze again after a take, also when the take ended through "Song on"; restoring no longer runs inside the stop completion but right after it, so a quick restart does not wait; the key only turns off when the freeze was actually accepted.

## [1.20.269] — 2026-12-08

Record Performance after Codex review 41: the take now ends exactly at the moment stop was pressed, like MIDI recording; FoF used to read the clock a little later, so a pattern change right at that edge could slip in. A project with frozen channels opens correctly even with the key switched on: the channels freeze again and the key turns off; during a running take FoF restores the freeze afterwards.

## [1.20.268] — 2026-12-08

Record Performance after Codex review 40: the end of the take is now determined after the tick thread is idle, at the time of the stop command; a pattern change whose first pulse would sound only after the stop command is no longer included, even if it was scheduled late. Freezing is blocked while Record Performance is on, and the key cannot be switched on with frozen channels. A heard frozen version now gives the right hint.

## [1.20.267] — 2026-12-08

Record Performance after Codex review 39: the take ends at the stop command at the latest, and nothing changed afterwards counts, not even at the very beginning; freezing or unfreezing during the take is detected and refuses it (the key cannot be armed with frozen channels); undo keeps even the very first action of a moment separate from the performance, and transposing without effect no longer leaves an empty step; turning the song on while stop finishes no longer cancels the take; a take only starts on a pattern, not on a song section. Internal clock: when the tick thread outputs a pulse late, the clock continues from that actual time, so the next pulse keeps its full interval.

## [1.20.266] — 2026-12-08

Record Performance after Codex review 38: each played pattern's build (tracks, meter) is kept as played; a deleted track or two different builds of a pattern refuse the take with a hint; anything still running at the moment of stop no longer counts; frozen channels are not supported yet (hint); undo also separates the performance from grouped actions such as transpose; only one quit at a time, and a performance added during the save prompt stops quitting. Internal clock (tempo track groundwork): one start value per run, a rejected pulse keeps the last accepted interval, every pulse after a late one has the full safety lead again, and a late external-clock tempo estimate only applies to its own run.

## [1.20.265] — 2026-12-08

Record Performance after Codex review 37: switching the key off and on in the same run starts a clean new take at the next bar; mute/solo state belongs to the exact pattern version being played; before committing, every played pattern's mutes, tracks and meter must match what was last heard, otherwise nothing is added and your change stays; undo separates the performance from steps right before and right after; a take discarded for an unknown state says so; quitting waits once and re-checks before shutdown.

## [1.20.264] — 2026-12-08

Record Performance rebuilt after Codex review 36: the take now holds what was actually played, reported by the tick thread (start at the bar, pattern changes, audible mute and solo changes). Switching the key on while playing starts at the next bar with the pattern really playing there. Input after stop no longer reaches the take; if a track toggled in the take was changed after stop, nothing is added and your change stays. Solo heard during the take (also from the start) refuses it with a hint. Sections with more tracks than can play at once are never altered. Undo of a performance is its own step even when a MIDI take ends at the same moment. New, Open, Restore Version and assistant projects ask you to stop first while a performance is recording; quitting stops, commits the take, then asks about saving.

## [1.20.263] — 2026-12-08

Tempo track, step 1 (not visible yet): the internal clock now takes the distance to the next pulse from the tick thread, so notes, MIDI clock and plug-in transport use one tempo source; tempo can later change exactly at a section boundary. Nothing changes audibly.

## [1.20.262] — 2026-12-08

Record Performance, more points from Codex review 35: undo of a committed performance is its own step, separate from a MIDI take ending at the same time, and runs at standstill so mutes and song always go back together; with external clock the take ends at the last received pulse even if the clock just stops; solo used in an involved pattern during the take (even briefly) refuses it with a hint; opening or creating a project while a performance is being recorded asks you to stop first.

## [1.20.261] — 2026-12-08

Record Performance after Codex review 35: before committing, FoF compares how earlier sections sound and refuses the take with a hint if unmuting would shift where a track starts in an earlier section; switching the key on just before a pattern change keeps the change already planned; a mute pressed after stop no longer counts. Plug-in automation: a rebinding without a known hand value no longer hides the last valid curve value in a late block.

## [1.20.260] — 2026-12-08

Record Performance after Codex review 34: the take is committed in the stop completion (after the last tick, before a new playback is prepared), so a quick restart already plays the new arrangement and cannot alter or discard the take; a pattern change just before stop is kept; mutes belong to the pattern they were pressed in, including the last key before stop; a solo track in an involved pattern refuses the take with a hint; switching the key on while playing starts at the nearest bar of the sounding pattern (also after a meter change), or as soon as the position is known; a very short run yields at least one bar. Plug-in automation: no second return after switching away and back; a return always uses the hand value valid at its edge.

## [1.20.259] — 2026-12-08

Record Performance after Codex review 33: a take belongs to its project and playback (discarded with a hint when another project is opened right after stop; a quick restart no longer overwrites it); the end comes from the actual stop of that playback; undo/redo restore sections and mutes together; earlier sections sound as before (a track is unmuted in its pattern only if it is muted now but was heard in the take, and earlier sections get a silent row where it played from that pattern; FoF never mutes a track anew); switching the song on during a take discards it; switching the key on while playing starts at the nearest bar, off discards; a switch at the very start counts as the start pattern; localized VoiceOver name and state. Plug-in automation: rebinding without a known hand value sends no old value; a late value before a parameter change triggers no second return.

## [1.20.258] — 2026-12-08

Record Performance (stage 7): a round record key next to Play. With it on and the song off, FoF records pattern changes and track mutes while playing; on stop the performance is appended to the arrangement as sections and the song is switched on (one undo step). Sections take the bar length of their pattern; mutes snap to the nearest bar and appear as silent rows; rows toggled during the take are unmuted in the pattern afterwards; solo is not recorded. Plug-in automation: rebinding the same parameter during playback keeps a planned song-off return.

## [1.20.257] — 2026-12-08

Plug-in automation: on stop every automated parameter gets its hand value back exactly once, at the stop edge, even after a quick song off/on; a pass that had not started before the stop triggers no return of its own; no second return after a binding change.

## [1.20.256] — 2026-12-08

Codex review 30 fixes. Plug-in automation: a stop followed by an immediate restart still returns the hand value at the stop edge; returns stay bound to their original parameter; ramps known to cross the edge end there; an open return survives repeated song off/on. DAWproject: envelopes only with an active song, each with an explicit start point; one envelope per parameter, none for CC-written parameters or a replaced instrument; parameter addresses beyond 32 bit are written without parameterID; unknown hand values without value.

## [1.20.255] — 2026-12-08

DAWproject export now carries enabled envelopes (volume, pan, plug-in parameters; sends still missing with buses). Plug-in automation: an earlier stop pulls a planned song-off return to the stop edge; a refused return is retried before the next song start instead of being dropped; freeze leaves bypassed effects and CC-written parameters alone.

## [1.20.254] — 2026-12-08

Plug-in parameter automation fixes: song off → on → off in one playback returns the hand value each time (read passes); the first value of an EXT start is kept; a new session ends the previous plan at its edge first; returns never displace each other; values reach the plug-in only after all commands of the block are read; song end and stop keep their edge when two commands race; a plug-in effect's ordinary CC output is bound to its installation; a slot waiting for its release shows "connecting…"; before freezing, only switched-off envelopes on rendered plug-ins get their hand value.

## [1.20.253] — 2026-12-08

Plug-in parameter automation fixes: a stale render observer no longer consumes commands or values meant for a reloaded plug-in; the stop edge stays valid until a later session ends (local stop: press time, song end: end pulse); release followed by a new binding plays the old plan up to its edge; overdue values coalesce per parameter; returns always find room; refused song-off returns retry with their original edge; failed bindings retry shortly ("connecting…"); the already bound envelope wins on a duplicate target; a parameter tree change rebinds; bypassing ends envelopes at once; an INT/EXT switch while running cuts; idle envelopes return their hand value before a freeze captures the sound; only channels with effective envelopes stay awake.

## [1.20.252] — 2026-12-08

Plug-in parameter automation fixes: the input copies each entry before freeing its slot; a reloaded plug-in never receives values planned for the old one; envelopes keep a stable slot per plug-in; turning an envelope off, deleting it or handing the parameter to a CC track ends it at once and returns the hand value; on stop the audio thread returns the hand value at the stop edge itself (also EXT); lost values make FoF resend with a cut; EXT plays on the incoming pulse grid; a late block continues a ramp from its correct intermediate value; after loading a project the hand value is applied once the plug-in is ready; only readable parameters are offered; duplicate envelopes on one parameter and bypassed plug-ins are flagged; channels with envelopes stay awake while the song can play; freezing checks only effective envelopes; Learn cancels when the channel's envelopes change; step-only parameters draw as steps; parameter envelopes always show Read.

## [1.20.251] — 2026-12-08

Plug-in parameter automation: the automation "+" offers "Plug-in Parameter…" per channel with the same search as CC tracks; the envelope runs 0–100 % of the parameter, starts at its current value and returns there on stop and song end (saved as optional key `hand`); parameters that cannot ramp step at the points; a CC track on the same parameter wins and the envelope shows the conflict; at most 8 envelopes per plug-in; a channel with an active envelope on a plug-in that freezing would render is not frozen; Learn skips automated parameters. Modes for now Off and Read. Linear tracks: the arrangement gets a "+" (next to the zoom buttons) for linear audio and MIDI tracks; adding a linear audio track in the step view switches to the arrangement, where it appears.

## [1.20.250] — 2026-12-08

Send automation fixes: removing an automated send during playback keeps the clock lead until stop (no backward timestamps in EXT); losing a send stage route ends a held grip at once and closes the write pass at that moment; a send stage is only torn down once nothing feeds it, and keeps its ring lane until then; a send row keeps its identity when it moves up a slot.

## [1.20.249] — 2026-12-08

Send automation fixes: the clock lead now covers the bus latency behind an automated send (also for frozen and multi-output channels); a send whose automation stage cannot connect keeps playing at its own level and ends a running write pass; no silent stage remains on a send that lost its bus; deleting a channel adds no extra undo step; a held knob gesture survives a send moving up a slot; VoiceOver reads the hand level it adjusts plus the automation value.

## [1.20.248] — 2026-12-08

Send automation fixes: send envelopes are now actually audible; they also work right after loading a project or duplicating a channel with effects; removing a send, bus or channel during playback closes a running write pass at that point; a send knob gesture stays with its bus; the knob drops a stale automation value at once; the envelope is advanced by the bus latency; send levels from files are capped at 0 dB like the knob; VoiceOver names the send and can adjust it.

## [1.20.247] — 2026-12-08

Send automation: the Automation "+" menu now offers each channel's sends. The envelope drives the send level sample-accurately with the same modes as volume and pan (Off, Read, Touch, Latch, Write); the send knob shows the automated level and records grabs like the fader. Pre and post sends keep their tap point. A removed send keeps its envelope visible without effect.

## [1.20.246] — 2026-12-08

Automation fixes: a held control stays with the automation across scene changes; Esc during an automation grab no longer stores a stray hand value; point edits during Latch/Write keep the pass; short jumps split passes; passes near the point limit are thinned instead of rejected; Off also drops scheduled points.

## [1.20.245] — 2026-12-08

Automation fixes: Latch/Write keep writing across normal scene changes; mode changes release the override; no stale curve value after Off → song off → Read; one commit per save, a rejected take survives a save; cancelling a save prompt re-enables writing; Esc and double-click end a grab at once.

## [1.20.244] — 2026-12-08

Automation fixes: saving during a write pass keeps it; write passes end exactly at stop; mode changes commit the open pass first; no new pass after the save prompt until the next start; commits replace only the written range; pan edits no longer cut a volume ramp; Esc and closing the mixer end a grab once; scroll/keys adjust the stored value.

## [1.20.243] — 2026-12-08

Pan automation: “+” in the arrangement's Automation section offers Volume and Pan per channel; all modes (Off, Read, Touch, Latch, Write); write with the mixer pan knob, which follows the automation during playback. Pan acts as stereo balance in the automation stage.

## [1.20.242] — 2026-12-08

Automation fixes: only a fader grab overrides and writes; song off, mode change and undo end a write pass; Write starts at the run entry and ends exactly at stop; jumps and cycles split passes; the old curve outside the written range stays intact; New/Open/Quit/Save keep the written data; loading restores the saved Off/Read state.

## [1.20.241] — 2026-12-08

Automation modes like Logic: Off, Read, Touch, Latch, Write (per envelope); the mixer fader follows the automation during playback. Ramps start exactly at cycle/jump edges; song off, song end and stop hand back to the fader on their audible edge; Read/Off switch without audio gaps. Optional file key `mode`.

## [1.20.240] — 2026-12-08

Volume automation, Read mode (stage 6): an "Automation" area below the arrangement tracks; "+" adds a volume envelope for any channel. Click adds a point, drag moves it (sixteenth grid, ⌥ for free), double-click deletes, right-click sets linear or hold. During arrangement playback the channel follows the envelope sample-accurately without clicks; in pattern loops and when stopped the fader applies. Optional file key `automation`. Pan, sends, plug-in parameters, Touch/Latch/Write and a moving mixer fader follow.

## [1.20.239] — 2026-12-08

Bus compensation fixes after review 17: new sends take effect on the next Play right away; with external clock a pending change is applied at stop only, the first beat is kept; sample-rate changes rescale the delays; thawed channels take part again; safer rollback when inserting or removing the delay stage fails.

## [1.20.238] — 2026-12-08

Latency compensation for buses (like Logic):
- Effects with latency on a bus (e.g. look-ahead compressors) now line up with the dry signal of the channels sending to them, pre- and post-fader. Channels without sends are unchanged.
- Like Logic, compensation also applies to live playing: a channel sending to a bus with latency sounds later by that amount.
- New compensation is applied while stopped; changes during playback show "alignment after stop" on the bus. Adding a channel's first send or removing its last causes a short audio gap.
- Not yet compensated (shown on the bus): buses fed by multi-output instruments or frozen channels, and totals above 250 ms.

## [1.20.237] — 2026-12-08

Automation groundwork (stage 6, not audible yet):
- New data model for envelopes across the song (fader, pan, send level, plug-in parameter) with linear or hold points. Playback and editing follow.

## [1.20.236] — 2026-12-08

Fixes after review 16:
- DAWproject import: the file is read completely before FoF asks whether to save the open project; a late import no longer replaces anything unasked, and only the most recent import counts. Clips without a length (end via playStop), disabled clips and linked clips are read correctly. Unsupported meters (e.g. 17/8) are refused with their position. Repeated equal tempo/meter points no longer get in the way. Folder mute and solo apply to their tracks. Clip start and end are rounded together so no note at a clip end is lost. Too many notes are detected while reading.
- Waveforms: no trimmed-off peak at a region edge; across fades the waveform shows the level of its loudest point, as in playback. A file replaced or deleted in the Finder is noticed within two seconds. Each finished file redraws only its own regions; very long takes get an extra, coarser level.

## [1.20.235] — 2026-12-08

- Import DAWproject (File menu): projects from Cubase, Bitwig or Studio One open as a new project. Each MIDI track becomes a linear MIDI track with its clips as regions in place; clip loops, clip start offsets, nested clips and folder tracks are unrolled. Tempo and time signature carry over; meter changes become arrangement sections. Track name, color, mute and solo are kept.
- Limits of this first version: projects with tempo changes are refused (notes would land in the wrong place), as are meter changes off a bar line. Instruments, effects, audio tracks, automation and controller curves are not imported yet; FoF lists what was left out.

## [1.20.234] — 2026-12-08

Fixes after review 15:
- Large plug-in latency (200–250 ms): the internal clock now runs far enough ahead (up to 400 ms) so every note reaches the plug-in in time, and each instrument queue holds four times as many events so fast tracks on other channels lose no notes.
- Region to cycle: only while stopped and not during recording (undo/redo too); regions extending past their section are refused instead of losing notes; the new cycle always starts at the section ("From Clip"); mute and solo carry over.
- Duplicating a section keeps its row assignments, including "Empty".
- Piano roll: quantize no longer pushes a note past the region end; the grid refreshes after song edits; with no sections it uses 4/4 like the arrangement.

## [1.20.233] — 2026-12-07

- Waveforms on the linear audio track: every region in the arrangement shows its waveform, including gain and fades, and follows trimming, moving and fading immediately. Each file is read once in the background into a three-level summary, so even hour-long takes draw smoothly without touching playback.

## [1.20.232] — 2026-12-07

- Piano roll grid follows changing time signatures: on a linear MIDI track, bar lines, bar numbers and beats follow the song sections (e.g. two bars of 4/4, then three of 7/8), as in the arrangement. A pattern track uses its own pattern's meter instead of the selected one. Grid values restart at every bar line; "1/1", quantize, new notes and the bar length menu snap to the real bar lines.

## [1.20.231] — 2026-12-06

- Region to cycle: right-click a region on a linear MIDI track → "Make Cycle in Arrangement". The region becomes a new pattern MIDI track that loops in the section where it starts. One undo step. Same menu: remove region.
- Latency compensation up to 250 ms instead of 100 ms: CHIMERA reports 180 ms in Beatbox mode so every hit lands on the grid with its set-up; FoF now compensates it fully (80 ms were missing). The outgoing clock runs correspondingly further ahead.

## [1.20.230] — 2026-12-06

- Own CPU core after second Codex review: any break (jump, different buffer, render error, backlog) stops the core at once instead of playing on with uncertain plug-in state; the timing contract for mixer integration is fixed. Not yet switched on in the mixer.

## [1.20.229] — 2026-12-06

- Own CPU core reworked after Codex review: blocks are computed strictly in order, jumps and repeats never play old audio, stopping only reports success once the plug-in is really free. Not yet switched on in the mixer.

## [1.20.228] — 2026-12-06

- Own CPU core for heavy instruments, stage two: robust against hanging plug-ins, buffer size changes and jumps. Measured: four instruments on their own cores take as long per block as one (before: four times as long). Not yet switched on in the mixer.

## [1.20.227] — 2026-12-06

- Settings (gear, ⌘,) are now their own window: above plug-in windows, movable, position remembered. Before, they disappeared behind plug-in windows and the MIDI output could not be chosen.

## [1.20.226] — 2026-12-06

- The edit window for selected steps now sits above plug-in windows (it was behind them).
- Groundwork for heavy instruments on their own CPU core (e.g. two CHIMERA): the render core is built and tested, not yet switched on in the mixer.

## [1.20.225] — 2026-12-06

- **Transpose in two clicks:** right-click a step track header ▸ "Transpose All Steps" (or "Transpose Selected Steps") ▸ ±1 octave, ±7, ±5, ±2, ±1 semitones. Without a selection a fixed note of the track moves too. One ⌘Z undoes it.
- **Edit window** (⌘I, right-click on selected steps) is now its own window: it comes to the front like Settings, can be moved and remembers its position. New: +OCT/−OCT next to the transpose knob.
- **Roll out clip:** click a clip in the arrangement ▸ "Roll Out to Linear MIDI". Exactly the notes the clip plays there (random choices fixed once) become a region on a linear MIDI track with the same output; the clip becomes empty. One ⌘Z undoes it.
- Recording onto linear tracks: redo after a recording with locating brings the takes back one by one; a second note held across the bar line keeps its length; the Piano Roll shows no position without the song.

## [1.20.224] — 2026-12-06

- Recording onto linear MIDI tracks, refinement: a note held across the bar line keeps its full length (all MIDI recording); locating to the next bar starts a separate take; recording while locating no longer hangs; the R key arms the focused linear track; moving a region during recording is no longer lost.
- Linear tracks: edits shortly before an external clock start take effect reliably; turning the song off and on again plays only from the new entry; solo on a muted track acts in the export as in playback; the Piano Roll position follows tempo changes and disappears when the song is off.

## [1.20.223] — 2026-12-06

- Linear MIDI tracks, second refinement: solo on a linear track takes effect only once the song actually runs — the pattern before stays audible; turning the song off and on again plays linear tracks only from the new entry; after deleting a channel while stopped, external clock starts with the right state; the export treats solo the same for all tracks; the Piano Roll shows the position exactly where playback is.

## [1.20.222] — 2026-12-06

- **Recording onto linear MIDI tracks** (stage 5b): the R button in the track header arms recording and the keyboard plays that track. What you play while the song runs lands at its place in the song, also from a start position in the middle. Each pass (after locating, in cycle, when looping) becomes its own take with its own undo step.

## [1.20.221] — 2026-12-06

- Linear MIDI tracks refined (Codex review): an instrument played only by a linear track no longer falls asleep; edits made while stopped apply from the first bar with external clock; solo on a linear track no longer silences everything without the song; turning the song off acts at once; a freeze during which a linear track was added is not installed; the export follows per-section solo and includes frozen targets; undo waits until a Piano Roll gesture ends; the Piano Roll closes when its track is removed and shows the playback position; new regions have the same length via menu and double-click; long songs in large time signatures are fully reachable.

## [1.20.220] — 2026-12-06

- **Linear MIDI tracks** (stage 5, first part): "+" ▸ "Linear MIDI Track" adds a MIDI track that spans the whole song. Its regions sit at fixed positions in the arrangement instead of a loop. Double-click in the row adds a four-bar region, drag moves it (⌥ without grid), the right edge changes its length, double-click on the region opens the Piano Roll, ⌫ removes it. Right-click the track header to choose the output (instrument or external MIDI with channel), add a region, rename or remove the track; M and S toggle mute and solo. The tracks play while the song runs, also after locating, in cycle and when looping. They are saved with the project (older FoF versions open it without them) and are part of the Logic and DAWproject exports. A channel played by a linear track cannot be frozen yet. Recording onto linear tracks follows.

## [1.20.219] — 2026-12-06

- DAWproject export, second refinement: patterns with only controller moves are now really included; equal notes of time-shifted tracks on the same output end as in playback (also for the Logic export); solo on a bus or audio track is exported as mute of the other channels; two exports started in quick succession write in the order they were confirmed.

## [1.20.218] — 2026-12-06

- DAWproject export refined (Codex review): rows that play elsewhere per section land on the right channel; loop and aux channels no longer appear as empty note tracks; equal notes of several tracks on one instrument end as in playback; very short notes keep playback's minimum length; patterns with only controller moves are included; solo and master level are exported; unusual characters in names no longer break the file; an existing file survives a failed export; the export runs in the background and FoF stays usable. CC tracks targeting plug-in parameters are not transferred yet.

## [1.20.217] — 2026-12-06

- **Export as DAWproject** (File menu): a `.dawproject` file for Cubase (14+), Bitwig and Studio One with all notes as FoF would play them, one track per instrument channel with instrument and effects including their settings, fader, pan and mute, CC tracks as controller curves, tempo, time signature changes and sections as markers. Cubase does not load AU plug-ins; there notes, tracks and mix arrive and the devices show as missing. Audio loops, linear audio tracks, buses and import follow later.

## [1.20.216] — 2026-12-06

- External clock: a waiting frozen take is installed half a second after the stop, so a master restarting right after stopping still starts FoF on its first pulse.

## [1.20.215] — 2026-12-06

- After code review: a waiting frozen take is installed only after the stop is audible (reverb tails ring out live) and without a restart slipping in between, including from an external MIDI master; nothing is switched while quitting.

## [1.20.214] — 2026-12-06

- Freezing during playback: the take is rendered in the background and takes over at the next stop (as in Logic); until then the channel plays live, with a notice. Switching mid-playback could drop notes already on their way to the instrument.

## [1.20.213] — 2026-12-06

- After code review: switching between two frozen sections keeps the end of the old section fully audible up to the bar line; freezing during playback no longer drops notes that were already on their way to the instrument. As in Logic, a frozen channel is audio: starting mid-loop plays what the take contains there, and randomised tracks repeat their rendered pass.

## [1.20.212] — 2026-12-06

- After code review: frozen takes with pre-roll no longer drop out when switching between frozen patterns; jumping into a silent section ends the previous take reliably; CC automation counts for the take's position; empty tracks no longer lengthen the frozen loop or block freezing; free track slots are detected right after a scene change.

## [1.20.211] — 2026-12-06

- After code review: with no free track slot in the running song a channel stays live (with a notice) instead of freezing briefly; jumping into a section whose take is silenced by solo no longer lets the previous take ring on; empty tracks of a frozen channel no longer disturb its position.

## [1.20.210] — 2026-12-06

- After code review: frozen takes no longer ring on into a pattern without a take; muted or non-solo tracks no longer disturb the take's position; with no free track slot in the running song the channel unfreezes with a notice instead of staying silent.

## [1.20.209] — 2026-12-06

- Frozen takes now follow the actual position of their tracks on every pulse instead of predicting it, so they stay in time after song edits during playback, undo, external clock and unfreezing; the 1.20.208 "freeze after next start" rule is gone. If the tracks of a frozen channel run at different positions, the channel unfreezes with a notice. Frozen tracks always keep running silently, so a pattern with 128 tracks has no room for a frozen take.
- Locating in the ruler while stopped now also applies to the next start from an external MIDI master.

## [1.20.208] — 2026-12-06

- After code review: if the song was changed during playback, freezing waits until the next start (with a notice), so the frozen take always lines up with its tracks; "instrument only" is saved only after freezing fully succeeds.

## [1.20.207] — 2026-12-06

- After code review: a take frozen during playback follows the position of its running track; "instrument only" is saved only when freezing succeeds, and the track limit is checked before rendering.

## [1.20.206] — 2026-12-06

- After code review: frozen takes continue across section boundaries like their tracks (no brief doubling, no offset after a phase change during playback); moving tracks can no longer push out a solo track; a refused freeze never changes the project.

## [1.20.205] — 2026-12-06

- After code review: frozen takes follow the clip phase of their tracks (correct on direct start and cycle jumps); several frozen channels at the track limit no longer push out a solo track; a refused freeze no longer marks the project as changed.

## [1.20.204] — 2026-12-06

- After code review: frozen channels stay live where a section plays them in another cycle position or would exceed the track limit; instrument-only freezing is checked in its own mode; arrangement changes during rendering keep the take out; no early hit in the export at a meter change; muted tracks no longer shift other tracks' randomness in the export; "end of track 1" switching is right at the moment of switching to FIXED.

## [1.20.203] — 2026-12-06

- Frozen channels in the arrangement: if a section plays other tracks on a frozen channel than its pattern, the channel unfreezes and plays live, with a note naming the section; freezing is refused with the same note.

## [1.20.202] — 2026-12-06

- After code review: the Logic export steps pulse by pulse exactly like playback (no missing hit in long clips); freezing gives early-nudged steps on fixed random tracks enough preroll; switching to FIXED during playback follows the fixed sequence right away.

## [1.20.201] — 2026-12-06

- After code review: MIDI tracks that start in a later section no longer get earlier notes in the Logic export; playback, entry and export share one step-boundary rule; "end of track 1" pattern switching hits the right wrap with fixed random direction and groups.

## [1.20.200] — 2026-12-06

- After code review: the Logic export follows the arrangement (per-section sources and clip phase), so fixed tracks export exactly as they play; fixed random direction keeps the group rhythm and only rolls which step sounds; exact entry for odd step lengths; no extra step at a section boundary in the export; CC lanes in random direction get a LIVE/FIX switch; localized undo name.

## [1.20.199] — 2026-12-06

- Dice mode per track (FEEL window): "LIVE" rolls anew on every play as before; "FIXED" makes random direction, probability and humanize play the same at the same place, also after a jump and on the next start. "REROLL" picks a new result (undoable). The Logic export of a fixed track matches what you hear. New optional file key `dice`.

## [1.20.198] — 2026-12-06

- After code review: very short fades are read with decimals, a silent region says "silent", very low gains are shown exactly.

## [1.20.197] — 2026-12-06

- After code review: inverted-polarity regions show their gain correctly and gain steps stay within limits; +1 dB on a silent region goes to −60 dB; fade handles hide while a trim makes the region narrow; VoiceOver reads fade lengths and gain.

## [1.20.196] — 2026-12-06

- After code review: fades stay at the ends of the whole region when another region covers part of it; fade handles stay in their own half; the trim preview shows the fades that will be saved; loaded gains outside −60…+12 dB are kept and gain steps never go the wrong way; fade lengths can be changed in sixteenths from the context menu and VoiceOver.

## [1.20.195] — 2026-12-06

- Linear audio regions get fades and gain: drag the small handles at a region's top corners to fade in or out; set gain in 1 dB steps from the context menu. Each change is one undo step; trimming adapts the fades. New optional file keys `fadeIn`/`fadeOut`; older versions play such regions without fades.

## [1.20.194] — 2026-12-06

- After code review: when the song end and an external stop coincide, no audio block is silenced needlessly; the last valid frames are played and recorded.

## [1.20.193] — 2026-12-06

- After code review: closed the last ordering gap in how playback and recording check an external stop's end point.

## [1.20.192] — 2026-12-06

- After code review: an external stop's end point stays in effect throughout, even with a simultaneous Stop click or a bar starting at that very moment.

## [1.20.191] — 2026-12-06

- After code review: an external stop's end point applies to linear tracks the moment the stop takes effect; playback and recording read it from the transport state themselves.

## [1.20.190] — 2026-12-06

- After code review: an external stop arriving right as the first bar starts also ends linear playback and recording at its own time.

## [1.20.189] — 2026-12-06

- After code review: whether a stop came from the external clock is now part of the transport state itself, so linear playback and recording always end at the external stop's time, even with a simultaneous Stop click or a stop right at the first bar.

## [1.20.188] — 2026-12-06

- After code review: only an external stop that actually took effect sets the end point of linear tracks, also for the first block of playback. Releasing a trim computes with exactly the file length it checks. The playback-node entry guard from 1.20.187 is removed again.

## [1.20.187] — 2026-12-06

- After code review: an external stop arriving right at playback start ends linear playback and recording at its own time. Releasing a trim reads the audio file again, so a file replaced mid-drag yields the right length. The linear track's playback node tolerates a second simultaneous call while audio connections are rebuilt.

## [1.20.186] — 2026-12-06

- After code review: an external stop's end point stays bound to the playback it ends, even across a restart. Trimming reads the audio file's length fresh at the start of each drag, so preview and result match after the file was replaced.

## [1.20.185] — 2026-12-06

- After code review: the trim handle in use stays until release even when the region gets narrow; release reads the audio file's real length. A late external stop never hits a later playback, and a second stop does not move the first one's end point. A pending "New" no longer replaces a project opened meanwhile. A tempo change affecting only internal timing starts a new version of the track.

## [1.20.184] — 2026-12-06

- After code review: a cancelled region drag snaps back and re-enables undo; loading another project or version mid-drag makes the release do nothing; very short regions can be moved (zoom in to trim); arrow keys go to the next grid point; a file replaced at the same path is measured anew. A late external stop never hits the next playback, and a stop arriving right at start ends at the right time. Load, New, the assistant and Quit check for an unconfirmed recording themselves; restoring a version applies to the project it was started in. Two tempos differing only minimally are never mixed up.

## [1.20.183] — 2026-12-06

- Linear audio regions can be edited in the arrangement: drag to move (snaps to sixteenths, ⌥ for free), drag the left or right edge to trim or extend up to the file length, click to select, ⌫ removes, ← → nudge by a sixteenth; also in the context menu and for VoiceOver. Each edit is one undo step for that region only.
- After code review: editing regions at constant tempo no longer interrupts playback; takes never land behind a later-started take; restoring a version does nothing if the project changed while saving; "Continue anyway" behaves the same for Open, New, Versions and Quit; a late external stop never hits the next playback; two tempos differing only in frames per pulse are kept apart; an armed track restarts a stopped input.

## [1.20.182] — 2026-12-06

- Linear audio track after code review: each take file closes right after recording, a stuck file no longer blocks other tracks and takes appear gap-free in start order; restoring a version or quitting no longer proceeds when a new recording started meanwhile, and the Versions window no longer hangs; a rejected external stop no longer affects the running track; a tempo change that only alters frames per pulse counts as a new version; a stalled input is detected while armed before the first take; no memory still possibly used by the audio engine is freed if it cannot be stopped; silent blocks without timestamps are counted in playback too.

## [1.20.181] — 2026-12-06

- Linear audio track after code review: Open Recent (now also asking about unsaved changes), restoring a version and the AI assistant respect a running recording; takes appear only after all earlier-started takes and file closing runs in parallel; the audio input no longer stays on just for writing files and a stalled input is detected while armed too; input changes apply safely to the next take; even a tiny tempo change plays nothing of the old version; external stop edges are fixed before the stop is processed; more loss causes in the diagnostics log.

## [1.20.180] — 2026-12-06

- Linear audio track after code review: re-delivered takes never land in a newly loaded project and takes keep recording order across tracks; a take always records the input chosen when its file was prepared; a silently stalled audio input is restarted and the take completed; the track stays briefly silent rather than playing a region version of another tempo, and constant tempo no longer splits recordings; external stop ends the track exactly at the command; Open, New, Quit and Undo first complete a running recording (one prompt if that times out); undoing a region keeps the track's input choice; duplicate region IDs are made unique on load; losses per cause in the diagnostics log.

## [1.20.179] — 2026-12-06

- Linear audio track after code review: a prepared recording file is only used by the arming it was opened for, takes finishing after loading another project stay out of it, takes always appear in recording order, quitting finishes all takes before the save prompt, a failing audio input closes takes cleanly, the track never plays a region version of another tempo and small external-clock tempo wobble no longer silences it, external stop/restart end the track exactly at the command, restarting near the old position re-syncs, mixer delete is always undoable, regions are removed by identity, hint for cycles under 0.25 s, cancelled imports leave no empty file.

## [1.20.178] — 2026-12-06

- Linear track streaming after code review: a backward jump without preparation is silent for exactly one buffer, small drift corrections never lose pending packets and a slow reader no longer stays one packet behind, region versions in use are never released early, a hard limit of requests per reader pass, no re-reading of loaded ranges, read errors wait before reopening and count only up to the file end.

## [1.20.177] — 2026-12-06

- Linear audio track after code review: playback and recording start and stop frame-accurately (also inside an audio buffer and at the song end), takes are never lost (input stays on until every take is written, a take returns with its track after undo, later passes always on top, four writers per track), tempo changes during playback leave the track silent until it has taken over the new tempo instead of playing at the wrong place, locating into the cycle no longer silences the running playback early, drift correction up to about 1000 ppm at every buffer size, safer import (no name clashes, no import into a different project or rate), hints for files at another sample rate, missing input and passes that are too short, undoable delete from the mixer, linear channels are never a track target, VoiceOver labels for regions.

## [1.20.176] — 2026-12-06

- Recording onto the linear audio track: the “R” button in its header arms it; while the song runs it records from the chosen input (right-click ▸ Input: mono 1–8 or stereo pairs). Every pass becomes its own region at its song position (cycle passes stack on top), each take is one undo step, files are saved as CAF in the FoF folder “Audio Files”. Input/output latency is compensated; at the cycle jump a take ends frame-accurately and the next continues without a gap. No monitoring yet.
- A hint appears when the input runs at a different sample rate, no folder is available or the disk is too slow.
- Streaming fixes from code review: registration and release of file sets are exclusive, unfilled packets are never played and are requested again, playback recovers after one block even with a slow reader, expired requests cost no reads, at most eight region versions are held, short reads only mark the missing part, the retry wait ends when files are released.

## [1.20.175] — 2026-12-06

- New track type “Linear Audio Track”: its own mixer channel and arrangement row; right-click to import an audio file as a region at the start position (copied at the device sample rate into the FoF folder “Audio Files”), right-click a region to remove it, all undoable. Plays sample-accurately while the song runs, including after locating, in the cycle and when the song loops. Recording and region editing follow.

---

## [1.20.174] — 2026-12-06

- Disk streaming for linear audio tracks reworked after review (not yet connected): playback orders every packet and the reader only reads from disk, region edits switch only once the new version is complete (never a gap), partially prepared jump targets are completed, error counters count what was actually played silent, packet pool verified at 44.1–192 kHz.

---

## [1.20.173] — 2026-12-06

- Disk streaming for linear audio tracks rebuilt (not yet connected): the reader writes each track's mixed sound ahead in fixed-size packets with exactly one owner at a time, jump targets are prepared in advance and adopted only for the jump the transport executes, region edits take effect from a fixed point without gaps.

---

## [1.20.172] — 2026-12-06

- Arrangement review fixes: a superseded plan no longer ends the song early, locating after the song end only moves the start position, a pending wait from the previous playback no longer blocks the next one, a pending jump into a section with a different meter starts on its bar line.

---

## [1.20.171] — 2026-12-05

- Fifth round of review fixes: disk streaming only reads the previous region map through its own safe publication slot and never evicts while the playback map is unknown; a section that starts late plays in full and the song end moves with it.

---

## [1.20.170] — 2026-12-05

- Fourth round of review fixes: a section only becomes playable once all of its tracks have a playback slot (otherwise it starts one bar later, complete), superseded plans are kept as long as playback can reach them; disk streaming keeps the block an ongoing render still needs after a region change, and every jump target gets its start block first.

---

## [1.20.169] — 2026-12-05

- Third round of review fixes: superseded plans release their tracks as soon as playback can no longer reach them, a section already reached stays playable across rapid edits, two jumps to the same bar line no longer lose the later one; every announced jump target gets its first audio block loaded first.

---

## [1.20.168] — 2026-12-05

- Second round of review fixes: each recording take is isolated from the next, a jump during disk loading keeps its target block, dense short regions play the same at any buffer size, invalid regions are rejected on load.
- Arrangement: a section never needs more tracks than a pattern, a source change right before a switch keeps the planned tracks, turning the song on while playing starts section 1 at the next bar line.

---

## [1.20.167] — 2026-12-05

- Fixes from a code review: recording to disk never loses the last block and ends cleanly on overflow or disk errors; a single disk reader, the block being played is never evicted, jump targets have reserved space; overlapping regions — the last one placed wins.
- Arrangement: correct section before two quick jumps, song start with changed rows waits for the bar line, planning counts the tracks a section really uses, clips end at time-signature changes.
- Groundwork for the linear audio track (song position in bar anchors, project format).

---

## [1.20.166] — 2026-12-05

- **Groundwork for linear audio tracks.** A reader thread streams long recordings from disk ahead of the playhead and ahead of planned jumps (cycle, locate); recording writes to disk through a ring. No user interface yet — the track follows in 1.20.167.

---

## [1.20.165] — 2026-12-05

- **Arrangement: edit clips per track.** Click a track row in a section to choose what it plays there: another pattern, empty, or the section's pattern — e.g. a bass from pattern B running through the whole song while the drums change per section. A clip runs through section changes without restarting.
- **Clip phase:** From clip (cycle starts at the clip), Continuous (counts from bar 1, phasing survives gaps) or Resume (continues across back-to-back clips, even when the pattern changes). Project default in the arrangement header, overridable per clip.

---

## [1.20.164] — 2026-12-05

- **Arrangement: play from any bar, locate and cycle.** Click the ruler to set the start point; while playing, a click jumps there at the next bar line. Drag in the ruler to set a cycle range and toggle it with the cycle button; playback repeats the range as in Logic.
- Tracks entering in the middle of a section play from their correct position in the cycle, as if they had been running since the section started — a 5-step track starting at bar 2 hits the same spots as when played through.
- The cycle range is saved with the song (optional key `cycle`).

---

## [1.20.163] — 2026-12-05

- **Arrangement view: the song on a timeline** (first step towards a FIRSTofFIFTH DAW). A new button in the transport bar switches between pattern view and arrangement. The arrangement shows a bar ruler, the sections (the song's scenes) and one row per track with cyclic clips; tick marks show where each track's cycle restarts, so a 5-step track shows its own cycles against the bar. Edit sections as in the song lane (+, click, right-click, with undo). ON plays the arrangement with a moving playhead. Double-click a clip to open its pattern.
- New projects open in the arrangement. The view is saved with the project (optional key `view`); older files open in pattern view.

---

## [1.20.162] — 2026-11-30

- **No more tremolo on audio tracks with a send.** A bus added during playback was connected to the master at 44.1 kHz instead of the audio device rate; resampling it made the engine pull the audio loop about 35 % too often, so playback kept skipping ahead and sounded like a tremolo (pre and post fader). Instruments with a send rendered 35 % too much as well. Channels now connect at the device rate.
- A duplicated audio track connects its sends right away.

---

## [1.20.161] — 2026-11-30

- **The AI assistant builds Cardinal patches.** Ask for e.g. "a warm saw bass in Cardinal with a filter envelope": the AI describes modules, knobs and cables, FIRSTofFIFTH builds the Cardinal patch and loads it into the channel, with a short explanation of what it does in the chat preview. Available modules: VCO, VCF, ADSR, VCA-1, VCA, LFO, Delay, Mixer, VCMixer, Noise, Octave and the Plateau reverb, plus the notes from FIRSTofFIFTH and the output; up to 16 voices. Every cable and knob is checked against a table taken from the module sources Cardinal ships. Requires Cardinal Synth to be installed.

---

## [1.20.160] — 2026-11-30

- **The AI assistant creates busses and sends.** Ask for e.g. "pad and lead with some reverb": the AI adds a bus with an installed reverb (or uses an existing one) and sends the channels to it with a level in dB, optionally pre fader. It sees the project's busses with their effects and every channel's sends. The chat preview lists busses and sends before you adopt. Works for new projects, a single pattern and extending a pattern; existing busses stay in a new project as before. At most two sends per channel.

---

## [1.20.159] — 2026-11-29

- Pre-fader sends: each send menu offers Post Fader and Pre Fader as in Logic. A pre-fader send keeps feeding the bus with the fader down; mute and solo still apply. Its knob ring is yellow.
- Dragging plug-ins between effect slots works on macOS 12 again (move, swap, ⌥ copy).
- Fixed: deleting a bus left the sends of other channels pointing at it, which could break later send changes on those channels.

---

## [1.20.158] — 2026-11-29

- Bus channels with sends (send/return as in Logic): the new BUS button adds a bus channel with effects, EQ, pan and fader; every other channel has two post-fader send slots with a level knob and bus choice. Solo follows the sends.
- Channel strip colors: buses red anodized, aux orange, master gold.
- Projects with buses do not open in older versions.

---

## [1.20.157] — 2026-11-28

- New FoF folder (default Documents/FIRSTofFIFTH, changeable in Settings): save, open, loop import/export and the Logic export start in its subfolders Projects, Loops and Logic Export.

---

## [1.20.156] — 2026-11-28

- New "Freeze (Instrument Only)": only the instrument is rendered, the effects stay live. Channels with UADx effects freeze this way automatically.

---

## [1.20.155] — 2026-11-28

- Fixed a crash while loading a project: a channel now joins the mix only once its instrument and all its effects are loaded.
- The song track shows a pin instead of a lock.

---

## [1.20.154] — 2026-11-28

- Step lights keep running on tracks of frozen channels.
- Several channels now freeze one after another instead of all at once.
- Turning song mode on during playback now starts the song at the next bar with scene 1.
- The pinned song track keeps its height.
- Channels with The Usual Suspects emulators freeze at real-time speed, avoiding distortion.

---

## [1.20.153] — 2026-11-28

- Frozen channel strips are anodized light blue; while freezing, the blue rises from the bottom as a progress bar.

---

## [1.20.152] — 2026-11-28

- Freezing no longer loses the first notes: before rendering, FoF plays the pattern's first note as a probe until the plug-in actually sounds (samples or firmware still loading), then resets and freezes.
- Frozen channels no longer append "frozen" to the plug-in name; the ice blue shows it.

---

## [1.20.151] — 2026-11-28

- Projects with many plug-ins no longer freeze while loading: plug-ins in the helper process now load one after another (instruments first), so restoring each sound takes milliseconds instead of waiting for a one-second timeout.

---

## [1.20.150] — 2026-11-28

- Frozen channels are shown in ice blue in the mixer.
- The song track can be pinned (lock in its header): it stays at the top while the tracks scroll.
- Steps can be narrower (16–120 points instead of 30–120), so a 64-step track fits the window.

---

## [1.20.149] — 2026-11-28

- Fixed a crash when pressing "+" on a channel strip (adds an aux for a multi-output instrument) while a heavily loaded plug-in was rendering (macOS 12). FoF now pauses rendering briefly for such rewiring.
- Plug-in load times are written to the system log (category `load`) to find slow project loading.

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

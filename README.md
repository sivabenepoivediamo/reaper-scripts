# reaper-scripts

A collection of my [ReaScripts](https://www.reaper.fm/sdk/reascript/reascript.php), small tools that run inside [REAPER](https://www.reaper.fm/) and edit your project: MIDI items, tracks, envelopes, automation.

This is a personal playground, so expect things to be rough, opinionated and occasionally half-finished. Each script lives in its own file at the top level of the repository.

## Scripts

Click a script to jump to its documentation.

| Script | File | Language | What it does |
| --- | --- | --- | --- |
| [contrapunctum](#contrapunctum) | `contrapunctum.lua` | Lua + ReaImGui | Counterpoint generator that writes MIDI items: a step-sequencer melody or imported MIDI, voices derived from it (inversion, retrograde, degree and octave shift, time scaling, delay), one looping item per voice on its own track, with a 402-scale library and a mixer |
| [melodythesaurus](#melodythesaurus) | `melodythesaurus.lua` | Lua + ReaImGui | Implementation of Slonimsky's *Thesaurus of Scales and Melodic Patterns* that writes MIDI items: a base pattern of equal divisions, 13 interpolation, ultrapolation and infrapolation operations, permutation, inversion and retrograde on any range of steps, optional chord harmony and arpeggio, one looping item per voice on its own track |
| [rhythmlab](#rhythmlab) | `rhythmlab.lua` | Lua + ReaImGui | Modular rhythm pattern generator that writes MIDI items: Euclidean, Clough-Douthett, Deep Rhythm, Tihai and nested Grid generators, tuplets edited on a circle, an independent velocity grid and an independent automation grid |

More to come.

## Installation

### With ReaPack (recommended)

[ReaPack](https://reapack.com) installs the scripts for you and keeps them up to date.

1. Install ReaPack if you do not have it yet (see [reapack.com](https://reapack.com)), then restart REAPER.
2. Install **ReaImGui**: **Extensions > ReaPack > Browse packages**, search for ReaImGui, install it and restart REAPER. The scripts that use it show a message and stop without it.
3. Open **Extensions > ReaPack > Import repositories...** and paste this URL:
   ```
   https://raw.githubusercontent.com/sivabenepoivediamo/reaper-scripts/main/index.xml
   ```
4. Open **Extensions > ReaPack > Browse packages...** and search for the script you want.
5. Right-click it, choose **Install**, then click **Apply**.
6. Open **Actions > Show action list** and run the script (it is listed as `Script: contrapunctum.lua`, `Script: melodythesaurus.lua` or `Script: rhythmlab.lua`). The section of each script below says what to select first: contrapunctum and melodythesaurus need no selection, rhythmlab writes into a selected MIDI item.

The scripts are installed in `Scripts/sivabenepoivediamo-scripts/`, in a `MIDI` or `Scripts` subfolder, and ReaPack adds them to the action list for you. To update, use **Extensions > ReaPack > Synchronize packages**. ReaPack also does this on its own at startup, and every change to a script is published as a new version.

### Manual

1. Install **ReaImGui** from ReaPack: **Extensions > ReaPack > Browse packages**, search for ReaImGui, install and restart REAPER.
2. In REAPER, open **Options > Show REAPER resource path in explorer/finder**.
3. Copy the `.lua` file into the `Scripts` folder (or a subfolder of it).
4. Open **Actions > Show action list**, press **New action > Load ReaScript**, and choose the file. It is now an action you can run, put on a toolbar or bind to a key.
5. Run the action. The section of each script below says what to select first.

## Credits

- **contrapunctum** is a port of my contrapunctum web app, developed before the script was written. The counterpoint modes and the voice model come from it. The quantize and transpose logic for imported MIDI is ported from my musicpp `quantize_transpose.h`.
- **melodythesaurus** is an implementation of Nicolas Slonimsky's *Thesaurus of Scales and Melodic Patterns* (1947).
- **rhythmlab** is a port of my [rhythmlab web app](https://sivabenepoivediamo.github.io/rhythmlab/) ([source](https://github.com/sivabenepoivediamo/rhythmlab)), developed and refined before the script was written. The generators, transforms, grid stages and tuplet model come from it.

## Contributing

These are personal experiments, but ideas and bug reports are welcome. Open an issue if something behaves wrong, with the script name, your REAPER and ReaImGui versions and the steps that lead to it.

---

## contrapunctum

A counterpoint generator for REAPER. You write a melody in a step sequencer (or import one from MIDI), derive other voices from it with inversion, retrograde, diatonic and octave shifts, time scaling and delay, and write every voice as a looping MIDI item on its own track. It is a port of the contrapunctum web app, which I developed before writing this script. The import quantizing and transposing logic is ported from my musicpp `quantize_transpose.h`.

By default the script is in **Live** mode: it rewrites the generated items every time you change anything, so you hear the counterpoint change as you edit it.

Requires the **ReaImGui** extension (ReaPack > Browse packages > ReaImGui). Without it the script shows a message and stops.

### How it works

Everything lives in one project key and scale. A piece is a list of up to 16 **voices**, and each voice is one of three kinds:

| Voice | Made with | What it is |
| --- | --- | --- |
| Melody | **+ Melody** | A pattern of steps you draw in the step sequencer |
| Counterpoint | **+ Counterpoint** | Derived live from any other voice, including another counterpoint voice, so chains work. A voice can never be its own source |
| Imported | **Import MIDI** | Notes read from MIDI in your project. Source material only, unless you tick **Render to its own track** |

Time is counted in **steps**. A step is a fraction of a beat set by **Steps per beat** (16th notes by default). Pitch is counted in **scale degrees**, with 0 on the root, so the same melody follows the scale you pick.

When you press **Generate** (or leave **Live** on), every voice that has a track is written as one MIDI item exactly one cycle long, with its loop-source option on. Drag the right edge of the item in REAPER to loop it.

### Key and scale

- Pick the root note and its octave (C4 is middle C, MIDI note 60).
- The scale button opens a searchable list of **402 scales** in nine groups: Major and minor, European, Asian, Indian, Pentatonic, Modal, Jazz, Symmetric and Misc. Hover a scale to see its semitones.
- Scales with any number of notes work, because voices are stored as degrees. Changing the scale clamps melody degrees into the new range.
- Counterpoint always works in the project scale.

### Melody editor

The sequencer shows one column per step, with the root row shaded and the start of every beat highlighted. The vertical range is minus one scale length to plus one scale length, in degrees.

- **Drag** to paint pitch.
- **Right-click** a step to toggle a rest.
- **Shift+click** a step to tie it to the previous note, which makes that note longer.
- The **steps** slider and number box set the length, from 1 to 512. **Ctrl+click** the slider to type a value. Steps cut off while you drag are restored if you drag back up.
- **Random** fills the pattern with a random walk (some rests and ties), **Clear** turns every step into a rest.
- **Transposition:** **Octave** (-3 to 3) and **Degree (diatonic)**, which moves the voice along the scale.

A new melody starts with 32 random steps.

### Counterpoint editor

| Control | What it does |
| --- | --- |
| Source | The voice this one is derived from. Voices that would create a loop are not listed |
| Mode | The transformation (see below) |
| Pivot note | For the modes with an inversion: which note of the source the mirror is centred on, counted from 1 in the order the notes play |
| Free (chromatic) inversion | Mirror every pitch by semitones around the pivot, instead of mirroring scale degrees. Notes may leave the scale |
| Octave, Degree (diatonic) | Transposition, applied after the mode |
| Time scale | 25% to 800% in steps of 5. Scales the gaps between note starts (the first note stays put) and the durations |
| Link duration and rhythm | On by default. Untick it to get separate **Duration** and **Rhythm** sliders |
| Delay (steps) | Moves the voice later, from 0 up to twice the source length |

| Mode | Result |
| --- | --- |
| None | A copy of the source, with only transposition, timing and delay applied |
| Inversion | Mirrors every degree and octave around the pivot note, staying inside the scale |
| Retrograde | Plays the source backwards, rhythm included |
| Retrograde of inversion | Inverts, then reverses |
| Inversion of retrograde | Reverses, then inverts (the pivot is counted in the reversed melody) |

A counterpoint voice loops on its own cycle. Its length is the source length times the time scale, so a voice at 200% takes twice as long to come round again and drifts against the source. Delay moves when it enters without changing that length.

### Importing MIDI

**Import MIDI** reads notes from the first of these that applies, and the hint under the buttons says which:

1. the selected MIDI items,
2. the time selection (on the selected tracks, or on all tracks if none is selected),
3. the region under the edit cursor (same track rule).

Muted notes are skipped, and in the time selection and region cases the items this script wrote are ignored. The notes are stored in quarter notes, so everything below stays live and can be changed at any time.

- **Fit:** **Keep as is**, **Quantize to scale** (out-of-scale notes snap to the lower neighbour, or the upper one if that would merge two different consecutive notes) or **Transpose to scale** (maps degree by degree from the source key and scale to the project scale).
- **From** and **Detect:** with Transpose, set the source key and scale by hand, or press **Detect**. Detection runs automatically on import. It scores every root and scale by how much of the note duration they cover, with a mild preference for seven-note scales.
- **Snap timing to grid** (on by default) rounds starts and durations to whole steps.
- **Render to its own track** (off by default) writes the imported voice to a track as well. Off, it is only source material for counterpoint voices.
- The info line shows the note count, the length in beats and, with Keep as is, how many notes fall outside the project scale. **Set project key to ...** then copies the detected key and scale to the project.
- **Re-read source** reads the original items, range or region again.

The source length is rounded up to whole beats and that is the length of its cycle.

### Writing to REAPER

- **Generate** writes every voice as a looping item on its own track and adds one undo step. **Live** does the same shortly after every change, without undo points.
- New tracks are inserted after the last voice track, named and coloured after the voice, with ReaSynth if you want it. A voice can also use an existing track (see below).
- Re-generating replaces only the items this script wrote. **Your changes to them are kept:** moving an item shifts the voice, and resizing it sets the voice's length. **Reset edits** forgets them.
- Notes of the same pitch that overlap are trimmed, and pitches outside 0 to 127 are folded back by octaves.

#### Output tab

| Control | Range | What it does |
| --- | --- | --- |
| Start at | Edit cursor, Time selection start, Region start | Where the piece begins. With the edit cursor, the start is fixed at the first Generate and does not follow the cursor. **Move start to edit cursor** re-places it |
| Length | 3 options | **One cycle** (default, extend in REAPER to loop), **Fixed number of bars** (1 to 256) or **Fill time selection / region** (only with the other two start modes) |
| Steps per beat | 2, 3, 4, 6, 8 | 8th notes, 8th triplets, 16th notes (default), 16th triplets, 32nd notes |
| Gate | 10 to 100% | Note length as a share of its written duration (imported voices always use 100%) |
| Add ReaSynth to new tracks | On, Off | Adds ReaSynth to every track the script creates |
| Color tracks and items | On, Off | Uses the voice colour |
| Write mixer to tracks on Generate | On, Off | Applies the Mixer tab to the tracks |
| Set loop points to the piece | Off, On | Sets the loop range and turns repeat on |

**Clear generated items** removes everything the script wrote and **Reset item edits** forgets all moves and extensions.

#### Mixer tab

One row per voice that has a track: volume (-60 to +12 dB, bottom is -inf), pan (-100 to 100), **M** (mute), **S** (solo), velocity (1 to 127) and MIDI channel (1 to 16). Volume, pan, mute and solo are applied to the track at once, and **Read from REAPER tracks** pulls them back from the tracks. Velocity and channel go into the notes on the next write.

#### Track section

Every voice that has a track has a **Track** section in its editor:

- **Track** picks **New track on Generate** or an existing track (**Use selected** takes the selected one, **Show** scrolls to it). An existing track keeps its name and colour.
- **Reset edits** and **Clear items** act on this voice only.
- **Rename and color this track** and **Freeze** (never overwrite this voice's items).

#### Removing voices

The **x** on a voice removes it and the track the script created for it, if nothing else is on that track. Tracks you assigned yourself are only emptied. Voices derived from the removed one switch to another source, or become melodies if there is none. **Clear all** (click twice) removes every voice, its items and the tracks it created.

### Score preview

The piano roll above the tabs shows every voice in its colour, imported sources dimmed, muted voices faded, and one extra loop dimmed after the items end, so you see how the voices meet. Bar numbers, C octave labels and the play position are drawn too.

### Usage

1. Set the key and scale.
2. Draw a melody, press **Random**, or select MIDI and press **Import MIDI**.
3. Press **+ Counterpoint**, choose the source and the mode, and adjust pivot, shifts, time scale and delay.
4. Press **Generate**, or leave **Live** on and just edit.
5. Extend the items in REAPER to loop them, or use a fixed number of bars in the Output tab.

The first time you run it, it starts with a melody and an inversion of it.

Settings are remembered **per project**: the voices, steps, scale, mixer and output settings are saved in the project itself, shortly after every change and when you close the window.

### Shortcuts

| Action | Result |
| --- | --- |
| Drag in the sequencer | Paint pitch |
| Right-click a step | Rest on or off |
| Shift+click a step | Tie to the previous note |
| Ctrl+click a slider | Type a value |
| Double-click a slider | Back to its default |
| Space, Ctrl+Z, Ctrl+Shift+Z (or Ctrl+Y), Ctrl+S | Handed to REAPER (play, undo, redo, save) unless you are editing a field |
| Clear all, twice | Confirm and clear everything |

### Defaults

| Setting | Default |
| --- | --- |
| Key and scale | C, octave 4, Ionian (Major) |
| Steps per beat, gate | 4, 92% |
| Start, length | Edit cursor, one cycle (fixed bars: 8) |
| Add ReaSynth | Off |
| Color, write mixer | On |
| Set loop points | Off |
| Live | On |
| Theme | Dark (toggle with **Bright** or **Dark** at the top) |
| New melody | 32 random steps |
| New counterpoint | Mode None, time scale 100% linked, delay 16 steps |
| Imports | Keep as is, snap on, not rendered |
| Mixer | 0 dB, alternating pan (-35, 35, -18, 18 ...), velocity 96, channel 1 |

---

## melodythesaurus

A melodic pattern generator for REAPER, an implementation of Nicolas Slonimsky's *Thesaurus of Scales and Melodic Patterns* (1947). You start from a **base pattern**, the notes you get by cutting one or more octaves into equal parts, and an **operation** adds neighbour notes around those base notes by fixed semitone offsets: after them (interpolation), before them (ultrapolation), below them (infrapolation), or a combination of the three. The result is mirrored into a cycle, can be reshaped with permutation, inversion and retrograde on any range of steps, and can get a **harmony** voice (chords built under every note) and an **arpeggio** of those chords. Every voice is written as a looping MIDI item on its own track.

By default the script is in **Live** mode: it rewrites the generated items every time you change anything, so you hear the melody change as you edit it. When you open the script with Live on, it writes the items right away.

Requires the **ReaImGui** extension (ReaPack > Browse packages > ReaImGui). Without it the script shows a message and stops.

### How it works

Pitch is counted in **semitones** from the **root note** (C4, MIDI note 60, by default), and time in **steps** whose length you choose (1/8 notes by default). The pipeline has four stages, and the score at the top of the window always shows the result:

1. **Base pattern:** `Divisions` equal parts of `Octaves` octaves. Note i is round(i x 12 x octaves / divisions) semitones above the root, for i from 0 to divisions. One octave in 2 divisions gives 0, 6, 12. Three divisions of one octave give 0, 4, 8, 12.
2. **Operation:** inserts neighbour notes around the base notes by offsets in semitones (see below).
3. **Mirror:** the sequence is followed by itself reversed, without repeating the turning point, and ends on the first note again. A sequence of n notes becomes a cycle of 2n - 1.
4. **Transforms:** permutation, inversion and retrograde on ranges of steps you select, applied in the order you made them.

The line above the score shows the number of notes, the base pattern, the smallest interval between neighbours and the span in semitones.

### Operations

Offsets are called **k**, **l** and **m**, in semitones from -12 to 12. In the table, **a** is a base note and **b** is the next one.

| Operation | Offsets | What it adds |
| --- | --- | --- |
| Interpolation | k list | After each base note, the notes a + k, one for each value of the list |
| Symmetric Interpolation | k list | Works on pairs of intervals: the first note of a group is followed by its a + k notes, and the note after the middle one is approached by the same offsets from below, so the figure mirrors around the middle note |
| Asymmetric Interpolation | k and l pairs | Like Symmetric, with separate offsets going up (k) and coming down (l) |
| Ultrapolation | k list | Before each base note except the first, the notes b + k, played from the last value of the list to the first |
| Infrapolation | k list | After each base note, the notes a - k |
| Infra-Interpolation | k, l | a, a - k, a + l |
| Inter-Infrapolation | k, l | a, a + k, a - l |
| Infra-Ultrapolation | k, l | Around every base note x: x + l before it and x - k after it (the first note only gets the one after, the last only the one before) |
| Inter-Ultrapolation | k, l | a, a + k, b - l |
| Ultra-Interpolation | k, l | a, b + k, a + l |
| Infra-Inter-Ultrapolation | k, l, m | a, a - k, a + l, b + m |
| Inter-Infra-Interpolation | k, l, m | a, b - k, a - l, a + m |
| Ultra-Infra-Interpolation | k, l, m | a, b + k, a - l, a + m |

With a list (Interpolation, Symmetric, Ultrapolation, Infrapolation) use **+ k** and **- k** to add or remove values. In Interpolation, Symmetric and Ultrapolation the values are kept ascending and at least one semitone apart. In Asymmetric Interpolation, k and l go in pairs (**+ pair**, **- pair**), with k ascending and l descending. Infrapolation takes the values in any order. Drag the **::** handle of a value (or pair) onto another one to swap them: the ordering rule is suspended until you edit a value again. **Reset offsets** restores the operation's defaults, and each operation remembers its own offsets while you switch between them.

### Score and step strip

The score draws the result as a ladder of dots, one column per step. The notes that equal a base note are the large light dots, on their own horizontal lines labelled with the note name, and the inserted notes are smaller. With harmony on, the chord tones are small dots above and below, and while REAPER plays, a red line follows the playback. The step strip under the score numbers the steps from 0. **Drag across the strip** to select a range of steps for the Transform tab. Steps already changed by an enabled transform are tinted.

### Transform tab

Select two or more steps on the strip, then press one of the buttons:

| Button | Name | Result |
| --- | --- | --- |
| P | Permutation | Swaps two steps (needs exactly two selected) |
| I | Inversion | Mirrors the selected notes around the first note of the selection |
| R | Retrograde | Plays the selected notes backwards |
| RI | Retrograde inversion | Reverses, then inverts |
| IR | Inversion retrograde | Inverts, then reverses |

Every press adds an **edit** to the list below the buttons, applied in the order you made them to the mirrored sequence, so step numbers always refer to the cycle you see. Click an edit to switch it on or off, **x** deletes it. **Remove edits in selection** and **Clear all edits** clean up in bulk, and **Deselect** clears the selection.

### Harmony

Switch **Harmony** on to add a chord under each melody note. The chords are built from the notes of the cycle, and each step has its own **voice**: which voice of the chord the melody note plays. Three methods:

| Method | How the chord is made |
| --- | --- |
| Rotational | A list of **intervals** (such as `4 3 5`, a major triad) is stacked from the melody note. The **Voice** slider chooses which voice of the chord the melody note is, which rotates the stack, so voice 1 of a major triad gives the first inversion. Until you move the slider, the steps alternate between voice 0 and voice 1 |
| Fixed shape | A list of **positions** in semitones (such as `0 4 10`) is a chord shape. The **Role** slider (root, m2, M2, ... M7) says how far above the root of the shape the melody note sits, and the shape is placed to match. The melody note is added to the chord if it is not already part of the shape |
| Autochordal | The pitch classes in the cycle are searched for chords. **Auto** uses three-note chords, or switch it off and pick 2 to 4 notes (never more than the number of different pitch classes). **Include non-major/minor chords** also looks for diminished, augmented, sus, quartal, 6th and other types. Every melody note gets the detected chords that start on it first, then the others that contain it, and the voice picks one of them. Notes that no chord covers get a generic chord from their nearest pitch classes, shown in parentheses. The detected chords are listed under the controls |

Rotational and Fixed shape come with 14 **presets**: major, minor, diminished and augmented triads, dominant, major, minor, half-diminished and diminished 7ths, sus2, sus4, add9, whole-tone and quartal. Type any list into the text field (numbers separated by spaces, the field says if it is invalid).

The **Harmony** track plays the chord tones other than the melody note, with the same step length and gate as the melody.

### Arpeggio

**Arpeggio** needs Harmony: the switch is greyed out while Harmony is off, and turning Harmony off turns Arpeggio off. The Arpeggio track plays every note of the step's chord, melody note included, one after the other inside the step. The **Arp pattern** is up, down, up/down (down on every other step starting with the second), down/up, or random. Random shuffles every step: **reroll** picks a new seed.

### Voicing tab

With Harmony on, the **Voicing** tab shows one bar per step. Drag in the graph to choose the voice of each step: bars you set yourself turn to the highlight colour, and hovering a step tells you which chord it makes. **Randomize** picks a random voice for every step and **Clear overrides** returns to the defaults. The overrides are kept per method.

### Tracks tab

One row per voice (**Melody**, **Harmony**, **Arpeggio**), each with a switch, a colour, a track name and a velocity slider.

- **Switch:** writes the voice to its track. Turning it off removes its item.
- **Colour and name** go to the track and the item.
- **Velocity** is the base velocity of the voice (melody 100, harmony 80, arpeggio 90).

Each voice is one MIDI item, exactly one cycle long, with its loop-source option on. Drag the right edge of the item in REAPER to loop it.

### Output tab

| Control | Range | What it does |
| --- | --- | --- |
| Step | 1/4, 1/8, 1/8T, 1/16, 1/16T, 1/32 | Duration of one step of the sequence |
| Note length | 10 to 100% | Note length as a share of its step |
| Accent | -64 to 64 | Velocity added to the notes that belong to the base pattern |
| Channel | 1 to 16 | MIDI channel of all voices |
| Add ReaSynth to new tracks | On, Off | Adds ReaSynth to every track the script creates (off by default) |

### Writing to REAPER

- **Generate** writes every voice that is on and adds one undo step. **Live** does it shortly after every change, without undo points.
- New tracks are inserted after the last voice track, named and coloured after the voice, with the melody in the centre, the harmony to the left and the arpeggio to the right. The first piece starts at the start of the time selection if there is one, otherwise at the edit cursor. That start is fixed at the first Generate, and **Clear all** forgets it.
- Re-generating replaces only the items this script wrote, and **keeps your changes to them**: moving an item shifts the voice, and resizing it sets how long the voice loops.
- **Play** starts REAPER from the start of the piece and **Stop** stops it. The space bar plays and stops from the edit cursor.
- **Clear all** (click twice) removes the items and the tracks the script created, and turns Live off. A track that still holds other items is kept and only loses the generated one.

### Usage

1. Set the octaves, divisions and root note.
2. Pick an operation and move its offsets.
3. Select a range on the step strip and try P, I, R, RI and IR.
4. Switch Harmony on and pick a method, then Arpeggio if you want it.
5. Press **Generate**, or leave **Live** on and just edit.
6. Extend the items in REAPER to loop them.

Settings are remembered **per project**: the pitch grid, operation and its offsets, edits, harmony, tracks and output settings are saved in the project itself, shortly after every change and when you close the window.

### Shortcuts

| Action | Result |
| --- | --- |
| Drag across the step strip | Select a range of steps |
| Double-click a slider | Back to its default |
| Drag a **::** handle | Swap two offsets (or two pairs) |
| Drag in the Voicing graph | Set the voice of each step |
| Space, Ctrl+Z, Ctrl+Shift+Z (or Ctrl+Y), Ctrl+S | Handed to REAPER (play, undo, redo, save) unless you are editing a field |
| Clear all, twice | Confirm and clear everything |

### Defaults

| Setting | Default |
| --- | --- |
| Pitch grid | 1 octave, 2 divisions, root C4 (MIDI 60) |
| Operation | Interpolation, k = 1 |
| Harmony, Arpeggio | Off (Arpeggio needs Harmony) |
| Harmony method | Rotational, intervals `4 3 5` |
| Arp pattern | Up |
| Step, note length | 1/8, 90% |
| Accent, channel | 16, 1 |
| Velocity | Melody 100, harmony 80, arpeggio 90 |
| Add ReaSynth | Off |
| Live | On |
| Theme | Dark (toggle with **Bright** or **Dark** at the top) |

---

## rhythmlab

A rhythm generator for REAPER. You build a cyclic pattern on a circle, shape it with transforms, swing and nested tuplets, and write it as notes into a MIDI item. A second grid with a curve turns the same kind of structure into note velocities, and a third one prints automation (MIDI CC, pitch bend, channel pressure or any track envelope). It is a port of the rhythmlab web app, which I developed and refined before writing this script: [try it in the browser](https://sivabenepoivediamo.github.io/rhythmlab/) or read its [source](https://github.com/sivabenepoivediamo/rhythmlab).

By default the script is in **Live** mode: it rewrites the selected item(s) every time you move any parameter, so you hear the pattern change as you edit it.

Requires the **ReaImGui** extension (ReaPack > Browse packages > ReaImGui). Without it the script shows a message and stops.

### How it works

A pattern is a cycle of **n** steps. Each step is an onset (a note) or a rest. The pipeline has five stages, and the circle on the left of the window always shows the result:

1. **Generator:** one of five algorithms picks the onsets (see below).
2. **Transforms:** Mode, Rotation, Complement and Reverse.
3. **Tuplets:** spans of the circle that are replaced by their own subdivision, nested as deep as you like.
4. **Swing:** delays every second onset.
5. **Writing:** the cycle is repeated and written as MIDI notes, with an optional velocity grid and automation lane.

Positions are measured in steps, starting at 0 at the top of the circle and running clockwise.

#### Generators

| Generator | Parameters | What it does |
| --- | --- | --- |
| Euclidean | n, k | Spreads k onsets as evenly as possible over n steps (Bjorklund) |
| Clough-Douthett | n, k | The maximally even set of k onsets in n steps, at positions floor(i x n / k) |
| Deep Rhythm | n, k, m | Onsets at i x m (mod n) for i below k |
| Tihai | n, m | m equal groups of onsets separated by equal gaps of rests, fitting exactly n steps. **Pseudo-tihai** accepts the nearest shorter tihai padded with onsets when no exact one exists. If none exists the pattern error is shown in red |
| Grid | base algorithm, n, k, m, grouping | Builds a base pattern, then fills it in stages (see below) |

Steps n go from 1 to 128, and k never exceeds n.

#### Transforms

- **Mode:** keeps the number of onsets and rotates the interval structure, like a musical mode (Euclidean, Clough-Douthett, Deep Rhythm and Grid).
- **Rotation:** shifts the whole pattern by that many steps.
- **Complement:** swaps onsets and rests.
- **Reverse:** plays the pattern backwards.

#### Grid and stages

The Grid starts from a **base algorithm** (Subdiv, Euclidean, Clough-Douthett, Deep Rhythm or Tihai) and a **grouping vector** such as `3, 2` (comma separated, every value above 0). Then it fills the rests in stages:

- **Stage 0** is the base pattern.
- With a grouping of more than one value, the next stage marks the start of every group of the grouping vector, laid end to end along the cycle.
- Every later stage puts one new onset in the middle of every run of rests (**Left** puts it on the left side of an even run instead of the right) and repeats until no rest is left.

Each onset remembers the stage that created it: 1 for the base pattern, 2 for the next, and so on. You choose which stage is played by clicking a row of the **stage matrix**, which shows every stage at once. On the circle, onsets from early stages are drawn larger. **Irregularity** moves the odd-sized group of the Subdiv base.

#### Swing

**Swing** (0 to 100) delays every second onset of the base pattern towards the next onset, by up to half of the gap. Tuplets have their own swing in their editor.

### Tuplets

Tuplets are edited directly on the circle.

1. Click two steps on the circle to mark the start and the end of a span. The span can wrap around the end of the cycle. **Esc** cancels a half-made selection.
2. The tuplet editor opens. **Divide into** (2 to 64) sets the number of slots, **Pattern** picks what fills them (All onsets, Euclidean, Clough-Douthett, Deep Rhythm, Tihai or Grid, with the same controls as the main generators), and **Swing** delays every second onset inside the span.
3. **Override base onsets** (on by default) silences the base onsets that fall inside the span, so the tuplet replaces them. They are drawn as rings. Turn it off to play both.
4. Click an arc or its number to edit a tuplet later.

To nest a tuplet, click two boundary points on the same arc: the slots between them become a new tuplet with its own division and pattern. The same can be done by numbers (**Nest by numbers** in the editor, **Add by step numbers** in the left column). **< Parent tuplet** goes one level up. **Cancel** restores the tuplet as it was, **Done** keeps it and **Remove** deletes it. Tuplets cannot overlap, and a tuplet outside the cycle is dropped when you change the number of steps.

### Dynamics

The **Dynamics** tab turns a second, independent grid into note velocities. It works with any note generator.

- The grid has all the controls of the Grid generator, plus its own **Step** length (same as the notes, or 1/32 to 1/2).
- The curve maps the stage of the grid onset under each note to a level: the left edge is stage 1 (the base onsets), the right edge is the last stage, and up is full level. Notes that land on a rest of the dynamics grid use the right edge.
- Velocity is **Velocity** (Output tab) x the curve level, from 1 to 127. The tab lists the resulting velocity of every stage.

#### Curve editor

Click to add a point, drag to move it, right-click a point to remove it. The presets are Classic, Linear, Fast drop, Slow drop and Flat. **Smooth between points** rounds the segments and **Invert** flips the curve upside down. The default is Slow drop.

### Automation

The **Automation** tab prints a lane from another independent grid, with its own curve and step length. Every onset of the grid becomes one value: the stage goes through the curve, and the result goes into the range set by **Min** and **Max**, with **Offset** added. It works with any note generator.

| Destination | Result |
| --- | --- |
| MIDI CC | Control change events on the output channel. Pick the CC number (0 to 127) |
| MIDI pitch bend | Pitch bend events |
| MIDI channel pressure | Channel aftertouch events |
| Track envelope / FX parameter | Envelope points on any track envelope |

- **Follow selected envelope** (on by default) targets the envelope you select in the arrange view. The last one stays when you deselect. Untick it to pin the target.
- **Use last touched FX parameter:** touch any plugin parameter and press this button. The envelope is created, shown and pinned. Only track FX are supported, not take FX or input FX.
- **Point shape:** Square (hold value), Linear or Smooth.
- **Min** and **Max** are in the destination's own units (0 to 127, the pitch bend range, a parameter's range, dB for volume envelopes). Min above Max inverts the lane.
- **Replace data in range** removes existing events of that lane inside the written range first. In Live mode it is always on.

Automation is only written over the range the notes cover. If the destination is not ready (for example no envelope is selected), the notes are still written and the status line tells you what was skipped.

### Writing to MIDI

- **Write to selected MIDI item(s)** writes into every selected MIDI item. **Create new MIDI item** makes one on the selected track at the edit cursor, or over the time selection if you tick that option in the Output tab.
- **Repetitions** is how many times the cycle repeats. The length menu decides how that relates to the item: repeat N times and keep the item length, repeat N times and resize the item to fit (the default), or fill the whole item and ignore N.
- **Step** is the duration of one pattern step (1/32, 1/16, 1/8, 1/4 or 1/2).
- **Live** rewrites the selected item(s) whenever a parameter changes. It only removes the notes it wrote itself, and it adds one undo step after you stop editing.
- **Existing notes** decides what the first write does with notes already in the item: keep them, remove notes of the pitch, or remove all notes.

### Usage

1. Select a MIDI item, or a track if you want a new item.
2. Open a generator tab, set n and k, and watch the circle.
3. Add tuplets on the circle, and swing if you like.
4. In the Dynamics and Automation tabs, shape the velocity grid and the automation grid.
5. Press **Write** (or **Ctrl+Enter**), or leave Live on and just edit.

The mouse wheel changes any number field or slider it is over, and double-clicking a slider returns it to its default. **Reset defaults** restores every setting. Settings are remembered between runs: the pattern, tuplets, curves, dynamics, automation and output (not the Live switch or the selected envelope).

### Controls

**Top bar and Output tab**

| Control | Range | What it does |
| --- | --- | --- |
| Repetitions | 1 to 4096 | How many times the cycle repeats |
| Length mode | 3 options | How the repetitions relate to the item length |
| Step | 1/32 to 1/2 | Duration of one pattern step |
| Live | Off, On | Rewrite the selected item(s) on every change |
| Pitch | 0 to 127 | Note pitch (the note name is shown next to it) |
| Channel | 1 to 16 | MIDI channel of notes and of MIDI automation |
| Velocity | 1 to 127 | Base velocity, scaled by the Dynamics tab |
| Note length (x step) | 0.05 to 1 | Note length as a fraction of a step |
| Legato | Off, On | Hold each note until the next onset |
| Existing notes | 3 options | What the first write does with existing notes |

**Generator tabs**

| Control | Range | What it does |
| --- | --- | --- |
| Steps (n) | 1 to 128 | Length of the cycle |
| Onsets (k) | 1 to n | Number of onsets (Euclidean, Clough-Douthett, Deep Rhythm, Grid) |
| m | 1 to 128 | Multiplicity (Deep Rhythm) or modularity (Tihai) |
| Mode | -128 to 128 | Rotates the interval structure |
| Rotation | -128 to 128 | Shifts the pattern by steps |
| Complement, Reverse | Off, On | Swap onsets and rests, play backwards |
| Swing | 0 to 100 | Delay of every second onset |

### Shortcuts

| Action | Result |
| --- | --- |
| Ctrl+Enter | Write to the selected item(s) |
| Esc | Cancel a half-made tuplet selection |
| Mouse wheel on a field | Change the value by one step |
| Double-click a slider | Back to its default |
| Right-click a curve point | Remove the point |

### Defaults

| Setting | Default |
| --- | --- |
| Generator | Euclidean, n 16, k 5 |
| Clough-Douthett | n 16, k 7 |
| Deep Rhythm | n 16, k 5, m 3 |
| Tihai | n 16, m 3 |
| Grid | Euclidean base, n 16, k 5, m 3, grouping `3, 2` |
| Transforms, swing | 0 or off |
| Pitch, channel, velocity | 36 (C2), 1, 100 |
| Note length, legato | 0.5, off |
| Repetitions, step | 4, 1/16 |
| Length mode | Repeat N times + resize item to fit |
| Existing notes | Remove notes of this pitch |
| Live | On |
| Dynamics | On, same step as the notes, Slow drop curve |
| Automation | On, track envelope, follow selected envelope, CC 11, Square points, Slow drop curve, full range, replace on |

[Back to top](#reaper-scripts)

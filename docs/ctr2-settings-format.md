# CTR2-Dial `.CTR2` settings file (firmware v3.00.00)

Decoded from the owner's exports of 2026-12-09, checked against the layout measured with `ctr2bridge monitor`
the same day and against one-change exports (each changes one setting on the Quad, then compares). Importing
a file written this way works: the Quad took a copy of an export with one Button label changed and showed it. **Confirmed** means a measured value matches; **likely** means it fits the pattern but nothing
measured proves it.

## Transfer

- **Import:** start the sender first, then choose import on the Quad's Settings page. The Quad sends NAK
  (checksum mode), takes the file, then shows "Import Status - Imported Init data file / Settings have been
  imported from PC".

- **Start the receiver first.** When you choose export on the Quad it starts sending at once; with no answer it
  repeats block 1 for a few seconds, then cancels (CAN CAN CAN).

- Over the Quad's own USB serial port (`/dev/cu.usbmodem14301` here), with the Quad on its Settings page
  showing the XModem prompt. The receiver starts the transfer.
- **Checksum XModem**: the receiver sends NAK (0x15) to start; 132-byte packets (SOH, block, ~block,
  128 data bytes, 1-byte sum); EOT at the end; padding is 0x1A. A CRC receiver (`C`) makes the Quad
  repeat block 1 and then cancel.
- The Quad's terminal ignores Enter; it redraws its VT100 page when you move between pages on the device.

## Layout of the file

Text, `key=value`, lines ending `\n\r`. Sections open with `### SOF=<name>` and close with `### EOF=<name>`:

| Section | Holds |
|---|---|
| `EX` | wraps the whole export |
| `IN` | everything MIDI mode uses: `Version=`, options (`opt.*`, `keyer.*`, `r.*`), dashboard (`gDashSel*`), macros, older Flex-mode keys, favourites (`mnuFav*`), Button labels (`btnLbl_D*`), Dial types and labels, knob and press assignments |
| `BL` | a band list: `record,label,frequency Hz,mode` per band (mode 0 CW, 1 LSB, 2 USB, 3 AM, 4 FM, 5 RTTY, 6 DigL, 7 DigU, 8 SAM) |
| `FF0`, `FF16` | favourite-frequency lists (160 m, general coverage) |

The Quad offers two exports: **settings and frequencies** gives everything above; **settings only** leaves out
`BL`, `FF0`, `FF16` and the `mnuFav*` lines in `IN`. Nothing MIDI mode uses is outside `IN`, so settings only
is enough for the bridge.

Indexes after `_D` are **hex** (`_Da` is 10, `_D1f` is 31). Keys without `_D` (`knobCtl0`, `gSw0`, `knobAType0`)
belong to the Flex-mode firmware and don't affect MIDI mode.

## Two maps

MIDI mode keeps two complete layouts ("maps"): `opt.dialMapName_D0` / `_D1` name them (SmartSDR, THETIS
here) and **`opt.map_D` picks the active one** (0). Every per-map table below has map 0's entries first,
then map 1's at the offset shown.

## Dial controls (CC 100–117)

`dialType_D<i>` and `dialLbl_D<i>`: map 0 is i = 0x00–0x11 (Dial 100 + i), map 1 is i = 0x12–0x23.

| `dialType` | Type | Evidence |
|---|---|---|
| 1 | SliderA | **confirmed**: Dial 101 (Knob A) measured SliderA |
| 2 | SliderB | **confirmed**: Dials 107, 108 (RIT, XIT) and 112 (Zoom) measured SliderB |
| 3 | WheelA | **confirmed**: Dial 100 (VFO) measured WheelA |
| 4 | WheelB | **confirmed**: Dial 115 set to WheelB |
| 5 | WheelB-r | **confirmed**: Dial 116 set to WheelB-r |
| 0 | Buttons wheel | **confirmed**: Dial 117 set to Buttons wheel |

Labels are up to 8 characters.

## Knob turns (`knobCtl_D*`, `KnobType_D*`)

Ten slots per map (map 1 at +0x0a). The value is the Dial's CC number, 0 or 255 for none. `KnobType` repeats
that Dial's `dialType`, so it should be written to match.

| Slot | Control | Map 0 value | Evidence |
|---|---|---|---|
| 0, 1 | not one of the four knobs, and not the gray ring | 0, 0 | unchanged when the ring was assigned |
| 2 | Knob A turn | 101 | **confirmed** |
| 3 | Knob A push+turn | 109 | likely |
| 4 | Knob B turn | 107 | **confirmed** |
| 5 | Knob B push+turn | 104 | likely |
| 6 | Knob C turn | 108 | **confirmed** |
| 7 | Knob C push+turn | 108 | likely |
| 8 | Knob D turn | 100 | **confirmed** |
| 9 | Knob D push+turn | 112 | **confirmed** |

## Presses (`gSw_D*`)

Twelve slots per map (map 1 at +0x0c). The value is the **Button number, which is also the MIDI note**;
255 means none.

| Slot | Control | Map 0 value | Evidence |
|---|---|---|---|
| 0, 1 | SW1 short, long | 255, 255 | likely (the only pair left); SW1 is PTT here (`opt.pttBtn=1`) |
| 2, 3 | SW2 short, long | 4 (Band ^), 5 (Band v) | **confirmed**: SW2 short set to Mute gave slot 2 = 12 |
| 4, 5 | Knob A short, long | 255, 255 | **confirmed**: Knob A long set to ATU gave slot 5 = 42 |
| 6, 7 | Knob B short, long | 20 (LSB), 255 | **confirmed**: Knob B short sent note 20 |
| 8, 9 | Knob C short, long | 255, 255 | likely |
| 10, 11 | Knob D short, long | 19 (CW), 255 | **confirmed**: Knob D short sent note 19 |

Short before long within each pair is **confirmed** (slot 5 is Knob A long), so the pairs are very likely
short/long throughout.

## Buttons (`btnLbl_D*`)

In the `IN` section. 60 labels per map: map 0 is i = 0x00–0x3b (Button i + 1), map 1 starts at 0x3c.
**Confirmed**: Button 19 is labelled "CW" and Button 20 "LSB", matching notes 19 and 20; Button 42 is "ATU"
(index 0x29), matching the value written for Knob A long. `gNumBtnDisp_D0/_D1` is the number of
Buttons shown (60).

## Other MIDI-mode options

- `opt.pttCtrl_D=99`: PTT->MIDI note.
- `opt.pttBtn=1` (and `_D0`, `_D1`): SW1 is the PTT switch.
- `opt.ringMode_D0/_D1`, `opt.numEncoders=4`, `opt.knobARev`, `opt.knobBRev`: not decoded.
- `gCtrlMnuShift`: 3 after editing Knob A in the Controls menu, 2 after editing SW2; it records where that menu
  was left, not a setting.
- **Gray ring:** with `opt.ringMode_D0` 0, turning the ring sent nothing and only changed the Dial on the screen.
  After the Quad's **Ring CTL** setting was set to Band (Dial 102), it sent CC 102 (2026-12-14). Ring CTL
  offers Navigation, Fine Tune, Sync2Dial, or any Dial by label (three pages). It's `opt.ringMode_D0`:
  **confirmed** 0 is Navigation, 2 Sync2Dial (the ring then sent the selected Dial, 114) and 5 Dial 102;
  **likely** 1 Fine Tune (written, kept and exported again as 1) and 3–20 Dials 100–117. `knobACmd_D0` is the Dial the screen controls (its "Selected Dial Control") and `knobACtl_D0`
  that Dial's type. **Confirmed**: setting the ring to Dial 113 changed only these two (to 113 and 2). Editing a
  Dial in Edit Dial Setting also moves the ring to that Dial (117, then 115 in earlier exports), so the ring's
  Dial is whichever was selected last. It was on Dial 101 (Volume) in the first export.
- `knobACmd_D1`–`D5` / `knobACtl_D1`–`D5` (same pattern, map 1 at +6?) and `knobBCmd_D*` / `knobBCtl_D*`: not
  decoded. Possibly the ring's choices in other ring modes (`opt.ringMode_D0/_D1` are 0 here).

## To settle what's left

One change at a time on the Quad, then export again and compare:

1. ~~Give Knob A's long press a Button~~: done, slot 5 is Knob A long.
2. ~~Give SW2 short a different Button~~: done, slot 2 is SW2 short.
3. ~~Set spare Dials to WheelB, WheelB-r and Buttons wheel~~: done, all six type codes confirmed.
4. ~~Assign the gray ring to a Dial~~: done, it's `opt.ringMode_D0` (Ring CTL).

Still open, none of it needed to write a MIDI layout: knob slots 0/1, the rest of the `knobACmd`/`knobBCmd`
tables, `opt.ringMode`. Next: write a file and try an import, with an export as the backup to restore.

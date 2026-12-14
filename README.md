# CTR2 Bridge

A Mac app that makes a Lynovation **CTR2-Quad** (in CTR2-Dial / MIDI mode) a hardware control surface for an **Icom IC-7300 MK2**. You don't need SDR-Control, you don't need an extra cable, and it doesn't get in the way of QSO Director (LAN) or iDigi (USB).

```
CTR2-Quad --USB or Bluetooth MIDI--> Mac: CTR2 Bridge --USB (B) virtual COM port--+
iDigi                                                 --USB (A) virtual COM port--+--> one USB-C cable --> IC-7300 MK2
QSO Director -------------------------------------------- LAN -------------------------------------------> IC-7300 MK2
```

> **This is a beta.** It has been used at one station, with one radio and one Quad (firmware v3.00.00). It can key your transmitter: please read [PTT safety](#ptt-safety), and try PTT into a dummy load first. Reports are very welcome under [Issues](https://github.com/welly/ctr2bridge/issues). Say which Quad firmware you have and attach the log, but not Quad backups, which hold your CW macros.

The MK2's single USB-C cable carries **two** virtual serial ports, USB (A) and USB (B). iDigi keeps USB (A) and the bridge takes USB (B), so they never compete for the same port. The bridge polls the radio about once a second, so it still sees changes made by QSO Director, iDigi or the front panel.

CW keying through the Quad's paddle and key ports isn't implemented yet (planned). For now, use your paddle in the radio's KEY jack. PTT is included (see [PTT safety](#ptt-safety)).

## 1. What you need

- macOS 14 or later.
- The USB-C cable between the radio and the Mac.
- A CTR2-Quad with CTR2-Dial firmware. Programming it from the app needs firmware v3.00.00 and its USB cable.

## 2. Radio settings (IC-7300 MK2)

`MENU > SET > Connectors`:

| Setting | Value | Why |
|---|---|---|
| **USB (B) Function** | **CI-V** | Turns the second virtual port into a CI-V port for the bridge (the other choice is RTTY Decode) |
| CI-V > CI-V Address | note it down and put it in `radioAddress` | Icom's MK2 CI-V guide uses **B6h** in its examples. Check yours |
| CI-V > CI-V USB Baud Rate | Auto or 115200 | Match `baud` in the config (115200) |
| CI-V > CI-V USB (B) Echo Back | OFF | The bridge doesn't need it |
| USB SEND / USB Keying (CW, RTTY) | **not** assigned to USB (B) DTR/RTS | Otherwise just opening the port could key the transmitter |

Leave USB (A) as iDigi needs it, and leave the LAN / Network Control settings for QSO Director.

*CI-V Transceive* can stay however your other programs like it: the bridge doesn't depend on it.

## 3. Controller settings

The Quad must be in **MIDI mode**. If it boots into Flex mode, go to the last page of **Settings** and choose **Run MIDI Mode**. Then connect it to the Mac:

- **USB:** just plug it in, or
- **Bluetooth:** open *Audio MIDI Setup* > *Window* > *Show MIDI Studio*, click the **Bluetooth** button and connect to `CTR2xxxx`.

It shows up in macOS as `M5STACK_DIAL`.

## 4. Install the app

Download `CTR2-Bridge-<version>.zip` from [Releases](https://github.com/welly/ctr2bridge/releases), unzip it and move **CTR2 Bridge.app** to Applications. It runs on Intel and Apple Silicon Macs.

The app isn't notarised by Apple, so the first time you open it macOS will refuse. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**.

To build it yourself instead, install the Xcode Command Line Tools (`xcode-select --install`) and run this from this folder:

```bash
./scripts/build-app.sh --install
```

This puts **CTR2 Bridge** in `~/Applications`. Without `--install` it's left in `build/`. Quit the app before building a new version.

## 5. Use it

The first time, the bridge is switched off. Before switching it on:

1. Check the radio settings in section 2.
2. On **Controls**, [program the Quad](#program-the-quad) so it matches the app's layout. If it doesn't match, the first turn of a knob can send the volume to full.
3. On **Radio**, check the bands. They follow the UK band plan.
4. Turn the volume down, then switch on **Bridge on** on the Status page.

After that the bridge starts with the app, finds the radio's USB (B) port and listens to the Quad.

- **While the window is open** the app is in the Dock. **Close the window** and it carries on as a dial icon in the menu bar, with the radio's frequency, the tuning step, a Bridge On switch and Start at Login. Opening the app again brings the window back.
- It can be left running. If the radio's USB cable comes out, the bridge waits and reconnects when it's back, in any USB socket. If the radio is switched off, its ports stay and the app shows it as not answering.

| Page | What it's for |
|---|---|
| **Status** | Whether the radio and the Quad are there, the frequency, mode and step, and the Bridge on switch |
| **Controls** | A drawing of the Quad. Click a part to choose what each turn and press does |
| **Radio** | Port, CI-V address, tuning steps, modes, bands, PTT timeout |
| **History** | Earlier configs, to look at or restore |
| **Log** | What the bridge is doing, with a switch for the raw CI-V |

### Change what a control does

On **Controls**, click a knob, a switch or the gray ring, then choose an action for each turn or press. The gray ring can have an action, or one of the Quad's own modes: Navigation (change pages or the Dial on the screen), Fine Tune (touch the edge of the Dial page, then nudge that Dial) or Sync2Dial (adjust whichever Dial is selected). Programming the Quad sets its **Ring CTL** setting to match. The ring and Knobs A, B and C click, so they suit things you pick from a list, such as bands; Knob D turns smoothly, which suits tuning. Press **Save** (⌘S) to back up the old config and restart the bridge with the new one. Until then nothing changes, and Edit > Undo works.

A change here tells the bridge what to do with each number. The Quad must send the same numbers, so **program the Quad** after assigning a new knob or press, or after changing a label or a Dial type.

Use **WheelA** for levels rather than SliderA. A slider keeps its own 0–127 position, and since MIDI mode is one-way it drifts away from the radio as soon as you change something on the front panel or in another app. WheelA just says "up a bit" or "down a bit", and the bridge applies that to the radio's real value.

### Program the Quad

**Controls > Program Quad…** writes your saved layout to the Quad over its USB cable:

1. **Back up.** Press Start Backup, then choose Export on the Quad's Settings page.
2. **Check.** The app lists what will change, and anything left on the Quad that the bridge doesn't use. You can also empty unused presses, and rename the layout shown on the Quad's screen ("SmartSDR" by default).
3. **Send.** Press Send to the Quad, then choose Import on the Quad's Settings page.

It starts from the backup it has just made and changes only the layout, so macros and display options stay as they were. If something isn't right, **Put the Backup Back** sends the old settings again.

### Where things are kept

| What | Where |
|---|---|
| Config | `~/Library/Application Support/CTR2 Bridge/config.json` |
| Earlier configs (newest 50) | `Backups` in the same folder |
| Quad backups | `Quad Backups` in the same folder. They hold your CW macros |
| Log | `~/Library/Logs/CTR2 Bridge/bridge.log` |

The first time it runs, the app copies `~/ctr2.json` if there is one (the original is left alone). Otherwise it starts with the layout in `config.example.json`: VFO on Knob D, volume on A, RIT on B, XIT on C, and PTT.

## PTT safety

- Band changes, and mode changes made with a knob, are ignored while the bridge is transmitting.
- **Timeout:** transmit drops after the PTT timeout on the Radio page (180 s by default).
- If the controller disconnects (unplugged, Bluetooth drop) while transmitting, the bridge goes back to receive.
- If the radio's port goes away while transmitting, the bridge sends receive as soon as the radio is back.
- When you quit or switch the bridge off, it unkeys the radio, but only if the bridge keyed it. It never touches a transmission started by QSO Director or iDigi.
- CI-V PTT transmits from the radio's **DATA OFF MOD** source (MIC by default), so a desktop mic in the front mic socket just works.

## Other ways to connect

- **REMOTE jack:** a USB-to-CI-V cable on the 3.5 mm REMOTE socket works too, at the radio's CI-V Baud Rate (e.g. 19200). Choose its port on the Radio page.
- **rigctld:** set Connection to Hamlib rigctld on the Radio page. Tuning, AF/RF/power/NR level, key speed, NB/NR, RIT, XIT, split, mode, ATU and PTT work this way. Everything else, including raw CI-V, needs CI-V.

## Troubleshooting

- **"Frequency not known yet" in the log, or the radio isn't answering:** check that it's on, that USB (B) Function is CI-V, and that the CI-V address on the Radio page matches. Then switch on Show raw CI-V on the Log page and look for `CI-V <<` lines.
- **The radio's port is busy:** another program has it. If you've used the command-line tool, stop any `ctr2bridge run`.
- **A knob goes the wrong way or jumps:** its Dial type on the Quad doesn't match the config. Program the Quad.
- **The gray ring does nothing:** program the Quad, then check that its **Ring CTL** setting shows the label you gave the ring. On Navigation, turning it only changes which Dial is on the Quad's screen.
- **A knob or press does nothing:** program the Quad if you've only just assigned it. Otherwise check that the Quad is in MIDI mode and that Status shows it connected.
- **The Quad's screen doesn't show the frequency or the tuning step:** that's expected. The Mac shows the step for a moment when you change it (you can switch this off on the Status page). MIDI mode is one-way, so the screen only shows labels and its own slider positions.
- **RIT jumps after using XIT (or the other way round):** the radio has one offset for both, but two SliderB knobs each keep their own position. Make both WheelA.

---

## Developer tools

The same bridge is also a command-line tool, `ctr2bridge`, for watching what the Quad sends and for debugging.

```bash
swift build
.build/debug/ctr2bridge
```

With no arguments it lists its commands. Below, `ctr2bridge` means that path.

| Command | Does |
|---|---|
| `monitor` | Shows every MIDI message, with the config snippet that matches it |
| `ports` | Lists serial ports and which one `"auto"` would pick |
| `actions` | Prints the action list below |
| `check [config]` | Runs the start-up check without opening the radio's port or MIDI |
| `run [config] [-v]` | Runs the bridge. Quit the app first. `-v` shows the CI-V traffic |
| `quad export`, `quad write`, `quad import` | The Program Quad steps, one at a time |

Without a path, `run` and `check` use the app's config. The tests run with `./scripts/test.sh`.

### How the Quad talks MIDI (from the CTR2-Dial MIDI Mode Manual v3.00)

- **Dial controls** 100–117 are MIDI CC 100–117. Each has a *type*: **WheelA** (64 ± speed), **WheelB** (1 / 126), **SliderA** (0–127), **SliderB** (0–127 centred on 64).
- **Buttons** 1–60 are MIDI notes 1–60 (note on, then note off straight away).
- **PTT** (virtual PTT page, SW1 set to PTT, and the RING of the Key/PTT jack) sends the **PTT->MIDI** number, 99 by default.
- The physical knobs and switches don't have numbers of their own. In the **Controls** menu you assign each knob's *turn* and *push-and-turn* to a Dial control, and each switch's *short* and *long* press to a Button.

### `monitor`

Turn each knob **both ways** and press each knob, button and the PTT switch. Each line shows the snippet that matches the config, for example:

```
[CTR2-Dial] CC   ch1  #100  value 65   ->  "midi": {"type": "cc", "channel": 1, "number": 100}   encoder looks like: WheelA
```

The example config follows the manual's numbering. The one thing the manual doesn't state is the **MIDI channel**. The config assumes channel 1, so check it here and change `"channel"` if the monitor shows something else.

It tells WheelA from sliders by the pattern of values (WheelA repeats 63/65 and never sends 64; sliders step through neighbouring values), so turn a knob a few clicks before trusting the guess.

### `ports`

```
/dev/cu.usbmodem141101   IC-7300MK2, USB (A), serial "IC-7300MK2 12345678"
/dev/cu.usbmodem141103   IC-7300MK2, USB (B), serial "IC-7300MK2 12345678"
/dev/cu.usbmodem14301    M5STACK_DIAL

With "port": "auto" the bridge uses /dev/cu.usbmodem141103 (USB (B) of IC-7300MK2 12345678).
```

macOS names the ports after the USB socket, so a fixed path stops working if the cable moves. `"port": "auto"` finds the Icom radio and uses its second serial port, whichever socket it's in. If more than one Icom radio is plugged in, set the serial number `ports` shows (`"usbSerial"`).

### Programming the Quad by hand

1. In the config, say where each control is on the Quad with `"quad"`, and optionally give its `"label"`
   (8 characters at most):

   ```json
   { "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "encoder": "WheelA", "quad": ["knobD.turn"], "label": "VFO" },
   { "midi": { "type": "note", "channel": 1, "number": 7 }, "action": "stepCycle", "quad": ["knobD.short"], "label": "Step +" }
   ```

   Places: `knobA` to `knobD` with `.turn`, `.push` (push and turn), `.short` or `.long`; `sw1` and `sw2` with
   `.short` or `.long`; and `ring`. Turns and the ring need a CC control (Dials 100–117), presses a note
   (Buttons 1–60). A control can be in more than one place. For one of the Quad's own ring modes, leave `ring` out and set
   `"quadRingMode"` at the top level to `navigation`, `fineTune` or `sync2Dial`. The Dial type comes from `"encoder"`, and PTT's
   note (96–99) becomes the Quad's PTT->MIDI setting.

2. Export the Quad's settings. The Quad has its own serial port, not one of the radio's two (here it's
   `/dev/cu.usbmodem14301`; `ctr2bridge ports` lists them). Start the export first, **then** choose export on
   the Quad's Settings page:

   ```bash
   ctr2bridge quad export /dev/cu.usbmodem14301 ~/quad-backup.ctr2
   ```

   Keep this file: it's your backup.

3. Write the layout into a copy:

   ```bash
   ctr2bridge quad write ~/ctr2.json ~/quad-backup.ctr2 ~/quad-new.ctr2
   ```

   It lists every change, and anything still set on the Quad that the config doesn't handle (a knob press left
   over from earlier, say). Add `--clear-presses` to empty every knob and switch press the config doesn't
   place. (Push-and-turn and turns aren't cleared yet.) Nothing is sent to the Quad at this step.

4. Send it to the Quad. Start the import first, **then** go to the Quad's Settings page and choose import:

   ```bash
   ctr2bridge quad import /dev/cu.usbmodem14301 ~/quad-new.ctr2
   ```

   This replaces the Quad's settings. To go back, import your backup the same way. Then check each control with
   `ctr2bridge monitor`.

The file format is described in [docs/ctr2-settings-format.md](docs/ctr2-settings-format.md).

### The config file

The app edits this for you. If you edit it by hand, quit the app first: it reads the file when it starts.

Each entry in `controls` has a `"midi"` match and an `"action"`. Knobs also take an `"encoder"`: the Quad's own types `WheelA`, `WheelB`, `WheelB-r`, `SliderA`, `SliderB`, or the generic `relative-twos`, `relative-offset64`, `relative-signbit`, `absolute` for other MIDI controllers.

- `"set"`: a button sets one value instead of stepping, e.g. `{ "action": "agc", "set": "SLOW" }`, `{ "action": "attenuator", "set": "ON" }`, `{ "action": "mode", "set": "CW" }`.
- `"bytes"`: for `civ` only, the command to send as hex (command, sub-command, data; no `FE FE`, addresses or `FD`).

These can only be set in the file for now:

- `"values"`: a control steps through only these, e.g. `{ "action": "agc", "values": ["FAST", "SLOW"] }`.
- `"sensitivity": 2` (multiplies each click) and `"invert": true`, for knobs.

The bridge checks every control when it starts and stops with a list of problems if a name or value doesn't fit. The older names `preampCycle` and `agcCycle` still work (they mean `preamp` and `agc`).

### Actions you can map

This list is generated: `ctr2bridge actions` prints it, and a test fails if it and the code disagree.

<!-- actions:start -->
**Built in**

| Action | On | Does |
|---|---|---|
| `tune` | knob | VFO, in the current tuning step |
| `tuningStep` | knob | Larger or smaller tuning step from `tuningSteps`, one per click, stopping at the ends |
| `band` | knob | Next or previous band in `bands`, one per click, remembering the last frequency and mode on each |
| `modeStep` | knob | Next or previous mode in `modes`, one per click, stopping at the ends |
| `keySpeed` | knob | Keyer speed in WPM, 6–48 (for your paddle) |
| `cwPitch` | knob | CW pitch in 5 Hz steps, 300–900 Hz |
| `rit` | knob | RIT offset; switches RIT on. Icom radios share one offset between RIT and XIT |
| `xit` | knob | XIT (ΔTX) offset; switches XIT on. Same offset as RIT |
| `stepCycle` | button | Next tuning step from `tuningSteps`, wrapping round |
| `stepDown` | button | Previous tuning step, stopping at the smallest |
| `stepReset` | button | Back to the first tuning step |
| `bandUp` | button | Next band in `bands`, remembering the last frequency and mode on each |
| `bandDown` | button | Previous band |
| `mode` | button | Select the mode in `"set"`: `LSB`, `USB`, `AM`, `CW`, `RTTY`, `FM`, `CW-R`, `RTTY-R` |
| `modeCycle` | button | Next mode in `modes` |
| `filterCycle` | button | FIL1 > FIL2 > FIL3 |
| `pbtReset` | button | Centre both Twin PBT controls |
| `ritToggle` | button | RIT on/off |
| `ritClear` | button | Zero the RIT/XIT offset and switch both off |
| `xitToggle` | button | XIT (ΔTX) on/off |
| `ptt` | button | **Transmit while held**, with the PTT safeguards |
| `pttToggle` | button | Press to transmit, press again to receive (same safeguards) |
| `civ` | button | Send the CI-V command in `"bytes"`, e.g. `"07 B0"`. Can't key the radio |

**Radio levels**

A knob nudges the level (or a slider sets it). A button needs `"set"`, e.g. `"set": 128`.

| Action | Name | Values |
|---|---|---|
| `afGain` | AF gain | 0–255 |
| `rfGain` | RF gain | 0–255 |
| `squelch` | Squelch | 0–255 |
| `apfPeak` | APF peak | 0–255, centre 128 (shown as ±) |
| `nrLevel` | NR level | 0–255 |
| `pbtInner` | PBT inner | 0–255, centre 128 (shown as ±) |
| `pbtOuter` | PBT outer | 0–255, centre 128 (shown as ±) |
| `notchPosition` | Notch position | 0–255, centre 128 (shown as ±) |
| `nbLevel` | NB level | 0–255 |
| `breakInDelay` | Break-in delay | 0–255 |
| `rfPower` | RF power | 0–255 |
| `micGain` | Mic gain | 0–255 |
| `compLevel` | Comp level | 0–255 |
| `monitorGain` | Monitor gain | 0–255 |
| `voxGain` | VOX gain | 0–255 |
| `antiVox` | Anti-VOX | 0–255 |
| `backlight` | Backlight | 0–255 |

**Radio on/off**

A button flips it, or sets it with `"set": "ON"`/`"OFF"`. A knob with an `encoder` switches it on clockwise, off anticlockwise.

| Action | Name | Values |
|---|---|---|
| `noiseBlanker` | NB | `OFF`, `ON` |
| `noiseReduction` | NR | `OFF`, `ON` |
| `autoNotch` | Auto notch | `OFF`, `ON` |
| `compressor` | Comp | `OFF`, `ON` |
| `monitor` | Monitor | `OFF`, `ON` |
| `vox` | VOX | `OFF`, `ON` |
| `manualNotch` | Manual notch | `OFF`, `ON` |
| `lock` | Lock | `OFF`, `ON` |
| `attenuator` | ATT | `OFF`, `ON` |
| `split` | Split | `OFF`, `ON` |

**Radio choices**

A button cycles round (only `"values"` if given) or picks one with `"set"`. A knob with an `encoder` steps through them, stopping at the ends.

| Action | Name | Values |
|---|---|---|
| `preamp` | Preamp | `OFF`, `P.AMP1`, `P.AMP2` |
| `agc` | AGC | `FAST`, `MID`, `SLOW` |
| `breakIn` | Break-in | `OFF`, `SEMI`, `FULL` |
| `filterShape` | Filter shape | `SHARP`, `SOFT` |
| `notchWidth` | Notch width | `WIDE`, `MID`, `NAR` |

**Radio numbers**

A knob steps through the range, stopping at the ends. A button cycles or uses `"set"`.

| Action | Name | Values |
|---|---|---|
| `ifFilterWidth` | Filter width | 0–40 |

**Radio actions**

Buttons only.

| Action | Name | Values |
|---|---|---|
| `vfoA` | VFO A |  |
| `vfoB` | VFO B |  |
| `vfoEqualise` | VFO A=B |  |
| `vfoSwap` | VFO A/B |  |
| `atuTune` | ATU tune |  |
<!-- actions:end -->

## Licence

Copyright © 2026 Alastair Moore, G3AJM.

CTR2 Bridge is free software: you can redistribute it and modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License or (at your option) any later version. It comes with no warranty. See [LICENSE](LICENSE) for the full text.

An independent project, not affiliated with or endorsed by Lynovation or Icom.

# CTR2Bridge

Use a Lynovation **CTR2-Quad** (in CTR2-Dial / MIDI mode) as a hardware control surface for an **Icom IC-7300 MK2** from a Mac. You don't need SDR-Control, you don't need an extra cable, and it doesn't get in the way of QSO Director (LAN) or iDigi (USB).

```
CTR2-Quad --USB or Bluetooth MIDI--> Mac: ctr2bridge --USB (B) virtual COM port--+
iDigi                                                --USB (A) virtual COM port--+--> one USB-C cable --> IC-7300 MK2
QSO Director ------------------------------------------- LAN -------------------------------------------> IC-7300 MK2
```

The MK2's single USB-C cable carries **two** virtual serial ports, USB (A) and USB (B). Each one can be a CI-V port of its own. iDigi keeps USB (A), and the bridge takes USB (B). Each program gets its own port, so they never compete for the same port. The bridge polls the radio about once a second, so it still sees changes made by QSO Director, iDigi or the front panel.

CW keying through the Quad's paddle and key ports isn't implemented yet (planned). For now, use your paddle in the radio's KEY jack. PTT is included (see below).

---

## 1. What you need

- The USB-C cable you already have between the radio and the Mac.
- **Xcode Command Line Tools** to build: `xcode-select --install`
- macOS 13 or later.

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

### How the Quad talks MIDI (from the CTR2-Dial MIDI Mode Manual v3.00)

- **Dial controls** 100–117 are MIDI CC 100–117. Each has a *type*: **WheelA** (64 ± speed), **WheelB** (1 / 126), **SliderA** (0–127), **SliderB** (0–127 centred on 64).
- **Buttons** 1–60 are MIDI notes 1–60 (note on, then note off straight away).
- **PTT** (virtual PTT page, SW1 set to PTT, and the RING of the Key/PTT jack) sends the **PTT->MIDI** number, 99 by default.
- The physical knobs and switches don't have numbers of their own. In the **Controls** menu you assign each knob's *turn* and *push-and-turn* to a Dial control, and each switch's *short* and *long* press to a Button.

### Current layout (matches `config.example.json`, measured on firmware v3.00.00)

Set each knob's function in the Quad's settings. These are the Dial controls the Quad's own options send:

| Quad control | Quad option | Sends | Type | Bridge action |
|---|---|---|---|---|
| Knob D (black) turn | VFO | CC 100 | WheelA | `tune` |
| Knob A turn | Volume | CC 101 | WheelA (change it from SliderA, see below) | `afGain` |
| Knob B turn | RIT fq | CC 107 | SliderB | `rit` |
| Knob C turn | XIT fq | CC 108 | SliderB | `xit` |
| Knob D push+turn | Zoom | CC 112 | slider | not used (no radio equivalent) |
| SW1 / PTT page | PTT | note 99 | | `ptt` |

The Quad shows up in macOS as **`M5STACK_DIAL`** on MIDI channel 1, so `midiSource` is `"M5STACK"`. Knob presses send nothing until you assign them in the Quad's Controls menu. Each knob's short and long press, and each switch's, can be set to one of the Quad's Buttons, which the menu lists by label rather than number (for example the Button labelled "CW" is Button 19 and sends note 19; "LSB" is Button 20). Labels can be renamed on the Quad. To find a Button's note, assign it, run `ctr2bridge monitor` and press it.

Use **WheelA** for levels rather than SliderA. A slider keeps its own 0–127 position, and since MIDI mode is one-way it drifts away from the radio as soon as you change something on the front panel or in another app. WheelA just says "up a bit" or "down a bit", and the bridge applies that to the radio's real value.

Change any of this to suit you. Just keep the Quad's assignments and the `controls` list in the config in step.

## 4. Build

```bash
cd CTR2Bridge
swift build -c release
cp .build/release/ctr2bridge /usr/local/bin/     # optional
```

## 5. Check what the Quad sends

```bash
ctr2bridge monitor
```

Turn each knob **both ways** and press each knob, button and the PTT switch. Each line shows the snippet that matches the config, for example:

```
[CTR2-Dial] CC   ch1  #100  value 65   ->  "midi": {"type": "cc", "channel": 1, "number": 100}   encoder looks like: WheelA
```

The example config follows the manual's numbering. The one thing the manual doesn't state is the **MIDI channel**. The config assumes channel 1, so check it here and change `"channel"` if the monitor shows something else.

## 6. Find USB (B)

You normally don't need to: with `"port": "auto"` (the example config's setting) the bridge finds the Icom radio on
USB and uses its second serial port, USB (B), whichever USB socket it's plugged into. To see what it will pick:

```bash
ctr2bridge ports
```

```
/dev/cu.usbmodem141101   IC-7300MK2, USB (A), serial "IC-7300MK2 12345678"
/dev/cu.usbmodem141103   IC-7300MK2, USB (B), serial "IC-7300MK2 12345678"
/dev/cu.usbmodem14301    M5STACK_DIAL

With "port": "auto" the bridge uses /dev/cu.usbmodem141103 (USB (B) of IC-7300MK2 12345678).
```

macOS names the ports after the USB socket, so a fixed path such as `/dev/cu.usbmodem141103` stops working if the
cable moves to another socket. If more than one Icom radio is plugged in, add `"usbSerial"` with the serial
number `ports` shows. If the bridge runs but logs "Frequency not known yet", check the CI-V address and that
USB (B) Function is CI-V.

## 7. Configure and run

```bash
cp config.example.json ~/ctr2.json
# edit ~/ctr2.json: radioAddress, and the "midi" numbers from step 5
ctr2bridge run ~/ctr2.json
```

Add `-v` to see the raw CI-V traffic if something doesn't respond. `ctr2bridge check ~/ctr2.json` runs the same
start-up check without opening the radio's port or MIDI.

The bridge can be left running. If the radio's USB cable is out when it starts, or comes out while it runs, the
bridge says so once and waits; when the radio is back (in any socket, with `"auto"`) it reconnects and reads the
radio's state again. Switching the radio off doesn't remove its USB ports: the bridge's polls just go unanswered
until it's back on.

---

## Program the Quad from the config

Instead of setting up the Quad by hand, the bridge can write its layout into a Quad settings file. It starts
from a fresh export of your Quad and changes only what the config says, so everything else on the Quad (the
other map, macros, display options) stays as it was.

1. In the config, say where each control is on the Quad with `"quad"`, and optionally give its `"label"`
   (8 characters at most):

   ```json
   { "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "encoder": "WheelA", "quad": ["knobD.turn"], "label": "VFO" },
   { "midi": { "type": "note", "channel": 1, "number": 7 }, "action": "stepCycle", "quad": ["knobD.short"], "label": "Step +" }
   ```

   Places: `knobA` to `knobD` with `.turn`, `.push` (push and turn), `.short` or `.long`; `sw1` and `sw2` with
   `.short` or `.long`; and `ring`. Turns and the ring need a CC control (Dials 100–117), presses a note
   (Buttons 1–60). A control can be in more than one place. The Dial type comes from `"encoder"`, and PTT's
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

## Actions you can map

Each entry in `controls` has a `"midi"` match and an `"action"`. Knobs also take an `"encoder"`: the Quad's own types `WheelA`, `WheelB`, `WheelB-r`, `SliderA`, `SliderB`, or the generic `relative-twos`, `relative-offset64`, `relative-signbit`, `absolute` for other MIDI controllers. Optional on knobs: `"sensitivity": 2` (multiplies each click) and `"invert": true`.

Other options:

- `"set"`: a button sets one value instead of stepping, e.g. `{ "action": "agc", "set": "SLOW" }`, `{ "action": "attenuator", "set": "ON" }`, `{ "action": "mode", "set": "CW" }`.
- `"values"`: a control steps through only these, e.g. `{ "action": "agc", "values": ["FAST", "SLOW"] }`.
- `"bytes"`: for `civ` only, the command to send as hex (command, sub-command, data; no `FE FE`, addresses or `FD`).

The bridge checks every control when it starts and stops with a list of problems if a name or value doesn't fit. The older names `preampCycle` and `agcCycle` still work (they mean `preamp` and `agc`).

This list is generated: `ctr2bridge actions` prints it, and a test fails if it and the code disagree.

<!-- actions:start -->
**Built in**

| Action | On | Does |
|---|---|---|
| `tune` | knob | VFO, in the current tuning step |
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

### PTT safety

- **Timeout:** transmit drops after `pttTimeoutSeconds` (default 180 s).
- If the controller disconnects (unplugged, Bluetooth drop) while transmitting, the bridge goes back to receive.
- If the radio's port goes away while transmitting, the bridge sends receive as soon as the radio is back.
- When you quit (Ctrl-C), the bridge unkeys the radio, but only if the bridge keyed it. It never touches a transmission started by QSO Director or iDigi.
- CI-V PTT transmits from the radio's **DATA OFF MOD** source (MIC by default), so a desktop mic in the front mic socket just works.

## Other ways to connect

- **REMOTE jack:** a USB-to-CI-V cable on the 3.5 mm REMOTE socket works too, at the radio's CI-V Baud Rate (e.g. 19200).
- **rigctld:** `"link": { "type": "rigctld", "host": "127.0.0.1", "tcpPort": 4532 }`. Tuning, AF/RF/power/NR level, key speed, NB/NR, RIT, XIT, split, mode, ATU and PTT work this way. Everything else, including `civ`, needs CI-V.

## Troubleshooting

- **"Frequency not known yet"**: the bridge can't hear the radio. Check that USB (B) Function is CI-V, the port is USB (B), and `radioAddress` matches. Run with `-v` and look for `CI-V <<` lines.
- **Knob goes the wrong way or jumps by 100s**: the `encoder` in the config doesn't match the Dial control's type on the Quad. Re-run `monitor` and use its suggestion. It tells WheelA from sliders by the pattern of values (WheelA repeats 63/65 and never sends 64; sliders step through neighbouring values), so turn a knob a few clicks before trusting the guess.
- **Nothing in `monitor`**: the Quad isn't in MIDI mode, or isn't connected in Audio MIDI Setup.
- **The Quad's screen doesn't show the frequency**: that's expected. MIDI mode is one-way, so the screen only shows labels and its own slider positions.
- **Tuning feels laggy**: lower `pollSeconds` isn't the fix. Raise it, or set it to 0 and turn CI-V Transceive ON instead.

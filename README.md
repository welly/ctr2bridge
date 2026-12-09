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

```bash
ctr2bridge ports
```

The radio shows up as two `/dev/cu.usbmodem…` entries. They usually differ only in the last digit, and **USB (B) is normally the higher-numbered one**. To be sure, check which port iDigi is using (that's USB A) and use the other. If the bridge runs but logs "Frequency not known yet", you've probably picked USB (A) or the wrong address. Swap the port and try again.

## 7. Configure and run

```bash
cp config.example.json ~/ctr2.json
# edit ~/ctr2.json: port (USB B), radioAddress, and the "midi" numbers from step 5
ctr2bridge run ~/ctr2.json
```

Add `-v` to see the raw CI-V traffic if something doesn't respond.

---

## Actions you can map

**Knobs** (`"encoder"`: the Quad's own types `WheelA`, `WheelB`, `WheelB-r`, `SliderA`, `SliderB`, or the generic `relative-twos`, `relative-offset64`, `relative-signbit`, `absolute` for other MIDI controllers)

| Action | Does |
|---|---|
| `tune` | VFO, in the current tuning step |
| `afGain`, `rfGain`, `rfPower` | Levels |
| `nrLevel` | Noise-reduction level |
| `pbtInner`, `pbtOuter` | Twin PBT |
| `rit` | RIT offset (turns RIT on automatically) |
| `xit` | XIT (ΔTX) offset (turns XIT on automatically). Icom radios share one offset between RIT and XIT, so both knobs move the same offset |
| `keySpeed` | Internal keyer speed in wpm (for your paddle) |
| `cwPitch` | CW pitch, 5 Hz steps |

Optional per knob: `"sensitivity": 2` (multiplies each click), `"invert": true`.

**Buttons**

| Action | Does |
|---|---|
| `stepCycle` | Cycle through `tuningSteps` |
| `bandUp`, `bandDown` | Move through `bands`, remembering your last frequency and mode on each band |
| `modeCycle` | Cycle through `modes` |
| `filterCycle` | FIL1 > FIL2 > FIL3 |
| `noiseBlanker`, `noiseReduction` | Toggle NB / NR |
| `preampCycle` | Off > P.AMP1 > P.AMP2 |
| `agcCycle` | FAST > MID > SLOW |
| `pbtReset` | Centre both PBT controls |
| `ritToggle`, `ritClear` | RIT on/off, zero the RIT/XIT offset |
| `xitToggle` | XIT (ΔTX) on/off |
| `split` | Toggle split |
| `atuTune` | Start an ATU tune cycle |
| `ptt` | **Transmit while held** (a footswitch on the Quad's Key/PTT jack, or a button) |
| `pttToggle` | Press to transmit, press again to receive |

### PTT safety

- **Timeout:** transmit drops after `pttTimeoutSeconds` (default 180 s).
- If the controller disconnects (unplugged, Bluetooth drop) while transmitting, the bridge goes back to receive.
- When you quit (Ctrl-C), the bridge unkeys the radio, but only if the bridge keyed it. It never touches a transmission started by QSO Director or iDigi.
- CI-V PTT transmits from the radio's **DATA OFF MOD** source (MIC by default), so a desktop mic in the front mic socket just works.

## Other ways to connect

- **REMOTE jack:** a USB-to-CI-V cable on the 3.5 mm REMOTE socket works too, at the radio's CI-V Baud Rate (e.g. 19200).
- **rigctld:** `"link": { "type": "rigctld", "host": "127.0.0.1", "tcpPort": 4532 }`. Tuning, AF/RF/power/NR level, NB/NR, RIT, XIT, split, mode, ATU and PTT work this way. Twin PBT, CW pitch, filter, preamp and AGC need CI-V.

## Troubleshooting

- **"Frequency not known yet"**: the bridge can't hear the radio. Check that USB (B) Function is CI-V, the port is USB (B), and `radioAddress` matches. Run with `-v` and look for `CI-V <<` lines.
- **Knob goes the wrong way or jumps by 100s**: the `encoder` in the config doesn't match the Dial control's type on the Quad. Re-run `monitor` and use its suggestion. It tells WheelA from sliders by the pattern of values (WheelA repeats 63/65 and never sends 64; sliders step through neighbouring values), so turn a knob a few clicks before trusting the guess.
- **Nothing in `monitor`**: the Quad isn't in MIDI mode, or isn't connected in Audio MIDI Setup.
- **The Quad's screen doesn't show the frequency**: that's expected. MIDI mode is one-way, so the screen only shows labels and its own slider positions.
- **Tuning feels laggy**: lower `pollSeconds` isn't the fix. Raise it, or set it to 0 and turn CI-V Transceive ON instead.

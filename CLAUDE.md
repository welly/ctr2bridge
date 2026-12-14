# CTR2Bridge

A macOS app, CTR2 Bridge (Swift Package, SwiftUI, CoreMIDI; plus the `ctr2bridge` command-line developer tool), that lets a **Lynovation CTR2-Quad** controller, running CTR2-Dial firmware in **MIDI mode**, control an **Icom IC-7300 MK2** over CI-V. It replaces SDR-Control, which the owner no longer uses.

## Status

- The code was first written without a compiler, but it **builds cleanly** (debug and release, no errors or warnings) with Xcode 26.6 / Swift 6.3.3. Build with `swift build`; the binary is `.build/debug/ctr2bridge` (run it from this folder or use the full path). Tests: `./scripts/test.sh` (CI-V encoders, the catalogue and reply decoding, checked against real frames from the radio; the engine with a fake link, including PTT safeguards; Dial-type guessing).
- The CI-V BCD encoding (frequency, levels, RIT) was checked against Icom's examples in Python and is correct.
- **Controller tested (2026-12-08, firmware v3.00.00):** the Quad appears as `M5STACK_DIAL` on MIDI channel 1. Measured layout: Knob D turn = CC 100 WheelA (VFO), Knob A = CC 101 slider (Volume), Knob B = CC 107 SliderB (RIT), Knob C = CC 108 SliderB (XIT), Knob D push+turn = CC 112 slider (Zoom, unused), PTT = note 99. Knob presses send nothing until assigned (see below). `config.example.json` matches this.
- **Radio testing started (2026-12-09):** USB (B) is `/dev/cu.usbmodem142103` (USB (A) is `142101`, the Quad's serial is `14301`). CI-V address **B6h confirmed**: the radio answers every poll. VFO (Knob D, rate feels right), volume (Knob A), RIT (Knob B) and XIT (Knob C) all work, with no refused commands. RIT/XIT stay switched on after returning to 0 Hz; `ritClear` now zeroes the offset and switches both off. PTT (note 99) keys and unkeys cleanly (CI-V `1C 00 01` / `1C 00 00`, both acknowledged). The timeout, device-change and quit safeguards haven't been exercised yet. The working config is `~/ctr2.json`.
- `.ctr2` settings files (Quad import/export) are plain-text `key=value` lists (dialType_D*, dialLbl_D*, btnLbl_D*, knob*/gSw* assignments, opt.pttCtrl_D). Plan: generate them from the bridge config later (phase 2).

## The station (fixed decisions, don't redesign these)

- **QSO Director** controls the radio over **LAN**. Leave it alone.
- **iDigi** uses the radio's **USB (A)** virtual COM port. Leave it alone.
- **The bridge uses USB (B)**: the MK2's USB-C port has two virtual COM ports, and USB (B) is set to CI-V (`MENU > SET > Connectors > USB (B) Function = CI-V`). No extra cable and no REMOTE jack. The owner explicitly rejected the extra cable.
- CI-V address: **B6h**, confirmed on the radio 2026-12-09. Baud 115200.
- On macOS the radio appears as two `/dev/cu.usbmodem…` ports. USB (B) is normally the higher-numbered one.
- The bridge **polls** the radio (frequency and mode every `pollSeconds`; every 5th poll also RIT/XIT and the catalogue features some control uses), so it doesn't depend on CI-V Transceive.
- **CW keying is planned for later**: making the Quad's paddle and key ports work through the bridge. Not implemented yet; for now the owner's paddle plugs into the radio's KEY jack.
- **PTT is wanted** (for a future desktop mic). It is implemented with safeguards: a timeout (`pttTimeoutSeconds`, default 180), unkey when MIDI devices change, and unkey on quit **only if the bridge keyed the radio**. Keep all of these.
- Never assign USB SEND or USB Keying to USB (B) DTR/RTS (opening the port could key the radio). This is in the README.

## Scope (owner's decision, 2026-12-09)

- **A project for the owner first.** Don't try to support everything; add features as they're wanted.
- **Icom radios only for now** (CI-V). Other manufacturers only if the project gains users, but keep the design open: radio specifics stay behind the `RadioLink` boundary and in data (a command catalogue / radio profile), not spread through the engine.
- **The owner may reconfigure the Quad freely**, so the bridge must stay config-driven: any MIDI CC or note can map to any action. Planned: a data-driven CI-V command catalogue (command, sub-command, value kind, readback) so a new feature is a row, not new Swift code, plus a raw CI-V action as an escape hatch. Step-by-step plan: `docs/command-catalogue-plan.md`.
- **CI-V reference:** Icom's IC-7300MK2 CI-V Reference Guide is in the owner's iCloud `Amateur Radio/Manuals/IC-7300MK2_ENG_CI-V_Reference.pdf`. Icom's download terms forbid redistributing it: never add the PDF, or its tables or text, to this (public) repo. Our own feature names plus command bytes in code are fine.

## CTR2-Quad MIDI facts (from "CTR2-Dial MIDI Mode Manual v3.00", Nov 2026)

- MIDI mode is documented as **one-way**: the controller only sends.
- **Dial controls** 100–117 = MIDI **CC 100–117**. Each has a type:
  - **WheelA**: 64 ± n, where the distance from 64 is the speed.
  - **WheelB**: 1 = up, 126 = down.
  - **WheelB-r**: reversed WheelB.
  - **SliderA**: 0–127.
  - **SliderB**: 0–127, centred on 64 (for RIT/XIT; touching the label re-centres it).
  - **Buttons wheel**: a note pair; dial 100 sends 60/61, 101 sends 62/63, and so on.
- **Buttons** 1–60 = MIDI **notes 1–60** (note on, then note off straight away).
- **PTT->MIDI**: 99 by default (96–99 selectable). PTT comes from the virtual PTT page, SW1 when set to PTT, and the RING of the Key/PTT jack (wired to SW1).
- The physical knobs and switches have no MIDI numbers of their own. On the Quad, the **Controls** menu assigns each knob's turn and push-and-turn to a Dial control, and **each knob's and each switch's short and long press** to a Button.
- The Controls menu lists Buttons **by label, not number** (measured 2026-12-09: the Button labelled "CW" sends note 19, "LSB" note 20). So "Button 7" isn't shown as such; find a Button's note by assigning it and running `ctr2bridge monitor`. Labels can be renamed.
- Labels are 8 characters. They can be edited on the device or over the controller's USB serial terminal (VT100, 41×20). Settings import/export uses XModem `.CTR2` files.
- **Export works (2026-12-09):** the Quad's serial port is `/dev/cu.usbmodem14301`. With the Quad on its Settings page showing the XModem prompt, it sends when the receiver starts. It uses **checksum XModem** (start with NAK, 128-byte blocks, 1-byte checksum), not CRC; a CRC receiver ('C') makes it retry block 1 and cancel. Its terminal ignores Enter. minicom from Homebrew hung in the app's Terminal panel (hardware flow control on by default). The owner's export is `~/ctr2-quad-export-2026-12-09.ctr2` (8,250 bytes, 65 blocks), outside the repo: it holds their CW macros. Sections: `SOF=IN` (opt.*, keyer.*, gDashSel*, knob*/gSw*, dialType_D*/dialLbl_D*), `SOF=BL` (btnLbl_D*), `SOF=FF0`/`FF16`, each closed by `EOF=…`. Decoded against the measured layout in `docs/ctr2-settings-format.md` (two maps, `opt.map_D` picks one; dialType 1 SliderA, 2 SliderB, 3 WheelA; knob slots hold CC numbers; press slots hold Button numbers = notes); the open points and how to settle them are listed there.
- **MIDI channel isn't documented**, but the Quad was measured on channel 1.
- Prefer **WheelA** for levels: SliderA keeps its own position and drifts away from the radio.

## Open question: does SDR-Control update the Quad's screen?

The owner saw the Quad's screen update with the current frequency while using SDR-Control (DL8MRE). Lynn's manual and Marcus's docs say nothing about this, so it's probably an undocumented message from SDR-Control to the controller.

**Plan:** capture it with MIDI Monitor (snoize.com), using "Spy on output to destinations", with the Quad on **USB** (SDR-Control's Bluetooth link bypasses CoreMIDI). Then add the same messages to the bridge so it sends the frequency (and anything else) back to the Quad.

If it turns out there's no such message, the fallback idea is a **Flex API emulator**. The Quad's two-way Flex mode (Dashboard, TCP port 4992, radio IP set on the device) would connect to the Mac, which translates to CI-V. That needs Lynn's separate Flex-mode manual.

## Layout

```
Package.swift                    library CTR2Core + app CTR2App + executable "ctr2bridge" + CTR2CoreTests, macOS 14+
Sources/CTR2App/                 the Mac app (@Observable models on the main actor)
  CTR2App.swift    scenes, menu-bar menu, AppDelegate (hidden launch, reopen, unsaved changes on quit)
  BridgeModel.swift  config store + running Bridge + status in words + log file; LaunchAtLogin
  MainWindow.swift   sidebar, Status and Log pages; Dock icon on/off with the window
  ConfigEditor.swift the draft config: undo, save, restore, the Quad's labels from the newest Quad backup
  StepDisplay.swift  the tuning step shown on screen when it's picked
  ControlsView.swift, PartInspector.swift  the Quad drawing and the slot editor; CommitField
  RadioSettingsView.swift  Radio and History pages
  QuadSession.swift, ProgramQuadSheet.swift  back up, check, send, put back
Resources/, scripts/build-app.sh, scripts/make-icon.swift  bundle, icon
Sources/CTR2Bridge/
  main.swift       CLI only (developer tool; the app is the product): monitor | ports | actions | check [config] |
                   run [config] [-v] (no path = the app's stored config) | quad export <port> <file> | quad import <port> <file> | quad write <config> <base> <out> [--clear-presses]
Sources/CTR2Core/
  Bridge.swift     public entry point: link + engine + MIDI input for one config; BridgeStatus (onStatus), stop()
  ConfigStore.swift  the app's config: ~/Library/Application Support/CTR2 Bridge/config.json, Backups/ (newest 50),
                   Quad Backups/; first launch copies ~/ctr2.json (never moves it); Config.starter = config.example.json
  ActionMenu.swift every action with a name, group and what `set` it takes, for the app's menus; Config.problems()
  QuadLayout.swift Config.place(action, at: slot) / clear(slot): stable numbering (reuse, else lowest free Dial
                   100–117 / Button by Quad label, 7+ without labels); QuadSlot.displayName
  QuadProgrammer.swift  export / checkForImport / importSettings / saveBackup / findPort ("M5STACK_DIAL"), cancellable
  MIDIInput.swift  CoreMIDI, all sources, UMP MIDI 1.0 parsing, reconnects on setup change
  Engine.swift     controller events → radio actions; state cache by feature id; tune coalescing (25 ms); PTT safety;
                   EngineState (frequency, mode, step, transmitting, port, radio answering) via onStateChanged
  Config.swift     Codable config; EncoderMode; ControlAction (built-in Action or catalogue feature id); ConfigValue for set/values
  Radio.swift      RadioLink protocol (set/read by catalogue id), RadioUpdate, RadioMode
  USBPorts.swift   USBSerialPort.all() (IOKit: path, vendor, serial number, interface) + IcomPortFinder ("auto":
                   the Icom radio's second serial port by interface number = USB (B))
  CIV.swift        CI-V framing/BCD + CIVSerialLink (termios, DispatchSource read; one I/O queue; waits for a
                   missing port and reopens it every 2 s, reporting onConnectionChange; PTT lost mid-transmit is
                   unkeyed when the radio is back)
  Rigctld.swift    alternative link via Hamlib rigctld (subset of features)
  Catalogue.swift  CIVFeature / CIVValueKind / CIVCatalogue: data-driven CI-V features, used by both links
  IC7300MK2.swift  the IC-7300 MK2 catalogue
  EncoderHistory.swift  guesses a Quad Dial type for `monitor`
  ActionReference.swift `ctr2bridge actions`: the action list, built from the code; README's list is its output (a test checks)
  XModem.swift     checksum XModem receive/send, as the Quad speaks it (NAK start, 128-byte blocks, 1-byte sum)
  QuadSerialPort.swift  the Quad's own serial port (raw, no flow control, DTR on)
  QuadSettings.swift    .CTR2 file kept line-for-line; QuadSlot ("knobD.turn", "sw2.long", "ring"); applying(config) writes a layout
  Log.swift
Tests/CTR2CoreTests/             Swift Testing; run with ./scripts/test.sh (works with Xcode or the Command Line Tools)
config.example.json              matches the recommended Quad layout in README
tools/configurator.html          visual configurator (also published as a claude.ai artifact). Its ACT list is checked against the
                                 code by DocsAndToolsTests; serve it with the top-level launch config "ctr2-configurator" (port 8769)
```

## Next steps (as of 2026-12-09)

1. **Test against the radio.** `cp config.example.json ~/ctr2.json`, set `link.port` to USB (B) from `ctr2bridge ports`, confirm the CI-V address on the radio, then `.build/debug/ctr2bridge run ~/ctr2.json -v`. Check VFO, volume, RIT, XIT. Test PTT last, into a dummy load or at low power.
2. **Quad layout (owner, pending):** the owner is still deciding which knob/switch presses do what (knob short/long presses are assignable, by Button label). For each one: assign it on the Quad, run `ctr2bridge monitor` to get its note, add it to `~/ctr2.json`. Candidate actions: `stepCycle`/`stepDown`/`stepReset`, `ritClear`, `mode` with `"set"`, and any catalogue feature. Knob A (Dial 101) is now **WheelA** on the Quad and in `~/ctr2.json` (changed with `quad write` + `quad import`, 2026-12-09; `monitor` shows 65 clockwise, 63/61 anticlockwise). Still to decide: CC 112 (Zoom). Presses are best assigned now by adding `"quad"` to controls in `~/ctr2.json`, then `quad write --clear-presses` + `quad import`. Knob D short = `stepCycle` (Button 3 "Step ^", note 3) and long = `stepDown` (Button 6 "Step v", note 6), checked with `monitor` (on the Quad: `~/ctr2-quad-step-presses.ctr2`). Buttons 3 and 6 are also touchscreen buttons. Knob B short = `ritClear` (Button 43, relabelled "RIT Clr", note 43), checked with `monitor`. Knob C short = `xitToggle` (Button 11 "XIT Tgl", note 11), checked with `monitor`. SW2 short = `bandUp` (Button 4 "Band ^", note 4) and long = `bandDown` (Button 5 "Band v", note 5), checked with `monitor` (on the Quad: `~/ctr2-quad-bands.ctr2`). Free presses: Knob A short/long, Knob B long, Knob C long. Live test on the radio (2026-12-09, `run -v`): every one of these works (volume nudges, step up/down, RIT clear, XIT toggle, band up/down with each band's last frequency). Known snag: RIT (Knob B) and XIT (Knob C) are both SliderB, but the radio has one shared offset, so moving one knob after the other jumps the offset to that knob's own slider position (XIT +170 → RIT +330); RIT clear zeroes the radio but not the Quad's sliders. Fix if it bothers the owner: both to WheelA (loses touch-to-centre).
3. **Phase 2:** `quad export` and `quad write` are done. Controls say where they are with `"quad"` and `"label"`; the writer patches a fresh export and changes nothing else (checked: describing the current layout reproduces each real export byte for byte). `quad import` **works (tried 2026-12-09)**: start it, then choose import on the Quad's Settings page; the Quad sends NAK, takes the file and shows "Settings have been imported from PC". First test changed only Button 60's label (Btn60 → Import1) and the Quad showed it. Restore point: `~/ctr2-quad-export-2026-12-09g.ctr2`. `~/ctr2.json` has `"quad"`/`"label"` on its four knobs (labels match the Quad's, so writing it changes nothing). `--clear-presses` empties presses the config doesn't place (255, confirmed); clearing a knob turn/push isn't supported because the Quad's "no Dial" value is unconfirmed (exports show both 0 and 255): settle it with a one-change export. Imported `~/ctr2-quad-clear-presses.ctr2` (export g with the five leftover presses cleared) on 2026-12-09 and checked with `monitor`: Knob D short, Knob B short, Knob A long and both SW2 presses send nothing; SW1 still sends PTT (note 99); knob turns still work. Restore point before it: `~/ctr2-quad-export-2026-12-09g.ctr2`. Then Knob A to WheelA (`~/ctr2-quad-knobA-wheelA.ctr2`, now on the Quad; the previous state is `~/ctr2-quad-clear-presses.ctr2`). Then have the configurator emit `quad`/`label`.
4. **Reconnect (2026-12-14):** a bridge left running after the radio was switched off logged "CI-V write failed: Device not configured" ~630,000 times over five days. The link now waits for the port (at start too) and reconnects; `ctr2bridge check <config>` replaces the dummy-port trick for checking a config. **Tried on the radio:** pulling the USB cable logged "lost" once and "still waiting" once; plugging it back in reconnected within 2 s and tuning carried on. Switching the radio **off doesn't remove its USB ports** (polls just go unanswered), so the port vanishing means the cable, a hub or the Mac sleeping. The ports are named after the USB socket: on 2026-12-14 they were `141101`/`141103` (USB B = `141103`, now in `~/ctr2.json`), after `142101`/`142103` on 2026-12-09; the bridge waits for the configured name, so a different socket means editing the config. **Done the same day:** `"port": "auto"` finds the radio by Icom's USB vendor ID (0x0C26) and takes its second serial port by interface number (USB A = interface 1, USB B = interface 3 on the MK2); it's looked up again on every reconnect, so another socket works. Optional `"usbSerial"` ("IC-7300MK2 12345678") picks one of several radios. `ctr2bridge ports` labels USB (A)/(B). **Tried on the radio:** moved the cable to another socket mid-run; the bridge found the radio again as `/dev/cu.usbmodem1424103` 12 s later and carried on. `~/ctr2.json` now uses `"auto"`. Note: tuning ("Tune …") is only logged with `-v`, so a quiet log without `-v` doesn't mean the knobs aren't working; "Frequency not known yet" (always logged) is the sign the radio isn't answering.
5. **The Mac app (owner's decision 2026-12-14):** plan in `~/.claude/plans/declarative-churning-journal-of-3eedd325-d0cc-49e7-b4c0-2cd81833355b.md`. Dock app while its window is open, menu-bar item when closed, bridge always running; native SwiftUI configurator that saves directly and programs the Quad; CLI kept as a developer tool; config in Application Support with backups. Milestone 1 (core: public config model, ConfigStore, status, QuadProgrammer, stable numbering) done. Milestone 2 (app skeleton) done: `Sources/CTR2App` (BridgeModel, menu bar, Status and Log window), `scripts/build-app.sh` → `build/CTR2 Bridge.app` (`pub.moore.CTR2Bridge`, `LSUIElement`), icon from `scripts/make-icon.swift`; log at `~/Library/Logs/CTR2 Bridge/bridge.log`. Checked with the bridge switched off: closing the window drops the Dock icon, the app relaunches without a window if it was closed at quit (SwiftUI opens it anyway, so it closes itself), and opening the app again brings it back. Milestone 3 (configurator window) done: Controls (a drawing of the Quad; click a part, choose what each slot does, label, Dial type, PTT note under SW1; problems from `Config.problems()`, the bridge's own start-up check), Radio (port with auto-find status, CI-V, steps, modes in Next-mode order, bands, PTT timeout, polling) and History (restore a backup). Edits are a draft with Edit > Undo until Save (⌘S) writes them with a backup and restarts the bridge; quitting with unsaved changes asks. `ActionMenu` (core) names and groups every action. Checked in a test copy with its own bundle ID and the bridge off: drawing, label edit, undo, Radio and History pages. The action menus couldn't be opened from the background test tool, so they're untried. Milestone 4 (Program Quad sheet) done: Controls › Program Quad… backs up the Quad (export into Quad Backups, which also refreshes the Button labels used for numbering), lists the changes and leftovers in words (`QuadProgrammer.prepare`: layout + optional map rename, `QuadSettings.setMapName`, 1–8 safe ASCII), sends the saved config (unsaved edits aren't sent), shows what the Quad said, and offers to put the backup back; Cancel releases the port. Checked in the test copy: the sheet, waiting for an export and Cancel (port released). Milestone 5 (docs) done: README leads with the app, the CLI is under Developer tools. **Tried at the station (2026-12-14, installed app):** auto-find, the Quad over MIDI, volume, SW2 bands, RIT clear and PTT (four short keyings, each released) with no errors in the log; Program Quad end to end: backup (its layout matched `~/ctr2-quad-bands.ctr2`), then the map rename sent, and the owner confirmed the Quad's screen shows the new name. The app doesn't log Quad transfers. Then an edit end to end: Knob A short = Lock chosen from the menu, Save (backup made, bridge restarted), sent with Program Quad as Button 44, and it works on the radio. **Bands on the ring (owner's wish, 2026-12-14):** knob action `band`, one band per click; every band change is ignored while the bridge is transmitting (`BandKnobTests`). Also `tuningStep` and `modeStep` for knobs: stopping at the ends; `modeStep` is ignored while transmitting. **Tried on Knob D push+turn the same day:** the knobs turn smoothly and send every 20-60 ms, so a flick ran from 10 Hz to 5 kHz. `Engine.oneAtATime` now moves one place per flick (a 0.2 s pause ends a flick; a steady turn moves every 0.6 s) for `tuningStep`, `modeStep` and `band` on Knob D; Knobs A to C (hardware manual) and the ring have click stops, so there every message counts (`StepKnobTests`). The Mac shows the step on screen for 1.5 s (`StepDisplay`, driven by `EngineState.stepPicks`; switch on Status). The first message from an unassigned control is logged. Retried on the radio: one step per flick, but the owner found only 1 push-and-turn in 3 or 4 worked, with nothing in the log for the misses (cause not proven: the Quad may send Knob D's plain turn, or Step ^/v from the presses on the same knob), so steps belong on a clicking knob. **Gray ring works for bands (2026-12-14)** once **Ring CTL** on the Quad is set to the Dial's label (Band): one band per click, each band's frequency remembered. Ring CTL offers Navigation, Fine Tune (Dial page only: touch the screen's edge, then one count per click, 3 s timeout), Sync2Dial (the selected Dial, from any page) or any of the 18 Dials (MIDI Mode manual v3.00, pp. 16–17: https://ctr2.lynovation.com/ctr2-dial-manuals/). Before that, on Navigation, turning it only changed the Dial on the Quad's screen and sent nothing. Ring CTL is `opt.ringMode_D0` (5 = Dial 102, from the owner's 21:52Z backup), and Program Quad now writes it (Dial − 97) instead of `knobACmd_D0`; the values 0, 1, 2 and 5 have all been on the Quad. `Config.quadRingMode` sets Navigation (0), Fine Tune (1) or Sync2Dial (2) instead of a control; programmed on the Quad 2026-12-14: with 2 the ring sent Dial 114, the one selected on the screen (`knobACmd_D0`). **Final check the same day:** Tuning step on Knob C push+turn (Dial 106), 15 clicks, 15 single steps; every ring click one band. **Left to try:** Put the Backup Back, start at login, reconnect from the app. **Found there and fixed:** (1) "Lock ON" logged twice: a poll answered just after the press with the old value. `Engine.changedHere` now ignores the radio's answers for a setting for 0.4 s after the controller changes it (cleared on reconnect); any new local change must call `changed(...)` (`LateAnswerTests`). Retried on the radio: 10 presses, 10 clean changes. (2) The Controls page spilled off both sides of a small window: HSplitView won't shrink, so it's an HStack with a fixed-width inspector. The web configurator stays until the owner decides to retire it; the app doesn't cover its six touchscreen buttons, or `values`, `sensitivity` and `invert`.
6. **Later:** CW keying from the Quad's paddle and key ports, sent as CI-V commands (never DTR/RTS), with PTT-style safeguards.

**Public beta (2026-12-14):** released as a GitHub pre-release (`v0.1.0-beta`, zip from `build-app.sh --zip`) and listed under "Beta" on g3ajm.radio (`../welly.github.io`). A fresh install starts with the bridge **off** and shows set-up steps, because a Quad that isn't programmed sends slider values that WheelA would read as huge jumps. Never put the owner's radio serial number in the repo.

Reference material (firmware v3.00.00, manuals, Lynn's sample `.ctr2` and `.map` files) came from Lynovation's `CTR2-Dial_v30000` download. It isn't in this repo.

## Ideas for later

- Send display updates back to the Quad (see the open question above).
- The configurator could generate a `.CTR2` settings file for import (format: `docs/ctr2-settings-format.md`).

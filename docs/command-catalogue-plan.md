# Plan: data-driven CI-V command catalogue

Status: steps 1-4 done (2026-12-09). Controls can name any catalogue feature, with `set` and `values`; the config is checked at start-up. Next: step 5 (raw CI-V action).

## Why

The owner may reassign the Quad's knobs and switches at any time, and the project may one day be used by others.
Today each radio feature is a Swift `case` spread over four places (`Action`, `Level`/`RadioFunction`, `CIVSerialLink`,
`Engine`). The goal is that adding a feature means adding **one catalogue entry**, and that any MIDI control can be
mapped to any entry from the config.

Scope (see `CLAUDE.md`): Icom CI-V only for now; keep radio specifics behind `RadioLink` and in data so another
make could be added later. Don't add every command; add what's wanted, batch by batch.

The command bytes below come from Icom's IC-7300MK2 CI-V Reference Guide (kept outside the repo; Icom's download
terms forbid redistributing it). Entries in the code are our own names plus the bytes the bridge sends; don't
copy the guide's tables or text into the repo.

## Value kinds

Every entry is a command prefix (1 or more bytes, e.g. `14 01`, `16 41`, `1A 05 00 48`) plus one value kind:

| Kind | Encoding | Knob does | Button does | Examples |
| --- | --- | --- | --- | --- |
| `level` | 2-byte BCD, 0000–0255 | nudge / position (all encoder types) | `set` a fixed value | AF/RF gain, power, mic gain, NB/NR level, notch position, comp level |
| `toggle` | 1 byte, with its own off/on bytes | on above centre, off below | flip | NB, NR, auto notch, comp, monitor, VOX, lock; attenuator is `00`/`20` |
| `choice` | 1 byte from a named list | step through the list | cycle (optionally a subset), or `set` one | preamp, AGC, break-in, notch width, filter shape |
| `number` | 1-byte BCD in a range | step | `set` | IF filter width (`1A 03`, range depends on mode) |
| `momentary` | fixed data, no readback | — | send | VFO swap `07 B0`, equalise `07 A0`, ATU tune `1C 01 02` |

Behaviours that are more than one command stay as Swift code in `Engine`: `tune`, the tuning step
(`stepCycle`, new `stepDown`), band up/down, mode cycle, the shared RIT/XIT offset, and **PTT with all its
safeguards** (timeout, unkey on device change, unkey on quit only if we keyed).

## Steps

1. **Split the package and add tests.** Move everything except `main.swift` into a `CTR2Core` library target;
   add a test target (Swift Testing; may need the framework-path script QRQ Trainer uses). First tests: the
   existing BCD frequency/level/RIT encoders, which were only checked in Python.
2. **Catalogue types.** `CIVFeature` (id, display name, prefix bytes, kind, readable) and `CIVValueKind`;
   encode/decode for each kind, with tests. An `IC7300MK2` catalogue holding today's features:
   `afGain 14 01`, `rfGain 14 02`, `nrLevel 14 06`, `pbtInner 14 07`, `pbtOuter 14 08`, `cwPitch 14 09`,
   `rfPower 14 0A`, `keySpeed 14 0C`, `preamp 16 02`, `agc 16 12`, `noiseBlanker 16 22`, `noiseReduction 16 40`,
   `split 0F`, `atuTune 1C 01 02` (momentary). Written as `Codable` so it can move to a JSON radio profile when a
   second radio needs it, but kept in Swift for now.
3. **Generic link API.** `RadioLink` gains `set(_ id: String, _ value: Int)`, `read(_ id: String)` and a
   `.feature(id, value)` update. `CIVSerialLink` implements them from the catalogue and the response parser
   decodes any catalogued reply generically. Frequency, mode, RIT/XIT and PTT keep their dedicated methods.
   `RigctldLink` maps the ids it knows to Hamlib and logs the rest as unsupported (not extended further).
4. **Generic engine actions.** `ControlMapping.action` accepts a catalogue id as well as the built-in behaviours.
   New optional fields: `values` (subset to cycle) and `set` (a button sets one value). Today's names are the
   same ids, so `~/ctr2.json` keeps working unchanged. The state cache becomes keyed by id.
5. **Raw CI-V action.** `"action": "civ", "bytes": "07 B0"` sends any command (hex string, preamble/addresses/FD
   added by the link). The escape hatch for anything not catalogued. Never used for PTT.
6. **Poll only what's mapped.** The 5-second full poll reads frequency, mode, RIT/XIT/split, plus every readable
   catalogue entry that some control uses, instead of a fixed list.
7. **Batch 1 entries:**
   - VFO: `vfoSwap 07 B0`, `vfoEqualise 07 A0` (momentary), `vfoA 07 00`, `vfoB 07 01`
   - Filters: `ifFilterWidth 1A 03` (number), `filterShape 16 56` (SHARP/SOFT)
   - Notch: `autoNotch 16 41`, `manualNotch 16 48` (toggles), `notchPosition 14 0D` (level),
     `notchWidth 16 57` (WIDE/MID/NAR)
   - RX: `attenuator 11` (toggle, on = `20`), `nbLevel 14 12`, `squelch 14 03`, `apfPeak 14 05`
   - TX/SSB: `micGain 14 0B`, `compressor 16 44`, `compLevel 14 0E`, `monitor 16 45`, `monitorGain 14 15`,
     `vox 16 46`, `voxGain 14 16`, `antiVox 14 17`
   - CW: `breakIn 16 47` (OFF/SEMI/FULL), `breakInDelay 14 0F`
   - Other: `lock 16 50`, `backlight 14 19`
8. **Rough edges from the radio test.** Add `stepDown` (and a long-press reset to the first step); map
   `stepCycle` and `ritClear` to Quad switches; set Knob A (dial 101) to WheelA with `"encoder": "WheelA"`.
9. **Docs and tools.** README action table generated from (or checked against) the catalogue; update
   `config.example.json` and `tools/configurator.html` (the configurator's action list should come from the
   same names).
10. **Test against the radio** (`-v`): each new entry once, knob and button forms, with no `FA` replies.

## Later (not in this plan)

- Scope controls (`27 xx`: span, centre/fixed, ref level) — CC 112 "Zoom" is the natural knob.
- Set-mode menu items (`1A 05 xx xx`) use the same kinds with a longer prefix, so they slot into the catalogue.
- CW messages (`17` + text) for the future CW keying work; paddle keying stays a separate design.
- JSON radio profiles for other Icom models; other makes via a non-CI-V `RadioLink`.

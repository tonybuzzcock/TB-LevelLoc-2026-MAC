# TB Level-Loc (2026 Mac)

The **Shure Level-Loc (Model M62 Audio Level Controller)** for current Macs: **CLAP, VST3 and AU**,
universal (Apple Silicon and Intel), macOS 11 or later. For Reaper, FL Studio, Logic and other hosts.
Personal, non-commercial use.

It is the same plugin as the Mac OS X 10.8.5 build
([TB-LevelLoc-Mountain-Lion](https://github.com/tonybuzzcock/TB-LevelLoc-Mountain-Lion)): the same DSP
(it matches that build sample for sample), the same panel and the same presets file. The model notes,
the circuit as read from the schematic and the list of estimates are in that repo's README.

## Controls

Front panel, as on the unit:

- **INPUT LEVEL** 0-10: how hard the Level-Loc is driven, so how hard it crushes. It builds steadily
  from 1 and crushes heavily by 7. 0 is off, as on the unit.
- **DISTANCE SELECTOR** 6" or less / 12" / 18" or more: the level the unit holds (6" holds the highest).
- **Lamp and toggle**: power. The lamp is lit while the unit is on and switched to LEVEL-LOC.
  Power off passes the dry signal.
- **MASTER CONTROL** LEVEL-LOC / BYPASS: the plugin's own bypass. It fades to the dry input
  (delay-matched), never touches the host's bypass, and presets leave it alone.

Plugin strip:

- **IMPEDANCE INPUT / OUTPUT** LO / HI: the unit's rear-panel transformer windings.
- **OUTPUT**: trim, -12 to +12 dB.
- **PRESETS**: SAVE, then a slot 1-8, then type a name and press Return. Click the readout to rename the
  preset in use. Shared by all three formats and the Mountain Lion build, in
  `~/Library/Application Support/TB/TB Level-Loc/Presets.txt`.

Stereo: two signal paths sharing one control voltage (linked); a mono source runs one path.

## Download and install

Repo -> **Actions** -> the newest green run -> **Artifacts** -> **TB-LevelLoc-mac**. Unzip it and follow
`INSTALL.txt` (the plugins are not notarised, so a few Terminal lines clear macOS's quarantine).

## Build

GitHub Actions on every push to `main`: Linux tests (DSP, presets, a CLAP test host), then on the Mac
runner a universal build (lipo and vtool checked: arm64 + x86_64, minimum macOS 11), ad-hoc signing,
the CLAP test host, the panel test with screenshots (published to the `gui-preview` branch), auval,
clap-validator and pluginval, and the zip.

Locally: `cmake -B build && cmake --build build` (clap-wrapper v0.17.0 is fetched at configure time).

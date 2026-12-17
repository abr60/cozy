# Speaker DSP for the ThinkPad T14 Gen 2

A PipeWire **smart filter** attached only to the internal speaker sink. It is
active whenever the built-in speakers are used; Bluetooth and other outputs are
not processed.

## Files

- `thinkpad-t14-speakers.json` — EasyEffects v8 output preset, derived from
  `cupertino-upstream.json` (M0Rf30/easyeffects-presets, MIT).
- `51-speaker-dsp.generated.json` — raw `ee2pw` output, kept for diffs.
- `../../pipewire.conf.d/51-speaker-dsp.conf` — live config, with
  `filter.smart.disabled = false` added so the toggle can persist it.

## Tuning changes from upstream

- High-pass 80 Hz -> 130 Hz (protect the small drivers).
- Bass enhancer amount 6 -> 4 dB, harmonics 8.5 -> 6.
- Stereo base 0.35 -> 0.2.
- Multiband compressor output gain 2 -> 1 dB.
- Top/bottom EQ shelves softened by 1 dB.
- Exciter and level meter dropped: unsupported by the converter.

Chain: high-pass -> EQ -> bass enhancer -> multiband compressor -> stereo tools
-> limiter (-1 dB ceiling).

## Regenerate

Requires `lsp-plugins-lv2`, `calf`, and a clone of
`ramottamado/easyeffects2pipewire` (kept at `~/.local/share/ee2pw`):

```sh
cd ~/.local/share/ee2pw
PYTHONPATH=src python3 -m ee2pw \
  "$COZY_PATH/config/pipewire/speaker-dsp/thinkpad-t14-speakers.json" \
  -n "ThinkPad T14 Speakers" \
  -t "alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Speaker__sink" \
  -o "$COZY_PATH/config/pipewire/speaker-dsp/51-speaker-dsp.generated.json"
jq '."context.modules"[0].args["capture.props"]["filter.smart.disabled"] = false' \
  "$COZY_PATH/config/pipewire/speaker-dsp/51-speaker-dsp.generated.json" \
  > "$COZY_PATH/config/pipewire/pipewire.conf.d/51-speaker-dsp.conf"
systemctl --user restart pipewire wireplumber
```

## Control

```sh
cozy audio speaker-dsp on|off|toggle|status
```

Bound to **Super + D** in `config/hypr/bindings.lua`.

`off` bypasses the filter at runtime through `pw-metadata` and records the
disabled state in the config so it survives a PipeWire restart.

`cozy audio output switch` ignores the smart filter's virtual sink, so the
output list still shows only real devices (speakers, headphones, HDMI).

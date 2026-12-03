# Diffuse for Linux

Live wallpaper that shows what you're playing as a slow, fluid motion.
A Wayland port of [Diffuse for Windows](https://github.com/isaiahscape/windiffuse)
(itself a port of [Diffuse for Android](https://github.com/isaiahscape/diffuse)),
rendered with [Quickshell](https://quickshell.org) from MPRIS metadata.

`blur` and `fluted glass` post modes — same multi-pass pipeline as the original:
fade → 8× Kawase soften → domain-warped fbm → post.

| Blur | Fluted glass |
| :---: | :---: |
| ![Diffuse blur](docs/blur.png) | ![Diffuse fluted glass](docs/glass.png) |

## What's new in 1.4.0

Brings the shell up to Windows Diffuse 1.4.0 and adds the lyrics overlay:

- **Lyrics** — LyricsPlus, LRCLIB, NetEase, QQ Music and Apple Music providers,
  word-by-word sweep, duet sides, waiting dots and album-palette tint.
  Version-aware matching keeps remixes, acoustic and live releases on their own
  lyric sheet instead of borrowing another edit's.
- **Live beats** — 4-band spectral-flux BPM detector with a tempo-matched pulse,
  replacing the old onset flash.
- **Rendering** — 1.4 s smootherstep artwork crossfade, triangular dither
  against gradient banding, 16-bit intermediate buffers, and `fps` up to 240.

## How it works

Every MPRIS player exposed on D-Bus is watched for `Metadata` / `PlaybackStatus`.
When the artwork changes, the old and new covers crossfade (1.4 s eased) inside a
small 192×192 framebuffer, which is blurred, then distorted by a domain-warped
three-octave fbm. A final pass applies the chosen post-processing, triangular
dither, brightness, saturation and wallpaper opacity. Each monitor gets its own
background surface (`wlr-layer-shell`, background layer).

## Requirements

Nothing here is tied to a particular distribution. The shell needs only Wayland
with `wlr-layer-shell` and Quickshell — the Pond desktop is one way to run it,
not a requirement.

- A Wayland compositor with `wlr-layer-shell` — niri, Sway, Hyprland, river, …
  X11 and GNOME's mutter are not supported.
- [Quickshell](https://quickshell.org) 0.2 or newer (tested with 0.3.2).
- A player that publishes MPRIS: Spotify, Cider, Chromium/Firefox tabs, VLC,
  mpv (with an MPRIS script), etc.
- Optional, for live beat reactivity: `parec` (`pulseaudio-utils`; also shipped
  by `pipewire-pulse`) and `python3-numpy`.
- Optional, for wallpaper lyrics: `python3` (standard library only) and network
  access to the lyric providers.
- Optional, to rebuild shaders: Qt 6 `qsb` (`qt6-shadertools`).

Arch packages for the above (Quickshell is also in the AUR if your repos
do not carry it):

```bash
sudo pacman -S quickshell python-numpy pulseaudio-utils qt6-shadertools
```

## Install

```bash
git clone <repository-url> diffuse-linux
cd diffuse-linux
./install.sh          # or: PREFIX=~/.local ./install.sh
```

This copies the shell to `~/.local/share/diffuse` and puts a launcher at
`~/.local/bin/diffuse`. Then:

```bash
diffuse               # run in the foreground, Ctrl+C to stop
```

You can also run straight from the checkout without installing:

```bash
./bin/diffuse
# or
qs -p shell
```

### Autostart

niri (`~/.config/niri/config.kdl`):

```kdl
spawn-at-startup "diffuse"
```

Hyprland (`~/.config/hypr/hyprland.conf`):

```conf
exec-once = diffuse
```

Sway (`~/.config/sway/config`):

```conf
exec diffuse
```

systemd user service:

```bash
mkdir -p ~/.config/systemd/user
cp contrib/diffuse.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now diffuse.service
```

The unit needs the Wayland environment; make sure your compositor exports it to
the user manager (e.g. `systemctl --user import-environment WAYLAND_DISPLAY`).

## Configuration

Settings live in `${XDG_CONFIG_HOME:-~/.config}/diffuse/config.json` and are
written back whenever a value changes. This file belongs to the standalone
shell; the Pond desktop embeds the same shell and exposes these keys through
its own settings UI, but no Pond component is required to run it here.

```bash
mkdir -p ~/.config/diffuse
cp config/example-config.json ~/.config/diffuse/config.json
```

The file is watched, so edits apply immediately.

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| `enabled` | bool | `true` | Master switch for the fluid layer |
| `showWhenPaused` | bool | `true` | Keep the last artwork on screen while paused |
| `postProcessing` | string | `"blur"` | `blur`, `glass` or `none` |
| `noiseScale` | number | `0.8` | Scale of the fbm distortion (0.05–2.5) |
| `speedMin` | number | `0.05` | Flow speed while paused |
| `speedMax` | number | `0.5` | Flow speed while playing |
| `brightness` | number | `0` | −1…1, applied ×0.05 |
| `saturation` | number | `1` | 0 = grayscale, 2 = oversaturated |
| `opacity` | number | `1` | Wallpaper opacity over the static backdrop (0.1–1) |
| `fps` | int | `30` | Animation frame limit (10–240) |
| `beatReactivity` | bool | `true` | React to audio onsets on the monitor source |
| `beatStrength` | number | `0.5` | Beat effect intensity (0–2) |
| `pauseOnFullscreen` | bool | `true` | Hide while a fullscreen window is focused (niri, Hyprland) |
| `renderScale` | number | `0.5` | Internal fluid resolution relative to the screen (0.25–1) |
| `performanceMode` | bool | `true` | Sample a precomputed noise texture instead of hashing per pixel |
| `background` | string | `""` | Optional static image (path or `file://` URL) behind the fluid |
| `backgroundColor` | string | `"#0b101c"` | Solid backdrop color |
| `lyricsProvider` | string | `"lyricsplus"` | Preferred provider: `lyricsplus`, `lrclib`, `netease`, `qqmusic`, `applemusic` |
| `appleMusicToken` | string | `""` | MusicKit developer token used by the Apple Music provider |
| `lyricsEnabled` | bool | `false` | Show synced lyrics over the wallpaper |
| `lyricsSize` | number | `24` | Text size, 1080p-relative (14–40) |
| `lyricsPosition` | number | `0.5` | Vertical center of the active line, 0 top – 1 bottom |
| `lyricsOpacity` | number | `1` | Lyric opacity (0.2–1) |
| `lyricsContextLines` | int | `1` | Dimmed lines shown above and below the active one (0–2) |
| `lyricsAlignment` | string | `"center"` | `left`, `center` or `right` |
| `lyricsMatchPalette` | bool | `false` | Tint lyrics with the album-art palette instead of white |
| `lyricsWordSweep` | bool | `true` | Light words up one by one as they are sung |
| `lyricsShadow` | bool | `true` | Drop shadow behind the text |
| `lyricsWeight` | string | `"bold"` | `light`, `regular`, `semibold`, `bold` or `black` |
| `lyricsGlow` | number | `0.6` | Glow around sung words (0–1) |
| `lyricsBlur` | number | `1` | Blur on inactive lines (0–2) |
| `lyricsOffsetMs` | int | `0` | Timing shift in ms; positive shows lyrics earlier (−3000…3000) |
| `lyricsHideWhenPaused` | bool | `false` | Hide lyrics while playback is paused |

`fps` and `renderScale` are the two knobs for CPU/GPU use. The defaults
(30 fps, half resolution, performance mode) target integrated GPUs; set
`renderScale` to `1` and raise `fps` towards `120` or `240` for full quality.

### Wallpaper lyrics

![Wallpaper lyrics over the fluid](docs/lyrics.png)

Set `lyricsEnabled` to `true` (or run `diffuse lyrics on`) to draw synced
lyrics over the fluid. Lyrics come from LyricsPlus, LRCLIB, NetEase, QQ Music
or Apple Music — `lyricsProvider` chooses the first one tried, the rest are
fallbacks — and are parsed and cached locally by `shell/lyrics/fetch.py`
(cache at `~/.cache/diffuse/lyrics-cache.json`). Enhanced LRC word timing
drives the word-by-word sweep, duets split singers onto opposite sides, and
Apple Music style waiting dots fill long intros and instrumental breaks.

Provider results are checked against the playing release: a sheet is rejected
when it is labelled as a different version (`Acoustic`, `Live`, …) or its
timings run past the track, so remixes and studio cuts stay on their own
lyrics. Apple Music needs a MusicKit token, set as `appleMusicToken` in the
config (or the settings page when embedded), in the `APPLE_MUSIC_TOKEN`
environment variable, or in `~/.config/diffuse/apple-music-token`; without one
that provider is skipped. The environment variable wins, then the config key,
then the token file.

## IPC

The launcher forwards a few commands to the running instance:

```bash
diffuse status            # JSON: enabled/active/playing/title/artist/mode/beat/lyrics
diffuse toggle            # on/off
diffuse enable
diffuse disable
diffuse mode blur         # blur | glass | none
diffuse opacity 0.7
diffuse lyrics on         # on/off the wallpaper lyrics overlay
```

Equivalent raw calls: `qs ipc call diffuse status` (add
`qs ipc -p ~/.local/share/diffuse/shell` if more than one Quickshell instance
is running).

## How this differs from the Windows version

- Artwork comes from **MPRIS** instead of SMTC; anything that exposes MPRIS works.
- Live beats run a **BPM detector** (4-band spectral flux + autocorrelation) on
  the default sink monitor (`parec`), matching the Windows tempo-synced pulse
  rather than a simple onset flash.
- Wallpaper lyrics (LyricsPlus/LRCLIB/NetEase/QQ Music, word sweep, duet sides,
  waiting dots, palette tint) are ported from the Windows 1.4.0 overlay.
- Pause-on-fullscreen is implemented for **niri** and **Hyprland** only.
- "Span all monitors" is per-monitor fluid: every screen runs the same pipeline
  at its own aspect ratio, so no cover is stretched across a bezel.
- There is no tray flyout; settings are the JSON file plus IPC.

## Troubleshooting

- **Plain desktop, no fluid:** confirm a player is publishing MPRIS
  (`playerctl status`), then `diffuse status`. If `enabled` is `false`, run
  `diffuse enable`.
- **Still plain while music plays:** another background daemon (`swww`,
  `swaybg`, `hyprpaper`) may be drawing over the layer. Run only one wallpaper
  client.
- **No beats:** check `pactl list short sources` for a `.monitor` source and
  that `python3 -c "import numpy"` succeeds. Beat detection reads what the
  default sink is playing.
- **No lyrics:** enable them (`diffuse lyrics on`); check `diffuse status` for
  `lyricsSynced` and `lyricsLines`. The providers need network access, and some
  tracks only have plain (unsynced) lyrics, which are not shown.
- **High CPU:** keep `performanceMode: true`, lower `fps` or `renderScale`.
- **Shader errors after editing:** rerun `./build-shaders.sh` (needs `qsb`).

## Credits & license

MIT — see [LICENSE](LICENSE).

- **[isaiahscape / Leonardo](https://github.com/isaiahscape/windiffuse)** — Diffuse
  for Windows, the shader pipeline this port follows, and `assets/rand.png`.
- **[JustZht](https://github.com/JustinFincher)** — original Diffuse for Android
  live wallpaper, fluid design and palettes.
- **[Quickshell](https://quickshell.org)** — the shell toolkit this runs on.

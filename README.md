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

## Features

- Artwork from **any MPRIS player** — Cider, Spotify, VLC, browser tabs, …
- **Blur / fluted-glass / none** post modes on the Windows shader pipeline.
- **Live beats**: 4-band spectral-flux BPM detector with a tempo-matched pulse.
- **Wallpaper lyrics** from Cider (Apple Music), LyricsPlus, LRCLIB, NetEase,
  QQ Music and Apple Music — word-by-word sweep, duet sides, waiting dots,
  album-palette tint, and version-aware matching so remixes stay on their own
  sheet. Cider needs a one-time approval in its consent dialog.
- 1.4 s smootherstep crossfade, triangular dither, 16-bit buffers, up to 240 fps.
- Per-monitor surfaces, pause-on-fullscreen (niri, Hyprland), IPC control.

![Wallpaper lyrics over the fluid](docs/lyrics.png)

## Install

One-liner from the latest release (verifies the SHA-256 checksum):

```bash
curl -fsSL https://raw.githubusercontent.com/SilentS13/windiffuse-linux/main/packaging/install-latest.sh | bash
```

Packages are attached to every release — `.deb`, `.rpm`, source tarball — and
PKGBUILDs for the AUR live in [`packaging/aur`](packaging/aur). From a source
checkout:

```bash
git clone https://github.com/SilentS13/windiffuse-linux.git diffuse-linux
cd diffuse-linux
./install.sh          # or: PREFIX=~/.local ./install.sh
diffuse               # run in the foreground, Ctrl+C to stop
```

You need a Wayland compositor with `wlr-layer-shell` (niri, Sway, Hyprland,
river, KDE Plasma 6, COSMIC), [Quickshell](https://quickshell.org) 0.2+ and a
player that publishes MPRIS. GNOME and X11 sessions are not supported —
[see the compositor matrix](docs/install.md#compositor-support). `parec` +
numpy enable beats; `python3` enables lyrics.

[Install details and distro notes →](docs/install.md)

## Documentation

- [Installation](docs/install.md) — requirements, packages, AUR, autostart, systemd
- [Configuration](docs/configuration.md) — every config key, IPC, Apple Music and Cider tokens
- [Wallpaper lyrics](docs/lyrics.md) — providers, matching, presentation
- [Troubleshooting](docs/troubleshooting.md)

There is no tray flyout; settings are the JSON file plus IPC.

## How this differs from the Windows version

- Artwork comes from **MPRIS** instead of SMTC; anything that exposes MPRIS works.
- Live beats run a **BPM detector** (4-band spectral flux + autocorrelation) on
  the default sink monitor (`parec`), matching the Windows tempo-synced pulse
  rather than a simple onset flash.
- Pause-on-fullscreen is implemented for **niri** and **Hyprland** only.
- "Span all monitors" is per-monitor fluid: every screen runs the same pipeline
  at its own aspect ratio, so no cover is stretched across a bezel.

## Credits & license

MIT — see [LICENSE](LICENSE).

- **[isaiahscape / Leonardo](https://github.com/isaiahscape/windiffuse)** — Diffuse
  for Windows, the shader pipeline this port follows, and `assets/rand.png`.
- **[JustZht](https://github.com/JustinFincher)** — original Diffuse for Android
  live wallpaper, fluid design and palettes.
- **[Quickshell](https://quickshell.org)** — the shell toolkit this runs on.

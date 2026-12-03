# Installing Diffuse for Linux

Diffuse is a Quickshell configuration, not a distribution package of its own
runtime. It needs Wayland with `wlr-layer-shell` and Quickshell; everything
else is optional polish.

## Requirements

| Dependency | Needed for | Package names |
| --- | --- | --- |
| Wayland + `wlr-layer-shell` | running at all | niri, Sway, Hyprland, river, … |
| Quickshell 0.2+ (tested 0.3.2) | running at all | `quickshell` |
| MPRIS player | artwork source | Cider, Spotify, VLC, browser tabs, … |
| `python3` | wallpaper lyrics | `python` / `python3` |
| `parec` | live beat detection | `pulseaudio-utils` / `pipewire-pulse` |
| `python3-numpy` | live beat detection | `python3-numpy` / `python-numpy` |
| Qt 6 `qsb` | rebuilding shaders | `qt6-shadertools` |

## Compositor support

Diffuse draws the fluid and lyrics into a background layer surface, so the
compositor must implement `zwlr_layer_shell_v1`. Linux has no cross-desktop
wallpaper API — each desktop owns its background — which is why support
depends on the compositor, not the distribution.

| Compositor session | Status | Notes |
| --- | --- | --- |
| niri, Sway, Hyprland, river, Wayfire, labwc | Supported | Full fluid, beats and lyrics |
| KDE Plasma 6 on Wayland (KWin) | Supported | KWin implements `wlr-layer-shell` |
| COSMIC Wayland (`cosmic-comp`) | Supported | Full fluid, beats and lyrics |
| GNOME (mutter), Wayland or X11 | Not supported | No `wlr-layer-shell`; `diffuse` explains and exits |
| Cinnamon (Muffin), Pantheon, Budgie 10 | Not supported | GNOME-stack compositors without layer-shell |
| Any X11 session (XFCE, MATE, KDE/X11, i3, …) | Not supported | The protocol is Wayland-only; the root window belongs to the DE |

On GNOME, log into a supported session instead — niri, Sway, Hyprland and
river can be installed alongside GNOME and selected from the display manager.
There is no GNOME mode: animating the GNOME background would require a GNOME
Shell extension, which is a separate project. To check a compositor yourself,
`wayland-info | grep layer_shell` reports whether the protocol is exposed.

Quickshell is in the Arch repositories. Fedora has it in a community COPR,
and Debian/Ubuntu generally needs a source build — check
[quickshell.org](https://quickshell.org) for the current state per distro.
The `.deb`/`.rpm` packages below deliberately do **not** hard-depend on
Quickshell so they stay installable everywhere; install it first.

## Online installer (recommended)

Builds are published to the
[latest release](https://github.com/SilentS13/windiffuse-linux/releases/latest)
on every tag. The installer downloads the tarball, verifies its SHA-256
against `checksums.txt`, and runs the normal install into `~/.local`:

```bash
curl -fsSL https://raw.githubusercontent.com/SilentS13/windiffuse-linux/main/packaging/install-latest.sh | bash
```

Use a different writable prefix with `PREFIX=...` (the script refuses `/`).
Prefer to inspect first:

```bash
curl -fsSLO https://raw.githubusercontent.com/SilentS13/windiffuse-linux/main/packaging/install-latest.sh
less install-latest.sh
bash install-latest.sh
```

## Packages

Every release attaches a `.deb`, an `.rpm` and a source tarball:

```bash
# Debian / Ubuntu
sudo apt install ./diffuse-linux_<version>-1_all.deb

# Fedora / openSUSE
sudo dnf install ./diffuse-linux-<version>-1.noarch.rpm
```

Both install `/usr/bin/diffuse`, `/usr/share/diffuse/` and a systemd user unit
at `/usr/lib/systemd/user/diffuse.service`.

### Arch (AUR)

PKGBUILDs live in [`packaging/aur`](../packaging/aur): `diffuse-linux` tracks
releases, `diffuse-linux-git` tracks `main`. Build either locally:

```bash
git clone https://aur.archlinux.org/diffuse-linux.git
cd diffuse-linux && makepkg -si
```

## From source

```bash
git clone https://github.com/SilentS13/windiffuse-linux.git diffuse-linux
cd diffuse-linux
./install.sh          # or: PREFIX=~/.local ./install.sh
```

This copies the shell to `~/.local/share/diffuse` and puts a launcher at
`~/.local/bin/diffuse`. You can also run straight from the checkout without
installing:

```bash
./bin/diffuse
# or
qs -p shell
```

Uninstall with `./uninstall.sh` (`--purge` also deletes the config).

## Autostart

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

### systemd user service

The `.deb`/`.rpm` install a unit at `/usr/lib/systemd/user/diffuse.service`
pointing at `/usr/bin/diffuse`. A source install into `~/.local` can use the
checkout's `contrib/diffuse.service`, which points at `%h/.local/bin/diffuse`:

```bash
mkdir -p ~/.config/systemd/user
cp contrib/diffuse.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now diffuse.service
```

The unit needs the Wayland environment; make sure your compositor exports it
to the user manager (e.g. `systemctl --user import-environment WAYLAND_DISPLAY`).
If you installed to a custom `PREFIX`, adjust `ExecStart` in the unit.

# Troubleshooting

**`diffuse` exits immediately on GNOME.**
GNOME's mutter does not implement `wlr-layer-shell`, so there is no
background layer to draw into. This is not an Arch or Quickshell problem and
there is no GNOME mode; log into a niri, Sway, Hyprland or river session
instead (they can be installed alongside GNOME), or KDE Plasma 6 / COSMIC on
Wayland. See [compositor support](install.md#compositor-support). The
launcher and installer print this explanation when they detect GNOME.

**`diffuse` says X11 is not supported.**
`wlr-layer-shell` is a Wayland protocol, so no X11 session works — including
XFCE, MATE and KDE on X11. Log into a supported Wayland session.

**Plain desktop, no fluid.**
Confirm a player is publishing MPRIS (`playerctl status`), then run
`diffuse status`. If `enabled` is `false`, run `diffuse enable`.

**Still plain while music plays.**
Another background daemon (`swww`, `swaybg`, `hyprpaper`) may be drawing over
the layer. Run only one wallpaper client.

**No beats.**
Check `pactl list short sources` for a `.monitor` source and that
`python3 -c "import numpy"` succeeds. Beat detection reads what the default
sink is playing.

**No lyrics.**
Enable them (`diffuse lyrics on`) and check `diffuse status` for
`lyricsSynced` and `lyricsLines`. The providers need network access, and some
tracks only have plain (unsynced) lyrics, which are not shown.

**Apple Music returns nothing.**
Check the token precedence in
[configuration](configuration.md#apple-music-token). A missing or expired
MusicKit token makes that provider silently fall back to the others.

**Cider lyrics do not appear.**
Set the source to `cider`, make sure Cider itself is playing the track, and
approve Diffuse in Cider's consent dialog. A denial is remembered until the next
boot; to retry now, delete `~/.config/diffuse/cider-auth-denied` (and
`cider-token` if one was stored). Cider must be running with its local API
enabled.

**High CPU.**
Keep `performanceMode: true`, lower `fps` or `renderScale`.

**Shader errors after editing.**
Rerun `./build-shaders.sh` (needs Qt 6 `qsb`).

**Quickshell crashes on start.**
Check `qs --version` against your Qt version. A Quickshell built against a
different Qt 6 patch release than the system one will abort at startup; install
a matching build.

# Configuration

Settings live in `${XDG_CONFIG_HOME:-~/.config}/diffuse/config.json` and are
written back whenever a value changes. The file is watched, so edits apply
immediately. Start from the example:

```bash
mkdir -p ~/.config/diffuse
cp /usr/share/diffuse/example-config.json ~/.config/diffuse/config.json
# source checkout: cp config/example-config.json ~/.config/diffuse/config.json
```

This file belongs to the standalone shell. The Pond desktop embeds the same
shell and exposes these keys through its own settings UI
(`~/.config/pond-interface/diffuse.json`); no Pond component is required to
run Diffuse here.

## Keys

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
| `lyricsProvider` | string | `"lyricsplus"` | Preferred provider: `cider`, `lyricsplus`, `lrclib`, `netease`, `qqmusic`, `applemusic` |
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
is running, or `-p /usr/share/diffuse/shell` for a package install).

## Apple Music token

The Apple Music provider needs a MusicKit developer token. It is read, in
order of precedence, from:

1. the `APPLE_MUSIC_TOKEN` environment variable,
2. `appleMusicToken` in `diffuse/config.json` (or Pond's
   `pond-interface/diffuse.json`),
3. `~/.config/diffuse/apple-music-token`
   (or `~/.config/pond-interface/apple-music-token`).

Without a token that provider is skipped and the other providers are used. The
token is never included in the `diffuse status` output.

## Cider token

The Cider provider talks to Cider's local API on `127.0.0.1:10767`. The first
time it is used with Cider as the player, Cider shows a consent dialog; approving
it stores an `apptoken` in `~/.config/diffuse/cider-token` (mode `600`). Delete
that file to revoke the token; the next lookup asks again. If Cider rejects a
stored token (403 `UNAUTHORIZED_APP_TOKEN`), Diffuse forgets it automatically.
A denied consent dialog is remembered until the next boot; delete
`~/.config/diffuse/cider-auth-denied` to retry sooner. Cider is only queried
when Cider is the player, and the token is never included in the
`diffuse status` output.

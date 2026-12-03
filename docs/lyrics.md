# Wallpaper lyrics

![Wallpaper lyrics over the fluid](lyrics.png)

Set `lyricsEnabled` to `true` (or run `diffuse lyrics on`) to draw synced
lyrics over the fluid.

## Providers

Lyrics come from LyricsPlus, LRCLIB, NetEase, QQ Music or Apple Music.
`lyricsProvider` chooses the first one tried; the rest are fallbacks. They are
fetched, parsed and cached locally by `shell/lyrics/fetch.py` (cache at
`~/.cache/diffuse/lyrics-cache.json`). Only synced (timestamped) lyrics are
shown; plain text results are discarded.

Apple Music needs a MusicKit developer token and is skipped without one. See
[configuration](configuration.md#apple-music-token) for the lookup order.

## Matching the playing release

Provider results are checked against the playing release:

- a sheet labelled as a different version (`Acoustic`, `Live`, `Remix`, …)
  is rejected,
- timings that run past the end of the track are rejected,
- LRCLIB search results are ranked by duration,
- remixes, acoustic and live releases therefore stay on their own lyric sheet
  instead of borrowing another edit's.

## Presentation

- Enhanced LRC word timing drives the word-by-word sweep
  (`lyricsWordSweep`).
- Duet lines split the two singers onto opposite sides.
- Apple Music style waiting dots fill long intros and instrumental breaks.
- `lyricsMatchPalette` tints the text with the album-art palette instead of
  white.

The overlay is configured with the `lyrics*` keys in
[configuration](configuration.md#keys). If a track has no synced lyrics,
nothing is shown.

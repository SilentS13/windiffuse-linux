pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import QtCore

// Shared state for the Diffuse live wallpaper: MPRIS track/art tracking,
// animation clock values, persisted settings, IPC and the optional audio
// beat detector.
Singleton {
  id: root

  // ---- settings ----
  property bool wallpaperEnabled: true
  property bool showWhenPaused: true
  property string postProcessing: "blur"
  property real noiseScale: 0.8
  property real speedMin: 0.05
  property real speedMax: 0.5
  property real brightness: 0
  property real saturation: 1
  property real wallpaperOpacity: 1
  property int fps: 30
  property bool beatReactivity: true
  property real beatStrength: 0.5
  property string bpmSource: "auto"
  property bool pauseOnFullscreen: true
  property real renderScale: 0.5
  property bool performanceMode: true
  property real grainAmount: 0
  property real grainSize: 1.5
  property bool grainAnimated: true

  // ---- wallpaper lyrics (Diffuse 1.4.0) ----
  property bool lyricsEnabled: false
  property real lyricsSize: 24
  property real lyricsPosition: 0.5
  property real lyricsOpacity: 1
  property int lyricsContextLines: 1
  property string lyricsAlignment: "center"
  property bool lyricsMatchPalette: false
  property bool lyricsWordSweep: true
  property bool lyricsShadow: true
  property string lyricsWeight: "bold"
  property string lyricsFont: ""
  property bool lyricsUseSystemFont: true
  property real lyricsGlow: 0.6
  property real lyricsBlur: 1.0
  property int lyricsOffsetMs: 0
  property bool lyricsHideWhenPaused: false
  property string lyricsProvider: "lyricsplus"

  // Static backdrop shown whenever the fluid layer is not visible.
  property string background: ""
  property string backgroundColor: "#0b101c"

  // ---- now playing ----
  readonly property var activePlayer: {
    const players = Mpris.players.values;
    return players.find(p => p.isPlaying && clean(p.trackArtUrl) !== "")
        || players.find(p => clean(p.trackArtUrl) !== "") || null;
  }
  readonly property string artUrl: clean(activePlayer?.trackArtUrl)
  readonly property string title: clean(activePlayer?.trackTitle)
  readonly property string artist: clean(activePlayer?.trackArtist)
  readonly property string album: clean(activePlayer?.trackAlbum)
  readonly property string lyricsSource: clean(activePlayer?.desktopEntry)
      || clean(activePlayer?.identity)
  readonly property bool playing: activePlayer?.isPlaying ?? false
  readonly property real durationMs: (activePlayer?.length ?? 0) * 1000
  readonly property real playbackPositionMs: (activePlayer?.position ?? 0) * 1000
  property double playbackStamp: Date.now()
  property real syncedPositionMs: -1
  property double syncedStamp: 0
  readonly property bool isCiderPlayer: root.lyricsSource.toLowerCase().indexOf("cider") >= 0
  readonly property string mprisPlayerArg: {
    const d = clean(activePlayer?.dbusName);
    if (d.indexOf("org.mpris.MediaPlayer2.") === 0)
      return d.slice("org.mpris.MediaPlayer2.".length);
    return isCiderPlayer ? "cider" : "";
  }

  function pollMprisPosition() {
    if (!root.activePlayer || !root.playing || positionProbe.running) return;
    const p = root.mprisPlayerArg;
    positionProbe.expectedTitle = root.title;
    positionProbe.reqStart = Date.now();
    positionProbe.command = p !== "" ? ["playerctl", "-p", p, "position"] : ["playerctl", "position"];
    positionProbe.running = true;
  }

  Process {
    id: positionProbe
    property string expectedTitle: ""
    property double reqStart: 0
    command: ["playerctl", "position"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (root.title !== positionProbe.expectedTitle || !root.playing) return;
        const sec = parseFloat(text.trim());
        if (isNaN(sec) || sec < 0) return;
        const now = Date.now();
        const rtt = Math.max(0, Math.min(300, now - positionProbe.reqStart));
        const measured = sec * 1000 + rtt * 0.5;
        if (root.syncedPositionMs < 0 || Math.abs(measured - root.lyricsClock()) > 150) {
          root.syncedPositionMs = measured;
          root.syncedStamp = now;
        }
      }
    }
  }

  Timer {
    id: timelinePoll
    interval: 1200
    repeat: true
    triggeredOnStart: true
    running: root.playing && root.lyricsEnabled && root.activePlayer !== null
    onTriggered: root.pollMprisPosition()
  }

  // Re-anchor the extrapolation clock whenever MPRIS reports a new position,
  // playback state flips, or the active track/player changes.
  Connections {
    target: root.activePlayer
    function onPositionChanged() {
      root.playbackStamp = Date.now();
      if (root.playing) root.pollMprisPosition();
    }
    function onIsPlayingChanged() {
      root.playbackStamp = Date.now();
      if (root.playing) root.pollMprisPosition();
      else if (root.syncedPositionMs >= 0) {
        root.syncedPositionMs = root.lyricsClock();
        root.syncedStamp = Date.now();
      }
    }
    function onTrackTitleChanged() {
      root.playbackStamp = Date.now();
      root.syncedPositionMs = -1;
      if (root.playing) root.pollMprisPosition();
    }
  }
  onActivePlayerChanged: {
    root.playbackStamp = Date.now();
    root.syncedPositionMs = -1;
  }

  // Extrapolated playback clock the overlay renders against (ms).
  function lyricsClock() {
    if (root.syncedPositionMs >= 0) {
      if (!root.playing) return root.syncedPositionMs;
      const spos = root.syncedPositionMs + Math.max(0, Date.now() - root.syncedStamp);
      return root.durationMs > 0 ? Math.min(spos, root.durationMs) : spos;
    }
    const base = root.playbackPositionMs;
    if (!root.playing) return base;
    const pos = base + Math.max(0, Date.now() - root.playbackStamp);
    return root.durationMs > 0 ? Math.min(pos, root.durationMs) : pos;
  }

  // A/B slots for the album-art crossfade.
  property string artA: ""
  property string artB: ""
  onArtUrlChanged: {
    const next = artUrl;
    if (next === "" || next === artB)
      return;
    if (artB === "")
      artA = next;
    else
      artA = artB;
    artB = next;
  }

  // ---- animation clock (port of D3D11DiffuseRenderer.Render) ----
  property real scaledTime: 0
  property real speed: speedMin
  property real currentBeat: 0
  property real currentBeatGlow: 0
  property real bpm: 0
  property real bpmConfidence: 0
  property real audioBpm: 0
  property real audioBpmConf: 0
  property real onlineBpm: 0
  property string onlineBpmSource: ""
  property string bpmSourceUsed: ""
  property real beatPhase: 0

  function resolveBpm() {
    let nextBpm = 0;
    let nextConf = 0;
    let nextSrc = "";
    if (root.beatReactivity && root.playing) {
      if (root.bpmSource === "audio") {
        nextBpm = root.audioBpm;
        nextConf = root.audioBpmConf;
        nextSrc = nextBpm > 20 ? "Audio" : "";
      } else if (root.bpmSource === "online") {
        if (root.onlineBpm > 20) {
          nextBpm = root.onlineBpm;
          nextConf = 0.9;
          nextSrc = root.onlineBpmSource;
        }
      } else {
        if (root.onlineBpm > 20) {
          nextBpm = root.onlineBpm;
          nextConf = 0.9;
          nextSrc = root.onlineBpmSource;
        } else if (root.audioBpmConf >= 0.25 && root.audioBpm > 20) {
          nextBpm = root.audioBpm;
          nextConf = root.audioBpmConf;
          nextSrc = "Audio";
        }
      }
    }
    root.bpm = nextBpm;
    root.bpmConfidence = nextConf;
    root.bpmSourceUsed = nextSrc;
    if (nextBpm <= 20) root.beatPhase = 0;
  }

  function tick(dt) {
    const target = root.playing ? root.speedMax : root.speedMin;
    let pulseTarget = 0;
    let glowTarget = 0;
    let speedBonus = 0;

    // Tempo-matched pulse: the phase advances at the detected BPM and the
    // envelope swells smoothly over the beat, then relaxes (Diffuse 1.4.0).
    if (root.playing && root.bpm > 20 && root.bpmConfidence >= 0.25
        && root.beatStrength > 0.001) {
      root.beatPhase = (root.beatPhase + dt * (root.bpm / 60)) % 1;
      const attackFrac = 0.18;
      let envelope;
      if (root.beatPhase < attackFrac) {
        const u = root.beatPhase / attackFrac;
        envelope = u * u * (3 - 2 * u);
      } else {
        const u = (root.beatPhase - attackFrac) / (1 - attackFrac);
        envelope = Math.pow(0.5 + 0.5 * Math.cos(Math.PI * u), 1.35);
      }
      pulseTarget = envelope * root.beatStrength * 0.34;
      glowTarget = envelope * root.beatStrength * 0.14;
      speedBonus = envelope * root.beatStrength * 0.65;
    }

    root.scaledTime = (root.scaledTime + dt * root.speed) % 10000;
    const speedAlpha = 1 - Math.pow(1 - 0.06, dt * 60);
    const beatAlpha = Math.min(1, Math.max(0.14, 1 - Math.pow(1 - 0.24, dt * 60)));
    root.speed += (target + speedBonus - root.speed) * speedAlpha;
    root.currentBeat += (pulseTarget - root.currentBeat) * beatAlpha;
    root.currentBeatGlow += (glowTarget - root.currentBeatGlow) * beatAlpha;
  }

  // ---- visibility ----
  property bool fullscreenWindow: false
  property string compositor: ""

  readonly property bool active: wallpaperEnabled && artB !== ""
      && (playing || showWhenPaused)
      && !(pauseOnFullscreen && fullscreenWindow)

  Process {
    id: compositorProbe
    command: ["sh", "-c",
      "command -v niri >/dev/null && echo niri || { command -v hyprctl >/dev/null && echo hyprland; } || true"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: root.compositor = text.trim()
    }
  }
  readonly property bool canDetectFullscreen: compositor === "niri" || compositor === "hyprland"

  // Fullscreen polling only matters while the wallpaper is on screen.
  Timer {
    interval: 2000
    running: root.pauseOnFullscreen && root.canDetectFullscreen && root.wallpaperEnabled
        && root.artB !== "" && (root.playing || root.showWhenPaused)
    repeat: true
    triggeredOnStart: true
    onTriggered: fullscreenProbe.running = true
  }
  Process {
    id: fullscreenProbe
    command: root.compositor === "hyprland"
        ? ["hyprctl", "activewindow", "-j"]
        : ["niri", "msg", "-j", "focused-window"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const win = JSON.parse(text);
          if (root.compositor === "hyprland") {
            root.fullscreenWindow = (win.fullscreen ?? 0) >= 1;
            return;
          }
          const size = win.window_size;
          if (!size) { root.fullscreenWindow = false; return; }
          root.fullscreenWindow = Quickshell.screens.some(s =>
              size[0] >= Math.round(s.width) - 1 && size[1] >= Math.round(s.height) - 1);
        } catch (e) {
          root.fullscreenWindow = false;
        }
      }
    }
  }

  // Resolve helper scripts relative to this file so the module works both as a
  // standalone shell and embedded in another config (shellDir then points at
  // the embedding config, not this module).
  function scriptPath(rel) {
    return decodeURIComponent(String(Qt.resolvedUrl(rel)).replace("file://", ""));
  }

  // ---- live beat detection ----
  Process {
    id: beats
    command: ["python3", root.scriptPath("audio/beat.py")]
    running: root.beatReactivity && root.active && root.playing && root.bpmSource !== "online"
    onRunningChanged: if (!running) {
      root.audioBpm = 0;
      root.audioBpmConf = 0;
      root.resolveBpm();
    }
    stdout: SplitParser {
      onRead: line => {
        try {
          const data = JSON.parse(line);
          if (typeof data.bpm === "number") root.audioBpm = data.bpm;
          if (typeof data.confidence === "number")
            root.audioBpmConf = Math.max(0, Math.min(1, data.confidence));
          root.resolveBpm();
        } catch (e) { /* ignore non-JSON diagnostics */ }
      }
    }
  }

  readonly property string bpmTrackKey: title + "|" + artist + "|" + lyricsSource
  function fetchOnlineBpm() {
    if (!root.beatReactivity || !root.playing || root.bpmSource === "audio" || root.title === "") {
      root.onlineBpm = 0;
      root.onlineBpmSource = "";
      root.resolveBpm();
      return;
    }
    onlineBpmLookup.exec([
      "python3", root.scriptPath("audio/online_bpm.py"),
      "--title", root.title,
      "--artist", root.artist,
      "--source", root.lyricsSource,
      "--track-key", root.bpmTrackKey
    ]);
  }
  Timer {
    id: bpmDebounce
    interval: 250
    onTriggered: root.fetchOnlineBpm()
  }
  onBpmTrackKeyChanged: {
    root.onlineBpm = 0;
    root.onlineBpmSource = "";
    root.resolveBpm();
    bpmDebounce.restart();
  }
  onBeatReactivityChanged: { bpmDebounce.restart(); resolveBpm(); saveTimer.restart(); }
  onBpmSourceChanged: { bpmDebounce.restart(); resolveBpm(); saveTimer.restart(); }
  onPlayingChanged: {
    root.playbackStamp = Date.now();
    if (root.playing) bpmDebounce.restart();
    else resolveBpm();
  }
  Process {
    id: onlineBpmLookup
    command: []
    stdout: StdioCollector {
      onStreamFinished: {
        let data;
        try { data = JSON.parse(text); }
        catch (e) { return; }
        const key = data.trackKey || "";
        if (key !== "" && key !== root.bpmTrackKey) return;
        root.onlineBpm = typeof data.bpm === "number" ? data.bpm : 0;
        root.onlineBpmSource = data.source || "";
        root.resolveBpm();
      }
    }
  }

  // ---- wallpaper lyrics ----
  property var lyricsLines: []
  property bool lyricsSynced: false
  property bool lyricsWordTiming: false
  property bool lyricsDuet: false
  property string lyricsProviderUsed: ""
  readonly property string lyricsTrackKey: title + "|" + artist + "|" + album + "|" + lyricsSource

  function clearLyrics() {
    lyricsLines = [];
    lyricsSynced = false;
    lyricsWordTiming = false;
    lyricsDuet = false;
    lyricsProviderUsed = "";
  }

  function fetchLyrics() {
    if (!root.lyricsEnabled || root.title === "") {
      root.clearLyrics();
      return;
    }
    lyricsFetch.exec([
      "python3", root.scriptPath("lyrics/fetch.py"),
      "--title", root.title,
      "--artist", root.artist,
      "--album", root.album,
      "--duration", String(Math.round(root.durationMs)),
      "--provider", root.lyricsProvider,
      "--source", root.lyricsSource,
      "--track-key", root.lyricsTrackKey
    ]);
  }

  // Debounce track changes so quick skips don't spam the providers.
  Timer {
    id: lyricsDebounce
    interval: 350
    onTriggered: root.fetchLyrics()
  }
  onLyricsTrackKeyChanged: if (root.lyricsEnabled) lyricsDebounce.restart()
  onLyricsProviderChanged: {
    if (root.lyricsEnabled) lyricsDebounce.restart();
    saveTimer.restart();
  }
  onLyricsEnabledChanged: {
    if (root.lyricsEnabled) lyricsDebounce.restart();
    else { lyricsFetch.running = false; root.clearLyrics(); }
    saveTimer.restart();
  }

  Process {
    id: lyricsFetch
    command: []
    stdout: StdioCollector {
      onStreamFinished: {
        let data;
        try { data = JSON.parse(text); }
        catch (e) { return; }
        // Ignore results that arrived after the track already moved on.
        const key = data.trackKey || "";
        if (key !== "" && key !== root.lyricsTrackKey) return;
        root.lyricsLines = Array.isArray(data.lines) ? data.lines : [];
        root.lyricsSynced = !!data.synced;
        root.lyricsWordTiming = !!data.wordTiming;
        root.lyricsDuet = !!data.duet;
        root.lyricsProviderUsed = data.provider || "";
      }
    }
  }

  // ---- settings persistence ----
  property bool _applying: false
  readonly property url settingsPath: StandardPaths.writableLocation(StandardPaths.ConfigLocation)
      + "/diffuse/config.json"

  function settingsObject() {
    return {
      enabled: root.wallpaperEnabled,
      showWhenPaused: root.showWhenPaused,
      postProcessing: root.postProcessing,
      noiseScale: root.noiseScale,
      speedMin: root.speedMin,
      speedMax: root.speedMax,
      brightness: root.brightness,
      saturation: root.saturation,
      opacity: root.wallpaperOpacity,
      fps: root.fps,
      beatReactivity: root.beatReactivity,
      beatStrength: root.beatStrength,
      bpmSource: root.bpmSource,
      pauseOnFullscreen: root.pauseOnFullscreen,
      renderScale: root.renderScale,
      performanceMode: root.performanceMode,
      grainAmount: root.grainAmount,
      grainSize: root.grainSize,
      grainAnimated: root.grainAnimated,
      background: root.background,
      backgroundColor: root.backgroundColor,
      lyricsProvider: root.lyricsProvider,
      lyricsEnabled: root.lyricsEnabled,
      lyricsSize: root.lyricsSize,
      lyricsPosition: root.lyricsPosition,
      lyricsOpacity: root.lyricsOpacity,
      lyricsContextLines: root.lyricsContextLines,
      lyricsAlignment: root.lyricsAlignment,
      lyricsMatchPalette: root.lyricsMatchPalette,
      lyricsWordSweep: root.lyricsWordSweep,
      lyricsShadow: root.lyricsShadow,
      lyricsWeight: root.lyricsWeight,
      lyricsFont: root.lyricsFont,
      lyricsUseSystemFont: root.lyricsUseSystemFont,
      lyricsGlow: root.lyricsGlow,
      lyricsBlur: root.lyricsBlur,
      lyricsOffsetMs: root.lyricsOffsetMs,
      lyricsHideWhenPaused: root.lyricsHideWhenPaused
    };
  }

  function applySettings(data) {
    if (!data || typeof data !== "object") return;
    _applying = true;
    if (typeof data.enabled === "boolean") wallpaperEnabled = data.enabled;
    if (typeof data.showWhenPaused === "boolean") showWhenPaused = data.showWhenPaused;
    if (["blur", "glass", "none"].includes(data.postProcessing)) postProcessing = data.postProcessing;
    if (typeof data.noiseScale === "number") noiseScale = Math.max(0.05, Math.min(2.5, data.noiseScale));
    if (typeof data.speedMin === "number") speedMin = Math.max(0, Math.min(2, data.speedMin));
    if (typeof data.speedMax === "number") speedMax = Math.max(speedMin, Math.min(3, data.speedMax));
    if (typeof data.brightness === "number") brightness = Math.max(-1, Math.min(1, data.brightness));
    if (typeof data.saturation === "number") saturation = Math.max(0, Math.min(2, data.saturation));
    if (typeof data.opacity === "number") wallpaperOpacity = Math.max(0.1, Math.min(1, data.opacity));
    if (typeof data.fps === "number") fps = Math.max(10, Math.min(240, data.fps));
    if (typeof data.beatReactivity === "boolean") beatReactivity = data.beatReactivity;
    if (typeof data.beatStrength === "number") beatStrength = Math.max(0, Math.min(2, data.beatStrength));
    if (["auto", "audio", "online"].includes(data.bpmSource)) bpmSource = data.bpmSource;
    if (typeof data.pauseOnFullscreen === "boolean") pauseOnFullscreen = data.pauseOnFullscreen;
    if (typeof data.renderScale === "number") renderScale = Math.max(0.25, Math.min(1, data.renderScale));
    if (typeof data.performanceMode === "boolean") performanceMode = data.performanceMode;
    if (typeof data.grainAmount === "number") grainAmount = Math.max(0, Math.min(1, data.grainAmount));
    if (typeof data.grainSize === "number") grainSize = Math.max(1, Math.min(4, data.grainSize));
    if (typeof data.grainAnimated === "boolean") grainAnimated = data.grainAnimated;
    if (typeof data.background === "string") background = data.background;
    if (typeof data.backgroundColor === "string") backgroundColor = data.backgroundColor;
    if (["cider", "lyricsplus", "lrclib", "netease", "qqmusic"].includes(data.lyricsProvider)) lyricsProvider = data.lyricsProvider;
    if (typeof data.lyricsEnabled === "boolean") lyricsEnabled = data.lyricsEnabled;
    if (typeof data.lyricsSize === "number") lyricsSize = Math.max(14, Math.min(40, data.lyricsSize));
    if (typeof data.lyricsPosition === "number") lyricsPosition = Math.max(0.1, Math.min(0.9, data.lyricsPosition));
    if (typeof data.lyricsOpacity === "number") lyricsOpacity = Math.max(0.2, Math.min(1, data.lyricsOpacity));
    if (typeof data.lyricsContextLines === "number") lyricsContextLines = Math.max(0, Math.min(2, Math.round(data.lyricsContextLines)));
    if (["left", "center", "right"].includes(data.lyricsAlignment)) lyricsAlignment = data.lyricsAlignment;
    if (typeof data.lyricsMatchPalette === "boolean") lyricsMatchPalette = data.lyricsMatchPalette;
    if (typeof data.lyricsWordSweep === "boolean") lyricsWordSweep = data.lyricsWordSweep;
    if (typeof data.lyricsShadow === "boolean") lyricsShadow = data.lyricsShadow;
    if (["light", "regular", "semibold", "bold", "black"].includes(data.lyricsWeight)) lyricsWeight = data.lyricsWeight;
    if (typeof data.lyricsFont === "string") lyricsFont = data.lyricsFont.trim();
    if (typeof data.lyricsUseSystemFont === "boolean") lyricsUseSystemFont = data.lyricsUseSystemFont;
    if (typeof data.lyricsGlow === "number") lyricsGlow = Math.max(0, Math.min(1, data.lyricsGlow));
    if (typeof data.lyricsBlur === "number") lyricsBlur = Math.max(0, Math.min(2, data.lyricsBlur));
    if (typeof data.lyricsOffsetMs === "number") lyricsOffsetMs = Math.max(-3000, Math.min(3000, Math.round(data.lyricsOffsetMs)));
    if (typeof data.lyricsHideWhenPaused === "boolean") lyricsHideWhenPaused = data.lyricsHideWhenPaused;
    // New art may have been waiting for settings to arrive.
    if (artUrl !== "" && artB === "") { artA = artUrl; artB = artUrl; }
    _applying = false;
  }

  function save() {
    if (_applying) return;
    settingsFile.setText(JSON.stringify(settingsObject(), null, 2) + "\n");
  }

  FileView {
    id: settingsFile
    path: root.settingsPath
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try { root.applySettings(JSON.parse(text())); }
      catch (e) { console.warn("diffuse: bad settings:", e); }
    }
  }

  onPostProcessingChanged: saveTimer.restart()
  onNoiseScaleChanged: saveTimer.restart()
  onSpeedMinChanged: saveTimer.restart()
  onSpeedMaxChanged: saveTimer.restart()
  onBrightnessChanged: saveTimer.restart()
  onSaturationChanged: saveTimer.restart()
  onWallpaperOpacityChanged: saveTimer.restart()
  onFpsChanged: saveTimer.restart()
  onBeatStrengthChanged: saveTimer.restart()
  onPauseOnFullscreenChanged: saveTimer.restart()
  onRenderScaleChanged: saveTimer.restart()
  onPerformanceModeChanged: saveTimer.restart()
  onWallpaperEnabledChanged: saveTimer.restart()
  onShowWhenPausedChanged: saveTimer.restart()
  onBackgroundChanged: saveTimer.restart()
  onBackgroundColorChanged: saveTimer.restart()
  onLyricsSizeChanged: saveTimer.restart()
  onLyricsPositionChanged: saveTimer.restart()
  onLyricsOpacityChanged: saveTimer.restart()
  onLyricsContextLinesChanged: saveTimer.restart()
  onLyricsAlignmentChanged: saveTimer.restart()
  onLyricsMatchPaletteChanged: saveTimer.restart()
  onLyricsWordSweepChanged: saveTimer.restart()
  onLyricsShadowChanged: saveTimer.restart()
  onLyricsWeightChanged: saveTimer.restart()
  onLyricsFontChanged: saveTimer.restart()
  onLyricsUseSystemFontChanged: saveTimer.restart()
  onLyricsGlowChanged: saveTimer.restart()
  onLyricsBlurChanged: saveTimer.restart()
  onLyricsOffsetMsChanged: saveTimer.restart()
  onLyricsHideWhenPausedChanged: saveTimer.restart()
  Timer {
    id: saveTimer
    interval: 400
    onTriggered: root.save()
  }

  // Keep A/B in sync when a track arrives before settings finished loading.
  Component.onCompleted: if (artUrl !== "") { artA = artUrl; artB = artUrl; }

  IpcHandler {
    target: "diffuse"
    function toggle(): bool {
      root.wallpaperEnabled = !root.wallpaperEnabled;
      return root.wallpaperEnabled;
    }
    function enable(): bool { root.wallpaperEnabled = true; return true; }
    function disable(): bool { root.wallpaperEnabled = false; return false; }
    function mode(name: string): string {
      if (["blur", "glass", "none"].includes(name)) root.postProcessing = name;
      return root.postProcessing;
    }
    function opacity(value: string): string {
      const v = parseFloat(value);
      if (!isNaN(v))
        root.wallpaperOpacity = Math.max(0.1, Math.min(1, v));
      return String(root.wallpaperOpacity);
    }
    function status(): string {
      return JSON.stringify({
        enabled: root.wallpaperEnabled,
        active: root.active,
        playing: root.playing,
        title: root.title,
        artist: root.artist,
        art: root.artUrl,
        postProcessing: root.postProcessing,
        fps: root.fps,
        renderScale: root.renderScale,
        opacity: root.wallpaperOpacity,
        bpm: Math.round(root.bpm * 10) / 10,
        bpmConfidence: Math.round(root.bpmConfidence * 100) / 100,
        bpmSource: root.bpmSource,
        bpmSourceUsed: root.bpmSourceUsed,
        lyricsEnabled: root.lyricsEnabled,
        lyricsProvider: root.lyricsProvider,
        lyricsProviderUsed: root.lyricsProviderUsed,
        lyricsSynced: root.lyricsSynced,
        lyricsWordTiming: root.lyricsWordTiming,
        lyricsDuet: root.lyricsDuet,
        lyricsLines: root.lyricsLines.length
      });
    }
    function lyrics(value: string): bool {
      root.lyricsEnabled = ["on", "true", "1"].includes(String(value).toLowerCase());
      return root.lyricsEnabled;
    }
  }

  function clean(value) {
    return String(value || "").replace(/[\r\n]+/g, " ").trim();
  }
}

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
  property bool pauseOnFullscreen: true
  property real renderScale: 0.5
  property bool performanceMode: true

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
  readonly property bool playing: activePlayer?.isPlaying ?? false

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
  property real beatPulse: 0
  property real currentBeat: 0

  function tick(dt) {
    const target = root.playing ? root.speedMax : root.speedMin;
    const speedBonus = root.beatPulse * root.beatStrength * 0.45;
    const speedAlpha = 1 - Math.pow(1 - 0.025, dt * 60);
    root.speed += (target + speedBonus - root.speed) * speedAlpha;
    root.scaledTime = (root.scaledTime + dt * root.speed) % 10000;

    root.beatPulse *= Math.exp(-dt * 5.2);
    const beatTarget = root.beatPulse * root.beatStrength * 1.65;
    const beatAlpha = Math.min(1, Math.max(0.18, 1 - Math.pow(1 - 0.38, dt * 60)));
    root.currentBeat += (beatTarget - root.currentBeat) * beatAlpha;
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

  // ---- live beat detection ----
  Process {
    id: beats
    command: ["python3", Quickshell.shellDir + "/audio/beat.py"]
    running: root.beatReactivity && root.active && root.playing
    stdout: SplitParser {
      onRead: line => {
        const value = parseFloat(line);
        if (!isNaN(value))
          root.beatPulse = Math.max(root.beatPulse, Math.min(1, value));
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
      pauseOnFullscreen: root.pauseOnFullscreen,
      renderScale: root.renderScale,
      performanceMode: root.performanceMode,
      background: root.background,
      backgroundColor: root.backgroundColor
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
    if (typeof data.pauseOnFullscreen === "boolean") pauseOnFullscreen = data.pauseOnFullscreen;
    if (typeof data.renderScale === "number") renderScale = Math.max(0.25, Math.min(1, data.renderScale));
    if (typeof data.performanceMode === "boolean") performanceMode = data.performanceMode;
    if (typeof data.background === "string") background = data.background;
    if (typeof data.backgroundColor === "string") backgroundColor = data.backgroundColor;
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
  onBeatReactivityChanged: saveTimer.restart()
  onBeatStrengthChanged: saveTimer.restart()
  onPauseOnFullscreenChanged: saveTimer.restart()
  onRenderScaleChanged: saveTimer.restart()
  onPerformanceModeChanged: saveTimer.restart()
  onWallpaperEnabledChanged: saveTimer.restart()
  onShowWhenPausedChanged: saveTimer.restart()
  onBackgroundChanged: saveTimer.restart()
  onBackgroundColorChanged: saveTimer.restart()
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
        beat: Math.round(root.beatPulse * 100) / 100
      });
    }
  }

  function clean(value) {
    return String(value || "").replace(/[\r\n]+/g, " ").trim();
  }
}

import QtQuick
import Quickshell
import "lyrics" as LyricsImpl

// Diffuse 1.4.0 wallpaper lyrics overlay: active + context lines, word-by-word
// sweep, Apple Music duet sides, held/sung glow, waiting dots for long intros
// and instrumental breaks, and optional album-palette tint.
Item {
  id: root
  required property var controller
  clip: true

  readonly property var lines: controller.lyricsLines
  readonly property int lineCount: lines ? lines.length : 0
  // Duet sides only apply when the lyrics are centred. With a left/right
  // alignment every line stays on the chosen side of the screen; splitting
  // there would strand the second voice on the opposite edge.
  readonly property bool duet: controller.lyricsDuet
      && controller.lyricsAlignment === "center"
  readonly property bool sweeping: controller.lyricsWordTiming && controller.lyricsWordSweep

  readonly property real textPx: Math.max(10, controller.lyricsSize * 2
      * Math.min(width, height) / 1080)
  readonly property real margin: Math.max(textPx, width * 0.05)
  readonly property real gap: textPx * 0.45
  readonly property real vpos: Math.max(0.05, Math.min(0.95, controller.lyricsPosition))

  property real visibility: 0
  property color tint: "#ffffff"
  // Readability: the rendered backdrop under the lyrics is sampled so the tint
  // can fit light or dark text to a bright/dark wallpaper. `baseTint` is the
  // palette result; `tint` is its contrast-fitted form.
  property Item backdrop: null
  property color baseTint: "#ffffff"
  property string tintKey: ""
  property real backdropLum: -1
  property bool darkText: false
  property rect sampleRegion: Qt.rect(0, 0, 1, 1)
  property var pendingGrab: null
  property int paletteSerial: 0
  property real dotsY: 0
  property real dotsLevel: 0
  property real dotsFrom: 0
  property real dotsTo: 0
  property int dotsAfter: -2147483648
  property double lastFrame: 0

  property var anims: ({})
  property var targets: ({})
  property int activeIndex: -1
  property int anchorIndex: -1
  property var activeSet: ({})

  // ---- visibility ----
  readonly property bool wanted: controller.active && controller.lyricsEnabled
      && lineCount > 0 && !(controller.lyricsHideWhenPaused && !controller.playing)

  opacity: visibility * Math.min(1, controller.lyricsOpacity)
  visible: visibility > 0.001
  Behavior on tint { ColorAnimation { duration: 450; easing.type: Easing.InOutQuad } }

  Timer {
    interval: 16
    repeat: true
    running: root.wanted || root.visibility > 0.001
    triggeredOnStart: true
    onTriggered: root.step()
  }

  onLineCountChanged: root.resetLines()
  onWantedChanged: if (!root.wanted) root.activeSet = ({});

  Connections {
    target: root.controller
    function onLyricsLinesChanged() { root.resetLines(); }
  }

  function resetLines() {
    root.anims = ({});
    root.targets = ({});
    root.anchorIndex = -1;
    root.activeIndex = -1;
    root.activeSet = ({});
  }

  function lineEnd(line) {
    return Math.max(line.end || 0, line.bgEnd || 0);
  }

  function inGap(index, position) {
    const line = root.lines[index];
    const end = root.lineEnd(line);
    if (end <= line.t) return false;
    const next = index + 1 < root.lineCount ? root.lines[index + 1].t : 1e15;
    return position > end + 2500 && next - position > 2000;
  }

  function hAlignFor(index) {
    if (!root.duet) return root.controller.lyricsAlignment;
    const primary = root.controller.lyricsAlignment === "right" ? "right" : "left";
    const secondary = primary === "right" ? "left" : "right";
    return (root.lines[index].side === 1) ? secondary : primary;
  }

  function sweepCharsFor(words, position) {
    if (!root.sweeping || !words || words.length === 0) return -1;
    let swept = words[0].so || 0;
    for (let i = 0; i < words.length; i++) {
      const w = words[i];
      if (position >= w.e) {
        swept = w.eo;
      } else if (position >= w.s) {
        const span = Math.max(1, w.e - w.s);
        // Front-load the fill: long words would otherwise creep in linearly and
        // read as a delayed highlight at the start of a line.
        const p = Math.max(0, Math.min(1, (position - w.s) / span));
        return w.so + (w.eo - w.so) * Math.pow(p, 0.72);
      } else {
        break;
      }
    }
    return swept;
  }

  function animFor(index) {
    let a = root.anims[index];
    if (!a) {
      const d = root.delegateAt(index);
      const startY = d ? d.y : height * vpos;
      a = { y: startY, scale: 0.94, alpha: 0, blur: 0, glow: 0, delay: 0 };
      root.anims[index] = a;
    }
    return a;
  }

  function delegateAt(index) {
    return linesRepeater.itemAt(index);
  }

  function step() {
    const now = Date.now();
    const dt = root.lastFrame === 0 ? 0.016
        : Math.min(0.1, (now - root.lastFrame) / 1000);
    root.lastFrame = now;

    // visibility fade (~0.12 per frame)
    const visRate = 1 - Math.pow(1 - 0.12, dt * 60);
    root.visibility += ((root.wanted ? 1 : 0) - root.visibility) * visRate;
    if (!root.wanted && root.visibility < 0.01) { root.visibility = 0; return; }

    if (root.lineCount === 0) return;

    const n = root.lineCount;
    let position = root.controller.lyricsClock() + root.controller.lyricsOffsetMs;
    if (root.controller.playing) position += 400;

    // active = newest line whose timestamp has passed
    let active = -1;
    for (let i = n - 1; i >= 0; i--) {
      if (root.lines[i].t <= position) { active = i; break; }
    }

    const set = ({});
    if (active >= 0 && !root.inGap(active, position)) set[active] = true;
    for (let i = active - 1; i >= 0 && i >= active - 3; i--) {
      const end = root.lineEnd(root.lines[i]);
      if (end > root.lines[i].t && position < end) set[i] = true;
    }
    let anchor = Math.max(0, active);

    // waiting dots
    let dotsAfter = null, dotsFrom = 0, dotsTo = 0;
    if (active < 0) {
      if (root.lines[0].t >= 3000) { dotsAfter = -1; dotsTo = root.lines[0].t; }
    } else if (active + 1 < n) {
      let end = 0;
      for (let i = active; i >= 0 && i >= active - 3; i--)
        end = Math.max(end, root.lineEnd(root.lines[i]));
      const next = root.lines[active + 1].t;
      if (end > root.lines[active].t && next - end >= 7000 && position >= end + 400) {
        dotsAfter = active;
        dotsFrom = end + 400;
        dotsTo = next;
      }
    }
    if (dotsAfter !== null) {
      for (const k in set) delete set[k];
      anchor = dotsAfter + 1;
    }
    if (anchor >= n) anchor = n - 1;

    root.activeIndex = active;
    root.activeSet = set;

    const anchorChanged = anchor !== root.anchorIndex;
    root.anchorIndex = anchor;

    // ---- column geometry ----
    let columnWidth = Math.min(width - 2 * margin, textPx * 30);
    if (!root.duet && (root.controller.lyricsAlignment === "left"
        || root.controller.lyricsAlignment === "right")) {
      columnWidth = Math.min(columnWidth, width * 0.5);
    }
    columnWidth = Math.max(1, columnWidth);
    const columnLeft = (width - columnWidth) / 2;

    const context = Math.max(0, Math.min(2, root.controller.lyricsContextLines));
    const first = Math.max(0, anchor - context - 1);
    const last = Math.min(n - 1, Math.max(anchor + context + 1, active + 1));

    // line heights (fall back before the first layout pass)
    function h(i) {
      const d = root.delegateAt(i);
      return d && d.implicitHeight > 1 ? d.implicitHeight : textPx * 1.2;
    }

    const dotsH = textPx * 1.25;
    let anchorTop, dotsTop = 0;
    if (dotsAfter !== null) {
      dotsTop = height * root.vpos - dotsH / 2;
      anchorTop = dotsTop + dotsH + root.gap;
    } else {
      anchorTop = height * root.vpos - h(anchor) / 2;
    }

    const tops = ({});
    tops[anchor] = anchorTop;
    // While the dots hold the active slot, stack earlier lines above the dots
    // (not above the upcoming line), so they never share the dots' row.
    let cursor = dotsAfter !== null ? dotsTop : anchorTop;
    for (let i = anchor - 1; i >= first; i--) {
      cursor -= root.gap + h(i);
      tops[i] = cursor;
    }
    cursor = anchorTop + h(anchor);
    for (let i = anchor + 1; i <= last; i++) {
      tops[i] = cursor + root.gap;
      cursor += root.gap + h(i);
    }

    // ---- dots state ----
    const dotsShowing = dotsAfter !== null;
    if (dotsShowing) {
      if (root.dotsAfter !== dotsAfter) { root.dotsY = dotsTop; root.dotsAfter = dotsAfter; }
      root.dotsFrom = dotsFrom;
      root.dotsTo = dotsTo;
    }
    const dotRate = 1 - Math.pow(1 - 0.12, dt * 60);
    root.dotsLevel += ((dotsShowing ? 1 : 0) - root.dotsLevel) * dotRate;
    if (root.dotsLevel < 0.01) root.dotsLevel = 0;
    if (dotsShowing) root.dotsY += (dotsTop - root.dotsY) * Math.min(1, dt * 14);

    // ---- per-line animation ----
    const fadeRate = 1 - Math.pow(1 - 0.09, dt * 60);
    // Lines taking focus should snap in and sharpen quickly; outgoing lines
    // keep the gentle fade so transitions still feel soft.
    const focusRate = 1 - Math.pow(1 - 0.35, dt * 60);
    const snapRate = 1 - Math.pow(0.5, dt * 60);
    const moveRate = 1 - Math.exp(-14 * dt);
    const scaleRate = 1 - Math.exp(-12 * dt);

    for (let i = first; i <= last; i++) {
      const d = root.delegateAt(i);
      if (!d) continue;
      const a = root.animFor(i);
      const distance = Math.abs(i - anchor);
      const isActive = !!set[i];

      if (anchorChanged) a.delay = Math.max(0, i - anchor) * 0.05;
      if (a.delay > 0) a.delay -= dt;
      const targetY = tops[i] !== undefined ? tops[i] : anchorTop;
      if (a.delay <= 0) a.y += (targetY - a.y) * moveRate;
      a.scale += ((isActive ? 1 : 0.94) - a.scale) * scaleRate;

      let targetAlpha;
      if (isActive) targetAlpha = 1;
      else if (distance === 0) targetAlpha = 0.5;
      else if (distance <= context) targetAlpha = Math.max(0.2, 0.46 - 0.1 * (distance - 1));
      else targetAlpha = 0;
      // Apple Music–style focus: every non-active line is softly blurred, and
      // the blur grows with distance so previous/upcoming lines read as
      // increasingly out of focus. Units are px (mapped to blurMax in LyricsLine).
      // controller.lyricsBlur is the user-facing intensity multiplier (0–2).
      // The anchor line stays sharp even between sung lines (instrumental gaps),
      // where no line is "active".
      const blurScale = Math.max(0, Math.min(2,
          controller.lyricsBlur !== undefined ? controller.lyricsBlur : 1));
      const focused = isActive || i === anchor;
      const targetBlur = focused ? 0
          : textPx * blurScale * (distance <= 0 ? 0.18
              : 0.22 + 0.16 * Math.min(distance - 1, 2));
      const alphaRate = isActive && targetAlpha > a.alpha ? focusRate : fadeRate;
      a.alpha += (targetAlpha - a.alpha) * alphaRate;
      a.blur += (targetBlur - a.blur) * (targetBlur < a.blur ? snapRate : fadeRate);
      a.glow += ((isActive ? 1 : 0) - a.glow) * fadeRate;

      const line = root.lines[i];
      const align = root.hAlignFor(i);
      const wrapW = root.duet ? columnWidth * 0.8 : columnWidth;
      const x = align === "left" ? (root.duet ? columnLeft : root.margin)
          : align === "right"
              ? (root.duet ? columnLeft + columnWidth - wrapW : width - root.margin - wrapW)
              : columnLeft;

      d.x = x;
      d.width = wrapW;
      d.hAlign = align;
      d.y = a.y;
      d.scale = a.scale;
      d.transformOrigin = Item.Center;
      d.opacity = a.alpha * root.visibility;
      d.blur = a.blur;
      d.glow = isActive ? root.controller.lyricsGlow * a.glow * root.visibility : 0;
      d.tint = root.tint;
      d.fontPx = root.textPx;
      d.fontWeight = weightValue(root.controller.lyricsWeight);
      d.shadowEnabled = root.controller.lyricsShadow;
      d.text = line.text || "";
      d.bgText = line.bg || "";
      d.sweepChars = isActive ? root.sweepCharsFor(line.words, position) : -1;
      d.bgSweepChars = isActive ? root.sweepCharsFor(line.bgWords, position) : -1;
      d.visible = a.alpha > 0.005 || isActive;
    }

    // hide lines that fell out of the window
    for (let i = 0; i < n; i++) {
      if (i >= first && i <= last) continue;
      const a = root.anims[i];
      if (!a) continue;
      a.alpha += (0 - a.alpha) * fadeRate;
      if (a.alpha < 0.01) {
        a.alpha = 0;
        const d = root.delegateAt(i);
        if (d) d.visible = false;
      } else {
        const d = root.delegateAt(i);
        if (d) d.opacity = a.alpha * root.visibility;
      }
    }

    // Waiting dots follow the same alignment-aware column as the line they lead
    // into; columnLeft/columnWidth alone would pin them to the centred column.
    const dotsAlign = root.hAlignFor(anchor);
    const dotsWrapW = root.duet ? columnWidth * 0.8 : columnWidth;
    const dotsX = dotsAlign === "left" ? (root.duet ? columnLeft : root.margin)
        : dotsAlign === "right"
            ? (root.duet ? columnLeft + columnWidth - dotsWrapW : width - root.margin - dotsWrapW)
            : columnLeft;

    root.updateTint();
    root.updateDots(position, dt, dotsX, dotsWrapW, dotsAlign, dotsAfter, dotsFrom, dotsTo,
        dotsShowing, dotsH);
  }

  function weightValue(name) {
    return name === "light" ? 300
        : name === "semibold" ? 600
        : name === "black" ? 900
        : name === "regular" ? 400 : 700;
  }

  // ---- waiting dots ----
  function smoothStep(t) {
    t = Math.max(0, Math.min(1, t));
    return t * t * (3 - 2 * t);
  }

  function updateDots(position, dt, columnLeft, columnWidth, align, dotsAfter, from, to,
      showing, dotsH) {
    const visibleNow = root.dotsLevel > 0.01;
    for (let k = 0; k < 3; k++) {
      const dot = dotRepeater.itemAt(k);
      if (!dot) continue;
      dot.visible = visibleNow;
      if (!visibleNow) continue;
      const size = root.textPx * 0.6;
      const spacing = size * 0.55;
      const groupWidth = 3 * size + 2 * spacing;
      const originX = align === "left" ? columnLeft
          : align === "right" ? columnLeft + columnWidth
          : columnLeft + columnWidth / 2;
      const groupLeft = align === "left" ? columnLeft
          : align === "right" ? columnLeft + columnWidth - groupWidth
          : columnLeft + (columnWidth - groupWidth) / 2;

      const span = Math.max(1, to - from);
      const exitMs = 650;
      const progress = smoothStep(Math.max(0, Math.min(1, (position - from) / Math.max(1, span - exitMs))));
      const breathe = 1 + 0.07 * Math.sin(position / 1000 * Math.PI * 2 / 2.4);
      const exitT = Math.max(0, Math.min(1, (position - (to - exitMs)) / exitMs));
      const exitScale = exitT < 0.35 ? 1 + 0.18 * smoothStep(exitT / 0.35)
          : 1.18 * (1 - smoothStep((exitT - 0.35) / 0.65));
      const groupScale = breathe * exitScale * (0.6 + 0.4 * root.dotsLevel);
      const groupAlpha = root.dotsLevel * (1 - smoothStep(Math.max(0, exitT - 0.5) / 0.5));
      const fill = smoothStep(Math.max(0, Math.min(1, progress * 3 - k)));
      const alpha = (0.28 + 0.72 * fill) * groupAlpha;
      const drawSize = size * groupScale;
      let cx = groupLeft + size / 2 + k * (size + spacing);
      cx = originX + (cx - originX) * groupScale;
      const cy = root.dotsY + dotsH / 2;
      dot.x = cx - drawSize / 2;
      dot.y = cy - drawSize / 2;
      dot.width = drawSize;
      dot.height = drawSize;
      dot.radius = drawSize / 2;
      dot.opacity = alpha * root.visibility;
      dot.color = root.tint;
    }
  }

  Repeater {
    id: linesRepeater
    model: root.lines
    delegate: LyricsImpl.LyricsLine {
      visible: false
    }
  }

  Repeater {
    id: dotRepeater
    model: 3
    delegate: Rectangle {
      visible: false
      antialiasing: true
    }
  }

  // ---- adaptive contrast (backdrop sampling) ----
  // Grab the rendered backdrop at low resolution while lyrics are showing,
  // measure the luminance under the text column, and fit the tint for light or
  // dark text. Hysteresis keeps the animated background from flickering it.
  Timer {
    id: contrastTimer
    interval: 1500
    repeat: true
    triggeredOnStart: true
    running: root.visible && root.wanted && root.backdrop !== null
    onTriggered: root.sampleBackdrop()
  }

  Image {
    id: lumImage
    visible: false
    asynchronous: false
    cache: false
    onStatusChanged: if (status === Image.Ready) lumCanvas.requestPaint()
  }

  Canvas {
    id: lumCanvas
    width: 64
    height: 36
    visible: false

    onPaint: {
      const ctx = getContext("2d");
      ctx.clearRect(0, 0, width, height);
      if (lumImage.status !== Image.Ready) return;
      try { ctx.drawImage(lumImage, 0, 0, width, height); } catch (e) { return; }
      let data;
      try { data = ctx.getImageData(0, 0, width, height).data; } catch (e) { return; }
      const reg = root.sampleRegion;
      const x0 = Math.max(0, Math.floor(reg.x * width));
      const x1 = Math.min(width, Math.ceil((reg.x + reg.width) * width));
      const y0 = Math.max(0, Math.floor(reg.y * height));
      const y1 = Math.min(height, Math.ceil((reg.y + reg.height) * height));
      const fallback = Qt.color(root.controller.backgroundColor || "#000000");
      const lum = [];
      for (let yy = y0; yy < y1; yy++) {
        for (let xx = x0; xx < x1; xx++) {
          const i = (yy * width + xx) * 4;
          if (data[i + 3] < 128) { lum.push(root.colorLum(fallback)); continue; }
          lum.push(0.2126 * root.srgbToLinear(data[i] / 255)
              + 0.7152 * root.srgbToLinear(data[i + 1] / 255)
              + 0.0722 * root.srgbToLinear(data[i + 2] / 255));
        }
      }
      if (lum.length === 0) return;
      lum.sort((p, q) => p - q);
      // Biased to the brighter end of the band: that is what light text has to
      // survive, and a smooth wallpaper makes the mean too forgiving.
      root.applyBackdropLuminance(lum[Math.floor((lum.length - 1) * 0.75)]);
    }
  }

  function sampleBackdrop() {
    if (!root.backdrop || width <= 0 || height <= 0) return;
    const w = width, h = height;
    let columnWidth = Math.min(w - 2 * root.margin, root.textPx * 30);
    if (!root.duet && (root.controller.lyricsAlignment === "left"
        || root.controller.lyricsAlignment === "right")) {
      columnWidth = Math.min(columnWidth, w * 0.5);
    }
    columnWidth = Math.max(1, columnWidth);
    const columnLeft = (w - columnWidth) / 2;
    const align = root.hAlignFor(root.anchorIndex >= 0 ? root.anchorIndex : 0);
    const wrapW = root.duet ? columnWidth * 0.8 : columnWidth;
    const x = align === "left" ? (root.duet ? columnLeft : root.margin)
        : align === "right"
            ? (root.duet ? columnLeft + columnWidth - wrapW : w - root.margin - wrapW)
            : columnLeft;
    const cy = h * root.vpos;
    const y0 = Math.max(0, cy - root.textPx * 2.4);
    const y1 = Math.min(h, cy + root.textPx * 3.6);
    const nx = Math.max(0, Math.min(1, x / w));
    const ny = Math.max(0, Math.min(1, y0 / h));
    root.sampleRegion = Qt.rect(nx, ny,
        Math.max(0.01, Math.min(1 - nx, Math.max(1, wrapW) / w)),
        Math.max(0.01, Math.min(1 - ny, (y1 - y0) / h)));
    root.backdrop.grabToImage(function(result) {
      root.pendingGrab = result;
      lumImage.source = result.url;
    }, Qt.size(64, 36));
  }

  function applyBackdropLuminance(raw) {
    root.backdropLum = root.backdropLum < 0 ? raw : root.backdropLum * 0.55 + raw * 0.45;
    if (!root.darkText && root.backdropLum > 0.32) root.darkText = true;
    else if (root.darkText && root.backdropLum < 0.20) root.darkText = false;
    root.applyTint();
  }

  function srgbToLinear(v) {
    return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  }

  function linearToSrgb(v) {
    return v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(v, 1 / 2.4) - 0.055;
  }

  function colorLum(c) {
    return 0.2126 * root.srgbToLinear(c.r)
        + 0.7152 * root.srgbToLinear(c.g)
        + 0.0722 * root.srgbToLinear(c.b);
  }

  // Keep the palette hue but move its luminance to the safe end of the range
  // (dark text on bright backdrops, light text on dark ones).
  function fitTint(base, dark) {
    const lum = root.colorLum(base);
    const target = dark ? 0.035 : 0.85;
    if (dark ? lum <= target : lum >= target) return base;
    const r = root.srgbToLinear(base.r), g = root.srgbToLinear(base.g), b = root.srgbToLinear(base.b);
    if (dark) {
      const k = target / Math.max(0.001, lum);
      return Qt.rgba(root.linearToSrgb(r * k), root.linearToSrgb(g * k),
          root.linearToSrgb(b * k), 1);
    }
    const k = (1 - target) / Math.max(0.001, 1 - lum);
    return Qt.rgba(root.linearToSrgb(1 - (1 - r) * k), root.linearToSrgb(1 - (1 - g) * k),
        root.linearToSrgb(1 - (1 - b) * k), 1);
  }

  function applyTint() {
    const c = root.fitTint(root.baseTint, root.darkText);
    const key = Math.round(c.r * 255) + "," + Math.round(c.g * 255) + "," + Math.round(c.b * 255);
    if (key === root.tintKey) return;
    root.tintKey = key;
    root.tint = c;
  }

  // ---- album palette (Diffuse 1.4.0 "match palette") ----
  // Remote art cannot be sampled via Canvas.loadImage() (it yields an empty
  // image), so load it through an Image element and sample only once Ready.
  // Full-size and synchronous: a sourceSize-scaled or async image draws as
  // black into Canvas.drawImage here, so sample only a synchronously decoded
  // full image (the Canvas scales it down to 24x24 itself).
  Image {
    id: paletteArt
    source: palette.artUrl
    asynchronous: false
    cache: true
    visible: false
    onStatusChanged: if (status === Image.Ready) palette.requestPaint()
  }
  Canvas {
    id: palette
    width: 24
    height: 24
    visible: false
    property string artUrl: ""

    onArtUrlChanged: sample()

    function sample() {
      if (!root.controller.lyricsMatchPalette || artUrl === "") {
        root.baseTint = "#ffffff";
        return;
      }
      requestPaint();
    }

    onPaint: {
      const ctx = getContext("2d");
      ctx.clearRect(0, 0, width, height);
      if (!root.controller.lyricsMatchPalette || artUrl === "") return;
      if (paletteArt.status !== Image.Ready || paletteArt.width === 0) return;
      try {
        ctx.drawImage(paletteArt, 0, 0, width, height);
      } catch (e) { return; }
      let data;
      try { data = ctx.getImageData(0, 0, width, height).data; } catch (e) { return; }
      let sumX = 0, sumY = 0, sumSat = 0, weightSum = 0;
      for (let i = 0; i < data.length; i += 4) {
        const a = data[i + 3] / 255;
        if (a < 0.5) continue;
        const r = data[i] / 255, g = data[i + 1] / 255, b = data[i + 2] / 255;
        const max = Math.max(r, g, b), min = Math.min(r, g, b);
        const v = max, s = max <= 0 ? 0 : (max - min) / max;
        if (v < 0.2) continue;
        let hdeg;
        const d = max - min;
        if (d === 0) hdeg = 0;
        else if (max === r) hdeg = 60 * (((g - b) / d) % 6);
        else if (max === g) hdeg = 60 * (((b - r) / d) + 2);
        else hdeg = 60 * (((r - g) / d) + 4);
        if (hdeg < 0) hdeg += 360;
        let w = s * v; w *= w;
        if (w <= 0) continue;
        const ang = hdeg * Math.PI / 180;
        sumX += Math.cos(ang) * w;
        sumY += Math.sin(ang) * w;
        sumSat += s * w;
        weightSum += w;
      }
      if (weightSum < 0.5) { root.baseTint = "#ffffff"; return; }
      let hue = (Math.atan2(sumY, sumX) * 180 / Math.PI + 360) % 360;
      let sat = sumSat / weightSum;
      sat = Math.max(0.12, Math.min(0.42, sat * 0.5));
      root.baseTint = hsv(hue, sat, 1);
    }

    function hsv(h, s, v) {
      const c = v * s;
      const x = c * (1 - Math.abs(((h / 60) % 2) - 1));
      const m = v - c;
      let r = 0, g = 0, b = 0;
      if (h < 60) { r = c; g = x; }
      else if (h < 120) { r = x; g = c; }
      else if (h < 180) { g = c; b = x; }
      else if (h < 240) { g = x; b = c; }
      else if (h < 300) { r = x; b = c; }
      else { r = c; b = x; }
      return Qt.rgba(r + m, g + m, b + m, 1);
    }
  }

  function updateTint() {
    if (!root.controller.lyricsMatchPalette) {
      if (root.baseTint !== "#ffffff") root.baseTint = "#ffffff";
      palette.artUrl = "";
    } else if (palette.artUrl !== root.controller.artUrl) {
      palette.artUrl = root.controller.artUrl;
    }
    root.applyTint();
  }
}

import QtQuick
import QtQuick.Effects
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
  readonly property bool sweeping: !!controller.lyricsWordTiming && !!controller.lyricsWordSweep

  readonly property real textPx: Math.max(10, controller.lyricsSize * 2
      * Math.min(width, height) / 1080)
  readonly property real margin: Math.max(textPx, width * 0.05)
  readonly property real gap: textPx * 0.45
  readonly property real vpos: Math.max(0.05, Math.min(0.95, controller.lyricsPosition))
  // Upstream slots are line textures with transparent padding for the baked
  // shadow and glow; keeping it in the slot heights preserves its line spacing.
  readonly property real slotPad: Math.ceil(textPx * 0.38)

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
  property real dotsLead: 0
  property real dotsVelocity: 0
  property real dotsLeadVelocity: 0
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
  property string layoutKey: ""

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

  function clearLineVisibility() {
    for (let i = 0; i < linesRepeater.count; i++) {
      const d = root.delegateAt(i);
      if (d) d.visible = false;
    }
  }

  function resetLines() {
    root.anims = ({});
    root.targets = ({});
    root.anchorIndex = -1;
    root.activeIndex = -1;
    root.activeSet = ({});
    root.clearLineVisibility();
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

  // "Use system font" follows the desktop sans; turning it off uses the
  // configured family, or Diffuse's own default, so the toggle is visible even
  // when the system sans is aliased.
  function lyricFamily() {
    if (!root.controller || root.controller.lyricsUseSystemFont !== false)
      return "sans-serif";
    return root.controller.lyricsFont || "Open Sans";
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
        const p = Math.max(0, Math.min(1, (position - w.s) / span));
        // Linear within a word, like upstream's row segment interpolation.
        return w.so + (w.eo - w.so) * p;
      } else {
        break;
      }
    }
    // Past the last timed word the whole line counts as sung (upstream
    // SweepAll), so trailing untimed characters never stay dim.
    if (position >= words[words.length - 1].e) return 1e9;
    return swept;
  }

  function edgeTarget(index, anchor, context, isActive) {
    if (context < 1 || isActive) return 0;
    if (index <= anchor - context) return -1;
    if (index >= anchor + context) return 1;
    return 0;
  }

  function heldGlowFor(line, position) {
    let best = 0;
    const lists = [line.words, line.bgWords];
    for (let li = 0; li < lists.length; li++) {
      const words = lists[li];
      if (!words) continue;
      for (let i = 0; i < words.length; i++) {
        const w = words[i];
        if (position < w.s || position > w.e + 600) continue;
        const dur = w.e - w.s;
        const emphasis = Math.max(0, Math.min(1, (dur - 350) / 1150));
        if (emphasis <= 0) continue;
        const rise = Math.min(1, (position - w.s) / Math.min(dur, 700));
        const fall = position > w.e ? 1 - (position - w.e) / 600 : 1;
        best = Math.max(best, emphasis * rise * fall);
      }
    }
    return best;
  }

  function delegateAt(index) {
    return linesRepeater.itemAt(index);
  }

  function hHeight(index) {
    const d = root.delegateAt(index);
    return d && d.implicitHeight > 1 ? d.implicitHeight : root.textPx * 1.2;
  }

  function slotHeight(index) {
    return root.hHeight(index) + root.slotPad * 2;
  }

  // Vertical distance between two anchors' slots, signed by travel direction. New lines
  // start where the old layout would have put them, so they flow in with the block
  // instead of popping in at their final slot.
  function distanceBetween(from, to) {
    if (from === to) return 0;
    const lo = Math.min(from, to), hi = Math.max(from, to);
    let d = root.slotHeight(lo) / 2;
    for (let i = lo + 1; i < hi; i++) d += root.gap + root.slotHeight(i);
    d += root.gap + root.slotHeight(hi) / 2;
    return to > from ? d : -d;
  }

  // Critically damped spring (semi-implicit Euler, sub-stepped for stability) — the
  // motion model from Diffuse's WallpaperLyricsOverlay.
  function stepSpring(obj, key, vkey, target, omega, dt) {
    if (dt <= 0) return;
    const steps = Math.max(1, Math.ceil(dt * 240));
    const hstep = dt / steps;
    const k = omega * omega, c = 2 * omega;
    for (let s = 0; s < steps; s++) {
      const accel = -k * (obj[key] - target) - c * obj[vkey];
      obj[vkey] += accel * hstep;
      obj[key] += obj[vkey] * hstep;
    }
    if (Math.abs(obj[key] - target) < 0.001 && Math.abs(obj[vkey]) < 0.001) {
      obj[key] = target;
      obj[vkey] = 0;
    }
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
    // Scroll to the earliest still-sounding line (Apple Music behaviour for duets and
    // overlapping parts), falling back to the newest line during a gap.
    let anchor = Math.max(0, active);
    for (const k in set) anchor = Math.min(anchor, Number(k));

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

    // ---- column geometry ----
    let columnWidth = Math.min(width - 2 * margin, textPx * 30);
    if (!root.duet && (root.controller.lyricsAlignment === "left"
        || root.controller.lyricsAlignment === "right")) {
      columnWidth = Math.min(columnWidth, width * 0.5);
    }
    columnWidth = Math.max(1, columnWidth);
    const columnLeft = (width - columnWidth) / 2;

    // Upstream bakes each line into a texture keyed on these inputs and clears the
    // motion state when the key changes, so a reflow or font change snaps rather
    // than sliding from stale positions.
    const layoutKey = Math.round(columnWidth) + "|" + textPx.toFixed(2) + "|"
        + weightValue(root.controller.lyricsWeight) + "|" + root.lyricFamily()
        + "|" + root.controller.lyricsAlignment + "|" + (root.duet ? 1 : 0)
        + "|" + (root.controller.lyricsShadow ? 1 : 0);
    if (layoutKey !== root.layoutKey) {
      root.layoutKey = layoutKey;
      root.anims = ({});
      root.targets = ({});
      root.clearLineVisibility();
    }

    // ---- anchor change ----
    // A small step ripples the list in the travel direction; a seek or first show snaps
    // (no animation) so the block does not fly across the screen.
    let anchorChanged = false;
    let enterShift = 0;
    let direction = 0;
    if (anchor !== root.anchorIndex) {
      if (root.anchorIndex >= 0 && Math.abs(root.anchorIndex - anchor) <= 3
          && Object.keys(root.anims).length > 0) {
        anchorChanged = true;
        direction = anchor > root.anchorIndex ? 1 : -1;
        enterShift = root.distanceBetween(root.anchorIndex, anchor);
      } else {
        root.anims = ({});
        root.clearLineVisibility();
      }
      root.anchorIndex = anchor;
    }

    const context = Math.max(0, Math.min(3, root.controller.lyricsContextLines));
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
      // The next line's texture starts just below the dots, and its glyphs sit one
      // shadow pad further down.
      anchorTop = dotsTop + dotsH + root.gap + root.slotPad;
    } else {
      anchorTop = height * root.vpos - h(anchor) / 2;
    }

    const tops = ({});
    tops[anchor] = anchorTop;
    // While the dots hold the active slot, stack earlier lines above the dots
    // (not above the upcoming line), so they never share the dots' row.
    let cursor = dotsAfter !== null ? dotsTop + root.slotPad : anchorTop;
    for (let i = anchor - 1; i >= first; i--) {
      cursor -= root.gap + root.slotHeight(i);
      tops[i] = cursor;
    }
    cursor = anchorTop + root.slotHeight(anchor);
    for (let i = anchor + 1; i <= last; i++) {
      tops[i] = cursor + root.gap;
      cursor += root.gap + root.slotHeight(i);
    }

    // ---- dots state ----
    const dotsShowing = dotsAfter !== null;
    const dotRate = 1 - Math.pow(1 - 0.12, dt * 60);
    root.dotsLevel += ((dotsShowing ? 1 : 0) - root.dotsLevel) * dotRate;
    if (root.dotsLevel < 0.01) root.dotsLevel = 0;
    if (dotsShowing) {
      if (root.dotsAfter !== dotsAfter || root.dotsLevel <= 0.01) {
        // New intro/break: appear in place while the lines move around them.
        root.dotsAfter = dotsAfter;
        root.dotsY = root.dotsLead = dotsTop;
        root.dotsVelocity = root.dotsLeadVelocity = 0;
      }
      root.dotsFrom = dotsFrom;
      root.dotsTo = dotsTo;
      root.stepSpring(root, "dotsLead", "dotsLeadVelocity", dotsTop, 24, dt);
      root.stepSpring(root, "dotsY", "dotsVelocity", root.dotsLead, 14, dt);
    }

    // ---- per-line animation ----
    // One fade rate for alpha, blur, glow and edge melt, exactly like upstream.
    const fadeRate = 1 - Math.pow(1 - 0.09, dt * 60);

    for (let i = first; i <= last; i++) {
      const d = root.delegateAt(i);
      if (!d) continue;
      const distance = Math.abs(i - anchor);
      const isActive = !!set[i];
      const eTarget = root.edgeTarget(i, anchor, context, isActive);
      const targetY = tops[i] !== undefined ? tops[i] : anchorTop;

      // Delay grows with distance in the direction of travel, so the list ripples
      // down (or up) instead of scrolling as one rigid block.
      const stagger = direction > 0 ? Math.max(0, i - anchor) * 0.05
          : direction < 0 ? Math.max(0, anchor - i) * 0.05
          : 0;

      let a = root.anims[i];
      if (!a) {
        const startY = targetY + (anchorChanged ? enterShift : 0);
        a = { y: startY, vy: 0, leadY: startY, leadVy: 0, targetY: startY,
              pendingY: targetY, delay: anchorChanged ? stagger : 0,
              scale: isActive ? 1 : 0.94, vs: 0, alpha: 0, blur: 0,
              edge: eTarget, glow: 0 };
        root.anims[i] = a;
      } else if (Math.abs(a.pendingY - targetY) > 0.5) {
        a.pendingY = targetY;
        a.delay = anchorChanged ? stagger : 0;
      }

      // Each line chases its own lead point, which chases the slot: an S-curve glide
      // (soft start, no overshoot) rather than a rigid linear scroll.
      if (a.delay > 0) a.delay -= dt;
      if (a.delay <= 0) a.targetY = a.pendingY;
      root.stepSpring(a, "leadY", "leadVy", a.targetY, 24, dt);
      root.stepSpring(a, "y", "vy", a.leadY, 14, dt);
      root.stepSpring(a, "scale", "vs", isActive ? 1 : 0.94, 12, dt);

      let targetAlpha;
      if (isActive) targetAlpha = 1;
      else if (distance === 0) targetAlpha = 0.42;
      else if (distance <= context) targetAlpha = Math.max(0.12, 0.34 - 0.07 * (distance - 1));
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
          : Math.min(textPx * 0.12, textPx * 0.035 * Math.max(1, distance)) * blurScale;
      const alphaRate = fadeRate;
      a.alpha += (targetAlpha - a.alpha) * alphaRate;
      a.blur += (targetBlur - a.blur) * fadeRate;
      a.edge += (eTarget - a.edge) * fadeRate;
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
      d.maxWidth = wrapW;
      d.hAlign = align;
      d.y = a.y;
      d.scale = a.scale;
      d.transformOrigin = Item.Center;
      d.opacity = a.alpha;
      d.blur = a.blur / Math.max(0.1, a.scale);
      d.edgeBlur = a.edge * root.textPx * 0.16 * Math.min(1.5, blurScale) / Math.max(0.1, a.scale);
      d.glow = isActive ? root.controller.lyricsGlow * a.glow : 0;
      d.heldGlow = isActive ? root.heldGlowFor(line, position) : 0;
      d.tint = root.tint;
      d.darkText = root.darkText;
      d.fontPx = root.textPx;
      // An empty family disables per-script fallback in Qt, so non-Latin lyrics
      // (Devanagari, CJK, ...) would render tofu; the resolved family keeps the
      // script fallback working.
      d.fontFamily = root.lyricFamily();
      d.fontWeight = weightValue(root.controller.lyricsWeight);
      d.shadowEnabled = root.controller.lyricsShadow;
      d.text = line.text || "";
      d.bgText = line.bg || "";
      d.sweepChars = isActive ? root.sweepCharsFor(line.words, position) : -1;
      d.bgSweepChars = isActive ? root.sweepCharsFor(line.bgWords, position) : -1;
      d.visible = a.alpha > 0.01;
    }

    // hide lines that fell out of the window
    for (let i = 0; i < n; i++) {
      if (i >= first && i <= last) continue;
      const a = root.anims[i];
      if (!a) {
        const d = root.delegateAt(i);
        if (d && d.visible) d.visible = false;
        continue;
      }
      a.alpha += (0 - a.alpha) * fadeRate;
      if (a.alpha < 0.01) {
        a.alpha = 0;
        delete root.anims[i];
        const d = root.delegateAt(i);
        if (d) d.visible = false;
      } else {
        const d = root.delegateAt(i);
        if (d) d.opacity = a.alpha;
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
      const progress = Math.max(0, Math.min(1, (position - from) / Math.max(1, span - exitMs)));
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
      dot.coreSize = drawSize;
      dot.dotFontPx = root.textPx;
      dot.dotColor = root.tint;
      // The dot texture carries the same baked glow as the line textures.
      dot.glowLevel = root.controller.lyricsGlow * fill * 0.8;
      dot.shadowOn = root.controller.lyricsShadow && !root.darkText;
      dot.opacity = alpha;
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
    delegate: Item {
      id: dotItem
      visible: false
      property real coreSize: 0
      property real dotFontPx: 48
      property color dotColor: "#ffffff"
      property real glowLevel: 0
      property bool shadowOn: false

      readonly property real pad: dotItem.dotFontPx * 0.5

      Item {
        id: dotShadowSrc
        visible: false
        anchors.centerIn: parent
        width: dotItem.coreSize + dotItem.pad * 2
        height: width
        Rectangle {
          anchors.centerIn: parent
          width: dotItem.coreSize
          height: width
          radius: width / 2
          color: "#000000"
          antialiasing: true
        }
      }
      MultiEffect {
        source: dotShadowSrc
        x: dotShadowSrc.x
        y: dotShadowSrc.y + dotItem.dotFontPx * 0.06
        width: dotShadowSrc.width
        height: dotShadowSrc.height
        visible: dotItem.shadowOn && dotItem.coreSize > 0
        blurEnabled: true
        blur: 0.6
        blurMax: Math.max(4, dotItem.dotFontPx * 0.367)
        opacity: 0.55
      }

      Item {
        id: dotGlowSrc
        visible: false
        anchors.centerIn: parent
        width: dotItem.coreSize + dotItem.pad * 2
        height: width
        Rectangle {
          anchors.centerIn: parent
          width: dotItem.coreSize
          height: width
          radius: width / 2
          color: dotItem.dotColor
          antialiasing: true
        }
      }
      MultiEffect {
        source: dotGlowSrc
        x: dotGlowSrc.x
        y: dotGlowSrc.y
        width: dotGlowSrc.width
        height: dotGlowSrc.height
        visible: dotItem.glowLevel > 0.01 && dotItem.coreSize > 0
        blurEnabled: true
        blur: 0.8
        blurMax: Math.max(6, dotItem.dotFontPx * 0.4)
        opacity: Math.min(1, dotItem.glowLevel)
      }

      Rectangle {
        anchors.centerIn: parent
        width: dotItem.coreSize
        height: width
        radius: width / 2
        color: dotItem.dotColor
        antialiasing: true
      }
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
    if (!root.darkText && root.backdropLum > 0.50) root.darkText = true;
    else if (root.darkText && root.backdropLum < 0.36) root.darkText = false;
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

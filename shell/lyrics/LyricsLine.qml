import QtQuick

// One lyric line: an unsung, dimmed base and per-row clipped reveals that sweep
// left-to-right across wrapped lines as words are sung (Diffuse 1.5.0 parity).
Item {
  id: line

  property string text: ""
  property string bgText: ""
  property real sweepChars: -1     // < 0 = show the whole line (no word timing)
  property real bgSweepChars: -1
  property real fontPx: 48
  property int fontWeight: 700
  property string fontFamily: ""   // empty = Qt default
  property string hAlign: "center"
  property color tint: "#ffffff"
  property bool darkText: false
  property bool shadowEnabled: true
  property real blur: 0            // uniform blur radius in px
  property real edgeBlur: 0        // progressive edge-melt blur in px (<0 top, >0 bottom)
  property real glow: 0            // 0..1, active line halo
  property real heldGlow: 0        // 0..1, extra swell on held words
  property real maxWidth: 1000     // column width the text may wrap inside

  // Balanced wrap widths (computed like WallpaperLyricsOverlay.BalancedWrapWidth).
  property real mainBoxW: maxWidth
  property real bgBoxW: maxWidth

  readonly property real featherPx: fontPx * 0.6
  readonly property real liftPx: fontPx * 0.05
  readonly property real blurPad: Math.ceil(fontPx * 0.45)
  readonly property real bgTop: mainBase.implicitHeight + fontPx * 0.15
  // Upstream lifts the whole texture only while it has timed word segments.
  readonly property bool sweepingLine: sweepChars >= 0 || bgSweepChars >= 0
  readonly property bool useBlur: blur > 0.05 || Math.abs(edgeBlur) > 0.05
  readonly property bool mainActive: mainSweep.active && !mainSweepDone
  readonly property bool bgActive: bgText !== "" && bgSweep.active && !bgSweepDone
  readonly property bool flowActive: mainActive || bgActive
  readonly property bool shadowOn: shadowEnabled && !darkText
  readonly property bool glowOn: glow > 0.01 && !darkText
  readonly property real mainOffsetX: hAlign === "right" ? width - mainBoxW
      : hAlign === "left" ? 0 : (width - mainBoxW) / 2
  readonly property real bgOffsetX: hAlign === "right" ? width - bgBoxW
      : hAlign === "left" ? 0 : (width - bgBoxW) / 2

  implicitHeight: mainBase.implicitHeight
      + (bgText !== "" ? fontPx * 0.15 + bgBase.implicitHeight : 0)
  height: implicitHeight

  onTextChanged: updateWrap()
  onBgTextChanged: updateWrap()
  onMaxWidthChanged: updateWrap()
  onFontPxChanged: updateWrap()
  onFontFamilyChanged: updateWrap()
  onFontWeightChanged: updateWrap()
  Component.onCompleted: updateWrap()

  function alignMode() {
    return hAlign === "left" ? TextEdit.AlignLeft
        : hAlign === "right" ? TextEdit.AlignRight : TextEdit.AlignHCenter;
  }

  // Width to wrap a line at so its rows come out about equally long instead of
  // a full row followed by a short leftover, never wider than the column.
  function balancedWidth(noWrapProbe, wrapProbe, maxWidth, fontPx) {
    if (maxWidth <= 1) return Math.max(1, maxWidth);
    const single = noWrapProbe.implicitWidth;
    if (single <= maxWidth) return maxWidth;
    wrapProbe.width = maxWidth;
    const targetRows = Math.max(1, wrapProbe.lineCount);
    let w = Math.min(maxWidth, single / targetRows + fontPx);
    while (w < maxWidth) {
      wrapProbe.width = w;
      if (wrapProbe.lineCount <= targetRows) return Math.ceil(w);
      w += fontPx * 0.5;
    }
    return maxWidth;
  }

  function updateWrap() {
    mainBoxW = text ? balancedWidth(mainNoWrap, mainWrap, maxWidth, fontPx) : maxWidth;
    bgBoxW = bgText ? balancedWidth(bgNoWrap, bgWrap, maxWidth, fontPx * 0.72) : maxWidth;
  }

  Text {
    id: mainNoWrap
    visible: false
    textFormat: Text.PlainText
    text: line.text
    font.family: line.fontFamily
    font.pixelSize: line.fontPx
    font.weight: line.fontWeight
  }

  Text {
    id: mainWrap
    visible: false
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    text: line.text
    font.family: line.fontFamily
    font.pixelSize: line.fontPx
    font.weight: line.fontWeight
  }

  Text {
    id: bgNoWrap
    visible: false
    textFormat: Text.PlainText
    text: line.bgText
    font.family: line.fontFamily
    font.pixelSize: line.fontPx * 0.72
    font.weight: line.fontWeight
  }

  Text {
    id: bgWrap
    visible: false
    textFormat: Text.PlainText
    wrapMode: Text.WordWrap
    text: line.bgText
    font.family: line.fontFamily
    font.pixelSize: line.fontPx * 0.72
    font.weight: line.fontWeight
  }

  function sweepGeometry(editor, chars) {
    const docLen = editor.length;
    // Reading these keeps the binding live: positionToRectangle only reports the
    // laid-out document, so a cached value would keep the default-font metrics
    // (or an old wrap) whenever the sweep position itself stops changing.
    const layoutHeight = editor.implicitHeight;
    if (chars < 0 || docLen <= 0)
      return { active: false, done: true, x: 0, y: 0, h: 0 };
    if (chars >= docLen)
      return { active: true, done: true, x: line.width, y: layoutHeight, h: 0 };
    const idx = Math.max(0, Math.min(docLen, Math.floor(chars)));
    const frac = chars - idx;
    const r0 = editor.positionToRectangle(idx);
    const r1 = idx + 1 <= docLen ? editor.positionToRectangle(idx + 1) : r0;
    const sameRow = Math.abs(r1.y - r0.y) < 1;
    const sx = sameRow ? r0.x + frac * (r1.x - r0.x) : r0.x;
    return {
      active: true,
      done: false,
      x: Math.max(0, Math.min(line.width, sx)),
      y: Math.max(0, r0.y),
      h: Math.max(1, r0.height)
    };
  }

  readonly property var mainSweep: sweepGeometry(mainBase, sweepChars)
  readonly property bool mainSweepDone: mainSweep.done
  readonly property var bgSweep: sweepGeometry(bgBase, bgSweepChars)
  readonly property bool bgSweepDone: bgSweep.done

  Item {
    id: blurContainer
    x: -line.blurPad
    y: -line.blurPad
    width: line.width + line.blurPad * 2
    height: line.implicitHeight + line.blurPad * 2
    layer.enabled: line.useBlur || line.flowActive || line.shadowOn || line.glowOn
    layer.smooth: true
    layer.effect: ShaderEffect {
      fragmentShader: "../shaders/lyricblur.frag.qsb"
      property vector2d u_size: Qt.vector2d(Math.max(1, blurContainer.width), Math.max(1, blurContainer.height))
      property real u_blur: line.blur
      property real u_edge: line.edgeBlur
      property vector2d u_ramp: Qt.vector2d(
          line.blurPad / Math.max(1, blurContainer.height),
          Math.max(line.blurPad + 1, blurContainer.height - line.blurPad) / Math.max(1, blurContainer.height))
      // Band geometry in layer space: the active wrapped row plus the sweep edge.
      property vector4d u_main: Qt.vector4d(
          line.mainActive ? 1 : 0,
          line.blurPad + line.mainSweep.y,
          line.blurPad + line.mainSweep.y + line.mainSweep.h,
          line.blurPad + line.mainOffsetX + line.mainSweep.x)
      property vector4d u_bg: Qt.vector4d(
          line.bgActive ? 1 : 0,
          line.blurPad + line.bgTop + line.bgSweep.y,
          line.blurPad + line.bgTop + line.bgSweep.y + line.bgSweep.h,
          line.blurPad + line.bgOffsetX + line.bgSweep.x)
      property vector4d u_flow: Qt.vector4d(
          line.featherPx, line.sweepingLine ? line.liftPx : 0, line.blurPad + line.bgTop, 0.5)
      // Soft drop shadow, matching the one Diffuse bakes into each texture
      // (0.22 em blur, 0.06 em drop, alpha 0.55).
      property vector4d u_shadow: Qt.vector4d(
          line.shadowOn ? 1 : 0,
          line.fontPx * 0.06,
          0.55,
          line.fontPx * 0.23)
      property vector4d u_glow: Qt.vector4d(
          line.glowOn ? line.glow * 0.35 : 0,
          line.glowOn ? line.glow * line.heldGlow : 0,
          line.fontPx * 0.22,
          0)
      property vector4d u_tint: Qt.vector4d(line.tint.r, line.tint.g, line.tint.b, 1)
      property real u_dimBg: 0.5
    }

    Item {
      id: content
      x: line.blurPad
      y: line.blurPad
      width: line.width
      height: line.implicitHeight

      TextEdit {
        id: mainBase
        x: line.mainOffsetX
        width: line.mainBoxW
        readOnly: true
        activeFocusOnPress: false
        selectByMouse: false
        cursorVisible: false
        textFormat: TextEdit.PlainText
        wrapMode: TextEdit.WordWrap
        leftPadding: 0; rightPadding: 0; topPadding: 0; bottomPadding: 0
        text: line.text
        font.family: line.fontFamily
        font.pixelSize: line.fontPx
        font.weight: line.fontWeight
        color: line.tint
        horizontalAlignment: line.alignMode()
      }

      TextEdit {
        id: bgBase
        x: line.bgOffsetX
        y: line.bgTop
        width: line.bgBoxW
        visible: line.bgText !== ""
        readOnly: true; activeFocusOnPress: false; selectByMouse: false; cursorVisible: false
        textFormat: TextEdit.PlainText; wrapMode: TextEdit.WordWrap
        leftPadding: 0; rightPadding: 0; topPadding: 0; bottomPadding: 0
        text: line.bgText
        font.family: line.fontFamily; font.pixelSize: line.fontPx * 0.72; font.weight: line.fontWeight
        color: line.tint
        opacity: 0.82
        horizontalAlignment: line.alignMode()
      }
    }
  }
}

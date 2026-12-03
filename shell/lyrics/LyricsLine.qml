import QtQuick
import QtQuick.Effects

// One lyric line: an unsung, dimmed base and a clipped reveal that sweeps
// left-to-right as words are sung (Diffuse 1.4.0 wallpaper overlay).
Item {
  id: line

  property string text: ""
  property string bgText: ""
  property real sweepChars: -1     // < 0 = show the whole line (no word timing)
  property real bgSweepChars: -1
  property real fontPx: 48
  property int fontWeight: 700
  property string hAlign: "center"
  property color tint: "#ffffff"
  property bool shadowEnabled: true
  property real blur: 0            // px, inactive context lines
  property real glow: 0            // 0..1, active line halo

  readonly property real mainDim: (sweepChars >= 0 && !mainSweepDone) ? 0.62 : 1

  implicitHeight: mainBase.height
      + (bgText !== "" ? fontPx * 0.15 + bgBase.height : 0)
  height: implicitHeight

  function alignMode() {
    return hAlign === "left" ? Text.AlignLeft
        : hAlign === "right" ? Text.AlignRight : Text.AlignHCenter;
  }

  readonly property real mainFrac:
      sweepChars < 0 || text.length === 0 ? 1
          : Math.max(0, Math.min(1, sweepChars / text.length))
  readonly property real bgFrac:
      bgSweepChars < 0 || bgText.length === 0 ? 1
          : Math.max(0, Math.min(1, bgSweepChars / bgText.length))

  // Fractional char index: glue the exact glyph widths of the two neighbouring
  // characters so the reveal slides smoothly instead of popping per character.
  readonly property int mainCharFloor: sweepChars < 0 ? 0 : Math.floor(sweepChars)
  readonly property real mainCharFrac: sweepChars < 0 ? 0 : sweepChars - Math.floor(sweepChars)
  readonly property int bgCharFloor: bgSweepChars < 0 ? 0 : Math.floor(bgSweepChars)
  readonly property real bgCharFrac: bgSweepChars < 0 ? 0 : bgSweepChars - Math.floor(bgSweepChars)

  TextMetrics {
    id: mainMetrics
    text: line.text
    font.pixelSize: line.fontPx
    font.weight: line.fontWeight
  }
  TextMetrics {
    id: bgMetrics
    text: line.bgText
    font.pixelSize: line.fontPx * 0.72
    font.weight: line.fontWeight
  }
  TextMetrics {
    id: prefixMetrics
    text: line.sweepChars < 0 ? ""
        : line.text.substring(0, Math.max(0, Math.min(line.text.length, line.mainCharFloor)))
    font.pixelSize: line.fontPx
    font.weight: line.fontWeight
  }
  TextMetrics {
    id: nextPrefixMetrics
    text: line.sweepChars < 0 ? ""
        : line.text.substring(0, Math.max(0, Math.min(line.text.length, line.mainCharFloor + 1)))
    font.pixelSize: line.fontPx
    font.weight: line.fontWeight
  }
  TextMetrics {
    id: bgPrefixMetrics
    text: line.bgSweepChars < 0 ? ""
        : line.bgText.substring(0, Math.max(0, Math.min(line.bgText.length, line.bgCharFloor)))
    font.pixelSize: line.fontPx * 0.72
    font.weight: line.fontWeight
  }
  TextMetrics {
    id: bgNextPrefixMetrics
    text: line.bgSweepChars < 0 ? ""
        : line.bgText.substring(0, Math.max(0, Math.min(line.bgText.length, line.bgCharFloor + 1)))
    font.pixelSize: line.fontPx * 0.72
    font.weight: line.fontWeight
  }
  // Single-row lines can be revealed from their exact glyph origin; wrapped
  // lines reveal across the whole box (close enough while wrapping).
  readonly property bool mainWrapped: mainMetrics.advanceWidth > line.width
  readonly property real mainGlyphLeft: mainWrapped ? 0
      : hAlign === "left" ? 0
      : hAlign === "right" ? line.width - mainMetrics.advanceWidth
      : (line.width - mainMetrics.advanceWidth) / 2
  readonly property bool bgWrapped: bgMetrics.advanceWidth > line.width
  readonly property real bgGlyphLeft: bgWrapped ? 0
      : hAlign === "left" ? 0
      : hAlign === "right" ? line.width - bgMetrics.advanceWidth
      : (line.width - bgMetrics.advanceWidth) / 2

  // Sung prefix width in pixels (wrapped lines fall back to a char fraction).
  readonly property real mainSweepPx: mainWrapped
      ? line.width * line.mainFrac
      : prefixMetrics.advanceWidth
          + line.mainCharFrac * Math.max(0, nextPrefixMetrics.advanceWidth - prefixMetrics.advanceWidth)
  readonly property real bgSweepPx: bgWrapped
      ? line.width * line.bgFrac
      : bgPrefixMetrics.advanceWidth
          + line.bgCharFrac * Math.max(0, bgNextPrefixMetrics.advanceWidth - bgPrefixMetrics.advanceWidth)
  readonly property real featherPx: fontPx * 0.6
  readonly property bool mainSweepDone: sweepChars < 0
      || mainSweepPx >= mainMetrics.advanceWidth - 0.5
  readonly property bool bgSweepDone: bgSweepChars < 0
      || bgSweepPx >= bgMetrics.advanceWidth - 0.5

  Item {
    id: content
    width: line.width
    height: line.implicitHeight
    visible: line.blur <= 0.01

    Text {
      id: mainShadow
      visible: line.shadowEnabled
      x: mainBase.x + Math.max(1, line.fontPx * 0.03)
      y: mainBase.y + Math.max(1, line.fontPx * 0.03)
      width: line.width
      text: line.text
      font.pixelSize: line.fontPx
      font.weight: line.fontWeight
      color: "#000000"
      opacity: 0.45 * line.mainDim
      horizontalAlignment: line.alignMode()
      wrapMode: Text.WordWrap
    }
    Text {
      id: mainBase
      width: line.width
      text: line.text
      font.pixelSize: line.fontPx
      font.weight: line.fontWeight
      color: line.tint
      opacity: line.mainDim
      horizontalAlignment: line.alignMode()
      wrapMode: Text.WordWrap
    }
    // Soft leading edge: a half-lit band trailing the hard edge, matching
    // upstream's feathered sweep (feather = 0.6 em).
    Item {
      id: mainFeather
      x: line.mainGlyphLeft
      width: Math.min(mainBase.width, line.mainSweepPx + line.featherPx)
      height: mainBase.height
      clip: true
      visible: line.sweepChars >= 0 && !line.mainSweepDone
      Text {
        x: -line.mainGlyphLeft
        width: line.width
        text: line.text
        font.pixelSize: line.fontPx
        font.weight: line.fontWeight
        color: line.tint
        opacity: 0.72
        horizontalAlignment: line.alignMode()
        wrapMode: Text.WordWrap
      }
    }
    Item {
      id: mainReveal
      x: line.mainGlyphLeft
      width: line.mainSweepPx
      height: mainBase.height
      clip: true
      visible: line.sweepChars >= 0 && !line.mainSweepDone
      Text {
        x: -line.mainGlyphLeft
        width: line.width
        text: line.text
        font.pixelSize: line.fontPx
        font.weight: line.fontWeight
        color: line.tint
        horizontalAlignment: line.alignMode()
        wrapMode: Text.WordWrap
      }
    }
    Text {
      id: bgBase
      y: mainBase.height + line.fontPx * 0.15
      width: line.width
      visible: line.bgText !== ""
      text: line.bgText
      font.pixelSize: line.fontPx * 0.72
      font.weight: line.fontWeight
      color: line.tint
      opacity: 0.82 * (line.bgSweepChars >= 0 && !line.bgSweepDone ? 0.5 : 1)
      horizontalAlignment: line.alignMode()
      wrapMode: Text.WordWrap
    }
    Item {
      id: bgFeather
      x: line.bgGlyphLeft
      y: bgBase.y
      width: Math.min(bgBase.width, line.bgSweepPx + line.featherPx)
      height: bgBase.height
      clip: true
      visible: line.bgText !== "" && line.bgSweepChars >= 0 && !line.bgSweepDone
      Text {
        x: -line.bgGlyphLeft
        width: line.width
        text: line.bgText
        font.pixelSize: line.fontPx * 0.72
        font.weight: line.fontWeight
        color: line.tint
        opacity: 0.45
        horizontalAlignment: line.alignMode()
        wrapMode: Text.WordWrap
      }
    }
    Item {
      id: bgReveal
      x: line.bgGlyphLeft
      y: bgBase.y
      width: line.bgSweepPx
      height: bgBase.height
      clip: true
      visible: line.bgText !== "" && line.bgSweepChars >= 0 && !line.bgSweepDone
      Text {
        x: -line.bgGlyphLeft
        width: line.width
        text: line.bgText
        font.pixelSize: line.fontPx * 0.72
        font.weight: line.fontWeight
        color: line.tint
        opacity: 0.82
        horizontalAlignment: line.alignMode()
        wrapMode: Text.WordWrap
      }
    }
  }

  // Blur for inactive context lines. line.blur is a radius in px, so map it
  // linearly onto MultiEffect's 0..1 factor with a matching blurMax.
  MultiEffect {
    source: content
    anchors.fill: content
    visible: line.blur > 0.01
    blurEnabled: true
    blur: Math.min(1, line.blur / Math.max(1, line.fontPx * 0.6))
    blurMax: Math.max(3, line.fontPx * 0.6)
  }

  // Soft halo behind the already-sung words. Positioned and clipped exactly
  // like mainReveal so the glow sits under the sung glyphs (glyph origin +
  // sung width) regardless of left/center/right alignment, instead of being
  // re-aligned to the box edge.
  Item {
    id: glowSrc
    x: line.mainWrapped ? 0 : line.mainGlyphLeft
    width: line.sweepChars < 0
        ? (line.mainWrapped ? line.width : mainMetrics.advanceWidth)
        : Math.max(0, line.mainSweepPx)
    height: line.implicitHeight
    clip: true
    visible: false
    Text {
      x: -glowSrc.x
      width: line.width
      text: line.text
      font.pixelSize: line.fontPx
      font.weight: line.fontWeight
      color: line.tint
      horizontalAlignment: line.alignMode()
      wrapMode: Text.WordWrap
    }
  }
  MultiEffect {
    source: glowSrc
    anchors.fill: glowSrc
    z: -1
    visible: line.glow > 0.01
    blurEnabled: true
    blur: 0.65
    blurMax: Math.max(4, line.fontPx * 0.5)
    opacity: line.glow * 0.5
  }
}

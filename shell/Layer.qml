import QtQuick

// Port of Diffuse's D3D11 multi-pass pipeline:
// album art -> crossfade -> 8x Kawase soften -> domain-warped fbm ->
// post (Kawase blur / fluted glass / plain).
Item {
  id: root
  required property var controller
  clip: true

  readonly property bool showing: controller.active
  readonly property real artSize: 192
  readonly property real scaledWidth: Math.max(1, Math.round(width * controller.renderScale))
  readonly property real scaledHeight: Math.max(1, Math.round(height * controller.renderScale))

  property real fadeValue: 1
  property bool awaitingArt: false
  property real frameAccum: 0
  property int ditherFrame: 0
  property real grainClock: 0
  property vector2d grainOffset: Qt.vector2d(0, 0)

  opacity: showing ? controller.wallpaperOpacity : 0
  visible: opacity > 0.001
  Behavior on opacity { NumberAnimation { duration: 900; easing.type: Easing.InOutQuad } }

  FrameAnimation {
    running: root.visible
    onTriggered: {
      root.frameAccum += frameTime;
      const minStep = 1 / Math.max(10, root.controller.fps);
      if (root.frameAccum + 0.001 < minStep) return;
      const dt = Math.min(0.2, root.frameAccum);
      root.frameAccum = 0;
      root.controller.tick(dt);
      root.ditherFrame = (root.ditherFrame + 1) % 4096;
      if (root.controller.grainAmount > 0 && root.controller.grainAnimated) {
        root.grainClock += dt;
        if (root.grainClock >= 1 / 24) {
          root.grainClock = root.grainClock % (1 / 24);
          root.grainOffset = Qt.vector2d(Math.random() * 4096, Math.random() * 4096);
        }
      }
    }
  }

  // ---- album art ----
  Image {
    id: artA
    width: root.artSize; height: root.artSize
    source: root.controller.artA
    sourceSize: Qt.size(256, 256)
    fillMode: Image.PreserveAspectCrop
    asynchronous: true
    cache: false
    onStatusChanged: root.maybeStartFade()
  }
  Image {
    id: artB
    width: root.artSize; height: root.artSize
    source: root.controller.artB
    sourceSize: Qt.size(256, 256)
    fillMode: Image.PreserveAspectCrop
    asynchronous: true
    cache: false
    onStatusChanged: root.maybeStartFade()
  }
  ShaderEffectSource { id: artTexA; sourceItem: artA; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }
  ShaderEffectSource { id: artTexB; sourceItem: artB; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }

  ShaderEffect {
    id: fadeFx
    width: root.artSize; height: root.artSize
    fragmentShader: "shaders/fade.frag.qsb"
    property var artA: artTexA
    property var artB: artTexB
    property real u_fade: root.fadeValue
  }
  ShaderEffectSource { id: fadeTex; sourceItem: fadeFx; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }

  // ---- soften buildup (levels from Diffuse: 0,1,1,2,2,3,3,4 x2) ----
  ShaderEffect { id: blur1; width: root.artSize; height: root.artSize; fragmentShader: "shaders/kawase.frag.qsb"
    property var src: fadeTex; property vector2d u_resolution: Qt.vector2d(root.artSize, root.artSize)
    property real u_level: 0; property real u_brightness: 0 }
  ShaderEffectSource { id: soft1; sourceItem: blur1; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }
  ShaderEffect { id: blur2; width: root.artSize; height: root.artSize; fragmentShader: "shaders/kawase.frag.qsb"
    property var src: soft1; property vector2d u_resolution: Qt.vector2d(root.artSize, root.artSize)
    property real u_level: 2; property real u_brightness: 0 }
  ShaderEffectSource { id: soft2; sourceItem: blur2; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }
  ShaderEffect { id: blur3; width: root.artSize; height: root.artSize; fragmentShader: "shaders/kawase.frag.qsb"
    property var src: soft2; property vector2d u_resolution: Qt.vector2d(root.artSize, root.artSize)
    property real u_level: 2; property real u_brightness: 0 }
  ShaderEffectSource { id: soft3; sourceItem: blur3; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }
  ShaderEffect { id: blur4; width: root.artSize; height: root.artSize; fragmentShader: "shaders/kawase.frag.qsb"
    property var src: soft3; property vector2d u_resolution: Qt.vector2d(root.artSize, root.artSize)
    property real u_level: 4; property real u_brightness: 0 }
  ShaderEffectSource { id: soft4; sourceItem: blur4; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }
  ShaderEffect { id: blur5; width: root.artSize; height: root.artSize; fragmentShader: "shaders/kawase.frag.qsb"
    property var src: soft4; property vector2d u_resolution: Qt.vector2d(root.artSize, root.artSize)
    property real u_level: 4; property real u_brightness: 0 }
  ShaderEffectSource { id: soft5; sourceItem: blur5; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }
  ShaderEffect { id: blur6; width: root.artSize; height: root.artSize; fragmentShader: "shaders/kawase.frag.qsb"
    property var src: soft5; property vector2d u_resolution: Qt.vector2d(root.artSize, root.artSize)
    property real u_level: 6; property real u_brightness: 0 }
  ShaderEffectSource { id: soft6; sourceItem: blur6; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }
  ShaderEffect { id: blur7; width: root.artSize; height: root.artSize; fragmentShader: "shaders/kawase.frag.qsb"
    property var src: soft6; property vector2d u_resolution: Qt.vector2d(root.artSize, root.artSize)
    property real u_level: 6; property real u_brightness: 0 }
  ShaderEffectSource { id: soft7; sourceItem: blur7; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }
  ShaderEffect { id: blur8; width: root.artSize; height: root.artSize; fragmentShader: "shaders/kawase.frag.qsb"
    property var src: soft7; property vector2d u_resolution: Qt.vector2d(root.artSize, root.artSize)
    property real u_level: 8; property real u_brightness: 0 }
  ShaderEffectSource { id: softTex; sourceItem: blur8; hideSource: true; live: true; format: ShaderEffectSource.RGBA16F }

  // ---- precomputed noise for the domain warp ----
  // rand.png is from windiffuse (MIT, (c) 2026 Leonardo).
  Image {
    id: noiseImage
    width: 2048; height: 2048
    source: "assets/rand.png"
    sourceSize: Qt.size(2048, 2048)
    asynchronous: false
  }
  ShaderEffectSource {
    id: noiseTex
    sourceItem: noiseImage
    hideSource: true
    live: false
    textureSize: Qt.size(2048, 2048)
    wrapMode: ShaderEffectSource.Repeat
    Component.onCompleted: scheduleUpdate()
  }

  // ---- domain warp at reduced resolution ----
  ShaderEffect {
    id: warpFx
    width: root.width; height: root.height
    fragmentShader: "shaders/warp.frag.qsb"
    property var src: softTex
    property var u_rand: noiseTex
    property vector2d u_resolution: Qt.vector2d(root.scaledWidth, root.scaledHeight)
    property real u_timeScaled: root.controller.scaledTime
    property real u_scale: root.controller.noiseScale * 1.2 + 0.4
    property real u_border: root.controller.currentBeat
    property real u_preCompute: root.controller.performanceMode ? 1 : 0
  }
  ShaderEffectSource {
    id: warpTex
    sourceItem: warpFx
    hideSource: true
    live: true
    format: ShaderEffectSource.RGBA16F
    textureSize: Qt.size(root.scaledWidth, root.scaledHeight)
  }

  // ---- post-processing / final output ----
  ShaderEffect {
    id: postFx
    anchors.fill: parent
    fragmentShader: "shaders/post.frag.qsb"
    property var src: warpTex
    property vector2d u_resolution: Qt.vector2d(Math.max(1, root.width * 0.5), Math.max(1, root.height * 0.5))
    property vector2d u_pixel: Qt.vector2d(Math.max(1, root.width), Math.max(1, root.height))
    property real u_brightness: root.controller.brightness * 0.05 + root.controller.currentBeatGlow
    property real u_saturation: root.controller.saturation
    property real u_blurLevel: root.controller.postProcessing === "blur" ? 1 : 0
    property real u_glass: root.controller.postProcessing === "glass" ? 1 : 0
    property real u_numSegments: 16 * (root.width / Math.max(1, root.height))
    property real u_ditherFrame: root.ditherFrame
    property real u_grainAmount: root.controller.grainAmount * 0.18
    property real u_grainSize: root.controller.grainSize
    property vector2d u_grainOffset: root.grainOffset
  }

  Connections {
    target: root.controller
    function onArtBChanged() {
      fadeAnim.stop();
      root.fadeValue = 0;
      root.awaitingArt = true;
      root.maybeStartFade();
    }
  }

  NumberAnimation {
    id: fadeAnim
    target: root
    property: "fadeValue"
    from: 0; to: 1
    // Diffuse 1.4.0: 1.4 s smootherstep-style blend across the whole image.
    duration: 1400
    easing.type: Easing.InOutQuint
  }

  function maybeStartFade() {
    if (!awaitingArt) return;
    if (artA.status !== Image.Ready || artB.status !== Image.Ready) return;
    awaitingArt = false;
    fadeAnim.start();
  }
}

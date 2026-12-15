#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 u_size;
    float u_blur;
    float u_edge;
    vec2 u_ramp;
    vec4 u_main;   // active, row top, row bottom, sweep x (px, layer space)
    vec4 u_bg;     // active, row top, row bottom, sweep x
    vec4 u_flow;   // feather px, lift px, background top px, unsung alpha
    vec4 u_shadow; // enabled, drop px, strength, blur px
    vec4 u_glow;   // base glow, held glow, radius px, 0
    vec4 u_tint;   // rgb tint, 0
    float u_dimBg; // unsung alpha for the background-vocal row
};

layout(binding = 1) uniform sampler2D source;

// Golden-angle spiral directions (from Diffuse's WallpaperLyricsOverlay).
const vec2 BLUR_DIR[16] = vec2[16](
    vec2(1.00000, 0.00000), vec2(-0.73737, 0.67549), vec2(0.08743, -0.99617), vec2(0.60844, 0.79360),
    vec2(-0.98471, -0.17418), vec2(0.84376, -0.53673), vec2(-0.25960, 0.96572), vec2(-0.46091, -0.88745),
    vec2(0.93932, 0.34304), vec2(-0.92435, 0.38156), vec2(0.42385, -0.90573), vec2(0.29928, 0.95416),
    vec2(-0.86521, -0.50141), vec2(0.97668, -0.21472), vec2(-0.57513, 0.81806), vec2(-0.12851, -0.99171)
);

// How lit a pixel is: completed rows above the active wrapped row are fully sung,
// rows below are unsung, and within the active row a soft edge follows the sweep.
float bandLit(float y, float x, vec4 band, float feather) {
    if (band.x < 0.5) return 1.0;
    if (y < band.y) return 1.0;
    if (y > band.z) return 0.0;
    return 1.0 - smoothstep(band.w - feather * 0.35, band.w + feather * 0.65, x);
}

// Gaussian-weighted spiral of taps (the sampler from Diffuse's line shader). The
// tap count follows the line's widest blur, so faintly blurred text stays cheap;
// a wider sampling pass (the runtime drop shadow) can ask for more taps.
vec4 sampleBlurred(vec2 uv, float radius, float tapRadius) {
    if (radius < 0.35) return texture(source, uv);
    vec2 texel = 1.0 / max(u_size, vec2(1.0));
    float taps = clamp(floor(tapRadius * 1.5 + 4.0), 6.0, 16.0);
    vec4 acc = texture(source, uv);
    float wsum = 1.0;
    for (int i = 0; i < 16; ++i) {
        if (float(i) >= taps) break;
        float r = sqrt((float(i) + 0.5) / taps) * radius;
        float w = exp(-2.0 * r * r / (radius * radius));
        vec2 suv = clamp(uv + BLUR_DIR[i] * r * texel, vec2(0.0), vec2(1.0));
        acc += texture(source, suv) * w;
        wsum += w;
    }
    return acc / wsum;
}

void main() {
    vec2 tp = qt_TexCoord0 * u_size;
    float lit = bandLit(tp.y, tp.x, u_main, u_flow.x);
    float dim = u_flow.w;
    if (tp.y >= u_flow.z) {
        lit = bandLit(tp.y, tp.x, u_bg, u_flow.x);
        dim = u_dimBg;
    }
    // Sung glyphs lift slightly; the per-pixel lit factor feathers the rise across
    // the sweep edge so the word highlight flows instead of stepping.
    vec2 uv = qt_TexCoord0 + vec2(0.0, u_flow.y * lit / max(u_size.y, 1.0));
    float shade = mix(dim, 1.0, lit);

    float ramp = smoothstep(u_ramp.x, u_ramp.y, qt_TexCoord0.y);
    if (u_edge < 0.0)
        ramp = 1.0 - ramp;
    float radius = u_blur + abs(u_edge) * ramp;
    vec4 src = sampleBlurred(uv, radius, u_blur + abs(u_edge));

    // Soft black drop shadow behind the glyphs, like the one Diffuse bakes into
    // its textures: blurred, dropped by a fraction of an em, at 55% alpha.
    float shadowA = 0.0;
    if (u_shadow.x > 0.5) {
        float sr = sqrt(radius * radius + u_shadow.w * u_shadow.w);
        // Sampling above the pixel places the shadow below the glyph (+Y drop).
        vec2 suv = uv - vec2(0.0, u_shadow.y / max(u_size.y, 1.0));
        shadowA = sampleBlurred(suv, sr, max(u_blur + abs(u_edge), u_shadow.w)).a * u_shadow.z;
    }
    float outA = src.a + shadowA * (1.0 - src.a);
    vec3 outRgb = src.rgb * shade;

    // Additive luminous halo (matching Diffuse's WallpaperLyricsOverlay):
    // wide blurred alpha added outside the glyphs so held words glow without
    // washing out or getting buried behind the black drop shadow.
    float glowStrength = (u_glow.x + u_glow.y) * lit;
    if (glowStrength > 0.005) {
        float gr = sqrt(radius * radius + u_glow.z * u_glow.z);
        float haloA = sampleBlurred(uv, gr, max(u_blur + abs(u_edge), u_glow.z)).a;
        outRgb += u_tint.rgb * haloA * (1.0 - src.a) * min(glowStrength, 1.0) * 0.8 * shade;
    }

    fragColor = vec4(outRgb, outA * shade) * qt_Opacity;
}

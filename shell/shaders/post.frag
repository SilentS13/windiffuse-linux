#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 u_resolution;
    float u_brightness;
    float u_saturation;
    float u_blurLevel;
    float u_glass;
    float u_numSegments;
    vec2 u_pixel;
    float u_ditherFrame;
    float u_grainAmount;
    float u_grainSize;
    vec2 u_grainOffset;
};

layout(binding = 1) uniform sampler2D src;

// Triangular +-1 LSB dither, fixed in screen space so it does not shimmer.
float ditherHash(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec3 finish(vec3 rgb) {
    float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    return max(vec3(0.0), mix(vec3(luma), rgb, u_saturation));
}

float grainCell(vec2 cell) {
    return ditherHash(cell) + ditherHash(cell + vec2(53.71)) - 1.0;
}

float filmGrain(vec2 pixel) {
    vec2 p = (pixel - 0.5) / max(u_grainSize, 1.0) + u_grainOffset;
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = grainCell(i);
    float b = grainCell(i + vec2(1.0, 0.0));
    float c = grainCell(i + vec2(0.0, 1.0));
    float d = grainCell(i + vec2(1.0, 1.0));
    float n = mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    vec2 w = u * u + (1.0 - u) * (1.0 - u);
    return n * inversesqrt(w.x * w.y);
}

vec4 sampleBlur(vec2 uv) {
    vec2 step1 = (vec2(u_blurLevel) + 0.5) / u_resolution;
    vec2 step2 = vec2(-step1.x, step1.y);
    return texture(src, uv + step1) * 0.25
         + texture(src, uv - step1) * 0.25
         + texture(src, uv + step2) * 0.25
         + texture(src, uv - step2) * 0.25;
}

// Fluted-glass post pass from Diffuse: split the frame into vertical bands and
// log-compress each one back toward its left edge, then add rim light.
vec4 sampleGlass(vec2 uv) {
    const float inputOutputRatio = 1.8;
    const float overlap = 0.8;
    const float lightStrength = 0.10;

    float segmentWidth = 1.0 / u_numSegments;
    float inputSegmentWidth = segmentWidth * inputOutputRatio;
    float overlapWidth = segmentWidth * overlap;

    float segmentIndex = floor(uv.x / segmentWidth);
    float segmentStart = segmentIndex * segmentWidth;
    float localUVx = (uv.x - segmentStart) / segmentWidth;

    float compressedX = log(1.0 + localUVx * 9.0) / log(10.0);
    float inputSegmentStart = segmentIndex * (inputSegmentWidth - overlapWidth);
    vec2 inputUV = vec2(inputSegmentStart + compressedX * inputSegmentWidth, uv.y);

    vec4 color = texture(src, inputUV);
    // Match Diffuse's top vignette: Qt's qt_TexCoord0.y is y-down (0 = top),
    // while the original OpenGL shader had 1.0 at the top.
    float gradY = 1.0 - uv.y;
    float gradientStrength = smoothstep(0.8, 1.0, gradY);
    color = mix(color, vec4(0.0, 0.0, 0.0, 0.5), gradientStrength * 0.5);
    float rightGradientStrength = smoothstep(0.8, 1.0, localUVx);
    color = mix(color, vec4(0.0, 0.0, 0.0, rightGradientStrength), rightGradientStrength * lightStrength);
    float leftGradientStrength = smoothstep(0.1, 0.0, localUVx);
    color = mix(color, vec4(1.0, 1.0, 1.0, leftGradientStrength), leftGradientStrength * lightStrength);
    return color;
}

void main() {
    vec4 c = u_glass > 0.5 ? sampleGlass(qt_TexCoord0)
           : u_blurLevel > 0.0 ? sampleBlur(qt_TexCoord0)
           : texture(src, qt_TexCoord0);
    c.rgb = finish(c.rgb * (1.0 + u_brightness));
    // The 8-bit back buffer quantizes smooth gradients into steps. On an
    // ultra-low-contrast field each level spans >100px, and a weak +-1 LSB
    // dither only flips ~12% of pixels at the plateau edge, so the step still
    // reads as a band. Per-channel decorrelated triangular dither at +-2 LSB
    // keeps the longest flat run near the dither cell size instead of the
    // band width, which removes it for both the eye and static screenshots.
    vec2 pixel = floor(qt_TexCoord0 * u_pixel);
    if (u_grainAmount > 0.0) {
        float luma = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
        float response = mix(0.45, 1.0, smoothstep(0.0, 0.25, luma))
                       * mix(1.0, 0.5, smoothstep(0.55, 1.0, luma));
        c.rgb = max(vec3(0.0), c.rgb + filmGrain(pixel) * u_grainAmount * response);
    }
    // A per-frame shift turns the dither into temporal noise: on the live screen
    // the eye averages successive frames, so even the ~13px residual plateau of
    // the static pattern disappears. On a still screenshot it is still +-2 LSB.
    vec2 dpixel = pixel + vec2(u_ditherFrame * 13.0, u_ditherFrame * 7.0);
    vec3 n = vec3(
        ditherHash(dpixel)                    + ditherHash(dpixel + vec2(71.37,   0.0)) - 1.0,
        ditherHash(dpixel + vec2(0.0, 71.37)) + ditherHash(dpixel + vec2(71.37,  71.37)) - 1.0,
        ditherHash(dpixel + vec2(0.0,142.74)) + ditherHash(dpixel + vec2(71.37, 142.74)) - 1.0
    );
    c.rgb = clamp(c.rgb + n * (2.0 / 255.0), 0.0, 1.0);
    fragColor = vec4(c.rgb, 1.0) * qt_Opacity;
}

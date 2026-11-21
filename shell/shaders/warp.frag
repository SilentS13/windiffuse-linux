#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 u_resolution;
    float u_timeScaled;
    float u_scale;
    float u_border;
    float u_preCompute;
};

layout(binding = 1) uniform sampler2D src;
layout(binding = 2) uniform sampler2D u_rand;

// Port of Diffuse's noise.frag: two rounds of domain-warped fbm decide where
// on the album image each pixel samples. With u_preCompute the fbm reads a
// small noise texture instead of hashing every pixel (iGPU-friendly).
float hash(vec2 st) {
    float a = 12.9898;
    float b = 78.233;
    float c = 43758.5453;
    float dt = dot(st, vec2(a, b));
    float sn = mod(dt, 3.14);
    return fract(sin(sn) * c);
}

float noiseValue(vec2 st) {
    if (u_preCompute > 0.5)
        return texture(u_rand, st / 8.0).r;
    vec2 i = floor(st);
    vec2 f = fract(st);
    float a = hash(i);
    float b = hash(i + vec2(1.0, 0.0));
    float c = hash(i + vec2(0.0, 1.0));
    float d = hash(i + vec2(1.0, 1.0));
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(a, b, u.x) + (c - a) * u.y * (1.0 - u.x) + (d - b) * u.x * u.y;
}

float fbm(vec2 st) {
    float v = 0.0;
    float a = 0.5;
    vec2 shift = st * 0.5;
    mat2 rot = mat2(cos(0.5), sin(0.5), -sin(0.5), cos(0.5));
    for (int i = 0; i < 3; ++i) {
        v += a * noiseValue(st);
        st = rot * st * 1.3 + shift;
        a *= 0.5;
    }
    return v;
}

vec2 mirrorUV(vec2 p) {
    p = mod(p, 2.0);
    return mix(p, 2.0 - p, step(1.0, p));
}

void main() {
    vec2 uv = qt_TexCoord0;
    if (u_resolution.x > u_resolution.y)
        uv.x *= u_resolution.x / u_resolution.y;
    else
        uv.y /= u_resolution.x / u_resolution.y;

    vec2 q = vec2(fbm(uv + vec2(u_timeScaled * 0.1, cos(u_timeScaled))),
                  fbm(uv + vec2(u_timeScaled * 0.1, u_timeScaled)));
    vec2 r = vec2(fbm(0.5 * uv + 2.0 * q + vec2(u_timeScaled * 0.05, 0.0)),
                  fbm(0.5 * uv + 2.0 * q + vec2(u_timeScaled * 0.1, 0.0)));

    r = (r - vec2(0.5)) * (u_scale + u_border) + vec2(0.5);
    fragColor = texture(src, mirrorUV(r)) * qt_Opacity;
}

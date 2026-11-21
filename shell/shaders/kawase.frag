#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 u_resolution;
    float u_level;
    float u_brightness;
};

layout(binding = 1) uniform sampler2D src;

// Port of Diffuse's Kawase blur pass, used both for the album-art soften
// buildup and as the final "blur" post-processing mode.
void main() {
    vec2 step1 = (vec2(u_level) + 0.5) / u_resolution;
    vec2 step2 = vec2(-step1.x, step1.y);
    vec4 c = texture(src, qt_TexCoord0 + step1) * 0.25
           + texture(src, qt_TexCoord0 - step1) * 0.25
           + texture(src, qt_TexCoord0 + step2) * 0.25
           + texture(src, qt_TexCoord0 - step2) * 0.25;
    c.rgb *= (1.0 + u_brightness);
    fragColor = vec4(c.rgb, 1.0) * qt_Opacity;
}

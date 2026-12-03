#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float u_fade;
};

layout(binding = 1) uniform sampler2D artA;
layout(binding = 2) uniform sampler2D artB;

// Port of Diffuse's fade.frag. The blend is time-based: every pixel follows the
// same eased curve, so the whole image shifts colour together instead of
// regions with small differences finishing early and leaving moving contours.
void main() {
    vec4 a = texture(artA, qt_TexCoord0);
    vec4 b = texture(artB, qt_TexCoord0);
    fragColor = vec4(mix(a.rgb, b.rgb, u_fade), 1.0) * qt_Opacity;
}

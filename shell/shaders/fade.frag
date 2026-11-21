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

// Port of Diffuse's fade.frag: converge fast where the two albums differ,
// briefly hold where they are already nearly identical.
void main() {
    vec4 a = texture(artA, qt_TexCoord0);
    vec4 b = texture(artB, qt_TexCoord0);
    float diff = length(a.rgb - b.rgb);
    float t = max(u_fade, min(0.01 / max(diff, 0.0001), 1.0));
    fragColor = vec4(mix(a.rgb, b.rgb, t), 1.0) * qt_Opacity;
}

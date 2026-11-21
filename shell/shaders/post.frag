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
};

layout(binding = 1) uniform sampler2D src;

vec3 finish(vec3 rgb) {
    float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    return max(vec3(0.0), mix(vec3(luma), rgb, u_saturation));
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
    float gradientStrength = smoothstep(0.8, 1.0, uv.y);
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
    fragColor = vec4(c.rgb, 1.0) * qt_Opacity;
}

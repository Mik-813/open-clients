#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float grain;
    float intensity;
    float mono;
    vec2 resolution;
};

float hash(vec3 p) {
    p = fract(p * vec3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

void main() {
    vec2 cell = floor(qt_TexCoord0 * resolution / max(grain, 1.0));
    float t = floor(time);
    float n = hash(vec3(cell, t));
    vec3 rgb = mono > 0.5
        ? vec3(n)
        : vec3(n, hash(vec3(cell + 17.0, t)), hash(vec3(cell + 43.0, t)));
    // Premultiplied alpha.
    float a = intensity * qt_Opacity;
    fragColor = vec4(rgb * a, a);
}

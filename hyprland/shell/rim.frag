#version 440
// The light on a glass edge, as Liquid Greeter draws it: a main light from the
// upper left and a weaker one from the opposite side.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    vec2 size;
};

void main() {
    vec2 at = (qt_TexCoord0 - 0.5) * size;
    vec2 q = abs(at) - size * 0.5 + radius;
    float inset = radius - length(max(q, 0.0)) - min(max(q.x, q.y), 0.0);
    vec2 outward = sign(at) * (q.x > 0.0 && q.y > 0.0 ? normalize(q) : q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));

    float top = pow(max(0.0, dot(outward, normalize(vec2(-0.58, -1.0)))), 3.0);
    float bottom = pow(max(0.0, dot(outward, normalize(vec2(0.70, 1.0)))), 4.0);
    float line = exp(-max(0.0, inset - 0.5) / 0.9);
    float glow = exp(-inset / 5.0);
    float light = line * (0.16 + 0.70 * top + 0.42 * bottom) + glow * (0.10 * top + 0.05 * bottom);
    fragColor = vec4(light * clamp(inset + 0.5, 0.0, 1.0) * qt_Opacity);
}

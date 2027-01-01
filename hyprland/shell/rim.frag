#version 440
// The light on a glass edge, the same as on the window controls: a fine line
// from above with an echo from below. In the light style a dark line around it
// sets the glass off from a bright wallpaper.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    vec2 size;
    float day;
};

float facing(float x) { x = clamp((x - 0.17) / 0.83, 0.0, 1.0); return x / (2.0 - x); }

void main() {
    vec2 at = (qt_TexCoord0 - 0.5) * size;
    vec2 q = abs(at) - size * 0.5 + radius;
    float inset = radius - length(max(q, 0.0)) - min(max(q.x, q.y), 0.0);
    vec2 outward = sign(at) * (q.x > 0.0 && q.y > 0.0 ? normalize(q) : q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));

    float key = facing(-outward.y), fill = facing(outward.y), deep = inset - 0.6 * day;
    float light = (1.0 - smoothstep(0.5, 1.6, deep)) * (0.06 + 0.24 * key + 0.17 * fill) + exp(-max(deep, 0.0) / 3.0) * (0.03 * key + 0.05 * fill);
    light *= mix(1.0, 2.2, day);
    float outline = 0.2 * day * (1.0 - smoothstep(0.2, 1.1, inset));
    vec4 edge = vec4(light) * (1.0 - outline) + vec4(0.0, 0.0, 0.0, outline);
    fragColor = edge * clamp(inset + 0.5, 0.0, 1.0) * qt_Opacity;
}

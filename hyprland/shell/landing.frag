#version 440
// A pane with a light edge. Over the dragged window only the edge remains: the
// layer is above all windows, but should look as if it were below that one.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    vec2 size;
    vec4 hole; // x, y, width, height
};

float outside(vec2 at, vec2 extent) {
    vec2 q = abs(at) - extent * 0.5 + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

void main() {
    vec2 at = qt_TexCoord0 * size;
    float pane = outside(at - size * 0.5, size);
    float window = outside(at - hole.xy - hole.zw * 0.5, hole.zw);
    float clear = clamp(window + 0.5, 0.0, 1.0);
    float light = mix(0.16 * clear, 0.45 + 0.35 * clear, smoothstep(-2.5, -1.5, pane));
    fragColor = vec4(light) * clamp(0.5 - pane, 0.0, 1.0) * qt_Opacity;
}

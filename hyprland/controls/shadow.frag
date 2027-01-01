#version 300 es
precision highp float;

// Lengths are pixels, positions count from the middle of the window.
in vec2 v_texcoord;
out vec4 color;

uniform vec2 quad, middle, size; // size: half of the window's
uniform vec2 corner;             // radius, power
uniform vec3 far, near;          // alpha, offset, sigma
uniform float alpha;

float erf(float x) {
    float a = abs(x), b = 1. + a * (.278393 + a * (.230389 + a * (.000972 + a * .078108)));
    b *= b;
    return sign(x) * (1. - 1. / (b * b));
}
float across(float x, float h, float s) { return .5 * (erf((x + h) / s) - erf((x - h) / s)); }
float outside(vec2 p) {
    vec2 q = abs(p) - size + corner.x, c = max(q, 0.);
    return pow(pow(c.x, corner.y) + pow(c.y, corner.y), 1. / corner.y) + min(max(q.x, q.y), 0.) - corner.x;
}

void main() {
    vec2 p = v_texcoord * quad - middle;
    float s = far.z * 1.4142;
    float wide = far.x * across(p.x, size.x, s) * across(p.y - far.y, size.y, s);
    float tight = near.x * .5 * (1. - erf(outside(p - vec2(0., near.y)) / (near.z * 1.4142)));
    float a = (1. - (1. - wide) * (1. - tight)) * alpha;
    // So long a slope shows steps without noise.
    a += (fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(.06711056, .00583715)))) - .5) / 255. * step(.001, a);
    color = vec4(0., 0., 0., clamp(a, 0., 1.) * clamp(outside(p) + .5, 0., 1.));
}

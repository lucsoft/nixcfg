#version 300 es
precision highp float;

// Lengths are pixels, positions count from the quad's top left corner.
in vec2 v_texcoord;
out vec4 color;

uniform sampler2D tex;      // a copy of what is behind, 1:1
uniform vec2 quad, source;  // the quad's size, its place in the copy
uniform vec4 valid;         // the part of the copy that is filled
uniform vec4 pill;          // centre, half size
uniform vec4 lens;          // rim width, bend, blur, tint
uniform vec3 shadow;        // alpha, offset, sigma
uniform vec3 light;         // at the pointer: position, strength
uniform float flash, scale, alpha;
uniform vec4 spot;          // behind the hot button: position, radius, alpha
uniform float red;
uniform vec4 icons;         // x of the middle one, distance, size of a unit, alpha
uniform bool title;
uniform sampler2D text;
uniform vec4 label;         // position, size

float erf(float x) {
    float a = abs(x), b = 1. + a * (.278393 + a * (.230389 + a * (.000972 + a * .078108)));
    b *= b;
    return sign(x) * (1. - 1. / (b * b));
}
vec4 behind(vec2 p) { return textureLod(tex, clamp(p + source, valid.xy, valid.zw) / vec2(textureSize(tex, 0)), 0.); }
float line(vec2 p, vec2 a, vec2 b) {
    vec2 d = b - a;
    return length(p - a - d * clamp(dot(p - a, d) / dot(d, d), 0., 1.));
}
float box(vec2 p, vec2 a, vec2 b, float r) {
    vec2 q = abs(p - (a + b) / 2.) - (b - a) / 2. + r;
    return length(max(q, 0.)) + min(max(q.x, q.y), 0.) - r;
}
float ink(float d, float unit) { return clamp(.5 - d * unit, 0., 1.); }

float floating(vec2 p, float u) {
    p += vec2(.3, .4);
    float back = ink(abs(box(p, vec2(-6., -5.), vec2(2.8, 2.2), 2.) + .8) - .8, u) * .6;
    back *= 1. - ink(box(p, vec2(-2.6, -1.8), vec2(6.6, 5.8), 2.6), u);
    return max(back, ink(box(p, vec2(-1.6, -.8), vec2(6.2, 5.4), 2.), u));
}
float fullscreen(vec2 p, float u) {
    if (p.x - p.y < 0.) p = -p;     // both arrows are the same
    float d = min(line(p, vec2(.9, -5.), vec2(5., -5.)), line(p, vec2(5., -5.), vec2(5., -.9)));
    return ink(min(d, line(p, vec2(4.8, -4.8), vec2(1.5, -1.5))) - .8, u);
}
float cross_(vec2 p, float u) {
    p = abs(p);
    return ink(line(p, vec2(0.), vec2(4.)) - .93, u);
}

void main() {
    vec2 p = v_texcoord * quad, d = p - pill.xy;
    d.x -= clamp(d.x, pill.w - pill.z, pill.z - pill.w);
    float far = length(d), inside = pill.w - far, glass = clamp(inside + .5, 0., 1.);
    vec2 o = far > .001 ? d / far : vec2(0.);

    // One Gaussian across the pill is enough: it is much longer than high.
    float y = length(d - vec2(0., shadow.y)) - pill.w, s = shadow.z * 1.4142;
    float dark = shadow.x * .5 * (erf((y + 2. * pill.w) / s) - erf(y / s));
    if (glass <= 0.) { color = vec4(0., 0., 0., dark * alpha); return; }

    // The rim is a quarter round and bends what is behind it.
    float u = 1. - clamp(inside / lens.x, 0., 1.);
    float bend = (1. - sqrt(max(0., 1. - u * u))) * lens.y;
    vec4 c = vec4(0.);
    float weight = 0., luma = 0.;
    for (int i = 0; i < 16; i++) {
        float r = sqrt((float(i) + .5) / 16.) * 2., a = float(i) * 2.39996, w = exp(-r * r * .5);
        vec2 at = p + vec2(cos(a), sin(a)) * r * lens.z;
        vec4 g = behind(at - o * bend);
        c += w * vec4(behind(at - o * bend * .92).r, g.g, behind(at - o * bend * 1.08).b, g.a);
        weight += w;
        vec2 over = vec2((float(i) + .5) / 8. - 1., mod(float(i), 2.) - .5);
        luma += dot(behind(pill.xy + over * pill.zw).rgb, vec3(.3, .59, .11)) / 16.;
    }
    c /= weight;
    c.rgb = mix(vec3(dot(c.rgb, vec3(.3, .59, .11))), c.rgb, 1.2);
    c.rgb *= 1. - .6 * smoothstep(.4, .95, luma);   // white on white could not be read
    c = mix(c, vec4(.30, .30, .34, 1.), lens.w);

    float main_ = pow(max(0., dot(o, vec2(-.58, -1.)) / 1.156), 3.), counter = pow(max(0., dot(o, vec2(.7, 1.)) / 1.22), 4.);
    float deep = max(inside, 0.) / scale;
    float rim = exp(-max(0., deep - .6)) * (.17 + .66 * main_ + .42 * counter) + exp(-deep / 5.) * (.12 * main_ + .06 * counter);
    vec2 away = (p - light.xy) / (46. * scale);
    float glow = light.z * (.13 * exp(-dot(away, away)) + .05) + flash;
    c.rgb = clamp(c.rgb + rim, 0., 1.);
    c.rgb += glow * (1. - .5 * c.rgb);

    float m = ink(distance(p, spot.xy) - spot.z, 1.) * spot.w;
    c.rgb = mix(c.rgb, mix(vec3(1.), vec3(.96, .22, .19), red), m);

    if (title) {
        vec2 t = (p - label.xy) / label.zw;
        m = all(greaterThan(t, vec2(0.))) && all(lessThan(t, vec2(1.))) ? texture(text, t).a : 0.;
    } else {
        vec2 q = (p - vec2(icons.x, pill.y)) / icons.z;
        float step_ = icons.y / icons.z;
        m = q.x < -step_ / 2. ? floating(q + vec2(step_, 0.), icons.z) : q.x < step_ / 2. ? fullscreen(q, icons.z) : cross_(q - vec2(step_, 0.), icons.z);
    }
    c.rgb = mix(c.rgb, vec3(1.), m * icons.w);
    c = vec4(min(c.rgb, 1.), 1.) * max(c.a, m);

    color = (c * glass + vec4(0., 0., 0., dark * (1. - glass))) * alpha;
}

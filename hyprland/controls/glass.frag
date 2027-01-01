#version 300 es
precision highp float;

// Lengths are pixels, positions count from the quad's top left corner.
in vec2 v_texcoord;
out vec4 color;

uniform sampler2D tex;      // a copy of what is behind, 1:1
uniform vec2 quad, source;  // the quad's size, its place in the copy
uniform vec4 valid;         // the part of the copy that is filled
uniform vec4 pill;          // centre, half size
uniform vec4 lens;          // rim width, bend, softness, reach outwards
uniform vec3 shadow;        // alpha, offset, sigma
uniform vec3 light;         // at the pointer: position, strength
uniform float flash, scale, alpha;
uniform float day;          // 0 dark glass and white ink, 1 light glass and black ink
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
const vec3 LUMA = vec3(.2126, .7152, .0722);
float curve(float t) { t = clamp(t, 0., 1.); return 1. - sqrt(t * (2. - t)); }
float facing(float x) { x = clamp((x - .17) / .83, 0., 1.); return x / (2. - x); }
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
    dark = max(dark, .3 * (1. - smoothstep(0., 1.5 * scale, -inside)));   // a fine dark outline
    if (glass <= 0.) { color = vec4(0., 0., 0., dark * alpha); return; }

    // The rim is a quarter round. It shows what lies further in, mirrored and
    // sharp, over a very soft copy: that pair is what reads as glass.
    vec4 sharp = vec4(0.), soft = vec4(0.), outer = vec4(0.);
    for (int i = 0; i < 4; i++) {       // the bend squeezes the picture, so sample it finer
        float at = max(inside + (float(i) - 1.5) * .25, 0.);
        float b = curve(at / lens.x) * lens.y;
        vec2 q = p - o * (at - inside);
        vec4 g = behind(q - o * b);
        sharp += vec4(behind(q - o * b * .95).r, g.g, behind(q - o * b * 1.05).b, g.a) / 4.;
    }
    float bend = curve(inside / lens.x) * lens.y, reach = curve(inside / lens.w) * lens.w;
    float weight = 0., luma = 0.;
    for (int i = 0; i < 48; i++) {
        float r = sqrt((float(i) + .5) / 48.) * 2.2, a = float(i) * 2.39996, w = exp(-r * r * .5);
        vec2 at = vec2(cos(a), sin(a)) * r * lens.z;
        soft += w * behind(p - o * bend + at);
        outer += w * behind(p + o * reach + at * .5);
        weight += w;
        vec2 over = vec2((float(i) + .5) / 24. - 1., mod(float(i), 3.) * .5 - .5);
        luma += dot(behind(pill.xy + over * pill.zw).rgb, LUMA) / 48.;
    }
    soft /= weight;
    outer /= weight;
    vec4 c = mix(mix(sharp, mix(min(sharp, soft), max(sharp, soft), day), .8), soft, .4);
    c = mix(c, outer, .5 * (1. - smoothstep(0., lens.w, inside)));

    // Dark glass dims bright things and lifts black a little, light glass lifts
    // all of it, so that the ink stays readable on both.
    float l = dot(c.rgb, LUMA), dim = .94 * (1. - l * mix(.5, .68, smoothstep(.35, .7, luma)));
    vec3 night = mix(vec3(l), c.rgb, 1.3 + .3 * (1. - dim)) * dim + .07 * c.a;
    vec3 noon = (mix(vec3(l), c.rgb, 1.25) * .58 + .4 * c.a) * .8 + .2 * c.a;
    c.rgb = mix(night, noon, day);

    // Light from above and its echo from below, one point wide.
    float deep = max(inside, 0.) / scale, key = facing(-o.y), fill = facing(o.y);
    float rim = (1. - smoothstep(.5, 1.6, deep)) * (.04 + .17 * key + .13 * fill) + exp(-deep / 3.) * (.03 * key + .05 * fill);
    c.rgb = clamp(c.rgb + rim * mix(.6 + .8 * l, 2.2, day), 0., 1.);
    vec2 away = (p - light.xy) / (46. * scale);
    float glow = light.z * (.13 * exp(-dot(away, away)) + .05) + flash;
    c.rgb = clamp(c.rgb + rim, 0., 1.);
    c.rgb += glow * (1. - .5 * c.rgb);

    float m = ink(distance(p, spot.xy) - spot.z, 1.) * spot.w;
    c.rgb = mix(c.rgb, mix(vec3(1. - day), vec3(.96, .22, .19), red), m * mix(1., mix(.6, 1., red), day));

    float burning = red * clamp(m * 2., 0., 1.);    // ink on the red stays white
    if (title) {
        vec2 t = (p - label.xy) / label.zw;
        m = all(greaterThan(t, vec2(0.))) && all(lessThan(t, vec2(1.))) ? texture(text, t).a : 0.;
    } else {
        vec2 q = (p - vec2(icons.x, pill.y)) / icons.z;
        float step_ = icons.y / icons.z;
        m = q.x < -step_ / 2. ? floating(q + vec2(step_, 0.), icons.z) : q.x < step_ / 2. ? fullscreen(q, icons.z) : cross_(q - vec2(step_, 0.), icons.z);
    }
    vec3 paint = mix(vec3(1.), vec3(.07), day * (1. - burning));
    c.rgb = mix(c.rgb, paint, m * icons.w);
    c = vec4(min(c.rgb, 1.), 1.) * max(c.a, m);

    color = (c * glass + vec4(0., 0., 0., dark * (1. - glass))) * alpha;
}

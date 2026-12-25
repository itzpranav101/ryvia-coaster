#include <metal_stdlib>
using namespace metal;

constant int LIGHTS = 16;
constant int MOST = 4;

struct Coaster {
    float4 place;
    float4 show;
    float4 led[16];
};
struct Frame {
    float4x4 viewProj;
    float4 eye;
    float4 right, up, ahead;
    float4 shift;
    float4 room;
    float4 dial;
    float4 dialColour;
    float4 skyTop, skyLow;
    float4 paper;
    float4 shape;
    float4 wave;
    float4 drop;
    float4 water;
    float4 pulse;
    float4 day;
};

static float step3(float t) { t = saturate(t); return t * t * (3 - 2 * t); }
static float smoothMax(float a, float b, float k) { float h = max(k - abs(a - b), 0.f) / k; return max(a, b) + h * h * k * .25f; }
static float outline(float2 p) { const float R = 42, q = 13.5f; float2 a = abs(p) - q; return length(max(a, 0.f)) + min(max(a.x, a.y), 0.f) - R; }
static float rimHeight(float2 p, float r) { float c = 2 * abs(p.x * p.y) / max(r * r, 1.f); c = c * c * (1.6f - .6f * c); return 10.7f + (4.5f + 8 * c) * step3((r - 42) / (14 + 5 * c)); }
static float shellDistance(float3 p) {
    float r = length(p.xy), s = smoothMax((p.z - rimHeight(p.xy, r)) * .72f, outline(p.xy), 7);
    s = smoothMax(s, 2.6f - p.z, 2.5f);
    return smoothMax(s, 42.35f - r, .8f);
}

static float3 melted(float3 p, constant Frame &f) {
    float r = max(length(p.xy), 1e-3f), a = atan2(p.y, p.x), over = max(p.z - 10.7f, 0.f), b = f.shape.z; float2 u = p.xy / r;
    float solid = min(p.z, 10.7f) + over * f.shape.w + f.wave.x * sin(2 * a - f.wave.y) * saturate(over / 5);
    float wide = 56; for (int i = 0; i < 4; i++) wide -= outline(u * wide);
    float across = (min((r - 42.35f) / (wide - 42.35f), 1.f) * 2 - 1) * 1.65f, low = step3((8.6f - p.z) / 3);
    float z = mix(10.72f + b * 1.05f * mix(cos(across), -.08f, low), solid, f.shape.x);
    return float3(u * mix(max(f.shape.y + b * mix(sin(across), 1.f, low), .02f), r, f.shape.x), z);
}
static float steep(float r, constant Frame &f) {
    float t = f.water.y, front = f.shape.y + 1.5f; if (f.water.x <= .001f) return 0;
    return f.water.x * .34f * cos(1.05f * r - 11.5f * t) * smoothstep(front, front - 6, r) * smoothstep(-1.f, 2.5f, r) * exp(-max(front - r, 0.f) / 16);
}
static float dropDistance(float3 p, constant Frame &f) {
    if (f.drop.w < .01f) return 1e3f;
    float3 s = float3(1 / sqrt(f.wave.z), 1 / sqrt(f.wave.z), f.wave.z), q = (p - f.drop.xyz) / s; return (length(q) - f.drop.w) * min(s.x, s.z);
}
static float beadDistance(float3 p, constant Frame &f) {
    if (f.shape.z < .01f) return 1e3f;
    return length(float2(length(p.xy) - f.shape.y, p.z - 10.75f)) - f.shape.z * mix(1.02f, 1.6f, f.shape.x);
}

static float3 film(float3 x) { return saturate(x * (2.51f * x + .03f) / (x * (2.43f * x + .59f) + .14f)); }
static float3 unfilm(float3 y) { y = min(y, .985f); float3 a = 2.51f - 2.43f * y, b = .59f * y - .03f; return (b + sqrt(b * b + .56f * a * y)) / (2.1f * a); }

static float3 asked(float3 l) { const float m = max(max(l.r, l.g), max(l.b, 1e-4f)); return m * pow(max(l, 0.f) / m, float3(.846f)); }
static float3 filmed(float3 l) { return asked(l); }
constant float3x3 TO_EYE = {{.4122215f, .2119035f, .0883025f}, {.5363325f, .6806995f, .2817188f}, {.0514460f, .1073970f, .6299787f}};
constant float3x3 FROM_EYE = {{4.0767417f, -1.2684380f, -.0041961f}, {-3.3077116f, 2.6097574f, -.7034186f}, {.2309699f, -.3413194f, 1.7076147f}};
static float3 lightOn(float3 full, float shade, float3 lit, float most, float hold = 0) {
    const float3 ground = full * shade;
    const float much = max(max(lit.r, lit.g), max(lit.b, 1e-4f)), room = max(ground.r, max(ground.g, ground.b));
    const float3 pure = lit / much * mix(min(room, most), most, 1 - exp(-5 * much));
    const float share = much / (much + (hold > 0 ? hold : .50f * room + .06f));
    const float3 e = mix(pow(TO_EYE * mix(ground, full, 1 - exp(-7 * much)), 1 / 3.f), pow(TO_EYE * pure, 1 / 3.f), share); return max(FROM_EYE * (e * e * e), 0.f);
}

static float box(float3 d, float3 c, float3 t, float2 half_, float soft) {
    float3 b = cross(c, t); float k = dot(d, c); if (k <= .02f) return 0;
    float2 q = abs(float2(dot(d, t), dot(d, b)) / k) - half_;
    return smoothstep(soft, -soft, q.x) * smoothstep(soft, -soft, q.y);
}
static float cards(float3 d, float soft, constant Frame &f) {
    float2 a = d.xy / max(length(d.xy), .05f); float hill = .5f + .5f * (a.x * a.x - a.y * a.y) * .6f + a.x * a.y * .8f; hill *= hill * hill;
    float top = .20f + .42f * hill, low = d.z > 0 ? smoothstep(top + soft, top - .10f - soft, d.z) : .16f * smoothstep(-.95f, -.10f, d.z) + .84f * smoothstep(-.20f - soft, -.02f, d.z);
    return max(.97f * low, .92f * smoothstep(.30f, .82f, dot(d, f.ahead.xyz)));
}
static float3 flagged(float3 d, float rough, constant Frame &f) {
    float soft = .04f + rough * 1.3f, u = d.z;
    float3 c = mix(mix(float3(.55f, .565f, .60f), float3(1.02f, 1.03f, 1.05f), smoothstep(.10f, .48f, u)), mix(float3(.17f, .18f, .205f), float3(1.25f, 1.26f, 1.28f), smoothstep(-.34f, .40f, dot(d.xy, f.right.xy * .80f + float2(.14f, -.21f)))), smoothstep(.52f, .93f, u));
    c += float3(2.9f, 2.88f, 2.82f) * box(d, normalize(float3(-.66f, .30f, .74f)), normalize(float3(.41f, .91f, 0)), float2(.62f, .30f), soft);
    c += float3(1.5f, 1.52f, 1.56f) * box(d, normalize(float3(.86f, .20f, .46f)), normalize(float3(-.23f, .97f, 0)), float2(.80f, .17f), soft);
    c += float3(1.2f, 1.22f, 1.25f) * box(d, normalize(float3(.10f, -.84f, .54f)), float3(1, 0, 0), float2(.85f, .20f), soft);
    return c * (1 - cards(d, soft, f)) + float3(.012f, .013f, .016f);
}
static bool byDay(constant Frame &f) { return f.day.x > 0 || f.day.y > 0 || f.day.w > 0; }
static float lamp(float3 d, float3 c, float3 t, float2 half_, float2 fade, float soft) {
    float3 b = cross(c, t); float k = dot(d, c); if (k <= .05f) return 0;
    float2 p = float2(dot(d, t), dot(d, b)) / k, q = abs(p) - half_, g = saturate(p / half_ * .5f + .5f);
    return smoothstep(soft, -soft, q.x) * smoothstep(soft, -soft, q.y) * mix(1.f, fade.x, g.x) * mix(1.f, fade.y, g.y);
}
template <bool DAY> static float3 studio(float3 d, float rough, constant Frame &f, bool passing = true) {
    const float night = f.room.x, on = f.room.y, soft = .012f + rough * 1.3f, u = d.z;
    float3 day = 0, dark = 0;
    if (night < 1) {
        float2 a = d.xy / max(length(d.xy), .05f); float hill = .5f + .5f * (a.x * a.x - a.y * a.y) * .5f + a.x * a.y * .9f; hill = saturate(hill); hill *= hill;
        day = mix(float3(.115f, .12f, .132f), float3(.36f, .37f, .392f), smoothstep(.05f, .80f, u));
        day *= 1.10f - .74f * smoothstep(.62f, 1.f, dot(d, normalize(float3(.86f, -.40f, .30f))));
        day += float3(1.0f, 1.0f, .99f) * smoothstep(.60f, 1.f, dot(d, normalize(float3(-.42f, -.30f, .86f))));
        day += float3(2.6f, 2.6f, 2.57f) * lamp(d, normalize(float3(-.36f, -.20f, .91f)), normalize(float3(.93f, -.12f, .34f)), float2(.62f, .27f), float2(.25f, .40f), soft + .05f);
        day += float3(5.2f, 5.15f, 5.05f) * lamp(d, normalize(float3(-.74f, .50f, .45f)), normalize(float3(.56f, .83f, 0)), float2(.72f, .19f), float2(.45f, .55f), soft);
        day += float3(3.0f, 3.05f, 3.15f) * lamp(d, normalize(float3(.80f, .44f, .40f)), normalize(float3(-.48f, .88f, 0)), float2(.62f, .11f), float2(.6f, .5f), soft);
        day += float3(2.6f, 2.62f, 2.65f) * lamp(d, normalize(float3(-.10f, -.90f, .43f)), float3(1, 0, 0), float2(1.0f, .10f), float2(.35f, .7f), soft);
        day += float3(1.6f, 1.6f, 1.6f) * lamp(d, normalize(float3(.18f, .86f, .48f)), float3(1, 0, 0), float2(.50f, .09f), float2(.3f, .6f), soft);
        float top = .05f + .20f * hill; day *= 1 - .93f * smoothstep(top + .05f + soft, top - .03f - soft, u);
    }
    if (night > 0) {
        dark = float3(.040f, .043f, .051f) * (.25f + 1.5f * step3(u));
        dark += float3(.86f, .885f, .94f) * (f.wave.w > 0 ? mix(.10f, 1.f, f.water.z) : 1.f) * lamp(d, normalize(float3(-.34f, .34f, .88f)), normalize(float3(.81f, .58f, 0)), float2(1.15f, .50f), float2(.20f, .34f), soft + .16f);
        dark += float3(3.0f, 3.06f, 3.2f) * lamp(d, normalize(float3(-.42f, .52f, .74f)), normalize(float3(.78f, .63f, 0)), float2(1.15f, .075f), float2(.35f, .8f), soft);
        dark += float3(.95f, 1.02f, 1.20f) * lamp(d, normalize(float3(.72f, .60f, .34f)), normalize(float3(-.64f, .77f, 0)), float2(.85f, .085f), float2(.5f, .7f), soft);
        dark += float3(.34f, .365f, .42f) * lamp(d, normalize(float3(.2f, -.86f, .47f)), float3(1, 0, 0), float2(1.1f, .13f), float2(.35f, .6f), soft);
        dark *= mix(.35f, 1.f, smoothstep(-.02f, .22f, u));
    }
    if (DAY && f.day.y > 0) day = mix(day, flagged(d, rough, f), f.day.y);
    float3 c = mix(day, dark, night) * on;
    if (passing && f.room.z > -2) {
        float a = dot(d, normalize(float3(cos(f.room.z * 1.9f + 1.2f), sin(f.room.z * 1.9f + 1.2f), .62f)));
        c += float3(2.6f, 2.7f, 2.9f) * smoothstep(.955f - rough * .3f, 1.f, a) * smoothstep(-1.6f, -.9f, f.room.z) * smoothstep(1.9f, 1.f, f.room.z);
    }
    return c;
}

constant float2 LED_AT[16] = {
    {-8.91f, -42.34f}, {-26.20f, -38.56f}, {-38.56f, -26.20f}, {-42.34f, -8.91f}, {-42.34f, 8.91f}, {-40.30f, 18.00f}, {-18.00f, 40.30f}, {-8.91f, 42.34f},
    {8.91f, 42.34f}, {26.20f, 38.56f}, {38.56f, 26.20f}, {42.34f, 8.91f}, {42.34f, -8.91f}, {38.56f, -26.20f}, {26.20f, -38.56f}, {8.91f, -42.34f}};

constant float MAP = 400;
struct GlowOut { float4 position [[position]]; float2 at; };
vertex GlowOut glowVertex(uint i [[vertex_id]]) { GlowOut o; o.at = float2((i << 1) & 2, i & 2) * 2 - 1; o.position = float4(o.at, 0, 1); return o; }
fragment float4 glowFragment(GlowOut in [[stage_in]], constant float4 *led [[buffer(0)]]) {
    float2 q = in.at * MAP; float3 g = 0;
    for (int i = 0; i < LIGHTS; i++) {
        float2 d = q - LED_AT[i] * 1.22f; float d2 = dot(d, d), near = 1 / (1 + d2 / 150);
        g += led[i].rgb * (1.5f * near * sqrt(sqrt(near)) + .055f / ((1 + d2 / 3400) * (1 + d2 / 16000)));
    }
    return float4(g * smoothstep(1.f, .78f, max(abs(in.at.x), abs(in.at.y))), 1);
}
using Glow = texture2d_array<float>;
static float3 spill(float2 p, constant Coaster &c, uint k, Glow glow, thread float &edge) {
    constexpr sampler smp(filter::linear, address::clamp_to_zero);
    float2 q = p - c.place.xy, own = float2(q.x * c.place.z + q.y * c.place.w, -q.x * c.place.w + q.y * c.place.z);
    edge = outline(own);
    float3 g = glow.sample(smp, float2(q.x, -q.y) / (2 * MAP) + .5f, k).rgb;
    return g * step3((edge + 9) / 7) * (.35f + .65f / (1 + max(edge, 0.f) * .02f)) * c.show.x;
}
static float marks(float2 q, constant Frame &f, thread float3 &colour) {
    float n = f.dial.z; if (f.dial.x <= .001f || n < 1) return 0;
    float r = length(q), turn = atan2(-q.x, -q.y) / 6.2831853f; turn = fract(turn + 1 + f.ahead.w);
    float m = turn * n, j = round(m), off = abs(m - j) * 6.2831853f / n * r; if (j > n - .5f) j = 0;
    bool longer = fmod(j, f.dial.w) < .5f;
    float grow = f.dialColour.w, wide = longer ? .42f : .24f, from = longer ? 69.5f : 72.6f, to = 77.5f;
    if (j < .5f) { wide *= 1.9f; from -= 4; }
    from += (1 - grow) * -14; to += (1 - grow) * -14;
    float aa = fwidth(r) * .75f + .02f;
    float e = smoothstep(wide + aa, wide - aa, off) * smoothstep(from - aa, from + aa, r) * smoothstep(to + aa, to - aa, r);
    float lit = smoothstep(.55f, -.05f, j - f.dial.y * n - (j == 0 && f.dial.y > 0 ? 1 : 0));
    lit = f.dial.y <= 0 ? 0 : lit;
    float3 rest = mix(float3(.0f), float3(.075f, .078f, .086f), f.room.x);
    colour = mix(rest, mix(unfilm(asked(f.dialColour.rgb) * .90f), f.dialColour.rgb * 1.6f + .20f, f.room.x), lit);
    return e * f.dial.x * mix(mix(.34f, 1.f, lit), 1.f, f.room.x);
}
static float3 bare(constant Frame &f) { return f.paper.rgb * f.room.y * mix(float3(1), float3(.028f, .0295f, .035f), f.room.x); }
template <bool DAY> static float3 desk(float2 p, constant Frame &f, constant Coaster *cs, Glow map, float metal = 0) {
    const float night = f.room.x, on = f.room.y;
    const float3 light = float3(.028f, .0295f, .035f) * on; float3 glow = 0;
    float shade = 1; float3 pure = 0;
    int n = int(f.eye.w);
    for (int i = 0; i < n; i++) {
        float edge; float3 own_ = spill(p, cs[i], i, map, edge); float out_ = max(edge + 3, 0.f); glow += own_ * mix(1.f, .62f + .85f * exp(-out_ / 13.f), night); pure += own_ * (2.1f * exp(-out_ / 4.6f) + .20f * exp(-out_ / 17.f) + .020f);
        float2 q = p - cs[i].place.xy; float here = cs[i].show.x;
        float touch = exp(-max(edge + 4, 0.f) / 3.4f) * .80f + exp(-max(edge, 0.f) / 10.f) * .20f + exp(-max(edge, 0.f) / 34.f) * .09f;
        float2 w = q - float2(13, -9); float2 own = float2(w.x * cs[i].place.z + w.y * cs[i].place.w, -w.x * cs[i].place.w + w.y * cs[i].place.z);
        float cast = smoothstep(26.f, -14.f, outline(own)) * .10f;
        if (DAY && f.day.w > 0) here *= f.shape.x; else if (f.wave.w > 0) here *= mix(.45f, 1.f, f.shape.x);
        shade *= 1 - here * saturate(max(touch, 0.f) + cast * (1 - touch));
    }
    float3 c = f.paper.rgb * light * shade + min(f.paper.rgb, .17f) * glow * f.room.w;
    if (night < 1) {
        const float seen = metal > 0 ? metal : 1; const float3 white = film(f.paper.rgb * 1.05f) * on;
        c = mix(unfilm(lightOn(white * seen, shade, asked(pure), .955f, metal > 0 ? 1.7f : 0.f)), c, night);
    }
    if (DAY && f.day.y > 0) {
        const float most = 1 - exp(-3.2f * max(max(glow.r, glow.g), glow.b)); const float3 white = film(f.paper.rgb * 1.05f) * on;
        c = mix(c, unfilm(lightOn(white * pow(float3(max(shade, .04f)), float3(0, -.10f, -.26f) * (1 - most)), shade, filmed(pure * 1.3f + glow * .26f), .955f, metal > 0 ? .55f : 0.f)), f.day.y);
    }
    if (DAY && f.day.w > 0 && f.pulse.w > 0) {
        float r = length(p - cs[0].place.xy), d = r - f.pulse.w;
        float3 l = f.pulse.rgb * (d > 0 ? exp(-d * d / 60) : .60f * exp(-d * d / 110) + .40f * exp(d / 34)) * smoothstep(-2.f, 6.f, outline(p - cs[0].place.xy)); float m = max(max(l.r, l.g), max(l.b, 1e-4f));
        c = unfilm(film(c * 1.05f) * mix(float3(1), l / m, .62f * (1 - exp(-m * 2.6f))));
    } else if (f.wave.w > 0 && f.pulse.w > 0) {
        float r = length(p - cs[0].place.xy), d = r - f.pulse.w;
        c += f.pulse.rgb * f.paper.rgb * f.room.w * (d > 0 ? exp(-d * d / 90) : .35f * exp(-d * d / 160) + .65f * exp(d / 38)) * smoothstep(-2.f, 6.f, outline(p - cs[0].place.xy));
    }
    float3 mc = 0; float2 q = p - cs[clamp(int(f.shift.w + .5f), 0, max(n - 1, 0))].place.xy; float e = marks(q, f, mc);
    return mix(c, mix(mc, c + mc, f.room.x), e);
}

static float3 water(float2 at, float3 d, constant Frame &f) {
    float r = length(at), s = steep(r, f); float2 out_ = at / max(r, .5f);
    float3 n = normalize(float3(-out_ * s, 1)), w = reflect(d, n); w.z = abs(w.z) + 1e-3f;
    float fr = .028f + .97f * pow(1 - saturate(-dot(d, n)), 5.f);
    float3 calm = reflect(d, normalize(float3(-out_ * s * .30f, 1))); calm.z = abs(calm.z) + 1e-3f;
    float3 c = studio<false>(w, .05f, f, false) * fr * (.13f + .87f * saturate(abs(s) * 7)), p0 = float3(at, 10.75f), p = p0; float t = .05f, least = 1, away = length(f.eye.xyz - p0);
    for (int i = 0; i < 56 && t < 130; i++) {
        float3 x = p0 + calm * t; float h = min(dropDistance(x, f), beadDistance(x, f)), k = h / (t + away); if (k < least) { least = k; p = x; }
        if (h < .01f) break; t += max(h * .92f, .05f);
    }
    float seen = smoothstep(.0016f, .0003f, least);
    if (seen > 0) {
        float3 m; if (dropDistance(p, f) < beadDistance(p, f)) { float k = f.wave.z; m = normalize((p - f.drop.xyz) * float3(k, k, 1 / (k * k))); }
        else { float l = max(length(p.xy), .01f); m = normalize(float3(p.xy / l * (l - f.shape.y), p.z - 10.75f)); }
        const float facing = saturate(-dot(calm, m)); seen *= smoothstep(.04f, .42f, facing);
        float3 q = reflect(calm, m); q.z = abs(q.z); c = mix(c, studio<false>(q, mix(.40f, .05f, smoothstep(.1f, .7f, facing)), f) * float3(.935f, .93f, .915f) * (fr * .75f + .16f), seen);
    }
    if (f.pulse.w <= 0 && f.water.y > 0) {
        float age = f.water.y, front = f.shape.y, crest = pow(.5f + .5f * sin(1.05f * r - 11.5f * age), 6.f), in_ = smoothstep(front + 1, front - 5, r) * exp(-max(front - r, 0.f) / 13);
        c += f.pulse.rgb * (crest * in_ * .95f + .045f * smoothstep(front, front - 12, r) + 1.6f * exp(-r * r / (6 + 200 * age)) * exp(-7 * age) + .5f * exp(-abs(r - front) * .5f) * smoothstep(0.f, .1f, age));
    }
    return c;
}

static float3 page(float v, constant Frame &f) { return mix(f.skyLow.rgb, f.skyTop.rgb, smoothstep(0.f, 1.f, v)); }
static float3 page(float3 world, constant Frame &f) { float4 q = f.viewProj * float4(world, 1); return page(q.y / q.w * .5f + .5f, f); }
template <bool DAY> static float3 hazed(float3 c, float3 world, constant Frame &f) { return DAY && f.day.x > 0 ? mix(c, page(world, f), f.day.x) : c; }

constant float2 WINDOW = {-.89f, .405f};
static float crests(float r, constant Frame &f) {
    float t = f.water.y, front = f.shape.y + 1.5f, s = 0, a = 1.05f * r - 11.5f * t;
    if (f.water.x > .001f) s = f.water.x * 1.45f * sin(a) * exp(2.2f * (cos(a) - 1)) * smoothstep(front, front - 5, r) * smoothstep(0.f, 2.5f, r) * exp(-max(front - r, 0.f) / 22);
    if (f.day.z > .01f) { float x = (r - f.day.z - 1.4f) / 1.5f; s += .75f * x * exp(-x * x) * smoothstep(0.f, 4.f, f.day.z) * smoothstep(42.f, 36.f, f.day.z); }
    return s;
}
static float3 glaze(float2 at, float3 d, float3 room, float fine, constant Frame &f) {
    float r = length(at), s = crests(r, f), black = smoothstep(fine, -fine, r - f.day.z) * step(.01f, f.day.z); float2 out_ = at / max(r, .5f);
    const float look = -d.z, fr = .035f + .965f * pow(1 - saturate(look), 5.f);
    float shade = 0;
    if (f.drop.w > .01f) {
        float h = max(f.drop.z - 10.75f, 0.f), R = f.drop.w, wide = R * .75f + h * .30f; float2 a = at - f.drop.xy, b = a + WINDOW * h * .6f;
        shade = .85f * smoothstep(0.f, 1.6f, R) * R * R * max(h, R * .6f) / pow(dot(a, a) + max(h * h, R * R * .5f), 1.5f) + .42f * R * R / (wide * wide + R * R) * exp(-dot(b, b) / (2 * wide * wide));
    }
    if (f.shape.z > .01f) {
        float b = f.shape.z, e = abs(r - f.shape.y), g = abs(length(at + WINDOW * b * 1.3f) - f.shape.y), on = saturate(b / 1.2f);
        shade += on * (.50f * exp(-max(e - b * .7f, 0.f) / (b * .8f)) + .34f * exp(-g * g / (b * b * 1.6f)));
    }
    float lit = s * dot(out_, WINDOW) * .95f;
    float3 white = room * (1 + max(lit, 0.f)) * (1 - saturate(max(-lit, 0.f) + shade * (1 - saturate(-lit))) * float3(1.f, .90f, .78f));
    float3 n = normalize(float3(out_ * s, 1)), w = reflect(d, n); w.z = abs(w.z) + 1e-3f;
    float3 mirror = flagged(w, .03f, f);
    float3 c = mix(white, mirror + room * float3(.34f, .43f, .58f) * saturate(1 - mirror), saturate(fr * 1.6f) * saturate(abs(s) * 9));
    c += 1.6f * pow(saturate(dot(w, normalize(float3(WINDOW * .74f, .74f)))), 90.f) * saturate(abs(s) * 9);
    c = mix(c, float3(.004f, .0042f, .005f) + mirror * fr * mix(.30f, 1.f, saturate(abs(s) * 7)), black);
    float3 calm = reflect(d, normalize(float3(out_ * s * .12f, 1))); calm.z = abs(calm.z) + 1e-3f;
    float3 p0 = float3(at, 10.75f), p = p0; float t = .05f, least = 1, away = length(f.eye.xyz - p0);
    for (int i = 0; i < 56 && t < 130; i++) {
        float3 x = p0 + calm * t; float h = min(dropDistance(x, f), beadDistance(x, f)), k = h / (t + away); if (k < least) { least = k; p = x; }
        if (h < .01f) break; t += max(h * .92f, .05f);
    }
    float seen = smoothstep(.0016f, .0003f, least);
    if (seen > 0) {
        float3 m; if (dropDistance(p, f) < beadDistance(p, f)) { float k = f.wave.z; m = normalize((p - f.drop.xyz) * float3(k, k, 1 / (k * k))); }
        else { float l = max(length(p.xy), .01f); m = normalize(float3(p.xy / l * (l - f.shape.y), p.z - 10.75f)); }
        const float facing = saturate(-dot(calm, m)); seen *= smoothstep(.04f, .42f, facing);
        float3 q = reflect(calm, m), up = float3(q.xy, abs(q.z));
        float3 silver = mix(room * (1 - cards(q, .10f, f)), flagged(up, mix(.40f, .05f, smoothstep(.1f, .7f, facing)), f), smoothstep(-.10f, .05f, q.z)) * float3(.935f, .93f, .915f);
        silver *= 1 - (1 - black) * saturate(shade * 1.3f) * float3(.95f, .86f, .74f);
        if (dropDistance(p, f) < beadDistance(p, f)) seen *= mix(smoothstep(1.2f, 3.f, f.drop.w), 1.f, black);
        c = mix(c, silver, seen * mix(saturate(fr * .9f + .10f), saturate(fr * .75f + .16f), black));
    }
    return c;
}

struct DeskOut { float4 position [[position]]; float2 at; };
vertex DeskOut deskVertex(uint i [[vertex_id]]) { DeskOut o; o.at = float2((i << 1) & 2, i & 2) * 2 - 1; o.position = float4(o.at, 1, 1); return o; }

static bool blended(constant Frame &f) { return f.skyLow.w > 1.25f; }
static float grain(float2 p, float t) { return fract(52.9829189f * fract(dot(floor(p) + t * 7.3f, float2(.06711056f, .00583715f)))) - .5f; }
static float3 finish(float3 c, float2 px, constant Frame &f) {
    c = pow(film(c * 1.05f), 1 / 2.2f);
    if (blended(f)) return c;
    return c + grain(px, 0) * (1.6f / 255);
}
static float depth(float3 world, constant Frame &f) { return blended(f) ? dot(world - f.eye.xyz, f.ahead.xyz) : 1; }

static float3 daylight(float2 at, constant Frame &f, constant Coaster *cs, Glow map) {
    float2 s = at - f.shift.xy; float3 d = normalize(f.ahead.xyz + f.right.xyz * s.x * f.right.w + f.up.xyz * s.y * f.up.w), back = page(at.y * .5f + .5f, f), c = back, sea = back;
    if (f.day.x >= 1) return back;
    if (f.water.w < 1 && d.z < -.004f) {
        float2 p = f.eye.xy - d.xy * f.eye.z / d.z; float away = f.eye.w > 0 ? length(p - cs[0].place.xy) : 1e6f;
        float3 near = desk<true>(p, f, cs, map); c = mix(near, back + max(near - f.paper.rgb * f.room.y, 0.f), smoothstep(120.f, 330.f, away));
    }
    if (f.water.w > 0 && d.z < -.002f) {
        float away = (10.75f - f.eye.z) / d.z; float2 p = f.eye.xy + d.xy * away - cs[0].place.xy; float l = length(p);
        if (l < 210) sea = mix(back, glaze(p, d, back, away * f.right.w * .002f / -d.z, f), smoothstep(210.f, 50.f, l));
    }
    return mix(mix(c, sea, f.water.w), back, f.day.x);
}
fragment float4 deskFragment(DeskOut in [[stage_in]], constant Frame &f [[buffer(0)]], constant Coaster *cs [[buffer(1)]], Glow map [[texture(1)]]) {
    float2 s = in.at - f.shift.xy;
    const float3 way = f.ahead.xyz + f.right.xyz * s.x * f.right.w + f.up.xyz * s.y * f.up.w, d = normalize(way);
    const float far_ = blended(f) ? (way.z < -.004f ? min(-f.eye.z / way.z, 6000.f) : 6000.f) : 1.f;
    if (byDay(f)) return float4(finish(daylight(in.at, f, cs, map), in.position.xy, f), far_);
    float v = in.at.y * .5f + .5f;
    float3 back = mix(f.skyLow.rgb, f.skyTop.rgb, smoothstep(0.f, 1.f, v));
    float3 c = back;
    if (d.z < -.004f) {
        float t = -f.eye.z / d.z; float2 p = f.eye.xy + d.xy * t;
        float far = 0; int n = int(f.eye.w); float nearest = 1e6f;
        for (int i = 0; i < n; i++) nearest = min(nearest, length(p - cs[i].place.xy));
        far = smoothstep(120.f, 330.f, nearest);
        float3 near = desk<false>(p, f, cs, map);
        c = mix(near, back + max(near - bare(f), 0.f), far);
    }
    if (f.wave.w > 0 && f.water.w > 0) {
        float3 sea = 0;
        if (d.z < -.002f) { float2 p = f.eye.xy + d.xy * ((10.75f - f.eye.z) / d.z) - cs[0].place.xy; sea = water(p, d, f) * smoothstep(210.f, 50.f, length(p)); }
        c = mix(c, sea, f.water.w);
    }
    return float4(finish(c, in.position.xy, f), far_);
}

struct Vertex { packed_float3 position; packed_float3 normal; };
struct ShellOut { float4 position [[position]]; float3 world [[centroid_perspective]], normal [[centroid_perspective]], own [[centroid_perspective]]; uint which [[flat]]; };
vertex ShellOut shellVertex(uint i [[vertex_id]], uint k [[instance_id]], const device Vertex *v [[buffer(2)]], constant Frame &f [[buffer(0)]], constant Coaster *cs [[buffer(1)]]) {
    float3 p = v[i].position, n = v[i].normal; float c = cs[k].place.z, s = cs[k].place.w;
    ShellOut o; o.own = p; o.which = k;
    if (f.wave.w > 0) {
        float3 t = normalize(cross(n, abs(n.z) < .9f ? float3(0, 0, 1) : float3(1, 0, 0))), b = cross(n, t), m = melted(p, f);
        float3 g = cross(melted(p + t * .06f, f) - m, melted(p + b * .06f, f) - m); n = dot(g, g) > 1e-14f ? normalize(g) : float3(0, 0, 1); p = m;
    }
    o.world = float3(p.x * c - p.y * s + cs[k].place.x, p.x * s + p.y * c + cs[k].place.y, p.z);
    o.normal = float3(n.x * c - n.y * s, n.x * s + n.y * c, n.z);
    o.position = f.viewProj * float4(o.world, 1); if (f.day.x >= 1) o.position = float4(2, 2, 2, 1); return o;
}
static float3 turned(float3 v, float4 place) { return float3(v.x * place.z + v.y * place.w, -v.x * place.w + v.y * place.z, v.z); }

static float bowl(float3 p) { return smoothMax((p.z - rimHeight(p.xy, length(p.xy))) * .72f, outline(p.xy), 7); }
template <bool DAY> static __attribute__((always_inline)) float4 shellLook(ShellOut in, constant Frame &f, constant Coaster *cs, Glow map) {
    constant Coaster &me = cs[in.which];
    float3 n = normalize(in.normal), d = normalize(in.world - f.eye.xyz);
    if (dot(n, d) > 0) n = normalize(n - d * dot(n, d) * 1.02f);
    const float facing = saturate(-dot(d, n));
    float dirt = 1;
    float3 tint = float3(.925f, .930f, .935f);
    float bg = length(float2(max(abs(in.own.x) - 3.3f, 0.f), in.own.z - 6.f)) - 1.55f, ug = length(float2(max(abs(in.own.x) - 3.2f, 0.f), in.own.z - 5.4f)) - 1.6f;
    float ba = min(fwidth(bg), .4f) + .03f, ua = min(fwidth(ug), .4f) + .03f;
    if (in.own.y < -48) { dirt = 1 - .88f * smoothstep(.17f + ba, .15f, abs(bg)); if (bg < 0) n = normalize(n + float3(0, -.05f, .09f)); }
    else if (in.own.y > 48) dirt = 1 - .96f * smoothstep(ua, -ua, ug);
    const bool liquid = f.wave.w > 0; const float solid = liquid ? smoothstep(.92f, 1.f, f.shape.x) * f.water.z : 1.f;
    dirt = mix(1.f, dirt, liquid ? smoothstep(.7f, 1.f, f.shape.x) : 1.f);
    float3 r = reflect(d, n);
    const float rough = .020f + min(length(fwidth(r)) * .40f, .45f);
    const float3 near = in.world - float3(me.place.xy, 10); const float3 v = normalize(r + near * .0032f);
    float3 o = turned(in.world + n * .5f - float3(me.place.xy, 0), me.place), q = turned(r, me.place);
    float t = .7f, before = 0, was = 1, least = 1; float3 meets = o; const bool inside = dot(o.xy, q.xy) < 0 || length(o.xy) < 50;
    if (inside) for (int i = 0; i < 16; i++) {
        float3 p = o + q * t; if (p.z > 24 || p.z < 9.5f || max(abs(p.x), abs(p.y)) > 58) break;
        float h = bowl(p), k = h / t;
        if (h < 0) { t = mix(before, t, saturate(was / (was - h))); meets = o + q * t; least = 0; break; }
        if (k < least) { least = k; meets = p; }
        before = t; was = h; t += max(h, .8f);
    }
    float open = smoothstep(.0f, .10f, least);
    float3 sky = studio<DAY>(v, rough, f), dark = f.paper.rgb * mix(.10f, .03f, f.room.x) * f.room.y;
    if (r.z < .02f) {
        float disc = (10.75f - in.world.z) / min(r.z, -.001f); float2 dp = in.world.xy - me.place.xy + r.xy * max(disc, 0.f);
        float g = -in.world.z / min(r.z, -.001f); float2 p = in.world.xy + r.xy * g;
        p = me.place.xy + (p - me.place.xy) * min(1.f, 420 / max(length(p - me.place.xy), 1.f));
        const float3 milk = f.paper.rgb * (.93f - .80f * exp(-8 * f.shape.x) * exp(-max(in.world.z - 10.75f, 0.f) / (max(-r.z, .02f) * max(f.shape.z, .3f) * 2.4f)));
        float3 floor_ = desk<DAY>(p, f, cs, map, mix(.20f, .72f, smoothstep(.0f, .85f, -r.z))) * mix(1.f, mix(.16f, .52f, smoothstep(.0f, .85f, -r.z)), f.room.x); if (DAY && f.day.w > 0) floor_ = mix(floor_, milk, f.water.w);
        if (DAY && f.day.y > 0) floor_ *= 1 - f.day.y * cards(r, .05f, f);
        float3 seen = mix(sky, floor_, smoothstep(.02f, -.03f - rough, r.z));
        if (in.world.z > 10.7f && r.z < 0) {
            float len = length(dp), on = smoothstep(43.f + rough * 20, 41.5f - rough * 20, len), fr = .03f + .97f * pow(1 - abs(r.z), 5.f);
            float3 glass = float3(.004f) + studio<DAY>(normalize(float3(r.xy, -r.z)), .16f, f) * fr * .22f;
            if (DAY && f.day.w > 0) glass = mix(milk, glass, smoothstep(f.day.z + .8f, f.day.z - .8f, len));
            seen = mix(seen, glass, on);
        }
        sky = seen;
    }
    if (inside && solid > 0 && open < 1) {
        const float e = .7f; float b = bowl(meets);
        float3 m = normalize(float3(bowl(meets + float3(e, 0, 0)) - b, bowl(meets + float3(0, e, 0)) - b, bowl(meets + float3(0, 0, e)) - b));
        float3 q2 = reflect(q, m), w = float3(q2.x * me.place.z - q2.y * me.place.w, q2.x * me.place.w + q2.y * me.place.z, q2.z);
        float3 second = mix(dark, studio<DAY>(normalize(float3(w.xy, abs(w.z))), .12f, f), smoothstep(-.10f, .20f, w.z)) * tint;
        second *= mix(mix(.30f, .05f, f.room.x), .90f, smoothstep(10.7f, 16.5f, meets.z));
        sky = mix(sky, second, (1 - open) * solid);
    }
    float fresnel = pow(1 - facing, 5.f);
    float3 c = sky * mix(tint, float3(1), fresnel) * dirt;
    if (!DAY && liquid && f.pulse.w <= 0) c += f.pulse.rgb * .55f * saturate(.55f - n.z) * (1 - f.shape.x) * f.water.w;
    if (DAY && f.day.y > 0) c = mix(c, float3(.40f, .41f, .43f), .7f * f.day.y * smoothstep(.20f, 0.f, facing));
    c = mix(c, float3(.30f, .31f, .335f) * f.room.y, .75f * (1 - f.room.x) * smoothstep(.26f, .02f, facing) * smoothstep(-.30f, -.02f, n.z));
    c *= 1 - .45f * (1 - f.room.x) * (1 - f.day.y) * smoothstep(.30f, .03f, facing) * smoothstep(-.02f, -.30f, n.z);
    return float4(finish(hazed<DAY>(mix(f.skyLow.rgb, c, me.show.x), in.world, f), in.position.xy, f), depth(in.world, f));
}
fragment float4 shellFragment(ShellOut in [[stage_in]], constant Frame &f [[buffer(0)]], constant Coaster *cs [[buffer(1)]], Glow map [[texture(1)]]) { return byDay(f) ? shellLook<true>(in, f, cs, map) : shellLook<false>(in, f, cs, map); }

struct DiscOut { float4 position [[position]]; float3 world [[centroid_perspective]]; float2 flat_ [[centroid_perspective]]; uint which [[flat]]; };
vertex DiscOut discVertex(uint i [[vertex_id]], uint k [[instance_id]], constant Frame &f [[buffer(0)]], constant Coaster *cs [[buffer(1)]]) {
    const int N = 96; int tri = i / 3, c = i % 3; float2 p = 0;
    if (c) { float a = 6.2831853f * float((tri + (c == 2)) % N) / N; p = 42.6f * float2(cos(a), sin(a)); }
    DiscOut o; o.flat_ = p; o.which = k; o.world = float3(p + cs[k].place.xy, 10.75f - cs[k].show.w - (c ? .06f : 0.f)); o.position = f.viewProj * float4(o.world, 1); if (f.day.x >= 1) o.position = float4(2, 2, 2, 1); return o;
}
template <bool DAY> static __attribute__((always_inline)) float4 discLook(DiscOut in, constant Frame &f, constant Coaster *cs, texture2d_array<float> face) {
    constexpr sampler smp(filter::linear, mip_filter::linear, max_anisotropy(8), address::clamp_to_edge);
    constant Coaster &me = cs[in.which];
    float r = length(in.flat_); float3 d = normalize(in.world - f.eye.xyz), n = float3(0, 0, 1);
    float bevel = smoothstep(41.2f, 41.95f, r); n = normalize(float3(in.flat_ / max(r, 1.f) * bevel * .8f, 1));
    const bool liquid = f.wave.w > 0; const float satin = liquid ? f.water.z : 1.f;
    float3 w = reflect(d, n);
    float fr = .028f + .97f * pow(1 - saturate(-dot(d, n)), 5.f);
    float3 c = studio<DAY>(w, .30f, f) * fr * .55f;
    if (!DAY || f.day.y <= 0) {
        float2 at = (in.world.xy - me.place.xy) + w.xy / max(w.z, .15f) * 210; at -= float2(-150, 165);
        float quiet = smoothstep(150.f, -20.f, length(at * float2(.8f, 1.f)));
        c = mix(float3(.030f, .0305f, .032f), float3(.020f, .021f, .024f), f.room.x) * quiet * f.room.y + studio<DAY>(w, .5f, f) * fr * .10f;
    }
    float hidden = 1; { float2 o = in.world.xy - me.place.xy; float3 q = turned(w, me.place), p0 = turned(float3(o, 10.8f), me.place); float t = 1;
        for (int i = 0; i < 16; i++) { float3 p = p0 + q * t; if (p.z > 23) break; float h = shellDistance(p); hidden = min(hidden, 4 * h / t); t += max(h * .9f, .9f); } }
    c *= saturate(hidden);
    c += float3(.0042f, .0043f, .0047f) * mix(.8f, .5f, f.room.x) * f.room.y;
    float gap = smoothstep(41.75f, 42.1f, r); c *= 1 - gap;
    if (DAY && liquid && satin < 1) c = mix(glaze(in.world.xy - me.place.xy, d, page(in.world, f), fwidth(r), f) * mix(1.f, 1 - gap, f.shape.x), c, satin);
    else if (liquid && satin < 1) c = mix(water(in.world.xy - me.place.xy, d, f) * mix(1.f, 1 - gap, f.shape.x), c, satin);
    float2 rt = normalize(f.right.xy); float2 uv = float2(dot(in.flat_, rt), dot(in.flat_, float2(-rt.y, rt.x)));
    uv = float2(uv.x, -uv.y) / 84 + .5f; const float2 dx = dfdx(uv), dy = dfdy(uv); const uint k = uint(me.show.z);
    if (blended(f) && fract(me.show.z) > .25f) uv += dx * (f.skyLow.w - 2) + dy * (f.skyTop.w - 2);
    float3 shown = 0; const float2 looks[8] = {{.0625f, -.1875f}, {-.0625f, .1875f}, {.3125f, .0625f}, {-.1875f, -.3125f}, {-.3125f, .3125f}, {-.4375f, -.0625f}, {.1875f, .4375f}, {.4375f, -.4375f}};
    for (int i = 0; i < 8; i++) {
        const float3 t = face.sample(smp, uv + dx * looks[i].x + dy * looks[i].y, k, gradient2d(dx * .5f, dy * .5f)).rgb;
        shown += finish(hazed<DAY>(mix(f.skyLow.rgb, c + t * me.show.y * 1.25f, me.show.x), in.world, f), in.position.xy, f) * .125f;
    }
    return float4(shown, depth(in.world, f));
}
fragment float4 discFragment(DiscOut in [[stage_in]], constant Frame &f [[buffer(0)]], constant Coaster *cs [[buffer(1)]], texture2d_array<float> face [[texture(0)]]) { return byDay(f) ? discLook<true>(in, f, cs, face) : discLook<false>(in, f, cs, face); }

vertex ShellOut dropVertex(uint i [[vertex_id]], constant Frame &f [[buffer(0)]], constant Coaster *cs [[buffer(1)]]) {
    const int A = 64, B = 32; int quad = i / 6, c = i % 6, u = quad % A + (c == 1 || c == 2 || c == 4), v = quad / A + (c == 2 || c == 4 || c == 5);
    float g = 6.2831853f * u / A, e = M_PI_F * v / B, s = f.wave.z; float3 n = float3(sin(e) * cos(g), sin(e) * sin(g), cos(e)), k = float3(1 / sqrt(s), 1 / sqrt(s), s);
    ShellOut o; o.which = 0; o.own = f.drop.xyz + n * k * f.drop.w; o.normal = normalize(n / k); o.world = o.own + float3(cs[0].place.xy, 0); o.position = f.viewProj * float4(o.world, 1); if (f.day.x >= 1) o.position = float4(2, 2, 2, 1); return o;
}
fragment float4 dropFragment(ShellOut in [[stage_in]], constant Frame &f [[buffer(0)]]) {
    if (in.own.z < 10.75f) discard_fragment();
    float3 d = normalize(in.world - f.eye.xyz), n = normalize(in.normal), r = reflect(d, n), c;
    if (f.day.w > 0) {
        float2 p = in.own.xy + r.xy * min((in.own.z - 10.75f) / max(-r.z, .02f), 200.f) - f.drop.xy; float R = f.drop.w, h = max(f.drop.z - 10.75f, R * .6f);
        float3 under = f.paper.rgb * (1 - .75f * R * R * h / pow(dot(p, p) + h * h, 1.5f));
        c = mix(studio<true>(float3(r.xy, max(r.z, 0.f)), .05f, f), under * (1 - cards(r, .05f, f)) * (1 - .42f * smoothstep(-.95f, -.15f, r.z)), smoothstep(0.f, -.03f, r.z));
        c = mix(c, float3(.40f, .41f, .43f), .7f * smoothstep(.20f, 0.f, -dot(d, n)));
        return float4(finish(hazed<true>(c * float3(.935f, .930f, .915f), in.world, f), in.position.xy, f), 1);
    }
    if (r.z >= 0) c = studio<false>(r, .05f, f);
    else { float fr = .028f + .97f * pow(1 - abs(r.z), 5.f); c = studio<false>(float3(r.xy, -r.z), .05f, f) * fr; }
    c = mix(c, studio<false>(float3(r.xy, abs(r.z)), .05f, f) * .5f, smoothstep(.12f, 0.f, abs(r.z)));
    return float4(finish(c * float3(.935f, .930f, .915f), in.position.xy, f), 1);
}

struct FootOut { float4 position [[position]]; float3 world [[centroid_perspective]]; uint which [[flat]]; };
vertex FootOut footVertex(uint i [[vertex_id]], uint k [[instance_id]], constant Frame &f [[buffer(0)]], constant Coaster *cs [[buffer(1)]]) {
    const int N = 96; int quad = i / 6, c = i % 6; int a = (quad + (c == 1 || c == 2 || c == 4)) % N; bool high = c == 2 || c == 4 || c == 5;
    float g = 6.2831853f * a / N; float2 dir = float2(cos(g), sin(g)); float r = 48;
    for (int j = 0; j < 6; j++) r -= outline(dir * r) + 6;
    float2 p = dir * r; float2 w = float2(p.x * cs[k].place.z - p.y * cs[k].place.w, p.x * cs[k].place.w + p.y * cs[k].place.z);
    FootOut o; o.which = k; o.world = float3(w + cs[k].place.xy, high ? 3.4f : 0.f);
    if (f.wave.w > 0) o.world = mix(float3(normalize(w) * (f.shape.y - 3) + cs[k].place.xy, 10.f), o.world, f.shape.x);
    o.position = f.viewProj * float4(o.world, 1); if (f.day.x >= 1) o.position = float4(2, 2, 2, 1); return o;
}
template <bool DAY> static __attribute__((always_inline)) float4 footLook(FootOut in, constant Frame &f, constant Coaster *cs, Glow map) {
    constant Coaster &me = cs[in.which]; float edge; float2 out_ = normalize(in.world.xy - me.place.xy); const float high = saturate(in.world.z / 3.4f);
    float3 l = spill(in.world.xy + out_ * 5, me, in.which, map, edge); const float m = max(max(l.r, l.g), max(l.b, 1e-4f));
    float3 c = float3(.006f) * (f.wave.w > 0 ? f.shape.x : 1.f) + l * f.room.w * mix(.40f, .75f, high) + .001f * f.room.y;
    if (f.room.x < 1) c = mix(unfilm(mix(asked(l) / m, float3(1), .50f * high * high) * .94f * (1 - exp(-m * mix(2.2f, 3.6f, high))) + .006f * f.room.y), c, f.room.x);
    if (DAY && f.day.y > 0) {
        const float much = 1 - exp(-m * 2.4f);
        c = mix(c, unfilm(mix(filmed(l) / m, float3(1), .40f * high * high) * much * .92f) + .006f + f.paper.rgb * mix(.45f, .04f, f.shape.x) * (1 - much), f.day.y);
    }
    return float4(finish(hazed<DAY>(mix(f.skyLow.rgb, c, me.show.x), in.world, f), in.position.xy, f), depth(in.world, f));
}
fragment float4 footFragment(FootOut in [[stage_in]], constant Frame &f [[buffer(0)]], constant Coaster *cs [[buffer(1)]], Glow map [[texture(1)]]) { return byDay(f) ? footLook<true>(in, f, cs, map) : footLook<false>(in, f, cs, map); }

struct Blend {
    float4x4 before;
    float4 eye, right, up, ahead, shift;
    float4 how;
    float4 size;
    float4 disc[MOST];
};
struct Blended { float4 sum [[color(0)]], screen [[color(1)]]; };
static float3 curve(texture2d<float> t, float2 at, float2 last) {
    constexpr sampler smp(filter::linear, address::clamp_to_edge, coord::pixel);
    const float2 m = floor(at - .5f) + .5f, x = at - m, w0 = x * (-.5f + x * (1 - .5f * x)), w1 = 1 + x * x * (-2.5f + 1.5f * x), w2 = x * (.5f + x * (2 - 1.5f * x)), w3 = x * x * (-.5f + .5f * x), w12 = w1 + w2;
    const float2 a = clamp(m - 1, .5f, last), b = clamp(m + w2 / w12, .5f, last), c = clamp(m + 2, .5f, last);
    float3 s = t.sample(smp, float2(b.x, a.y)).rgb * (w12.x * w0.y) + t.sample(smp, float2(a.x, b.y)).rgb * (w0.x * w12.y) + t.sample(smp, b).rgb * (w12.x * w12.y) + t.sample(smp, float2(c.x, b.y)).rgb * (w3.x * w12.y) + t.sample(smp, float2(b.x, c.y)).rgb * (w12.x * w3.y);
    return max(s / (w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y), 0.f);
}
fragment Blended blendFragment(DeskOut in [[stage_in]], constant Blend &b [[buffer(0)]], texture2d<float> now [[texture(0)]], texture2d<float> sum [[texture(1)]]) {
    const uint2 px = uint2(in.position.xy); const bool whole = b.size.x == b.size.z; const float2 at = whole ? in.position.xy : in.position.xy * b.size.xy / b.size.zw;
    const uint2 here = whole ? px : min(uint2(at), uint2(b.size.xy) - 1);
    float4 n = now.read(here); if (!whole) n.rgb = curve(now, at, b.size.xy - .5f);
    float w = b.how.x; float3 c = n.rgb;
    const bool bound = b.how.y > 0 || b.how.z > 0; float3 low = c, high = c;
    if (w < 1 && bound) {
        const int2 last = int2(b.size.xy) - 1, p = int2(here);
        const float3 l = now.read(uint2(max(p.x - 1, 0), p.y)).rgb, r = now.read(uint2(min(p.x + 1, last.x), p.y)).rgb, u = now.read(uint2(p.x, max(p.y - 1, 0))).rgb, d = now.read(uint2(p.x, min(p.y + 1, last.y))).rgb;
        low = min(min(low, l), min(min(r, u), d)); high = max(max(high, l), max(max(r, u), d));
        if (all(high - low < .008f)) w = 1;
    }
    if (w < 1) {
        const float2 s = in.at - b.shift.xy; const float3 world = b.eye.xyz + (b.ahead.xyz + b.right.xyz * s.x * b.right.w + b.up.xyz * s.y * b.up.w) * n.a;
        for (int i = 0; i < MOST; i++) if (b.disc[i].z > 0 && abs(world.z - 10.4f) < 2.2f && length(world.xy - b.disc[i].xy) < 41.7f) w = 1;
        float2 old = in.position.xy;
        if (b.how.y > 0) { const float4 q = b.before * float4(world, 1); old = (q.xy / q.w * float2(.5f, -.5f) + .5f) * b.size.zw; if (any(old < 0) || any(old > b.size.zw)) w = 1; }
        if (w < 1) {
            float3 h = b.how.y > 0 ? curve(sum, old, b.size.zw - .5f) : sum.read(px).rgb;
            if (bound) {
                const int2 last = int2(b.size.xy) - 1;
                for (int y = -1; y < 2; y += 2) for (int x = -1; x < 2; x += 2) { const float3 v = now.read(uint2(clamp(int2(here) + int2(x, y), int2(0), last))).rgb; low = min(low, v); high = max(high, v); }
                const float3 room = (high - low) * .15f + .002f; h = clamp(h, low - room, high + room);
            }
            c = mix(h, c, w);
        }
    }
    Blended o; o.sum = float4(c, 1); o.screen = float4(c + grain(in.position.xy, 0) * b.how.w, 1); return o;
}

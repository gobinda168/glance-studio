// The 3D pet (spec 2026-12-24-pet-3d-design.md), drawn by Pet3DRenderer: one shadow, then one picture. The sums of light are
// Three.js's own (MIT, see THIRD_PARTY_NOTICES.md), so that it looks as it does in the prototype it was approved in.
#include <metal_stdlib>
using namespace metal;

struct PetScene {
    float4x4 view, sun;      // the pet's units → the picture; → the shadow
    float4 eye;
    float4 way[3], light[3]; // three lamps: where they are, and how bright
    float4 soft[9];          // the room's light without its edges
    float4 skin[3];          // light, middle, dark
    float4 halo;             // its colour, and how much of it shows
    float4 about;            // the halo's middle (x, y), the ring going out (0…1, below 0 none), the picture's half in units
    float4 ground;           // the dragon's shadow under it: its middle, half its width and height, how much of it shows
    float room, markings, cracks;
    float tone;              // 0 the ball's colours … 1 the dragon's
    float bridge, skull;     // how much of the ball is on its way to the dragon's head, and there
    float breath, picture;   // the dragon's chest, and what is in its eyes
};

struct PetSurface {
    float3 color, glow, sheen;
    float rough, coat, coatRough, edge; // edge: how much it shines where it turns away
    float metal = 0;
};

// MARK: Light

constexpr sampler smoothly(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler shade(filter::linear, compare_func::less_equal, address::clamp_to_edge);

static float fresnel(float vh) { return exp2((-5.55473 * vh - 6.98316) * vh); }

static float ggx(float nl, float nv, float nh, float alpha) {
    float a2 = alpha * alpha, v = 0.5 / max(nl * sqrt(a2 + (1 - a2) * nv * nv) + nv * sqrt(a2 + (1 - a2) * nl * nl), 1e-6);
    float d = nh * nh * (a2 - 1) + 1;
    return v * a2 / (M_PI_F * d * d);
}

// How much of the room a surface gives back: x for its own colour, y for its edge.
static float2 mirror(float rough, float nv) {
    float4 q = rough * float4(-1, -0.0275, -0.572, 0.022) + float4(1, 0.0425, 1.04, -0.04);
    float a = min(q.x * q.x, exp2(-9.28 * nv)) * q.x + q.y;
    return float2(-1.04, 1.04) * a + q.zw;
}

// What it reflects: rougher is blurrier, and leans to where it faces.
static float3 roomAt(texturecube<float> room, float3 N, float3 V, float rough) {
    return room.sample(smoothly, mix(reflect(-V, N), N, pow(rough, 4)), level(4 * rough * (2 - rough))).rgb;
}

// The soft shine of cloth, straight on and all round.
static float sheenAt(float nh, float nl, float nv) {
    float s = max(1 - nh * nh, 0.0078125);                            // roughness 0.5
    return 6 * s * s / (2 * M_PI_F) * saturate(1 / (4 * (nl + nv - nl * nv)));
}
static float sheenOf(float nv) {
    const float r = 0.5, i = 1 / (r + 0.1);
    return saturate(exp((-1.9362 + 1.0678 * r + 0.4573 * r * r - 0.8469 * i) * nv - 0.6014 + 0.5538 * r - 0.4670 * r * r - 0.1255 * i));
}

// `N` has the bumps of its scales, `Nc` is the smooth coat over them. `side`: how far out to look for shade, 0 for none.
static float3 lit(PetSurface s, float3 at, float3 N, float3 Nc, float3 V, constant PetScene &S, texturecube<float> room, depth2d<float> dark, float side) {
    float3 turn = max(abs(dfdx(Nc)), abs(dfdy(Nc)));
    float extra = max(max(turn.x, turn.y), turn.z);                   // smaller than a pixel, a highlight would sparkle
    float rough = min(max(s.rough, 0.045) + extra, 1.0), coatRough = min(max(s.coatRough, 0.045) + extra, 1.0);
    float3 own0 = mix(float3(0.04), s.color, s.metal), color = s.color * (1 - s.metal);
    float cv = saturate(dot(Nc, V)), nv = saturate(dot(N, V)), sheenMost = max3(s.sheen.r, s.sheen.g, s.sheen.b), sheenSeen = sheenOf(nv);

    float sun = 1;
    if (side != 0) {
        float4 p = S.sun * float4(at + Nc * 0.7 * side, 1);
        float2 uv = p.xy * float2(0.5, -0.5) + 0.5, step = 1.5 / dark.get_width();
        sun = 0;
        for (int i = 0; i < 4; i++) sun += dark.sample_compare(shade, uv + (float2(i & 1, i >> 1) - 0.5) * step, p.z - 0.0012) * 0.25;
    }
    float3 sum = 0, sheen = 0, coat = 0;
    for (int i = 0; i < 3; i++) {
        float3 L = S.way[i].xyz, H = normalize(L + V);
        float nl = saturate(dot(N, L)), nh = saturate(dot(N, H)), f = fresnel(saturate(dot(V, H)));
        float cl = saturate(dot(Nc, L));
        float3 lamp = S.light[i].rgb * (i == 0 ? sun : 1), power = lamp * nl;
        sheen += power * s.sheen * sheenAt(nh, nl, nv);
        coat += lamp * cl * (0.04 * (1 - f) + f) * ggx(cl, cv, saturate(dot(Nc, H)), coatRough * coatRough);
        sum += power * (1 - sheenMost * max(sheenSeen, sheenOf(nl))) * (color / M_PI_F + (own0 * (1 - f) + s.edge * f) * ggx(nl, nv, nh, rough * rough));
    }

    float b[9] = { 0.282095, 0.488603 * N.y, 0.488603 * N.z, 0.488603 * N.x, 1.092548 * N.x * N.y, 1.092548 * N.y * N.z,
                   0.315392 * (3 * N.z * N.z - 1), 1.092548 * N.x * N.z, 0.546274 * (N.x * N.x - N.y * N.y) };
    float3 soft = 0;
    for (int i = 0; i < 9; i++) soft += S.soft[i].rgb * b[i];
    soft = max(soft, 0.0) * S.room;
    float2 own = mirror(rough, nv), over = mirror(coatRough, cv);
    float rest = 1 - own.x - own.y;
    float3 once = own0 * own.x + s.edge * own.y, mean = own0 + (1 - own0) * 0.047619;
    float3 seen = once + once * mean / (1 - rest * mean) * rest;      // light that bounces about inside comes out too
    float kept = 1 - sheenMost * sheenSeen;
    sum += soft * color / M_PI_F * (1 - max3(seen.r, seen.g, seen.b)) * kept + S.room * roomAt(room, N, V, rough) * seen * kept;
    sheen += soft * s.sheen * sheenSeen / M_PI_F;
    coat += S.room * roomAt(room, Nc, V, coatRough) * (0.04 * over.x + over.y);

    float f = fresnel(cv);
    return (sum + s.glow + sheen) * (1 - s.coat * (0.04 * (1 - f) + f)) + coat * s.coat;
}

// Khronos' neutral tone map: its coral stays its coral.
static float3 neutral(float3 c) {
    const float start = 0.8 - 0.04;
    float low = min3(c.r, c.g, c.b);
    c -= low < 0.08 ? low - 6.25 * low * low : 0.04;
    float peak = max3(c.r, c.g, c.b);
    if (peak < start) return c;
    float d = 1 - start, top = 1 - d * d / (peak + d - start);
    return mix(c * top / peak, float3(top), 1 - 1 / (0.15 * (peak - top) + 1));
}

// The Academy's film tone map: the dragon's deep reds and bright gold.
static float3 film(float3 c) {
    const float3x3 in = float3x3(float3(0.59719, 0.07600, 0.02840), float3(0.35458, 0.90834, 0.13383), float3(0.04823, 0.01566, 0.83777));
    const float3x3 out = float3x3(float3(1.60475, -0.10208, -0.00327), float3(-0.53108, 1.10813, -0.07276), float3(-0.07367, -0.00605, 1.07602));
    c = in * (c / 0.6);
    return out * ((c * (c + 0.0245786) - 0.000090537) / (c * (0.983729 * c + 0.4329510) + 0.238081));
}

// The numbers of the screen. Edges are smoothed in them, as a browser does.
static float4 shown(float3 c) {
    c = saturate(c);
    return float4(select(1.055 * pow(c, 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308), 1);
}
static float4 toned(float3 c, constant PetScene &S) {
    return shown(S.tone <= 0 ? neutral(c) : S.tone >= 1 ? film(c) : mix(saturate(neutral(c)), saturate(film(c)), S.tone));
}

// MARK: The body

struct BodyVertex { packed_float3 at, normal; float inner, bone, bend; };
struct BodyPoint { float4 place [[position]]; float3 at, normal, own; float inner; };

static float4x4 bent(BodyVertex v, constant float4x4 *bones) { return bones[0] * (1 - v.bend) + bones[int(v.bone)] * v.bend; }
// A normal goes with the inverse of a squash.
static float3 leaning(float4x4 m, float3 n) {
    float3 a = m[0].xyz, b = m[1].xyz, c = m[2].xyz;
    return normalize(cross(b, c) * n.x + cross(c, a) * n.y + cross(a, b) * n.z);
}

// The same skin on its way up the dragon's neck: the ears reach for the horns, the nose comes forward, and it ends just inside the head.
static float3 moulded(float3 p, constant PetScene &S) {
    if (S.bridge + S.skull <= 0) return p;
    float ear = smoothstep(24.0, 47.0, p.y) * smoothstep(10.0, 24.0, abs(p.x)), snout = smoothstep(15.0, 40.0, p.z) * (1 - smoothstep(5.0, 29.0, length(float2(p.x, p.y + 8))));
    float eyes = (1 - smoothstep(6.0, 25.0, length(float2(abs(p.x) - 20, p.y - 4)))) * smoothstep(3.0, 32.0, p.z);
    float3 bridge = float3(p.x * 0.78, p.y * 0.7 + 11 * ear - 2 * snout, p.z * 0.7 - 21 * ear + 7 * snout - 6.2 * eyes);
    float3 skull = float3(p.x * 0.37, p.y * 0.29 + 3 * ear, p.z * 0.35 - 7 * ear + 8 * snout);
    return p * (1 - S.bridge - S.skull) + bridge * S.bridge + skull * S.skull;
}

vertex BodyPoint petBody(device const BodyVertex *v [[buffer(0)]], constant PetScene &S [[buffer(1)]], constant float4x4 *bones [[buffer(2)]], uint i [[vertex_id]]) {
    float4x4 m = bent(v[i], bones);
    BodyPoint o;
    o.at = (m * float4(moulded(float3(v[i].at), S), 1)).xyz;
    o.place = S.view * float4(o.at, 1);
    o.normal = leaning(m, float3(v[i].normal));
    o.own = float3(v[i].at);
    o.inner = v[i].inner;
    return o;
}

vertex float4 petBodyShadow(device const BodyVertex *v [[buffer(0)]], constant PetScene &S [[buffer(1)]], constant float4x4 *bones [[buffer(2)]], uint i [[vertex_id]]) {
    return S.sun * (bent(v[i], bones) * float4(moulded(float3(v[i].at), S), 1));
}

fragment float4 petSkin(BodyPoint in [[stage_in]], constant PetScene &S [[buffer(1)]], texturecube<float> room [[texture(0)]], depth2d<float> dark [[texture(1)]],
                        texture2d<float> face [[texture(2)]], texture2d<float> cracks [[texture(3)]]) {
    float3 N = normalize(in.normal), V = normalize(S.eye.xyz - in.at), light = S.skin[0].rgb;
    // The face and the light in its cracks are two pictures laid over the front.
    float2 at = float2(in.own.x / 120 + 0.5, 0.5 - in.own.y / 120);
    float ahead = smoothstep(0.0, 6.0, in.own.z) * S.markings;
    float4 drawn = face.sample(smoothly, at) * ahead;

    PetSurface s;
    s.color = mix(S.skin[1].rgb, S.skin[2].rgb, 0.4 * smoothstep(6.0, -46.0, in.own.y) + 0.5 * in.inner);
    s.color = mix(s.color, light, 0.22 * smoothstep(10.0, 46.0, in.own.y) * (1 - in.inner));
    s.color = mix(s.color, drawn.a > 0.001 ? drawn.rgb / drawn.a : float3(0), drawn.a);
    s.rough = 0.42; s.coatRough = 0.3;
    // The lines of its face are matt, so that they stay dark.
    s.coat = 0.55 * (1 - 0.8 * drawn.a); s.edge = 1 - 0.8 * drawn.a; s.sheen = light * 0.2 * (1 - drawn.a);
    s.glow = light * pow(1 - saturate(dot(V, N)), 3.0) * 0.32 * (1 - drawn.a);
    if (S.cracks > 0) s.glow += cracks.sample(smoothly, at).rgb * ahead * 3;
    return toned(lit(s, in.at, N, N, V, S, room, dark, 1), S);
}

// MARK: Eyes, paws and toes

struct Bead { float4x4 at; float4 color, finish; }; // color.a 1: a light, as it is; finish: rough, coat, the coat's rough, in the shade
struct BeadPoint { float4 place [[position]]; float3 at, normal; float4 color [[flat]], finish [[flat]]; };

vertex BeadPoint petBead(device const BodyVertex *v [[buffer(0)]], constant PetScene &S [[buffer(1)]], constant Bead *beads [[buffer(2)]], uint i [[vertex_id]], uint n [[instance_id]]) {
    BeadPoint o;
    o.at = (beads[n].at * float4(float3(v[i].at), 1)).xyz;
    o.place = S.view * float4(o.at, 1);
    o.normal = leaning(beads[n].at, float3(v[i].normal));
    o.color = beads[n].color;
    o.finish = beads[n].finish;
    return o;
}

vertex float4 petBeadShadow(device const BodyVertex *v [[buffer(0)]], constant PetScene &S [[buffer(1)]], constant Bead *beads [[buffer(2)]], uint i [[vertex_id]], uint n [[instance_id]]) {
    return S.sun * (beads[n].at * float4(float3(v[i].at), 1));
}

fragment float4 petBeadSkin(BeadPoint in [[stage_in]], constant PetScene &S [[buffer(1)]], texturecube<float> room [[texture(0)]], depth2d<float> dark [[texture(1)]]) {
    if (in.color.a > 0.5) return shown(in.color.rgb);
    PetSurface s;
    s.color = in.color.rgb; s.glow = 0; s.sheen = 0; s.edge = 1;
    s.rough = in.finish.x; s.coat = in.finish.y; s.coatRough = in.finish.z;
    float3 N = normalize(in.normal);
    return toned(lit(s, in.at, N, N, normalize(S.eye.xyz - in.at), S, room, dark, in.finish.w > 0.5 ? 1 : 0), S);
}

// MARK: The light behind it

struct HaloPoint { float4 place [[position]]; float2 at; };

vertex HaloPoint petHalo(constant PetScene &S [[buffer(1)]], uint i [[vertex_id]]) {
    HaloPoint o;
    float2 corner = float2(i & 1, i >> 1) * 2 - 1;
    o.place = float4(corner, 1, 1);
    o.at = corner * S.about.w - S.about.xy;
    return o;
}

fragment float4 petHaloLight(HaloPoint in [[stage_in]], constant PetScene &S [[buffer(1)]]) {
    float r = length(in.at), a = 0;
    // A soft band 7 wide, 44 from the middle, and a thin ring that goes out from it.
    a = S.halo.a * (smoothstep(-8.0, 8.0, r - 40.5) - smoothstep(-8.0, 8.0, r - 47.5));
    if (S.about.z >= 0) {
        float line = 0.75 - abs(r - 44 * (1 + 0.32 * S.about.z)), px = fwidth(r);
        a = max(a, 0.7 * (1 - S.about.z) * saturate(line / px + 0.5));
    }
    return float4(S.halo.rgb * a, a);
}

// MARK: The dragon (petdragon3d.js)

struct DragonVertex { packed_float3 at; packed_short3 normal; ushort kind; packed_float4 look; packed_half4 tone; packed_uchar4 goes; packed_ushort2 much; };
struct DragonMaterial { float4 color, finish, glow; }; // color.a 1: a light, as it is; finish: metal, rough, coat, the coat's rough
struct DragonPoint { float4 place [[position]]; float3 at, normal; float4 look, tone; float plate; uint kind [[flat]]; };

static float4x4 carried(DragonVertex v, constant float4x4 *places) {
    float2 k = float2(ushort2(v.much)) / 65535;
    uchar4 to = v.goes;
    return places[to.x] * (1 - k.x - k.y) + places[to.y] * k.x + places[to.z] * k.y;
}
static float3 breathing(DragonVertex v, float3 normal, constant PetScene &S) { return float3(v.at) + normal * S.breath * float4(half4(v.tone)).w; }

vertex DragonPoint petDragon(device const DragonVertex *v [[buffer(0)]], constant PetScene &S [[buffer(1)]], constant float4x4 *places [[buffer(2)]], uint i [[vertex_id]]) {
    float4x4 m = carried(v[i], places);
    float3 normal = float3(short3(v[i].normal)) / 32767;
    DragonPoint o;
    o.at = (m * float4(breathing(v[i], normal, S), 1)).xyz;
    o.place = S.view * float4(o.at, 1);
    o.normal = leaning(m, normal);
    o.look = float4(v[i].look);
    o.tone = float4(half4(v[i].tone));
    o.plate = (110 - v[i].at[1]) / 10.8;
    o.kind = v[i].kind;
    return o;
}

vertex float4 petDragonShadow(device const DragonVertex *v [[buffer(0)]], constant PetScene &S [[buffer(1)]], constant float4x4 *places [[buffer(2)]], uint i [[vertex_id]]) {
    return S.sun * (carried(v[i], places) * float4(float3(v[i].at), 1));
}

// Overlapping scales. `p`: across and along, in scales. → height, and a value of its own for each scale.
static float2 scaleAt(float2 p) {
    float row = floor(p.y);
    for (float i = 1; i >= -1; i--) {
        float r = row - i, off = fmod(abs(r), 2.0) * 0.5, c = floor(p.x - off) + 0.5 + off;
        float2 q = float2(p.x - c, (p.y - r - 0.35) * 0.8);
        float d = length(q * float2(1, q.y > 0 ? 1.0 : 0.6));
        if (d < 0.6) return float2(1 - d * d * 1.5 + 0.22 * q.y, fract(sin(c * 12.99 + r * 78.23) * 43758.5));
    }
    return float2(0, 0.5);
}

static float3 bumped(float3 at, float3 N, float h) {
    float3 sx = dfdx(at), sy = dfdy(at), r1 = cross(sy, N), r2 = cross(N, sx);
    float det = dot(sx, r1);
    float3 b = abs(det) * N - sign(det) * (dfdx(h) * r1 + dfdy(h) * r2);
    return length_squared(b) > 0 ? normalize(b) : N;
}

fragment float4 petHide(DragonPoint in [[stage_in]], constant PetScene &S [[buffer(1)]], texturecube<float> room [[texture(0)]], depth2d<float> dark [[texture(1)]]) {
    float3 Nc = normalize(in.normal), V = normalize(S.eye.xyz - in.at);
    // Where it is on its limb: round it and along it.
    float round = atan2(in.look.y, in.look.x), side = abs(round) / 3.14159;
    float2 uv = float2(round / 6.28318 * in.tone.z, in.look.z), fw = fwidth(uv);
    float show = in.look.w * (1 - smoothstep(0.35, 0.9, fw.y));
    float belly = in.tone.x > 0.5 ? smoothstep(0.68, 0.708, side) * smoothstep(0.5, 0.98, in.tone.x) : 0;
    float2 scale = scaleAt(uv);
    const float3 bright = float3(0.84, 0.078, 0.021), middle = float3(0.44, 0.017, 0.024), deep = float3(0.095, 0.004, 0.021);
    float d = saturate(in.tone.y);
    float3 hide = d < 0.5 ? mix(bright, middle, d * 2) : mix(middle, deep, d * 2 - 1);
    hide *= mix(1.0, 0.58 + 0.56 * scale.x + 0.15 * (scale.y - 0.5), show);
    // The plates of its belly, by height.
    float row = in.plate + 0.30 * pow(max(0.0, 1 - side) * 3, 2.0), down = fract(row), soft = min(fwidth(row), 0.3);
    float edge = smoothstep(0.0, 0.25 + soft, down) * (1 - smoothstep(0.90 - soft, 1.0, down));
    float3 plate = mix(float3(0.61, 0.27, 0.082), float3(0.99, 0.62, 0.255), edge) * mix(1.08, 0.74, down);
    float seam = smoothstep(0.67, 0.69, side) * (1 - smoothstep(0.69, 0.73, side)) * step(0.5, in.tone.x);

    PetSurface s;
    s.color = mix(hide, plate, belly) * (1 - 0.45 * seam);
    s.rough = 0.52; s.coat = 0.18; s.coatRough = 0.45; s.edge = 1; s.sheen = 0;
    float3 N = bumped(in.at, Nc, mix(scale.x * show * 0.78, edge * 0.83, belly));
    s.glow = float3(1, 0.30, 0.10) * pow(1 - saturate(dot(V, N)), 3.5) * 0.105;
    return toned(lit(s, in.at, N, Nc, V, S, room, dark, 1), S);
}

// Horn, gold, steel, teeth, its mouth and lids, the stones and the flame on its tail.
fragment float4 petSolid(DragonPoint in [[stage_in]], bool front [[front_facing]], constant PetScene &S [[buffer(1)]], constant DragonMaterial *kinds [[buffer(3)]],
                         constant uint &gem [[buffer(4)]], texturecube<float> room [[texture(0)]], depth2d<float> dark [[texture(1)]]) {
    constant DragonMaterial &m = kinds[in.kind];
    float3 color = m.color.rgb * in.look.rgb;
    if (m.color.a > 0.5) return shown(color);
    float3 V = normalize(S.eye.xyz - in.at), N = normalize(in.normal) * (front ? 1 : -1);
    if (in.kind == gem) { N = normalize(cross(dfdx(in.at), dfdy(in.at))); N *= dot(N, V) < 0 ? -1 : 1; } // cut, not round
    PetSurface s;
    s.color = color; s.glow = m.glow.rgb; s.sheen = 0; s.edge = 1;
    s.metal = m.finish.x; s.rough = m.finish.y; s.coat = m.finish.z; s.coatRough = m.finish.w;
    return toned(lit(s, in.at, N, N, V, S, room, dark, 1), S);
}

fragment float4 petEye(DragonPoint in [[stage_in]], constant PetScene &S [[buffer(1)]], texture2d_array<float> eyes [[texture(2)]]) {
    return shown(eyes.sample(smoothly, float2(in.look.x, 1 - in.look.y), uint(S.picture)).rgb);
}

// MARK: Its wings, from their joints

struct DragonWing { float4x4 frame; float4 elbow, wrist, hem, bows[4], tips[4]; }; // elbow.w: how open
struct SailPoint { float4 place [[position]]; float3 at, normal; float2 uv; };

static float3 finger(constant DragonWing &w, int i, float u) { return w.wrist.xyz * (1 - u) * (1 - u) + w.bows[i].xyz * 2 * (1 - u) * u + w.tips[i].xyz * u * u; }

// One of its five sails, `a` of the way out from the wrist and `b` across to the next finger: scalloped at its free edge, and cupped.
static float3 sail(constant DragonWing &w, int k, float a, float b) {
    float h = max(sin(b * M_PI_F), 0.0), u = a * (1 - (k == 4 ? 0 : k == 3 ? 0.19 : 0.225) * pow(h, 0.78));
    float3 from = k < 4 ? finger(w, k, u) : mix(w.elbow.xyz, w.wrist.xyz, u), to;
    if (k < 3) to = finger(w, k + 1, u);
    else if (k == 3) to = u < 2.0 / 3 ? w.wrist.xyz * (1 - u * 1.5) : w.hem.xyz * (u * 3 - 2);
    else to = w.wrist.xyz * u;
    from = mix(from, to, b);
    from.z -= (9 * w.elbow.w + 1) * h * sin(u * M_PI_F * 0.83);
    return from;
}

// 5 sails of 19 by 15 points, as petdragon3d.js numbers them.
static float3 sailPoint(uint i) { return float3(i / 285, float(i % 285 / 15) / 18, float(i % 15) / 14); }

vertex SailPoint petSail(constant PetScene &S [[buffer(1)]], constant DragonWing *wings [[buffer(2)]], uint i [[vertex_id]], uint n [[instance_id]]) {
    constant DragonWing &w = wings[n];
    float3 p = sailPoint(i);
    int k = int(p.x);
    // How it leans just inside its edges, where all of it comes together in one point.
    float2 q = clamp(p.yz, 0.03, 0.97);
    float3 along = sail(w, k, q.x + 0.02, q.y) - sail(w, k, q.x - 0.02, q.y), across = sail(w, k, q.x, q.y + 0.02) - sail(w, k, q.x, q.y - 0.02);
    SailPoint o;
    o.at = (w.frame * float4(sail(w, k, p.y, p.z), 1)).xyz;
    o.place = S.view * float4(o.at, 1);
    o.normal = leaning(w.frame, cross(along, across));
    o.uv = float2(p.y * (k == 4 ? 0.48 : 1), 1 - p.z);
    return o;
}

vertex float4 petSailShadow(constant PetScene &S [[buffer(1)]], constant DragonWing *wings [[buffer(2)]], uint i [[vertex_id]], uint n [[instance_id]]) {
    float3 p = sailPoint(i);
    return S.sun * (wings[n].frame * float4(sail(wings[n], int(p.x), p.y, p.z), 1));
}

fragment float4 petSailSkin(SailPoint in [[stage_in]], bool front [[front_facing]], constant PetScene &S [[buffer(1)]], texturecube<float> room [[texture(0)]],
                            depth2d<float> dark [[texture(1)]], texture2d<float> skin [[texture(3)]]) {
    float3 N = normalize(in.normal) * (front ? 1 : -1);
    PetSurface s;
    s.color = skin.sample(smoothly, in.uv).rgb;
    s.glow = s.color * float3(1, 0.319, 0.133) * 0.27; // light comes through it
    s.rough = 0.62; s.coat = 0; s.coatRough = 0; s.edge = 1; s.sheen = 0;
    return toned(lit(s, in.at, N, N, normalize(S.eye.xyz - in.at), S, room, dark, front ? 1 : -3), S); // its back lies in its own shade, well past the bias
}

// A rib along each finger: 17 rings of 10 points. Four to a wing.
static float3 ribPoint(constant DragonWing &w, int k, uint i, thread float3 &out) {
    float u = float(i / 10) / 16, r = (k > 0 ? 3.3 : 4.9) * pow(1 - u, 1.36) + 0.85, a = float(i % 10) * M_PI_F / 5;
    float3 middle = finger(w, k, u), way = normalize(finger(w, k, u + 0.001) - middle), side = normalize(float3(-way.y, way.x, 0));
    out = cos(a) * side + sin(a) * cross(way, side);
    return middle + out * r;
}

vertex DragonPoint petRib(constant PetScene &S [[buffer(1)]], constant DragonWing *wings [[buffer(2)]], constant uint &horn [[buffer(5)]], uint i [[vertex_id]], uint n [[instance_id]]) {
    constant DragonWing &w = wings[n / 4];
    float3 out, at = ribPoint(w, int(n % 4), i, out);
    DragonPoint o;
    o.at = (w.frame * float4(at, 1)).xyz;
    o.place = S.view * float4(o.at, 1);
    o.normal = leaning(w.frame, out);
    o.look = float4(mix(float3(0.0802, 0.0065, 0.0194), float3(0.8963, 0.1248, 0.0160), pow(float(i / 10) / 16, 1.8)), 1);
    o.tone = 0;
    o.plate = 0;
    o.kind = horn;
    return o;
}

vertex float4 petRibShadow(constant PetScene &S [[buffer(1)]], constant DragonWing *wings [[buffer(2)]], uint i [[vertex_id]], uint n [[instance_id]]) {
    float3 out;
    return S.sun * (wings[n / 4].frame * float4(ribPoint(wings[n / 4], int(n % 4), i, out), 1));
}

// MARK: Under it and round it

fragment float4 petGround(HaloPoint in [[stage_in]], constant PetScene &S [[buffer(1)]]) {
    float2 at = in.at + S.about.xy;
    float r = length((at - S.ground.xy) / (S.ground.z * float2(1, 0.0987)));
    float4 middle = float4(0.2196, 0.0706, 0.1255, 0.569), half_ = float4(0.2706, 0.0627, 0.1137, 0.314), edge = float4(0.2549, 0.0824, 0.1059, 0);
    float4 c = r < 0.55 ? mix(middle, half_, r / 0.55) : mix(half_, edge, saturate((r - 0.55) / 0.45));
    float a = c.a * S.ground.w;
    return float4(c.rgb * a, a);
}

struct Ember { float4 at, color; }; // x, y, how big, how much of it shows
struct EmberPoint { float4 place [[position]]; float2 at; float size [[flat]]; float4 color [[flat]]; };

vertex EmberPoint petEmber(constant PetScene &S [[buffer(1)]], constant Ember *embers [[buffer(2)]], uint i [[vertex_id]], uint n [[instance_id]]) {
    Ember e = embers[n];
    EmberPoint o;
    o.at = (float2(i & 1, i >> 1) * 2 - 1) * (e.at.z + 1);
    o.place = float4((e.at.xy + o.at) / S.about.w, 0, 1);
    o.size = e.at.z;
    o.color = float4(e.color.rgb, 1) * e.at.w;
    return o;
}

fragment float4 petEmberLight(EmberPoint in [[stage_in]]) {
    float r = length(in.at);
    return in.color * saturate((in.size - r) / fwidth(r) + 0.5);
}

//
//  Shaders.metal
//  CarWash
//
//  Everything the bay draws: PBR (metal/rough + clearcoat) with the wash layers
//  (washShader.js), the room with its floor fluid map (floor.js), particles,
//  beads, foam drips, the shadow pass and the HDR post chain (bloom + ACES).
//

#include <metal_stdlib>
using namespace metal;

// ---------------------------------------------------------------- shared types

struct FrameUniforms {
    float4x4 viewProj;
    float4x4 view;
    float4x4 proj;
    float4x4 lightViewProj;
    float4 cameraPos;      // xyz, w = time
    float4 lightDir;       // xyz towards the light, w = intensity
    float4 washMin;        // xyz
    float4 washInv;        // xyz
    float4 washSize;       // xyz voxels
    float4 jetA;           // xyz, w = jet strength
    float4 jetB;
    float4 floorRect;      // min.xy, inv.xy (x/z)
    float4 viewport;       // w, h, 1/w, 1/h
    float4 envParams;      // x = baked cube ready, y = its last mip, z = face size
};

struct ObjectUniforms {
    float4x4 model;
    float4 baseColor;
    float4 emissive;       // rgb, w = unlit (1) / lit (0)
    float4 pbr;            // metallic, roughness, clearcoat, clearcoatRoughness
    float4 misc;           // washKind (-1 = none), normalScale, envIntensity, pattern
    float4 flags;          // hasBase, hasMR, hasNormal, hasEmissive
    float4 flags2;         // hasOcclusion, occlusionStrength, receivesShadow, alphaCutoff (0 = off)
};

struct VertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
    float2 uv0      [[attribute(2)]];
    float2 uv1      [[attribute(3)]];
    float4 tangent  [[attribute(4)]];
};

struct VOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float4 tangent;
    float2 uv0;
    float2 uv1;
};

// ---------------------------------------------------------------- noise (washShader.js)

// washShader.js WDIRS: the 13 wipe axes, stored as (index + 1) * 18 in wash2.a
constant float3 WDIR[13] = {
    float3(1, 0, 0) * 1., float3(-1, 1, 0) * 0.70711, float3(0, 1, 0) * 1., float3(1, 1, 0) * 0.70711,
    float3(-1, -1, 1) * 0.57735, float3(0, -1, 1) * 0.70711, float3(1, -1, 1) * 0.57735, float3(-1, 0, 1) * 0.70711,
    float3(0, 0, 1) * 1., float3(1, 0, 1) * 0.70711, float3(-1, 1, 1) * 0.57735, float3(0, 1, 1) * 0.70711, float3(1, 1, 1) * 0.57735 };

static float wh13(float3 p) { p = fract(p * .1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
static float3 wh33(float3 p) { p = fract(p * float3(.1031, .1030, .0973)); p += dot(p, p.yxz + 33.33); return fract((p.xxy + p.yxx) * p.zyx); }
static float wnoise(float3 p) {
    float3 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f);
    return mix(mix(mix(wh13(i), wh13(i + float3(1, 0, 0)), f.x), mix(wh13(i + float3(0, 1, 0)), wh13(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(wh13(i + float3(0, 0, 1)), wh13(i + float3(1, 0, 1)), f.x), mix(wh13(i + float3(0, 1, 1)), wh13(i + float3(1, 1, 1)), f.x), f.y), f.z);
}
static float wfbm(float3 p) { return .5 * wnoise(p) + .3 * wnoise(p * 2.03 + 7.) + .2 * wnoise(p * 4.1 + 13.); }
static float4 wworley(float3 p) {
    float3 i = floor(p), f = fract(p); float md = 9.; float3 mo = float3(0.); float id = 0.;
    for (int x = -1; x <= 1; x++) for (int y = -1; y <= 1; y++) for (int z = -1; z <= 1; z++) {
        float3 g = float3(x, y, z); float3 r = wh33(i + g); float3 o = g + r - f; float d = dot(o, o);
        if (d < md) { md = d; mo = o; id = fract(r.x * 7.31 + r.y * 3.17); }
    }
    return float4(mo, id);
}
static float3 wPerturb(float3 sp, float3 sn, float h) {
    float3 sx = dfdx(sp), sy = dfdy(sp); float2 dh = float2(dfdx(h), dfdy(h));
    float3 r1 = cross(sy, sn), r2 = cross(sn, sx); float det = dot(sx, r1);
    float3 g = sign(det) * (dh.x * r1 + dh.y * r2);
    float3 n = abs(det) * sn - g;
    return length(n) > 1e-12 ? normalize(n) : sn;
}
static float fh(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
static float fn2(float2 p) { float2 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f); return mix(mix(fh(i), fh(i + float2(1, 0)), f.x), mix(fh(i + float2(0, 1)), fh(i + float2(1, 1)), f.x), f.y); }

// ---------------------------------------------------------------- environment (the bay, analytically)
// Stands in for the cube three bakes from the room: dark walls and floor, a dim ceiling with the hexagon
// LED grid, the long light strips on the side and back walls. `rough` widens and dims every light.

static float band(float x, float w) { return 1. - smoothstep(0., w, abs(x)); }

static float hexLines(float2 p, float w) {
    // distance to the edges of a flat-top hex grid with circumradius R = 0.62
    const float R = 0.62;
    float2 s = float2(1.5 * R, sqrt(3.) * R);
    float2 a = fmod(p + 1000. * s, s) - s * 0.5;
    float2 b = fmod(p + 1000. * s - s * 0.5, s) - s * 0.5;
    float2 q = dot(a, a) < dot(b, b) ? a : b;
    q = abs(q);
    float d = max(q.x * 0.866025 + q.y * 0.5, q.y);  // hex SDF for flat-top (apothem = R*0.866)
    float edge = abs(d - R * 0.866025);
    return 1. - smoothstep(0., w, edge);
}

static float3 envRadiance(float3 d, float rough) {
    float r2 = rough * rough;
    const float3 o = float3(0., 1.1, 0.);
    float3 col;
    // base: floor below, walls around, ceiling above
    float3 floorC = float3(0.020, 0.021, 0.024);
    float3 wallC = float3(0.035, 0.038, 0.044);
    float3 panelC = float3(0.16, 0.17, 0.18);
    float3 ceilC = float3(0.010, 0.010, 0.012);
    float up = d.y;
    col = mix(floorC, wallC, smoothstep(-0.25 - r2 * 0.3, 0.05 + r2 * 0.3, up));
    col = mix(col, ceilC, smoothstep(0.45, 0.75, up));
    // splash panels (lower walls, light grey) seen at low elevations
    col = mix(col, panelC, (1. - smoothstep(-0.05, 0.08 + r2 * 0.2, up)) * smoothstep(-0.35 - r2 * 0.2, -0.12, up) * 0.6);
    float wGain = 1. / (1. + r2 * 30.);           // energy spreads out as the lobe widens
    float width = 0.012 + r2 * 0.6;
    // side wall strips at x = +-4.47 (y 2.75 both sides, y 1.85 right only)
    if (abs(d.x) > 1e-3) {
        float t = (4.47) / abs(d.x);
        float3 hit = o + d * t;
        float along = 1. - smoothstep(5.5, 5.5 + 0.5 + r2 * 3., abs(hit.z));
        float s1 = band(hit.y - 2.75, 0.05 + width * t);
        float s2 = d.x > 0. ? band(hit.y - 1.85, 0.05 + width * t) : 0.;
        col += float3(6., 6.2, 6.6) * (s1 + s2) * along * wGain;
    }
    // back wall strip (z = -6.22, y = 2.6, |x| < 3.5)
    if (d.z < -1e-3) {
        float t = 6.22 / -d.z;
        float3 hit = o + d * t;
        float s = band(hit.y - 2.6, 0.06 + width * t) * (1. - smoothstep(3.5, 3.5 + 0.4 + r2 * 3., abs(hit.x)));
        col += float3(6., 6.2, 6.6) * s * wGain;
    }
    // pegboard lamp strip (left wall, warm)
    if (d.x < -1e-3) {
        float t = 4.37 / -d.x;
        float3 hit = o + d * t;
        float s = band(hit.y - 2.75, 0.03 + width * t) * (1. - smoothstep(2.5, 2.9 + r2 * 3., abs(hit.z)));
        col += float3(5., 4.7, 4.2) * s * 0.6 * wGain;
    }
    // hexagon LED ceiling
    if (d.y > 0.05) {
        float t = (3.35 - o.y) / d.y;
        float2 p = (o + d * t).xz;
        float inside = (1. - smoothstep(3.0, 3.6, abs(p.x))) * (1. - smoothstep(5.2, 6.0, abs(p.y)));
        float lw = 0.03 + width * t * 0.6;
        float lines = hexLines(p, lw);
        // as the lobe grows the grid averages out to its coverage (~5 % of the ceiling)
        float avg = 0.06;
        float g = mix(lines, avg, smoothstep(0.05, 0.4, rough));
        col += float3(7., 7.2, 7.6) * g * inside * (lw > 0.08 ? 0.08 / lw * 0.5 + 0.5 : 1.);
    }
    return col;
}

// diffuse irradiance / pi from the bay
static float3 envDiffuse(float3 n) {
    float3 sky = float3(0.42, 0.44, 0.47), ground = float3(0.06, 0.065, 0.07);
    float k = 0.5 * n.y + 0.5;
    float3 c = mix(ground, sky, k * k);
    // the side strips light the flanks a little
    c += float3(0.08) * pow(abs(n.x), 3.);
    return c;
}

// Karis' analytic approximation of the split-sum DFG term
static float3 envBRDF(float3 f0, float rough, float nv) {
    const float4 c0 = float4(-1., -0.0275, -0.572, 0.022);
    const float4 c1 = float4(1., 0.0425, 1.04, -0.04);
    float4 r = rough * c0 + c1;
    float a004 = min(r.x * r.x, exp2(-9.28 * nv)) * r.x + r.y;
    float2 ab = float2(-1.04, 1.04) * a004 + r.zw;
    return f0 * ab.x + ab.y;
}

// The cube baked once from the room (room.js bakeEnvironment). Its mips are box filtered, so the lobe of
// a given roughness picks the mip whose texels are about as wide as the GGX lobe. Before the bake (and
// inside it) the analytic stand-in above is used.
static float3 envSpec(float3 R, float rough, constant FrameUniforms &F, texturecube<float> env, sampler s) {
    if (F.envParams.x < 0.5) return envRadiance(R, rough);
    float a = max(rough * rough, 1e-4);
    float lod = clamp(log2(max(F.envParams.z * 2.2 * a / 1.5708, 1e-3)), 0., F.envParams.y);
    return env.sample(s, R, level(lod)).rgb;
}
// irradiance / pi: the cube's blurriest mip (three's PMREM roughness 1) plus the HemisphereLight (0.35)
static float3 envIrr(float3 n, constant FrameUniforms &F, texturecube<float> env, sampler s) {
    if (F.envParams.x < 0.5) return envDiffuse(n);
    float3 hemi = mix(float3(0.030, 0.034, 0.041), float3(0.737, 0.807, 1.0), 0.5 * n.y + 0.5) * (0.35 / M_PI_F);
    return env.sample(s, n, level(max(F.envParams.y - 1.5, 0.))).rgb + hemi;
}

// ---------------------------------------------------------------- BRDF

static float D_GGX(float nh, float a) { float a2 = a * a; float d = nh * nh * (a2 - 1.) + 1.; return a2 / (M_PI_F * d * d); }
static float V_SmithGGX(float nl, float nv, float a) {
    float a2 = a * a;
    float gv = nl * sqrt(nv * nv * (1. - a2) + a2);
    float gl = nv * sqrt(nl * nl * (1. - a2) + a2);
    return 0.5 / max(gv + gl, 1e-5);
}
static float3 F_Schlick(float3 f0, float vh) { return f0 + (1. - f0) * pow(1. - vh, 5.); }

static float shadowPCF(depth2d<float> sm, sampler cmp, float3 world, float3 n, constant FrameUniforms &F) {
    float3 p = world + n * 0.02;
    float4 lp = F.lightViewProj * float4(p, 1.);
    float3 c = lp.xyz / lp.w;
    float2 uv = float2(c.x * 0.5 + 0.5, 0.5 - c.y * 0.5);
    if (uv.x < 0. || uv.y < 0. || uv.x > 1. || uv.y > 1. || c.z > 1.) return 1.;
    float z = c.z - 0.0008;
    float texel = 1. / 2048.;
    float s = 0.;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        s += sm.sample_compare(cmp, uv + float2(x, y) * texel * 1.6, z);
    }
    return s / 25.;
}

// ---------------------------------------------------------------- vertex

vertex VOut pbr_vertex(VertexIn in [[stage_in]],
                       constant FrameUniforms &F [[buffer(1)]],
                       constant ObjectUniforms &O [[buffer(2)]]) {
    VOut o;
    float4 w = O.model * float4(in.position, 1.);
    o.world = w.xyz;
    o.position = F.viewProj * w;
    float3x3 m = float3x3(O.model[0].xyz, O.model[1].xyz, O.model[2].xyz);
    o.normal = m * in.normal;
    o.tangent = float4(m * in.tangent.xyz, in.tangent.w);
    o.uv0 = in.uv0;
    o.uv1 = in.uv1;
    return o;
}

vertex float4 shadow_vertex(VertexIn in [[stage_in]],
                            constant FrameUniforms &F [[buffer(1)]],
                            constant ObjectUniforms &O [[buffer(2)]]) {
    return F.lightViewProj * (O.model * float4(in.position, 1.));
}

// ---------------------------------------------------------------- the wash layers

struct WashOut {
    float3 color;      // replaces diffuse colour
    float alphaFloor;  // glass: minimum opacity
    float rough;
    float metalMul;
    float clearMul;
    float specMul;
    float3 emissive;
    float3 bumpWorld;  // tangent-plane offset added to the normal
    float height;      // relief for wPerturb
    float foam;
};

static WashOut washLayers(int kind, float3 wP, float3 baseCol, float rough, constant FrameUniforms &F,
                          texture3d<float> wash, texture3d<float> wash2, sampler ls) {
    WashOut W;
    float time = F.cameraPos.w;
    float3 wUvw = (wP - F.washMin.xyz) * F.washInv.xyz;
    float4 wS = wash.sample(ls, wUvw);
    float4 wT = wash2.sample(ls, wUvw);
    float wDirtV = wS.r, wFoamV = wS.g, wWetV = wS.b, wChemV = wS.a, wIronV = wT.r, wRedV = wT.g, wGrimeV = wT.b;
    float3 ng = cross(dfdx(wP), dfdy(wP));
    float3 wNg = length(ng) > 1e-12 ? normalize(ng) : float3(0, 1, 0);
    // Metal's dfdy runs down the screen (GLSL's dFdy runs up), so the cross product above points into the
    // surface; face it towards the camera so wNg.y > 0 really means "faces the sky".
    if (dot(wNg, F.cameraPos.xyz - wP) < 0.) wNg = -wNg;
    float wSteep = sqrt(max(0., 1. - wNg.y * wNg.y));
    float wN1 = wfbm(wP * float3(9., 3.5, 9.)), wN2 = wnoise(wP * 48.);

    // ---- dirt
    float wDust = 0., wMud = 0., wMudH = 0., wMudTone = 0., wDirt = 0., wPoo = 0., wPooCore = 0.;
    if (kind < 2) {
        wDust = smoothstep(0.3, 0.95, min(wDirtV, 0.6) / 0.6 * (0.85 + 0.3 * wN1));
        if (wDust > 0.02) {
            float4 ds = wworley(wP * 105.); float dd = length(ds.xyz), dr = 0.2 + 0.32 * ds.w; float dk = step(0.5, fract(ds.w * 13.7));
            float ring = smoothstep(dr * 0.55, dr * 0.9, dd) * (1. - smoothstep(dr * 0.9, dr * 1.15, dd)) * dk;
            float inside = (1. - smoothstep(dr * 0.5, dr * 0.85, dd)) * dk;
            float trk = smoothstep(0.7, 0.76, wnoise(float3(wP.x * 85., wP.y * 1.1, wP.z * 85.))) * smoothstep(0.5, 0.9, wSteep) * (0.5 + 0.5 * wnoise(wP * float3(8., 3., 8.)));
            float crust = wnoise(wP * 140.) * 0.5 + wnoise(wP * 300. + 3.) * 0.5;
            wDust = clamp(wDust * (0.9 + 0.35 * ring - 0.25 * inside + 0.3 * (crust - 0.5)) * (1. - 0.5 * trk), 0., 1.);
        }
        // bird droppings: baked-on white splats with a dark core, mostly on what faces the sky; on a slope they have run
        // Sized for a phone held at arm's length (a splat is 3-7 cm across, ~25 cm apart): every candidate centre is
        // flattened onto the surface, so each cell the panel passes through gets a whole splat, not a sliver.
        if (wDirtV > 0.13) {
            const float BS = 4.;                                       // cells per metre
            float3 bp = wP * BS; float3 bi = floor(bp), bf = fract(bp);
            float chance = 0.16 + 0.34 * clamp(wNg.y + 0.15, 0., 1.);  // more on what faces the sky, some on the sides
            float bbest = 9.; float3 q = float3(0.); float bid = 1.;
            for (int x = -1; x <= 1; x++) for (int y = -1; y <= 1; y++) for (int z = -1; z <= 1; z++) {
                float3 g = float3(x, y, z); float3 r = wh33(bi + g + 17.);
                float id = fract(r.x * 5.71 + r.z * 9.13);
                if (id >= chance) continue;
                float3 o = (g + r - bf) / BS;                         // metres from here to the centre
                float dn = dot(o, wNg);
                if (abs(dn) > 0.09) continue;                         // too far off this panel
                float3 t = o - wNg * dn; float d = dot(t, t);
                if (d < bbest) { bbest = d; q = -t; bid = id; }
            }
            if (bbest < 1.) {
                float rr = 0.016 + 0.02 * fract(bid * 37.) + 0.016 * fract(bid * 53.);
                float run = wSteep * step(q.y, 0.);
                float w = length(q.xz) * (1. + run * 1.5 * min(1., -q.y / 0.06)), l = q.y / (1. + run * (2. + 4. * fract(bid * 91.)));
                float edge = (wnoise(wP * 160.) - 0.5) * 0.45 + (wnoise(wP * 55.) - 0.5) * 0.6;
                float dq = mix(length(q), length(float2(w, l)), step(0.3, wSteep)) / rr * (1. + edge);
                // a ring of satellite spatters around it
                float4 sp = wworley(wP * 42.);
                float sat = (1. - smoothstep(0.14, 0.24, length(sp.xyz))) * step(sp.w, 0.45) * (1. - smoothstep(1.3, 2.6, length(q) / rr));
                float on = smoothstep(0.13, 0.22, wDirtV);
                wPoo = max(1. - smoothstep(0.8, 1., dq), sat) * on;
                wPooCore = (1. - smoothstep(0.06, 0.28, dq + (wnoise(wP * 120.) - 0.5) * 0.35)) * on;
            }
        }
        float wMudV = clamp((wDirtV - 0.56) / 0.4, 0., 1.);
        if (wMudV > 0.01) {
            wMudTone = wfbm(wP * float3(21., 15., 21.) + 3.1);
            float4 ms = wworley(wP * 61.); float r1 = 0.1 + 0.34 * fract(ms.w * 7.31);
            float spk = (1. - smoothstep(r1 * 0.6, r1, length(ms.xyz))) * step(ms.w, wMudV * 0.75);
            float cov = wMudV * (0.45 + 1.1 * wMudTone) + spk * (0.3 + 0.5 * wMudV);
            wMud = smoothstep(0.36, 0.5, cov);
            wMudH = wMud * (0.5 + 0.9 * wMudTone + 0.35 * wN2 + 0.5 * spk);
        }
        wDirt = max(max(wDust, wMud), wPoo);
    } else {
        wDirt = smoothstep(0.08, 0.85, wDirtV * (0.7 + 0.6 * wN1)) * (0.8 + 0.2 * wN2);
        wDust = wDirt;
    }

    // ---- foam
    float wFoam = 0., wFoamH = 0., wFoamShade = 1., wFoamAO = 0.;
    if (wFoamV > 0.006) {
        float3 wj = float3(wnoise(wP * 70.), wnoise(wP * 70. + 19.), wnoise(wP * 70. + 41.)) - 0.5;
        // the wipe axis comes from the nearest voxel (texelFetch); jittering the lookup hides the grid
        float3 wCell = clamp(wUvw * F.washSize.xyz + wj * 1.6, float3(0.), max(F.washSize.xyz - 1., float3(0.)));
        int wk = int(wash2.read(uint3(wCell)).a * 255. / 18. + 0.5);
        float billow = wfbm(wP * float3(5., 3.2, 5.) + float3(0., time * 0.05, 0.));
        float3 gdir = float3(0., -1., 0.) + wNg * wNg.y;
        float fsp = 0.02 * smoothstep(0.26, 0.75, wFoamV);
        float ph1 = fract(time * 0.2), ph2 = fract(time * 0.2 + 0.5), fw1 = 1. - abs(ph1 * 2. - 1.);
        float3 q1 = wP - gdir * fsp * 5. * (ph1 - 0.5), q2 = wP - gdir * fsp * 5. * (ph2 - 0.5);
        float lump = mix(wnoise(q2 * 29.), wnoise(q1 * 29.), fw1);
        float col = wnoise(float3(wP.x * 36., wP.y * 2.4, wP.z * 36.));
        float thin = 1. - smoothstep(0.1, 0.42, wFoamV);
        float pin = wnoise(float3(wP.x * 125., wP.y * 3.5, wP.z * 125.) + 5.);
        float tear = mix(wfbm(q2 * float3(15., 5.5, 15.) + 3.), wfbm(q1 * float3(15., 5.5, 15.) + 3.), fw1);
        float th = wFoamV * 1.7 + (billow - 0.5) * 0.3
                 + ((col - 0.5) * 0.7 + (pin - 0.5) * 0.45 + (tear - 0.5) * 0.5) * (0.1 + 0.9 * wSteep) * thin + (tear - 0.5) * 0.22 * thin;
        float cov = smoothstep(0.27, 0.36 + 0.2 * wSteep * thin, th);
        float op = mix(0.32, 1., smoothstep(0.3, 0.85, th));
        float dome = 0.;
        if (wk > 0 && wk < 14) {
            // what a mitt leaves: a thin soapy smear with soft streaks along the stroke, and a few clusters of suds
            float3 wm = WDIR[wk - 1]; float across = dot(wP, wm);
            float s1 = wnoise(float3(across * 38., 0., 0.) + wP * 3.5);
            float s2 = wnoise(float3(across * 120., 5., 0.) + wP * 6.);
            float smear = smoothstep(0.3, 0.85, s1 * 0.65 + s2 * 0.35 + wFoamV * 1.5 - 0.22);
            float4 sk = wworley(wP * 120.); float sr = 0.3 + 0.3 * sk.w;
            float suds = (1. - smoothstep(sr * 0.6, sr, length(sk.xyz))) * step(sk.w, 0.1 + wFoamV * 0.8) * smoothstep(0.45, 0.7, wnoise(wP * 9. + across * 4.));
            float full = smoothstep(0.34, 0.6, wFoamV);
            cov = max(max(smear, suds), mix(0., cov, full));
            op = mix(max(0.2 + 0.22 * s1, suds * 0.9), op, full);
            dome = suds * 0.5;
        } else if (wFoamV < 0.45) {
            float4 fk = wworley(wP * (wFoamV < 0.14 ? 150. : 64.) + wj * 0.5); float fd = length(fk.xyz);
            float fr = 0.78 * smoothstep(fk.w * 0.3, fk.w * 0.3 + 0.22, wFoamV * (0.75 + 0.6 * lump));
            if (fr > 0.02) { float fc = 1. - smoothstep(fr * 0.7, fr, fd); dome = max(0., 1. - fd / fr) * 0.6 * (1. - cov); cov = max(cov, fc); }
        }
        wFoam = cov * op;
        float rim = smoothstep(0.27, 0.7, th);
        float body = rim * rim * (3. - 2. * rim);
        float soft = wfbm(wP * float3(17., 12., 17.) + float3(0., time * 0.05, 0.));
        float fw = length(fwidth(wP));
        float stGate = 1. - smoothstep(0.002, 0.007, fw);
        float st = mix(wnoise(q2 * 125.) * 0.55 + wnoise(q2 * 58. + 7.) * 0.45, wnoise(q1 * 125.) * 0.55 + wnoise(q1 * 58. + 7.) * 0.45, fw1) * stGate + 0.5 * (1. - stGate);
        wFoamH = cov * op * (0.22 + 0.2 * dome) + body * (0.7 + 0.35 * clamp(th, 0., 1.3))
               + cov * body * ((billow - 0.5) * 0.55 + (soft - 0.5) * 0.14 + (lump - 0.5) * 0.07 + (col - 0.5) * 0.3 * wSteep)
               + cov * ((st - 0.5) * 0.13);
        wFoamShade = mix(0.74, 1.0, smoothstep(0.1, 0.75, body * 0.6 + soft * 0.5 + dome * 0.3)) * (0.9 + 0.2 * st);
        wFoamAO = smoothstep(0.13, 0.27, th) * (1. - cov);
    }

    // ---- water
    float3 wBump = float3(0.); float wDrop = 0., wSheet = 0.;
    float wWetDark = smoothstep(0., 0.45, wWetV);
    if (kind != 3 && wWetV > 0.02 && wFoam < 0.9) {
        float4 wo = wworley(wP * 85.); float d = length(wo.xyz); float r = 0.22 + 0.26 * fract(wo.w * 5.3);
        float present = step(wo.w, wWetV * 1.25);
        wDrop = present * (1. - smoothstep(r * 0.6, r, d));
        wBump += -(wo.xyz / max(d, 1e-3)) * present * smoothstep(r * 0.25, r * 0.85, d) * (1. - step(r, d)) * 0.9;
        wSheet = smoothstep(0.52, 0.9, wWetV);
        float3 q = wP * float3(34., 5., 34.) + float3(0., time * (1.2 + 2.2 * wSteep), 0.);
        float riv = wnoise(q), riv2 = wnoise(q * float3(2.3, 1., 2.3) + 9.);
        wBump += float3(riv - .5, 0., riv2 - .5) * 0.55 * wSheet;
        wBump *= (1. - wFoam) * (1. - wDirt * 0.6);
    }

    // ---- iron remover
    float wIron = 0., wRed = 0., wRust = 0., wRun = 0.;
    if (wIronV > 0.008) {
        wRun = wnoise(float3(wP.x * 60., wP.y * 5. + time * 0.16, wP.z * 60.));
        float fine = wnoise(wP * float3(150., 16., 150.) + 3.7);
        wIron = smoothstep(0.05, 0.32, wIronV * (0.55 + 0.9 * wRun));
        float react = wRedV * (0.5 + 0.8 * fine) * (0.55 + 0.6 * wRun);
        wRed = wIron * smoothstep(0.1, 0.62, react);
        wRust = wIron * smoothstep(0.03, 0.3, react) * (1. - wRed * 0.8);
    }

    // ---- pressure washer impact
    float wJet = 0., wJetH = 0.;
    float uJet = F.jetA.w;
    if (uJet > 0.01) {
        float3 ja = F.jetA.xyz, jab = F.jetB.xyz - ja;
        float jt = clamp(dot(wP - ja, jab) / max(dot(jab, jab), 1e-5), 0., 1.);
        float3 jq = wP - (ja + jab * jt); float jr = length(jq);
        float fall = 1. - smoothstep(0.008, 0.14, jr);
        if (fall > 0.) {
            float3 jn = jq / max(jr, 1e-3);
            float p1 = fract(time * 3.), p2 = fract(time * 3. + 0.5);
            float f1 = wnoise((wP - jn * p1 * 0.3) * 75.), f2 = wnoise((wP - jn * p2 * 0.3) * 75. + 17.);
            float fr = mix(f2, f1, 1. - abs(p1 * 2. - 1.));
            wJetH = fr * fall;
            wJet = uJet * smoothstep(0.5, 0.86, fr * 0.75 + fall * fall * 0.6);
        }
    }
    float wShine = kind == 3 ? wChemV * (1. - wFoam) : 0.;

    // ---- colour
    float3 c = baseCol;
    float3 dirtCol = mix(float3(0.27, 0.225, 0.17), float3(0.4, 0.35, 0.28), wN2);
    if (kind == 2) dirtCol = mix(float3(0.07, 0.06, 0.05), float3(0.2, 0.15, 0.1), wN2);
    if (kind == 3) dirtCol = mix(float3(0.25, 0.19, 0.12), float3(0.34, 0.27, 0.18), wN2);
    if (kind < 2) {
        float3 dustCol = mix(float3(0.34, 0.315, 0.275), float3(0.45, 0.415, 0.36), wN2 * 0.6 + wN1 * 0.4);
        float wFilm = smoothstep(0.45, 0.95, wDust);
        dustCol = mix(dustCol, float3(0.29, 0.24, 0.185) * (0.8 + 0.4 * wN1), wFilm);
        c = mix(c, dustCol, wDust * (0.5 + 0.38 * wFilm));
        float3 mudCol = mix(float3(0.33, 0.265, 0.19), float3(0.15, 0.112, 0.078), smoothstep(0.3, 0.75, wMudTone));
        c = mix(c, mudCol * (0.85 + 0.3 * wN2), wMud * 0.97);
        float3 pooCol = mix(float3(0.95, 0.94, 0.9), float3(0.8, 0.78, 0.7), wN2 * 0.45);
        pooCol = mix(pooCol, mix(float3(0.2, 0.19, 0.11), float3(0.34, 0.25, 0.12), wN2), wPooCore * 0.7);
        c = mix(c, pooCol, wPoo * 0.98);
    } else {
        c = mix(c, dirtCol, wDirt * 0.93);
    }
    if (kind == 3) {
        c *= 1. - 0.45 * wWetDark;
        c = mix(c, c * 0.3, wShine);
    } else {
        c *= 1. - 0.35 * wWetDark * wDirt;
    }
    c *= 1. - 0.25 * wIron;
    c = mix(c, float3(0.27, 0.075, 0.018), wRust * 0.7);
    float3 blood = mix(float3(0.17, 0.006, 0.014), float3(0.045, 0.0, 0.004), smoothstep(0.25, 0.85, wRedV * (0.6 + 0.7 * wRun)));
    c = mix(c, blood, wRed * 0.95);
    float3 foamCol = mix(float3(0.66, 0.65, 0.66), float3(0.93, 0.915, 0.89), smoothstep(0.76, 1., wFoamShade));
    float3 grime = kind == 3 ? float3(0.50, 0.36, 0.14) : float3(0.47, 0.42, 0.34);
    foamCol = mix(foamCol, grime * (0.75 + 0.45 * wFoamShade), smoothstep(0.05, 0.8, wGrimeV) * 0.85);
    foamCol = mix(foamCol, blood * 2.2 + float3(0.1, 0.0, 0.0), wRed * 0.6);
    c *= 1. - 0.4 * wFoamAO;
    c = mix(c, foamCol, wFoam);
    c = mix(c, float3(0.88, 0.93, 0.97), wJet * 0.7);
    W.color = c;
    W.emissive = foamCol * 0.012 * wFoam;
    W.alphaFloor = kind == 1 ? max(max(max(wDust * 0.5, max(wPoo, wMud)), max(wFoam, wJet * 0.7)), max(wDrop * 0.4, max(wRed, wRust * 0.6))) : 0.;

    // ---- roughness / metal / clearcoat
    float r = rough;
    if (kind < 2) r = mix(r, 0.95, max(max(smoothstep(0., 0.28, wDust), wMud), wPoo));
    else r = mix(r, 0.93, wDirt);
    if (kind == 3) r = mix(r, 0.32, max(wWetDark * 0.75, wShine * 0.9));
    else r = mix(r, 0.03, max(wDrop, wSheet) * (1. - wDirt * 0.6));
    r = mix(r, 0.07, wIron);
    r = mix(r, 0.9, wFoam);
    r = mix(r, 0.35, wJet);
    W.rough = r;
    W.metalMul = 1. - max(max(max(smoothstep(0., 0.35, wDust), wPoo), wMud), max(wFoam, max(wRed, wRust * 0.7)));
    W.clearMul = 1. - max(max(max(smoothstep(0., 0.22, wDust), wPoo), wMud), wFoam);
    W.specMul = 1. - 0.9 * wFoam;
    W.bumpWorld = wBump;
    W.height = wFoamH * 0.02 + uJet * wJetH * 0.004 + (wDust * wN2 * 0.0006 + wMudH * 0.0035 + wPoo * (0.5 + wPooCore) * 0.0016) * (1. - wFoam) + wIron * wRun * 0.0025;
    W.foam = wFoam;
    return W;
}

// ---------------------------------------------------------------- room patterns

// floor.js grating: 40 cm tiles of 12 x 12 rounded holes
static float3 gratingColor(float2 xz, thread float &roughOut, thread float &bar) {
    float2 t = fract(xz / 0.4);
    float2 cell = fract(t * 12.);
    float2 q = abs(cell - 0.5);
    float pad = 0.34;  // half cell size minus pad (0.16 each side)
    float2 dq = max(q - (pad - 0.06), 0.);
    float hole = 1. - smoothstep(0.055, 0.075, length(dq));
    float edge = 1. - smoothstep(0.0, 0.006, min(min(t.x, 1. - t.x), min(t.y, 1. - t.y)));
    float3 barCol = pow(float3(0x3b, 0x3e, 0x43) / 255., float3(2.2));
    float3 holeCol = pow(float3(0x17, 0x18, 0x1b) / 255., float3(2.2));
    float3 edgeCol = pow(float3(0x22, 0x24, 0x27) / 255., float3(2.2));
    float3 c = mix(barCol, holeCol, hole);
    c = mix(c, edgeCol, edge * (1. - hole));
    roughOut = mix(0.75 * (0x70 / 255.), 0.75 * (0xd0 / 255.), hole);
    bar = 1. - hole;
    return c;
}

// ---------------------------------------------------------------- the PBR fragment

struct PBRFragOut { float4 color [[color(0)]]; };

fragment PBRFragOut pbr_fragment(VOut in [[stage_in]], bool front [[front_facing]],
                                 constant FrameUniforms &F [[buffer(1)]],
                                 constant ObjectUniforms &O [[buffer(2)]],
                                 texture2d<float> baseTex [[texture(0)]],
                                 texture2d<float> mrTex [[texture(1)]],
                                 texture2d<float> normalTex [[texture(2)]],
                                 texture2d<float> emissiveTex [[texture(3)]],
                                 texture2d<float> occTex [[texture(4)]],
                                 texture3d<float> wash [[texture(5)]],
                                 texture3d<float> wash2 [[texture(6)]],
                                 texture2d<float> floorTex [[texture(7)]],
                                 depth2d<float> shadowMap [[texture(8)]],
                                 texturecube<float> envMap [[texture(9)]],
                                 sampler texS [[sampler(0)]],
                                 sampler linS [[sampler(1)]],
                                 sampler cmpS [[sampler(2)]],
                                 sampler envS [[sampler(3)]]) {
    float4 base = O.baseColor;
    if (O.flags.x > 0.5) base *= baseTex.sample(texS, in.uv0);
    if (O.flags2.w > 0. && base.a < O.flags2.w) discard_fragment();
    float metallic = O.pbr.x, rough = O.pbr.y, clearcoat = O.pbr.z, ccRough = O.pbr.w;
    if (O.flags.y > 0.5) { float4 mr = mrTex.sample(texS, in.uv0); rough *= mr.g; metallic *= mr.b; }
    float3 emissive = O.emissive.rgb;
    if (O.flags.w > 0.5) emissive *= emissiveTex.sample(texS, in.uv0).rgb;
    float ao = 1.;
    if (O.flags2.x > 0.5) ao = mix(1., occTex.sample(texS, in.uv0).r, O.flags2.y);

    if (O.emissive.w > 0.5) {   // unlit (light strips, LEDs)
        PBRFragOut o; o.color = float4(base.rgb + emissive, base.a); return o;
    }

    float3 V = normalize(F.cameraPos.xyz - in.world);
    float3 N = normalize(in.normal);
    if (!front) N = -N;
    if (O.flags.z > 0.5 && length(in.tangent.xyz) > 1e-5) {
        float3 T = normalize(in.tangent.xyz - N * dot(N, in.tangent.xyz));
        float3 B = cross(N, T) * in.tangent.w;
        float3 tn = normalTex.sample(texS, in.uv0).xyz * 2. - 1.;
        tn.xy *= O.misc.y;
        N = normalize(T * tn.x + B * tn.y + N * tn.z);
    }

    int kind = int(round(O.misc.x));
    int pattern = int(round(O.misc.w));
    float3 albedo = base.rgb;
    float alpha = base.a;
    float specMul = 1.;
    float foam = 0.;
    float3 extraE = float3(0.);
    float darken = 1.;

    if (pattern == 1) {
        // floor: grating + floor.js runoff map + the soft contact shadow under the car
        float2 xz = in.world.xz;
        float gr, bar;
        albedo = gratingColor(xz, gr, bar);
        rough = gr;
        float2 fuv = (xz - F.floorRect.xy) * F.floorRect.zw;
        float4 ff = (fuv.x < 0. || fuv.y < 0. || fuv.x > 1. || fuv.y > 1.) ? float4(0.) : floorTex.sample(linS, fuv);
        float fN = fn2(xz * 26.) * .6 + fn2(xz * 71.) * .4, fN2 = fn2(xz * 140. + 7.);
        float fSpl = fn2(xz * 190. + 3.) * .55 + fN * .45;
        float fPool = smoothstep(0.35, 0.8, ff.g);
        float fFoam = smoothstep(0.3, 0.75, ff.g * 1.5 + (fN - 0.5) * 0.9 * (1. - 0.7 * fPool) + (fSpl - 0.5) * 0.6 * (1. - fPool)) * mix(0.3 + 0.7 * bar, 1., fPool) * step(0.01, ff.g);
        float fWet = smoothstep(0.04, 0.5, ff.b * (0.8 + 0.5 * fN));
        float fRed = smoothstep(0.34, 0.62, ff.r * 1.5 + fSpl * 0.42 - 0.08) * step(0.012, ff.r);
        float fRedDeep = smoothstep(0.25, 0.85, ff.r * (0.8 + 0.5 * fN2));
        albedo *= 1. - 0.45 * fWet;
        float3 fStain = mix(float3(0.115, 0.012, 0.008), float3(0.03, 0.0, 0.002), fRedDeep);
        fStain = mix(fStain, float3(0.13, 0.045, 0.012), fN2 * fN2 * 0.5 * (1. - fRedDeep));
        albedo = mix(albedo, fStain, fRed * (0.35 + 0.6 * bar) * (0.55 + 0.45 * fRedDeep));
        albedo = mix(albedo, float3(0.95, 0.94, 0.92) * mix(0.68 + 0.2 * fN2 * fN + 0.14 * fN, 0.86 + 0.06 * fN, fPool), fFoam * 0.95);
        rough = mix(rough, 0.06, max(fWet, fRed) * 0.95);
        rough = mix(rough, 0.6, fFoam);
        // contact shadow (2.7 x 5.9 m radial blob)
        float bd = length(xz / float2(1.35, 2.95));
        float blob = bd < 0.1 ? 0.85 : bd < 0.6 ? mix(0.85, 0.55, (bd - 0.1) / 0.5) : mix(0.55, 0., saturate((bd - 0.6) / 0.4));
        darken = 1. - blob;
    } else if (pattern == 2) {
        // pegboard: 10 cm grid of dark holes on warm white
        float2 p = float2(in.world.z, in.world.y) / 0.1;
        float2 q = fract(p) - 0.5;
        float h = 1. - smoothstep(0.14, 0.17, length(q));
        albedo = mix(albedo, float3(0.006), h);
    } else if (pattern == 3) {
        // shutter door slats
        float s = fract(in.world.y / (3.7 / 32.));
        albedo *= mix(1.0, 0.45, smoothstep(0.75, 1., s));
    }

    if (kind >= 0) {
        WashOut W = washLayers(kind, in.world, albedo, rough, F, wash, wash2, linS);
        albedo = W.color;
        rough = W.rough;
        metallic *= W.metalMul;
        clearcoat *= W.clearMul;
        specMul = W.specMul;
        extraE = W.emissive;
        foam = W.foam;
        alpha = max(alpha, W.alphaFloor);
        float3 bv = W.bumpWorld;
        N = normalize(N + bv - dot(bv, N) * N);
        if (W.height > 0.00001) N = wPerturb(in.world, N, W.height);
    }

    rough = clamp(rough, 0.03, 1.);
    float a = rough * rough;
    float nv = clamp(dot(N, V), 1e-4, 1.);
    float3 f0 = mix(float3(0.04), albedo, metallic) * specMul;
    float3 diffuseC = albedo * (1. - metallic);

    float3 L = normalize(F.lightDir.xyz);
    float nl = saturate(dot(N, L));
    float sh = O.flags2.z > 0.5 ? shadowPCF(shadowMap, cmpS, in.world, normalize(in.normal), F) : 1.;
    float3 H = normalize(L + V);
    float nh = saturate(dot(N, H)), vh = saturate(dot(V, H));
    float3 Fs = F_Schlick(f0, vh);
    float3 spec = Fs * D_GGX(nh, a) * V_SmithGGX(nl, nv, a);
    float3 direct = (diffuseC / M_PI_F * (1. - Fs) + spec) * nl * F.lightDir.w * sh;

    float envI = O.misc.z;
    float3 R = reflect(-V, N);
    float3 specEnv = envSpec(R, rough, F, envMap, envS) * envBRDF(f0, rough, nv);
    float3 diffEnv = diffuseC * envIrr(N, F, envMap, envS);
    float3 color = direct + (diffEnv + specEnv) * envI * ao;

    if (clearcoat > 0.001) {
        float cra = max(ccRough, 0.03);
        float ccA = cra * cra;
        float3 Fc = F_Schlick(float3(0.04), nv);
        float3 ccSpec = F_Schlick(float3(0.04), vh) * D_GGX(nh, ccA) * V_SmithGGX(nl, nv, ccA) * nl * F.lightDir.w * sh;
        float3 ccEnv = envSpec(R, cra, F, envMap, envS) * envBRDF(float3(0.04), cra, nv) * envI;
        color = color * (1. - clearcoat * Fc) + clearcoat * (ccSpec + ccEnv);
    }
    color += emissive + extraE;
    if (foam > 0.001) {
        float wl = max(color.r, max(color.g, color.b));
        color = mix(color, color * (1.35 / (1. + wl / 1.4)), foam);
    }
    color *= darken;
    PBRFragOut o;
    o.color = float4(color * alpha, alpha);   // premultiplied
    return o;
}

// ---------------------------------------------------------------- particles (particles.js)

struct ParticleIn { packed_float3 pos; float pad0; packed_float3 vel; float pad1; float4 col; float4 par; };
struct PVOut { float4 position [[position]]; float4 col; float2 uv; float soft; };

vertex PVOut particle_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                             const device ParticleIn *P [[buffer(0)]],
                             constant FrameUniforms &F [[buffer(1)]]) {
    const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, -1), float2(1, 1), float2(-1, 1) };
    ParticleIn p = P[iid];
    float2 c = corners[vid];
    float4 mv = F.view * float4(float3(p.pos), 1.);
    float3 vv = (F.view * float4(float3(p.vel), 0.)).xyz;
    float sp = length(vv.xy);
    float2 dir = sp > 1e-3 ? vv.xy / sp : float2(0., 1.);
    float len = p.par.x + p.par.y * sp;
    mv.xy += dir * c.y * len + float2(-dir.y, dir.x) * c.x * p.par.x;
    PVOut o;
    o.position = F.proj * mv;
    o.col = p.col; o.uv = c; o.soft = p.par.z;
    return o;
}

fragment float4 particle_fragment(PVOut in [[stage_in]]) {
    float r = dot(in.uv, in.uv);
    if (r > 1.) discard_fragment();
    float a = mix(1. - smoothstep(0.55, 1., r), (1. - r) * (1. - r), in.soft) * in.col.a;
    float3 c = in.col.rgb * (0.9 + 0.2 * in.uv.y);
    return float4(c * a, a);
}

// ---------------------------------------------------------------- beads (beads.js): glossy water drops

struct BVOut { float4 position [[position]]; float3 world; float3 normal; };

vertex BVOut bead_vertex(VertexIn in [[stage_in]], uint iid [[instance_id]],
                         const device float4x4 *M [[buffer(3)]],
                         constant FrameUniforms &F [[buffer(1)]]) {
    float4x4 m = M[iid];
    float4 w = m * float4(in.position, 1.);
    BVOut o;
    o.world = w.xyz;
    o.position = F.viewProj * w;
    float3x3 m3 = float3x3(m[0].xyz, m[1].xyz, m[2].xyz);
    o.normal = m3 * in.normal;
    return o;
}

fragment float4 bead_fragment(BVOut in [[stage_in]], constant FrameUniforms &F [[buffer(1)]],
                              texturecube<float> envMap [[texture(9)]], sampler envS [[sampler(3)]]) {
    float3 V = normalize(F.cameraPos.xyz - in.world);
    float3 N = normalize(in.normal);
    float nv = saturate(dot(N, V));
    float3 R = reflect(-V, N);
    float3 spec = envSpec(R, 0.03, F, envMap, envS) * envBRDF(float3(0.04), 0.03, max(nv, 1e-3)) * 1.5;
    float3 L = normalize(F.lightDir.xyz), H = normalize(L + V);
    spec += F_Schlick(float3(0.04), saturate(dot(V, H))) * D_GGX(saturate(dot(N, H)), 0.03 * 0.03) * 0.25 * saturate(dot(N, L)) * F.lightDir.w;
    // MeshStandardMaterial black, opacity 0.22, premultipliedAlpha
    return float4(spec, 0.22);
}

// ---------------------------------------------------------------- the pressure washer's fan sheet (main.js jetSheet)
// A 9 x 15 vertex grid: column k is ray k of the fan, stretched from the nozzle to where that ray lands.

struct JetSheetUniforms { float4 nozzle; float4 dir; float4 fanU; float4 len[3]; };   // nozzle.w = half angle, dir.w = time, fanU.w = on
struct JVOut { float4 position [[position]]; float2 uv; };

vertex JVOut jet_vertex(uint vid [[vertex_id]], constant FrameUniforms &F [[buffer(1)]], constant JetSheetUniforms &J [[buffer(4)]]) {
    const int2 corners[6] = { int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1) };
    int quad = int(vid) / 6; int2 c = corners[vid % 6];
    int gx = quad % 8 + c.x, gy = quad / 8 + c.y;
    float v = float(gx) / 8. * 2. - 1., u = float(gy) / 14.;
    float th = v * J.nozzle.w;
    float L = J.len[gx / 4][gx % 4];
    float3 p = J.nozzle.xyz + (J.dir.xyz * cos(th) + J.fanU.xyz * sin(th)) * L * u;
    JVOut o; o.position = F.viewProj * float4(p, 1.); o.uv = float2(v, u);
    return o;
}

fragment float4 jet_fragment(JVOut in [[stage_in]], constant JetSheetUniforms &J [[buffer(4)]]) {
    float v = in.uv.x, u = in.uv.y, t = J.dir.w;
    float s1 = fn2(float2(v * 22., u * 4. - t * 26.)), s2 = fn2(float2(v * 64. + 3., u * 9. - t * 38.));
    float streak = s1 * 0.55 + s2 * 0.45;
    float edge = 1. - smoothstep(0.55, 1., abs(v));
    // a clear sheet at first, shredding into separate ligaments towards the end
    float torn = mix(1., smoothstep(0.38, 0.74, streak), smoothstep(0.05, 0.6, u));
    float a = J.fanU.w * edge * torn * mix(0.36, 0.2, u) * smoothstep(0., 0.04, u);
    float3 c = mix(float3(0.78, 0.88, 0.97), float3(1.), smoothstep(0.35, 0.8, streak) * 0.8 + 0.2 * u);
    return float4(c * a, a);
}

// ---------------------------------------------------------------- foam drips (drips.js)

struct DripIn { packed_float3 top; float pad0; float4 par; packed_float3 col; float pad1; };
struct DVOut { float4 position [[position]]; float2 p; float4 par; float3 col; };

vertex DVOut drip_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                         const device DripIn *D [[buffer(0)]],
                         constant FrameUniforms &F [[buffer(1)]]) {
    const float2 corners[6] = { float2(-1, 0), float2(1, 0), float2(1, 1), float2(-1, 0), float2(1, 1), float2(-1, 1) };
    DripIn d = D[iid];
    float3 top = float3(d.top);
    float2 c = corners[vid];
    float3 toCam = float3(F.cameraPos.x - top.x, 0., F.cameraPos.z - top.z);
    float l = length(toCam); toCam = l > 1e-4 ? toCam / l : float3(0., 0., 1.);
    float3 right = float3(toCam.z, 0., -toCam.x);
    float hw = max(d.par.y, d.par.z) * 1.2 + 0.0006;
    float2 p = float2(c.x * hw, c.y * d.par.x);
    DVOut o;
    o.position = F.viewProj * float4(top + right * p.x - float3(0., p.y, 0.), 1.);
    o.p = p; o.par = d.par; o.col = float3(d.col);
    return o;
}

fragment float4 drip_fragment(DVOut in [[stage_in]]) {
    float H = in.par.x, R = in.par.y, d = in.p.y, b = H - in.p.y;
    float L = max(0., H - 2. * R);
    float nk = 1. - smoothstep(0., clamp(max(L * 0.45, in.par.z * 1.7), 0.003, 0.05), d);
    float neck = mix(in.par.w, in.par.z, nk * nk * nk) * step(d, L + R);
    float cy = b - R;
    float wb = cy < 0. ? sqrt(max(0., R * R - cy * cy)) : R * pow(max(0., 1. - cy / (2.6 * R)), 1.6);
    float hw = max(neck, wb);
    float e = abs(in.p.x) / max(hw, 1e-5);
    float aa = clamp(fwidth(e) * 1.5, 0.02, 0.6);
    float a = 1. - smoothstep(1. - aa, 1., e);
    if (a < 0.01) discard_fragment();
    float round_ = sqrt(max(0., 1. - e * e));
    float lit = (0.6 + 0.4 * round_ + 0.06 * in.p.x / max(hw, 1e-5)) * 0.62;
    return float4(in.col * lit * a, a);
}

// ---------------------------------------------------------------- post: bloom + ACES

struct QOut { float4 position [[position]]; float2 uv; };

vertex QOut fullscreen_vertex(uint vid [[vertex_id]]) {
    const float2 p[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    QOut o;
    o.position = float4(p[vid], 0, 1);
    o.uv = float2(p[vid].x * 0.5 + 0.5, 0.5 - p[vid].y * 0.5);
    return o;
}

// UnrealBloomPass threshold 1.0: luminance high-pass, then a 13-tap downsample
fragment float4 bloom_prefilter(QOut in [[stage_in]], texture2d<float> src [[texture(0)]], sampler s [[sampler(0)]]) {
    float2 t = 1. / float2(src.get_width(), src.get_height());
    float3 c = src.sample(s, in.uv).rgb * 0.25;
    c += src.sample(s, in.uv + float2(-t.x, -t.y)).rgb * 0.1875;
    c += src.sample(s, in.uv + float2(t.x, -t.y)).rgb * 0.1875;
    c += src.sample(s, in.uv + float2(-t.x, t.y)).rgb * 0.1875;
    c += src.sample(s, in.uv + float2(t.x, t.y)).rgb * 0.1875;
    float l = dot(c, float3(0.299, 0.587, 0.114));
    float k = smoothstep(1.0, 1.01, l);
    return float4(c * k, 1.);
}

fragment float4 bloom_down(QOut in [[stage_in]], texture2d<float> src [[texture(0)]], sampler s [[sampler(0)]]) {
    float2 t = 1. / float2(src.get_width(), src.get_height());
    float3 c = src.sample(s, in.uv).rgb * 0.5;
    c += src.sample(s, in.uv + float2(-t.x, -t.y)).rgb * 0.125;
    c += src.sample(s, in.uv + float2(t.x, -t.y)).rgb * 0.125;
    c += src.sample(s, in.uv + float2(-t.x, t.y)).rgb * 0.125;
    c += src.sample(s, in.uv + float2(t.x, t.y)).rgb * 0.125;
    return float4(c, 1.);
}

// separable 9-tap gaussian; dir in texels
fragment float4 bloom_blur(QOut in [[stage_in]], texture2d<float> src [[texture(0)]], sampler s [[sampler(0)]],
                           constant float2 &dir [[buffer(0)]]) {
    float2 t = dir / float2(src.get_width(), src.get_height());
    const float w[5] = { 0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216 };
    float3 c = src.sample(s, in.uv).rgb * w[0];
    for (int i = 1; i < 5; i++) {
        c += src.sample(s, in.uv + t * float(i)).rgb * w[i];
        c += src.sample(s, in.uv - t * float(i)).rgb * w[i];
    }
    return float4(c, 1.);
}

// three.js ACESFilmicToneMapping
static float3 RRTAndODTFit(float3 v) {
    float3 a = v * (v + 0.0245786) - 0.000090537;
    float3 b = v * (0.983729 * v + 0.4329510) + 0.238081;
    return a / b;
}
static float3 acesFilmic(float3 color, float exposure) {
    const float3x3 ACESInputMat = float3x3(float3(0.59719, 0.07600, 0.02840), float3(0.35458, 0.90834, 0.13383), float3(0.04823, 0.01566, 0.83777));
    const float3x3 ACESOutputMat = float3x3(float3(1.60475, -0.10208, -0.00327), float3(-0.53108, 1.10813, -0.07276), float3(-0.07367, -0.00605, 1.07602));
    color *= exposure / 0.6;
    color = ACESInputMat * color;
    color = RRTAndODTFit(color);
    color = ACESOutputMat * color;
    return saturate(color);
}

struct CompositeParams { float exposure; float bloomStrength; float fade; float pad; };

fragment float4 composite_fragment(QOut in [[stage_in]],
                                   texture2d<float> hdr [[texture(0)]],
                                   texture2d<float> b1 [[texture(1)]],
                                   texture2d<float> b2 [[texture(2)]],
                                   texture2d<float> b3 [[texture(3)]],
                                   sampler s [[sampler(0)]],
                                   constant CompositeParams &P [[buffer(0)]]) {
    float3 c = hdr.sample(s, in.uv).rgb;
    // UnrealBloom radius 0.7: mix the mips with weights leaning to the wide ones
    float3 bl = b1.sample(s, in.uv).rgb * 1.0 + b2.sample(s, in.uv).rgb * 0.8 + b3.sample(s, in.uv).rgb * 0.6;
    c += bl * P.bloomStrength;
    float3 o = acesFilmic(c, P.exposure);
    o *= 1. - P.fade;
    return float4(o, 1.);
}

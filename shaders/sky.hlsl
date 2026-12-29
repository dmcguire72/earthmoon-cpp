#include "include/constants.hlsli"
#include "include/interstage.hlsli"
#include "include/noise.hlsli"

Texture2D skyMap : register(t8);
static const float SKY_BRIGHTNESS = 1.0;

// How many stops of extra exposure the Milky Way needs.
static const float SKY_STOPS = 8.0;

static const float SKY_YAW = 0.45;
static const float SKY_PITCH = 0.0;
static const float SKY_ROLL = -0.35;

float3 skyDir(float2 uv) {
    float aspect = resolution.x / max(resolution.y, 1.0);
    float2 screen = float2((uv.x - 0.5) * aspect, 0.5 - uv.y) * (2.0 * GOES_TAN_HALF_FOV / cameraZoom);
    float3 ray = normalize(float3(screen, 1.0));
    float3 d = ray.x * skyRight.xyz + ray.y * skyUp.xyz + ray.z * skyForward.xyz; // stars turn with the camera
    float s, c;
    sincos(SKY_ROLL, s, c);
    d.xy = float2(c * d.x - s * d.y, s * d.x + c * d.y);
    sincos(SKY_PITCH, s, c);
    d.yz = float2(c * d.y + s * d.z, c * d.z - s * d.y);
    sincos(SKY_YAW, s, c);
    d.xz = float2(c * d.x + s * d.z, c * d.z - s * d.x);
    return d;
}

float3 milkyWay(float3 d) {
    float2 skyUv = float2(0.5 - atan2(d.x, d.z) / (2.0 * PI),
                          acos(clamp(d.y, -1.0, 1.0)) / PI);

    float3 color = skyMap.SampleLevel(smooth, skyUv, 0.0).rgb;
    return color * SKY_BRIGHTNESS * exp2(-SKY_STOPS);
}

void cubeFaceCoord(float3 d, out float face, out float2 st) {
    float3 a = abs(d);
    float2 uv;
    if (a.x >= a.y && a.x >= a.z) {
        face = (d.x >= 0.0) ? 0.0 : 1.0;
        uv = float2(d.z, d.y) / a.x;
    } else if (a.y >= a.x && a.y >= a.z) {
        face = (d.y >= 0.0) ? 2.0 : 3.0;
        uv = float2(d.x, d.z) / a.y;
    } else {
        face = (d.z >= 0.0) ? 4.0 : 5.0;
        uv = float2(d.x, d.y) / a.z;
    }
    st = atan(uv) * (4.0 / PI);
}

float3 cubeFaceDir(float face, float2 st) {
    float2 t = tan(st * (PI * 0.25));
    if (face < 0.5) return normalize(float3( 1.0, t.y, t.x));
    if (face < 1.5) return normalize(float3(-1.0, t.y, t.x));
    if (face < 2.5) return normalize(float3(t.x,  1.0, t.y));
    if (face < 3.5) return normalize(float3(t.x, -1.0, t.y));
    if (face < 4.5) return normalize(float3(t.x, t.y,  1.0));
    return normalize(float3(t.x, t.y, -1.0));
}

float3 starLayer(float3 d, float face, float2 st, float pxPerRad, float gridN,
                 float pad, float rMin, float rMax, float coreInner, float fadeWidth,
                 float chanceMin, float chanceMax,
                 float brightMin, float brightMax, float brightPow,
                 float3 tintCool, float3 tintWarm, float seed) {
    float2 grid = st * gridN;
    float2 cell = clamp(floor(grid), -gridN, gridN - 1.0);
    float3 id = float3(cell, face + 1.0 + seed * 16.0);

    float chance = smoothstep(chanceMin, chanceMax, starHash(id));
    if (chance <= 0.0) {
        return float3(0.0, 0.0, 0.0);
    }

    float2 center = pad + starHash2(id + 3.7) * (1.0 - 2.0 * pad);
    float3 starDir = cubeFaceDir(face, (cell + center) / gridN);

    float distPx = length(d - starDir) * pxPerRad;
    float radius = lerp(rMin, rMax, starHash(id + 71.3));
    float core = 1.0 - smoothstep(radius * coreInner, radius + fadeWidth, distPx);
    float3 tint = lerp(tintCool, tintWarm, starHash(id + 19.4));
    float bright = lerp(brightMin, brightMax, pow(max(starHash(id + 28.1), 1e-6), brightPow));
    return tint * core * chance * bright;
}

float4 skyPs(SkyV i) : SV_Target {
    float3 d = skyDir(i.uv);
    float face;
    float2 st;
    cubeFaceCoord(d, face, st);

    float pxPerRad = max(resolution.y, 1.0) * cameraZoom / (2.0 * GOES_TAN_HALF_FOV);

    float3 stars = starLayer(
        d, face, st, pxPerRad, 346.0,
        0.30, 0.48, 1.12, 0.42, 0.55,
        0.93, 0.995,
        0.005, 0.08, 3.0,
        float3(0.70, 0.80, 1.0), float3(1.0, 0.91, 0.77), 0.0
    );

    stars += starLayer(
        d, face, st, pxPerRad, 111.0,
        0.16, 1.0, 1.8, 0.35, 0.8,
        0.982, 0.999,
        0.02, 1.5, 4.0,
        float3(0.72, 0.84, 1.0), float3(1.0, 0.88, 0.70), 1.0
    );

    return float4(milkyWay(d) + stars, 1.0);
}

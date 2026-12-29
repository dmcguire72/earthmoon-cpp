#ifndef AURORA_COMMON_HLSLI
#define AURORA_COMMON_HLSLI

#include "transforms.hlsli"
#include "noise.hlsli"

static const float AURORA_ALT_SCALE = 1.0;
static const float AURORA_MIN_KM = 82.0;
static const float AURORA_MAX_KM = 275.0;
static const float AURORA_REF_KM = 110.0;
static const float AURORA_MIN_ALT = (AURORA_MIN_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
static const float AURORA_MAX_ALT = (AURORA_MAX_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
static const float AURORA_REF_R = EARTH_EQ_RADIUS + (AURORA_REF_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
static const float AURORA_MAX_COLAT = 55.0 * PI / 180.0;
static const float3 AURORA_MIN_RADII = GROUND_RADII + AURORA_MIN_ALT;
static const float3 AURORA_MAX_RADII = GROUND_RADII + AURORA_MAX_ALT;
static const float3 GM_NORTH_BODY = float3(-0.151876, 0.987275, -0.047130);
static const float3 AURORA_COL_5577 = float3(0.288, 1.000, 0.000);
static const float3 AURORA_COL_6300 = float3(1.000, 0.000, 0.060);
static const float3 AURORA_COL_N2_BORDER = float3(0.580, 0.030, 0.720);
static const float3 AURORA_COL_SUNLIT = float3(0.180, 0.050, 1.000);
Texture2D auroraMap : register(t11);

void geomagneticFrame(float3 sunDir, out float3 mLocal, out float3 mltNoon, out float3 mltDusk) {
    float s, c;
    sincos(EARTH_LON_OFFSET, s, c);
    mLocal = normalize(float3(
        GM_NORTH_BODY.x * c - GM_NORTH_BODY.z * s,
        GM_NORTH_BODY.y,
        GM_NORTH_BODY.z * c + GM_NORTH_BODY.x * s
    ));
    float3 sunLocal = normalize(toEarthLocal(sunDir));
    float3 eqSun = sunLocal - mLocal * dot(sunLocal, mLocal);
    float eqLen = length(eqSun);
    mltNoon = (eqLen > 1e-5) ? (eqSun / eqLen) : normalize(cross(mLocal, float3(0.0, 0.0, 1.0)));
    mltDusk = normalize(cross(mltNoon, mLocal));
}

float4 sampleAuroraFootprint(float3 pLocal, float3 mLocal, float3 mltNoon, float3 mltDusk, float mip) {
    float r = length(pLocal);
    float3 dir = pLocal / max(r, 1e-6);
    float sinLat = dot(dir, mLocal);
    float hemi = (sinLat >= 0.0) ? 0.0 : 1.0;
    float colat = acos(clamp(abs(sinLat), 0.0, 1.0));

    float sinColatFoot = sin(colat) * sqrt(clamp(AURORA_REF_R / max(r, 1e-4), 0.55, 1.15));
    float colatFoot = asin(clamp(sinColatFoot, 0.0, 1.0));
    if (colatFoot >= AURORA_MAX_COLAT) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }

    float2 eqProj = float2(dot(dir, mltNoon), dot(dir, mltDusk));
    float eqLen = length(eqProj);
    float2 disk = (eqLen > 1e-5) ? (eqProj / eqLen) * (colatFoot / AURORA_MAX_COLAT) : float2(0.0, 0.0);
    float2 uv = float2((disk.x * 0.5 + 0.5 + hemi) * 0.5, disk.y * 0.5 + 0.5);
    return auroraMap.SampleLevel(lutSampler, uv, mip);
}

#endif

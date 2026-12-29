#ifndef AURORA_HLSLI
#define AURORA_HLSLI

#include "aurora_common.hlsli"
#include "ellipsoid.hlsli"

float3 evaluateAuroraVolume(float3 pWorld, float3 sunDir, float3 mLocal, float3 mltNoon, float3 mltDusk) {
    float3 pLocal = toEarthLocal(pWorld - PLANET_CENTER);
    float4 fp = sampleAuroraFootprint(pLocal, mLocal, mltNoon, mltDusk, 0.0);
    float maxFlux = max(fp.r, max(fp.b, fp.a));
    if (maxFlux < 0.002) {
        return float3(0.0, 0.0, 0.0);
    }

    float altWorld = ellipsoidAltitude(pLocal);
    float altKm = (altWorld * WORLD_TO_KM) / AURORA_ALT_SCALE;
    if (altKm < AURORA_MIN_KM || altKm > AURORA_MAX_KM) {
        return float3(0.0, 0.0, 0.0);
    }

    float energy = fp.g;
    float peakKm = lerp(132.0, 98.0, energy);
    float dz = altKm - peakKm;
    float scaleH = (dz < 0.0) ? 7.5 : lerp(28.0, 20.0, energy);
    float depProfile = exp(-abs(dz) / scaleH) * smoothstep(AURORA_MIN_KM, AURORA_MIN_KM + 10.0, altKm);

    float quench5577 = smoothstep(86.0, 102.0, altKm);
    float w5577 = depProfile * quench5577 * fp.b;

    float borderBand = exp(-pow((altKm - 94.0) / 7.0, 2.0)) * smoothstep(83.0, 89.0, altKm);
    float wBorder = borderBand * fp.r * smoothstep(0.25, 0.85, energy) * 0.70;

    float redPeakKm = lerp(225.0, 205.0, energy);
    float redScale = (altKm < redPeakKm) ? 24.0 : 48.0;
    float quench6300 = smoothstep(145.0, 202.0, altKm);
    float w6300 = exp(-abs(altKm - redPeakKm) / redScale) * quench6300 * fp.a * lerp(0.55, 0.22, energy);

    float3 sunLocal = normalize(toEarthLocal(sunDir));
    float3 pDir = normalize(pLocal);
    float twilightSide = saturate(0.25 - dot(pDir, sunLocal) * 3.5);
    float sunlitCrown = 0.0;
    if (altKm > 165.0 && twilightSide > 0.01) {
        float gNear, gFar;
        bool inShadow = rayEllipsoid(pWorld, sunDir, GROUND_RADII, gNear, gFar) && gNear > 0.0;
        if (!inShadow) {
            sunlitCrown = smoothstep(165.0, 225.0, altKm) * exp(-(altKm - 225.0) / 60.0)
                        * twilightSide * fp.r * 0.35;
        }
    }

    return AURORA_COL_5577 * w5577
         + AURORA_COL_6300 * w6300
         + AURORA_COL_N2_BORDER * wBorder
         + AURORA_COL_SUNLIT * sunlitCrown;
}

float ignDither(float2 pixelPos) {
    return frac(52.9829189 * frac(dot(pixelPos, float2(0.06711056, 0.00583715))));
}

float3 integrateAurora(float3 rayDir, float3 sunDir, bool hitsGround,
                       float3 totalExtinction, float2 pixelPos) {
    float3 mLocal, mltNoon, mltDusk;
    geomagneticFrame(sunDir, mLocal, mltNoon, mltDusk);

    float rMaxEq = EARTH_EQ_RADIUS + AURORA_MAX_ALT;
    static const float CAP_COS = 0.6427876;
    static const float CAP_SIN = 0.7660444;
    float rCap = rMaxEq * CAP_SIN + 0.015;
    float rCapSq = rCap * rCap;

    float3 oL = toEarthLocal(-PLANET_CENTER);
    float3 dL = toEarthLocal(rayDir);
    float3 cN = mLocal * (rMaxEq * CAP_COS);
    float3 cS = -cN;
    float3 ocN = oL - cN;
    float3 ocS = oL - cS;
    float projN = dot(ocN, dL);
    float projS = dot(ocS, dL);
    float d2N = dot(ocN, ocN) - projN * projN;
    float d2S = dot(ocS, ocS) - projS * projS;
    if (d2N > rCapSq && d2S > rCapSq) {
        return float3(0.0, 0.0, 0.0);
    }

    float aurOuterNear, aurOuterFar;
    if (!rayEllipsoid(float3(0.0, 0.0, 0.0), rayDir, AURORA_MAX_RADII, aurOuterNear, aurOuterFar)) {
        return float3(0.0, 0.0, 0.0);
    }

    float aurInnerNear, aurInnerFar;
    bool hitsAurInner = rayEllipsoid(float3(0.0, 0.0, 0.0), rayDir, AURORA_MIN_RADII, aurInnerNear, aurInnerFar)
                        && aurInnerNear > aurOuterNear;

    float seg0Start = max(aurOuterNear, 0.0);
    float seg0End = hitsAurInner ? aurInnerNear : aurOuterFar;
    if (seg0End <= seg0Start) {
        return float3(0.0, 0.0, 0.0);
    }

    float jitter = ignDither(pixelPos);
    float3 farTrans = exp(-totalExtinction);
    float3 accum = float3(0.0, 0.0, 0.0);
    const float RADIANCE_SCALE = 0.000055 * (WORLD_TO_KM / AURORA_ALT_SCALE);

    const int STEPS_0 = 18;
    float dt0 = (seg0End - seg0Start) / STEPS_0;
    [loop] for (int k = 0; k < STEPS_0; ++k) {
        float u = ((float)k + jitter) / STEPS_0;
        float t = seg0Start + (seg0End - seg0Start) * u;
        float3 atten = hitsAurInner ? float3(1.0, 1.0, 1.0) : lerp(float3(1.0, 1.0, 1.0), farTrans, u);
        accum += evaluateAuroraVolume(rayDir * t, sunDir, mLocal, mltNoon, mltDusk) * atten * dt0;
    }

    if (hitsAurInner && !hitsGround) {
        float seg1Start = max(aurInnerFar, 0.0);
        float seg1End = aurOuterFar;
        if (seg1End > seg1Start) {
            const int STEPS_1 = 12;
            float dt1 = (seg1End - seg1Start) / STEPS_1;
            [loop] for (int k = 0; k < STEPS_1; ++k) {
                float t = seg1Start + (seg1End - seg1Start) * (((float)k + jitter) / STEPS_1);
                accum += evaluateAuroraVolume(rayDir * t, sunDir, mLocal, mltNoon, mltDusk) * farTrans * dt1;
            }
        }
    }

    return accum * RADIANCE_SCALE;
}

#endif

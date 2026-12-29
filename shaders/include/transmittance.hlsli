#ifndef TRANSMITTANCE_HLSLI
#define TRANSMITTANCE_HLSLI

#include "ellipsoid.hlsli"

static const float3 SUN_LUT_SIZE = float3(512.0, 128.0, 8.0);
Texture3D sunOpticalDepthLut : register(t10);

float rayleighDensity(float altitude) {
    return exp(-max(altitude, 0.0) / RAYLEIGH_SCALE_HEIGHT);
}

float mieDensity(float altitude) {
    return exp(-max(altitude, 0.0) / MIE_SCALE_HEIGHT);
}

float ozoneDensity(float altitude) {
    float altitudeKm = max(altitude, 0.0) * WORLD_TO_KM / ATMOS_THICKNESS;
    return saturate(1.0 - abs(altitudeKm - 25.0) / 15.0);
}

float clusteredDistance(float u, float startT, float endT, float peakT) {
    float span = max(endT - startT, 0.000001);
    float split = saturate((peakT - startT) / span);
    if (u < split) {
        float v = u / max(split, 0.0001);
        return startT + (peakT - startT) * (1.0 - (1.0 - v) * (1.0 - v));
    }
    float v = (u - split) / max(1.0 - split, 0.0001);
    return peakT + (endT - peakT) * v * v;
}

float3 sunOpticalDepth(float3 samplePosition, float3 sunDir) {
    float3 pLocal = toEarthLocal(samplePosition - PLANET_CENTER);
    float3 pSurf, nSurf;
    float altitude;
    ellipsoidSurfaceFrame(pLocal, pSurf, nSurf, altitude);
    float3 dLocal = normalize(toEarthLocal(sunDir));
    float mu = clamp(dot(nSurf, dLocal), -1.0, 1.0);

    float groundNear, groundFar;
    bool groundHit = rayEllipsoid(samplePosition, sunDir, GROUND_RADII, groundNear, groundFar);
    if (groundHit && groundFar > 0.0001 && (groundNear > -0.0001 || (altitude < 0.0002 && mu < -0.001))) {
        return float3(1.0e4, 1.0e4, 1.0e4);
    }

    if (altitude >= ATMOS_HEIGHT) {
        return float3(0.0, 0.0, 0.0);
    }

    float h0 = max(altitude, 0.0);

    float rc;
    float muEff = mu;
    if (mu < 0.0) {
        float3 pS = pLocal / GROUND_RADII;
        float3 dS = dLocal / GROUND_RADII;
        float tClosest = max(-dot(pS, dS) / max(dot(dS, dS), 1e-12), 0.0);
        float3 pClosest = pLocal + dLocal * tClosest;

        float3 pSurfC, nSurfC;
        float hMin;
        ellipsoidSurfaceFrame(pClosest, pSurfC, nSurfC, hMin);
        hMin = clamp(hMin, 0.0, h0);

        rc = ellipsoidCurvatureRadius(pSurfC, nSurfC, dLocal);
        float r = rc + h0;
        muEff = -sqrt(max((h0 - hMin) * (2.0 * rc + h0 + hMin), 0.0)) / max(r, 1e-6);
    } else {
        rc = ellipsoidCurvatureRadius(pSurf, nSurf, dLocal);
    }

    float rTop = rc + ATMOS_HEIGHT;
    float lutH = sqrt((rTop - rc) * (rTop + rc));
    float r = rc + h0;
    float rho = sqrt(max(h0 * (2.0 * rc + h0), 0.0));
    float v = saturate(rho / lutH);

    float topDiff = max((rTop - r) * (rTop + r), 0.0);
    float disc = r * r * muEff * muEff + topDiff;
    float d = (muEff >= 0.0)
        ? (topDiff / max(r * muEff + sqrt(disc), 1e-6))
        : max(-r * muEff + sqrt(disc), 0.0);

    float dMin = rTop - r;
    float dMax = rho + lutH;
    float u = saturate((d - dMin) / max(dMax - dMin, 1e-6));
    float w = saturate((rc - LUT_RC_MIN) / (LUT_RC_MAX - LUT_RC_MIN));

    float3 texUv = (float3(u, v, w) * (SUN_LUT_SIZE - 1.0) + 0.5) / SUN_LUT_SIZE;
    return sunOpticalDepthLut.SampleLevel(lutSampler, texUv, 0.0).rgb;
}

#endif

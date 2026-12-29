#ifndef ELLIPSOID_HLSLI
#define ELLIPSOID_HLSLI

#include "transforms.hlsli"

float3 geodeticSurfacePoint(float lat, float lon) {
    float sinLat, cosLat, sinLon, cosLon;
    sincos(lat, sinLat, cosLat);
    sincos(lon, sinLon, cosLon);
    float primeVertical = EARTH_EQ_RADIUS / sqrt(max(1.0 - EARTH_E2 * sinLat * sinLat, 1e-6));
    float cyl = primeVertical * cosLat;
    return float3(cyl * sinLon, primeVertical * (1.0 - EARTH_E2) * sinLat, -cyl * cosLon);
}

void ellipsoidSurfaceFrame(float3 pLocal, out float3 pSurf, out float3 nSurf, out float altitude) {
    float q = length(pLocal / GROUND_RADII);
    if (q < 1e-6) {
        pSurf = float3(0.0, EARTH_POLAR_RADIUS, 0.0);
        nSurf = float3(0.0, 1.0, 0.0);
        altitude = -EARTH_POLAR_RADIUS;
        return;
    }

    float3 r2 = GROUND_RADII * GROUND_RADII;
    float3 invR2 = 1.0 / r2;
    float3 p0 = pLocal / q;
    float3 grad0 = p0 * invR2;
    float3 n0 = normalize(grad0);
    float lambda = dot(pLocal - p0, n0) / length(grad0);

    float minLambda = -0.5 * EARTH_POLAR_RADIUS * EARTH_POLAR_RADIUS;
    [unroll] for (int iter = 0; iter < 2; ++iter) {
        lambda = max(lambda, minLambda);
        float3 denom = r2 + lambda;
        float3 s = (pLocal * GROUND_RADII) / denom;
        float g = dot(s, s) - 1.0;
        float dg = -2.0 * dot(s * s, 1.0 / denom);
        lambda -= g / min(dg, -1e-12);
    }

    lambda = max(lambda, minLambda);
    pSurf = (pLocal * r2) / (r2 + lambda);
    nSurf = normalize(pSurf * invR2);
    altitude = dot(pLocal - pSurf, nSurf);
}

float ellipsoidAltitude(float3 pLocal) {
    float3 pSurf, nSurf;
    float altitude;
    ellipsoidSurfaceFrame(pLocal, pSurf, nSurf, altitude);
    return altitude;
}

float ellipsoidCurvatureRadius(float3 pSurf, float3 nSurf, float3 dLocal) {
    float3 tang = dLocal - nSurf * dot(nSurf, dLocal);
    float tangLen = length(tang);
    if (tangLen <= 1e-5) {
        return EARTH_EQ_RADIUS;
    }
    float3 tDir = tang / tangLen;
    float3 invR2 = 1.0 / (GROUND_RADII * GROUND_RADII);
    return clamp(length(pSurf * invR2) / max(dot(tDir, tDir * invR2), 1e-12),
                 LUT_RC_MIN, LUT_RC_MAX);
}

bool rayEllipsoid(float3 origin, float3 direction, float3 radii, out float nearT, out float farT) {
    float3 oL = toEarthLocal(origin - PLANET_CENTER);
    float3 dL = toEarthLocal(direction);
    float3 os = oL / radii;
    float3 ds = dL / radii;
    float a = dot(ds, ds);
    float tMid = -dot(os, ds) / a;
    float3 om = os + ds * tMid;
    float rem = 1.0 - dot(om, om);
    if (rem < 0.0) {
        nearT = 0.0;
        farT = 0.0;
        return false;
    }
    float halfSpan = sqrt(rem / a);
    nearT = tMid - halfSpan;
    farT = tMid + halfSpan;
    return farT > 0.0;
}

#endif

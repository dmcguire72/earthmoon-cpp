#ifndef CLOUDS_HLSLI
#define CLOUDS_HLSLI

#include "storms.hlsli"

Texture2D cloudMap : register(t4);

float cloudTexel(float2 uv, float2 dx, float2 dy) {
    float w, h;
    cloudMap.GetDimensions(w, h);
    float2 size = float2(w, h);
    float texelsPerPixel = max(length(dx * size), length(dy * size));
    if (texelsPerPixel >= 1.0) return cloudMap.SampleGrad(smooth, uv, dx, dy).r;
    float2 t = uv * size - 0.5;
    float2 f = frac(t);
    float2 base = t - f;
    float2 f2 = f * f;
    float2 f3 = f2 * f;
    float2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
    float2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
    float2 w3 = f3 / 6.0;
    float2 w2 = 1.0 - w0 - w1 - w3;
    float2 g0 = w0 + w1;
    float2 g1 = w2 + w3;
    float2 p0 = (base - 0.5 + w1 / g0) / size;
    float2 p1 = (base + 1.5 + w3 / g1) / size;
    return g0.y * (g0.x * cloudMap.SampleLevel(smooth, p0, 0).r +
                   g1.x * cloudMap.SampleLevel(smooth, float2(p1.x, p0.y), 0).r) +
           g1.y * (g0.x * cloudMap.SampleLevel(smooth, float2(p0.x, p1.y), 0).r +
                   g1.x * cloudMap.SampleLevel(smooth, p1, 0).r);
}

float backgroundCloud(float3 q, float simTime, float footprint, float2 dx, float2 dy, out float tone) {
    float qLat = asin(clamp(q.y, -1.0, 1.0));
    float qLon = atan2(q.x, q.z);
    float2 base = float2(qLon / TWO_PI + 0.5, 0.5 - qLat / PI);

    float drift = zonalWind(qLat, seasonal(dayOfYear(simTime), 15.0)) / (EARTH_RADIUS_KM * 1000.0 * max(cos(qLat), 0.2)) / TWO_PI;
    float phaseA = frac(simTime / WIND_CYCLE);
    float phaseB = frac(phaseA + 0.5);
    float weightA = 1.0 - abs(2.0 * phaseA - 1.0);
    float shiftA = drift * (phaseA - 0.5) * WIND_CYCLE;
    float shiftB = drift * (phaseB - 0.5) * WIND_CYCLE - 0.37;
    float a = cloudTexel(base - float2(shiftA, 0.0), dx, dy);
    float b = cloudTexel(base - float2(shiftB, 0.0), dx, dy);

    const float SCALE = EARTH_RADIUS_KM / 30.0;
    float detailA = detailFbm(geoVector(qLat, qLon - shiftA * TWO_PI) * SCALE, footprint * SCALE);
    float detailB = detailFbm(geoVector(qLat, qLon - shiftB * TWO_PI) * SCALE, footprint * SCALE);
    tone = lerp(detailB, detailA, weightA);

    float cover = smoothstep(0.0953, 0.4770, lerp(b, a, weightA));
    cover = saturate(cover + 3.6 * tone * cover * (1.0 - cover));
    return cover * 0.78;
}

static const float STORM_TOP_KM = 11.0;
static const float CLOUD_TOP_KM = 4.0;

float3 shadowSource(float3 ground, float3 sunENU, float heightKm, out float pathKm) {
    float mu = sunENU.z;
    float r = EARTH_RADIUS_KM;
    pathKm = sqrt(r * r * mu * mu + 2.0 * r * heightKm + heightKm * heightKm) - r * mu;
    float3 east = normalize(float3(ground.z, 0.0, -ground.x));
    float3 north = cross(ground, east);
    return normalize(ground * r + pathKm * (east * sunENU.x + north * sunENU.y + ground * mu));
}

float cloudLayers(float2 uv, float3 sunENU, bool lit, float footprint, float2 dx, float2 dy,
                  out float tone, out float storms, out float shadow, out float stormShadow) {
    float simTime = moonState.w * TIME_SCALE;
    float3 ground = geoVector((0.5 - uv.y) * PI, (uv.x - 0.5) * TWO_PI);

    float3 high = ground, low = ground;
    float shadowBlur = footprint;
    if (lit) {
        float pathKm;
        high = shadowSource(ground, sunENU, STORM_TOP_KM, pathKm);
        shadowBlur = max(footprint, pathKm * 0.0093 / EARTH_RADIUS_KM);
        low = shadowSource(ground, sunENU, CLOUD_TOP_KM, pathKm);
    }

    float cover = 0.0;
    tone = 0.0;
    storms = 0.0;
    shadow = 0.0;
    stormShadow = 0.0;
    int passes = lit ? 2 : 1;
    [loop] for (int passIdx = 0; passIdx < passes; ++passIdx) {
        float3 from = ground;
        float blur = footprint;
        if (passIdx == 1) {
            from = high;
            blur = shadowBlur;
        }
        float stormCover, stormTone, backgroundTone;
        float3 warped = applyStorms(from, simTime, blur, stormCover, stormTone);
        if (passIdx == 1) warped = normalize(low + (warped - high));
        float background = backgroundCloud(warped, simTime, blur, dx, dy, backgroundTone);
        float total = 1.0 - (1.0 - background) * (1.0 - stormCover);
        if (passIdx == 0) {
            cover = total;
            storms = stormCover;
            tone = lerp(backgroundTone, stormTone, stormCover);
        } else {
            shadow = total;
            stormShadow = stormCover;
        }
    }
    return cover;
}

#endif

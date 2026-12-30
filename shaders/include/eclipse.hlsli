#ifndef ECLIPSE_HLSLI
#define ECLIPSE_HLSLI

#include "constants.hlsli"

static const float SUN_RADIUS_UNITS = 695700.0 / WORLD_TO_KM;
static const float ECLIPSE_FLOOR = 2.0e-4;

float discUncovered(float sunRadius, float moonRadius, float apart) {
    if (apart >= sunRadius + moonRadius) return 1.0;
    if (apart <= moonRadius - sunRadius) return 0.0;
    float ratio = moonRadius / sunRadius;
    if (apart <= sunRadius - moonRadius) return 1.0 - ratio * ratio;

    float s2 = sunRadius * sunRadius, m2 = moonRadius * moonRadius, d2 = apart * apart;
    float overlap = m2 * acos(clamp((d2 + m2 - s2) / (2.0 * apart * moonRadius), -1.0, 1.0))
                  + s2 * acos(clamp((d2 + s2 - m2) / (2.0 * apart * sunRadius), -1.0, 1.0))
                  - 0.5 * sqrt(max((sunRadius + moonRadius - apart) * (apart + sunRadius - moonRadius) *
                                   (apart - sunRadius + moonRadius) * (apart + sunRadius + moonRadius), 0.0));
    return saturate(1.0 - overlap / (PI * s2));
}

float eclipseLight(float3 p) {
    float sunAngle = earthToSun.w;
    float real = 1.0 - smoothstep(1.5, 4.0, cameraZoom);
    if (sunAngle <= 0.0 || real <= 0.0) return 1.0;

    float3 fromEarth = p - PLANET_CENTER;
    float3 toSun = normalize(earthToSun.xyz * (SUN_RADIUS_UNITS / sunAngle) - fromEarth);
    float3 toMoon = moonState.xyz - fromEarth;
    float distance = length(toMoon);
    float apart = atan2(length(cross(toSun, toMoon)), dot(toSun, toMoon));
    float uncovered = discUncovered(sunAngle, asin(saturate(MOON_RADIUS / distance)), apart);
    return lerp(1.0, max(uncovered, ECLIPSE_FLOOR), real);
}

#endif

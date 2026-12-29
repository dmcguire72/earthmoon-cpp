#ifndef PHOTOMETRY_HLSLI
#define PHOTOMETRY_HLSLI

#include "constants.hlsli"

float solarDiskVisibility(float surfaceCosine, float angularRadius) {
    if (surfaceCosine >= angularRadius) return 1.0;
    if (surfaceCosine <= -angularRadius) return 0.0;
    float x = clamp(surfaceCosine / angularRadius, -1.0, 1.0);
    return (acos(-x) + x * sqrt(max(1.0 - x * x, 0.0))) / PI;
}

float solarDiskIrradiance(float surfaceCosine, float angularRadius) {
    if (surfaceCosine >= angularRadius) return surfaceCosine;
    if (surfaceCosine <= -angularRadius) return 0.0;
    float x = clamp(surfaceCosine / angularRadius, -1.0, 1.0);
    float root = sqrt(max(1.0 - x * x, 0.0));
    float integral = x * (0.5 * PI + asin(x)) + x * x * root +
                     (2.0 / 3.0) * root * root * root;
    return max(0.0, angularRadius * integral / PI);
}

float lunarLambertWeight(float phaseRad) {
    static const float L[19] = {
         0.946,  0.748,  0.616,  0.522,  0.435,  0.350,  0.266,  0.187,  0.118,  0.062,
         0.018, -0.012, -0.027, -0.035, -0.036, -0.037, -0.031, -0.012, -0.010
    };
    float phaseDeg = clamp(phaseRad * (180.0 / PI), 0.0, 180.0);
    float pos = phaseDeg * 0.1;
    int idx = clamp((int)floor(pos), 0, 17);
    float fracG = saturate(pos - (float)idx);
    return lerp(L[idx], L[idx + 1], fracG);
}

#endif

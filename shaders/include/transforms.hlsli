#ifndef TRANSFORMS_HLSLI
#define TRANSFORMS_HLSLI

#include "constants.hlsli"

float3 rotProgradeY(float3 v, float a) {
    float s, c;
    sincos(a, s, c);
    return float3(c * v.x - s * v.z, v.y, s * v.x + c * v.z);
}

float3 roll(float3 v, float a) {
    float s, c;
    sincos(a, s, c);
    return float3(c * v.x - s * v.y, s * v.x + c * v.y, v.z);
}

float3 view(float3 v) {
    return float3(dot(v, camRight.xyz), dot(v, camUp.xyz), dot(v, camForward.xyz));
}

float3 invView(float3 v) {
    return v.x * camRight.xyz + v.y * camUp.xyz + v.z * camForward.xyz;
}

float3 fromEarthLocal(float3 v) { return view(roll(v, 0.0)); }
float3 toEarthLocal(float3 v)   { return roll(invView(v), 0.0); }

float wrap2Pi(float a) {
    return frac(a / TWO_PI) * TWO_PI;
}

float3 eclipticToEquator(float3 v) {
    float se, ce;
    sincos(EARTH_OBLIQUITY, se, ce);
    return float3(ce * v.x - se * v.y, se * v.x + ce * v.y, v.z);
}

float earthSpinAngle(float simTime) {
    return wrap2Pi(EARTH_SPIN_0 - TWO_PI * (simTime / EARTH_SIDEREAL_DAY));
}

struct MoonState {
    float3 localPos;
    float  spinAngle;
};

MoonState evaluateMoon() {
    MoonState s;
    s.localPos = moonState.xyz;
    s.spinAngle = moonState.w;
    return s;
}

float3 sunDir() {
    float simTime = time * TIME_SCALE;

    float M = wrap2Pi(SUN_ECL_LON_0 - EARTH_PERIHELION_L + TWO_PI * (simTime / EARTH_TROPICAL_YEAR));
    float E = M + EARTH_ORBIT_ECC * sin(M);
    [unroll] for (int k = 0; k < 2; ++k) {
        E -= (E - EARTH_ORBIT_ECC * sin(E) - M) / (1.0 - EARTH_ORBIT_ECC * cos(E));
    }
    float nu = atan2(sqrt(1.0 - EARTH_ORBIT_ECC * EARTH_ORBIT_ECC) * sin(E),
                     cos(E) - EARTH_ORBIT_ECC);

    float sunEclLon = EARTH_PERIHELION_L + nu;
    float3 s = float3(sin(sunEclLon), 0.0, -cos(sunEclLon));

    s = eclipticToEquator(s);
    s = rotProgradeY(s, earthSpinAngle(simTime));
    s = normalize(fromEarthLocal(s));

    float lock = smoothstep(1.5, 4.0, cameraZoom);
    float3 day = normalize(float3(-0.4, 0.3, -0.87));
    float3 axis = cross(s, day);
    float axisLength = length(axis);
    axis = axisLength > 1e-4 ? axis / axisLength : normalize(cross(day, float3(0.0, 1.0, 0.0)));
    float angle = acos(clamp(dot(s, day), -1.0, 1.0)) * lock;
    return s * cos(angle) + cross(axis, s) * sin(angle);
}

float3 viewRayFromPixel(float4 pixelPosition) {
    float2 ndc = float2(
        (pixelPosition.x / max(resolution.x, 1.0)) * 2.0 - 1.0,
        1.0 - (pixelPosition.y / max(resolution.y, 1.0)) * 2.0
    );
    float aspect = resolution.x / max(resolution.y, 1.0);
    float tanHalfFov = GOES_TAN_HALF_FOV / cameraZoom;
    return normalize(float3(ndc.x * aspect * tanHalfFov, ndc.y * tanHalfFov, 1.0));
}

#endif

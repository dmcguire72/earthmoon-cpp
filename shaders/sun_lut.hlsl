#include "include/interstage.hlsli"
#include "include/transmittance.hlsli"

float4 sunLutPs(SkyV i) : SV_Target {
    float rc = lerp(LUT_RC_MIN, LUT_RC_MAX, saturate(lutSliceW));
    float rTop = rc + ATMOS_HEIGHT;
    float lutH = sqrt((rTop - rc) * (rTop + rc));

    float2 uv = (i.uv * SUN_LUT_SIZE.xy - 0.5) / (SUN_LUT_SIZE.xy - 1.0);
    float u = saturate(uv.x);
    float v = saturate(uv.y);

    float rho = lutH * v;
    float r = sqrt(rho * rho + rc * rc);
    float dMin = rTop - r;
    float dMax = rho + lutH;
    float d = lerp(dMin, dMax, u);

    float mu = (d < 1e-6) ? 1.0 : clamp((lutH * lutH - rho * rho - d * d) / (2.0 * r * d), -1.0, 1.0);

    float3 pos = float3(0.0, r, 0.0);
    float3 dir = float3(sqrt(max(1.0 - mu * mu, 0.0)), mu, 0.0);

    const int BAKE_STEPS = 128;
    float opticalR = 0.0;
    float opticalM = 0.0;
    float opticalO = 0.0;
    float closestT = clamp(-r * mu, 0.0, d);

    [loop] for (int j = 0; j < BAKE_STEPS; ++j) {
        float u0 = (float)j / BAKE_STEPS;
        float u1 = (float)(j + 1) / BAKE_STEPS;
        float um = (u0 + u1) * 0.5;
        float t0 = clusteredDistance(u0, 0.0, d, closestT);
        float t1 = clusteredDistance(u1, 0.0, d, closestT);
        float t = clusteredDistance(um, 0.0, d, closestT);
        float sampleStep = max(t1 - t0, 0.0);
        float len = length(pos + dir * t);
        float alt = (rho * rho + t * (t + 2.0 * r * mu)) / max(len + rc, 1e-6);
        opticalR += rayleighDensity(alt) * sampleStep;
        opticalM += mieDensity(alt) * sampleStep;
        opticalO += ozoneDensity(alt) * sampleStep;
    }

    return float4(float3(opticalR, opticalM, opticalO) / ATMOS_THICKNESS, 1.0);
}

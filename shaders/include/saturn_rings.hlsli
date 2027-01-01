#ifndef SATURN_RINGS_HLSLI
#define SATURN_RINGS_HLSLI

#include "constants.hlsli"

// 0-7: rgb = particle scattering albedo, a = sqrt(normal optical depth / RING_TAU_MAX)
// 8-15: globes minnaert k
Texture2D ringMap : register(t20);

static const float RING_INNER = 74500.0 / 60268.0;
static const float RING_OUTER = 141000.0 / 60268.0;
static const float RING_TAU_MAX = 6.0;
static const float RING_TEXELS = 8192.0;

struct RingSample {
    float3 albedo;
    float  tau;
};

RingSample ringAt(float r, float footprint) {
    float u = (r - RING_INNER) / (RING_OUTER - RING_INNER);
    float texels = footprint / (RING_OUTER - RING_INNER) * RING_TEXELS;
    float lod = clamp(log2(max(texels, 1.0)), 0.0, 3.0);
    float4 s = ringMap.SampleLevel(lutSampler, float2(u, 0.25), lod);
    RingSample o;
    o.albedo = s.rgb;
    o.tau = (u > 0.0 && u < 1.0) ? s.a * s.a * RING_TAU_MAX : 0.0;
    return o;
}

float ringTransmission(float r, float footprint, float mu) {
    if (r + footprint < RING_INNER || r - footprint > RING_OUTER) return 1.0;
    float sum = 0.0;
    [unroll] for (int k = 0; k < 8; ++k) {
        float at = r + footprint * ((k + 0.5) / 8.0 - 0.5);
        sum += exp(-ringAt(at, footprint / 8.0).tau / max(mu, 1e-4));
    }
    return sum / 8.0;
}

#endif

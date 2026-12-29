#include "include/planet.hlsli"
#include "include/photometry.hlsli"

Texture2D mercuryMap : register(t15);

AtmosOut mercuryPs(SkyV i) {
    PlanetHit h = tracePlanet(i.pos);
    float3 n = toPlanetBody(h.normal);

    float2 uv = float2(atan2(n.z, n.x) / TWO_PI + 0.5, acos(clamp(n.y, -1.0, 1.0)) / PI);
    float3 nx = ddx(n), ny = ddy(n);
    float across = max(n.x * n.x + n.z * n.z, 1e-4);
    float down = sqrt(across);
    float2 dx = float2((n.x * nx.z - n.z * nx.x) / (across * TWO_PI), -nx.y / (down * PI));
    float2 dy = float2((n.x * ny.z - n.z * ny.x) / (across * TWO_PI), -ny.y / (down * PI));
    float3 rock = mercuryMap.SampleGrad(smooth, uv, dx, dy).rgb;

    float3 sun = planetSun.xyz;
    float3 toCam = -h.ray;
    float mu0 = saturate(dot(h.normal, sun));
    float mu = saturate(dot(h.normal, toCam));
    float lw = lunarLambertWeight(acos(clamp(dot(sun, toCam), -1.0, 1.0)));
    float lommelSeeliger = (2.0 * mu0) / max(mu0 + mu, 1e-4);
    float brdf = max(lerp(mu0, lommelSeeliger, lw), 0.0) * saturate(mu0 * 8.0);

    AtmosOut o;
    o.color = float4(rock * brdf * 1.15 * h.coverage, 1.0);
    o.trans = float4((1.0 - h.coverage).xxx, 1.0);
    return o;
}

#include "include/planet.hlsli"

Texture2D jupiterMap : register(t19);

static const float3 MINNAERT_K = float3(0.999, 0.95, 0.95);
static const float  MAP_MAX = 1.5;

AtmosOut jupiterPs(SkyV i) {
    PlanetHit sphere = tracePlanet(i.pos);

    float3 stretch = float3(1.0, 1.0 / JUPITER_POLAR, 1.0);
    float3 origin = toPlanetBody(float3(0.0, 0.0, -PLANET_DIST)) * stretch;
    float3 dir = normalize(toPlanetBody(sphere.ray) * stretch);
    float3 closest = origin - dir * dot(origin, dir);
    float b = length(closest);
    float coverage = saturate(0.5 + (1.0 - b) / sphere.pixel);
    float3 surface = b < 1.0 ? closest - dir * sqrt(1.0 - b * b) : closest / b;

    float3 n = normalize(surface * stretch);
    float lat = asin(clamp(n.y, -1.0, 1.0));
    float2 uv = float2((atan2(n.z, n.x) - sunE0.w) / TWO_PI + 0.5, 0.5 - lat / PI);

    float3 nx = ddx(n), ny = ddy(n);
    float across = max(n.x * n.x + n.z * n.z, 1e-4);
    float down = sqrt(across);
    float2 dx = float2((n.x * nx.z - n.z * nx.x) / (across * TWO_PI), -nx.y / (down * PI));
    float2 dy = float2((n.x * ny.z - n.z * ny.x) / (across * TWO_PI), -ny.y / (down * PI));
    float3 reflectance = jupiterMap.SampleGrad(smooth, uv, dx, dy).rgb * MAP_MAX;

    float3 normal = sunE0.xyz * n.x + sunAxis.xyz * n.y + sunE90.xyz * n.z;
    float mu0 = dot(normal, planetSun.xyz);
    float mu = max(dot(normal, -sphere.ray), 0.05);

    float lit = saturate(mu0 / max(planetSun.w, 1e-4));
    float3 limb = pow(max(mu0, 1e-4).xxx, MINNAERT_K) * pow(mu.xxx, MINNAERT_K - 1.0);
    float3 color = reflectance * limb * lit * SUN_E_OVER_PI;

    AtmosOut o;
    o.color = float4(color * coverage, 1.0);
    o.trans = float4((1.0 - coverage).xxx, 1.0);
    return o;
}

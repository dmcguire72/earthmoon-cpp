#include "include/planet.hlsli"

Texture2D uranusMap : register(t22);

static const float3 MINNAERT_K = float3(0.80, 0.90, 0.90);
static const float  MAP_MAX = 1.2;
static const float  RING_ALBEDO = 0.05;

static const float3 RINGS[10] = {
    float3(41837, 1.5, 0.3), float3(42234, 2.0, 0.5), float3(42571, 2.5, 0.3), float3(44718, 7.0, 0.4),
    float3(45661, 8.0, 0.3), float3(47176, 1.6, 0.4), float3(47627, 2.5, 1.3), float3(48300, 5.0, 0.5),
    float3(50024, 2.0, 0.1), float3(51149, 58.0, 1.4)
};

float ringCover(float r, float footprint, float slant) {
    float km = r * 25559.0, f = max(footprint * 25559.0, 0.1), cover = 0.0;
    for (int k = 0; k < 10; ++k) {
        float half_width = 0.5 * RINGS[k].y;
        float overlap = max(min(km + 0.5 * f, RINGS[k].x + half_width) - max(km - 0.5 * f, RINGS[k].x - half_width), 0.0);
        cover += overlap / f * (1.0 - exp(-RINGS[k].z / slant));
    }
    return saturate(cover);
}

AtmosOut uranusPs(SkyV i) {
    PlanetHit sphere = tracePlanet(i.pos);

    float3 stretch = float3(1.0, 1.0 / URANUS_POLAR, 1.0);
    float3 origin = toPlanetBody(float3(0.0, 0.0, -PLANET_DIST)) * stretch;
    float3 dir = normalize(toPlanetBody(sphere.ray) * stretch);
    float3 closest = origin - dir * dot(origin, dir);
    float b = length(closest);
    float coverage = saturate(0.5 + (1.0 - b) / sphere.pixel);
    float3 surface = b < 1.0 ? closest - dir * sqrt(1.0 - b * b) : closest / b;

    float3 n = normalize(surface * stretch);
    float lat = asin(clamp(n.y, -1.0, 1.0));
    float2 uv = float2(atan2(n.z, n.x) / TWO_PI + 0.5, 0.5 - lat / PI);

    float3 nx = ddx(n), ny = ddy(n);
    float across = max(n.x * n.x + n.z * n.z, 1e-4);
    float down = sqrt(across);
    float2 dx = float2((n.x * nx.z - n.z * nx.x) / (across * TWO_PI), -nx.y / (down * PI));
    float2 dy = float2((n.x * ny.z - n.z * ny.x) / (across * TWO_PI), -ny.y / (down * PI));
    float3 reflectance = uranusMap.SampleGrad(smooth, uv, dx, dy).rgb * MAP_MAX;

    float3 normal = sunE0.xyz * n.x + sunAxis.xyz * n.y + sunE90.xyz * n.z;
    float mu0 = dot(normal, planetSun.xyz);
    float mu = max(dot(normal, -sphere.ray), 0.05);

    float lit = saturate(mu0 / max(planetSun.w, 1e-4));
    float3 limb = pow(max(mu0, 1e-4).xxx, MINNAERT_K) * pow(mu.xxx, MINNAERT_K - 1.0);
    float3 color = reflectance * limb * lit * SUN_E_OVER_PI * coverage;

    float3 centre = float3(0.0, 0.0, PLANET_DIST);
    float rise = dot(sphere.ray, sunAxis.xyz);
    rise = abs(rise) < 1e-4 ? 1e-4 : rise;
    float t = dot(centre, sunAxis.xyz) / rise;
    float3 p = sphere.ray * t - centre;
    float r = length(p);
    float alpha = ringCover(r, fwidth(r), max(abs(rise), 0.02)) * step(0.0, t);

    float3 q = toPlanetBody(p) * stretch;
    bool behind = b < 1.0 && dot(q - closest, dir) > 0.0;
    float3 toSun = normalize(toPlanetBody(planetSun.xyz) * stretch);
    float along = dot(q, toSun);
    float shadow = along < 0.0 ? saturate(0.5 + (length(q - toSun * along) - 1.0) / sphere.pixel) : 1.0;
    float sameSide = step(0.0, -rise * dot(sunAxis.xyz, planetSun.xyz));
    float3 ring = (RING_ALBEDO * SUN_E_OVER_PI * alpha * shadow * sameSide).xxx;

    AtmosOut o;
    o.color = float4(behind ? color + ring * (1.0 - coverage) : ring + color * (1.0 - alpha), 1.0);
    o.trans = float4(((1.0 - coverage) * (1.0 - alpha)).xxx, 1.0);
    return o;
}

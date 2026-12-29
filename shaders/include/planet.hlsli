#ifndef PLANET_HLSLI
#define PLANET_HLSLI

#include "constants.hlsli"
#include "transforms.hlsli"
#include "interstage.hlsli"

struct PlanetHit {
    float3 normal;
    float3 ray;
    float  radius;     // closest approach to the centre, in planet radii
    float  pixel;      // size of one pixel at the planet, in planet radii
    float  coverage;   // antialiased disk coverage
};

PlanetHit tracePlanet(float4 position) {
    PlanetHit h;
    h.ray = viewRayFromPixel(position);
    float3 centre = float3(0.0, 0.0, PLANET_DIST);
    float ahead = dot(centre, h.ray);
    float3 offset = h.ray * ahead - centre;
    h.radius = length(offset);
    h.pixel = 2.0 * GOES_TAN_HALF_FOV * PLANET_DIST / (cameraZoom * max(resolution.y, 1.0));
    h.coverage = saturate(0.5 + (1.0 - h.radius) / h.pixel);
    if (h.radius < 1.0) {
        h.normal = normalize(offset - h.ray * sqrt(1.0 - h.radius * h.radius));
    } else {
        h.normal = offset / h.radius;
    }
    return h;
}

float3 toPlanetBody(float3 v) {
    return float3(dot(v, sunE0.xyz), dot(v, sunAxis.xyz), dot(v, sunE90.xyz));
}

#endif

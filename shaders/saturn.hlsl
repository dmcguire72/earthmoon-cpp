#include "include/planet.hlsli"
#include "include/saturn_rings.hlsli"

Texture2D saturnMap : register(t21);

static const float MAP_MAX = 1.2;
static const float PHASE_NORM = 0.15327;      // ~(pi - phase)^3.092
static const float LIMB_FIT = 0.35;
static const float RINGSHINE_AZIMUTHS = 16.0;

float ringPhase(float cosPhase, float r) {
    float phase = acos(clamp(cosPhase, -1.0, 1.0));
    float solid = PHASE_NORM * pow(max(PI - phase, 0.0), 3.092) * (1.0 + 0.3 * exp(-phase / 0.006));
    float g = 0.7;
    float dust = (1.0 - g * g) / pow(1.0 + g * g + 2.0 * g * cosPhase, 1.5);   // cosPhase = -cos(scattering)
    float dusty = smoothstep(2.28, 2.31, r);
    return lerp(solid, dust, 0.7 * dusty);
}

float3 ringReflectance(RingSample s, float r, float mu0, float mu, bool sameSide, float cosPhase) {
    mu0 = max(mu0, 1e-3);
    mu = max(mu, 1e-3);
    float3 single = 0.25 * s.albedo * ringPhase(cosPhase, r);
    float3 light;
    if (sameSide) {
        light = single * (mu0 / (mu0 + mu)) * (1.0 - exp(-s.tau * (1.0 / mu + 1.0 / mu0)));
        light += 0.15 * s.albedo * s.albedo * (mu0 / (mu0 + mu)) * (1.0 - exp(-2.0 * s.tau));
    } else {
        if (abs(mu - mu0) < 1e-3) mu = mu0 + 1e-3;
        light = single * (mu0 / (mu - mu0)) * (exp(-s.tau / mu) - exp(-s.tau / mu0));
        light += 0.3 * s.albedo * s.albedo * (mu0 / (mu0 + mu)) * s.tau * exp(-s.tau);
    }
    return light;
}

float globeShadow(float3 p, float3 sun, float soft) {
    float3 stretch = float3(1.0, 1.0 / SATURN_POLAR, 1.0);
    float3 o = p * stretch;
    float3 d = normalize(sun * stretch);
    float along = -dot(o, d);
    if (along <= 0.0) return 1.0;
    float miss = length(o + d * along);
    float width = max(soft, along * planetSun.w);
    return saturate(0.5 + (miss - 1.0) / max(width, 1e-6));
}

float3 ringshine(float3 p, float3 normal, float3 sun) {
    static const float radius[4] = { 1.39, 1.68, 1.86, 2.15 };
    static const float width[4]  = { 0.28, 0.24, 0.23, 0.30 };
    float3 total = 0.0;
    [loop] for (int i = 0; i < 4; ++i) {
        float r = radius[i];
        RingSample s = ringAt(r, width[i]);
        float area = r * width[i] * TWO_PI / RINGSHINE_AZIMUTHS;
        [loop] for (int k = 0; k < 16; ++k) {
            float a = (k + 0.5) * TWO_PI / RINGSHINE_AZIMUTHS;
            float3 q = float3(r * cos(a), 0.0, r * sin(a));
            float3 to = q - p;
            float d2 = max(dot(to, to), 0.04);
            float3 dir = to * rsqrt(d2);
            float facing = dot(normal, dir);
            if (facing <= 0.0) continue;
            bool sameSide = p.y * sun.y >= 0.0;
            float3 light = ringReflectance(s, r, abs(sun.y), abs(dir.y), sameSide, dot(-dir, sun));
            // radiance = I/F * E_sun / pi
            total += light * facing * abs(dir.y) * area / (d2 * PI) * globeShadow(q, sun, 0.02);
        }
    }
    return total;
}

AtmosOut saturnPs(SkyV i) {
    PlanetHit sphere = tracePlanet(i.pos);

    float3 stretch = float3(1.0, 1.0 / SATURN_POLAR, 1.0);
    float3 eye = toPlanetBody(float3(0.0, 0.0, -PLANET_DIST));
    float3 sight = toPlanetBody(sphere.ray);
    float3 sun = toPlanetBody(planetSun.xyz);

    // globe
    float3 origin = eye * stretch;
    float3 dir = normalize(sight * stretch);
    float along = -dot(origin, dir);
    float3 closest = origin + dir * along;
    float b = length(closest);
    float coverage = saturate(0.5 + (1.0 - b) / sphere.pixel);
    float3 surface = b < 1.0 ? closest - dir * sqrt(1.0 - b * b) : closest / b;
    float3 point_ = surface / stretch;

    float3 n = normalize(surface * stretch);
    float lat = asin(clamp(n.y, -1.0, 1.0));
    float2 uv = float2(atan2(n.z, n.x) / TWO_PI, 0.5 - lat / PI);

    float3 nx = ddx(n), ny = ddy(n);
    float across = max(n.x * n.x + n.z * n.z, 1e-4);
    float down = sqrt(across);
    float2 dx = float2((n.x * nx.z - n.z * nx.x) / (across * TWO_PI), -nx.y / (down * PI));
    float2 dy = float2((n.x * ny.z - n.z * ny.x) / (across * TWO_PI), -ny.y / (down * PI));
    float3 reflectance = saturnMap.SampleGrad(smooth, uv, dx, dy).rgb * MAP_MAX;

    // where path from here to sun crosses rings
    float sunY = abs(sun.y) < 1e-5 ? 1e-5 : sun.y;
    float toRing = -point_.y / sunY;
    float shadowRadius = length(point_ + sun * toRing);
    float shadowWidth = max(fwidth(shadowRadius), 2.0 * planetSun.w * max(toRing, 0.0) / abs(sunY));

    float3 globe = 0.0;
    if (coverage > 0.0) {
        float mu0 = dot(n, sun);
        float mu = max(dot(n, -sight), 0.05);
        float3 k = ringMap.SampleLevel(lutSampler, float2(0.5, 0.75), 0.0).rgb;

        float direct = 1.0;
        if (toRing > 0.0) direct = ringTransmission(shadowRadius, shadowWidth, abs(sunY));

        float lit = saturate(mu0 / max(planetSun.w, 1e-4));
        float fit0 = max(mu0, LIMB_FIT), fit = max(mu, LIMB_FIT);
        float kMean = dot(k, 1.0 / 3.0);
        float3 limb = pow(fit0.xxx, k) * pow(fit.xxx, k - 1.0)
                    * pow(max(mu0, 1e-4) / fit0, kMean) * pow(mu / fit, kMean - 1.0);
        globe = reflectance * limb * lit * direct * SUN_E_OVER_PI;
        globe += reflectance * ringshine(point_, n, sun) * SUN_E_OVER_PI;
    }

    // rings
    float viewY = abs(sight.y) < 1e-6 ? 1e-6 : sight.y;
    float t = -eye.y / viewY;
    float3 hit = eye + sight * t;
    float r = length(hit.xz);

    // radial width of pixel on ring plane from neighbouring rays
    float3 viewX = toPlanetBody(viewRayFromPixel(i.pos + float4(1.0, 0.0, 0.0, 0.0)));
    float3 viewDown = toPlanetBody(viewRayFromPixel(i.pos + float4(0.0, 1.0, 0.0, 0.0)));
    float rx = length((eye - viewX * (eye.y / (abs(viewX.y) < 1e-6 ? 1e-6 : viewX.y))).xz);
    float ry = length((eye - viewDown * (eye.y / (abs(viewDown.y) < 1e-6 ? 1e-6 : viewDown.y))).xz);
    float footprint = clamp(abs(rx - r) + abs(ry - r), 1e-5, 0.5);

    float3 ring = 0.0;
    float through = 1.0;
    if (t > 0.0 && r + footprint > RING_INNER && r - footprint < RING_OUTER) {
        float mu = abs(viewY);
        float mu0 = abs(sunY);
        bool sameSide = eye.y * sun.y > 0.0;
        float cosPhase = dot(-sight, sun);
        float3 light = 0.0;
        through = 0.0;
        [loop] for (int k = 0; k < 8; ++k) {
            float at = r + footprint * ((k + 0.5) / 8.0 - 0.5);
            RingSample s = ringAt(at, footprint / 8.0);
            if (at <= RING_INNER || at >= RING_OUTER) s.tau = 0.0;
            float opacity = 1.0 - exp(-s.tau / max(mu, 1e-4));
            light += ringReflectance(s, at, mu0, mu, sameSide, cosPhase);
            through += 1.0 - opacity;
        }
        through /= 8.0;
        float soft = max(sphere.pixel, footprint);
        ring = light / 8.0 * globeShadow(hit, sun, soft);

        // saturnshine
        float3 towards = normalize(float3(hit.x, 0.0, hit.z));
        float angle = acos(clamp(dot(towards, sun), -1.0, 1.0));
        float phase = (sin(angle) + (PI - angle) * cos(angle)) / PI;
        RingSample mean = ringAt(r, footprint);
        ring += mean.albedo * float3(1.0, 0.86, 0.62) * (0.07 * phase / max(r * r * r, 1.0))
              * (1.0 - exp(-2.0 * mean.tau));
        ring *= SUN_E_OVER_PI;
    }

    // whether the ring lies in front of the globe along this ray
    float globeDistance = length(point_ - eye);
    bool ringInFront = t > 0.0 && t < globeDistance;

    float3 color = ringInFront ? ring + through * globe * coverage
                               : globe * coverage + (1.0 - coverage) * ring;

    AtmosOut o;
    o.color = float4(color, 1.0);
    o.trans = float4(((1.0 - coverage) * through).xxx, 1.0);
    return o;
}

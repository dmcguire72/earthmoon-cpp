#include "include/interstage.hlsli"
#include "include/transmittance.hlsli"
#include "include/noise.hlsli"
#include "include/fullscreen.hlsli"
#include "include/post.hlsli"
#include "include/saturn_rings.hlsli"

Texture2D sunSurfaceMap : register(t13);
Texture2D sunProminenceMap : register(t14);
static const float SUN_VIEW_FILL = 0.6;           // disk radius
static const float SUN_CENTRE_RADIANCE = 1.25e5;
static const float3 SUN_TINT = float3(1.0, 0.96, 0.92);
static const float3 LIMB_DARKENING = float3(0.40, 0.50, 0.62);
static const float3 H_ALPHA = float3(1.0, 0.10, 0.12);

//static const float PROMINENCE_LEVEL = 0.008;
static const float PROMINENCE_LEVEL = 1.5e-4;

static const float PROMINENCE_HEIGHT = 0.25;      // solar radii
static const float GLARE = 1.0e-3;                // scattered light
static const float GLARE_CORE_RAD = 0.002;
static const float3 ABI_PSF_X = float3(0.0923, 0.0896, 0.0872);
static const float3 ABI_PSF_Y = float3(0.0751, 0.0721, 0.0695);
static const float3 ABI_SCATTER = float3(0.0093, 0.0125, 0.0172);
static const float3 ABI_NOISE_FLOOR = float3(8.46e-7, 2.12e-7, 1.84e-7);
static const float3 ABI_NOISE_SLOPE = float3(3.90e-6, 9.79e-7, 8.47e-7);

static const float3x3 ACESInputMat = {
    { 0.59719, 0.35458, 0.04823 },
    { 0.07600, 0.90834, 0.01566 },
    { 0.02840, 0.13383, 0.83777 }
};

static const float3x3 ACESOutputMat = {
    {  1.60475, -0.53108, -0.07367 },
    { -0.10208,  1.10813, -0.00605 },
    { -0.00327, -0.07276,  1.07602 }
};

float3 RRTAndODTFit(float3 v, float peak) {
    float3 a = v * (v + 0.0245786) - 0.000090537;
    float3 b = v * (v / peak + 0.4329510) + 0.238081;
    return a / b;
}

float3 ACESFittedPeak(float3 color, float peak) {
    color = max(color, 0.0);
    color = mul(ACESInputMat, color);
    color = RRTAndODTFit(color, peak);
    color = mul(ACESOutputMat, color);
    return clamp(color, 0.0, peak);
}

float3 linearToSrgb(float3 c) {
    c = saturate(c);
    float3 lo = c * 12.92;
    float3 hi = 1.055 * pow(max(c, 0.0031308), 1.0 / 2.4) - 0.055;
    return lerp(lo, hi, step(0.0031308, c));
}

float3 sceneAt(int2 p) {
    int2 last = int2(resolution) - 1;
    return hdrScene.Load(int3(clamp(p, int2(0, 0), last), 0)).rgb;
}

float3 hash3(uint seed) {
    uint3 v = uint3(seed, seed ^ 0x9e3779b9u, seed ^ 0x7f4a7c15u) * 1664525u + 1013904223u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z;
    v.y += v.z * v.x;
    v.z += v.x * v.y;
    return float3(v >> 8u) / 16777216.0;
}

float3 satelliteRadiance(float2 uv, int2 p) {
    float3 l = sceneAt(p) * (1.0 - 2.0 * ABI_PSF_X - 2.0 * ABI_PSF_Y)
             + (sceneAt(p - int2(1, 0)) + sceneAt(p + int2(1, 0))) * ABI_PSF_X
             + (sceneAt(p - int2(0, 1)) + sceneAt(p + int2(0, 1))) * ABI_PSF_Y;

    uint pixel = uint(p.x) + uint(p.y) * uint(resolution.x);
    uint seed = pixel ^ (asuint(time) * 0x27d4eb2du);
    float3 n = (hash3(seed) - hash3(seed ^ 0x5bd1e995u)) * 2.449;
    float3 albedo = max(l / SUN_E_OVER_PI, 0.0);
    float shutter = max(exposure, 1.0);
    float3 variance = ABI_NOISE_FLOOR / (shutter * shutter) + ABI_NOISE_SLOPE * albedo / shutter;
    return l + n * sqrt(variance) * SUN_E_OVER_PI;
}

float3 sunDirection() {
    if (isPlanetView()) return planetSun.xyz;
    return isSunView() ? float3(0.0, 0.0, 1.0) : sunDir();
}

float sunRadius() {
    return isPlanetView() ? planetSun.w : SUN_RADIUS_RAD;
}

void sunPlane(float3 s, out float3 right, out float3 up) {
    up = normalize(sunAxis.xyz - s * dot(sunAxis.xyz, s));
    right = cross(up, s);
}

float3 sunTransmission(float3 ray, float pixelAngle) {
    if (isSunView()) return float3(1.0, 1.0, 1.0);

    if (isPlanetView()) {
        float3 centre = float3(0.0, 0.0, PLANET_DIST);
        float ahead = dot(centre, ray);
        if (ahead <= 0.0) return float3(1.0, 1.0, 1.0);
        float3 offset = ray * ahead - centre;
        bool saturn = cameraPadding > 6.5 && cameraPadding < 7.5;
        if (cameraPadding > 5.5)
            offset += sunAxis.xyz * dot(offset, sunAxis.xyz) *
                      (1.0 / (cameraPadding > 8.5 ? NEPTUNE_POLAR : cameraPadding > 7.5 ? URANUS_POLAR : saturn ? SATURN_POLAR : JUPITER_POLAR) - 1.0);
        float miss = length(offset);
        float clear = saturate(0.5 + (miss - 1.0) / max(ahead * pixelAngle, 1e-7));
        if (saturn) {
            float rise = dot(ray, sunAxis.xyz);
            float t = dot(centre, sunAxis.xyz) / (abs(rise) < 1e-6 ? 1e-6 : rise);
            if (t > 0.0)
                clear *= ringTransmission(length(ray * t - centre), t * pixelAngle / max(abs(rise), 0.05), abs(rise));
        }
        return clear.xxx;
    }

    float3 moonCentre = PLANET_CENTER + moonState.xyz;
    float along = dot(moonCentre, ray);
    float moonClear = 1.0;
    if (along > 0.0) {
        float miss = length(moonCentre - ray * along);
        moonClear = saturate(0.5 + (miss - MOON_RADIUS) / max(along * pixelAngle, 1e-7));
    }

    float3 o = toEarthLocal(-PLANET_CENTER);
    float3 d = toEarthLocal(ray);
    float3 os = o / GROUND_RADII;
    float3 ds = d / GROUND_RADII;
    float t = -dot(os, ds) / dot(ds, ds);
    if (t <= 0.0) return moonClear.xxx;
    float3 closest = o + d * t;
    if (length(os + ds * t) < 1.0) return float3(0.0, 0.0, 0.0);
    float altitude = ellipsoidAltitude(closest);
    if (altitude >= ATMOS_HEIGHT) return moonClear.xxx;
    // twice the depth from the tangent point out to space.
    float3 depth = 2.0 * sunOpticalDepth(PLANET_CENTER + fromEarthLocal(closest), ray);
    return exp(-(BETA_R * depth.x + BETA_M_EXT * depth.y + BETA_O * depth.z)) * moonClear;
}

ToneV toneMapVs(uint id : SV_VertexID) {
    SkyV base = skyVs(id);
    ToneV o;
    o.pos = base.pos;
    o.uv = base.uv;
    float3 s = sunDirection();
    float3 seen = float3(1.0, 1.0, 1.0);
    if (!isSunView() && s.z > 0.5) {
        float3 right, up;
        sunPlane(s, right, up);
        seen = float3(0.0, 0.0, 0.0);
        [loop] for (int k = 0; k < 32; ++k) {
            float r = sqrt((k + 0.5) / 32.0) * sunRadius();
            float sn, cs;
            sincos(k * 2.3999632, sn, cs);
            seen += sunTransmission(normalize(s + (right * cs + up * sn) * r), 1e-5);
        }
        seen /= 32.0;
    }
    o.sunSeen = float4(seen, 1.0);
    return o;
}

float sunNoise(float3 p) {
    float3 cell = floor(p);
    float3 f = p - cell;
    f = f * f * (3.0 - 2.0 * f);
    float2 k = float2(1.0, 0.0);
    return lerp(lerp(lerp(starHash(cell + k.yyy), starHash(cell + k.xyy), f.x),
                     lerp(starHash(cell + k.yxy), starHash(cell + k.xxy), f.x), f.y),
                lerp(lerp(starHash(cell + k.yyx), starHash(cell + k.xyx), f.x),
                     lerp(starHash(cell + k.yxx), starHash(cell + k.xxx), f.x), f.y), f.z);
}

float granules(float3 p, float seed) {
    float3 cell = floor(p);
    float3 f = p - cell;
    float2 nearest = float2(8.0, 8.0);
    [loop] for (int z = -1; z <= 1; ++z)
    [loop] for (int y = -1; y <= 1; ++y)
    [loop] for (int x = -1; x <= 1; ++x) {
        float3 offset = float3(x, y, z);
        float3 id = cell + offset + seed;
        float3 point_ = offset + float3(starHash(id), starHash(id + 19.19), starHash(id + 47.47)) - f;
        float d = dot(point_, point_);
        if (d < nearest.x) nearest = float2(d, nearest.x);
        else nearest.y = min(nearest.y, d);
    }
    return 0.11 * (smoothstep(0.0, 0.35, sqrt(nearest.y) - sqrt(nearest.x)) - 0.65);
}

float3 photosphere(float2 q, float3 right, float3 up, float3 s, float pixel) {
    float mu = sqrt(max(1.0 - dot(q, q), 0.0));
    float3 n = right * q.x + up * q.y - s * mu;
    float3 body = float3(dot(n, sunE0.xyz), dot(n, sunAxis.xyz), dot(n, sunE90.xyz));

    float2 uv = float2(atan2(body.z, body.x) / TWO_PI, acos(clamp(body.y, -1.0, 1.0)) / PI);
    float width, height;
    sunSurfaceMap.GetDimensions(width, height);
    float lod = max(log2(pixel / max(mu, 0.15) * width / TWO_PI), 0.0);
    float intensity = sunSurfaceMap.SampleLevel(smooth, uv, lod).r * (255.0 / 200.0);

    float nearby = sunSurfaceMap.SampleLevel(smooth, uv, max(lod, log2(width / 128.0))).r * (255.0 / 200.0);
    float active = smoothstep(0.004, 0.04, 1.0 - nearby);
    float network = smoothstep(0.55, 0.8, sunNoise(body * 160.0));
    intensity *= 1.0 + 0.35 * active * network * pow(1.0 - mu, 1.5) * step(0.9, intensity);

    float cells = 500.0;
    float detail = saturate((1.0 / (pixel * cells) - 1.5) / 2.0) * smoothstep(0.1, 0.45, mu);
    if (detail > 0.0) {
        float phase = time / 6.0;
        float a = floor(phase), b = phase - a;
        float grain = lerp(granules(body * cells, fmod(a, 64.0) * 7.31),
                           granules(body * cells, fmod(a + 1.0, 64.0) * 7.31), b);
        intensity *= 1.0 + grain * detail * smoothstep(0.5, 0.95, intensity);
    }

    float3 spot = pow(max(intensity, 0.02).xxx, float3(0.85, 1.0, 1.2));
    return SUN_CENTRE_RADIANCE * SUN_TINT * spot * pow(max(mu, 0.02).xxx, LIMB_DARKENING);
}

float3 solarLimb(float2 q, float3 right, float3 up, float pixel) {
    float r = length(q);
    float3 n = (right * q.x + up * q.y) / r;
    float3 body = float3(dot(n, sunE0.xyz), dot(n, sunAxis.xyz), dot(n, sunE90.xyz));
    float latitude = asin(clamp(body.y, -1.0, 1.0));
    float3 light = float3(0.0, 0.0, 0.0);

    float phaseA = frac(time * 0.15);
    float phaseB = frac(phaseA + 0.5);
    float weightA = 1.0 - abs(2.0 * phaseA - 1.0);

    float h = r - 1.0;
    if (h < PROMINENCE_HEIGHT) {
        float anchor = saturate(h / 0.04);
        float tSlow = fmod(time * 0.25, 256.0);
        float sway = (sunNoise(body * 14.0 + float3(0.0, 0.0, tSlow)) - 0.5) * 0.06 * anchor;
        float driftH = (sunNoise(body * 20.0 + float3(tSlow, 0.0, 0.0)) - 0.5) * 0.018 * anchor;
        float hSample = max(h + driftH, 0.0);

        float slot = frac(atan2(body.z, body.x) / TWO_PI) * 8.0;
        float u = saturate((latitude + sway) / PI + 0.5) * (511.0 / 512.0) + 0.5 / 512.0;
        float row = saturate(hSample / PROMINENCE_HEIGHT) * 63.0 + 0.5;
        float a = sunProminenceMap.SampleLevel(lutSampler, float2(u, (fmod(floor(slot), 8.0) * 64.0 + row) / 512.0), 0.0).r;
        float b = sunProminenceMap.SampleLevel(lutSampler, float2(u, (fmod(floor(slot) + 1.0, 8.0) * 64.0 + row) / 512.0), 0.0).r;

        float flowA = sunNoise(body * (28.0 + h * 90.0 - phaseA * 18.0));
        float flowB = sunNoise(body * (28.0 + h * 90.0 - phaseB * 18.0));
        float plasma = 0.65 + 0.70 * lerp(flowB, flowA, weightA);

        float prominence = pow(lerp(a, b, smoothstep(0.0, 1.0, frac(slot))), 1.5)
                         * smoothstep(PROMINENCE_HEIGHT, PROMINENCE_HEIGHT * 0.8, h)
                         * plasma;

        float spA = frac(time * 0.35);
        float spB = frac(spA + 0.5);
        float spW = 1.0 - abs(2.0 * spA - 1.0);
        float spNoise = lerp(sunNoise(body * (700.0 + h * 1500.0 - spB * 12.0)),
                             sunNoise(body * (700.0 + h * 1500.0 - spA * 12.0)), spW);
        float spicules = exp(-h / 0.003) * (0.4 + 0.9 * spNoise);
        light += H_ALPHA * SUN_CENTRE_RADIANCE * PROMINENCE_LEVEL * (prominence + 0.6 * spicules);
    }

    float profile = 1e-6 * (2.565 * pow(r, -17.0) + 1.425 * pow(r, -7.0) + 0.0532 * pow(r, -2.5));
    float rays = sunNoise(body * 7.0) * 0.7 + sunNoise(body * 19.0) * 0.3;
    float outA = sunNoise(body * (12.0 + r * 3.5 - phaseA * 6.0));
    float outB = sunNoise(body * (12.0 + r * 3.5 - phaseB * 6.0));
    float outflow = 0.70 + 0.60 * lerp(outB, outA, weightA);
    float streamers = 0.45 + 1.6 * rays * rays * outflow * lerp(1.0, 0.4, abs(body.y));
    light += SUN_CENTRE_RADIANCE * profile * streamers * float3(0.95, 0.97, 1.0) * smoothstep(6.0, 4.0, r);
    return light;
}

float3 sunLight(float2 pixelPos, float3 seen) {
    float3 s = sunDirection();
    float3 right, up;
    sunPlane(s, right, up);
    bool sunView = isSunView();
    float radius = sunRadius();
    float2 ndc = float2(pixelPos.x * 2.0 - resolution.x, resolution.y - pixelPos.y * 2.0) / resolution.y;

    float3 ray;
    float2 q;
    float pixel;
    if (sunView) {
        q = ndc / (SUN_VIEW_FILL * cameraZoom);
        pixel = 2.0 / (resolution.y * SUN_VIEW_FILL * cameraZoom);
        ray = float3(0.0, 0.0, 1.0);
    } else {
        ray = viewRayFromPixel(float4(pixelPos, 0.0, 1.0));
        float facing = dot(ray, s);
        if (facing <= 0.3) return float3(0.0, 0.0, 0.0);
        q = float2(dot(ray, right), dot(ray, up)) / (facing * radius);
        pixel = 2.0 * GOES_TAN_HALF_FOV / (cameraZoom * resolution.y * radius);
    }

    float r = length(q);
    float3 light = float3(0.0, 0.0, 0.0);
    if (r < 6.0) {
        float disk = saturate(0.5 + (1.0 - r) / pixel);
        float3 direct = float3(0.0, 0.0, 0.0);
        if (disk > 0.0) {
            float2 inside = q * min(1.0, 0.9995 / max(r, 1e-6));
            direct += disk * photosphere(inside, right, up, s, pixel);
        }
        if (disk < 1.0) direct += (1.0 - disk) * solarLimb(q * max(1.0, 1.0005 / max(r, 1e-6)), right, up, pixel);
        light += direct * sunTransmission(ray, pixel * radius);
    }

    float angle = r * radius;
    float inFrame = sunView ? 1.0 : smoothstep(0.85, 0.97, s.z);
    float irradiance = SUN_E_OVER_PI * PI;
    light += SUN_TINT * seen * (inFrame * GLARE * irradiance / (angle * angle + GLARE_CORE_RAD * GLARE_CORE_RAD));
    return light;
}

float4 toneMapPs(ToneV i) : SV_Target {
    int2 p = int2(i.pos.xy);
    float3 hdr;
    if (satelliteView > 0.5) {
        hdr = satelliteRadiance(i.uv, p);
    } else {
        hdr = sceneAt(p);
    }
    float3 gleam = max(bloomTex.SampleLevel(lutSampler, i.uv, 0).rgb, 0.0);
    float3 gleamTint = float3(0.76, 0.93, 1.24);
    bool moonOrSun = cameraPadding > 0.5 && !isPlanetView();
    float hdrStrength = moonOrSun ? 0.09 : 0.03;
    hdr += gleam * gleamTint * hdrStrength;
    hdr += sunLight(i.pos.xy, i.sunSeen.rgb);
    hdr *= exposure;
    float peak = (isHdr > 0.5) ? hdrPeakRatio : (1.0 / 0.983729);
    float3 mapped = ACESFittedPeak(hdr, peak);    
    float veilStrength = moonOrSun ? 0.03 : 0.008;
    mapped += gleam * exposure * gleamTint * veilStrength * (1.0 - saturate(mapped / peak));

    if (isHdr > 0.5) {
        return float4(mapped * scRgbScale, 1.0);
    }

    mapped = saturate(mapped);
    if (encodeSrgb > 0.5) {
        mapped = linearToSrgb(mapped);
    }
    return float4(mapped, 1.0);
}

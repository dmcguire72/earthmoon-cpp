cbuffer C : register(b0) {
    float time;
    float2 resolution;
    float exposure;
    float hdrPeakRatio;
    float scRgbScale;
    float isHdr;
    float encodeSrgb;
    float lutSliceW;
    float3 lutPad;
};
Texture2D earthMap : register(t0);
Texture2D moonMap : register(t1);
Texture2D nightMap : register(t2);
Texture2D specMap : register(t3);
Texture2D cloudMap : register(t4);
Texture2D normalMap : register(t5);
Texture2D hdrScene : register(t6);
Texture2D bloomTex : register(t7);
Texture2D skyMap : register(t8);
Texture2D moonNormalMap : register(t9);
Texture3D sunOpticalDepthLut : register(t10);
SamplerState smooth : register(s0);
SamplerState lutSampler : register(s1);

static const float PI = 3.14159265;
static const uint SLICES = 96, STACKS = 48;

static const float BUMPINESS = 1.35;

static const float WORLD_TO_KM = 4900.769;
static const float ATMOS_THICKNESS = 3.0;   // 1 = true to life, higher = bolder glow
static const float RAYLEIGH_SCALE_HEIGHT = 0.0016324 * ATMOS_THICKNESS;
static const float MIE_SCALE_HEIGHT = 0.00024486 * ATMOS_THICKNESS;

static const float3 PLANET_CENTER = float3(0.0, 0.0, 5.0);
static const float EARTH_FLATTENING = 1.0 / 298.257223563;
static const float EARTH_EQ_RADIUS = 6378.137 / WORLD_TO_KM;
static const float EARTH_POLAR_RADIUS = EARTH_EQ_RADIUS * (1.0 - EARTH_FLATTENING);
static const float EARTH_E2 = EARTH_FLATTENING * (2.0 - EARTH_FLATTENING);
static const float ATMOS_HEIGHT = 0.026 * ATMOS_THICKNESS;
static const float3 GROUND_RADII = float3(EARTH_EQ_RADIUS, EARTH_POLAR_RADIUS, EARTH_EQ_RADIUS);
static const float3 ATMOS_RADII = GROUND_RADII + ATMOS_HEIGHT;

static const float3 SUN_LUT_SIZE = float3(512.0, 128.0, 8.0);
static const float LUT_RC_MIN = (EARTH_POLAR_RADIUS * EARTH_POLAR_RADIUS) / EARTH_EQ_RADIUS;
static const float LUT_RC_MAX = (EARTH_EQ_RADIUS * EARTH_EQ_RADIUS) / EARTH_POLAR_RADIUS;

static const float SKY_BRIGHTNESS = 1.0;
// how strong the atmosphere colors things behind it: 0 = dims, 1 = physical.
static const float LIMB_TINT = 0.15;
// How many stops of extra exposure the Milky Way needs.
static const float SKY_STOPS = 8.0;
static const float SKY_YAW = 0.45;    // puts the galactic core left of Earth
static const float SKY_PITCH = 0.0;
static const float SKY_ROLL = -0.35;

static const float BLOOM_THRESHOLD = 1.1;
static const float BLOOM_KNEE = 0.7;
static const float BLOOM_INTENSITY = 0.31;

static const float FLARE_GHOST_INTENSITY = 0.02;
static const float FLARE_HALO_INTENSITY = 0.05;
static const float FLARE_DISPERSAL = 0.20;
static const float FLARE_HALO_WIDTH = 0.30;

struct V {
    float4 pos : SV_Position;
    float3 normal : NORMAL;
    float2 uv : TEXCOORD;
    float3 worldPos : TEXCOORD1;
    nointerpolation uint body : BODY;   // 0 = Earth, 1 = Moon, 2 = atmosphere
};

struct AtmosOut {
    float4 color : SV_Target0;
    float4 trans : SV_Target1;
};

float3 roll(float3 v, float a) {
    float s, c;
    sincos(a, s, c);
    return float3(c * v.x - s * v.y, s * v.x + c * v.y, v.z);
}

float3 view(float3 v) {
    float s, c;
    sincos(0.3, s, c);
    return float3(v.x, c * v.y + s * v.z, c * v.z - s * v.y);
}

float3 invView(float3 v) {
    float s, c;
    sincos(0.3, s, c);
    return float3(v.x, c * v.y - s * v.z, c * v.z + s * v.y);
}

float3 fromEarthLocal(float3 v) {
    return view(roll(v, -0.41));
}

float3 toEarthLocal(float3 v) {
    return roll(invView(v), 0.41);
}

float3 geodeticSurfacePoint(float lat, float lon) {
    float sinLat, cosLat, sinLon, cosLon;
    sincos(lat, sinLat, cosLat);
    sincos(lon, sinLon, cosLon);
    float primeVertical = EARTH_EQ_RADIUS / sqrt(max(1.0 - EARTH_E2 * sinLat * sinLat, 1e-6));
    float cyl = primeVertical * cosLat;
    return float3(cyl * sinLon, primeVertical * (1.0 - EARTH_E2) * sinLat, -cyl * cosLon);
}

void ellipsoidSurfaceFrame(float3 pLocal, out float3 pSurf, out float3 nSurf, out float altitude) {
    float q = length(pLocal / GROUND_RADII);
    if (q < 1e-6) {
        pSurf = float3(0.0, EARTH_POLAR_RADIUS, 0.0);
        nSurf = float3(0.0, 1.0, 0.0);
        altitude = -EARTH_POLAR_RADIUS;
        return;
    }

    float3 r2 = GROUND_RADII * GROUND_RADII;
    float3 invR2 = 1.0 / r2;
    float3 p0 = pLocal / q;
    float3 grad0 = p0 * invR2;
    float3 n0 = normalize(grad0);
    float lambda = dot(pLocal - p0, n0) / length(grad0);

    float minLambda = -0.5 * EARTH_POLAR_RADIUS * EARTH_POLAR_RADIUS;
    [unroll] for (int iter = 0; iter < 2; ++iter) {
        lambda = max(lambda, minLambda);
        float3 denom = r2 + lambda;
        float3 s = (pLocal * GROUND_RADII) / denom;
        float g = dot(s, s) - 1.0;
        float dg = -2.0 * dot(s * s, 1.0 / denom);
        lambda -= g / min(dg, -1e-12);
    }

    lambda = max(lambda, minLambda);
    pSurf = (pLocal * r2) / (r2 + lambda);
    nSurf = normalize(pSurf * invR2);
    altitude = dot(pLocal - pSurf, nSurf);
}

float ellipsoidAltitude(float3 pLocal) {
    float3 pSurf, nSurf;
    float altitude;
    ellipsoidSurfaceFrame(pLocal, pSurf, nSurf, altitude);
    return altitude;
}

float ellipsoidCurvatureRadius(float3 pSurf, float3 nSurf, float3 dLocal) {
    float3 tang = dLocal - nSurf * dot(nSurf, dLocal);
    float tangLen = length(tang);
    if (tangLen <= 1e-5) {
        return EARTH_EQ_RADIUS;
    }
    float3 tDir = tang / tangLen;
    float3 invR2 = 1.0 / (GROUND_RADII * GROUND_RADII);
    return clamp(length(pSurf * invR2) / max(dot(tDir, tDir * invR2), 1e-12),
                 LUT_RC_MIN, LUT_RC_MAX);
}

V vs(uint id : SV_VertexID) {
    static const float2 corner[6] = {
        float2(0,0), float2(1,0), float2(0,1),
        float2(1,0), float2(1,1), float2(0,1) };

    uint perSphere = SLICES * STACKS * 6;
    uint body = id / perSphere;
    uint tile = (id % perSphere) / 6;

    float2 uv = (float2(tile % SLICES, tile / SLICES) + corner[id % 6]) / float2(SLICES, STACKS);
    float lon = (uv.x - 0.5) * 2 * PI;
    float lat = (0.5 - uv.y) * PI;

    float orbit = time * 0.12 + 1.0;
    lon += (body == 1) ? orbit + PI : time * 0.3;

    float3 n = float3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
    float3 world;
    if (body == 0) {
        world = fromEarthLocal(geodeticSurfacePoint(lat, lon));
        n = fromEarthLocal(n);
    } else if (body == 2) {
        world = fromEarthLocal(n * (ATMOS_RADII + 0.002));
        n = fromEarthLocal(n);
    } else {
        world = view(n * 0.35 + float3(sin(orbit), 0, -cos(orbit)) * 2.6);
        n = view(n);
    }

    world.z += 5;

    V o;
    o.pos = float4(world.x * SHADER_X_SCALE, world.y * 2, (world.z - 1) * 20.0 / 19.0, world.z);
    o.normal = n;
    o.uv = uv;
    o.worldPos = world;
    o.body = body;
    return o;
}

struct SkyV {
    float4 pos : SV_Position;
    float2 uv : TEXCOORD;
};

SkyV skyVs(uint id : SV_VertexID) {
    float2 p = float2((id << 1) & 2, id & 2);
    SkyV o;
    o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0.999, 1);
    o.uv = p;
    return o;
}

float hash21(float2 p) {
    p = frac(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return frac(p.x * p.y);
}

float2 hash22(float2 p) {
    return float2(hash21(p + float2(17.1, 9.2)), hash21(p + float2(43.7, 31.8)));
}

float3 milkyWay(float2 uv) {
    float3 d = normalize(float3((uv.x - 0.5) * resolution.x / resolution.y,
                                0.5 - uv.y, 1.0));
    float s, c;
    sincos(SKY_ROLL, s, c);
    d.xy = float2(c * d.x - s * d.y, s * d.x + c * d.y);
    sincos(SKY_PITCH, s, c);
    d.yz = float2(c * d.y + s * d.z, c * d.z - s * d.y);
    sincos(SKY_YAW, s, c);
    d.xz = float2(c * d.x + s * d.z, c * d.z - s * d.x);

    float2 skyUv = float2(0.5 - atan2(d.x, d.z) / (2.0 * PI),
                          acos(clamp(d.y, -1.0, 1.0)) / PI);

    float3 color = skyMap.SampleLevel(smooth, skyUv, 0.0).rgb;
    return color * SKY_BRIGHTNESS * exp2(-SKY_STOPS);
}

float4 skyPs(SkyV i) : SV_Target {
    float2 pixel = i.uv * resolution;

    float2 cellA = floor(pixel / 8.0);
    float2 localA = frac(pixel / 8.0);
    float seedA = hash21(cellA);
    float2 centerA = 0.12 + hash22(cellA + 3.7) * 0.76;
    float distanceA = length((localA - centerA) * 8.0);
    float radiusA = lerp(0.48, 1.12, hash21(cellA + 71.3));
    float chanceA = smoothstep(0.93, 0.995, seedA);
    float coreA = 1.0 - smoothstep(radiusA * 0.42, radiusA + 0.55, distanceA);
    float twinkleA = 0.86 + 0.14 * sin(time * (0.7 + seedA * 1.8) + seedA * 6.2831);
    float3 tintA = lerp(float3(0.70, 0.80, 1.0), float3(1.0, 0.91, 0.77), hash21(cellA + 19.4));
    float3 stars = tintA * coreA * chanceA * twinkleA * lerp(0.005, 0.08, pow(hash21(cellA + 28.1), 3.0));

    float2 cellB = floor(pixel / 25.0);
    float2 localB = frac(pixel / 25.0);
    float seedB = hash21(cellB + 101.7);
    float2 centerB = 0.14 + hash22(cellB + 81.2) * 0.72;
    float distanceB = length((localB - centerB) * 25.0);
    float radiusB = lerp(1.0, 1.8, hash21(cellB + 56.8));
    float chanceB = smoothstep(0.982, 0.999, seedB);
    float coreB = 1.0 - smoothstep(radiusB * 0.35, radiusB + 0.8, distanceB);
    float3 tintB = lerp(float3(0.72, 0.84, 1.0), float3(1.0, 0.88, 0.70), hash21(cellB + 33.9));

    stars += tintB * coreB * chanceB * lerp(0.02, 1.5, pow(hash21(cellB + 12.3), 4.0));

    return float4(milkyWay(i.uv) + stars, 1.0);
}

bool rayEllipsoid(float3 origin, float3 direction, float3 radii, out float nearT, out float farT) {
    float3 oL = toEarthLocal(origin - PLANET_CENTER);
    float3 dL = toEarthLocal(direction);
    float3 os = oL / radii;
    float3 ds = dL / radii;
    float a = dot(ds, ds);
    float b = dot(os, ds);
    float c = dot(os, os) - 1.0;
    float h = b * b - a * c;
    if (h < 0.0) {
        nearT = 0.0;
        farT = 0.0;
        return false;
    }
    float root = sqrt(h);
    nearT = (-b - root) / a;
    farT = (-b + root) / a;
    return farT > 0.0;
}

float rayleighDensity(float altitude) {
    return exp(-max(altitude, 0.0) / RAYLEIGH_SCALE_HEIGHT);
}

float mieDensity(float altitude) {
    return exp(-max(altitude, 0.0) / MIE_SCALE_HEIGHT);
}

float ozoneDensity(float altitude) {
    float altitudeKm = max(altitude, 0.0) * WORLD_TO_KM / ATMOS_THICKNESS;
    return saturate(1.0 - abs(altitudeKm - 25.0) / 15.0);
}

float clusteredDistance(float u, float startT, float endT, float peakT) {
    float span = max(endT - startT, 0.000001);
    float split = saturate((peakT - startT) / span);
    if (u < split) {
        float v = u / max(split, 0.0001);
        return startT + (peakT - startT) * (1.0 - (1.0 - v) * (1.0 - v));
    }
    float v = (u - split) / max(1.0 - split, 0.0001);
    return peakT + (endT - peakT) * v * v;
}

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

float3 sunOpticalDepth(float3 samplePosition, float3 sunDir) {
    float groundNear, groundFar;
    bool groundHit = rayEllipsoid(samplePosition, sunDir, GROUND_RADII, groundNear, groundFar);
    if (groundHit && groundFar > 0.0001 && groundNear > -0.0001) {
        return float3(1.0e4, 1.0e4, 1.0e4);
    }

    float3 pLocal = toEarthLocal(samplePosition - PLANET_CENTER);
    float3 pSurf, nSurf;
    float altitude;
    ellipsoidSurfaceFrame(pLocal, pSurf, nSurf, altitude);
    if (altitude >= ATMOS_HEIGHT) {
        return float3(0.0, 0.0, 0.0);
    }

    float3 dLocal = normalize(toEarthLocal(sunDir));
    float mu = clamp(dot(nSurf, dLocal), -1.0, 1.0);
    float h0 = max(altitude, 0.0);

    float rc;
    float muEff = mu;
    if (mu < 0.0) {
        float3 pS = pLocal / GROUND_RADII;
        float3 dS = dLocal / GROUND_RADII;
        float tClosest = max(-dot(pS, dS) / max(dot(dS, dS), 1e-12), 0.0);
        float3 pClosest = pLocal + dLocal * tClosest;

        float3 pSurfC, nSurfC;
        float hMin;
        ellipsoidSurfaceFrame(pClosest, pSurfC, nSurfC, hMin);
        hMin = clamp(hMin, 0.0, h0);

        rc = ellipsoidCurvatureRadius(pSurfC, nSurfC, dLocal);
        float r = rc + h0;
        muEff = -sqrt(max((h0 - hMin) * (2.0 * rc + h0 + hMin), 0.0)) / max(r, 1e-6);
    } else {
        rc = ellipsoidCurvatureRadius(pSurf, nSurf, dLocal);
    }

    float rTop = rc + ATMOS_HEIGHT;
    float lutH = sqrt((rTop - rc) * (rTop + rc));
    float r = rc + h0;
    float rho = sqrt(max(h0 * (2.0 * rc + h0), 0.0));
    float v = saturate(rho / lutH);

    float topDiff = max((rTop - r) * (rTop + r), 0.0);
    float disc = r * r * muEff * muEff + topDiff;
    float d = (muEff >= 0.0)
        ? (topDiff / max(r * muEff + sqrt(disc), 1e-6))
        : max(-r * muEff + sqrt(disc), 0.0);

    float dMin = rTop - r;
    float dMax = rho + lutH;
    float u = saturate((d - dMin) / max(dMax - dMin, 1e-6));
    float w = saturate((rc - LUT_RC_MIN) / (LUT_RC_MAX - LUT_RC_MIN));

    float3 texUv = (float3(u, v, w) * (SUN_LUT_SIZE - 1.0) + 0.5) / SUN_LUT_SIZE;
    return sunOpticalDepthLut.SampleLevel(lutSampler, texUv, 0.0).rgb;
}

float rayleighPhase(float cosine) {
    return 0.0596831 * (1.0 + cosine * cosine); // 3 / (16 PI)
}

float miePhase(float cosine) {
    const float g = 0.8;
    float g2 = g * g;
    float denominator = max(1.0 + g2 - 2.0 * g * cosine, 0.001);
    return 0.1193662 * ((1.0 - g2) / (2.0 + g2)) *
           (1.0 + cosine * cosine) / pow(denominator, 1.5);
}

AtmosOut atmosphereScattering(float3 viewRayDirection, float3 sunDir) {
    AtmosOut o;
    o.color = float4(0.0, 0.0, 0.0, 1.0);
    o.trans = float4(1.0, 1.0, 1.0, 1.0);

    float3 rayDir = normalize(viewRayDirection);
    float outerNear, outerFar;
    if (!rayEllipsoid(float3(0.0, 0.0, 0.0), rayDir, ATMOS_RADII, outerNear, outerFar))
        return o;

    float groundNear, groundFar;
    bool hitsGround = rayEllipsoid(float3(0.0, 0.0, 0.0), rayDir, GROUND_RADII, groundNear, groundFar) && groundNear > outerNear;
    float rayEnd = hitsGround ? groundNear : outerFar;
    float rayStart = max(outerNear, 0.0);
    float rayLength = max(rayEnd - rayStart, 0.0);
    if (rayLength <= 0.00001) return o;

    const int VIEW_STEPS = 20;
    float opticalViewR = 0.0;
    float opticalViewM = 0.0;
    float opticalViewO = 0.0;
    float3 integrated = float3(0.0, 0.0, 0.0);

    const float3 betaR = float3(28.44, 66.45, 162.21);
    const float betaMSca = 19.59;
    const float betaMExt = 41.15;
    const float3 betaO = float3(3.19, 9.22, 0.417);

    float cosine = dot(rayDir, sunDir);
    float phaseR = rayleighPhase(cosine);
    float phaseM = miePhase(cosine);

    float3 planetCenter = PLANET_CENTER;
    float closestViewT = hitsGround
        ? rayEnd
        : clamp(dot(planetCenter, rayDir), rayStart, rayEnd);

    [loop] for (int k = 0; k < VIEW_STEPS; ++k) {
        float u0 = (float)k / VIEW_STEPS;
        float u1 = (float)(k + 1) / VIEW_STEPS;
        float um = (u0 + u1) * 0.5;
        float t0 = clusteredDistance(u0, rayStart, rayEnd, closestViewT);
        float t1 = clusteredDistance(u1, rayStart, rayEnd, closestViewT);
        float t = clusteredDistance(um, rayStart, rayEnd, closestViewT);
        float sampleStep = max(t1 - t0, 0.0) / ATMOS_THICKNESS;
        float3 samplePoint = rayDir * t;
        float altitude = ellipsoidAltitude(toEarthLocal(samplePoint - PLANET_CENTER));
        float densityR = rayleighDensity(altitude);
        float densityM = mieDensity(altitude);
        float densityO = ozoneDensity(altitude);

        float3 sunDepth = sunOpticalDepth(samplePoint, sunDir);
        float3 sunExtinction = betaR * sunDepth.x + betaMExt * sunDepth.y + betaO * sunDepth.z;
        float3 sunTransmittance = exp(-sunExtinction);

        float3 viewExtinction = betaR * opticalViewR + betaMExt * opticalViewM + betaO * opticalViewO;
        float3 viewTransmittance = exp(-viewExtinction);
        float3 scattering = betaR * (densityR * phaseR) + betaMSca * (densityM * phaseM);
        integrated += viewTransmittance * sunTransmittance * scattering * sampleStep;

        opticalViewR += densityR * sampleStep;
        opticalViewM += densityM * sampleStep;
        opticalViewO += densityO * sampleStep;
    }

    float3 totalExtinction = betaR * opticalViewR + betaMExt * opticalViewM + betaO * opticalViewO;
    float3 transmittanceRgb = exp(-totalExtinction);

    o.color = float4(integrated * (3.2 * 0.94), 1.0);
    if (!hitsGround) {
        float grey = dot(transmittanceRgb, float3(0.2126, 0.7152, 0.0722));
        transmittanceRgb = lerp(float3(grey, grey, grey), transmittanceRgb, LIMB_TINT);
    }
    o.trans = float4(lerp(float3(1.0, 1.0, 1.0), transmittanceRgb, 0.94), 1.0);
    return o;
}

float3 viewRayFromPixel(float4 pixelPosition) {
    float2 ndc = float2(
        (pixelPosition.x / max(resolution.x, 1.0)) * 2.0 - 1.0,
        1.0 - (pixelPosition.y / max(resolution.y, 1.0)) * 2.0
    );
    float aspect = resolution.x / max(resolution.y, 1.0);
    return normalize(float3(ndc.x * aspect * 0.5, ndc.y * 0.5, 1.0));
}

void earthFrameFromUv(float2 uv, out float3 normal, out float3 east, out float3 south, out float3 surfacePosition) {
    float lon = (uv.x - 0.5) * 2.0 * PI + time * 0.3;
    float lat = (0.5 - uv.y) * PI;

    normal = float3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
    east = float3(cos(lon), 0.0, sin(lon));
    south = float3(sin(lat) * sin(lon), -cos(lat), -sin(lat) * cos(lon));

    normal = fromEarthLocal(normal);
    east = fromEarthLocal(east);
    south = fromEarthLocal(south);
    surfacePosition = PLANET_CENTER + fromEarthLocal(geodeticSurfacePoint(lat, lon));
}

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

AtmosOut atmosPs(V i) {
    float3 sun = normalize(float3(-1.0, 0.2, -0.2));
    return atmosphereScattering(viewRayFromPixel(i.pos), sun);
}

float3 earthShadowOnMoon(float3 moonPos, float3 sunDir) {
    float3 oL = toEarthLocal(moonPos - PLANET_CENTER);
    float3 dL = toEarthLocal(sunDir);

    float3 oS = oL / GROUND_RADII;
    float3 dS = dL / GROUND_RADII;
    float tClosest = -dot(oS, dS) / max(dot(dS, dS), 1e-12);

    if (tClosest <= 0.0) {
        return float3(1.0, 1.0, 1.0);
    }

    float3 pClosestS = oS + dS * tClosest;
    float rNorm = length(pClosestS);

    float3 nSphere = (rNorm > 1e-5) ? (pClosestS / rNorm) : float3(0.0, 1.0, 0.0);
    float3 pSurf = nSphere * GROUND_RADII;
    float3 nSurf = normalize(nSphere / GROUND_RADII);

    float3 pClosestL = oL + dL * tClosest;
    float altitude = (rNorm >= 0.85)
        ? ellipsoidAltitude(pClosestL)
        : (rNorm - 1.0) * length(pSurf);

    const float PENUMBRA_HALF_ANGLE = 0.045;
    float limbAngle = atan2(altitude, tClosest);
    float directFrac = solarDiskVisibility(limbAngle, PENUMBRA_HALF_ANGLE);

    if (directFrac >= 0.9999) {
        return float3(1.0, 1.0, 1.0);
    }

    float umbraEdgeNorm = max(1.0 - (tClosest * PENUMBRA_HALF_ANGLE) / length(pSurf), 0.05);
    float u = saturate(1.0 - rNorm / umbraEdgeNorm);

    float hKm = -7.5 * log(0.02 + 0.80 * u);
    float alt = hKm * (ATMOS_THICKNESS / WORLD_TO_KM);

    float3 tangentDirWorld = fromEarthLocal(normalize(dL - nSurf * dot(nSurf, dL)));
    float3 tangentPosWorld = PLANET_CENTER + fromEarthLocal(pSurf + nSurf * alt);
    float3 limbDepth = 2.0 * sunOpticalDepth(tangentPosWorld, tangentDirWorld);

    const float3 betaR = float3(28.44, 66.45, 162.21);
    const float betaMExt = 41.15;
    const float3 betaO = float3(3.19, 9.22, 0.417);
    float3 limbTrans = exp(-(betaR * limbDepth.x + betaMExt * limbDepth.y + betaO * limbDepth.z));

    float cloudClear = smoothstep(0.0, 6.0, hKm) * 0.85 + 0.15;

    float3 refractedLight = limbTrans * cloudClear * 0.045;

    return lerp(refractedLight, float3(1.0, 1.0, 1.0), directFrac);
}

float4 ps(V i) : SV_Target {
    float3 sun = normalize(float3(-1.0, 0.2, -0.2));

    float3 normal = normalize(i.normal);
    if (i.body == 1) {
        float3 rock = moonMap.Sample(smooth, i.uv).rgb;
        float orbit = time * 0.12 + 1.0;

        float lon = (i.uv.x - 0.5) * 2 * PI + orbit + PI;
        float lat = (0.5 - i.uv.y) * PI;
        float3 moonEast = view(float3(cos(lon), 0, sin(lon)));
        float3 moonSouth = view(float3(sin(lat) * sin(lon), -cos(lat), -sin(lat) * cos(lon)));
        float2 relief = (moonNormalMap.Sample(smooth, i.uv).rg - 128.0 / 255.0) * 2.0;
        float3 rough = normalize(normal + relief.x * moonEast + relief.y * moonSouth);

        float3 toEarth = normalize(PLANET_CENTER - i.worldPos);
        float earthPhase = saturate(0.5 - 0.5 * dot(-toEarth, -sun));
        float earthshine = 0.06 * pow(earthPhase, 1.5) * saturate(dot(normal, toEarth) * 2.0);

        float3 shadow = earthShadowOnMoon(i.worldPos, sun);
        float moonDay = saturate(dot(rough, sun)) * saturate(dot(normal, sun) * 8.0);
        return float4(rock * (0.002 + earthshine + shadow * moonDay * 2.2), 1.0);
    }

    float3 east;
    float3 south;
    float3 surfacePosition;
    earthFrameFromUv(i.uv, normal, east, south, surfacePosition);

    float3 day = earthMap.Sample(smooth, i.uv).rgb;
    float3 lights = nightMap.Sample(smooth, i.uv).rgb;
    float water = specMap.Sample(smooth, i.uv).r;
    float2 slope = (normalMap.Sample(smooth, i.uv).rg - 128.0 / 255.0) * 2.0 * BUMPINESS;

    float2 cloudUv = i.uv - float2(time * 0.006, 0.0);
    float cloud = cloudMap.Sample(smooth, cloudUv).r;
    float cover = smoothstep(0.0953, 0.4770, cloud) * 0.78;

    float3 bumped = normalize(normal + slope.x * normalize(east) + slope.y * normalize(south));
    float horizonCosine = dot(normal, sun);
    float solarCosine = dot(bumped, sun);

    const float SUN_ANGULAR_RADIUS = 0.00465;
    float horizonVisibility = solarDiskVisibility(horizonCosine, SUN_ANGULAR_RADIUS);
    float sunVisibility = solarDiskVisibility(solarCosine, SUN_ANGULAR_RADIUS) * horizonVisibility;
    float directIrradiance = solarDiskIrradiance(solarCosine, SUN_ANGULAR_RADIUS);
    float cloudIrradiance = solarDiskIrradiance(horizonCosine, SUN_ANGULAR_RADIUS);

    float twilightVisibility = smoothstep(-0.035, 0.018, solarCosine);
    float nightVisibility = 1.0 - twilightVisibility;

    float3 solarTransmittance = float3(0.0, 0.0, 0.0);
    if (horizonCosine > -SUN_ANGULAR_RADIUS) {
        float3 sampleSunDir = sun;
        if (horizonCosine < 0.0005) {
            float3 tangentSun = sun - normal * horizonCosine;
            float tangentLen = length(tangentSun);
            sampleSunDir = (tangentLen > 1e-5)
                ? normalize((tangentSun / tangentLen) + normal * 0.0005)
                : normal;
        }
        float3 surfaceSunDepth = sunOpticalDepth(surfacePosition, sampleSunDir);
        const float3 surfaceBetaR = float3(28.44, 66.45, 162.21);
        const float surfaceBetaMExt = 41.15;
        const float3 surfaceBetaO = float3(3.19, 9.22, 0.417);
        solarTransmittance = exp(-(surfaceBetaR * surfaceSunDepth.x +
                                   surfaceBetaMExt * surfaceSunDepth.y +
                                   surfaceBetaO * surfaceSunDepth.z));
    }
    float3 daySurface = day * (0.0005 * sunVisibility + directIrradiance * horizonVisibility * 2.2) * solarTransmittance;

    float3 cleanLights = max(lights - 0.004, 0.0);
    float3 nightLights = pow(max(cleanLights, 1e-6), 0.82) * step(0.0001, cleanLights) * 3.8;
    float3 nightSurface = nightLights * nightVisibility;

    float3 nightAmbient = (day * 0.015 + float3(0.0008, 0.0010, 0.0014)) * float3(0.92, 0.96, 1.02) * nightVisibility;

    float twilight = exp(-max(-solarCosine, 0.0) / 0.055) *
                     (1.0 - smoothstep(0.012, 0.075, solarCosine));
    float3 twilightFill = day * float3(0.03, 0.045, 0.08) * (0.06 * twilight);
    float3 ground = daySurface + nightSurface + nightAmbient + twilightFill;

    float3 toCamera = normalize(-surfacePosition);
    float3 halfway = normalize(sun + toCamera);
    float glint = pow(saturate(dot(bumped, halfway)), 72.0);
    float3 shine = float3(1.0, 0.94, 0.82) * glint * water * sunVisibility * 10.0;
    ground += shine;

    float cloudTwilight = exp(-max(-horizonCosine, 0.0) / 0.055) *
                          (1.0 - smoothstep(0.012, 0.075, horizonCosine));
    float3 cloudLight = 0.004 + 2.1 * cloudIrradiance * solarTransmittance + 0.05 * cloudTwilight;
    float3 cloudColor = float3(0.91, 0.94, 1.0) * cloudLight;
    cloudColor += nightSurface * 0.12;
    return float4(lerp(ground, cloudColor, cover), 1.0);
}

float4 bloomExtractPs(SkyV i) : SV_Target {
    float2 texel = 1.0 / max(resolution, 1.0);
    float3 c = (
        hdrScene.Sample(smooth, saturate(i.uv + float2(-texel.x, -texel.y))).rgb +
        hdrScene.Sample(smooth, saturate(i.uv + float2( texel.x, -texel.y))).rgb +
        hdrScene.Sample(smooth, saturate(i.uv + float2(-texel.x,  texel.y))).rgb +
        hdrScene.Sample(smooth, saturate(i.uv + float2( texel.x,  texel.y))).rgb
    ) * 0.25 * exposure;
    // Limit glare so overexposed Earth doesn't wash out the sky.
    c = min(c, 8.0);

    float brightness = max(c.r, max(c.g, c.b));
    float soft = clamp(brightness - BLOOM_THRESHOLD + BLOOM_KNEE, 0.0, 2.0 * BLOOM_KNEE);
    soft = (soft * soft) / (4.0 * BLOOM_KNEE + 0.00001);
    float contrib = max(soft, brightness - BLOOM_THRESHOLD) / max(brightness, 0.00001);
    return float4(c * contrib, 1.0);
}

float4 bloomBlur(float2 uv, float2 dir) {
    static const float weights[5] = { 0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216 };
    float3 sum = bloomTex.Sample(smooth, saturate(uv)).rgb * weights[0];
    [unroll] for (int k = 1; k < 5; ++k) {
        float2 off = dir * (float)k;
        sum += bloomTex.Sample(smooth, saturate(uv + off)).rgb * weights[k];
        sum += bloomTex.Sample(smooth, saturate(uv - off)).rgb * weights[k];
    }
    return float4(sum, 1.0);
}

float4 bloomBlurHPs(SkyV i) : SV_Target {
    return bloomBlur(i.uv, float2(4.0 / max(resolution.x, 1.0), 0.0));
}

float4 bloomBlurVPs(SkyV i) : SV_Target {
    return bloomBlur(i.uv, float2(0.0, 4.0 / max(resolution.y, 1.0)));
}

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

float3 sampleChromatic(float2 uv, float2 dir, float3 dist) {
    return float3(
        bloomTex.Sample(smooth, saturate(uv + dir * dist.r)).r,
        bloomTex.Sample(smooth, saturate(uv + dir * dist.g)).g,
        bloomTex.Sample(smooth, saturate(uv + dir * dist.b)).b
    );
}

float3 computeLensFlare(float2 uv) {
    float2 flipped = 1.0 - uv;
    float2 ghostVec = (float2(0.5, 0.5) - flipped) * FLARE_DISPERSAL;
    float2 haloVec = normalize(ghostVec + 1e-6) * FLARE_HALO_WIDTH;

    float3 distortion = float3(-0.008, 0.0, 0.008);
    float2 dir = normalize(ghostVec + 1e-6);

    float3 result = 0.0;

    [unroll] for (int i = 0; i < 4; ++i) {
        float2 offset = flipped + ghostVec * (float)i;
        float2 edgeFade = smoothstep(float2(0.0, 0.0), float2(0.02, 0.02), offset) *
                          (1.0 - smoothstep(float2(0.98, 0.98), float2(1.0, 1.0), offset));
        float weight = length(float2(0.5, 0.5) - offset) / 0.7071;
        weight = pow(saturate(1.0 - weight), 4.0) * edgeFade.x * edgeFade.y;
        result += sampleChromatic(offset, dir, distortion) * weight;
    }

    float2 haloUv = flipped + haloVec;
    float2 haloEdge = smoothstep(float2(0.0, 0.0), float2(0.02, 0.02), haloUv) *
                      (1.0 - smoothstep(float2(0.98, 0.98), float2(1.0, 1.0), haloUv));
    float haloWeight = length(float2(0.5, 0.5) - haloUv) / 0.7071;
    haloWeight = pow(saturate(1.0 - haloWeight), 5.0) * haloEdge.x * haloEdge.y;
    result += sampleChromatic(haloUv, dir, distortion) * haloWeight * FLARE_HALO_INTENSITY;

    return result * FLARE_GHOST_INTENSITY;
}

float4 toneMapPs(SkyV i) : SV_Target {
    float3 hdr = hdrScene.Load(int3(i.pos.xy, 0)).rgb * exposure;
    hdr += bloomTex.Sample(smooth, saturate(i.uv)).rgb * BLOOM_INTENSITY;
    hdr += computeLensFlare(i.uv);
    float peak = (isHdr > 0.5) ? hdrPeakRatio : (1.0 / 0.983729);
    float3 mapped = ACESFittedPeak(hdr, peak);

    if (isHdr > 0.5) {
        return float4(mapped * scRgbScale, 1.0);
    }

    mapped = saturate(mapped);
    if (encodeSrgb > 0.5) {
        mapped = linearToSrgb(mapped);
    }
    return float4(mapped, 1.0);
}
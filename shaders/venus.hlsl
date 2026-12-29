#include "include/planet.hlsli"
#include "include/noise.hlsli"

static const float VENUS_CLOUD_PERIOD = 4.4 * 86400.0;
static const float R_CLOUD  = 1.0;
static const float R_ATM    = 1.020;
static const float H_RAY    = 0.00080;
static const float H_AERO   = 0.00062;

static const float3 BETA_RAY_S  = float3(0.045, 0.105, 0.255) * 6.0;
static const float3 BETA_AERO_S = float3(1.0, 0.98, 0.90) * 16.0;
static const float3 BETA_AERO_A = float3(0.002, 0.005, 0.045) * 16.0;

float venusNoise(float3 p) {
    float3 cell = floor(p);
    float3 f = p - cell;
    f = f * f * (3.0 - 2.0 * f);
    float2 k = float2(1.0, 0.0);
    return lerp(lerp(lerp(starHash(cell + k.yyy), starHash(cell + k.xyy), f.x),
                     lerp(starHash(cell + k.yxy), starHash(cell + k.xxy), f.x), f.y),
                lerp(lerp(starHash(cell + k.yyx), starHash(cell + k.xyx), f.x),
                     lerp(starHash(cell + k.yxx), starHash(cell + k.xxx), f.x), f.y), f.z);
}

float rayleighPhase(float cosTheta) {
    return (3.0 / (16.0 * 3.14159265)) * (1.0 + cosTheta * cosTheta);
}

float hgPhase(float cosTheta, float g) {
    float g2 = g * g;
    return (1.0 - g2) / (4.0 * 3.14159265 * pow(max(1.0 + g2 - 2.0 * g * cosTheta, 1e-4), 1.5));
}

float venusAeroPhase(float cosTheta) {
    float fwd = hgPhase(cosTheta, 0.82);
    float bwd = hgPhase(cosTheta, -0.25);
    float dblHG = 0.88 * fwd + 0.12 * bwd;

    float theta = acos(clamp(cosTheta, -1.0, 1.0));
    float dTheta = abs(theta - 2.95);
    float glory = 0.40 * exp(-pow(dTheta / 0.045, 2.0))
                + 0.15 * exp(-pow((dTheta - 0.075) / 0.030, 2.0));

    return dblHG + glory;
}

float3 chandrasekharH(float mu, float3 ssa) {
    return (1.0 + 2.0 * mu) / (1.0 + 2.0 * mu * sqrt(max(1.0 - ssa, 1e-4)));
}

float3 cloudReflectance(float mu, float mu0, float cosPhase, float3 ssa) {
    float p = lerp(1.0 / (4.0 * 3.14159265), venusAeroPhase(-cosPhase), 0.25);
    float3 H_mu  = chandrasekharH(mu, ssa);
    float3 H_mu0 = chandrasekharH(mu0, ssa);
    return (ssa / (4.0 * max(mu + mu0, 1e-4))) * (p - 1.0 + H_mu * H_mu0);
}

void getAtmDensities(float r, out float dRay, out float dAero) {
    float alt = max(r - R_CLOUD, 0.0);
    dRay  = exp(-alt / H_RAY);
    dAero = exp(-alt / H_AERO);
    dAero += 0.08 * exp(-pow((alt - 0.0075) / 0.0018, 2.0));
}

float3 sunOpticalDepth(float3 p, float3 sunDir) {
    float b = dot(p, sunDir);
    float c = dot(p, p) - (R_CLOUD * R_CLOUD);
    float d = b * b - c;
    if (b < 0.0 && d > 0.0 && (-b - sqrt(d)) > 0.0) {
        return float3(1e6, 1e6, 1e6);
    }

    float distToTop = -b + sqrt(b * b - (dot(p, p) - (R_ATM * R_ATM)));
    float dt = distToTop / 3.0;
    float3 optDepth = 0.0;

    [unroll]
    for (int j = 0; j < 3; ++j) {
        float3 sp = p + sunDir * ((float(j) + 0.5) * dt);
        float dR, dA;
        getAtmDensities(length(sp), dR, dA);
        optDepth += (BETA_RAY_S * dR + (BETA_AERO_S + BETA_AERO_A) * dA) * dt;
    }
    return optDepth;
}

AtmosOut venusPs(SkyV i) {
    PlanetHit h = tracePlanet(i.pos);
    float3 sun   = planetSun.xyz;
    float3 toCam = -h.ray;

    if (h.coverage <= 0.0 && h.radius >= R_ATM) {
        AtmosOut o;
        o.color = 0.0;
        o.trans = 1.0;
        return o;
    }

    float3 n = toPlanetBody(h.normal);
    float absLat = abs(n.y);
    float latSign = (n.y >= 0.0) ? 1.0 : -1.0;

    float turn = frac(time * TIME_SCALE / VENUS_CLOUD_PERIOD) * TWO_PI;
    float diffTurn = turn * (1.0 + 0.12 * (1.0 - n.y * n.y));
    float3 q = rotProgradeY(n, -diffTurn);

    float chevronArm = 0.38 * saturate(q.x + 0.35);
    float yWave = exp(-pow((absLat - chevronArm) / 0.12, 2.0)) * smoothstep(-0.6, 0.4, q.x);

    float warp = venusNoise(q * 2.8) - 0.5;
    float3 streakCoord = float3(q.x * 2.2, (q.y + 0.20 * warp + 0.18 * latSign * q.y * q.x) * 16.0, q.z * 2.2);
    float streaks = venusNoise(streakCoord) * 0.65 + venusNoise(streakCoord * 2.6 + 9.3) * 0.35;

    float subsolar = saturate(dot(h.normal, sun)) * (1.0 - smoothstep(0.15, 0.50, absLat));
    float convectiveCells = venusNoise(q * 18.0) * 0.7 + venusNoise(q * 36.0) * 0.3;

    float collar = exp(-pow((absLat - 0.86) / 0.045, 2.0));
    float hood   = smoothstep(0.85, 0.96, absLat);

    float detail = lerp(streaks, convectiveCells, subsolar * 0.6);
    float absorber = 0.42 + 0.38 * (detail - 0.5) - 0.22 * yWave + 0.14 * collar - 0.35 * hood;
    absorber = saturate(absorber);

    float3 ssa = float3(0.9995 - 0.003 * absorber,
                        0.9970 - 0.015 * absorber,
                        0.9600 - 0.085 * absorber);

    bool hitsCloud = (h.coverage > 0.0);
    float3 pStart, pEnd;
    int marchSteps;

    if (hitsCloud) {
        float3 pCloud = h.normal * R_CLOUD;
        float muCam = max(dot(h.normal, toCam), 1e-4);
        float distToEntry = -muCam + sqrt(muCam * muCam + (R_ATM * R_ATM - R_CLOUD * R_CLOUD));
        pStart = pCloud + toCam * distToEntry;
        pEnd   = pCloud;
        marchSteps = 8;
    } else {
        float b = h.radius;
        float halfChord = sqrt(max(R_ATM * R_ATM - b * b, 0.0));
        float3 pMid = h.normal * b;
        pStart = pMid + h.ray * (-halfChord);
        pEnd   = pMid + h.ray * (+halfChord);
        marchSteps = 14;
    }

    float stepSize = length(pEnd - pStart) / float(marchSteps);
    float3 marchDir = normalize(pEnd - pStart);
    float cosTheta = dot(marchDir, sun);
    float pRay  = rayleighPhase(cosTheta);
    float pAero = venusAeroPhase(cosTheta);

    float3 inScattered = 0.0;
    float3 optDepthCam = 0.0;

    [loop]
    for (int s = 0; s < marchSteps; ++s) {
        float3 pos = pStart + marchDir * ((float(s) + 0.5) * stepSize);
        float r = length(pos);
        float dR, dA;
        getAtmDensities(r, dR, dA);

        float3 sExt = (BETA_RAY_S * dR + (BETA_AERO_S + BETA_AERO_A) * dA);
        optDepthCam += sExt * stepSize;

        float3 sunTau = sunOpticalDepth(pos, sun);
        float3 sunTrans = exp(-sunTau);

        float3 sScat = (BETA_RAY_S * dR * pRay + BETA_AERO_S * dA * pAero);
        inScattered += sScat * sunTrans * exp(-optDepthCam) * stepSize;
    }

    float3 surfaceRadiance = 0.0;
    if (hitsCloud) {
        float mu0 = dot(h.normal, sun);
        float mu  = max(dot(h.normal, toCam), 0.04);
        float cosPhase = dot(toCam, sun);

        float lit = saturate((mu0 + 0.08) / 1.08);
        float mu0_eff = max(mu0, 0.0) + 0.04 * exp(min(mu0, 0.0) / 0.03);

        float3 cloudBRDF = cloudReflectance(mu, mu0_eff, cosPhase, ssa);
        float3 sunTransToCloud = exp(-sunOpticalDepth(h.normal * R_CLOUD, sun));

        surfaceRadiance = cloudBRDF * sunTransToCloud * lit * 3.14159265;
    }

    float3 camTrans = exp(-optDepthCam);
    float3 finalColor = (inScattered + surfaceRadiance * camTrans) * SUN_E_OVER_PI;

    AtmosOut o;
    o.color = float4(finalColor * (hitsCloud ? h.coverage : 1.0), 1.0);
    o.trans = float4(lerp(camTrans, 0.0, h.coverage), 1.0);
    return o;
}
#include "include/planet.hlsli"
#include "include/noise.hlsli"

static const float INV_4PI       = 1.0 / (4.0 * PI);
static const float R_CLOUD       = 1.0;
static const float R_ATM         = 1.010;
static const float H_RAY         = 0.00078;
static const float H_AERO        = 0.00065;
static const float HAZE_DET_ALT  = 0.0024;
static const float HAZE_DET_SIG  = 0.00048;

static const float VENUS_CLOUD_PERIOD   = 4.35 * 86400.0;
static const float SUN_ANG_RADIUS_VENUS = 0.00644;
static const float CLOUD_G_EFF          = 0.71;

static const float3 BETA_RAY_S  = float3(1.2, 2.5, 5.6);
static const float3 BETA_AERO_S = float3(14.0, 15.5, 17.5);
static const float3 BETA_AERO_A = float3(0.04, 0.14, 0.85);

static const float CLOUD_CONTRAST = 0.82;  // 0.5 = true-color, 1.4 = stronger bands
static const float GLORY_STRENGTH = 1.0;  // chromatic glory near full phase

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

float venusFbm3(float3 p) {
    float sum = 0.0;
    float amp = 0.56;
    [unroll]
    for (int i = 0; i < 3; ++i) {
        sum += amp * venusNoise(p);
        p = p * 2.07 + float3(13.7, -7.3, 5.1);
        amp *= 0.48;
    }
    float avg = sum / (0.56 + 0.56 * 0.48 + 0.56 * 0.48 * 0.48);

    return saturate((avg - 0.5) * 2.3 + 0.5);
}

float rayleighPhase(float cosine) {
    return 0.0596831 * (1.0 + cosine * cosine); // 3 / (16 PI)
}

float hgPhase(float cosTheta, float g) {
    float g2 = g * g;
    float denom = max(1.0 + g2 - 2.0 * g * cosTheta, 1e-4);
    return (1.0 - g2) * INV_4PI / (denom * sqrt(denom));
}

float venusHazePhase(float cosScatter) {
    float fwd  = hgPhase(cosScatter, 0.78);
    float peak = hgPhase(cosScatter, 0.91);
    float bwd  = hgPhase(cosScatter, -0.22);
    return 0.72 * fwd + 0.14 * peak + 0.14 * bwd;
}

float3 venusGloryDelta(float alpha) {
    float3 r1 = float3(0.247, 0.209, 0.171); // ~14.1° (R), ~12.0° (G), ~9.8° (B)
    float3 w1 = float3(0.055, 0.047, 0.039);
    float3 r2 = r1 * 1.62;
    float3 w2 = w1 * 0.85;

    float3 d1 = (alpha - r1) / w1;
    float3 d2 = (alpha - r2) / w2;
    float  d0 = alpha / 0.060;

    return GLORY_STRENGTH * (0.28 * exp(-d1 * d1) + 0.10 * exp(-d2 * d2) + 0.20 * exp(-d0 * d0));
}

float3 venusCloudPhaseNorm(float cosPhase) {
    float alpha = acos(clamp(cosPhase, -1.0, 1.0));
    float back  = 4.0 * PI * hgPhase(-cosPhase, -0.18);
    float fwd   = 4.0 * PI * hgPhase(-cosPhase,  0.42);
    return (0.60 * back + 0.40 * fwd) + venusGloryDelta(alpha);
}

float3 hapkeH(float mu, float3 wEff, float3 r0) {
    mu = max(mu, 1e-4);
    float3 term  = r0 + 0.5 * (1.0 - 2.0 * r0 * mu) * log((1.0 + mu) / mu);
    float3 denom = max(1.0 - wEff * mu * term, 1e-4);
    return 1.0 / denom;
}

float3 cloudReflectance(float mu, float mu0, float cosPhase, float3 ssa) {
    float3 g    = CLOUD_G_EFF;
    float3 s    = sqrt(max((1.0 - ssa) / max(1.0 - ssa * g, 1e-4), 1e-6));
    float3 wEff = 1.0 - s * s;
    float3 r0   = (1.0 - s) / (1.0 + s);

    float3 H_mu  = hapkeH(mu,  wEff, r0);
    float3 H_mu0 = hapkeH(mu0, wEff, r0);

    float3 pNorm     = venusCloudPhaseNorm(cosPhase);
    float3 singleRes = (pNorm - 1.0) * 0.45;
    float3 multi     = (wEff / max(ssa, 1e-4)) * (H_mu * H_mu0);
    return 0.25 * ssa * (mu0 / max(mu + mu0, 1e-4)) * max(singleRes + multi, 0.0);
}

void getAtmDensities(float3 pos, out float dRay, out float dAero) {
    float r = length(pos);
    float alt = max(r - R_CLOUD, 0.0);

    dRay = exp(-alt / H_RAY);

    float absLat = abs(toPlanetBody(pos / max(r, 1e-5)).y);
    float polarBoost = 1.0 + 0.65 * smoothstep(0.60, 0.96, absLat);

    float baseHaze = exp(-alt / H_AERO);
    float zDet = (alt - HAZE_DET_ALT) / HAZE_DET_SIG;
    float detachedHaze = 0.07 * exp(-zDet * zDet);

    dAero = (baseHaze + detachedHaze) * polarBoost;
}

float warpStep(float t) {
    return 0.28 * t + 0.72 * t * t;
}

float3 sunOpticalDepth(float3 p, float3 sunDir, out float sunVis) {
    float b  = dot(p, sunDir);
    float pp = dot(p, p);

    sunVis = 1.0;
    if (b < 0.0) {
        float rMin   = sqrt(max(pp - b * b, 0.0));
        float sunRad = (-b) * SUN_ANG_RADIUS_VENUS;
        sunVis = smoothstep(R_CLOUD - sunRad, R_CLOUD + sunRad, rMin);
        if (sunVis <= 1e-4) {
            return float3(1e6, 1e6, 1e6);
        }
    }

    float disc = b * b - (pp - R_ATM * R_ATM);
    float distToTop = max(-b + sqrt(max(disc, 0.0)), 0.0);

    float3 optDepth = 0.0;
    const int SUN_STEPS = 4;

    [unroll]
    for (int j = 0; j < SUN_STEPS; ++j) {
        float t0   = warpStep(float(j)     / float(SUN_STEPS));
        float t1   = warpStep(float(j + 1) / float(SUN_STEPS));
        float dt   = (t1 - t0) * distToTop;
        float tMid = 0.5 * (t0 + t1) * distToTop;

        float dR, dA;
        getAtmDensities(p + sunDir * tMid, dR, dA);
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
    float absLat  = abs(n.y);
    float latSign = (n.y >= 0.0) ? 1.0 : -1.0;

    float turn = frac(moonState.w * TIME_SCALE / VENUS_CLOUD_PERIOD) * TWO_PI;
    float diffRate = 1.0 + 0.12 * (1.0 - n.y * n.y);
    float3 q = rotProgradeY(n, -(turn * diffRate));

    float macroWarp = venusFbm3(q * 2.1 + float3(3.1, 0.0, -1.7)) - 0.5;
    float3 qw = rotProgradeY(q, macroWarp * 0.35);

    float chevronArm = 0.36 * saturate(qw.x + 0.38) + 0.05 * macroWarp;
    float yBandDist  = (absLat - chevronArm) / 0.14;
    float yWave      = exp(-(yBandDist * yBandDist)) * smoothstep(-0.65, 0.35, qw.x);

    float streakWarp = venusFbm3(q * 3.2 + float3(0.0, 4.2, 0.0)) - 0.5;
    float3 streakCoord = float3(
        q.x * 2.1 + streakWarp * 0.55,
        (q.y + 0.16 * streakWarp + 0.16 * latSign * q.y * q.x) * 14.0,
        q.z * 2.1 - streakWarp * 0.40
    );
    float streaks = venusFbm3(streakCoord);

    float3 sunBody       = toPlanetBody(sun);
    float3 afternoonBody = normalize(rotProgradeY(sunBody, 0.35));
    float  afternoon     = saturate(dot(n, afternoonBody)) * (1.0 - smoothstep(0.18, 0.52, absLat));
    float  convective    = venusFbm3(q * 15.0 + float3(0.0, streakWarp * 1.4, 0.0));

    float collarDist = (absLat - 0.87) / 0.048;
    float collar     = exp(-(collarDist * collarDist));
    float hood       = smoothstep(0.84, 0.96, absLat);

    float  swirlAngle = (1.0 - smoothstep(0.82, 1.0, absLat)) * 2.6 + turn * 0.6;
    float3 qp         = rotProgradeY(q, swirlAngle * latSign);
    float  polarSwirl = venusFbm3(float3(qp.x * 5.0, qp.y * 2.0, qp.z * 5.0)) - 0.5;

    float detail = lerp(streaks, convective, afternoon * 0.55);
    float absorber = 0.48
                   + (0.46 * (detail - 0.5)
                    - 0.28 * yWave
                    + 0.24 * collar
                    - 0.42 * hood
                    + 0.14 * polarSwirl * hood) * CLOUD_CONTRAST;
    absorber = saturate(absorber);

    float3 ssa = float3(
        0.99980 - 0.00062 * absorber,
        0.99950 - 0.00255 * absorber,
        0.99850 - 0.00960 * absorber
    );

    bool  hitsCloud  = (h.coverage > 0.0);
    float cosScatter = dot(h.ray, sun);
    float pRay       = rayleighPhase(cosScatter);
    float pAero      = venusHazePhase(cosScatter);

    float3 inScattered = 0.0;
    float3 optDepthCam = 0.0;

    if (hitsCloud) {
        float3 pCloud = h.normal * R_CLOUD;
        float  muCam  = max(dot(h.normal, toCam), 1e-4);
        float  bCloud = R_CLOUD * muCam;
        float  rayLen = max(-bCloud + sqrt(max(bCloud * bCloud + (R_ATM * R_ATM - R_CLOUD * R_CLOUD), 0.0)), 0.0);

        const int CLOUD_ATM_STEPS = 10;
        [loop]
        for (int s = 0; s < CLOUD_ATM_STEPS; ++s) {
            float tFar  = warpStep(float(CLOUD_ATM_STEPS - s)     / float(CLOUD_ATM_STEPS));
            float tNear = warpStep(float(CLOUD_ATM_STEPS - s - 1) / float(CLOUD_ATM_STEPS));
            float stepSize      = (tFar - tNear) * rayLen;
            float distFromCloud = 0.5 * (tFar + tNear) * rayLen;

            float3 pos = pCloud + toCam * distFromCloud;
            float dR, dA;
            getAtmDensities(pos, dR, dA);

            float3 sExt        = BETA_RAY_S * dR + (BETA_AERO_S + BETA_AERO_A) * dA;
            float3 halfTau     = 0.5 * sExt * stepSize;
            float3 midTransCam = exp(-(optDepthCam + halfTau));

            float sunVis;
            float3 sunTau   = sunOpticalDepth(pos, sun, sunVis);
            float3 sunTrans = sunVis * exp(-sunTau);

            float3 sScat = BETA_RAY_S * dR * pRay + BETA_AERO_S * dA * pAero;
            inScattered += sScat * sunTrans * midTransCam * stepSize;

            optDepthCam += 2.0 * halfTau;
        }
    } else {
        float  b         = h.radius;
        float  halfChord = sqrt(max(R_ATM * R_ATM - b * b, 0.0));
        float3 pMid      = h.normal * b;

        const int LIMB_STEPS = 16;
        [loop]
        for (int s = 0; s < LIMB_STEPS; ++s) {
            float u0       = lerp(-1.0, 1.0, float(s)     / float(LIMB_STEPS));
            float u1       = lerp(-1.0, 1.0, float(s + 1) / float(LIMB_STEPS));
            float x0       = sign(u0) * warpStep(abs(u0)) * halfChord;
            float x1       = sign(u1) * warpStep(abs(u1)) * halfChord;
            float stepSize = x1 - x0;
            float xMid     = 0.5 * (x0 + x1);

            float3 pos = pMid + h.ray * xMid;
            float dR, dA;
            getAtmDensities(pos, dR, dA);

            float3 sExt        = BETA_RAY_S * dR + (BETA_AERO_S + BETA_AERO_A) * dA;
            float3 halfTau     = 0.5 * sExt * stepSize;
            float3 midTransCam = exp(-(optDepthCam + halfTau));

            float sunVis;
            float3 sunTau   = sunOpticalDepth(pos, sun, sunVis);
            float3 sunTrans = sunVis * exp(-sunTau);

            float3 sScat = BETA_RAY_S * dR * pRay + BETA_AERO_S * dA * pAero;
            inScattered += sScat * sunTrans * midTransCam * stepSize;

            optDepthCam += 2.0 * halfTau;
        }
    }

    float3 camTrans        = exp(-optDepthCam);
    float3 surfaceRadiance = 0.0;

    if (hitsCloud) {
        float mu0      = dot(h.normal, sun);
        float mu       = max(dot(h.normal, toCam), 0.03);
        float cosPhase = dot(toCam, sun);

        float lit     = smoothstep(-0.04, 0.04, mu0);
        float mu0_eff = max(mu0, 0.0) + 0.02 * exp(min(mu0, 0.0) / 0.025);

        if (lit > 1e-4) {
            float3 cloudBRDF = cloudReflectance(mu, mu0_eff, cosPhase, ssa);
            float  sunVisCloud;
            float3 sunTauCloud = sunOpticalDepth(h.normal * R_CLOUD, sun, sunVisCloud);
            float  visEff      = lerp(lit, sunVisCloud, smoothstep(-0.008, 0.020, mu0));
            surfaceRadiance = cloudBRDF * exp(-sunTauCloud) * visEff * lit * PI;
        }
    }

    float3 finalColor = (inScattered + surfaceRadiance * camTrans * (hitsCloud ? h.coverage : 0.0)) * SUN_E_OVER_PI;

    AtmosOut o;
    o.color = float4(finalColor, 1.0);
    o.trans = float4(lerp(camTrans, 0.0, h.coverage), 1.0);
    return o;
}
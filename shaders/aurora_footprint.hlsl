#include "include/interstage.hlsli"
#include "include/aurora_common.hlsli"

Texture2D auroraPrevMap : register(t12);

float aurValueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
}

float aurFbm(float2 p) {
    float sum = 0.0;
    float amp = 0.5;
    static const float2x2 rot = { 0.80, -0.60, 0.60, 0.80 };
    [unroll] for (int i = 0; i < 4; ++i) {
        sum += amp * aurValueNoise(p);
        p = mul(rot, p) * 2.05 + float2(13.7, 29.3);
        amp *= 0.5;
    }
    return sum;
}

float2 aurCurl(float2 p) {
    const float eps = 0.06;
    float n1 = aurFbm(p + float2(0.0, eps));
    float n2 = aurFbm(p - float2(0.0, eps));
    float n3 = aurFbm(p + float2(eps, 0.0));
    float n4 = aurFbm(p - float2(eps, 0.0));
    return float2((n1 - n2) / (2.0 * eps), -(n3 - n4) / (2.0 * eps));
}

float4 auroraFootprintPs(SkyV i) : SV_Target {
    float hemi = (i.uv.x >= 0.5) ? 1.0 : 0.0;
    float localU = (i.uv.x - hemi * 0.5) * 2.0;
    float2 disk = float2(localU * 2.0 - 1.0, i.uv.y * 2.0 - 1.0);
    float r = length(disk);
    if (r >= 0.96) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }

    float colat = r * AURORA_MAX_COLAT;
    float mltAngle = atan2(disk.y, disk.x);
    float nightWeight = 0.5 - 0.5 * cos(mltAngle);
    float preMidnightWeight = 0.5 - 0.5 * cos(mltAngle - 0.45);
    float postMidnightWeight = 0.5 - 0.5 * cos(mltAngle + 0.70);

    float kp = 2.6 + 0.9 * sin(time * 0.07) + 0.4 * sin(time * 0.19 + 1.2);
    float substormBurst = smoothstep(0.25, 0.95, 0.5 + 0.5 * sin(time * 0.13 + mltAngle * 0.5));

    float poleColatDeg = 11.0 + 0.45 * kp + 5.0 * nightWeight;
    float eqColatDeg = 14.5 + 1.25 * kp + 6.8 * nightWeight + 0.6 * sin(mltAngle * 2.0 - 0.6);
    float midColat = 0.5 * (poleColatDeg + eqColatDeg) * (PI / 180.0);
    float halfWidth = 0.5 * max(eqColatDeg - poleColatDeg, 2.5) * (PI / 180.0);

    float hemiSeed = hemi * 17.3;
    float2 warpBase = disk * 3.8 + float2(time * 0.06, -time * 0.04) + hemiSeed;
    float2 curl1 = aurCurl(warpBase);
    float2 curl2 = aurCurl(warpBase * 2.1 + curl1 * 1.1 + float2(-time * 0.11, time * 0.08));
    float2 warpedDisk = disk + curl1 * 0.026 + curl2 * 0.013;

    float warpedColat = length(warpedDisk) * AURORA_MAX_COLAT;
    float warpedAngle = atan2(warpedDisk.y, warpedDisk.x);

    float ovalSigned = (warpedColat - midColat) / max(halfWidth, 1e-4);
    float arcWave1 = 0.24 * sin(warpedAngle * 5.0 - time * 0.35 + curl1.x * 3.5);
    float arcWave2 = 0.18 * cos(warpedAngle * 9.0 + time * 0.28 + curl2.y * 4.0);
    float arc1 = exp(-pow(max(0.0, (ovalSigned + 0.35 + arcWave1) * 5.8), 2.0));
    float arc2 = exp(-pow((ovalSigned - 0.05 + arcWave2) * 4.6, 2.0)) * 0.85;
    float arc3 = exp(-pow((ovalSigned - 0.48 - arcWave1 * 0.7) * 3.8, 2.0)) * 0.55;

    float2 rayCoord = float2(warpedAngle * 42.0 + curl1.x * 8.0, warpedColat * 18.0 - time * 0.22);
    float rayStriation = lerp(0.42, 1.35, smoothstep(0.25, 0.85, aurFbm(rayCoord)));
    float curtainEnvelope = saturate(1.0 - smoothstep(0.65, 1.02, abs(ovalSigned)));
    float discrete = (arc1 + arc2 + arc3) * curtainEnvelope * rayStriation;
    discrete *= lerp(0.30, 1.35, 0.65 * preMidnightWeight + 0.35 * nightWeight);
    discrete *= (0.75 + 0.65 * substormBurst * preMidnightWeight);
    discrete = discrete / (1.0 + 0.30 * discrete);

    float diffuse = exp(-pow(ovalSigned * 1.45, 2.0)) * (0.14 + 0.22 * postMidnightWeight);
    float cusp = exp(-pow((colat - 15.0 * PI / 180.0) / (4.5 * PI / 180.0), 2.0))
               * pow(saturate(cos(mltAngle)), 3.0) * 0.25;

    float fluxInstant = (discrete + diffuse * 0.45) * smoothstep(0.95, 0.78, r);
    float fluxRedTarget = (discrete * 0.65 + diffuse * 0.85 + cusp * 1.6) * smoothstep(0.95, 0.78, r);

    float energyNorm = saturate(discrete * 0.95 + 0.20 * nightWeight - 0.35 * cusp);

    uint texW = 1, texH = 1;
    auroraPrevMap.GetDimensions(texW, texH);
    float2 texel = 2.0 / max(float2((float)texW, (float)texH), 1.0);
    float invW = 1.0 / max((float)texW, 1.0);
    float minU = hemi * 0.5 + 0.5 * invW;
    float maxU = (hemi + 1.0) * 0.5 - 0.5 * invW;
    float2 uvR = float2(clamp(i.uv.x + texel.x, minU, maxU), i.uv.y);
    float2 uvL = float2(clamp(i.uv.x - texel.x, minU, maxU), i.uv.y);
    float2 uvU = float2(i.uv.x, saturate(i.uv.y + texel.y));
    float2 uvD = float2(i.uv.x, saturate(i.uv.y - texel.y));

    float4 prev = auroraPrevMap.SampleLevel(lutSampler, i.uv, 0.0);
    float prevRedBlur = 0.25 * (
        auroraPrevMap.SampleLevel(lutSampler, uvR, 0.0).a +
        auroraPrevMap.SampleLevel(lutSampler, uvL, 0.0).a +
        auroraPrevMap.SampleLevel(lutSampler, uvU, 0.0).a +
        auroraPrevMap.SampleLevel(lutSampler, uvD, 0.0).a
    );

    float fluxGreen = fluxInstant;
    float fluxRed = fluxRedTarget;
    if (resetAurora < 0.5 && deltaTime > 0.0) {
        float dt = min(deltaTime, 0.1);
        float prevRed = lerp(prev.a, prevRedBlur, saturate(dt * 60.0));

        float decayG = exp(-dt / 0.7937);
        float decayR = exp(-dt / 45.0);
        fluxGreen = lerp(fluxInstant, prev.b, decayG);
        fluxRed = lerp(fluxRedTarget, prevRed, decayR);
    }

    return float4(fluxInstant, energyNorm, fluxGreen, fluxRed);
}

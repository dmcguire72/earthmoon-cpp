#include "include/interstage.hlsli"
#include "include/transmittance.hlsli"
#include "include/photometry.hlsli"

Texture2D moonMap : register(t1);
Texture2D moonNormalMap : register(t9);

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

    float3 limbTrans = exp(-(BETA_R * limbDepth.x + BETA_M_EXT * limbDepth.y + BETA_O * limbDepth.z));

    float cloudClear = smoothstep(0.0, 6.0, hKm) * 0.85 + 0.15;

    float3 refractedLight = limbTrans * cloudClear * 0.045;

    return lerp(refractedLight, float3(1.0, 1.0, 1.0), directFrac);
}

float4 moonPs(V i) : SV_Target {
    float3 sun = sunDir();
    float3 normal = normalize(i.normal);
    float3 rock = moonMap.Sample(smooth, i.uv).rgb;
    //float orbit = MOON_ORBIT_OFFSET - (time * TIME_SCALE) * MOON_SPEED;

    MoonState moon = evaluateMoon();
    float lon = (i.uv.x - 0.5) * 2.0 * PI + moon.spinAngle;
    float lat = (0.5 - i.uv.y) * PI;
    float3 moonEast = view(float3(cos(lon), 0, sin(lon)));
    float3 moonSouth = view(float3(sin(lat) * sin(lon), -cos(lat), -sin(lat) * cos(lon)));
    float2 relief = (moonNormalMap.Sample(smooth, i.uv).rg - 128.0 / 255.0) * 2.0;
    float3 rough = normalize(normal + relief.x * moonEast + relief.y * moonSouth);

    float3 toEarth = normalize(PLANET_CENTER - i.worldPos);
    float earthPhase = saturate(0.5 - 0.5 * dot(-toEarth, -sun));
    float earthshine = 0.06 * pow(earthPhase, 1.5) * saturate(dot(normal, toEarth) * 2.0);

    float3 toCam = normalize(-i.worldPos);
    float mu0 = saturate(dot(rough, sun));
    float mu = saturate(dot(rough, toCam));
    float phaseRad = acos(clamp(dot(sun, toCam), -1.0, 1.0));
    float lw = lunarLambertWeight(phaseRad);
    float lommelSeeliger = (2.0 * mu0) / max(mu0 + mu, 1e-4);
    float moonBrdf = max(lerp(mu0, lommelSeeliger, lw), 0.0);

    float3 shadow = earthShadowOnMoon(i.worldPos, sun);
    float moonDay = moonBrdf * saturate(dot(normal, sun) * 8.0);
    return float4(rock * (earthshine + shadow * moonDay * 1.15), 1.0);
}

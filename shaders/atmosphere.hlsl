#include "include/interstage.hlsli"
#include "include/transmittance.hlsli"
#include "include/aurora.hlsli"
#include "include/eclipse.hlsli"

// how strong the atmosphere colors things behind it: 0 = dims, 1 = physical.
static const float LIMB_TINT = 0.15;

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

AtmosOut atmosphereScattering(float3 viewRayDirection, float3 sunDir, float2 pixelPos) {
    AtmosOut o;
    o.color = float4(0.0, 0.0, 0.0, 1.0);
    o.trans = float4(1.0, 1.0, 1.0, 1.0);

    float3 rayDir = normalize(viewRayDirection);
    float outerNear = 0.0, outerFar = 0.0;
    bool hitsAtmos = rayEllipsoid(float3(0.0, 0.0, 0.0), rayDir, ATMOS_RADII, outerNear, outerFar);

    bool hitsGround = false;
    float groundNear = 0.0;
    float3 integrated = float3(0.0, 0.0, 0.0);
    float3 totalExtinction = float3(0.0, 0.0, 0.0);
    float3 transmittanceRgb = float3(1.0, 1.0, 1.0);

    if (hitsAtmos) {
        float groundFar;
        hitsGround = rayEllipsoid(float3(0.0, 0.0, 0.0), rayDir, GROUND_RADII, groundNear, groundFar) && groundNear > outerNear;
        float rayEnd = hitsGround ? groundNear : outerFar;
        float rayStart = max(outerNear, 0.0);
        float rayLength = max(rayEnd - rayStart, 0.0);

        if (rayLength > 0.00001) {
            const int VIEW_STEPS = 20;
            float opticalViewR = 0.0;
            float opticalViewM = 0.0;
            float opticalViewO = 0.0;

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
                float3 sunExtinction = BETA_R * sunDepth.x + BETA_M_EXT * sunDepth.y + BETA_O * sunDepth.z;
                float3 sunTransmittance = exp(-sunExtinction) * eclipseLight(samplePoint);

                float3 viewExtinction = BETA_R * opticalViewR + BETA_M_EXT * opticalViewM + BETA_O * opticalViewO;
                float3 viewTransmittance = exp(-viewExtinction);
                float3 scattering = BETA_R * (densityR * phaseR) + BETA_M_SCA * (densityM * phaseM);
                integrated += viewTransmittance * sunTransmittance * scattering * sampleStep;

                opticalViewR += densityR * sampleStep;
                opticalViewM += densityM * sampleStep;
                opticalViewO += densityO * sampleStep;
            }

            totalExtinction = BETA_R * opticalViewR + BETA_M_EXT * opticalViewM + BETA_O * opticalViewO;
            transmittanceRgb = exp(-totalExtinction);
        }
    }

    float3 auroraGlow = integrateAurora(rayDir, sunDir, hitsGround, totalExtinction, pixelPos);
    float limbBoost = (cameraPadding > 0.5) ? 3.5 : 1.0;
    o.color = float4(integrated * (SUN_E_OVER_PI * PI * 0.94 * limbBoost) + auroraGlow, 1.0);
    float grey = dot(transmittanceRgb, float3(0.2126, 0.7152, 0.0722));
    if (!hitsGround) {
        transmittanceRgb = lerp(float3(grey, grey, grey), transmittanceRgb, LIMB_TINT);
    } else {
        float3 hitLocal = toEarthLocal(rayDir * groundNear - PLANET_CENTER);
        float nightSide = smoothstep(0.05, -0.10, dot(normalize(hitLocal), normalize(toEarthLocal(sunDir))));
        transmittanceRgb = lerp(transmittanceRgb, lerp(float3(grey, grey, grey), transmittanceRgb, LIMB_TINT), nightSide);
    }
    o.trans = float4(lerp(float3(1.0, 1.0, 1.0), transmittanceRgb, 0.94), 1.0);
    return o;
}

AtmosOut atmosPs(V i) {
    return atmosphereScattering(viewRayFromPixel(i.pos), sunDir(), i.pos.xy);
}

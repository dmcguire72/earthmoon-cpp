#include "include/interstage.hlsli"
#include "include/transmittance.hlsli"
#include "include/photometry.hlsli"
#include "include/aurora_common.hlsli"
#include "include/clouds.hlsli"
#include "include/eclipse.hlsli"

Texture2D earthMap : register(t0);
Texture2D nightMap : register(t2);
Texture2D normalMap : register(t5);
static const float BUMPINESS = 1.35;

void earthFrameFromUv(float2 uv, out float3 normal, out float3 east, out float3 south, out float3 surfacePosition) {
    float lon = (uv.x - 0.5) * 2.0 * PI + EARTH_LON_OFFSET;
    float lat = (0.5 - uv.y) * PI;

    normal = float3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
    east = float3(cos(lon), 0.0, sin(lon));
    south = float3(sin(lat) * sin(lon), -cos(lat), -sin(lat) * cos(lon));

    normal = fromEarthLocal(normal);
    east = fromEarthLocal(east);
    south = fromEarthLocal(south);
    surfacePosition = PLANET_CENTER + fromEarthLocal(geodeticSurfacePoint(lat, lon));
}

float3 auroraSurfaceBounce(float3 surfacePosition, float3 sunDir) {
    float3 mLocal, mltNoon, mltDusk;
    geomagneticFrame(sunDir, mLocal, mltNoon, mltDusk);
    float3 pLocal = toEarthLocal(surfacePosition - PLANET_CENTER);
    float4 fp = sampleAuroraFootprint(pLocal, mLocal, mltNoon, mltDusk, 4.0);
    return (AURORA_COL_5577 * fp.b + AURORA_COL_6300 * fp.a * 0.25) * 0.0025;
}

float4 earthPs(V i) : SV_Target {
    float3 sun = sunDir();
    float3 normal;
    float3 east;
    float3 south;
    float3 surfacePosition;
    earthFrameFromUv(i.uv, normal, east, south, surfacePosition);

    float3 day = earthMap.Sample(smooth, i.uv).rgb;
    float3 lights = nightMap.Sample(smooth, i.uv).rgb;
    float water = specMap.Sample(smooth, i.uv).r;
    float2 slope = (normalMap.Sample(smooth, i.uv).rg - 128.0 / 255.0) * 2.0 * BUMPINESS;

    float3 geo = geoVector((0.5 - i.uv.y) * PI, (i.uv.x - 0.5) * TWO_PI);
    float footprintX = length(ddx(geo));
    float footprintY = length(ddy(geo));
    float footprint = max(min(footprintX, footprintY), 0.4 * max(footprintX, footprintY));

    float2 uvDx = ddx(i.uv);
    float2 uvDy = ddy(i.uv);

    float3 bumped = normalize(normal + slope.x * normalize(east) + slope.y * normalize(south));
    float horizonCosine = dot(normal, sun);
    float solarCosine = dot(bumped, sun);

    float sunAngularRadius = max(earthToSun.w, 1e-5);
    float horizonVisibility = solarDiskVisibility(horizonCosine, sunAngularRadius);
    float sunVisibility = solarDiskVisibility(solarCosine, sunAngularRadius) * horizonVisibility;
    float directIrradiance = solarDiskIrradiance(solarCosine, sunAngularRadius);
    float cloudIrradiance = solarDiskIrradiance(horizonCosine, sunAngularRadius);

    float twilightVisibility = smoothstep(-0.035, 0.018, solarCosine);
    float nightVisibility = 1.0 - twilightVisibility;

    float3 solarTransmittance = float3(0.0, 0.0, 0.0);
    float3 skylight = float3(0.0, 0.0, 0.0);
    if (horizonCosine > -sunAngularRadius) {
        float3 sampleSunDir = sun;
        if (horizonCosine < 0.0005) {
            float3 tangentSun = sun - normal * horizonCosine;
            float tangentLen = length(tangentSun);
            sampleSunDir = (tangentLen > 1e-5)
                ? normalize((tangentSun / tangentLen) + normal * 0.0005)
                : normal;
        }
        float3 surfaceSunDepth = sunOpticalDepth(surfacePosition, sampleSunDir);
        solarTransmittance = exp(-(BETA_R * surfaceSunDepth.x +
                                   BETA_M_EXT * surfaceSunDepth.y +
                                   BETA_O * surfaceSunDepth.z));

        skylight = 0.5 * max(horizonCosine, 0.0) * exp(-(BETA_M_EXT * surfaceSunDepth.y + BETA_O * surfaceSunDepth.z))
                 * (1.0 - exp(-BETA_R * surfaceSunDepth.x));
    }

    float eclipse = eclipseLight(surfacePosition);
    solarTransmittance *= eclipse;
    skylight *= eclipse;
    bool lit = horizonCosine > 0.0;
    float3 sunENU = float3(0.0, 0.0, 0.0);
    if (lit) sunENU = float3(dot(sun, normalize(east)), -dot(sun, normalize(south)), horizonCosine);
    float cloudTone, stormCover, shadow, stormShadow;
    float cover = cloudLayers(i.uv, sunENU, lit, footprint, uvDx, uvDy, cloudTone, stormCover, shadow, stormShadow);

    float sunThrough = 1.0 - 0.8 * shadow;

    float3 daySurface = day * ((0.0005 * sunVisibility + directIrradiance * horizonVisibility * SUN_E_OVER_PI) * solarTransmittance * sunThrough
                               + skylight * SUN_E_OVER_PI * (1.0 - 0.3 * shadow));

    float3 cleanLights = max(lights - 0.004, 0.0);
    float3 nightLights = pow(max(cleanLights, 1e-6), 0.82) * step(0.0001, cleanLights) * 3.8;
    const float NIGHT_REF_DIST = CAMERA_DIST - EARTH_EQ_RADIUS;
    float camDist = max(length(surfacePosition), NIGHT_REF_DIST);
    float nightDistScale = (NIGHT_REF_DIST * NIGHT_REF_DIST) / (camDist * camDist);
    float3 nightSurface = nightLights * nightVisibility * nightDistScale;

    float3 nightAmbient = (day * 0.015 + float3(0.0008, 0.0010, 0.0014)) * float3(0.92, 0.96, 1.02) * nightVisibility;

    float twilight = exp(-max(-solarCosine, 0.0) / 0.055) *
                     (1.0 - smoothstep(0.012, 0.075, solarCosine));
    float3 twilightFill = day * float3(0.03, 0.045, 0.08) * (0.06 * twilight);
    float3 ground = daySurface + nightSurface + nightAmbient + twilightFill;

    float3 toCamera = normalize(-surfacePosition);
    float3 halfway = normalize(sun + toCamera);

    const float oceanWindMs = 7.0;
    const float seawaterIor = 1.34;
    float sigma2 = 0.003 + 0.00512 * oceanWindMs;

    float NoH = max(dot(bumped, halfway), 1e-3);
    float NoV = max(dot(bumped, toCamera), 0.05);
    float VoH = saturate(dot(toCamera, halfway));

    float cos2 = NoH * NoH;
    float tan2 = (1.0 - cos2) / max(cos2, 1e-4);
    float sinG2 = max(1.0 - VoH * VoH, 0.0);
    float cosGq = sqrt(max(1.0 - sinG2 / (seawaterIor * seawaterIor), 0.0));

    float rs = (VoH - seawaterIor * cosGq) / max(VoH + seawaterIor * cosGq, 1e-5);
    float rp = (seawaterIor * VoH - cosGq) / max(seawaterIor * VoH + cosGq, 1e-5);

    float fresnel = 0.5 * (rs * rs + rp * rp);
    float glintRadiance = (fresnel * exp(-tan2 / sigma2)) / (4.0 * NoV * max(cos2 * cos2, 1e-4) * sigma2);
    float3 shine = min(glintRadiance, 12.0) * SUN_E_OVER_PI * solarTransmittance * water * sunVisibility;
    ground += shine * sunThrough;

    float cloudTwilight = exp(-max(-horizonCosine, 0.0) / 0.055) *
                          (1.0 - smoothstep(0.012, 0.075, horizonCosine));

    float cloudShade = 1.0 - 0.4 * saturate(stormShadow - stormCover);
    float3 cloudLight = 0.004 + 2.1 * (cloudIrradiance * solarTransmittance * cloudShade + skylight) + 0.05 * cloudTwilight * eclipse;
    float cloudForward = pow(max(saturate(dot(-toCamera, sun)), 1e-6), 6.0)
                       * smoothstep(-0.12, 0.18, horizonCosine);
    cloudLight += cloudForward * 0.9 * solarTransmittance;
    float3 auroraBounce = (nightVisibility > 0.001)
        ? auroraSurfaceBounce(surfacePosition, sun) * nightVisibility
        : float3(0.0, 0.0, 0.0);
    ground += auroraBounce * day * 0.45;

    float3 cloudColor = float3(0.94, 0.94, 0.94) * saturate(1.0 + 0.3 * cloudTone) * cloudLight;
    cloudColor += nightSurface * 0.12 + auroraBounce * 0.35;
    return float4(lerp(ground, cloudColor, cover), 1.0);
}

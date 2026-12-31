#include "include/planet.hlsli"
#include "include/noise.hlsli"

Texture2D marsMap : register(t17);
Texture2D marsNormalMap : register(t18);     // rg = slope, b = elevation

static const float MARS_POLAR   = 1.0 - 0.005886; 
static const float SCALE_HEIGHT = 10.8 / 3396.2;
static const float ATM_TOP      = 1.0 + 80.0 / 3396.2;
static const float MARS_DEG     = PI / 180.0;

static const float3 CO2_TAU  = float3(0.0017, 0.0027, 0.0054);
static const float3 DUST_SSA = float3(0.965, 0.86, 0.68);
static const float3 DUST_G   = float3(0.63, 0.67, 0.75);

static const float3 CO2_ICE   = float3(0.64, 0.63, 0.63);
static const float3 WATER_ICE = float3(0.50, 0.48, 0.47);
static const float  MINNAERT  = 0.70;

float marsNoise(float3 p) {
    float3 cell = floor(p);
    float3 f = p - cell;
    f = f * f * (3.0 - 2.0 * f);
    float2 k = float2(1.0, 0.0);
    return lerp(lerp(lerp(starHash(cell + k.yyy), starHash(cell + k.xyy), f.x),
                     lerp(starHash(cell + k.yxy), starHash(cell + k.xxy), f.x), f.y),
                lerp(lerp(starHash(cell + k.yyx), starHash(cell + k.xyx), f.x),
                     lerp(starHash(cell + k.yxx), starHash(cell + k.xxx), f.x), f.y), f.z);
}

float marsFbm(float3 p) {
    return 0.57 * marsNoise(p) + 0.29 * marsNoise(p * 2.13 + 11.7) + 0.14 * marsNoise(p * 4.31 - 5.3);
}

float season(float ls, float centre, float width) {
    float d = fmod(ls - centre + 540.0, 360.0) - 180.0;
    return exp(-(d * d) / (width * width));
}

float capEdge(float ls, bool north) {
    static const float NORTH_LS[9]  = { 0.0, 30.0, 60.0, 90.0, 175.0, 200.0, 225.0, 270.0, 360.0 };
    static const float NORTH_LAT[9] = { 54.0, 62.0, 72.0, 81.0, 81.0, 66.0, 57.0, 50.0, 54.0 };
    static const float SOUTH_LS[9]  = { 0.0, 30.0, 90.0, 140.0, 180.0, 230.0, 270.0, 310.0, 360.0 };
    static const float SOUTH_LAT[9] = { 72.0, 59.0, 47.5, 53.0, 60.0, 70.5, 80.0, 87.0, 72.0 };
    float edge = 90.0;
    [unroll] for (int i = 0; i < 8; ++i) {
        float a = north ? NORTH_LS[i] : SOUTH_LS[i];
        float b = north ? NORTH_LS[i + 1] : SOUTH_LS[i + 1];
        if (ls >= a && ls <= b)
            edge = lerp(north ? NORTH_LAT[i] : SOUTH_LAT[i], north ? NORTH_LAT[i + 1] : SOUTH_LAT[i + 1],
                        (ls - a) / (b - a));
    }
    return edge;
}

float waterCloud(float3 n, float lat, float lon, float ls, float hour, float seconds) {
    float drift = fmod(seconds / 88775.0, 64.0);
    float3 q = rotProgradeY(n, drift * 0.35);
    float patch = marsFbm(q * 7.0 + marsFbm(q * 3.0) * 2.0);
    float streak = marsFbm(float3(q.x * 9.0, q.y * 28.0, q.z * 9.0));

    float beltLat = (lat - 10.0) / 15.0;
    float tau = 0.30 * season(ls, 90.0, 55.0) * exp(-beltLat * beltLat) * smoothstep(0.30, 0.75, lerp(patch, streak, 0.5));

    float northWinter = smoothstep(-0.2, 0.5, -sin(ls * MARS_DEG));
    float southWinter = smoothstep(-0.2, 0.5, sin(ls * MARS_DEG));
    float hood = northWinter * smoothstep(42.0, 62.0, lat) + 0.6 * southWinter * smoothstep(42.0, 62.0, -lat);
    tau += 0.55 * hood * smoothstep(0.15, 0.80, lerp(patch, streak, 0.6));

    static const float2 PEAKS[5] = {
        float2(-133.8, 18.6), float2(-104.5, 11.3), float2(-113.0, 0.8), float2(-120.5, -8.8), float2(147.2, 25.0)
    };
    float orographic = 0.0;
    [unroll] for (int i = 0; i < 5; ++i) {
        float east = (fmod(lon - PEAKS[i].x + 540.0, 360.0) - 180.0 + 2.5) * cos(PEAKS[i].y * MARS_DEG);
        float north = lat - PEAKS[i].y;
        orographic += exp(-(east * east / 30.0 + north * north / 12.0));
    }
    float afternoon = smoothstep(9.0, 14.0, hour) * (1.0 - smoothstep(18.0, 20.0, hour));
    tau += 0.60 * orographic * afternoon * season(ls, 110.0, 70.0) * (0.4 + 1.2 * streak);

    float morning = smoothstep(4.0, 6.0, hour) * (1.0 - smoothstep(7.5, 10.0, hour));
    tau += 0.20 * morning * (0.4 + 0.6 * season(ls, 90.0, 70.0)) * smoothstep(0.25, 0.75, patch) *
           (1.0 - smoothstep(35.0, 55.0, abs(lat)));
    return tau;
}

float henyey(float c, float g) {
    float d = max(1.0 + g * g - 2.0 * g * c, 1e-4);
    return (1.0 - g * g) / (4.0 * PI * d * sqrt(d));
}

float chapman(float x, float c) {
    float k = sqrt(0.5 * PI * x);
    return k / ((k - 1.0) * c + 1.0);
}

float sunColumn(float3 p, float3 sun, float sunRad, out float visible) {
    float r = length(p);
    float c = dot(p, sun) / r;
    float here = exp(-(r - 1.0) / SCALE_HEIGHT);
    visible = 1.0;
    if (c >= 0.0) return here * chapman(r / SCALE_HEIGHT, c);

    float tangent = r * sqrt(max(1.0 - c * c, 0.0));
    float soft = max(sqrt(max(r * r - tangent * tangent, 0.0)) * sunRad, 2e-4);
    visible = smoothstep(1.0 - soft, 1.0 + soft, tangent);
    float low = exp(-(max(tangent, 1.0) - 1.0) / SCALE_HEIGHT);
    return max(2.0 * low * sqrt(0.5 * PI * tangent / SCALE_HEIGHT) - here * chapman(r / SCALE_HEIGHT, -c), 0.0);
}

AtmosOut marsPs(SkyV i) {
    PlanetHit sphere = tracePlanet(i.pos);

    float3 stretch = float3(1.0, 1.0 / MARS_POLAR, 1.0);
    float3 origin = toPlanetBody(float3(0.0, 0.0, -PLANET_DIST)) * stretch;
    float3 dir = normalize(toPlanetBody(sphere.ray) * stretch);
    float3 sunS = normalize(toPlanetBody(planetSun.xyz) * stretch);
    float3 closest = origin - dir * dot(origin, dir);
    float b = length(closest);
    float coverage = saturate(0.5 + (1.0 - b) / sphere.pixel);
    float3 surface = b < 1.0 ? closest - dir * sqrt(1.0 - b * b) : closest / b;

    float3 shape = float3(1.0, MARS_POLAR, 1.0);
    float3 n = normalize(surface * shape);
    float2 uv = float2(atan2(n.z, n.x) / TWO_PI + 0.5, acos(clamp(n.y, -1.0, 1.0)) / PI);
    float3 nx = ddx(n), ny = ddy(n);
    float across = max(n.x * n.x + n.z * n.z, 1e-4);
    float down = sqrt(across);
    float2 dx = float2((n.x * nx.z - n.z * nx.x) / (across * TWO_PI), -nx.y / (down * PI));
    float2 dy = float2((n.x * ny.z - n.z * ny.x) / (across * TWO_PI), -ny.y / (down * PI));
    float3 rock = marsMap.SampleGrad(smooth, uv, dx, dy).rgb;
    float3 relief = marsNormalMap.SampleGrad(smooth, uv, dx, dy).rgb;

    AtmosOut o;
    if (coverage <= 0.0 && b >= ATM_TOP) {
        o.color = 0.0;
        o.trans = 1.0;
        return o;
    }

    float ls = sunE0.w / MARS_DEG;
    float seconds = moonState.w * TIME_SCALE;
    bool hits = coverage > 0.0;
    float elevation = hits ? relief.b * 31000.0 - 9000.0 : 0.0;
    float column = exp(-elevation / 10800.0);

    float dustTau = 0.30 + 0.40 * season(ls, 240.0, 65.0);
    float3 dustScatter = DUST_SSA * dustTau;
    float3 extinction = dustTau + CO2_TAU;
    float sunRad = planetSun.w;

    float cosScatter = dot(sphere.ray, planetSun.xyz);
    float3 dustPhase = float3(
        0.92 * henyey(cosScatter, DUST_G.r) + 0.08 * henyey(cosScatter, -0.4),
        0.92 * henyey(cosScatter, DUST_G.g) + 0.08 * henyey(cosScatter, -0.4),
        0.92 * henyey(cosScatter, DUST_G.b) + 0.08 * henyey(cosScatter, -0.4));
    float gasPhase = 0.0596831 * (1.0 + cosScatter * cosScatter);

    float half_ = sqrt(max(ATM_TOP * ATM_TOP - b * b, 0.0));
    float nearT = -half_;
    float farT = b < 1.0 ? -sqrt(1.0 - b * b) : half_;
    static const int STEPS = 24;
    float3 inScatter = 0.0;
    float3 depth = 0.0;
    [loop] for (int s = 0; s < STEPS; ++s) {
        float u0 = float(s) / STEPS, u1 = float(s + 1) / STEPS;
        float t0, t1;
        if (b < 1.0) {
            t0 = lerp(nearT, farT, 1.0 - (1.0 - u0) * (1.0 - u0));
            t1 = lerp(nearT, farT, 1.0 - (1.0 - u1) * (1.0 - u1));
        } else {
            float a0 = 2.0 * u0 - 1.0, a1 = 2.0 * u1 - 1.0;
            t0 = half_ * a0 * abs(a0);
            t1 = half_ * a1 * abs(a1);
        }
        float3 p = closest + dir * (0.5 * (t0 + t1));
        float r = length(p);
        float density = column * exp(-max(r - 1.0, 0.0) / SCALE_HEIGHT);
        float path = density * (t1 - t0) / SCALE_HEIGHT;
        float3 through = exp(-(depth + 0.5 * extinction * path));

        float visible;
        float toSun = column * sunColumn(p, sunS, sunRad, visible);
        float3 lost = extinction - dustScatter * DUST_G;
        float3 sunlight = visible * exp(-lost * toSun);
        float3 single = dustScatter * dustPhase + CO2_TAU * gasPhase;
        float muSun = saturate(dot(p / r, sunS) + 0.08);
        float3 multiple = dustScatter * (0.35 * (1.0 - exp(-dustScatter)) + rock) *
                          muSun * visible * exp(-lost * toSun * 0.5) / (4.0 * PI);
        inScatter += (single * sunlight + multiple) * through * path;
        depth += extinction * path;
    }
    inScatter *= PI;

    float3 ground = 0.0;
    float3 viewTrans = 0.0;
    if (hits) {
        float lat = asin(clamp(n.y, -1.0, 1.0)) / MARS_DEG;
        float lon = atan2(n.z, n.x) / MARS_DEG;
        float3 sunBody = toPlanetBody(planetSun.xyz);
        float hour = fmod(12.0 + (lon - atan2(sunBody.z, sunBody.x) / MARS_DEG) / 15.0 + 48.0, 24.0);

        float ragged = (marsFbm(n * 22.0) - 0.5) * 7.0 + (marsFbm(n * 90.0) - 0.5) * 3.0;
        float edge = capEdge(ls, lat >= 0.0);
        float frost = smoothstep(-1.0, 1.0, abs(lat) + ragged - edge);
        float northCap = smoothstep(-0.7, 0.7, lat + 0.5 * ragged - 81.5);
        float3 southCentre = float3(cos(87.0 * MARS_DEG) * cos(-45.0 * MARS_DEG), -sin(87.0 * MARS_DEG),
                                    cos(87.0 * MARS_DEG) * sin(-45.0 * MARS_DEG));
        float southCap = smoothstep(-0.6, 0.6, 3.0 + 0.4 * ragged - acos(clamp(dot(n, southCentre), -1.0, 1.0)) / MARS_DEG);
        float3 albedo = lerp(rock, WATER_ICE, northCap);
        albedo = lerp(albedo, CO2_ICE * (0.88 + 0.24 * marsFbm(n * 60.0)), max(frost, southCap));

        float3 world = sunE0.xyz * surface.x + sunAxis.xyz * surface.y / MARS_POLAR + sunE90.xyz * surface.z;
        float3 smoothNormal = normalize(world);
        float2 east2 = n.xz / max(length(n.xz), 1e-4);
        float3 east = float3(-east2.y, 0.0, east2.x);
        float3 south = float3(n.y * east2.x, -length(n.xz), n.y * east2.y);
        float2 slope = (relief.rg - 128.0 / 255.0) * 2.0;
        float3 tilt = slope.x * east + slope.y * south;
        float3 rough = normalize(smoothNormal + sunE0.xyz * tilt.x + sunAxis.xyz * tilt.y + sunE90.xyz * tilt.z);

        float3 sun = planetSun.xyz;
        float3 toCam = -sphere.ray;
        float level = dot(smoothNormal, sun);
        float mu0 = saturate(dot(rough, sun));
        float mu = clamp(dot(rough, toCam), 0.08, 1.0);
        float phase = acos(clamp(dot(sun, toCam), -1.0, 1.0));
        float surge = 1.0 + 0.18 / (1.0 + tan(0.5 * min(phase, 3.0)) / 0.08);
        float brdf = pow(mu0, MINNAERT) * pow(mu, MINNAERT - 1.0) * saturate(level * 8.0 + 0.2) * surge;

        float3 lost = column * (extinction - dustScatter * 0.5 * (1.0 + DUST_G));
        float muDown = max(level, 0.08);
        float muUp = max(dot(smoothNormal, toCam), 0.15);
        float3 downTrans = exp(-lost / muDown);
        viewTrans = exp(-lost / muUp);

        float cloud = waterCloud(n, lat, lon, ls, hour, seconds);
        float cloudPath = 1.0 / muUp + 1.0 / max(level, 0.05);
        float cloudPhase = 4.0 * PI * (0.8 * henyey(cosScatter, 0.6) + 0.2 * henyey(cosScatter, -0.3));
        float cloudShare = 1.0 - exp(-cloud * cloudPath);
        float3 cloudLight = float3(0.93, 0.96, 1.0) * smoothstep(-0.02, 0.10, level) * cloudShare *
                            0.25 * cloudPhase * saturate(level + 0.03) / (saturate(level + 0.03) + muUp);
        float cloudTrans = exp(-0.3 * cloud * cloudPath);

        ground = albedo * brdf * downTrans * viewTrans * cloudTrans + cloudLight * viewTrans;
    }

    float3 color = (inScatter + ground * coverage) * SUN_E_OVER_PI;
    o.color = float4(color, 1.0);
    o.trans = float4(lerp(exp(-depth), 0.0, coverage), 1.0);
    return o;
}
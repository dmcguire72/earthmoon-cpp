#ifndef STORMS_HLSLI
#define STORMS_HLSLI

#include "constants.hlsli"
#include "noise.hlsli"

Texture2D specMap : register(t3);

// geographic frame for clouds: x = 90E, y = north pole, z = 0E.
struct Storm {
    float lat, lon;       // genesis point, degrees (annual mean latitude for kind 1)
    float radius;         // km
    float life;           // days
    float east, north;    // initial drift, m/s
    float turn;           // change in eastward drift over the lifetime, m/s
    float swing;          // seasonal latitude migration, degrees (+ is north in august)
    float kind;           // 0 = mid-latitude cyclone, 1 = thunderstorm cluster, 2 = tropical cyclone
    float season;         // kind 2: basin 1-7 (Atlantic, east Pacific, west Pacific, north indian,
};                        // south-west Indian, Australian, south Pacific) else 0 = all year.

#define STORM_COUNT 92

static const Storm STORMS[STORM_COUNT] = {
    // North Pacific and North America
    { 40, -160, 1600, 5.0, 11, 3, 0, 0, 0, 0 }, { 47, -138, 1400, 4.0,  9, 3, 0, 0, 0, 0 },
    { 40,  -95, 1200, 4.0, 12, 2, 0, 0, 0, 0 },
    // North Atlantic
    { 40,  -65, 1500, 4.5, 13, 4, 0, 0, 0, 0 }, { 52,  -35, 1800, 5.0,  8, 2, 0, 0, 0, 0 },
    // Southern Ocean
    { -48, -150, 1500, 4.5, 12, -2, 0, 0, 0, 0 }, { -55, -115, 1700, 5.0, 11, -2, 0, 0, 0, 0 },
    { -46,  -85, 1300, 4.0, 13, -2, 0, 0, 0, 0 }, { -56,  -50, 1600, 5.0, 12, -1, 0, 0, 0, 0 },
    { -47,  -20, 1400, 4.5, 12, -2, 0, 0, 0, 0 }, { -58,   10, 1500, 5.0, 10, -1, 0, 0, 0, 0 },
    // Amazon and South Atlantic convergence zone
    {  -3,  -65, 380, 0.50, -4, 0, 0, 10, 1, 0 }, {  -6,  -55, 450, 0.60, -3, 0, 0, 10, 1, 0 },
    {  -8,  -62, 300, 0.40, -3, 0, 0, 11, 1, 0 }, { -11,  -47, 420, 0.55, -2, -1, 0, 10, 1, 0 },
    {   1,  -72, 320, 0.45, -3, 0, 0,  7, 1, 0 }, { -18,  -38, 500, 0.70,  2, -1, 0,  7, 1, 0 },
    // Intertropical convergence zone and South Pacific
    {   9, -135, 350, 0.60, -6, 0, 0,  3, 1, 0 }, {  10, -108, 300, 0.45, -6, 0, 0,  4, 1, 0 },
    {   7,  -88, 260, 0.40, -5, 0, 0,  4, 1, 0 }, {   5,  -28, 330, 0.50, -6, 0, 0,  4, 1, 0 },
    { -10, -150, 400, 0.65, -4, -1, 0, 3, 1, 0 },
    // North American summer thunderstorms
    {  27, -106, 300, 0.35, -3, 1, 0, 0, 1, -1 }, {  32,  -84, 320, 0.40,  4, 1, 0, 0, 1, -1 },
    {  40,  -97, 400, 0.50,  7, 0, 0, 0, 1, -1 },
    // Atlantic tropical cyclones: westward in the trades, then recurving
    { 13, -35, 550, 8.0, -7, 3.3, 15, 0, 2, 1 }, { 14, -48, 500, 7.0, -7, 3.3, 15, 0, 2, 1 },
    { 16, -62, 500, 7.0, -6, 3.0, 14, 0, 2, 1 }, { 20, -87, 450, 5.0, -4, 2.5,  8, 0, 2, 1 },
    { 27, -68, 500, 6.0, -3, 3.5, 13, 0, 2, 1 },
    // East Pacific
    { 13,  -97, 450, 6.0, -5, 1.6, 2, 0, 2, 2 }, { 14, -104, 450, 6.0, -5, 1.4, 2, 0, 2, 2 },
    { 12, -110, 400, 6.5, -6, 1.2, 1, 0, 2, 2 }, { 15, -116, 400, 5.5, -5, 1.0, 1, 0, 2, 2 },
    { 13, -125, 400, 6.0, -6, 1.2, 1, 0, 2, 2 },
    // Europe, Asia and the western North Pacific
    { 60, -10, 1400, 4.5, 10, 2, 0, 0, 0, 0 },
    { 45, 5, 1400, 4.5, 10, 2, 0, 0, 0, 0 },
    { 55, 35, 1400, 4.5, 10, 2, 0, 0, 0, 0 },
    { 50, 65, 1400, 4.5, 10, 2, 0, 0, 0, 0 },
    { 48, 100, 1400, 4.5, 10, 2, 0, 0, 0, 0 },
    { 40, 140, 1400, 4.5, 10, 2, 0, 0, 0, 0 },
    { 45, 170, 1400, 4.5, 10, 2, 0, 0, 0, 0 },
    // Southern Ocean, eastern hemisphere
    { -48, 40, 1500, 4.5, 11, -2, 0, 0, 0, 0 },
    { -56, 70, 1500, 4.5, 11, -2, 0, 0, 0, 0 },
    { -47, 100, 1500, 4.5, 11, -2, 0, 0, 0, 0 },
    { -55, 130, 1500, 4.5, 11, -2, 0, 0, 0, 0 },
    { -46, 160, 1500, 4.5, 11, -2, 0, 0, 0, 0 },
    { -55, -178, 1500, 4.5, 11, -2, 0, 0, 0, 0 },
    // Africa, Indian Ocean, Maritime Continent and western Pacific rain belts
    { -1, 12, 380, 0.5, -4, 0, 0, 10, 1, 0 },
    { -4, 22, 380, 0.5, -4, 0, 0, 10, 1, 0 },
    { -7, 29, 380, 0.5, -4, 0, 0, 11, 1, 0 },
    { 0, 32, 380, 0.5, -4, 0, 0, 10, 1, 0 },
    { 2, 4, 380, 0.5, -4, 0, 0, 7, 1, 0 },
    { -2, 65, 380, 0.5, -4, 0, 0, 8, 1, 0 },
    { -1, 85, 380, 0.5, -4, 0, 0, 8, 1, 0 },
    { 0, 103, 380, 0.5, -4, 0, 0, 6, 1, 0 },
    { -1, 115, 380, 0.5, -4, 0, 0, 6, 1, 0 },
    { 1, 128, 380, 0.5, -4, 0, 0, 6, 1, 0 },
    { -3, 141, 380, 0.5, -4, 0, 0, 6, 1, 0 },
    { 6, 155, 380, 0.5, -4, 0, 0, 3, 1, 0 },
    { -9, 172, 380, 0.5, -4, 0, 0, 4, 1, 0 },
    // Summer thunderstorms: -1 = northern summer, -2 = southern summer
    { 12, 0, 360, 0.45, -3, 0, 0, 0, 1, -1 },
    { 12, 20, 360, 0.45, -3, 0, 0, 0, 1, -1 },
    { 22, 80, 360, 0.45, -3, 0, 0, 0, 1, -1 },
    { 24, 91, 360, 0.45, -3, 0, 0, 0, 1, -1 },
    { 16, 104, 360, 0.45, -3, 0, 0, 0, 1, -1 },
    { 30, 113, 360, 0.45, 3, 0, 0, 0, 1, -1 },
    { 47, 18, 360, 0.45, 3, 0, 0, 0, 1, -1 },
    { -15, 132, 360, 0.45, -3, 0, 0, 0, 1, -2 },
    { -26, 28, 360, 0.45, 3, 0, 0, 0, 1, -2 },
    { -20, 47, 360, 0.45, -3, 0, 0, 0, 1, -2 },
    // Western North Pacific typhoons
    { 14, 130, 600, 8.0, -6, 3.2, 14, 0, 2, 3 },
    { 12, 140, 600, 8.0, -6, 3.2, 14, 0, 2, 3 },
    { 11, 150, 600, 8.0, -6, 3.2, 14, 0, 2, 3 },
    { 13, 158, 600, 8.0, -6, 3.2, 14, 0, 2, 3 },
    { 17, 137, 600, 8.0, -6, 3.2, 14, 0, 2, 3 },
    { 16, 116, 600, 8.0, -6, 3.2, 14, 0, 2, 3 },
    { 10, 165, 600, 8.0, -6, 3.2, 14, 0, 2, 3 },
    // North Indian Ocean
    { 12, 66, 400, 5.0, -3, 2.5, 4, 0, 2, 4 },
    { 12, 89, 450, 5.0, -3, 2.5, 4, 0, 2, 4 },
    // South-west Indian Ocean
    { -12, 55, 500, 7.0, -4, -2.5, 8, 0, 2, 5 },
    { -13, 66, 500, 7.0, -4, -2.5, 8, 0, 2, 5 },
    { -11, 78, 500, 7.0, -4, -2.5, 8, 0, 2, 5 },
    { -14, 87, 500, 7.0, -4, -2.5, 8, 0, 2, 5 },
    // Australian region
    { -13, 97, 450, 6.0, -3, -2, 7, 0, 2, 6 },
    { -14, 117, 450, 6.0, -3, -2, 7, 0, 2, 6 },
    { -12, 132, 450, 6.0, -3, -2, 7, 0, 2, 6 },
    { -15, 151, 450, 6.0, -3, -2, 7, 0, 2, 6 },
    // South Pacific
    { -15, 166, 480, 6.0, -2, -3, 9, 0, 2, 7 },
    { -14, 178, 480, 6.0, -2, -3, 9, 0, 2, 7 },
    { -15, -167, 480, 6.0, -2, -3, 9, 0, 2, 7 },
    { -17, -150, 480, 6.0, -2, -3, 9, 0, 2, 7 }
};

// approximately 1991-2020 climatology.
static const float TC_PER_MONTH[84] = {
    0.07, 0.03, 0.03, 0.07, 0.5, 1.0, 1.6, 3.5, 4.6, 2.2, 0.7, 0.1,
    0.0,  0.0,  0.0,  0.0,  0.5, 1.9, 3.3, 3.8, 3.4, 1.8, 0.3, 0.0,
    0.3,  0.2,  0.4,  0.6,  1.0, 1.7, 3.8, 5.6, 5.1, 3.6, 2.3, 1.1,
    0.05, 0.0,  0.05, 0.3,  0.8, 0.5, 0.1, 0.05, 0.2, 1.1, 1.3, 0.6,
    2.4,  2.2,  1.6,  0.8,  0.3, 0.1, 0.1, 0.1, 0.2, 0.4, 0.9, 1.5,
    2.6,  2.4,  2.1,  1.2,  0.3, 0.0, 0.0, 0.0, 0.0, 0.2, 0.6, 1.4,
    1.9,  1.8,  1.7,  0.8,  0.2, 0.05, 0.0, 0.0, 0.05, 0.2, 0.5, 1.0
};

static const float TC_SLOTS[7] = { 5.0, 5.0, 7.0, 2.0, 4.0, 4.0, 4.0 };
static const float YEAR_DAYS = 365.2422;
static const float START_DAY = frac(SUN_ECL_LON_0 / TWO_PI + 79.0 / YEAR_DAYS) * YEAR_DAYS;

float dayOfYear(float simTime) {
    return frac((START_DAY + simTime / 86400.0) / YEAR_DAYS) * YEAR_DAYS;
}

float seasonal(float day, float peakDay) {
    return cos(TWO_PI * (day - peakDay) / YEAR_DAYS);
}

float genesisChance(int season, float life, float day) {
    if (season == 0) return 1.0;
    if (season == -1) return saturate(seasonal(day, 196.0));
    if (season == -2) return saturate(seasonal(day, 15.0));
    float m = frac(day / YEAR_DAYS - 0.5 / 12.0) * 12.0; // 0 = mid january
    int month = (int)m;
    int next = month == 11 ? 0 : month + 1;
    int row = (season - 1) * 12;
    float perMonth = lerp(TC_PER_MONTH[row + month], TC_PER_MONTH[row + next], frac(m));
    return saturate(perMonth / 30.44 * life / TC_SLOTS[season - 1]);
}

static const float EARTH_RADIUS_KM = 6371.0;
static const float WIND_CYCLE = 2.0 * 86400.0; // how long the cloud map is advected before renewal

float stormHash(float3 p) {
    p = frac(p * 0.1031);
    p += dot(p, float3(p.z, p.y, p.x) + 31.32);
    return frac((p.x + p.y) * p.z);
}

float stormNoise(float3 p) {
    float3 c = floor(p);
    float3 f = p - c;
    f = f * f * (3.0 - 2.0 * f);
    float x00 = lerp(stormHash(c), stormHash(c + float3(1, 0, 0)), f.x);
    float x10 = lerp(stormHash(c + float3(0, 1, 0)), stormHash(c + float3(1, 1, 0)), f.x);
    float x01 = lerp(stormHash(c + float3(0, 0, 1)), stormHash(c + float3(1, 0, 1)), f.x);
    float x11 = lerp(stormHash(c + float3(0, 1, 1)), stormHash(c + float3(1, 1, 1)), f.x);
    return lerp(lerp(x00, x10, f.y), lerp(x01, x11, f.y), f.z);
}

float stormFbm(float3 p) {
    return 0.533 * stormNoise(p) + 0.267 * stormNoise(p * 2.03) +
           0.133 * stormNoise(p * 4.01) + 0.067 * stormNoise(p * 8.05);
}

// cloud structure
float detailHash(int3 c) {
    uint h = asuint(c.x) * 1597334673u ^ asuint(c.y) * 3812015801u ^ asuint(c.z) * 2798796415u;
    h = (h ^ (h >> 16)) * 2246822519u;
    return float(h >> 8) * (1.0 / 16777216.0);
}

float detailNoise(float3 p) {
    float3 c = floor(p);
    float3 f = p - c;
    f = f * f * (3.0 - 2.0 * f);
    int3 i = int3(c);
    float x00 = lerp(detailHash(i), detailHash(i + int3(1, 0, 0)), f.x);
    float x10 = lerp(detailHash(i + int3(0, 1, 0)), detailHash(i + int3(1, 1, 0)), f.x);
    float x01 = lerp(detailHash(i + int3(0, 0, 1)), detailHash(i + int3(1, 0, 1)), f.x);
    float x11 = lerp(detailHash(i + int3(0, 1, 1)), detailHash(i + int3(1, 1, 1)), f.x);
    return lerp(lerp(x00, x10, f.y), lerp(x01, x11, f.y), f.z);
}

float detailFbm(float3 p, float footprint) {
    float sum = 0.0;
    float amplitude = 0.55;
    [loop] for (int i = 0; i < 7; ++i) {
        float fade = saturate(2.0 - 4.0 * footprint);
        if (fade <= 0.0) break;
        sum += amplitude * fade * (detailNoise(p) - 0.5);
        // rotate between octaves to hide the lattice.
        p = float3(dot(p, float3(0.00, 1.62, 1.22)),
                   dot(p, float3(-1.62, 0.72, -0.96)),
                   dot(p, float3(-1.22, -0.96, 1.28))) + 17.3;
        footprint *= 2.03;
        amplitude *= 0.6;
    }
    return sum;
}

float3 geoVector(float lat, float lon) {
    return float3(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon));
}

float3 rotateAbout(float3 v, float3 axis, float angle) {
    float s = sin(angle);
    float c = cos(angle);
    return v * c + cross(axis, v) * s + axis * (dot(axis, v) * (1.0 - c));
}

float zonalWind(float lat, float northWinter) {
    float d = lat * 180.0 / PI;
    float trades = -6.0 * exp(-pow(d / 20.0, 2.0));
    float winter = d >= 0.0 ? northWinter : -northWinter;
    float westerlies = (11.0 + 2.0 * winter) * exp(-pow((abs(d) - 47.0 + 3.0 * winter) / 14.0, 2.0));
    float polar = -3.0 * smoothstep(60.0, 75.0, abs(d));
    return trades + westerlies + polar;
}

float landFraction(float lat, float lon) {
    float w, h;
    specMap.GetDimensions(w, h);
    float2 uv = float2(lon / TWO_PI + 0.5, 0.5 - lat / PI);
    return 1.0 - specMap.SampleLevel(smooth, uv, log2(max(w / 128.0, 1.0))).r;
}

float landSurvival(Storm s, float startLat, float startLon, float age) {
    float exposure = 0.0; // days spent over land
    float stepDays = age * s.life / 12.0;
    [loop] for (int i = 0; i < 12; ++i) {
        float a = age * (i + 0.5) / 12.0;
        float travel = a * s.life * 86400.0 * 0.001;
        float lat = startLat + s.north * travel / EARTH_RADIUS_KM;
        float lon = startLon + (s.east + 0.5 * s.turn * a) * travel / (EARTH_RADIUS_KM * cos(lat));
        float land = landFraction(lat, lon);
        exposure += land * land * stepDays; // the coast should cost much less than inland
    }
    float formed = 1.0 - smoothstep(0.35, 0.75, landFraction(startLat, startLon));
    return formed * exp(-exposure / 0.5);
}

float3 applyStorms(float3 p, float simTime, float footprint, out float cover, out float tone) {
    tone = 0.0;
    float3 q = p;
    float clear = 1.0;
    float pLat = asin(clamp(p.y, -1.0, 1.0));
    float pLon = atan2(p.x, p.z);
    [loop] for (int k = 0; k < STORM_COUNT; ++k) {
        Storm s = STORMS[k];

        float reach = (s.radius + (abs(s.east) + abs(s.turn) + abs(s.north)) * s.life * 86.4) /
                      EARTH_RADIUS_KM + 0.3 + s.swing * PI / 180.0;
        float home = s.lat * PI / 180.0;
        if (abs(pLat - home) > reach) continue;
        float apart = frac((pLon - s.lon * PI / 180.0) / TWO_PI + 0.5) * TWO_PI - PI;
        float widest = abs(home) + reach;
        if (widest < 1.3 && abs(apart) * cos(widest) > 1.2 * reach) continue; // CULL
        float t = simTime / (s.life * 86400.0) + stormHash(float3(k, 3, 7));
        float generation = floor(t);
        float age = t - generation;
        float genesis = dayOfYear(simTime - age * s.life * 86400.0);
        float chance = genesisChance((int)s.season, s.life, genesis);
        if (stormHash(float3(k, generation, 5)) >= chance) continue;

        float winter = seasonal(genesis, 15.0) * (s.lat >= 0.0 ? 1.0 : -1.0);
        float lat = s.lat + 8.0 * (stormHash(float3(k, generation, 1)) - 0.5);
        if (s.kind < 0.5) lat -= (s.lat >= 0.0 ? 4.0 : -4.0) * (winter - (s.lat >= 0.0 ? 1.0 : -1.0));
        if (s.kind > 0.5 && s.kind < 1.5) lat += s.swing * seasonal(genesis, 228.0);
        float lon = s.lon + 20.0 * (stormHash(float3(k, generation, 2)) - 0.5);
        float startLat = lat * PI / 180.0;
        float startLon = lon * PI / 180.0;
        float travel = age * s.life * 86400.0 * 0.001;
        lat = (lat + s.north * travel / EARTH_RADIUS_KM * 180.0 / PI) * PI / 180.0;
        lon = lon * PI / 180.0 +
              (s.east + 0.5 * s.turn * age) * travel / (EARTH_RADIUS_KM * cos(lat));

        float3 centre = geoVector(lat, lon);
        float radius = s.radius / EARTH_RADIUS_KM;
        float cosDist = dot(p, centre);
        if (cosDist < cos(radius)) continue;

        float dist = acos(min(cosDist, 1.0)) / radius; // 0 at centre, 1 at edge
        float strength = smoothstep(0.0, 0.3, age) * (1.0 - smoothstep(0.65, 1.0, age));
        float edge = 1.0 - smoothstep(0.75, 1.0, dist);
        float spin = lat >= 0.0 ? 1.0 : -1.0; // counterclockwise in the north
        float3 seed = float3(k * 7.3, generation * 3.1, 0.0);

        float3 east = float3(cos(lon), 0.0, -sin(lon));
        float3 north = cross(centre, east);
        float3 offset = float3(dot(p, east), dot(p, north), cosDist - 1.0);
        float ragged = detailFbm(offset * (EARTH_RADIUS_KM / 120.0) + seed, footprint * (EARTH_RADIUS_KM / 120.0));
        float fine = 0.0;
        float amount;
        if (s.kind > 1.5) {
            strength *= landSurvival(s, startLat, startLon, age);
            float intensity = stormHash(float3(k, generation, 9)); // upper half become hurricane
            float twist = spin * strength * (1.0 - dist) * 2.5;
            q = rotateAbout(q, centre, -twist);

            float x = dot(p, east) / radius;
            float y = dot(p, north) / radius * spin;
            float r = max(dist + 0.12 * ragged, 0.03);
            float phase = atan2(y, x) + 2.0 * log(r); // wind the same way as the twist
            float bands = 0.5 + 0.5 * cos(2.0 * phase);
            float3 local = rotateAbout(p, centre, -twist);
            local = float3(dot(local, east), dot(local, north), dot(local, centre) - 1.0);
            float texture_ = stormFbm(local * 110.0 + seed);

            float3 streakAt = float3(7.0 * cos(phase), 7.0 * sin(phase), 2.5 * log(r)) + seed;
            float filaments = detailFbm(streakAt, footprint / radius * 7.5 / r) * smoothstep(0.1, 0.45, r);
            fine = detailFbm(local * (EARTH_RADIUS_KM / 35.0) + seed, footprint * (EARTH_RADIUS_KM / 35.0));
            float core = 1.0 - smoothstep(0.2, 0.55, dist + 0.3 * (texture_ - 0.5) + 0.15 * filaments + 0.08 * fine);
            float outer = bands * (1.0 - dist) * saturate(0.3 + 1.4 * texture_ + 1.6 * filaments);
            float eye = smoothstep(0.5, 0.75, intensity) * smoothstep(0.6, 1.0, strength) *
                        (1.0 - smoothstep(0.03, 0.085, dist + 0.025 * fine + 0.012 * ragged));
            amount = saturate(max(core * (0.8 + 0.4 * intensity), 1.3 * outer)) * (1.0 - eye);
            fine += 0.4 * filaments;
        } else if (s.kind < 0.5) {
            strength *= s.lat >= 0.0 ? 0.75 + 0.25 * winter : 0.85 + 0.15 * winter;
            // friction and dry air break up spiral over land
            float land = landFraction(lat, lon);
            float twist = spin * strength * (1.0 + 2.0 * age) * (1.0 - dist) * (1.0 - dist) * 1.1 *
                          (1.0 - land);
            q = rotateAbout(q, centre, -twist);

            float x = dot(p, east) / radius;
            float y = dot(p, north) / radius * spin; // +y is poleward
            float r = max(dist, 0.03);

            float phase = atan2(y, x) + 1.5 * log(r); // winds the same way as the twist
            float band = pow(0.5 + 0.5 * cos(phase + 1.48), 3.0) * (1.0 - 0.85 * land);
            float shield = exp(-((x - 0.15) * (x - 0.15) + (y - 0.22) * (y - 0.22)) / 0.07);
            // cold front trailing toward the equator
            float along = saturate(-y / 0.85);
            float frontX = 0.32 - 0.65 * along * along;
            float front = exp(-pow((x - frontX) / (0.07 + 0.08 * along), 2.0)) * step(y, 0.1);

            float u = 0.707 * (x + y);
            float v = 0.707 * (y - x);
            float streak = exp(-(u * u / 0.35 + v * v / 0.05));
            float3 local = rotateAbout(p, centre, -twist);
            local = float3(dot(local, east), dot(local, north), dot(local, centre) - 1.0);
            float texture_ = stormFbm(local * 70.0 + seed);
            float3 streakAt = float3(5.0 * cos(phase), 5.0 * sin(phase), 1.8 * log(r)) + seed;
            float filaments = detailFbm(streakAt, footprint / radius * 5.5 / r) * smoothstep(0.15, 0.6, r);
            fine = detailFbm(local * (EARTH_RADIUS_KM / 45.0) + seed, footprint * (EARTH_RADIUS_KM / 45.0));
            float shape = max(max(band * (1.0 - dist), shield), front * (1.0 - smoothstep(0.7, 0.95, dist)));
            shape = lerp(shape, streak, smoothstep(0.3, 0.8, land));
            amount = saturate(shape * 1.5 * (0.25 + 1.5 * texture_ + 0.9 * filaments + 0.5 * ragged) - 0.12);
            fine += 0.2 * filaments;
        } else {
            float3 drifting = offset * 130.0 + seed + float3(0, 0, age * 6.0);
            float lumps = stormFbm(drifting);

            fine = detailFbm(offset * (EARTH_RADIUS_KM / 22.0) + seed + float3(0, 0, age * 8.0),
                             footprint * (EARTH_RADIUS_KM / 22.0));
            float anvil = 1.0 - smoothstep(0.1, 0.9, dist + 1.4 * (0.5 - lumps) + 0.35 * ragged);
            amount = anvil * smoothstep(0.3, 0.7, lumps + 0.2 * (1.0 - dist) + 0.3 * fine);
        }

        amount = saturate(amount + 3.6 * fine * amount * (1.0 - amount));
        float opacity = 0.95 * amount * strength * edge;
        clear *= 1.0 - opacity;
        tone = lerp(tone, fine, opacity);
    }
    cover = 1.0 - clear;
    return q;
}

#endif

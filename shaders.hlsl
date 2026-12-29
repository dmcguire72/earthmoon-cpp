cbuffer C : register(b0) {
    float time;
    float2 resolution;
    float exposure;
    float hdrPeakRatio;
    float scRgbScale;
    float isHdr;
    float encodeSrgb;
    float lutSliceW;
    float deltaTime;
    float resetAurora;
    float satelliteView;
    float cameraYaw;
    float cameraPitch;
    float cameraZoom;
    float cameraPadding;
    float4 camRight, camUp, camForward, camCenter;
    float4 skyRight, skyUp, skyForward;
    float4 moonState;
    float4 sunE0, sunAxis, sunE90;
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
Texture2D auroraMap : register(t11);
Texture2D auroraPrevMap : register(t12);
Texture2D sunSurfaceMap : register(t13);
Texture2D sunProminenceMap : register(t14);
SamplerState smooth : register(s0);
SamplerState lutSampler : register(s1);

static const float PI = 3.14159265;
static const float TWO_PI = 2.0 * PI;
static const uint SLICES = 96, STACKS = 48;

static const float DAY_IN_SECOND = 86400.0;
static const float TIME_SCALE = DAY_IN_SECOND / 15.0;

static const float BUMPINESS = 1.35;

static const float WORLD_TO_KM = 4900.769;

static const float SUN_E_OVER_PI = 2.2;

//    0.0      = march equinox   (~mar 20, declination   0°)
//    0.5 * PI = june solstice   (~jun 21, declination +23.44°)
//    PI       = sept equinox    (~sep 22, declination   0°)
//    1.5 * PI = dec solstice    (~dec 21, declination -23.44°)
static const float SUN_ECL_LON_0 = 1.5 * PI + 7.0 * PI / 182.15; // late dec
static const float SUN_RADIUS_RAD = 0.00465;      // angular radius from 1 AU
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

static const float EARTH_FLATTENING = 1.0 / 298.257223563;
static const float EARTH_EQ_RADIUS = 6378.137 / WORLD_TO_KM;
static const float EARTH_POLAR_RADIUS = EARTH_EQ_RADIUS * (1.0 - EARTH_FLATTENING);
static const float EARTH_E2 = EARTH_FLATTENING * (2.0 - EARTH_FLATTENING);
static const float EARTH_LON_OFFSET = 75.2 * PI / 180.0;
static const float EARTH_OBLIQUITY       = 23.439 * PI / 180.0;
static const float EARTH_SIDEREAL_DAY    = 86164.0905;
static const float EARTH_TROPICAL_YEAR = 365.2422 * 86400.0; // equinox -> equinox
static const float EARTH_ORBIT_ECC     = 0.0167;
static const float EARTH_PERIHELION_L  = 283.0 * PI / 180.0; // ~Jan 3 ecliptic longitude
static const float EARTH_SPIN_0  = -SUN_ECL_LON_0;              // solar noon facing camera at t = 0

static const float MOON_RADIUS = 1737.4 / WORLD_TO_KM;
static const float MOON_ORBIT_RADIUS = 384400.0 / WORLD_TO_KM; // 78.4367
static const float MOON_SEMIMAJOR_AXIS   = 384400.0 / WORLD_TO_KM;
static const float MOON_ECCENTRICITY     = 0.0549;
static const float MOON_INCLINATION_EC   = 5.145 * PI / 180.0;
static const float MOON_SPEED = TWO_PI / 89428.3;
static const float MOON_ORBIT_OFFSET = 0.0;
static const float MOON_ANOMALISTIC_MON  = 27.55455 * 86400.0;
static const float MOON_DRACONIC_MONTH   = 27.21222 * 86400.0;
static const float MOON_NODAL_PRECESSION = 6793.48  * 86400.0;
static const float MOON_MEAN_ANOMALY_0   = 0.0;
static const float MOON_ARG_PERIGEE_0    = 0.0;
static const float MOON_ASC_NODE_0       = 0.0;

static const float CAMERA_DIST = 8.6035;
#define PLANET_CENTER (camCenter.xyz)
static const float Z_NEAR = 1.0;
static const float Z_FAR = 145.0 + CAMERA_DIST;

static const float GOES_HALF_FOV_RAD = 0.151872;
static const float GOES_TAN_HALF_FOV = tan(GOES_HALF_FOV_RAD); // ~0.153050
static const float GOES_FOCAL = 1.0 / GOES_TAN_HALF_FOV;       // ~6.53380

static const float BETA_M_SCA = 19.59;
static const float BETA_M_EXT = 20.62;
static const float3 BETA_R = float3(25.09, 59.46, 148.62);
static const float3 BETA_O = float3(3.19, 9.22, 0.417);

static const float ATMOS_THICKNESS = 1.0;   // 1 = physical, ~127 km shell
static const float ATMOS_HEIGHT = 0.026 * ATMOS_THICKNESS;
static const float RAYLEIGH_SCALE_HEIGHT = 0.0016324 * ATMOS_THICKNESS; // 8.0 km
static const float MIE_SCALE_HEIGHT = 0.00024486 * ATMOS_THICKNESS;     // 1.2 km

static const float3 GROUND_RADII = float3(EARTH_EQ_RADIUS, EARTH_POLAR_RADIUS, EARTH_EQ_RADIUS);
static const float3 ATMOS_RADII = GROUND_RADII + ATMOS_HEIGHT;

static const float LUT_RC_MIN = (EARTH_POLAR_RADIUS * EARTH_POLAR_RADIUS) / EARTH_EQ_RADIUS;
static const float LUT_RC_MAX = (EARTH_EQ_RADIUS * EARTH_EQ_RADIUS) / EARTH_POLAR_RADIUS;
static const float3 SUN_LUT_SIZE = float3(512.0, 128.0, 8.0);

static const float3 ABI_PSF_X = float3(0.0923, 0.0896, 0.0872);
static const float3 ABI_PSF_Y = float3(0.0751, 0.0721, 0.0695);
static const float3 ABI_SCATTER = float3(0.0093, 0.0125, 0.0172);
static const float3 ABI_NOISE_FLOOR = float3(8.46e-7, 2.12e-7, 1.84e-7);
static const float3 ABI_NOISE_SLOPE = float3(3.90e-6, 9.79e-7, 8.47e-7);

static const float AURORA_ALT_SCALE = 1.0;
static const float AURORA_MIN_KM = 82.0;
static const float AURORA_MAX_KM = 275.0;
static const float AURORA_REF_KM = 110.0;
static const float AURORA_MIN_ALT = (AURORA_MIN_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
static const float AURORA_MAX_ALT = (AURORA_MAX_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
static const float AURORA_REF_R = EARTH_EQ_RADIUS + (AURORA_REF_KM * AURORA_ALT_SCALE) / WORLD_TO_KM;
static const float AURORA_MAX_COLAT = 55.0 * PI / 180.0;
static const float3 AURORA_MIN_RADII = GROUND_RADII + AURORA_MIN_ALT;
static const float3 AURORA_MAX_RADII = GROUND_RADII + AURORA_MAX_ALT;

static const float3 GM_NORTH_BODY = float3(-0.151876, 0.987275, -0.047130);

static const float3 AURORA_COL_5577 = float3(0.288, 1.000, 0.000);
static const float3 AURORA_COL_6300 = float3(1.000, 0.000, 0.060);
static const float3 AURORA_COL_N2_BORDER = float3(0.580, 0.030, 0.720);
static const float3 AURORA_COL_SUNLIT = float3(0.180, 0.050, 1.000);

static const float SKY_BRIGHTNESS = 1.0;
// how strong the atmosphere colors things behind it: 0 = dims, 1 = physical.
static const float LIMB_TINT = 0.15;
// How many stops of extra exposure the Milky Way needs.
static const float SKY_STOPS = 8.0;
static const float SKY_YAW = 0.45;
static const float SKY_PITCH = 0.0;
static const float SKY_ROLL = -0.35;

struct V {
    float4 pos : SV_Position;
    float3 normal : NORMAL;
    float2 uv : TEXCOORD;
    float3 worldPos : TEXCOORD1;
    nointerpolation uint body : BODY;   // 0 = Earth, 1 = Moon, 2 = atmosphere
};

struct MoonState {
    float3 localPos;
    float  spinAngle;
};

struct AtmosOut {
    float4 color : SV_Target0;
    float4 trans : SV_Target1;
};

struct ToneV {
    float4 pos : SV_Position;
    float2 uv : TEXCOORD;
    nointerpolation float4 sunSeen : SUNSEEN;
};

float3 rotProgradeY(float3 v, float a) {
    float s, c;
    sincos(a, s, c);
    return float3(c * v.x - s * v.z, v.y, s * v.x + c * v.z);
}

float3 roll(float3 v, float a) {
    float s, c;
    sincos(a, s, c);
    return float3(c * v.x - s * v.y, s * v.x + c * v.y, v.z);
}

float3 view(float3 v) {
    return float3(dot(v, camRight.xyz), dot(v, camUp.xyz), dot(v, camForward.xyz));
}

float3 invView(float3 v) {
    return v.x * camRight.xyz + v.y * camUp.xyz + v.z * camForward.xyz;
}

float3 fromEarthLocal(float3 v) { return view(roll(v, 0.0)); }
float3 toEarthLocal(float3 v)   { return roll(invView(v), 0.0); }

float wrap2Pi(float a) {
    return frac(a / TWO_PI) * TWO_PI;
}

float3 eclipticToEquator(float3 v) {
    float se, ce;
    sincos(EARTH_OBLIQUITY, se, ce);
    return float3(ce * v.x - se * v.y, se * v.x + ce * v.y, v.z);
}

float earthSpinAngle(float simTime) {
    return wrap2Pi(EARTH_SPIN_0 - TWO_PI * (simTime / EARTH_SIDEREAL_DAY));
}

MoonState evaluateMoon() {
    MoonState s;
    s.localPos = moonState.xyz;
    s.spinAngle = moonState.w;
    return s;
}

float3 sunDir() {
    float simTime = time * TIME_SCALE;

    float M = wrap2Pi(SUN_ECL_LON_0 - EARTH_PERIHELION_L + TWO_PI * (simTime / EARTH_TROPICAL_YEAR));
    float E = M + EARTH_ORBIT_ECC * sin(M);
    [unroll] for (int k = 0; k < 2; ++k) {
        E -= (E - EARTH_ORBIT_ECC * sin(E) - M) / (1.0 - EARTH_ORBIT_ECC * cos(E));
    }
    float nu = atan2(sqrt(1.0 - EARTH_ORBIT_ECC * EARTH_ORBIT_ECC) * sin(E),
                     cos(E) - EARTH_ORBIT_ECC);

    float sunEclLon = EARTH_PERIHELION_L + nu;
    float3 s = float3(sin(sunEclLon), 0.0, -cos(sunEclLon));

    s = eclipticToEquator(s);
    s = rotProgradeY(s, earthSpinAngle(simTime));
    s = normalize(fromEarthLocal(s));

    float lock = smoothstep(1.5, 4.0, cameraZoom);
    float3 day = normalize(float3(-0.4, 0.3, -0.87));
    float3 axis = cross(s, day);
    float axisLength = length(axis);
    axis = axisLength > 1e-4 ? axis / axisLength : normalize(cross(day, float3(0.0, 1.0, 0.0)));
    float angle = acos(clamp(dot(s, day), -1.0, 1.0)) * lock;
    return s * cos(angle) + cross(axis, s) * sin(angle);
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
    float baseLon = (uv.x - 0.5) * 2.0 * PI;
    float lat = (0.5 - uv.y) * PI;

    float3 n;
    float3 world;
    if (body == 0) {
        float lon = baseLon + EARTH_LON_OFFSET;
        n = float3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
        world = fromEarthLocal(geodeticSurfacePoint(lat, lon));
        n = fromEarthLocal(n);
    } else if (body == 2) {
        float lon = baseLon + EARTH_LON_OFFSET;
        n = float3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
        world = fromEarthLocal(n * (max(ATMOS_RADII, AURORA_MAX_RADII) + 0.002));
        n = fromEarthLocal(n);
    } else {
        MoonState moon = evaluateMoon();
        float lon = baseLon + moon.spinAngle;
        n = float3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
        world = moon.localPos + view(n * MOON_RADIUS);
        n = view(n);
    }

    world += PLANET_CENTER;

    float aspect = resolution.x / max(resolution.y, 1.0);
    V o;
    o.pos = float4(world.x * (GOES_FOCAL * cameraZoom / aspect),
                world.y * GOES_FOCAL * cameraZoom,
                (world.z - Z_NEAR) * Z_FAR / (Z_FAR - Z_NEAR),
                world.z);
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

float3 skyDir(float2 uv) {
    float aspect = resolution.x / max(resolution.y, 1.0);
    float2 screen = float2((uv.x - 0.5) * aspect, 0.5 - uv.y) * (2.0 * GOES_TAN_HALF_FOV / cameraZoom);
    float3 ray = normalize(float3(screen, 1.0));
    float3 d = ray.x * skyRight.xyz + ray.y * skyUp.xyz + ray.z * skyForward.xyz; // stars turn with the camera
    float s, c;
    sincos(SKY_ROLL, s, c);
    d.xy = float2(c * d.x - s * d.y, s * d.x + c * d.y);
    sincos(SKY_PITCH, s, c);
    d.yz = float2(c * d.y + s * d.z, c * d.z - s * d.y);
    sincos(SKY_YAW, s, c);
    d.xz = float2(c * d.x + s * d.z, c * d.z - s * d.x);
    return d;
}

float3 milkyWay(float3 d) {
    float2 skyUv = float2(0.5 - atan2(d.x, d.z) / (2.0 * PI),
                          acos(clamp(d.y, -1.0, 1.0)) / PI);

    float3 color = skyMap.SampleLevel(smooth, skyUv, 0.0).rgb;
    return color * SKY_BRIGHTNESS * exp2(-SKY_STOPS);
}

float starHash(float3 p) {
    p = frac(p * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return frac((p.x + p.y) * p.z);
}

float2 starHash2(float3 p) {
    p = frac(p * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yzx + 33.33);
    return frac((p.xx + p.yz) * p.zy);
}

void cubeFaceCoord(float3 d, out float face, out float2 st) {
    float3 a = abs(d);
    float2 uv;
    if (a.x >= a.y && a.x >= a.z) {
        face = (d.x >= 0.0) ? 0.0 : 1.0;
        uv = float2(d.z, d.y) / a.x;
    } else if (a.y >= a.x && a.y >= a.z) {
        face = (d.y >= 0.0) ? 2.0 : 3.0;
        uv = float2(d.x, d.z) / a.y;
    } else {
        face = (d.z >= 0.0) ? 4.0 : 5.0;
        uv = float2(d.x, d.y) / a.z;
    }
    st = atan(uv) * (4.0 / PI);
}

float3 cubeFaceDir(float face, float2 st) {
    float2 t = tan(st * (PI * 0.25));
    if (face < 0.5) return normalize(float3( 1.0, t.y, t.x));
    if (face < 1.5) return normalize(float3(-1.0, t.y, t.x));
    if (face < 2.5) return normalize(float3(t.x,  1.0, t.y));
    if (face < 3.5) return normalize(float3(t.x, -1.0, t.y));
    if (face < 4.5) return normalize(float3(t.x, t.y,  1.0));
    return normalize(float3(t.x, t.y, -1.0));
}

float3 starLayer(float3 d, float face, float2 st, float pxPerRad, float gridN,
                 float pad, float rMin, float rMax, float coreInner, float fadeWidth,
                 float chanceMin, float chanceMax,
                 float brightMin, float brightMax, float brightPow,
                 float3 tintCool, float3 tintWarm, float seed) {
    float2 grid = st * gridN;
    float2 cell = clamp(floor(grid), -gridN, gridN - 1.0);
    float3 id = float3(cell, face + 1.0 + seed * 16.0);

    float chance = smoothstep(chanceMin, chanceMax, starHash(id));
    if (chance <= 0.0) {
        return float3(0.0, 0.0, 0.0);
    }

    float2 center = pad + starHash2(id + 3.7) * (1.0 - 2.0 * pad);
    float3 starDir = cubeFaceDir(face, (cell + center) / gridN);

    float distPx = length(d - starDir) * pxPerRad;
    float radius = lerp(rMin, rMax, starHash(id + 71.3));
    float core = 1.0 - smoothstep(radius * coreInner, radius + fadeWidth, distPx);
    float3 tint = lerp(tintCool, tintWarm, starHash(id + 19.4));
    float bright = lerp(brightMin, brightMax, pow(max(starHash(id + 28.1), 1e-6), brightPow));
    return tint * core * chance * bright;
}

float4 skyPs(SkyV i) : SV_Target {
    float3 d = skyDir(i.uv);
    float face;
    float2 st;
    cubeFaceCoord(d, face, st);

    float pxPerRad = max(resolution.y, 1.0) * cameraZoom / (2.0 * GOES_TAN_HALF_FOV);

    float3 stars = starLayer(
        d, face, st, pxPerRad, 346.0,
        0.30, 0.48, 1.12, 0.42, 0.55,
        0.93, 0.995,
        0.005, 0.08, 3.0,
        float3(0.70, 0.80, 1.0), float3(1.0, 0.91, 0.77), 0.0
    );

    stars += starLayer(
        d, face, st, pxPerRad, 111.0,
        0.16, 1.0, 1.8, 0.35, 0.8,
        0.982, 0.999,
        0.02, 1.5, 4.0,
        float3(0.72, 0.84, 1.0), float3(1.0, 0.88, 0.70), 1.0
    );

    return float4(milkyWay(d) + stars, 1.0);
}

bool rayEllipsoid(float3 origin, float3 direction, float3 radii, out float nearT, out float farT) {
    float3 oL = toEarthLocal(origin - PLANET_CENTER);
    float3 dL = toEarthLocal(direction);
    float3 os = oL / radii;
    float3 ds = dL / radii;
    float a = dot(ds, ds);
    float tMid = -dot(os, ds) / a;
    float3 om = os + ds * tMid;
    float rem = 1.0 - dot(om, om);
    if (rem < 0.0) {
        nearT = 0.0;
        farT = 0.0;
        return false;
    }
    float halfSpan = sqrt(rem / a);
    nearT = tMid - halfSpan;
    farT = tMid + halfSpan;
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
    float3 pLocal = toEarthLocal(samplePosition - PLANET_CENTER);
    float3 pSurf, nSurf;
    float altitude;
    ellipsoidSurfaceFrame(pLocal, pSurf, nSurf, altitude);
    float3 dLocal = normalize(toEarthLocal(sunDir));
    float mu = clamp(dot(nSurf, dLocal), -1.0, 1.0);

    float groundNear, groundFar;
    bool groundHit = rayEllipsoid(samplePosition, sunDir, GROUND_RADII, groundNear, groundFar);
    if (groundHit && groundFar > 0.0001 && (groundNear > -0.0001 || (altitude < 0.0002 && mu < -0.001))) {
        return float3(1.0e4, 1.0e4, 1.0e4);
    }

    if (altitude >= ATMOS_HEIGHT) {
        return float3(0.0, 0.0, 0.0);
    }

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

void geomagneticFrame(float3 sunDir, out float3 mLocal, out float3 mltNoon, out float3 mltDusk) {
    float s, c;
    sincos(EARTH_LON_OFFSET, s, c);
    mLocal = normalize(float3(
        GM_NORTH_BODY.x * c - GM_NORTH_BODY.z * s,
        GM_NORTH_BODY.y,
        GM_NORTH_BODY.z * c + GM_NORTH_BODY.x * s
    ));
    float3 sunLocal = normalize(toEarthLocal(sunDir));
    float3 eqSun = sunLocal - mLocal * dot(sunLocal, mLocal);
    float eqLen = length(eqSun);
    mltNoon = (eqLen > 1e-5) ? (eqSun / eqLen) : normalize(cross(mLocal, float3(0.0, 0.0, 1.0)));
    mltDusk = normalize(cross(mltNoon, mLocal));
}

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

float4 sampleAuroraFootprint(float3 pLocal, float3 mLocal, float3 mltNoon, float3 mltDusk, float mip) {
    float r = length(pLocal);
    float3 dir = pLocal / max(r, 1e-6);
    float sinLat = dot(dir, mLocal);
    float hemi = (sinLat >= 0.0) ? 0.0 : 1.0;
    float colat = acos(clamp(abs(sinLat), 0.0, 1.0));

    float sinColatFoot = sin(colat) * sqrt(clamp(AURORA_REF_R / max(r, 1e-4), 0.55, 1.15));
    float colatFoot = asin(clamp(sinColatFoot, 0.0, 1.0));
    if (colatFoot >= AURORA_MAX_COLAT) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }

    float2 eqProj = float2(dot(dir, mltNoon), dot(dir, mltDusk));
    float eqLen = length(eqProj);
    float2 disk = (eqLen > 1e-5) ? (eqProj / eqLen) * (colatFoot / AURORA_MAX_COLAT) : float2(0.0, 0.0);
    float2 uv = float2((disk.x * 0.5 + 0.5 + hemi) * 0.5, disk.y * 0.5 + 0.5);
    return auroraMap.SampleLevel(lutSampler, uv, mip);
}

float3 evaluateAuroraVolume(float3 pWorld, float3 sunDir, float3 mLocal, float3 mltNoon, float3 mltDusk) {
    float3 pLocal = toEarthLocal(pWorld - PLANET_CENTER);
    float4 fp = sampleAuroraFootprint(pLocal, mLocal, mltNoon, mltDusk, 0.0);
    float maxFlux = max(fp.r, max(fp.b, fp.a));
    if (maxFlux < 0.002) {
        return float3(0.0, 0.0, 0.0);
    }

    float altWorld = ellipsoidAltitude(pLocal);
    float altKm = (altWorld * WORLD_TO_KM) / AURORA_ALT_SCALE;
    if (altKm < AURORA_MIN_KM || altKm > AURORA_MAX_KM) {
        return float3(0.0, 0.0, 0.0);
    }

    float energy = fp.g;
    float peakKm = lerp(132.0, 98.0, energy);
    float dz = altKm - peakKm;
    float scaleH = (dz < 0.0) ? 7.5 : lerp(28.0, 20.0, energy);
    float depProfile = exp(-abs(dz) / scaleH) * smoothstep(AURORA_MIN_KM, AURORA_MIN_KM + 10.0, altKm);

    float quench5577 = smoothstep(86.0, 102.0, altKm);
    float w5577 = depProfile * quench5577 * fp.b;

    float borderBand = exp(-pow((altKm - 94.0) / 7.0, 2.0)) * smoothstep(83.0, 89.0, altKm);
    float wBorder = borderBand * fp.r * smoothstep(0.25, 0.85, energy) * 0.70;

    float redPeakKm = lerp(225.0, 205.0, energy);
    float redScale = (altKm < redPeakKm) ? 24.0 : 48.0;
    float quench6300 = smoothstep(145.0, 202.0, altKm);
    float w6300 = exp(-abs(altKm - redPeakKm) / redScale) * quench6300 * fp.a * lerp(0.55, 0.22, energy);

    float3 sunLocal = normalize(toEarthLocal(sunDir));
    float3 pDir = normalize(pLocal);
    float twilightSide = saturate(0.25 - dot(pDir, sunLocal) * 3.5);
    float sunlitCrown = 0.0;
    if (altKm > 165.0 && twilightSide > 0.01) {
        float gNear, gFar;
        bool inShadow = rayEllipsoid(pWorld, sunDir, GROUND_RADII, gNear, gFar) && gNear > 0.0;
        if (!inShadow) {
            sunlitCrown = smoothstep(165.0, 225.0, altKm) * exp(-(altKm - 225.0) / 60.0)
                        * twilightSide * fp.r * 0.35;
        }
    }

    return AURORA_COL_5577 * w5577
         + AURORA_COL_6300 * w6300
         + AURORA_COL_N2_BORDER * wBorder
         + AURORA_COL_SUNLIT * sunlitCrown;
}

float ignDither(float2 pixelPos) {
    return frac(52.9829189 * frac(dot(pixelPos, float2(0.06711056, 0.00583715))));
}

float3 integrateAurora(float3 rayDir, float3 sunDir, bool hitsGround,
                       float3 totalExtinction, float2 pixelPos) {
    float3 mLocal, mltNoon, mltDusk;
    geomagneticFrame(sunDir, mLocal, mltNoon, mltDusk);

    float rMaxEq = EARTH_EQ_RADIUS + AURORA_MAX_ALT;
    static const float CAP_COS = 0.6427876;
    static const float CAP_SIN = 0.7660444;
    float rCap = rMaxEq * CAP_SIN + 0.015;
    float rCapSq = rCap * rCap;

    float3 oL = toEarthLocal(-PLANET_CENTER);
    float3 dL = toEarthLocal(rayDir);
    float3 cN = mLocal * (rMaxEq * CAP_COS);
    float3 cS = -cN;
    float3 ocN = oL - cN;
    float3 ocS = oL - cS;
    float projN = dot(ocN, dL);
    float projS = dot(ocS, dL);
    float d2N = dot(ocN, ocN) - projN * projN;
    float d2S = dot(ocS, ocS) - projS * projS;
    if (d2N > rCapSq && d2S > rCapSq) {
        return float3(0.0, 0.0, 0.0);
    }

    float aurOuterNear, aurOuterFar;
    if (!rayEllipsoid(float3(0.0, 0.0, 0.0), rayDir, AURORA_MAX_RADII, aurOuterNear, aurOuterFar)) {
        return float3(0.0, 0.0, 0.0);
    }

    float aurInnerNear, aurInnerFar;
    bool hitsAurInner = rayEllipsoid(float3(0.0, 0.0, 0.0), rayDir, AURORA_MIN_RADII, aurInnerNear, aurInnerFar)
                        && aurInnerNear > aurOuterNear;

    float seg0Start = max(aurOuterNear, 0.0);
    float seg0End = hitsAurInner ? aurInnerNear : aurOuterFar;
    if (seg0End <= seg0Start) {
        return float3(0.0, 0.0, 0.0);
    }

    float jitter = ignDither(pixelPos);
    float3 farTrans = exp(-totalExtinction);
    float3 accum = float3(0.0, 0.0, 0.0);
    const float RADIANCE_SCALE = 0.000055 * (WORLD_TO_KM / AURORA_ALT_SCALE);

    const int STEPS_0 = 18;
    float dt0 = (seg0End - seg0Start) / STEPS_0;
    [loop] for (int k = 0; k < STEPS_0; ++k) {
        float u = ((float)k + jitter) / STEPS_0;
        float t = seg0Start + (seg0End - seg0Start) * u;
        float3 atten = hitsAurInner ? float3(1.0, 1.0, 1.0) : lerp(float3(1.0, 1.0, 1.0), farTrans, u);
        accum += evaluateAuroraVolume(rayDir * t, sunDir, mLocal, mltNoon, mltDusk) * atten * dt0;
    }

    if (hitsAurInner && !hitsGround) {
        float seg1Start = max(aurInnerFar, 0.0);
        float seg1End = aurOuterFar;
        if (seg1End > seg1Start) {
            const int STEPS_1 = 12;
            float dt1 = (seg1End - seg1Start) / STEPS_1;
            [loop] for (int k = 0; k < STEPS_1; ++k) {
                float t = seg1Start + (seg1End - seg1Start) * (((float)k + jitter) / STEPS_1);
                accum += evaluateAuroraVolume(rayDir * t, sunDir, mLocal, mltNoon, mltDusk) * farTrans * dt1;
            }
        }
    }

    return accum * RADIANCE_SCALE;
}

float3 auroraSurfaceBounce(float3 surfacePosition, float3 sunDir) {
    float3 mLocal, mltNoon, mltDusk;
    geomagneticFrame(sunDir, mLocal, mltNoon, mltDusk);
    float3 pLocal = toEarthLocal(surfacePosition - PLANET_CENTER);
    float4 fp = sampleAuroraFootprint(pLocal, mLocal, mltNoon, mltDusk, 4.0);
    return (AURORA_COL_5577 * fp.b + AURORA_COL_6300 * fp.a * 0.25) * 0.0025;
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
                float3 sunTransmittance = exp(-sunExtinction);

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

float3 viewRayFromPixel(float4 pixelPosition) {
    float2 ndc = float2(
        (pixelPosition.x / max(resolution.x, 1.0)) * 2.0 - 1.0,
        1.0 - (pixelPosition.y / max(resolution.y, 1.0)) * 2.0
    );
    float aspect = resolution.x / max(resolution.y, 1.0);
    float tanHalfFov = GOES_TAN_HALF_FOV / cameraZoom;
    return normalize(float3(ndc.x * aspect * tanHalfFov, ndc.y * tanHalfFov, 1.0));
}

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
    return atmosphereScattering(viewRayFromPixel(i.pos), sunDir(), i.pos.xy);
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

    float3 limbTrans = exp(-(BETA_R * limbDepth.x + BETA_M_EXT * limbDepth.y + BETA_O * limbDepth.z));

    float cloudClear = smoothstep(0.0, 6.0, hKm) * 0.85 + 0.15;

    float3 refractedLight = limbTrans * cloudClear * 0.045;

    return lerp(refractedLight, float3(1.0, 1.0, 1.0), directFrac);
}

float lunarLambertWeight(float phaseRad) {
    static const float L[19] = {
         0.946,  0.748,  0.616,  0.522,  0.435,  0.350,  0.266,  0.187,  0.118,  0.062,
         0.018, -0.012, -0.027, -0.035, -0.036, -0.037, -0.031, -0.012, -0.010
    };
    float phaseDeg = clamp(phaseRad * (180.0 / PI), 0.0, 180.0);
    float pos = phaseDeg * 0.1;
    int idx = clamp((int)floor(pos), 0, 17);
    float fracG = saturate(pos - (float)idx);
    return lerp(L[idx], L[idx + 1], fracG);
}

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
        // Rotate between octaves to hide the lattice.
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
    [unroll] for (int i = 0; i < 12; ++i) {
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

float cloudTexel(float2 uv, float2 dx, float2 dy) {
    float w, h;
    cloudMap.GetDimensions(w, h);
    float2 size = float2(w, h);
    float texelsPerPixel = max(length(dx * size), length(dy * size));
    if (texelsPerPixel >= 1.0) return cloudMap.SampleGrad(smooth, uv, dx, dy).r;
    float2 t = uv * size - 0.5;
    float2 f = frac(t);
    float2 base = t - f;
    float2 f2 = f * f;
    float2 f3 = f2 * f;
    float2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
    float2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
    float2 w3 = f3 / 6.0;
    float2 w2 = 1.0 - w0 - w1 - w3;
    float2 g0 = w0 + w1;
    float2 g1 = w2 + w3;
    float2 p0 = (base - 0.5 + w1 / g0) / size;
    float2 p1 = (base + 1.5 + w3 / g1) / size;
    return g0.y * (g0.x * cloudMap.SampleLevel(smooth, p0, 0).r +
                   g1.x * cloudMap.SampleLevel(smooth, float2(p1.x, p0.y), 0).r) +
           g1.y * (g0.x * cloudMap.SampleLevel(smooth, float2(p0.x, p1.y), 0).r +
                   g1.x * cloudMap.SampleLevel(smooth, p1, 0).r);
}

float backgroundCloud(float3 q, float simTime, float footprint, float2 dx, float2 dy, out float tone) {
    float qLat = asin(clamp(q.y, -1.0, 1.0));
    float qLon = atan2(q.x, q.z);
    float2 base = float2(qLon / TWO_PI + 0.5, 0.5 - qLat / PI);

    float drift = zonalWind(qLat, seasonal(dayOfYear(simTime), 15.0)) / (EARTH_RADIUS_KM * 1000.0 * max(cos(qLat), 0.2)) / TWO_PI;
    float phaseA = frac(simTime / WIND_CYCLE);
    float phaseB = frac(phaseA + 0.5);
    float weightA = 1.0 - abs(2.0 * phaseA - 1.0);
    float shiftA = drift * (phaseA - 0.5) * WIND_CYCLE;
    float shiftB = drift * (phaseB - 0.5) * WIND_CYCLE - 0.37;
    float a = cloudTexel(base - float2(shiftA, 0.0), dx, dy);
    float b = cloudTexel(base - float2(shiftB, 0.0), dx, dy);

    const float SCALE = EARTH_RADIUS_KM / 30.0;
    float detailA = detailFbm(geoVector(qLat, qLon - shiftA * TWO_PI) * SCALE, footprint * SCALE);
    float detailB = detailFbm(geoVector(qLat, qLon - shiftB * TWO_PI) * SCALE, footprint * SCALE);
    tone = lerp(detailB, detailA, weightA);

    float cover = smoothstep(0.0953, 0.4770, lerp(b, a, weightA));
    cover = saturate(cover + 3.6 * tone * cover * (1.0 - cover));
    return cover * 0.78;
}

float cloudCover(float2 uv, float footprint, float2 dx, float2 dy, out float tone, out float storms) {
    float simTime = time * TIME_SCALE;
    float lat = (0.5 - uv.y) * PI;
    float lon = (uv.x - 0.5) * TWO_PI;
    float stormTone, backgroundTone;
    float3 q = applyStorms(geoVector(lat, lon), simTime, footprint, storms, stormTone);
    float background = backgroundCloud(q, simTime, footprint, dx, dy, backgroundTone);
    tone = lerp(backgroundTone, stormTone, storms);
    return 1.0 - (1.0 - background) * (1.0 - storms);
}

static const float STORM_TOP_KM = 11.0;
static const float CLOUD_TOP_KM = 4.0;

float3 shadowSource(float3 ground, float3 sunENU, float heightKm, out float pathKm) {
    float mu = sunENU.z;
    float r = EARTH_RADIUS_KM;
    pathKm = sqrt(r * r * mu * mu + 2.0 * r * heightKm + heightKm * heightKm) - r * mu;
    float3 east = normalize(float3(ground.z, 0.0, -ground.x));
    float3 north = cross(ground, east);
    return normalize(ground * r + pathKm * (east * sunENU.x + north * sunENU.y + ground * mu));
}

float cloudShadow(float2 uv, float3 sunENU, float footprint, float2 dx, float2 dy, out float stormShadow) {
    float simTime = time * TIME_SCALE;
    float3 ground = geoVector((0.5 - uv.y) * PI, (uv.x - 0.5) * TWO_PI);

    float pathKm;
    float3 high = shadowSource(ground, sunENU, STORM_TOP_KM, pathKm);

    float blur = max(footprint, pathKm * 0.0093 / EARTH_RADIUS_KM);
    float stormTone, backgroundTone;
    float3 warped = applyStorms(high, simTime, blur, stormShadow, stormTone);

    float3 low = shadowSource(ground, sunENU, CLOUD_TOP_KM, pathKm);
    float3 lowWarped = normalize(low + (warped - high));
    float background = backgroundCloud(lowWarped, simTime, blur, dx, dy, backgroundTone);
    return 1.0 - (1.0 - background) * (1.0 - stormShadow);
}

float4 ps(V i) : SV_Target {
    float3 sun = sunDir();

    float3 normal = normalize(i.normal);
    if (i.body == 1) {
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

    float cloudTone, stormCover;
    float cover = cloudCover(i.uv, footprint, uvDx, uvDy, cloudTone, stormCover);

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
    float3 skylight = float3(0.0, 0.0, 0.0);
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
        solarTransmittance = exp(-(BETA_R * surfaceSunDepth.x +
                                   BETA_M_EXT * surfaceSunDepth.y +
                                   BETA_O * surfaceSunDepth.z));

        skylight = 0.5 * max(horizonCosine, 0.0) * exp(-(BETA_M_EXT * surfaceSunDepth.y + BETA_O * surfaceSunDepth.z))
                 * (1.0 - exp(-BETA_R * surfaceSunDepth.x));
    }
    float shadow = 0.0;
    float stormShadow = 0.0;
    [branch] if (horizonCosine > 0.0) {
        float3 sunENU = float3(dot(sun, normalize(east)), -dot(sun, normalize(south)), horizonCosine);
        shadow = cloudShadow(i.uv, sunENU, footprint, uvDx, uvDy, stormShadow);
    }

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
    float3 cloudLight = 0.004 + 2.1 * (cloudIrradiance * solarTransmittance * cloudShade + skylight) + 0.05 * cloudTwilight;
    // Forward scattering brightens clouds when the Sun sits nearly behind Earth's crescent.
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

float3 softThreshold(float3 c, float threshold, float knee) {
    float br = max(c.r, max(c.g, c.b));
    float soft = clamp(br - threshold + knee, 0.0, 2.0 * knee);
    soft = (soft * soft) / max(4.0 * knee, 1e-4);
    float contrib = max(soft, br - threshold) / max(br, 1e-4);
    return c * max(contrib, 0.0);
}

float3 extractTap(float3 s) {
    s = clamp(s, 0.0, 16.0);
    return softThreshold(s, 0.55, 0.40);
}

float4 bloomExtractPs(SkyV i) : SV_Target {
    float tw, th;
    hdrScene.GetDimensions(tw, th);
    float2 t = 1.0 / max(float2(tw, th), 1.0);
    float3 c = 0.25 * (
        extractTap(hdrScene.SampleLevel(lutSampler, i.uv + float2(-t.x, -t.y), 0).rgb) +
        extractTap(hdrScene.SampleLevel(lutSampler, i.uv + float2( t.x, -t.y), 0).rgb) +
        extractTap(hdrScene.SampleLevel(lutSampler, i.uv + float2(-t.x,  t.y), 0).rgb) +
        extractTap(hdrScene.SampleLevel(lutSampler, i.uv + float2( t.x,  t.y), 0).rgb)
    );
    return float4(c, 1.0);
}

float4 bloomDownsamplePs(SkyV i) : SV_Target {
    float tw, th;
    bloomTex.GetDimensions(tw, th);
    float2 t = 1.0 / max(float2(tw, th), 1.0);
    float3 c = 0.25 * (
        bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x, -t.y), 0).rgb +
        bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x, -t.y), 0).rgb +
        bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x,  t.y), 0).rgb +
        bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x,  t.y), 0).rgb
    );
    return float4(c, 1.0);
}

float4 bloomUpsamplePs(SkyV i) : SV_Target {
    float tw, th;
    bloomTex.GetDimensions(tw, th);
    float2 t = 1.5 / max(float2(tw, th), 1.0);
    float3 c =
          bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x, -t.y), 0).rgb * 1.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( 0.0, -t.y), 0).rgb * 2.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x, -t.y), 0).rgb * 1.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x,  0.0), 0).rgb * 2.0
        + bloomTex.SampleLevel(lutSampler, i.uv,                       0).rgb * 4.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x,  0.0), 0).rgb * 2.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x,  t.y), 0).rgb * 1.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( 0.0,  t.y), 0).rgb * 2.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x,  t.y), 0).rgb * 1.0;
    return float4(c * (1.0 / 16.0), 1.0);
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
    return l + n * sqrt(ABI_NOISE_FLOOR + ABI_NOISE_SLOPE * albedo) * SUN_E_OVER_PI;
}

float3 sunDirection() {
    return cameraPadding > 1.5 ? float3(0.0, 0.0, 1.0) : sunDir();
}

void sunPlane(float3 s, out float3 right, out float3 up) {
    up = normalize(sunAxis.xyz - s * dot(sunAxis.xyz, s));
    right = cross(up, s);
}

float3 sunTransmission(float3 ray, float pixelAngle) {
    if (cameraPadding > 1.5) return float3(1.0, 1.0, 1.0);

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
    // Twice the depth from the tangent point out to space.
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
    if (cameraPadding < 1.5 && s.z > 0.5) {
        float3 right, up;
        sunPlane(s, right, up);
        seen = float3(0.0, 0.0, 0.0);
        [loop] for (int k = 0; k < 32; ++k) {
            float r = sqrt((k + 0.5) / 32.0) * SUN_RADIUS_RAD;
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
    light += SUN_CENTRE_RADIANCE * profile * streamers * float3(0.95, 0.97, 1.0);
    return light;
}

float3 sunLight(float2 pixelPos, float3 seen) {
    float3 s = sunDirection();
    float3 right, up;
    sunPlane(s, right, up);
    bool sunView = cameraPadding > 1.5;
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
        q = float2(dot(ray, right), dot(ray, up)) / (facing * SUN_RADIUS_RAD);
        pixel = 2.0 * GOES_TAN_HALF_FOV / (cameraZoom * resolution.y * SUN_RADIUS_RAD);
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
        light += direct * sunTransmission(ray, pixel * SUN_RADIUS_RAD);
    }

    float angle = r * SUN_RADIUS_RAD;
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
    float hdrStrength = (cameraPadding > 0.5) ? 0.09 : 0.03;
    hdr += gleam * gleamTint * hdrStrength;
    hdr += sunLight(i.pos.xy, i.sunSeen.rgb);
    hdr *= exposure;
    float peak = (isHdr > 0.5) ? hdrPeakRatio : (1.0 / 0.983729);
    float3 mapped = ACESFittedPeak(hdr, peak);    
    float veilStrength = (cameraPadding > 0.5) ? 0.03 : 0.008;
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
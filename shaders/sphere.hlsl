#include "include/interstage.hlsli"
#include "include/ellipsoid.hlsli"
#include "include/aurora_common.hlsli"

static const uint SLICES = 96, STACKS = 48;
static const float Z_NEAR = 1.0;
static const float Z_FAR = 145.0 + CAMERA_DIST;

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

V moonVs(uint id : SV_VertexID) {
    return vs(id + SLICES * STACKS * 6);
}

#include "include/constants.hlsli"

static const float SUN_V = -26.74;
static const float PSF_SIGMA = 0.6;          // pixels of a 720-line frame
static const float GLARE = 1.0e-3;           // lens scatter
static const float GLARE_CORE_RAD = 0.002;
static const float HALO_CUTOFF = 1.0e-3;
static const float MAX_SPRITE_PIXELS = 96.0;

struct StarIn {
    float3 direction : DIRECTION;
    float magnitude  : MAGNITUDE;
    float4 color     : COLOR;
};

struct StarV {
    float4 pos : SV_Position;
    float2 offset : TEXCOORD;                // pixels from star
    nointerpolation float3 flux : FLUX;
    nointerpolation float radius : RADIUS;   // sprite half size in px
};

float pictureScale() {
    return max(resolution.y / 720.0, 1.0);
}

float pixelAngle() {
    return 2.0 * GOES_TAN_HALF_FOV / (cameraZoom * resolution.y);
}

StarV starVs(StarIn star, uint id : SV_VertexID) {
    static const float2 CORNERS[6] = {
        float2(-1, -1), float2(-1, 1), float2(1, -1), float2(1, -1), float2(-1, 1), float2(1, 1)
    };
    float3 v = float3(dot(star.direction, skyRight.xyz), dot(star.direction, skyUp.xyz),
                      dot(star.direction, skyForward.xyz));

    float irradiance = SUN_E_OVER_PI * PI * pow(10.0, -0.4 * (star.magnitude - SUN_V));
    float3 tint = star.color.rgb / dot(star.color.rgb, float3(0.2126, 0.7152, 0.0722));

    float halo = sqrt(max(GLARE * irradiance * exposure / HALO_CUTOFF - GLARE_CORE_RAD * GLARE_CORE_RAD, 0.0));

    StarV o;
    o.radius = clamp(halo / pixelAngle(), 2.5 * pictureScale(), MAX_SPRITE_PIXELS * pictureScale());
    o.offset = CORNERS[id] * o.radius;
    o.flux = irradiance * tint;

    float tanHalfFov = GOES_TAN_HALF_FOV / cameraZoom;
    float2 ndc = float2(v.x * resolution.y / resolution.x, v.y) / (max(v.z, 1e-3) * tanHalfFov);
    ndc += o.offset * float2(2.0, 2.0) / resolution;
    o.pos = v.z > 0.5 ? float4(ndc, 0.5, 1.0) : float4(0.0, 0.0, -1.0, 1.0); 
    return o;
}

float4 starPs(StarV i) : SV_Target {
    float r2 = dot(i.offset, i.offset);
    float pixel = 2.0 * GOES_TAN_HALF_FOV / (resolution.y / pictureScale());
    float sigma = PSF_SIGMA * pictureScale();
    float core = exp(-r2 / (2.0 * sigma * sigma)) / (TWO_PI * PSF_SIGMA * PSF_SIGMA * pixel * pixel);

    float angle2 = r2 * pixelAngle() * pixelAngle();
    float edge2 = i.radius * i.radius * pixelAngle() * pixelAngle();
    float c2 = GLARE_CORE_RAD * GLARE_CORE_RAD;
    float halo = GLARE * max(1.0 / (angle2 + c2) - 1.0 / (edge2 + c2), 0.0);

    return float4(i.flux * (core + halo), 0.0);
}

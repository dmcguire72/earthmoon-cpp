#include "include/constants.hlsli"
#include "include/interstage.hlsli"

Texture2D skyMap : register(t8);

cbuffer Sky : register(b1) {
    float milkyWayRadiance;
};

static const float3x3 EQUATORIAL_TO_GALACTIC = {
    { -0.0548755604, -0.8734370902, -0.4838350155 },
    {  0.4941094279, -0.4448296300,  0.7469822445 },
    { -0.8676661490, -0.1980763734,  0.4559837762 }
};

float3 skyDir(float2 uv) {
    float aspect = resolution.x / max(resolution.y, 1.0);
    float2 screen = float2((uv.x - 0.5) * aspect, 0.5 - uv.y) * (2.0 * GOES_TAN_HALF_FOV / cameraZoom);
    float3 ray = normalize(float3(screen, 1.0));
    return ray.x * skyRight.xyz + ray.y * skyUp.xyz + ray.z * skyForward.xyz;
}

float4 skyPs(SkyV i) : SV_Target {
    float3 d = skyDir(i.uv);
    float3 equatorial = float3(-d.z, d.x, d.y);
    float3 g = mul(EQUATORIAL_TO_GALACTIC, equatorial);

    float2 skyUv = float2(0.5 - atan2(g.y, g.x) / TWO_PI,
                          acos(clamp(g.z, -1.0, 1.0)) / PI);
    float3 color = skyMap.SampleLevel(smooth, skyUv, 0.0).rgb;
    return float4(color * milkyWayRadiance, 1.0);
}
#include "include/fullscreen.hlsli"

#ifndef INTERSTAGE_HLSLI
#define INTERSTAGE_HLSLI

struct V {
    float4 pos : SV_Position;
    float3 normal : NORMAL;
    float2 uv : TEXCOORD;
    float3 worldPos : TEXCOORD1;
    nointerpolation uint body : BODY;   // 0 = Earth, 1 = Moon, 2 = atmosphere
};

struct SkyV {
    float4 pos : SV_Position;
    float2 uv : TEXCOORD;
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

#endif

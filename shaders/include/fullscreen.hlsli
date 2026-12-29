#ifndef FULLSCREEN_HLSLI
#define FULLSCREEN_HLSLI

#include "interstage.hlsli"

SkyV skyVs(uint id : SV_VertexID) {
    float2 p = float2((id << 1) & 2, id & 2);
    SkyV o;
    o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0.999, 1);
    o.uv = p;
    return o;
}

#endif

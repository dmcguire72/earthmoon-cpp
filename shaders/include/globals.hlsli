#ifndef GLOBALS_HLSLI
#define GLOBALS_HLSLI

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
    float cameraPadding;   // body index: 0 Earth, 1 Moon, 2 Sun, 3 Mercury, 4 Venus, 5 Mars, 6 Jupiter, 7 Saturn, 8 Uranus, 9 Neptune
    float4 camRight, camUp, camForward, camCenter;
    float4 skyRight, skyUp, skyForward;
    float4 moonState;
    float4 sunE0, sunAxis, sunE90; // body-fixed frame of the Sun, or of the planet on show, sunE0.w = Mars's season Ls or Jupiter's red spot longitude
    float4 planetSun;               // direction to the Sun, w = its angular radius
    float4 moonE0, moonAxis, moonE90; // body-fixed frame of the Moon
    float4 earthToSun;             // to the Sun from the Earth, w = angular radius
};

SamplerState smooth : register(s0);
SamplerState lutSampler : register(s1);
#define PLANET_CENTER (camCenter.xyz)

bool isSunView()    { return cameraPadding > 1.5 && cameraPadding < 2.5; }
bool isPlanetView() { return cameraPadding > 2.5; }

#endif

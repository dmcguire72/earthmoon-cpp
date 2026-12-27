#pragma once

#include <webgpu/webgpu_cpp.h>

struct WebGPUWindow {
    wgpu::Instance instance;
    wgpu::Adapter adapter;
    wgpu::Device device;
    const char* canvasSelector = "#canvas";
    bool hdr = false;
};

enum ImageSlot {
    kEarthDay, kMoon, kEarthNight, kEarthWater, kEarthClouds, kEarthNormal,
    kMoonNormal, kSky, kImageCount
};

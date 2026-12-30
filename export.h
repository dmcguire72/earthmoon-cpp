#pragma once

#include <filesystem>
#include <string>

#include "renderer.h"

struct ExportOptions {
    std::filesystem::path output;  // .png, .jxr, .avif (still) or .mp4, .mkv, .mov (video)
    std::filesystem::path ffmpeg;
    bool hdr = false;
    int body = 0;
    bool aim = false;              // center on lat, lon
    double latitude = 0.0, longitude = 0.0;
    double zoom = 1.0;
    double ev = 0.0;
    double duration = 10.0;        // video seconds
    double fps = 30.0;
    double speed = 5760.0;         // simulated seconds per video second
};

void RunExport(RendererConfig config, const ExportOptions& options);

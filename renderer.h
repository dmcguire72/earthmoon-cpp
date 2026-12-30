#pragma once

#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <memory>
#include <string>

struct RendererConfig {
    std::uint32_t width = 1920, height = 1080;
    std::filesystem::path rootDir;
    std::string textureSet = "2k";
    double paperWhite = 203.0;
    double peakNits = 0.0;
    bool satelliteView = true; // GOES-19 emulation
    std::string mapApiKey;     // empty = no close-up imagery
    std::function<bool(std::size_t done, std::size_t total, const char* status)> onLoading;
};

struct FrameState {
    float time = 0.0f;
    float exposure = 1.0f;
    float cameraYaw = 0.0f;
    float cameraPitch = 0.0f;
    float zoom = 1.0f;        // 1 = full disk
    int body = 0;             // 0 = Earth, 1 = Moon, 2 = Sun, 3 = Mercury, 4 = Venus
    bool holdEarth = false;   // follow the Moon so Earth stays in frame
    float anchorTime = 0.0f;  // when the Moon view was opened
};

struct LoadCancelled {};

class Renderer {
public:
    virtual ~Renderer() = default;
    virtual void Render(const FrameState& frame) = 0;
};

std::unique_ptr<Renderer> D3D11RendererFactory(void* nativeWindow, const RendererConfig& config);
std::unique_ptr<Renderer> WebGPURendererFactory(void* nativeWindow, const RendererConfig& config);

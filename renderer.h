#pragma once

#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <memory>
#include <string>
#include <vector>

struct RendererConfig {
    std::uint32_t width = 1280, height = 720;
    std::filesystem::path rootDir;
    std::string textureSet = "2k";
    double paperWhite = 203.0;
    double peakNits = 0.0;
    bool satelliteView = true; // GOES-19 emulation
    std::string mapApiKey;     // empty = no close-up imagery
    std::function<bool(std::size_t done, std::size_t total, const char* status)> onLoading;
    bool offscreen = false;    // no window
    bool offscreenHdr = false; // offscreen frames should be scRGB half floats
};

struct FrameState {
    float time = 0.0f;
    float exposure = 1.0f;
    float cameraYaw = 0.0f;
    float cameraPitch = 0.0f;
    float zoom = 1.0f;        // 1 = full disk
    int body = 0;             // 0 = Earth, 1 = Moon, 2 = Sun, 3 = Mercury, 4 = Venus, 5 = Mars, 6 = Jupiter, 7 = Saturn, 8 = Uranus, 9 = Neptune
    bool holdEarth = false;   // follow the Moon so Earth stays in frame
    float anchorTime = 0.0f;  // when the Moon view was opened
    float animation = -1.0f;  // seconds driving aurora and sensor noise
};

struct LoadCancelled {};

class Renderer {
public:
    virtual ~Renderer() = default;
    virtual void Render(const FrameState& frame) = 0;
    virtual bool Busy() const { return false; }
    virtual void ReadFrame(std::vector<std::uint8_t>& /*pixels*/) {}
};

std::unique_ptr<Renderer> D3D11RendererFactory(void* nativeWindow, const RendererConfig& config);
std::unique_ptr<Renderer> WebGPURendererFactory(void* nativeWindow, const RendererConfig& config);

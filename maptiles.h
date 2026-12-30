#pragma once
#include <d3d11.h>
#include <filesystem>
#include <memory>
#include "renderer.h"

class MapOverlay {
public:
    MapOverlay(ID3D11Device* device, std::string apiKey, const std::filesystem::path& logoFile);
    ~MapOverlay();
    void Draw(ID3D11DeviceContext* context, ID3D11RenderTargetView* target, const FrameState& frame,
              float width, float height, float scRgbScale, bool encodeSrgb);
    bool Busy() const; // are tiles still being downloaded?
private:
    struct Impl;
    std::unique_ptr<Impl> impl;
};

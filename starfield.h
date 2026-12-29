#pragma once

#include <d3d11.h>
#include <wrl/client.h>

#include <cstdint>
#include <filesystem>
#include <vector>

#include "camera.h"

class StarField {
public:
    StarField(ID3D11Device* device, const std::filesystem::path& file,
              ID3DBlob* vertexCode, ID3DBlob* pixelCode);

    void Draw(ID3D11DeviceContext* context, const Camera& camera, const FrameState& frame,
              float width, float height);

    float MilkyWayRadiance() const { return milkyWayRadiance; }

private:
    struct Cell {
        float centre[3];
        float radius;
        std::uint32_t first, count;
    };
    std::vector<Cell> cells;
    std::vector<float> magnitudes;
    float milkyWayRadiance = 0.0f;
    Microsoft::WRL::ComPtr<ID3D11Buffer> instances;
    Microsoft::WRL::ComPtr<ID3D11InputLayout> layout;
    Microsoft::WRL::ComPtr<ID3D11VertexShader> vs;
    Microsoft::WRL::ComPtr<ID3D11PixelShader> ps;
    Microsoft::WRL::ComPtr<ID3D11BlendState> additive;
    Microsoft::WRL::ComPtr<ID3D11DepthStencilState> noDepth;
};

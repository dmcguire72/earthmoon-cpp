#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "starfield.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <string>

namespace {

struct Header {
    char magic[4];
    std::uint32_t version, stars, cells;
    float milkyWayRadiance;
};

struct Star {
    float direction[3];
    float magnitude;
    std::uint8_t rgba[4];
};
static_assert(sizeof(Header) == 20 && sizeof(Star) == 20);

constexpr double kTanHalfFov = 0.153050;
constexpr double kSunV = -26.74, kSunIrradiance = 2.2 * camera::kPi;
constexpr double kPsfSigma = 0.6;
constexpr double kFaintest = 5e-4;
constexpr double kMaxSpritePixels = 96.0;

void Check(HRESULT hr, const char* what) {
    if (FAILED(hr)) throw std::runtime_error(std::string(what) + " failed for the star field.");
}

}  // namespace

StarField::StarField(ID3D11Device* device, const std::filesystem::path& file,
                     ID3DBlob* vertexCode, ID3DBlob* pixelCode) {
    static_assert(sizeof(Cell) == 24);
    const std::string name = file.u8string();
    std::ifstream in(file, std::ios::binary);
    if (!in) throw std::runtime_error("missing asset: " + name);
    Header header{};
    in.read(reinterpret_cast<char*>(&header), sizeof header);
    if (!in || std::memcmp(header.magic, "STAR", 4) != 0 || header.version != 1 ||
        header.stars == 0 || header.stars > 20000000 || header.cells == 0 || header.cells > 100000)
        throw std::runtime_error("unreadable star catalog, delete it and rebuild: " + name);
    cells.resize(header.cells);
    std::vector<Star> stars(header.stars);
    in.read(reinterpret_cast<char*>(cells.data()), cells.size() * sizeof(Cell));
    in.read(reinterpret_cast<char*>(stars.data()), stars.size() * sizeof(Star));
    if (!in) throw std::runtime_error("truncated star catalog, delete it and rebuild: " + name);
    for (const Cell& cell : cells)
        if (cell.first > header.stars || cell.count > header.stars - cell.first)
            throw std::runtime_error("corrupt star catalog, delete it and rebuild: " + name);
    milkyWayRadiance = header.milkyWayRadiance;
    magnitudes.reserve(stars.size());
    for (const Star& star : stars) magnitudes.push_back(star.magnitude);

    D3D11_BUFFER_DESC bd{};
    bd.ByteWidth = static_cast<UINT>(stars.size() * sizeof(Star));
    bd.Usage = D3D11_USAGE_IMMUTABLE;
    bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
    const D3D11_SUBRESOURCE_DATA data{stars.data(), 0, 0};
    Check(device->CreateBuffer(&bd, &data, &instances), "CreateBuffer");

    const D3D11_INPUT_ELEMENT_DESC elements[] = {
        {"DIRECTION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D11_INPUT_PER_INSTANCE_DATA, 1},
        {"MAGNITUDE", 0, DXGI_FORMAT_R32_FLOAT, 0, 12, D3D11_INPUT_PER_INSTANCE_DATA, 1},
        {"COLOR", 0, DXGI_FORMAT_R8G8B8A8_UNORM, 0, 16, D3D11_INPUT_PER_INSTANCE_DATA, 1}};
    Check(device->CreateInputLayout(elements, 3, vertexCode->GetBufferPointer(),
                                    vertexCode->GetBufferSize(), &layout), "CreateInputLayout");
    Check(device->CreateVertexShader(vertexCode->GetBufferPointer(), vertexCode->GetBufferSize(),
                                     nullptr, &vs), "CreateVertexShader");
    Check(device->CreatePixelShader(pixelCode->GetBufferPointer(), pixelCode->GetBufferSize(),
                                    nullptr, &ps), "CreatePixelShader");

    D3D11_BLEND_DESC blend{};
    auto& target = blend.RenderTarget[0];
    target.BlendEnable = TRUE;
    target.SrcBlend = target.DestBlend = D3D11_BLEND_ONE;
    target.SrcBlendAlpha = D3D11_BLEND_ZERO;
    target.DestBlendAlpha = D3D11_BLEND_ONE;
    target.BlendOp = target.BlendOpAlpha = D3D11_BLEND_OP_ADD;
    target.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    Check(device->CreateBlendState(&blend, &additive), "CreateBlendState");

    D3D11_DEPTH_STENCIL_DESC depth{};
    depth.DepthEnable = FALSE;
    Check(device->CreateDepthStencilState(&depth, &noDepth), "CreateDepthStencilState");
}

void StarField::Draw(ID3D11DeviceContext* context, const Camera& cam, const FrameState& frame,
                     float width, float height) {
    const double pixel = 2.0 * kTanHalfFov / std::min<double>(height, 720.0);
    const double peakAtZero = kSunIrradiance * std::pow(10.0, 0.4 * kSunV) /
                              (pixel * pixel * 2.0 * camera::kPi * kPsfSigma * kPsfSigma);
    const float limit = static_cast<float>(
        2.5 * std::log10(peakAtZero * std::max(1e-12f, frame.exposure) / kFaintest));

    const double tanHalf = kTanHalfFov / frame.zoom;
    const double corner = std::atan(tanHalf * std::hypot(width / height, 1.0));
    const double margin = std::atan(tanHalf * 2.0 * kMaxSpritePixels / std::min<double>(height, 720.0));

    const UINT stride = sizeof(Star), offset = 0;
    context->IASetInputLayout(layout.Get());
    context->IASetVertexBuffers(0, 1, instances.GetAddressOf(), &stride, &offset);
    context->VSSetShader(vs.Get(), nullptr, 0);
    context->PSSetShader(ps.Get(), nullptr, 0);
    context->OMSetBlendState(additive.Get(), nullptr, 0xffffffff);
    context->OMSetDepthStencilState(noDepth.Get(), 0);

    for (const Cell& cell : cells) {
        const double facing = cell.centre[0] * cam.skyForward.x + cell.centre[1] * cam.skyForward.y +
                              cell.centre[2] * cam.skyForward.z;
        if (std::acos(std::clamp(facing, -1.0, 1.0)) > corner + margin + cell.radius) continue;
        const auto first = magnitudes.begin() + cell.first;
        const auto count = static_cast<UINT>(std::lower_bound(first, first + cell.count, limit) - first);
        if (count) context->DrawInstanced(6, count, 0, cell.first);
    }

    context->OMSetBlendState(nullptr, nullptr, 0xffffffff);
    context->OMSetDepthStencilState(nullptr, 0);
    context->IASetInputLayout(nullptr);
}

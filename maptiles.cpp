#define NOMINMAX
#include "maptiles.h"
#include <cpr/cpr.h>
#include <d3dcompiler.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <deque>
#include <map>
#include <mutex>
#include <set>
#include <stdexcept>
#include <thread>
#include <tuple>
#include <vector>
using Microsoft::WRL::ComPtr;

namespace {
constexpr int kTile = 256, kCols = 10, kRows = 8;
constexpr float kPi = 3.14159265f, kLonOffset = 75.2f * kPi / 180.0f;
using Key = std::tuple<int, int, int>;
using Pixels = std::vector<unsigned char>;

struct Constants {
    float resolution[2], tanHalfFov, fade;
    float yaw, pitch, scale, srgb;
    float origin[2], count, pad;
    float logo[2], pad2[2];
};

const char* kShader = R"(
cbuffer C : register(b0) { float2 res; float tanHalf, fade; float yaw, pitch, scale, srgb; float2 origin; float count, pad; float2 logoSize, pad2; };
Texture2D tiles : register(t0); Texture2D label : register(t1); Texture2D logo : register(t2); SamplerState smp : register(s0);
float4 vs(uint id : SV_VertexID) : SV_Position { return float4(float2((id << 1) & 2, id & 2) * float2(2,-2) + float2(-1,1), 0, 1); }
float3 toLocal(float3 v) {
    float s, c; sincos(pitch, s, c); v = float3(v.x, c*v.y + s*v.z, c*v.z - s*v.y);
    sincos(yaw, s, c); return float3(c*v.x - s*v.z, v.y, c*v.z + s*v.x);
}
float4 ps(float4 pos : SV_Position) : SV_Target {
    float2 ndc = pos.xy / res * float2(2,-2) + float2(-1,1);
    float3 ray = normalize(float3(ndc.x * res.x / res.y * tanHalf, ndc.y * tanHalf, 1));
    float3 radii = float3(6378.137, 6356.752, 6378.137) / 4900.769;
    float3 o = toLocal(float3(0, 0, -8.6035)), d = toLocal(ray);
    float3 so = o / radii, sd = d / radii;
    float a = dot(sd, sd), b = dot(so, sd), h = b*b - a*(dot(so, so) - 1);
    if (h < 0) discard;
    float3 p = o + d * ((-b - sqrt(h)) / a);
    float3 n = p / (radii * radii);
    float lon = atan2(n.x, -n.z) - 75.2 * 3.14159265 / 180, lat = atan2(n.y, length(n.xz));
    float t = tan(lat);
    float2 merc = float2(frac(lon / 6.2831853 + 0.5), 0.5 - log(t + sqrt(t*t + 1)) / 6.2831853) * count;
    float2 rel = merc - origin;
    rel.x -= floor(rel.x / count) * count;
    float2 uv = rel / float2(10, 8);
    float4 c = tiles.SampleLevel(smp, uv, 0);
    c.a = (any(uv < 0) || any(uv > 1)) ? 0 : c.a * fade;
    // attribution
    float2 l = pos.xy - (res - float2(420, 24));
    if (all(l >= 0) && c.a > 0) { float ink = label.Load(int3(l, 0)).r; c.rgb = lerp(c.rgb * 0.35, 0.8, ink); }
    // logo
    float2 g = pos.xy - float2(10, res.y - 10 - logoSize.y);
    if (all(g >= 0) && all(g < logoSize)) {
        float4 mark = logo.Load(int3(g, 0));
        float m = mark.a * fade, alpha = m + c.a * (1 - m);
        c = float4((mark.rgb * m + c.rgb * c.a * (1 - m)) / max(alpha, 1e-5), alpha);
    }
    if (srgb > 0.5) c.rgb = c.rgb <= 0.0031308 ? c.rgb * 12.92 : 1.055 * pow(c.rgb, 1/2.4) - 0.055;
    else c.rgb *= scale;
    return c;
})";

void Check(HRESULT hr) { if (FAILED(hr)) throw std::runtime_error("map overlay: Direct3D call failed."); }

Pixels Decode(IWICImagingFactory* wic, const std::string& bytes) {
    ComPtr<IWICStream> stream; ComPtr<IWICBitmapDecoder> decoder;
    ComPtr<IWICBitmapFrameDecode> frame; ComPtr<IWICFormatConverter> rgba;
    Pixels out(kTile * kTile * 4);
    if (!wic || FAILED(wic->CreateStream(&stream)) ||
        FAILED(stream->InitializeFromMemory(reinterpret_cast<BYTE*>(const_cast<char*>(bytes.data())), DWORD(bytes.size()))) ||
        FAILED(wic->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder)) ||
        FAILED(decoder->GetFrame(0, &frame)) || FAILED(wic->CreateFormatConverter(&rgba)) ||
        FAILED(rgba->Initialize(frame.Get(), GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom)) ||
        FAILED(rgba->CopyPixels(nullptr, kTile * 4, UINT(out.size()), out.data()))) return {};
    return out;
}

Pixels LoadLogo(const std::filesystem::path& file, UINT& w, UINT& h) {
    ComPtr<IWICImagingFactory> wic; ComPtr<IWICBitmapDecoder> decoder; ComPtr<IWICBitmapFrameDecode> frame;
    ComPtr<IWICBitmapScaler> scaler; ComPtr<IWICFormatConverter> rgba;
    UINT sw = 0, sh = 0;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic))) ||
        FAILED(wic->CreateDecoderFromFilename(file.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnDemand, &decoder)) ||
        FAILED(decoder->GetFrame(0, &frame)) || FAILED(frame->GetSize(&sw, &sh)) || !sw || !sh) return {};
    const float fit = std::min(140.0f / sw, 36.0f / sh);
    w = std::max(1u, UINT(sw * fit)); h = std::max(1u, UINT(sh * fit));
    Pixels out(w * h * 4);
    if (FAILED(wic->CreateBitmapScaler(&scaler)) ||
        FAILED(scaler->Initialize(frame.Get(), w, h, WICBitmapInterpolationModeFant)) ||
        FAILED(wic->CreateFormatConverter(&rgba)) ||
        FAILED(rgba->Initialize(scaler.Get(), GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom)) ||
        FAILED(rgba->CopyPixels(nullptr, w * 4, UINT(out.size()), out.data()))) return {};
    return out;
}

Pixels Label() {
    BITMAPINFO bi{};
    bi.bmiHeader = {sizeof(BITMAPINFOHEADER), 420, -24, 1, 32, BI_RGB};
    void* bits = nullptr;
    HDC dc = CreateCompatibleDC(nullptr);
    HBITMAP bmp = CreateDIBSection(dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    HGDIOBJ old = SelectObject(dc, bmp);
    SetBkMode(dc, TRANSPARENT); SetTextColor(dc, RGB(255, 255, 255));
    const wchar_t* text = L"\u00A9 MapTiler  \u00A9 OpenStreetMap contributors";
    TextOutW(dc, 8, 4, text, int(std::wcslen(text)));
    GdiFlush();
    Pixels out(static_cast<unsigned char*>(bits), static_cast<unsigned char*>(bits) + 420 * 24 * 4);
    SelectObject(dc, old); DeleteObject(bmp); DeleteDC(dc);
    return out;
}
}  // namespace

struct MapOverlay::Impl {
    std::string key;
    ComPtr<ID3D11VertexShader> vs; ComPtr<ID3D11PixelShader> ps;
    ComPtr<ID3D11Buffer> cb; ComPtr<ID3D11SamplerState> sampler; ComPtr<ID3D11BlendState> blend;
    ComPtr<ID3D11Texture2D> atlas, label, logo;
    ComPtr<ID3D11ShaderResourceView> logoView;
    UINT logoWidth = 0, logoHeight = 0;
    ComPtr<ID3D11ShaderResourceView> atlasView, labelView;
    Key patch{-1, 0, 0};
    std::set<Key> shown;

    std::mutex mutex; std::condition_variable wake;
    std::deque<Key> queue; std::set<Key> busy; std::map<Key, Pixels> cache;
    std::atomic<bool> quit{false}, dead{false}, reported{false}, received{false};
    std::vector<std::thread> workers;

    void Work() {
        const bool com = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
        {
            ComPtr<IWICImagingFactory> wic;
            CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic));
            for (;;) {
                Key k;
                {
                    std::unique_lock lock(mutex);
                    wake.wait(lock, [&] { return quit || !queue.empty(); });
                    if (quit) break;
                    k = queue.front(); queue.pop_front();
                    if (cache.count(k) || !busy.insert(k).second) continue;
                }
                const auto [z, x, y] = k;
                const cpr::Response r = cpr::Get(
                    cpr::Url{"https://api.maptiler.com/maps/satellite/256/" + std::to_string(z) + "/" +
                             std::to_string(x) + "/" + std::to_string(y) + ".jpg"},
                    cpr::Parameters{{"key", key}}, cpr::Timeout{8000});
                Pixels pixels = r.status_code == 200 ? Decode(wic.Get(), r.text) : Pixels{};
                if ((r.status_code == 401 || r.status_code == 403 || r.status_code == 429) && !dead.exchange(true))
                    std::fprintf(stderr, "map imagery off: HTTP %ld (check the API key and quota).\n", r.status_code);
                if (!pixels.empty()) {
                    if (!received.exchange(true)) std::fprintf(stderr, "map imagery: first tile received.\n");
                } else if (!reported.exchange(true)) {
                    std::fprintf(stderr, "map imagery: tile failed, HTTP %ld, %s\n", r.status_code,
                                 r.status_code == 200 ? "image could not be decoded" : r.error.message.c_str());
                }
                std::lock_guard lock(mutex);
                busy.erase(k);
                if (cache.size() > 500) cache.clear();
                if (!pixels.empty()) cache[k] = std::move(pixels);
            }
        }
        if (com) CoUninitialize();
    }
};

MapOverlay::MapOverlay(ID3D11Device* device, std::string apiKey, const std::filesystem::path& logoFile) : impl(std::make_unique<Impl>()) {
    Impl& m = *impl;
    m.key = std::move(apiKey);
    auto compile = [](const char* entry, const char* target) {
        ComPtr<ID3DBlob> code, errors;
        if (FAILED(D3DCompile(kShader, std::strlen(kShader), nullptr, nullptr, nullptr, entry, target, 0, 0, &code, &errors)))
            throw std::runtime_error(errors ? static_cast<const char*>(errors->GetBufferPointer()) : "map shader failed.");
        return code;
    };
    auto v = compile("vs", "vs_5_0"), p = compile("ps", "ps_5_0");
    Check(device->CreateVertexShader(v->GetBufferPointer(), v->GetBufferSize(), nullptr, &m.vs));
    Check(device->CreatePixelShader(p->GetBufferPointer(), p->GetBufferSize(), nullptr, &m.ps));
    D3D11_BUFFER_DESC bd{sizeof(Constants), D3D11_USAGE_DEFAULT, D3D11_BIND_CONSTANT_BUFFER};
    Check(device->CreateBuffer(&bd, nullptr, &m.cb));
    D3D11_SAMPLER_DESC sd{};
    sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    Check(device->CreateSamplerState(&sd, &m.sampler));
    D3D11_BLEND_DESC bl{};
    bl.RenderTarget[0] = {TRUE, D3D11_BLEND_SRC_ALPHA, D3D11_BLEND_INV_SRC_ALPHA, D3D11_BLEND_OP_ADD,
                          D3D11_BLEND_ZERO, D3D11_BLEND_ONE, D3D11_BLEND_OP_ADD, D3D11_COLOR_WRITE_ENABLE_ALL};
    Check(device->CreateBlendState(&bl, &m.blend));
    D3D11_TEXTURE2D_DESC td{kCols * kTile, kRows * kTile, 1, 1, DXGI_FORMAT_R8G8B8A8_UNORM_SRGB, {1, 0},
                            D3D11_USAGE_DEFAULT, D3D11_BIND_SHADER_RESOURCE};
    Check(device->CreateTexture2D(&td, nullptr, &m.atlas));
    Check(device->CreateShaderResourceView(m.atlas.Get(), nullptr, &m.atlasView));
    const Pixels text = Label();
    td.Width = 420; td.Height = 24; td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    D3D11_SUBRESOURCE_DATA data{text.data(), 420 * 4};
    Check(device->CreateTexture2D(&td, &data, &m.label));
    Check(device->CreateShaderResourceView(m.label.Get(), nullptr, &m.labelView));
    const Pixels mark = LoadLogo(logoFile, m.logoWidth, m.logoHeight);
    if (mark.empty()) {
        std::fprintf(stderr, "map imagery off: assets/maptiler_logo.png is missing or unreadable.\n");
        m.dead = true;
        return;
    }
    td.Width = m.logoWidth; td.Height = m.logoHeight; td.Format = DXGI_FORMAT_R8G8B8A8_UNORM_SRGB;
    data = {mark.data(), m.logoWidth * 4, 0};
    Check(device->CreateTexture2D(&td, &data, &m.logo));
    Check(device->CreateShaderResourceView(m.logo.Get(), nullptr, &m.logoView));
    for (int i = 0; i < 4; ++i) m.workers.emplace_back([&m] { m.Work(); });
}

MapOverlay::~MapOverlay() {
    { std::lock_guard lock(impl->mutex); impl->quit = true; }
    impl->wake.notify_all();
    for (auto& t : impl->workers) t.join();
}

bool MapOverlay::Busy() const {
    std::lock_guard lock(impl->mutex);
    return !impl->dead && (!impl->queue.empty() || !impl->busy.empty());
}

void MapOverlay::Draw(ID3D11DeviceContext* context, ID3D11RenderTargetView* target, const FrameState& frame,
                      float width, float height, float scRgbScale, bool encodeSrgb) {
    Impl& m = *impl;

    float fade = std::clamp(std::log(frame.zoom / 5.0f) / std::log(9.0f / 5.0f), 0.0f, 1.0f);
    fade = fade * fade * (3.0f - 2.0f * fade);
    if (m.dead || fade <= 0.0f) return;

    constexpr double kPiD = 3.14159265358979323846;
    constexpr double kLonOffsetD = 75.2 * kPiD / 180.0;
    constexpr double kA2OverB2 = (6378.137 * 6378.137) / (6356.752 * 6356.752);

    const double latC = -double(frame.cameraPitch);
    const double lat = std::clamp(std::atan(kA2OverB2 * std::tan(latC)), -1.48, 1.48);
    const double covered = std::min({double(height), 720.0, 1280.0 * height / width});
    const double kmPerPixel = 2.0 * 35790.0 * 0.15305 / frame.zoom / covered;
    const int z = std::clamp(int(std::floor(std::log2(156.543 * std::cos(lat) / kmPerPixel))), 4, 18);
    const int n = 1 << z;
    double u = (double(frame.cameraYaw) - kLonOffsetD) / (2.0 * kPiD) + 0.5;
    u -= std::floor(u);
    const double v = 0.5 - std::asinh(std::tan(lat)) / (2.0 * kPiD);
    const int cx = int(std::floor(u * n)), cy = int(std::floor(v * n));
    const int x0 = cx - kCols / 2, y0 = cy - kRows / 2;

    auto upload = [&](int col, int row, const Pixels& pixels) {
        const D3D11_BOX box{UINT(col * kTile), UINT(row * kTile), 0, UINT((col + 1) * kTile), UINT((row + 1) * kTile), 1};
        context->UpdateSubresource(m.atlas.Get(), 0, &box, pixels.data(), kTile * 4, 0);
    };
    {
        std::lock_guard lock(m.mutex);
        const bool moved = m.patch != Key{z, x0, y0};
        if (moved) { m.patch = {z, x0, y0}; m.shown.clear(); m.queue.clear(); }
        for (int row = 0; row < kRows; ++row) for (int col = 0; col < kCols; ++col) {
            const Key k{z, ((x0 + col) % n + n) % n, y0 + row};
            const bool inside = y0 + row >= 0 && y0 + row < n;
            const Key slot{0, col, row};
            const auto found = m.cache.find(k);
            if (found != m.cache.end()) {
                if (m.shown.insert(slot).second) upload(col, row, found->second);
                continue;
            }
            if (inside && !m.busy.count(k) && moved) m.queue.push_back(k);
            if (!moved) continue;
            Pixels fill(kTile * kTile * 4, 0);
            for (int up = 1; inside && up <= 4 && z - up >= 0; ++up) {
                const auto parent = m.cache.find({z - up, std::get<1>(k) >> up, (y0 + row) >> up});
                if (parent == m.cache.end()) continue;
                const int size = kTile >> up, mask = (1 << up) - 1;
                const int px = (std::get<1>(k) & mask) * size, py = ((y0 + row) & mask) * size;
                for (int j = 0; j < kTile; ++j) for (int i = 0; i < kTile; ++i)
                    std::copy_n(&parent->second[((py + (j >> up)) * kTile + px + (i >> up)) * 4], 4, &fill[(j * kTile + i) * 4]);
                break;
            }
            upload(col, row, fill);
        }
    }
    m.wake.notify_all();

    const Constants c{{width, height}, 0.15305f / frame.zoom, fade,
                      frame.cameraYaw, frame.cameraPitch, scRgbScale, encodeSrgb ? 1.0f : 0.0f,
                      {float(x0), float(y0)}, float(n), 0, {float(m.logoWidth), float(m.logoHeight)}, {0, 0}};
    context->UpdateSubresource(m.cb.Get(), 0, nullptr, &c, 0, 0);

    ComPtr<ID3D11Buffer> oldCb; ComPtr<ID3D11SamplerState> oldSampler; ComPtr<ID3D11RasterizerState> oldRaster;
    ComPtr<ID3D11DepthStencilState> oldDepth; ComPtr<ID3D11ShaderResourceView> oldViews[3];
    UINT stencil = 0; D3D11_PRIMITIVE_TOPOLOGY topology;
    context->PSGetConstantBuffers(0, 1, &oldCb);
    context->PSGetSamplers(0, 1, &oldSampler);
    context->RSGetState(&oldRaster);
    context->OMGetDepthStencilState(&oldDepth, &stencil);
    context->PSGetShaderResources(0, 1, &oldViews[0]);
    context->PSGetShaderResources(1, 1, &oldViews[1]);
    context->PSGetShaderResources(2, 1, &oldViews[2]);
    context->IAGetPrimitiveTopology(&topology);
    ID3D11ShaderResourceView* views[] = {m.atlasView.Get(), m.labelView.Get(), m.logoView.Get()};
    const D3D11_VIEWPORT viewport{0, 0, width, height, 0, 1};
    context->OMSetRenderTargets(1, &target, nullptr);
    context->OMSetBlendState(m.blend.Get(), nullptr, 0xffffffff);
    context->OMSetDepthStencilState(nullptr, 0);
    context->RSSetState(nullptr);
    context->RSSetViewports(1, &viewport);
    context->IASetInputLayout(nullptr);
    context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    context->VSSetShader(m.vs.Get(), nullptr, 0);
    context->PSSetShader(m.ps.Get(), nullptr, 0);
    context->PSSetConstantBuffers(0, 1, m.cb.GetAddressOf());
    context->PSSetShaderResources(0, 3, views);
    context->PSSetSamplers(0, 1, m.sampler.GetAddressOf());
    context->Draw(3, 0);
    context->PSSetShaderResources(0, 1, oldViews[0].GetAddressOf());
    context->PSSetShaderResources(1, 1, oldViews[1].GetAddressOf());
    context->PSSetShaderResources(2, 1, oldViews[2].GetAddressOf());
    context->PSSetConstantBuffers(0, 1, oldCb.GetAddressOf());
    context->PSSetSamplers(0, 1, oldSampler.GetAddressOf());
    context->RSSetState(oldRaster.Get());
    context->OMSetDepthStencilState(oldDepth.Get(), stencil);
    context->IASetPrimitiveTopology(topology);
    context->OMSetBlendState(nullptr, nullptr, 0xffffffff);
}

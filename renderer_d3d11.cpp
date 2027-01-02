#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <dxgi1_6.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <stdexcept>
#include <string>
#include <vector>

#include "renderer.h"
#include "maptiles.h"
#include "camera.h"
#include "shader_compiler.h"
#include "starfield.h"

#include <cstring>

using Microsoft::WRL::ComPtr;
namespace fs = std::filesystem;

namespace {

constexpr UINT kSphereVertices = 96 * 48 * 6;
constexpr DXGI_FORMAT kSceneFormat = DXGI_FORMAT_R32G32B32A32_FLOAT;

struct Constants {
    float time, width, height, exposure;
    float hdrPeakRatio, scRgbScale, isHdr, encodeSrgb;
    float lutSliceW, deltaTime, resetAurora, satelliteView;
    float cameraYaw, cameraPitch, cameraZoom, padding;
    float camera[7][4];
    float moonState[4];
    float sunFrame[3][4];
    float planetSun[4];
    float moonFrame[3][4];
    float sunDirection[4];
};
static_assert(sizeof(Constants) == 320);

void Check(HRESULT hr, const std::string& what) {
    if (FAILED(hr)) {
        char code[16];
        std::snprintf(code, sizeof code, "0x%08lX", static_cast<unsigned long>(hr));
        throw std::runtime_error(what + " failed: " + code);
    }
}

struct ComScope {
    ComScope() { Check(CoInitializeEx(nullptr, COINIT_MULTITHREADED), "CoInitializeEx"); }
    ~ComScope() { CoUninitialize(); }
};

void LogLoading(const fs::path& path) {
    const std::string name = path.lexically_normal().u8string();
    std::printf("loading %s\n", name.c_str());
    std::fflush(stdout);
}

ComPtr<ID3D11ShaderResourceView> LoadTexture(IWICImagingFactory* wic, ID3D11Device* device,
                                             ID3D11DeviceContext* context,
                                             const fs::path& path, bool srgb) {
    const std::string name = path.u8string();
    LogLoading(path);
    if (!fs::exists(path)) throw std::runtime_error("missing asset: " + name);

    ComPtr<IWICBitmapDecoder> decoder;
    Check(wic->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ,
                                         WICDecodeMetadataCacheOnDemand, &decoder), "decode " + name);
    ComPtr<IWICBitmapFrameDecode> frame;
    Check(decoder->GetFrame(0, &frame), "GetFrame " + name);
    ComPtr<IWICFormatConverter> converter;
    Check(wic->CreateFormatConverter(&converter), "CreateFormatConverter");
    Check(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone,
                                nullptr, 0.0, WICBitmapPaletteTypeCustom), "convert " + name);
    UINT w = 0, h = 0;
    Check(converter->GetSize(&w, &h), "GetSize " + name);
    std::vector<BYTE> pixels(static_cast<size_t>(w) * h * 4);
    Check(converter->CopyPixels(nullptr, w * 4, static_cast<UINT>(pixels.size()), pixels.data()),
          "CopyPixels " + name);

    D3D11_TEXTURE2D_DESC td{};
    td.Width = w;
    td.Height = h;
    td.MipLevels = 0;
    td.ArraySize = 1;
    td.Format = srgb ? DXGI_FORMAT_B8G8R8A8_UNORM_SRGB : DXGI_FORMAT_B8G8R8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    td.MiscFlags = D3D11_RESOURCE_MISC_GENERATE_MIPS;

    ComPtr<ID3D11Texture2D> texture;
    Check(device->CreateTexture2D(&td, nullptr, &texture), "CreateTexture2D " + name);
    context->UpdateSubresource(texture.Get(), 0, nullptr, pixels.data(), w * 4, 0);
    ComPtr<ID3D11ShaderResourceView> view;
    Check(device->CreateShaderResourceView(texture.Get(), nullptr, &view), "CreateSRV " + name);
    context->GenerateMips(view.Get());
    return view;
}

struct Target {
    ComPtr<ID3D11RenderTargetView> rtv;
    ComPtr<ID3D11ShaderResourceView> srv;
};

Target MakeTarget(ID3D11Device* device, UINT w, UINT h,
                  DXGI_FORMAT format = DXGI_FORMAT_R16G16B16A16_FLOAT,
                  bool generateMips = false) {
    D3D11_TEXTURE2D_DESC td{};
    td.Width = w;
    td.Height = h;
    td.MipLevels = generateMips ? 0 : 1;
    td.ArraySize = 1;
    td.Format = format;
    td.SampleDesc.Count = 1;
    td.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    td.MiscFlags = generateMips ? D3D11_RESOURCE_MISC_GENERATE_MIPS : 0;
    ComPtr<ID3D11Texture2D> texture;
    Check(device->CreateTexture2D(&td, nullptr, &texture), "CreateRenderTexture");
    Target t;
    Check(device->CreateRenderTargetView(texture.Get(), nullptr, &t.rtv), "CreateRTV");
    Check(device->CreateShaderResourceView(texture.Get(), nullptr, &t.srv), "CreateSRV");
    return t;
}

bool TrySetColorSpace(IDXGISwapChain* swap, DXGI_COLOR_SPACE_TYPE space) {
    ComPtr<IDXGISwapChain3> swap3;
    UINT support = 0;
    return SUCCEEDED(swap->QueryInterface(IID_PPV_ARGS(&swap3))) &&
           SUCCEEDED(swap3->CheckColorSpaceSupport(space, &support)) &&
           (support & DXGI_SWAP_CHAIN_COLOR_SPACE_SUPPORT_FLAG_PRESENT) &&
           SUCCEEDED(swap3->SetColorSpace1(space));
}

class D3D11Renderer final : public Renderer {
public:
    D3D11Renderer(HWND window, const RendererConfig& config);
    void Render(const FrameState& frame) override;
    bool Busy() const override { return mapDrawn && map->Busy(); }
    void ReadFrame(std::vector<std::uint8_t>& pixels) override;

private:
    void SetSrv(UINT slot, ID3D11ShaderResourceView* srv) {
        context->PSSetShaderResources(slot, 1, &srv);
    }
    void SetTarget(const ComPtr<ID3D11RenderTargetView>& rtv, ID3D11DepthStencilView* z) {
        context->OMSetRenderTargets(1, rtv.GetAddressOf(), z);
    }
    void Fullscreen(const ComPtr<ID3D11PixelShader>& shader) {
        context->PSSetShader(shader.Get(), nullptr, 0);
        context->Draw(3, 0);
    }

    ComScope com;
    HWND hwnd;
    ComPtr<IDXGISwapChain> swap;
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<ID3D11RenderTargetView> backRtv;
    std::unique_ptr<MapOverlay> map;
    std::unique_ptr<StarField> stars;
    ComPtr<ID3D11Buffer> skyCb;
    ComPtr<ID3D11Texture2D> offscreenTarget, readback;
    UINT outputBytesPerPixel = 4;
    bool mapDrawn = false;
    float mapScale = 1.0f;
    bool mapSrgb = false;
    float mapWidth = 0.0f, mapHeight = 0.0f;
    ComPtr<ID3D11DepthStencilView> dsv;
    static constexpr int kBloomLevels = 7;
    Target scene, bloom[kBloomLevels];
    ComPtr<ID3D11Texture2D> sceneSamples;
    ComPtr<ID3D11Resource> sceneResolved;
    ComPtr<ID3D11RenderTargetView> sceneSamplesRtv;
    Target auroraTargets[2];
    UINT auroraWriteIndex = 0;
    ComPtr<ID3D11ShaderResourceView> sunLutSrv, mercuryTexture, mercuryNormalTexture, marsTexture, marsNormalTexture,
        jupiterTexture, ringTexture, saturnTexture, uranusTexture, neptuneTexture;
    ComPtr<ID3D11SamplerState> sampler, lutSampler;
    ComPtr<ID3D11VertexShader> vs, moonVs, skyVs, toneMapVs;
    ComPtr<ID3D11PixelShader> earthPs, moonPs, mercuryPs, venusPs, marsPs, jupiterPs, saturnPs, uranusPs, neptunePs, atmosPs, skyPs, auroraFootprintPs;
    ComPtr<ID3D11PixelShader> extractPs, downsamplePs, upsamplePs, toneMapPs;
    ComPtr<ID3D11BlendState> blend, addBlend;
    ComPtr<ID3D11DepthStencilState> atmosDepth;
    ComPtr<ID3D11Buffer> cb;
    Constants constants{};
    D3D11_VIEWPORT mainViewport{}, bloomViewports[kBloomLevels]{}, auroraViewport{};
    float prevTime = 0.0f;
    bool hasPrevFrame = false;
};

D3D11Renderer::D3D11Renderer(HWND window, const RendererConfig& config) : hwnd(window) {
    const std::string& prefix = config.textureSet;

    DXGI_SWAP_CHAIN_DESC sd{};
    sd.BufferDesc.Width = config.width;
    sd.BufferDesc.Height = config.height;
    sd.BufferDesc.Format = DXGI_FORMAT_R16G16B16A16_FLOAT;
    sd.SampleDesc.Count = 1;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sd.BufferCount = 2;
    sd.OutputWindow = hwnd;
    sd.Windowed = TRUE;
    sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;

    bool swapIsFloat = true;
    if (config.offscreen) {
        Check(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0,
                                D3D11_SDK_VERSION, &device, nullptr, &context), "D3D11CreateDevice");
        swapIsFloat = config.offscreenHdr;
    } else {
        auto createDevice = [&] {
            return D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0,
                nullptr, 0, D3D11_SDK_VERSION, &sd, &swap, &device, nullptr, &context);
        };
        if (FAILED(createDevice())) {
            sd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
            sd.BufferCount = 1;
            sd.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
            swap.Reset();
            device.Reset();
            context.Reset();
            Check(createDevice(), "D3D11CreateDeviceAndSwapChain");
            swapIsFloat = false;
        }
    }

    bool hdrActive = false, sdrColorSpaceSet = false;
    float maxNits = 100.0f;
    int reportedCS = -1;

    if (config.offscreen) {
        hdrActive = config.offscreenHdr;
        maxNits = 1000.0f;
    } else if (swapIsFloat) {
        ComPtr<IDXGIOutput> output;
        ComPtr<IDXGIOutput6> output6;
        DXGI_OUTPUT_DESC1 desc{};
        if (SUCCEEDED(swap->GetContainingOutput(&output)) && SUCCEEDED(output.As(&output6)) &&
            SUCCEEDED(output6->GetDesc1(&desc))) {
            reportedCS = static_cast<int>(desc.ColorSpace);
            maxNits = desc.MaxLuminance;
            if (desc.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020)
                hdrActive = TrySetColorSpace(swap.Get(), DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709);
        }
        if (!hdrActive) {
            Check(swap->ResizeBuffers(2, config.width, config.height, DXGI_FORMAT_R8G8B8A8_UNORM, 0),
                  "ResizeBuffers(SDR)");
            swapIsFloat = false;
            sdrColorSpaceSet = TrySetColorSpace(swap.Get(), DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709);
        }
    }

    double effectiveMax = config.peakNits > 0.0 ? config.peakNits : maxNits;
    if (effectiveMax <= 100.0) effectiveMax = 1000.0;
    double paperWhite = config.paperWhite;
    if (hdrActive && paperWhite >= effectiveMax) paperWhite = std::max(80.0, effectiveMax * 0.75);

    std::printf("display state: reportedCS=%d maxNits=%.1f hdrActive=%d swapIsFloat=%d sdrColorSpaceSet=%d\n",
                reportedCS, maxNits, hdrActive, swapIsFloat, sdrColorSpaceSet);
    std::fflush(stdout);

    const std::vector<ShaderFile> shaderFiles = {
        {"earth.hlsl", {{"earthPs", "ps_4_0"}}},
        {"tonemap.hlsl", {{"toneMapVs", "vs_4_0"}, {"toneMapPs", "ps_4_0"}}},
        {"atmosphere.hlsl", {{"atmosPs", "ps_4_0"}}},
        {"moon.hlsl", {{"moonPs", "ps_4_0"}}},
        {"aurora_footprint.hlsl", {{"auroraFootprintPs", "ps_4_0"}}},
        {"sun_lut.hlsl", {{"sunLutPs", "ps_4_0"}}},
        {"venus.hlsl", {{"venusPs", "ps_4_0"}}},
        {"mercury.hlsl", {{"mercuryPs", "ps_4_0"}}},
        {"mars.hlsl", {{"marsPs", "ps_4_0"}}},
        {"jupiter.hlsl", {{"jupiterPs", "ps_4_0"}}},
        {"saturn.hlsl", {{"saturnPs", "ps_4_0"}}},
        {"uranus.hlsl", {{"uranusPs", "ps_4_0"}}},
        {"neptune.hlsl", {{"neptunePs", "ps_4_0"}}},
        {"sky.hlsl", {{"skyPs", "ps_4_0"}}},
        {"stars.hlsl", {{"starVs", "vs_4_0"}, {"starPs", "ps_4_0"}}},
        {"sphere.hlsl", {{"vs", "vs_4_0"}, {"moonVs", "vs_4_0"}}},
        {"fullscreen.hlsl", {{"skyVs", "vs_4_0"}}},
        {"bloom.hlsl", {{"bloomExtractPs", "ps_4_0"}, {"bloomDownsamplePs", "ps_4_0"},
                        {"bloomUpsamplePs", "ps_4_0"}}},
    };
    const std::size_t shaderCount = shaderFiles.size();
    auto report = [&](std::size_t done, const std::string& status) {
        return !config.onLoading || config.onLoading(done, shaderCount, status.c_str());
    };

    std::printf("compiling shaders ...\n");
    std::fflush(stdout);
    const std::string xScale = "(2.0 * " + std::to_string(config.height) + ".0 / " +
                               std::to_string(config.width) + ".0)";
    const D3D_SHADER_MACRO macros[] = {{"SHADER_X_SCALE", xScale.c_str()}, {nullptr, nullptr}};
    const ShaderBlobs blobs = CompileShaders(config.rootDir / "shaders", shaderFiles, macros, [&](std::size_t done) {
        return report(done, "Compiling shaders (" + std::to_string(done) + " of " +
                                std::to_string(shaderCount) + ")...");
    });
    auto makeVs = [&](const char* entry) {
        const auto& code = blobs.at(entry);
        ComPtr<ID3D11VertexShader> shader;
        Check(device->CreateVertexShader(code->GetBufferPointer(), code->GetBufferSize(),
                                         nullptr, &shader), entry);
        return shader;
    };
    auto makePs = [&](const char* entry) {
        const auto& code = blobs.at(entry);
        ComPtr<ID3D11PixelShader> shader;
        Check(device->CreatePixelShader(code->GetBufferPointer(), code->GetBufferSize(),
                                        nullptr, &shader), entry);
        return shader;
    };
    vs = makeVs("vs");
    moonVs = makeVs("moonVs");
    skyVs = makeVs("skyVs");
    toneMapVs = makeVs("toneMapVs");
    earthPs = makePs("earthPs");
    moonPs = makePs("moonPs");
    mercuryPs = makePs("mercuryPs");
    venusPs = makePs("venusPs");
    marsPs = makePs("marsPs");
    jupiterPs = makePs("jupiterPs");
    saturnPs = makePs("saturnPs");
    uranusPs = makePs("uranusPs");
    neptunePs = makePs("neptunePs");
    atmosPs = makePs("atmosPs");
    skyPs = makePs("skyPs");
    extractPs = makePs("bloomExtractPs");
    downsamplePs = makePs("bloomDownsamplePs");
    upsamplePs = makePs("bloomUpsamplePs");
    auroraFootprintPs = makePs("auroraFootprintPs");
    toneMapPs = makePs("toneMapPs");
    const auto sunLutPs = makePs("sunLutPs");

    auto loading = [&](const char* status) {
        if (!report(shaderCount, status)) throw LoadCancelled{};
    };
    loading("Loading textures...");

    ComPtr<ID3D11Texture2D> backBuffer;
    if (config.offscreen) {
        D3D11_TEXTURE2D_DESC od{};
        od.Width = config.width;
        od.Height = config.height;
        od.MipLevels = od.ArraySize = 1;
        od.Format = config.offscreenHdr ? DXGI_FORMAT_R16G16B16A16_FLOAT : DXGI_FORMAT_R8G8B8A8_UNORM;
        od.SampleDesc.Count = 1;
        od.BindFlags = D3D11_BIND_RENDER_TARGET;
        Check(device->CreateTexture2D(&od, nullptr, &offscreenTarget), "CreateOffscreenTarget");
        od.Usage = D3D11_USAGE_STAGING;
        od.BindFlags = 0;
        od.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        Check(device->CreateTexture2D(&od, nullptr, &readback), "CreateReadbackTexture");
        outputBytesPerPixel = config.offscreenHdr ? 8 : 4;
        backBuffer = offscreenTarget;
    } else {
        Check(swap->GetBuffer(0, IID_PPV_ARGS(&backBuffer)), "GetBuffer");
    }
    Check(device->CreateRenderTargetView(backBuffer.Get(), nullptr, &backRtv), "CreateRenderTargetView");
    mapWidth = static_cast<float>(config.width);
    mapHeight = static_cast<float>(config.height);
    if (!config.mapApiKey.empty()) {
        const fs::path logoPath = config.rootDir / "assets" / "maptiler_logo.png";
        LogLoading(logoPath);
        map = std::make_unique<MapOverlay>(device.Get(), config.mapApiKey, logoPath);
    }

    D3D11_TEXTURE2D_DESC dd{};
    dd.Width = config.width;
    dd.Height = config.height;
    dd.MipLevels = dd.ArraySize = 1;
    dd.Format = DXGI_FORMAT_D24_UNORM_S8_UINT;

    UINT quality = 0;
    const UINT samples = SUCCEEDED(device->CheckMultisampleQualityLevels(
        kSceneFormat, 4, &quality)) && quality > 0 ? 4u : 1u;
    dd.SampleDesc.Count = samples;
    dd.BindFlags = D3D11_BIND_DEPTH_STENCIL;
    ComPtr<ID3D11Texture2D> depth;
    Check(device->CreateTexture2D(&dd, nullptr, &depth), "CreateDepthTexture");
    Check(device->CreateDepthStencilView(depth.Get(), nullptr, &dsv), "CreateDepthStencilView");

    ComPtr<ID3D11ShaderResourceView> textures[6];
    {
        ComPtr<IWICImagingFactory> wic;
        Check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                               IID_PPV_ARGS(&wic)), "create WIC factory");
        const struct { const char* name; bool srgb; } assets[6] = {
            {"earth_day.png", true},     {"moon.png", true},
            {"earth_night.png", true},   {"earth_water.png", false},
            {"earth_clouds.png", true},     {"earth_normal.png", false}};
        const fs::path dir = config.rootDir / "assets" / prefix;
        for (int i = 0; i < 6; ++i) {
            const std::string file = prefix + "_" + assets[i].name;
            loading("Loading textures...");
            textures[i] = LoadTexture(wic.Get(), device.Get(), context.Get(), dir / file, assets[i].srgb);
        }
    }

    ComPtr<ID3D11ShaderResourceView> skyTexture, moonNormalTexture, sunTexture, prominenceTexture;
    loading("Loading textures...");
    {
        ComPtr<IWICImagingFactory> wic;
        Check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                               IID_PPV_ARGS(&wic)), "create WIC factory");
        moonNormalTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_moon_normal.png"), false);
        sunTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_sun.png"), false);
        prominenceTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_sun_prominence.png"), false);
        loading("Loading textures...");
        mercuryTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_mercury.png"), true);
        mercuryNormalTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_mercury_normal.png"), false);
        marsTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_mars.png"), true);
        marsNormalTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_mars_normal.png"), false);
        jupiterTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_jupiter.png"), true);
        uranusTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_uranus.png"), true);
        neptuneTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_neptune.png"), true);
        saturnTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_saturn.png"), true);
        ringTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            config.rootDir / "assets" / prefix / (prefix + "_saturn_rings.png"), false);
        skyTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
                                 config.rootDir / "assets" / "sky" / "milkyway.png", true);
    }

    loading("Loading star catalog...");
    const fs::path starPath = config.rootDir / "assets" / "sky" / "stars.bin";
    LogLoading(starPath);
    stars = std::make_unique<StarField>(device.Get(), starPath,
                                        blobs.at("starVs").Get(), blobs.at("starPs").Get());
    {
        const float sky[4] = {stars->MilkyWayRadiance(), 0.0f, 0.0f, 0.0f};
        D3D11_BUFFER_DESC bufferDesc{};
        bufferDesc.ByteWidth = sizeof sky;
        bufferDesc.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        const D3D11_SUBRESOURCE_DATA data{sky, 0, 0};
        Check(device->CreateBuffer(&bufferDesc, &data, &skyCb), "CreateSkyBuffer");
        context->PSSetConstantBuffers(1, 1, skyCb.GetAddressOf());
    }

    constexpr UINT kAuroraWidth = 1024, kAuroraHeight = 512;
    scene = MakeTarget(device.Get(), config.width, config.height, kSceneFormat);
    scene.rtv->GetResource(&sceneResolved);
    {
        D3D11_TEXTURE2D_DESC td{};
        td.Width = config.width;
        td.Height = config.height;
        td.MipLevels = td.ArraySize = 1;
        td.Format = kSceneFormat;
        td.SampleDesc.Count = samples;
        td.BindFlags = D3D11_BIND_RENDER_TARGET;
        Check(device->CreateTexture2D(&td, nullptr, &sceneSamples), "CreateSceneSamples");
        Check(device->CreateRenderTargetView(sceneSamples.Get(), nullptr, &sceneSamplesRtv),
              "CreateSceneSamplesRTV");
    }
    for (int i = 0; i < kBloomLevels; ++i) {
        const UINT bw = std::max(1u, config.width >> (i + 1));
        const UINT bh = std::max(1u, config.height >> (i + 1));
        bloom[i] = MakeTarget(device.Get(), bw, bh);
        bloomViewports[i] = {0, 0, float(bw), float(bh), 0, 1};
    }
    const float zero[4] = {0, 0, 0, 0};
    for (int i = 0; i < 2; ++i) {
        auroraTargets[i] = MakeTarget(device.Get(), kAuroraWidth, kAuroraHeight,
                                      DXGI_FORMAT_R16G16B16A16_FLOAT, true);
        context->ClearRenderTargetView(auroraTargets[i].rtv.Get(), zero);
    }

    D3D11_SAMPLER_DESC samp{};
    samp.Filter = D3D11_FILTER_ANISOTROPIC;
    samp.AddressU = D3D11_TEXTURE_ADDRESS_WRAP;
    samp.AddressV = samp.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    samp.MaxAnisotropy = 16;
    samp.ComparisonFunc = D3D11_COMPARISON_NEVER;
    samp.MaxLOD = 1000.0f;
    Check(device->CreateSamplerState(&samp, &sampler), "CreateSamplerState");
    D3D11_SAMPLER_DESC lutSamp{};
    lutSamp.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    lutSamp.AddressU = lutSamp.AddressV = lutSamp.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    lutSamp.ComparisonFunc = D3D11_COMPARISON_NEVER;
    lutSamp.MaxLOD = 1000.0f;
    Check(device->CreateSamplerState(&lutSamp, &lutSampler), "CreateLutSamplerState");

    D3D11_BLEND_DESC bd{};
    auto& rt = bd.RenderTarget[0];
    rt.BlendEnable = TRUE;
    rt.SrcBlend = D3D11_BLEND_ONE;
    rt.DestBlend = D3D11_BLEND_SRC1_COLOR;
    rt.BlendOp = rt.BlendOpAlpha = D3D11_BLEND_OP_ADD;
    rt.SrcBlendAlpha = D3D11_BLEND_ONE;
    rt.DestBlendAlpha = D3D11_BLEND_ZERO;
    rt.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    Check(device->CreateBlendState(&bd, &blend), "CreateBlendState");

    D3D11_BLEND_DESC addBd{};
    auto& art = addBd.RenderTarget[0];
    art.BlendEnable = TRUE;
    art.SrcBlend = D3D11_BLEND_ONE;
    art.DestBlend = D3D11_BLEND_ONE;
    art.BlendOp = art.BlendOpAlpha = D3D11_BLEND_OP_ADD;
    art.SrcBlendAlpha = D3D11_BLEND_ONE;
    art.DestBlendAlpha = D3D11_BLEND_ZERO;
    art.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    Check(device->CreateBlendState(&addBd, &addBlend), "CreateAddBlendState");

    D3D11_DEPTH_STENCIL_DESC ds{};
    ds.DepthEnable = TRUE;
    ds.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ZERO;
    ds.DepthFunc = D3D11_COMPARISON_LESS;
    Check(device->CreateDepthStencilState(&ds, &atmosDepth), "CreateDepthStencilState");

    D3D11_BUFFER_DESC cbd{};
    cbd.ByteWidth = sizeof(Constants);
    cbd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    Check(device->CreateBuffer(&cbd, nullptr, &cb), "CreateBuffer");

    constants.width = static_cast<float>(config.width);
    constants.height = static_cast<float>(config.height);
    constants.exposure = 1.0f;
    constants.cameraZoom = 1.0f;
    constants.satelliteView = config.satelliteView ? 1.0f : 0.0f;
    constants.hdrPeakRatio = hdrActive
        ? static_cast<float>(std::max(1.01654, effectiveMax / std::max(paperWhite, 80.0)))
        : static_cast<float>(1.0 / 0.983729);
    constants.scRgbScale = hdrActive ? static_cast<float>(paperWhite / 80.0) : 1.0f;
    constants.isHdr = hdrActive ? 1.0f : 0.0f;
    constants.encodeSrgb = swapIsFloat ? 0.0f : 1.0f;
    mapScale = constants.scRgbScale;
    mapSrgb = !swapIsFloat;

    mainViewport = {0, 0, float(config.width), float(config.height), 0, 1};
    auroraViewport = {0, 0, float(kAuroraWidth), float(kAuroraHeight), 0, 1};

    context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    context->VSSetConstantBuffers(0, 1, cb.GetAddressOf());
    context->PSSetConstantBuffers(0, 1, cb.GetAddressOf());
    ID3D11SamplerState* samplers[2] = {sampler.Get(), lutSampler.Get()};
    context->PSSetSamplers(0, 2, samplers);
    ID3D11ShaderResourceView* views[6];
    for (int i = 0; i < 6; ++i) views[i] = textures[i].Get();
    context->PSSetShaderResources(0, 6, views);
    context->PSSetShaderResources(8, 1, skyTexture.GetAddressOf());
    context->PSSetShaderResources(9, 1, moonNormalTexture.GetAddressOf());
    context->PSSetShaderResources(13, 1, sunTexture.GetAddressOf());
    context->PSSetShaderResources(14, 1, prominenceTexture.GetAddressOf());
    context->PSSetShaderResources(15, 1, mercuryTexture.GetAddressOf());
    context->PSSetShaderResources(16, 1, mercuryNormalTexture.GetAddressOf());
    context->PSSetShaderResources(17, 1, marsTexture.GetAddressOf());
    context->PSSetShaderResources(18, 1, marsNormalTexture.GetAddressOf());
    context->PSSetShaderResources(19, 1, jupiterTexture.GetAddressOf());
    context->PSSetShaderResources(20, 1, ringTexture.GetAddressOf());
    context->VSSetShaderResources(20, 1, ringTexture.GetAddressOf());
    context->PSSetShaderResources(21, 1, saturnTexture.GetAddressOf());
    context->PSSetShaderResources(22, 1, uranusTexture.GetAddressOf());
    context->PSSetShaderResources(23, 1, neptuneTexture.GetAddressOf());
    loading("Preparing the first frame...");
    {
        constexpr UINT kSunLutWidth = 512, kSunLutHeight = 128, kSunLutDepth = 8;
        D3D11_TEXTURE3D_DESC td{};
        td.Width = kSunLutWidth;
        td.Height = kSunLutHeight;
        td.Depth = kSunLutDepth;
        td.MipLevels = 1;
        td.Format = DXGI_FORMAT_R32G32B32A32_FLOAT;
        td.Usage = D3D11_USAGE_DEFAULT;
        td.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
        ComPtr<ID3D11Texture3D> lutTex;
        Check(device->CreateTexture3D(&td, nullptr, &lutTex), "CreateSunLutTexture3D");
        Check(device->CreateShaderResourceView(lutTex.Get(), nullptr, &sunLutSrv), "CreateSunLutSRV");

        D3D11_VIEWPORT lutViewport{0, 0, float(kSunLutWidth), float(kSunLutHeight), 0, 1};
        context->RSSetViewports(1, &lutViewport);
        context->VSSetShader(skyVs.Get(), nullptr, 0);

        for (UINT z = 0; z < kSunLutDepth; ++z) {
            D3D11_RENDER_TARGET_VIEW_DESC rtvDesc{};
            rtvDesc.Format = td.Format;
            rtvDesc.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE3D;
            rtvDesc.Texture3D.MipSlice = 0;
            rtvDesc.Texture3D.FirstWSlice = z;
            rtvDesc.Texture3D.WSize = 1;
            ComPtr<ID3D11RenderTargetView> sliceRtv;
            Check(device->CreateRenderTargetView(lutTex.Get(), &rtvDesc, &sliceRtv),
                  "CreateSunLutSliceRTV");

            constants.lutSliceW = (kSunLutDepth > 1)
                ? static_cast<float>(z) / static_cast<float>(kSunLutDepth - 1)
                : 0.5f;
            context->UpdateSubresource(cb.Get(), 0, nullptr, &constants, 0, 0);
            SetTarget(sliceRtv, nullptr);
            Fullscreen(sunLutPs);
        }

        ID3D11RenderTargetView* nullRtv = nullptr;
        context->OMSetRenderTargets(1, &nullRtv, nullptr);
        context->PSSetShaderResources(10, 1, sunLutSrv.GetAddressOf());
        context->VSSetShaderResources(10, 1, sunLutSrv.GetAddressOf());
        context->VSSetSamplers(1, 1, lutSampler.GetAddressOf());
    }
}

void D3D11Renderer::Render(const FrameState& frame) {
    const float black[4] = {0, 0, 0, 1};
    const bool firstFrame = !hasPrevFrame;
    const float clock = frame.animation >= 0.0f ? frame.animation : frame.time;
    const float dt = hasPrevFrame ? std::max(0.0f, std::min(0.1f, clock - prevTime)) : 0.0f;
    prevTime = clock;
    hasPrevFrame = true;
    constants.time = clock;
    constants.exposure = frame.exposure;
    constants.cameraYaw = frame.cameraYaw;
    constants.cameraPitch = frame.cameraPitch;
    constants.cameraZoom = frame.zoom;
    constants.padding = static_cast<float>(frame.body);
    const Camera cam = ComputeCamera(frame);
    const Vec3 rows[7] = {cam.right, cam.up, cam.forward, cam.center, cam.skyRight, cam.skyUp, cam.skyForward};
    constants.moonState[0] = float(cam.moon.x);
    constants.moonState[1] = float(cam.moon.y);
    constants.moonState[2] = float(cam.moon.z);
    constants.moonState[3] = frame.time;
    for (int i = 0; i < 7; ++i) {
        constants.camera[i][0] = float(rows[i].x);
        constants.camera[i][1] = float(rows[i].y);
        constants.camera[i][2] = float(rows[i].z);
    }
    const Vec3 sunRows[3] = {cam.sunE0, cam.sunAxis, cam.sunE90};
    for (int i = 0; i < 3; ++i) {
        constants.sunFrame[i][0] = float(sunRows[i].x);
        constants.sunFrame[i][1] = float(sunRows[i].y);
        constants.sunFrame[i][2] = float(sunRows[i].z);
    }
    constants.sunFrame[0][3] = float(cam.season);
    constants.planetSun[0] = float(cam.planetSun.x);
    constants.planetSun[1] = float(cam.planetSun.y);
    constants.planetSun[2] = float(cam.planetSun.z);
    constants.planetSun[3] = float(cam.sunRadius);
    const Vec3 moonRows[4] = {cam.moonE0, cam.moonAxis, cam.moonE90, cam.toSun};
    for (int i = 0; i < 4; ++i) {
        float* row = i < 3 ? constants.moonFrame[i] : constants.sunDirection;
        row[0] = float(moonRows[i].x);
        row[1] = float(moonRows[i].y);
        row[2] = float(moonRows[i].z);
    }
    constants.sunDirection[3] = float(cam.sunRadius);
    constants.deltaTime = dt;
    constants.resetAurora = firstFrame ? 1.0f : 0.0f;
    context->UpdateSubresource(cb.Get(), 0, nullptr, &constants, 0, 0);

    Target& auroraCurr = auroraTargets[auroraWriteIndex];
    Target& auroraPrev = auroraTargets[auroraWriteIndex ^ 1];
    SetSrv(11, nullptr);
    context->RSSetViewports(1, &auroraViewport);
    context->VSSetShader(skyVs.Get(), nullptr, 0);
    SetTarget(auroraCurr.rtv, nullptr);
    SetSrv(12, auroraPrev.srv.Get());
    Fullscreen(auroraFootprintPs);
    SetSrv(12, nullptr);
    {
        ID3D11RenderTargetView* nullRtv = nullptr;
        context->OMSetRenderTargets(1, &nullRtv, nullptr);
    }
    context->GenerateMips(auroraCurr.srv.Get());
    SetSrv(11, auroraCurr.srv.Get());

    context->RSSetViewports(1, &mainViewport);
    SetTarget(sceneSamplesRtv, dsv.Get());
    context->ClearRenderTargetView(sceneSamplesRtv.Get(), black);
    context->ClearDepthStencilView(dsv.Get(), D3D11_CLEAR_DEPTH, 1.0f, 0);

    const bool planetView = frame.body >= 3;
    if (frame.body != 2) {
        context->VSSetShader(skyVs.Get(), nullptr, 0);
        Fullscreen(skyPs);
        stars->Draw(context.Get(), cam, frame, mainViewport.Width, mainViewport.Height);
        context->VSSetShader(skyVs.Get(), nullptr, 0);
    }

    if (planetView) {
        SetTarget(sceneSamplesRtv, nullptr);
        context->OMSetBlendState(blend.Get(), nullptr, 0xffffffff);
        Fullscreen(frame.body == 3 ? mercuryPs : frame.body == 4 ? venusPs
                   : frame.body == 5 ? marsPs : frame.body == 6 ? jupiterPs
                   : frame.body == 7 ? saturnPs
                   : frame.body == 8 ? uranusPs : neptunePs);
        context->OMSetBlendState(nullptr, nullptr, 0xffffffff);
    } else if (frame.body != 2) {
        context->VSSetShader(vs.Get(), nullptr, 0);
        context->PSSetShader(earthPs.Get(), nullptr, 0);
        context->Draw(kSphereVertices, 0);
        context->VSSetShader(moonVs.Get(), nullptr, 0);
        context->PSSetShader(moonPs.Get(), nullptr, 0);
        context->Draw(kSphereVertices, 0);
        context->VSSetShader(vs.Get(), nullptr, 0);

        context->PSSetShader(atmosPs.Get(), nullptr, 0);
        context->OMSetBlendState(blend.Get(), nullptr, 0xffffffff);
        context->OMSetDepthStencilState(atmosDepth.Get(), 0);
        context->Draw(kSphereVertices * 3, 0);
        context->OMSetBlendState(nullptr, nullptr, 0xffffffff);
        context->OMSetDepthStencilState(nullptr, 0);
    }

    SetSrv(11, nullptr);
    auroraWriteIndex ^= 1;
    context->OMSetRenderTargets(0, nullptr, nullptr);
    context->ResolveSubresource(sceneResolved.Get(), 0, sceneSamples.Get(), 0,
                                kSceneFormat);
    context->VSSetShader(skyVs.Get(), nullptr, 0);
    context->RSSetViewports(1, &bloomViewports[0]);
    SetTarget(bloom[0].rtv, nullptr);
    SetSrv(6, scene.srv.Get());
    Fullscreen(extractPs);
    SetSrv(6, nullptr);

    for (int i = 1; i < kBloomLevels; ++i) {
        context->RSSetViewports(1, &bloomViewports[i]);
        SetTarget(bloom[i].rtv, nullptr);
        SetSrv(7, bloom[i - 1].srv.Get());
        Fullscreen(downsamplePs);
        SetSrv(7, nullptr);
    }

    context->OMSetBlendState(addBlend.Get(), nullptr, 0xffffffff);
    for (int i = kBloomLevels - 1; i > 0; --i) {
        context->RSSetViewports(1, &bloomViewports[i - 1]);
        SetTarget(bloom[i - 1].rtv, nullptr);
        SetSrv(7, bloom[i].srv.Get());
        Fullscreen(upsamplePs);
        SetSrv(7, nullptr);
    }
    context->OMSetBlendState(nullptr, nullptr, 0xffffffff);

    context->RSSetViewports(1, &mainViewport);
    SetTarget(backRtv, nullptr);
    SetSrv(6, scene.srv.Get());
    SetSrv(7, bloom[0].srv.Get());
    context->VSSetShader(toneMapVs.Get(), nullptr, 0);
    Fullscreen(toneMapPs);
    SetSrv(6, nullptr);
    SetSrv(7, nullptr);

    mapDrawn = map && frame.body == 0;
    if (mapDrawn) map->Draw(context.Get(), backRtv.Get(), frame, mapWidth, mapHeight, mapScale, mapSrgb);

    if (swap) Check(swap->Present(1, 0), "Present");
}

void D3D11Renderer::ReadFrame(std::vector<std::uint8_t>& pixels) {
    if (!readback) throw std::logic_error("ReadFrame needs an offscreen renderer");
    context->CopyResource(readback.Get(), offscreenTarget.Get());
    D3D11_MAPPED_SUBRESOURCE mapped{};
    Check(context->Map(readback.Get(), 0, D3D11_MAP_READ, 0, &mapped), "Map readback");
    const std::size_t row = std::size_t(mapWidth) * outputBytesPerPixel, rows = std::size_t(mapHeight);
    pixels.resize(row * rows);
    for (std::size_t y = 0; y < rows; ++y)
        std::memcpy(pixels.data() + y * row, static_cast<const std::uint8_t*>(mapped.pData) + y * mapped.RowPitch, row);
    context->Unmap(readback.Get(), 0);
}

} // namespace

std::unique_ptr<Renderer> D3D11RendererFactory(void* nativeWindow, const RendererConfig& config) {
    return std::make_unique<D3D11Renderer>(static_cast<HWND>(nativeWindow), config);
}

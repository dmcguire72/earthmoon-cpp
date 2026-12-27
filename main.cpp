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
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cwchar>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <vector>

using Microsoft::WRL::ComPtr;
namespace std {namespace fs = std::filesystem;}

namespace {

constexpr UINT kWidth = 1920, kHeight = 1080;
constexpr UINT kBloomWidth = kWidth / 4, kBloomHeight = kHeight / 4;
constexpr UINT kSphereVertices = 96 * 48 * 6;

struct Options {
    bool highRes = false;
    double paperWhite = 203.0;
    double peakNits = 0.0;
};

struct Constants {
    float time, width, height, exposure;
    float hdrPeakRatio, scRgbScale, isHdr, encodeSrgb;
};
static_assert(sizeof(Constants) == 32);

void Check(HRESULT hr, const std::string& what) {
    if (FAILED(hr)) {
        char code[16];
        std::snprintf(code, sizeof code, "0x%08lX", static_cast<unsigned long>(hr));
        throw std::runtime_error(what + " failed: " + code);
    }
}

Options ParseArgs(int argc, wchar_t** argv) {
    Options o;
    for (int i = 1; i < argc; ++i) {
        const std::wstring a = argv[i];
        auto number = [&](const char* name) {
            const std::string error = std::string(name) + " requires a numeric value in nits.";
            if (i + 1 >= argc) throw std::runtime_error(error);
            const wchar_t* text = argv[++i];
            wchar_t* end = nullptr;
            const double v = std::wcstod(text, &end);
            if (end == text || *end != L'\0') throw std::runtime_error(error);
            return v;
        };
        if (a == L"--high-res" || a == L"-HighRes") o.highRes = true;
        else if (a == L"--paper-white" || a == L"-PaperWhite") o.paperWhite = number("--paper-white");
        else if (a == L"--peak-nits" || a == L"-PeakNits") o.peakNits = number("--peak-nits");
        else throw std::runtime_error(
            "unknown argument. usage: earth [--high-res] [--paper-white <nits>] [--peak-nits <nits>]");
    }
    if (!(o.paperWhite > 0.0)) throw std::runtime_error("--paper-white must be greater than zero.");
    if (!(o.peakNits >= 0.0)) throw std::runtime_error("--peak-nits cannot be negative.");
    return o;
}

std::fs::path ExeDirectory() {
    std::wstring buffer(32768, L'\0');
    const DWORD n = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (n == 0 || n >= buffer.size()) throw std::runtime_error("GetModuleFileName failed.");
    buffer.resize(n);
    return std::fs::path(buffer).parent_path();
}

struct ComScope {
    ComScope() { Check(CoInitializeEx(nullptr, COINIT_MULTITHREADED), "CoInitializeEx"); }
    ~ComScope() { CoUninitialize(); }
};

constexpr float kMinEv = -3.0f, kMaxEv = 10.0f, kEvPerNotch = 1.0f / 3.0f;
float g_targetEv = 0.0f;

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_CLOSE || (msg == WM_KEYDOWN && wp == VK_ESCAPE)) {
        PostQuitMessage(0);
        return 0;
    }
    if (msg == WM_MOUSEWHEEL) {
        const float notches = static_cast<float>(GET_WHEEL_DELTA_WPARAM(wp)) / WHEEL_DELTA;
        g_targetEv = std::fmax(kMinEv, std::fmin(kMaxEv, g_targetEv + notches * kEvPerNotch));
        return 0;
    }
    if (msg == WM_MBUTTONDOWN) {
        g_targetEv = 0.0f;
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

struct Window {
    HWND hwnd = nullptr;
    Window() {
        WNDCLASSW wc{};
        wc.lpfnWndProc = WndProc;
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
        wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
        wc.lpszClassName = L"EarthSimulator";
        if (!RegisterClassW(&wc)) throw std::runtime_error("RegisterClass failed.");

        const DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
        RECT r{0, 0, static_cast<LONG>(kWidth), static_cast<LONG>(kHeight)};
        AdjustWindowRect(&r, style, FALSE);
        const int w = r.right - r.left, h = r.bottom - r.top;
        RECT work{};
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
        const int x = work.left + std::max(0L, (work.right - work.left - w) / 2);
        const int y = work.top + std::max(0L, (work.bottom - work.top - h) / 2);
        hwnd = CreateWindowExW(0, wc.lpszClassName, L"Earth Simulator", style,
                               x, y, w, h, nullptr, nullptr, wc.hInstance, nullptr);
        if (!hwnd) throw std::runtime_error("CreateWindow failed.");
        ShowWindow(hwnd, SW_SHOW);
    }
    ~Window() { if (hwnd) DestroyWindow(hwnd); }
};

ComPtr<ID3D11ShaderResourceView> LoadTexture(IWICImagingFactory* wic, ID3D11Device* device,
                                             ID3D11DeviceContext* context,
                                             const std::fs::path& path, bool srgb) {
    const std::string name = path.u8string();
    if (!std::fs::exists(path)) throw std::runtime_error("missing asset: " + name);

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

Target MakeTarget(ID3D11Device* device, UINT w, UINT h) {
    D3D11_TEXTURE2D_DESC td{};
    td.Width = w;
    td.Height = h;
    td.MipLevels = td.ArraySize = 1;
    td.Format = DXGI_FORMAT_R16G16B16A16_FLOAT;
    td.SampleDesc.Count = 1;
    td.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    ComPtr<ID3D11Texture2D> texture;
    Check(device->CreateTexture2D(&td, nullptr, &texture), "CreateRenderTexture");
    Target t;
    Check(device->CreateRenderTargetView(texture.Get(), nullptr, &t.rtv), "CreateRTV");
    Check(device->CreateShaderResourceView(texture.Get(), nullptr, &t.srv), "CreateSRV");
    return t;
}

ComPtr<ID3DBlob> Compile(const std::fs::path& file, const char* entry, const char* profile) {
    const std::string xScale = "(2.0 * " + std::to_string(kHeight) + ".0 / " +
                               std::to_string(kWidth) + ".0)";
    const D3D_SHADER_MACRO macros[] = {{"SHADER_X_SCALE", xScale.c_str()}, {nullptr, nullptr}};
    ComPtr<ID3DBlob> code, errors;
    const HRESULT hr = D3DCompileFromFile(file.c_str(), macros, nullptr, entry, profile,
                                          0, 0, &code, &errors);
    if (FAILED(hr) && errors)
        throw std::runtime_error(static_cast<const char*>(errors->GetBufferPointer()));
    Check(hr, std::string("compiling ") + entry + " from " + file.u8string());
    return code;
}

bool TrySetColorSpace(IDXGISwapChain* swap, DXGI_COLOR_SPACE_TYPE space) {
    ComPtr<IDXGISwapChain3> swap3;
    UINT support = 0;
    return SUCCEEDED(swap->QueryInterface(IID_PPV_ARGS(&swap3))) &&
           SUCCEEDED(swap3->CheckColorSpaceSupport(space, &support)) &&
           (support & DXGI_SWAP_CHAIN_COLOR_SPACE_SUPPORT_FLAG_PRESENT) &&
           SUCCEEDED(swap3->SetColorSpace1(space));
}

void Run(const Options& options) {
    const std::string prefix = options.highRes ? "8k" : "2k";
    std::printf("using %s textures.\n", prefix.c_str());

    SetProcessDPIAware();
    ComScope com;
    Window window;

    ComPtr<IDXGISwapChain> swap;
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;

    DXGI_SWAP_CHAIN_DESC sd{};
    sd.BufferDesc.Width = kWidth;
    sd.BufferDesc.Height = kHeight;
    sd.BufferDesc.Format = DXGI_FORMAT_R16G16B16A16_FLOAT;
    sd.SampleDesc.Count = 1;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sd.BufferCount = 2;
    sd.OutputWindow = window.hwnd;
    sd.Windowed = TRUE;
    sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;

    auto createDevice = [&] {
        return D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0,
            nullptr, 0, D3D11_SDK_VERSION, &sd, &swap, &device, nullptr, &context);
    };
    bool swapIsFloat = true;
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

    bool hdrActive = false, sdrColorSpaceSet = false;
    float maxNits = 100.0f;
    int reportedCS = -1;

    if (swapIsFloat) {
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
            Check(swap->ResizeBuffers(2, kWidth, kHeight, DXGI_FORMAT_R8G8B8A8_UNORM, 0),
                  "ResizeBuffers(SDR)");
            swapIsFloat = false;
            sdrColorSpaceSet = TrySetColorSpace(swap.Get(), DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709);
        }
    }

    double effectiveMax = options.peakNits > 0.0 ? options.peakNits : maxNits;
    if (effectiveMax <= 100.0) effectiveMax = 1000.0;
    double paperWhite = options.paperWhite;
    if (hdrActive && paperWhite >= effectiveMax) paperWhite = std::max(80.0, effectiveMax * 0.75);

    std::printf("display state: reportedCS=%d maxNits=%.1f hdrActive=%d swapIsFloat=%d sdrColorSpaceSet=%d\n",
                reportedCS, maxNits, hdrActive, swapIsFloat, sdrColorSpaceSet);
    std::fflush(stdout);

    ComPtr<ID3D11Texture2D> backBuffer;
    Check(swap->GetBuffer(0, IID_PPV_ARGS(&backBuffer)), "GetBuffer");
    ComPtr<ID3D11RenderTargetView> backRtv;
    Check(device->CreateRenderTargetView(backBuffer.Get(), nullptr, &backRtv), "CreateRenderTargetView");

    D3D11_TEXTURE2D_DESC dd{};
    dd.Width = kWidth;
    dd.Height = kHeight;
    dd.MipLevels = dd.ArraySize = 1;
    dd.Format = DXGI_FORMAT_D24_UNORM_S8_UINT;
    dd.SampleDesc.Count = 1;
    dd.BindFlags = D3D11_BIND_DEPTH_STENCIL;
    ComPtr<ID3D11Texture2D> depth;
    Check(device->CreateTexture2D(&dd, nullptr, &depth), "CreateDepthTexture");
    ComPtr<ID3D11DepthStencilView> dsv;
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
        const std::fs::path dir = ExeDirectory() / "assets" / prefix;
        for (int i = 0; i < 6; ++i) {
            const std::string file = prefix + "_" + assets[i].name;
            std::printf("loading %s\n", file.c_str());
            std::fflush(stdout);
            textures[i] = LoadTexture(wic.Get(), device.Get(), context.Get(), dir / file, assets[i].srgb);
        }
    }

    ComPtr<ID3D11ShaderResourceView> skyTexture, moonNormalTexture;
    {
        ComPtr<IWICImagingFactory> wic;
        Check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                               IID_PPV_ARGS(&wic)), "create WIC factory");
        moonNormalTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
            ExeDirectory() / "assets" / prefix / (prefix + "_moon_normal.png"), false);
        const std::string file = "milkyway.png";
        std::printf("loading %s\n", file.c_str());
        std::fflush(stdout);
        skyTexture = LoadTexture(wic.Get(), device.Get(), context.Get(),
                                 ExeDirectory() / "assets" / "sky" / file, true);
    }

    const Target scene = MakeTarget(device.Get(), kWidth, kHeight);
    const Target bloomA = MakeTarget(device.Get(), kBloomWidth, kBloomHeight);
    const Target bloomB = MakeTarget(device.Get(), kBloomWidth, kBloomHeight);

    D3D11_SAMPLER_DESC samp{};
    samp.Filter = D3D11_FILTER_ANISOTROPIC;
    samp.AddressU = D3D11_TEXTURE_ADDRESS_WRAP;
    samp.AddressV = samp.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    samp.MaxAnisotropy = 16;
    samp.ComparisonFunc = D3D11_COMPARISON_NEVER;
    samp.MaxLOD = 1000.0f;
    ComPtr<ID3D11SamplerState> sampler;
    Check(device->CreateSamplerState(&samp, &sampler), "CreateSamplerState");

    const std::fs::path shaderFile = ExeDirectory() / "shaders.hlsl";
    auto makeVs = [&](const char* entry) {
        const auto code = Compile(shaderFile, entry, "vs_4_0");
        ComPtr<ID3D11VertexShader> shader;
        Check(device->CreateVertexShader(code->GetBufferPointer(), code->GetBufferSize(),
                                         nullptr, &shader), entry);
        return shader;
    };
    auto makePs = [&](const char* entry) {
        const auto code = Compile(shaderFile, entry, "ps_4_0");
        ComPtr<ID3D11PixelShader> shader;
        Check(device->CreatePixelShader(code->GetBufferPointer(), code->GetBufferSize(),
                                        nullptr, &shader), entry);
        return shader;
    };
    std::printf("compiling shaders ...\n");
    std::fflush(stdout);
    const auto vs = makeVs("vs"), skyVs = makeVs("skyVs");
    const auto ps = makePs("ps"), atmosPs = makePs("atmosPs"), skyPs = makePs("skyPs");
    const auto extractPs = makePs("bloomExtractPs"), blurHPs = makePs("bloomBlurHPs");
    const auto blurVPs = makePs("bloomBlurVPs"), toneMapPs = makePs("toneMapPs");

    D3D11_BLEND_DESC bd{};
    auto& rt = bd.RenderTarget[0];
    rt.BlendEnable = TRUE;
    rt.SrcBlend = D3D11_BLEND_ONE;
    rt.DestBlend = D3D11_BLEND_SRC1_COLOR;
    rt.BlendOp = rt.BlendOpAlpha = D3D11_BLEND_OP_ADD;
    rt.SrcBlendAlpha = D3D11_BLEND_ONE;
    rt.DestBlendAlpha = D3D11_BLEND_ZERO;
    rt.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    ComPtr<ID3D11BlendState> blend;
    Check(device->CreateBlendState(&bd, &blend), "CreateBlendState");

    D3D11_DEPTH_STENCIL_DESC ds{};
    ds.DepthEnable = TRUE;
    ds.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ZERO;
    ds.DepthFunc = D3D11_COMPARISON_LESS;
    ComPtr<ID3D11DepthStencilState> atmosDepth;
    Check(device->CreateDepthStencilState(&ds, &atmosDepth), "CreateDepthStencilState");

    D3D11_BUFFER_DESC cbd{};
    cbd.ByteWidth = sizeof(Constants);
    cbd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    ComPtr<ID3D11Buffer> cb;
    Check(device->CreateBuffer(&cbd, nullptr, &cb), "CreateBuffer");

    Constants constants{};
    constants.width = static_cast<float>(kWidth);
    constants.height = static_cast<float>(kHeight);
    constants.exposure = 1.0f;
    constants.hdrPeakRatio = hdrActive
        ? static_cast<float>(std::max(1.01654, effectiveMax / std::max(paperWhite, 80.0)))
        : static_cast<float>(1.0 / 0.983729);
    constants.scRgbScale = hdrActive ? static_cast<float>(paperWhite / 80.0) : 1.0f;
    constants.isHdr = hdrActive ? 1.0f : 0.0f;
    constants.encodeSrgb = swapIsFloat ? 0.0f : 1.0f;

    const D3D11_VIEWPORT mainViewport{0, 0, float(kWidth), float(kHeight), 0, 1};
    const D3D11_VIEWPORT bloomViewport{0, 0, float(kBloomWidth), float(kBloomHeight), 0, 1};
    const float black[4] = {0, 0, 0, 1};

    context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    context->VSSetConstantBuffers(0, 1, cb.GetAddressOf());
    context->PSSetConstantBuffers(0, 1, cb.GetAddressOf());
    context->PSSetSamplers(0, 1, sampler.GetAddressOf());
    ID3D11ShaderResourceView* views[6];
    for (int i = 0; i < 6; ++i) views[i] = textures[i].Get();
    context->PSSetShaderResources(0, 6, views);
    context->PSSetShaderResources(8, 1, skyTexture.GetAddressOf());
    context->PSSetShaderResources(9, 1, moonNormalTexture.GetAddressOf());

    auto setSrv = [&](UINT slot, ID3D11ShaderResourceView* srv) {
        context->PSSetShaderResources(slot, 1, &srv);
    };
    auto setTarget = [&](const ComPtr<ID3D11RenderTargetView>& rtv, ID3D11DepthStencilView* z) {
        context->OMSetRenderTargets(1, rtv.GetAddressOf(), z);
    };
    auto fullscreen = [&](const ComPtr<ID3D11PixelShader>& shader) {
        context->PSSetShader(shader.Get(), nullptr, 0);
        context->Draw(3, 0);
    };

    const auto start = std::chrono::steady_clock::now();
    float ev = 0.0f, lastTime = 0.0f;
    for (;;) {
        MSG msg;
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) return;
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }

        constants.time = std::chrono::duration<float>(std::chrono::steady_clock::now() - start).count();

        ev += (g_targetEv - ev) * (1.0f - std::exp(-(constants.time - lastTime) * 8.0f));
        lastTime = constants.time;
        constants.exposure = std::exp2(ev);
        context->UpdateSubresource(cb.Get(), 0, nullptr, &constants, 0, 0);

        context->RSSetViewports(1, &mainViewport);
        setTarget(scene.rtv, dsv.Get());
        context->ClearRenderTargetView(scene.rtv.Get(), black);
        context->ClearDepthStencilView(dsv.Get(), D3D11_CLEAR_DEPTH, 1.0f, 0);

        context->VSSetShader(skyVs.Get(), nullptr, 0);
        fullscreen(skyPs);

        context->VSSetShader(vs.Get(), nullptr, 0);
        context->PSSetShader(ps.Get(), nullptr, 0);
        context->Draw(kSphereVertices * 2, 0);

        context->PSSetShader(atmosPs.Get(), nullptr, 0);
        context->OMSetBlendState(blend.Get(), nullptr, 0xffffffff);
        context->OMSetDepthStencilState(atmosDepth.Get(), 0);
        context->Draw(kSphereVertices * 3, 0);
        context->OMSetBlendState(nullptr, nullptr, 0xffffffff);
        context->OMSetDepthStencilState(nullptr, 0);

        context->RSSetViewports(1, &bloomViewport);
        context->VSSetShader(skyVs.Get(), nullptr, 0);
        setTarget(bloomA.rtv, nullptr);
        setSrv(6, scene.srv.Get());
        fullscreen(extractPs);
        setSrv(6, nullptr);

        for (int pass = 0; pass < 2; ++pass) {
            setTarget(bloomB.rtv, nullptr);
            setSrv(7, bloomA.srv.Get());
            fullscreen(blurHPs);
            setSrv(7, nullptr);

            setTarget(bloomA.rtv, nullptr);
            setSrv(7, bloomB.srv.Get());
            fullscreen(blurVPs);
            setSrv(7, nullptr);
        }

        context->RSSetViewports(1, &mainViewport);
        setTarget(backRtv, nullptr);
        setSrv(6, scene.srv.Get());
        setSrv(7, bloomA.srv.Get());
        fullscreen(toneMapPs);
        setSrv(6, nullptr);
        setSrv(7, nullptr);

        Check(swap->Present(1, 0), "Present");
        if (IsIconic(window.hwnd)) Sleep(50);
    }
}

} // namespace

int wmain(int argc, wchar_t** argv) {
    try {
        Run(ParseArgs(argc, argv));
        return 0;
    } catch (const std::exception& e) {
        std::fprintf(stderr, "error: %s\n", e.what());
        return 1;
    }
}

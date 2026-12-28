#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#include <windows.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cwchar>
#include <stdexcept>
#include <string>

#include "renderer.h"

namespace {

constexpr UINT kWidth = 1920, kHeight = 1080;

struct Options {
    bool highRes = false;
    double paperWhite = 203.0;
    double peakNits = 0.0;
    bool satelliteView = true;
};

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
        else if (a == L"--no-satellite-view") o.satelliteView = false;
        else if (a == L"--paper-white" || a == L"-PaperWhite") o.paperWhite = number("--paper-white");
        else if (a == L"--peak-nits" || a == L"-PeakNits") o.peakNits = number("--peak-nits");
        else throw std::runtime_error(
            "unknown argument. usage: earth [--high-res] [--no-satellite-view] [--paper-white <nits>] [--peak-nits <nits>]");
    }
    if (!(o.paperWhite > 0.0)) throw std::runtime_error("--paper-white must be greater than zero.");
    if (!(o.peakNits >= 0.0)) throw std::runtime_error("--peak-nits cannot be negative.");
    return o;
}

std::filesystem::path ExeDirectory() {
    std::wstring buffer(32768, L'\0');
    const DWORD n = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (n == 0 || n >= buffer.size()) throw std::runtime_error("GetModuleFileName failed.");
    buffer.resize(n);
    return std::filesystem::path(buffer).parent_path();
}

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

void Run(const Options& options) {
    SetProcessDPIAware();
    Window window;

    RendererConfig config;
    config.width = kWidth;
    config.height = kHeight;
    config.rootDir = ExeDirectory();
    config.textureSet = options.highRes ? "8k" : "2k";
    config.paperWhite = options.paperWhite;
    config.peakNits = options.peakNits;
    config.satelliteView = options.satelliteView;
    std::printf("using %s textures.\n", config.textureSet.c_str());

    const std::unique_ptr<Renderer> renderer = D3D11RendererFactory(window.hwnd, config);

    const auto start = std::chrono::steady_clock::now();
    float ev = 0.0f;
    FrameState frame;
    for (;;) {
        MSG msg;
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) return;
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }

        const float time = std::chrono::duration<float>(std::chrono::steady_clock::now() - start).count();
        ev += (g_targetEv - ev) * (1.0f - std::exp(-(time - frame.time) * 8.0f));
        frame.time = time;
        frame.exposure = std::exp2(ev);
        renderer->Render(frame);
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

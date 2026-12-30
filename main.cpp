#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#include <windows.h>
#include <dwmapi.h>
#include <shellapi.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cwchar>
#include <fstream>
#include <stdexcept>
#include <string>

#include "ephemeris.h"
#include "loading_window.h"
#include "renderer.h"

namespace {

constexpr UINT kWidth = 1920, kHeight = 1080;

struct Options {
    bool highRes = false;
    double paperWhite = 203.0;
    double peakNits = 0.0;
    bool satelliteView = true;
    std::string date; // UTC
};

std::string CurrentUtcDate() {
    SYSTEMTIME st{};
    GetSystemTime(&st);
    char buf[32];
    std::snprintf(buf, sizeof(buf), "%04u-%02u-%02uT%02u:%02u:%02u",
                  static_cast<unsigned>(st.wYear),
                  static_cast<unsigned>(st.wMonth),
                  static_cast<unsigned>(st.wDay),
                  static_cast<unsigned>(st.wHour),
                  static_cast<unsigned>(st.wMinute),
                  static_cast<unsigned>(st.wSecond));
    return buf;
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
        else if (a == L"--no-satellite-view") o.satelliteView = false;
        else if (a == L"--date") {
            if (i + 1 >= argc) throw std::runtime_error("--date requires a UTC time, e.g. 2027-08-02T10:07:00.");
            o.date.clear();
            for (const wchar_t ch : std::wstring(argv[++i])) o.date += ch < 128 ? static_cast<char>(ch) : '?';
        }
        else if (a == L"--paper-white" || a == L"-PaperWhite") o.paperWhite = number("--paper-white");
        else if (a == L"--peak-nits" || a == L"-PeakNits") o.peakNits = number("--peak-nits");
        else throw std::runtime_error(
            "unknown argument. usage: earth [--high-res] [--no-satellite-view] [--date <utc>] [--paper-white <nits>] [--peak-nits <nits>]");
    }
    if (!(o.paperWhite > 0.0)) throw std::runtime_error("--paper-white must be greater than zero.");
    if (!(o.peakNits >= 0.0)) throw std::runtime_error("--peak-nits cannot be negative.");
    if (o.date.empty()) o.date = CurrentUtcDate();
    return o;
}

std::filesystem::path ExeDirectory() {
    std::wstring buffer(32768, L'\0');
    const DWORD n = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (n == 0 || n >= buffer.size()) throw std::runtime_error("GetModuleFileName failed.");
    buffer.resize(n);
    return std::filesystem::path(buffer).parent_path();
}

constexpr float kMinEv = -20.0f, kMaxEv = 22.0f, kEvPerNotch = 1.0f / 3.0f;
constexpr float kSunEv = -17.0f;
float g_targetEv = 0.0f, g_planetEv = 0.0f;

constexpr float kPi = 3.14159265f;
constexpr float kMaxPitch = 89.0f * kPi / 180.0f;
float g_maxZoom = 6.0f;
bool g_logoAvailable = false;
constexpr float kMinZoom = 1.0f, kZoomPerNotch = 1.15f;
constexpr float kRadiansPerPixel = 1.0f / 629.0f;
constexpr float kPlanetRadiansPerPixel = 1.0f / 250.0f;
constexpr float kSunRadiansPerPixel = 1.0f / 216.0f, kMaxSunZoom = 12.0f;
float g_targetYaw = 0.0f, g_targetPitch = 0.0f, g_targetZoom = 1.0f;
POINT g_lastMouse{};
bool g_dragging = false;
POINT g_pressed{};
int g_body = 0;
bool g_holdEarth = false, g_switched = false;
constexpr UINT kMenuEarth = 1, kMenuMoon = 2, kMenuSun = 3, kMenuMercury = 4, kMenuVenus = 5, kMenuHold = 10;

void Select(HWND hwnd, UINT id) {
    if (id == kMenuHold) {
        g_holdEarth = !g_holdEarth;
        CheckMenuItem(GetMenu(hwnd), kMenuHold, g_holdEarth ? MF_CHECKED : MF_UNCHECKED);
    } else {
        const int body = static_cast<int>(id - kMenuEarth);
        if (body == 2 && g_body != 2) { g_planetEv = g_targetEv; g_targetEv = kSunEv; }
        if (body != 2 && g_body == 2) g_targetEv = g_planetEv;
        g_body = body;
        CheckMenuRadioItem(GetMenu(hwnd), kMenuEarth, kMenuVenus, id, MF_BYCOMMAND);
    }
    g_targetYaw = g_targetPitch = 0.0f;
    g_targetZoom = 1.0f;
    g_switched = true;
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_CLOSE || (msg == WM_KEYDOWN && wp == VK_ESCAPE)) {
        PostQuitMessage(0);
        return 0;
    }
    if (msg == WM_MOUSEWHEEL) {
        const float notches = static_cast<float>(GET_WHEEL_DELTA_WPARAM(wp)) / WHEEL_DELTA;
        if (GET_KEYSTATE_WPARAM(wp) & MK_SHIFT) {
            const float maxZoom = g_body == 2 ? kMaxSunZoom : g_body == 0 ? g_maxZoom : 8.0f;
            g_targetZoom = std::fmax(kMinZoom, std::fmin(maxZoom,
                g_targetZoom * std::pow(kZoomPerNotch, notches)));
        } else {
            g_targetEv = std::fmax(kMinEv, std::fmin(kMaxEv, g_targetEv + notches * kEvPerNotch));
        }
        return 0;
    }
    if (msg == WM_COMMAND) {
        Select(hwnd, LOWORD(wp));
        return 0;
    }
    if (msg == WM_KEYDOWN && wp >= '1' && wp <= '5') {
        Select(hwnd, kMenuEarth + static_cast<UINT>(wp - '1'));
        return 0;
    }
    if (msg == WM_MBUTTONDOWN) {
        if (wp & MK_SHIFT) {
            g_targetYaw = std::round(g_targetYaw / (2.0f * kPi)) * 2.0f * kPi;
            g_targetPitch = 0.0f;
            g_targetZoom = 1.0f;
        } else {
            g_targetEv = g_body == 2 ? kSunEv : 0.0f;
        }
        return 0;
    }
    const POINT p{static_cast<short>(LOWORD(lp)), static_cast<short>(HIWORD(lp))};
    if (msg == WM_LBUTTONDOWN) {
        SetCapture(hwnd);
        g_dragging = true;
        g_pressed = g_lastMouse = p;
        return 0;
    }
    if (msg == WM_MOUSEMOVE && g_dragging) {
        const float perPixel = g_body == 2 ? kSunRadiansPerPixel
                             : g_body >= 3 ? kPlanetRadiansPerPixel : kRadiansPerPixel;
        const float scale = perPixel / g_targetZoom;
        g_targetYaw -= static_cast<float>(p.x - g_lastMouse.x) * scale;
        const float pitchDirection = g_body == 0 ? -1.0f : 1.0f;
        g_targetPitch = std::fmax(-kMaxPitch, std::fmin(kMaxPitch,
            g_targetPitch + pitchDirection * static_cast<float>(p.y - g_lastMouse.y) * scale));
        g_lastMouse = p;
        return 0;
    }
    if (msg == WM_LBUTTONUP) {
        const bool click = std::abs(p.x - g_pressed.x) < 4 && std::abs(p.y - g_pressed.y) < 4;
        ReleaseCapture();
        if (click && g_body == 0 && g_logoAvailable && g_targetZoom > 5.0f && p.x >= 10 && p.x < 150 &&
            p.y >= static_cast<int>(kHeight) - 46 && p.y < static_cast<int>(kHeight) - 10) {
            ShellExecuteW(nullptr, L"open", L"https://www.maptiler.com", nullptr, nullptr, SW_SHOWNORMAL);
        }
        return 0;
    }
    if (msg == WM_CAPTURECHANGED) g_dragging = false;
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
        HMENU bodies = CreatePopupMenu(), bar = CreateMenu();
        AppendMenuW(bodies, MF_STRING, kMenuEarth, L"&Earth\t1");
        AppendMenuW(bodies, MF_STRING, kMenuMoon, L"&Moon\t2");
        AppendMenuW(bodies, MF_STRING, kMenuSun, L"&Sun\t3");
        AppendMenuW(bodies, MF_STRING, kMenuMercury, L"Me&rcury\t4");
        AppendMenuW(bodies, MF_STRING, kMenuVenus, L"&Venus\t5");
        AppendMenuW(bodies, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(bodies, MF_STRING, kMenuHold, L"&Keep Earth in frame (Moon view)");
        AppendMenuW(bar, MF_POPUP, reinterpret_cast<UINT_PTR>(bodies), L"&Body");
        CheckMenuRadioItem(bar, kMenuEarth, kMenuVenus, kMenuEarth, MF_BYCOMMAND);
        RECT r{0, 0, static_cast<LONG>(kWidth), static_cast<LONG>(kHeight)};
        AdjustWindowRect(&r, style, TRUE);
        const int w = r.right - r.left, h = r.bottom - r.top;
        RECT work{};
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
        const int x = work.left + std::max(0L, (work.right - work.left - w) / 2);
        const int y = work.top + std::max(0L, (work.bottom - work.top - h) / 2);
        hwnd = CreateWindowExW(0, wc.lpszClassName, L"Space Simulator", style,
                               x, y, w, h, nullptr, bar, wc.hInstance, nullptr);
        if (!hwnd) throw std::runtime_error("CreateWindow failed.");
    }

    void Reveal(Renderer& renderer, const FrameState& frame) {
        auto cloak = [this](BOOL on) { DwmSetWindowAttribute(hwnd, DWMWA_CLOAK, &on, sizeof on); };
        cloak(TRUE);
        ShowWindow(hwnd, SW_SHOW);
        renderer.Render(frame);
        DwmFlush();
        cloak(FALSE);
    }
    ~Window() { if (hwnd) DestroyWindow(hwnd); }
};

std::string ReadApiKey(const std::filesystem::path& file) {
    if (!std::filesystem::exists(file)) {
        std::ofstream(file) << "; Free key: https://cloud.maptiler.com/account/keys/\nmaptiler_api_key=\n";
    }
    std::ifstream in(file);
    for (std::string line; std::getline(in, line);) {
        if (line.rfind("\xEF\xBB\xBF", 0) == 0) line.erase(0, 3);
        const auto equals = line.find('=');
        if (equals == std::string::npos) continue;
        auto trim = [](std::string text) {
            text.erase(0, text.find_first_not_of(" \t\"'"));
            text.erase(text.find_last_not_of(" \t\r\"'") + 1);
            return text;
        };
        if (trim(line.substr(0, equals)) == "maptiler_api_key") return trim(line.substr(equals + 1));
    }
    return {};
}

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
    config.mapApiKey = ReadApiKey(config.rootDir / "settings.ini");
    if (!config.mapApiKey.empty()) g_maxZoom = 4000.0f;
    g_logoAvailable = !config.mapApiKey.empty() &&
                      std::filesystem::exists(config.rootDir / "assets" / "maptiler_logo.png");
    std::printf("using %s textures.\n", config.textureSet.c_str());
    ephemeris::Load(config.rootDir / "assets" / "kernels", options.date);
    std::printf("start date: %s UTC\n", options.date.c_str());

    const char* problem = config.mapApiKey.empty() ? "no API key in settings.ini"
                        : !g_logoAvailable ? "assets/maptiler_logo.png is missing" : nullptr;
    std::printf("map imagery: %s (settings read from %s)\n", problem ? problem : "enabled",
                (config.rootDir / "settings.ini").string().c_str());
    if (problem) SetWindowTextA(window.hwnd, (std::string("Space Simulator - map off: ") + problem).c_str());

    std::unique_ptr<Renderer> renderer;
    FrameState frame;
    {
        LoadingWindow loading(L"Space Simulator");
        config.onLoading = [&](std::size_t done, std::size_t total, const char* status) {
            return loading.Update(done, total, status);
        };
        renderer = D3D11RendererFactory(window.hwnd, config);
        window.Reveal(*renderer, frame);
    }

    const auto start = std::chrono::steady_clock::now();
    float ev = 0.0f;
    for (;;) {
        MSG msg;
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) return;
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }

        const float time = std::chrono::duration<float>(std::chrono::steady_clock::now() - start).count();
        const float ease = 1.0f - std::exp(-(time - frame.time) * 8.0f);
        ev += (g_targetEv - ev) * ease;
        frame.cameraYaw += (g_targetYaw - frame.cameraYaw) * ease;
        frame.cameraPitch += (g_targetPitch - frame.cameraPitch) * ease;
        frame.zoom += (g_targetZoom - frame.zoom) * ease;
        frame.time = time;
        if (g_switched) {
            g_switched = false;
            if ((frame.body == 2) != (g_body == 2)) ev = g_targetEv;
            frame.body = g_body;
            frame.holdEarth = g_holdEarth;
            frame.anchorTime = time;
            frame.cameraYaw = frame.cameraPitch = 0.0f;
            frame.zoom = 1.0f;
        }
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
    } catch (const LoadCancelled&) {
        return 0;
    } catch (const std::exception& e) {
        std::fprintf(stderr, "error: %s\n", e.what());
        return 1;
    }
}

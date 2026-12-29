#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#include "loading_window.h"

#include <commctrl.h>

#include <algorithm>
#include <cstring>
#include <stdexcept>

LoadingWindow::LoadingWindow(const wchar_t* title) {
    INITCOMMONCONTROLSEX controls{sizeof controls, ICC_PROGRESS_CLASS};
    InitCommonControlsEx(&controls);

    WNDCLASSW wc{};
    wc.lpfnWndProc = Proc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    wc.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_BTNFACE + 1);
    wc.lpszClassName = L"EarthSimulatorLoading";
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
        throw std::runtime_error("RegisterClass failed.");

    HDC screen = GetDC(nullptr);
    const int dpi = GetDeviceCaps(screen, LOGPIXELSX);
    ReleaseDC(nullptr, screen);
    auto px = [dpi](int value) { return MulDiv(value, dpi, 96); };

    const DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU;
    RECT r{0, 0, px(360), px(84)};
    AdjustWindowRect(&r, style, FALSE);
    const int w = r.right - r.left, h = r.bottom - r.top;
    RECT work{};
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    const int x = work.left + std::max(0L, (work.right - work.left - w) / 2);
    const int y = work.top + std::max(0L, (work.bottom - work.top - h) / 2);

    hwnd = CreateWindowExW(0, wc.lpszClassName, title, style, x, y, w, h, nullptr, nullptr, wc.hInstance, nullptr);
    if (!hwnd) throw std::runtime_error("CreateWindow failed.");
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
    label = CreateWindowExW(0, L"STATIC", L"Starting...", WS_CHILD | WS_VISIBLE,
                            px(16), px(16), px(328), px(20), hwnd, nullptr, wc.hInstance, nullptr);
    bar = CreateWindowExW(0, PROGRESS_CLASSW, nullptr, WS_CHILD | WS_VISIBLE,
                          px(16), px(44), px(328), px(20), hwnd, nullptr, wc.hInstance, nullptr);
    NONCLIENTMETRICSW metrics{};
    metrics.cbSize = sizeof metrics;
    if (SystemParametersInfoW(SPI_GETNONCLIENTMETRICS, sizeof metrics, &metrics, 0)) {
        font = CreateFontIndirectW(&metrics.lfMessageFont);
        SendMessageW(label, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);
    }
    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);
}

LoadingWindow::~LoadingWindow() {
    if (hwnd) DestroyWindow(hwnd);
    if (font) DeleteObject(font);
}

LRESULT CALLBACK LoadingWindow::Proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_CLOSE) {
        if (auto* self = reinterpret_cast<LoadingWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA)))
            self->cancelled = true;
        ShowWindow(hwnd, SW_HIDE);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

bool LoadingWindow::Update(std::size_t done, std::size_t total, const char* status) {
    char shown[128]{};
    GetWindowTextA(label, shown, sizeof shown);
    if (std::strcmp(shown, status) != 0) SetWindowTextA(label, status);
    SendMessageW(bar, PBM_SETRANGE32, 0, static_cast<LPARAM>(total));
    SendMessageW(bar, PBM_SETPOS, static_cast<WPARAM>(done), 0);

    MSG msg;
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        if (msg.message == WM_QUIT || (msg.message == WM_KEYDOWN && msg.wParam == VK_ESCAPE)) {
            cancelled = true;
            ShowWindow(hwnd, SW_HIDE);
            continue;
        }
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return !cancelled;
}

#pragma once
#include <windows.h>
#include <cstddef>

class LoadingWindow {
public:
    explicit LoadingWindow(const wchar_t* title);
    ~LoadingWindow();
    LoadingWindow(const LoadingWindow&) = delete;
    LoadingWindow& operator=(const LoadingWindow&) = delete;

    bool Update(std::size_t done, std::size_t total, const char* status);

private:
    static LRESULT CALLBACK Proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    HWND hwnd = nullptr, label = nullptr, bar = nullptr;
    HFONT font = nullptr;
    bool cancelled = false;
};

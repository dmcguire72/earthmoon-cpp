#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#include <windows.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwctype>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

#include "camera.h"
#include "export.h"

using Microsoft::WRL::ComPtr;

namespace {

constexpr double kDegrees = camera::kPi / 180.0;
constexpr int kWarmupFrames = 90;
constexpr double kMapWaitMs = 60000;

enum class Format { Png, Jxr, Avif, Video };

std::wstring Extension(const std::filesystem::path& file) {
    std::wstring e = file.extension().wstring();
    for (wchar_t& c : e) c = static_cast<wchar_t>(std::towlower(c));
    return e;
}

Format FormatOf(const ExportOptions& o) {
    const std::wstring e = Extension(o.output);
    if (e == L".mp4" || e == L".mkv" || e == L".mov") return Format::Video;
    if (e == L".png") {
        if (o.hdr) throw std::runtime_error("PNG is SDR only; use .jxr or .avif for an HDR still.");
        return Format::Png;
    }
    if (e == L".jxr") return Format::Jxr;
    if (e == L".avif") {
        if (!o.hdr) throw std::runtime_error(".avif stills are for HDR; add --hdr, or use .png.");
        return Format::Avif;
    }
    throw std::runtime_error("--render needs a file ending in .png, .jxr, .avif, .mp4, .mkv or .mov.");
}

void Aim(FrameState& f, double latitude, double longitude) {
    using namespace camera;
    const double lat = latitude * kDegrees, lon = longitude * kDegrees;
    if (f.body == 0) {
        const double flat = 6356.752 / 6378.137;
        f.cameraYaw = static_cast<float>(std::remainder(lon + 75.2 * kDegrees, kTau));
        f.cameraPitch = static_cast<float>(-std::atan(flat * flat * std::tan(lat)));
        return;
    }
    const double now = f.time * kTimeScale;
    auto yawTo = [](double a) { return static_cast<float>(std::remainder(a, kTau)); };
    if (f.body == 1) {
        const SunFrame m = ephemeris::Sky(now).moonBody;
        auto axis = [&](double a, double b, double c) {
            return std::cos(lat) * (std::cos(lon) * a + std::sin(lon) * c) + std::sin(lat) * b;
        };
        const Vec3 d{axis(m.e0.x, m.axis.x, m.e90.x), axis(m.e0.y, m.axis.y, m.e90.y),
                     axis(m.e0.z, m.axis.z, m.e90.z)};
        const Vec3 ref = ephemeris::Sky(f.anchorTime * kTimeScale).moon;
        f.cameraYaw = yawTo(std::atan2(d.x, -d.z) - std::atan2(ref.x, -ref.z) - 0.19);
        f.cameraPitch = static_cast<float>(std::asin(std::clamp(d.y, -1.0, 1.0)) -
                                           std::asin(ref.y / std::sqrt(dot(ref, ref))));
        return;
    }

    SunFrame body;
    Vec3 toEarth;
    if (f.body == 2) {
        const SkyState sky = ephemeris::Sky(now);
        body = sky.sunBody;
        toEarth = {-sky.toSun.x, -sky.toSun.y, -sky.toSun.z};
    } else {
        const PlanetState p = ephemeris::Planet(f.body, now);
        body = p.body;
        toEarth = p.toEarth;
    }
    f.cameraYaw = yawTo(lon - std::atan2(dot(toEarth, body.e90), dot(toEarth, body.e0)));
    f.cameraPitch = static_cast<float>(lat - std::asin(std::clamp(dot(toEarth, body.axis), -1.0, 1.0)));
}

std::filesystem::path FindFfmpeg(const std::filesystem::path& given) {
    if (!given.empty()) {
        if (!std::filesystem::is_regular_file(given))
            throw std::runtime_error("no ffmpeg at " + given.u8string());
        return given;
    }
    std::wstring found(32768, L'\0');
    const DWORD n = SearchPathW(nullptr, L"ffmpeg.exe", nullptr, static_cast<DWORD>(found.size()),
                                found.data(), nullptr);
    if (n == 0 || n >= found.size())
        throw std::runtime_error("this output needs ffmpeg: install it and put it on PATH, "
                                 "or pass --ffmpeg <path to ffmpeg.exe>.");
    found.resize(n);
    return found;
}

class Encoder {
public:
    Encoder(const std::filesystem::path& program, const std::wstring& arguments) {
        SECURITY_ATTRIBUTES inherit{sizeof inherit, nullptr, TRUE};
        HANDLE read = nullptr;
        if (!CreatePipe(&read, &pipe, &inherit, 1 << 20)) throw std::runtime_error("CreatePipe failed.");
        SetHandleInformation(pipe, HANDLE_FLAG_INHERIT, 0);
        STARTUPINFOW startup{};
        startup.cb = sizeof startup;
        startup.dwFlags = STARTF_USESTDHANDLES;
        startup.hStdInput = read;
        startup.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
        startup.hStdError = GetStdHandle(STD_ERROR_HANDLE);
        std::wstring command = L"\"" + program.wstring() + L"\" " + arguments;
        const BOOL started = CreateProcessW(program.c_str(), command.data(), nullptr, nullptr, TRUE, 0,
                                            nullptr, nullptr, &startup, &process);
        CloseHandle(read);
        if (!started) {
            CloseHandle(pipe);
            throw std::runtime_error("could not start ffmpeg.");
        }
    }

    void Write(const std::vector<std::uint8_t>& frame) {
        for (std::size_t done = 0; done < frame.size();) {
            DWORD wrote = 0;
            const DWORD chunk = static_cast<DWORD>(std::min<std::size_t>(frame.size() - done, 1 << 20));
            if (!WriteFile(pipe, frame.data() + done, chunk, &wrote, nullptr))
                throw std::runtime_error("ffmpeg stopped early; its message is above.");
            done += wrote;
        }
    }

    void Finish() {
        CloseHandle(pipe);
        pipe = nullptr;
        WaitForSingleObject(process.hProcess, INFINITE);
        DWORD code = 1;
        GetExitCodeProcess(process.hProcess, &code);
        if (code != 0) throw std::runtime_error("ffmpeg failed; its message is above.");
    }

    ~Encoder() {
        if (pipe) {
            CloseHandle(pipe);
            WaitForSingleObject(process.hProcess, INFINITE);
        }
        CloseHandle(process.hThread);
        CloseHandle(process.hProcess);
    }
    Encoder(const Encoder&) = delete;
    Encoder& operator=(const Encoder&) = delete;

private:
    HANDLE pipe = nullptr;
    PROCESS_INFORMATION process{};
};

float Half(std::uint16_t h) {
    const int exponent = (h >> 10) & 31, mantissa = h & 1023;
    float v = exponent == 0  ? std::ldexp(float(mantissa), -24)
              : exponent == 31 ? (mantissa ? 0.0f : 65504.0f)
                               : std::ldexp(float(mantissa + 1024), exponent - 25);
    return (h & 0x8000) ? -v : v;
}

class PqConverter {
public:
    PqConverter() : halves(65536), pq(65536) {
        for (int i = 0; i < 65536; ++i) halves[i] = Half(static_cast<std::uint16_t>(i)) * 80.0f;
        const double m1 = 1305.0 / 8192, m2 = 2523.0 / 32, c1 = 107.0 / 128, c2 = 2413.0 / 128, c3 = 2392.0 / 128;
        for (int i = 0; i < 65536; ++i) {
            const double y = std::pow(i / 65535.0, 4.0), p = std::pow(y, m1);
            pq[i] = static_cast<std::uint16_t>(std::pow((c1 + c2 * p) / (1 + c3 * p), m2) * 65535.0 + 0.5);
        }
    }

    void Convert(const std::vector<std::uint8_t>& in, std::vector<std::uint8_t>& out) const {
        const std::size_t pixels = in.size() / 8;
        out.resize(pixels * 6);
        const auto* src = reinterpret_cast<const std::uint16_t*>(in.data());
        auto* dst = reinterpret_cast<std::uint16_t*>(out.data());
        auto encode = [this](float nits) {
            const float y = std::min(std::max(nits, 0.0f) / 10000.0f, 1.0f);
            return pq[static_cast<int>(std::sqrt(std::sqrt(y)) * 65535.0f + 0.5f)];
        };
        for (std::size_t i = 0; i < pixels; ++i, src += 4, dst += 3) {
            const float r = halves[src[0]], g = halves[src[1]], b = halves[src[2]];
            dst[0] = encode(0.627404f * r + 0.329283f * g + 0.043313f * b);
            dst[1] = encode(0.069097f * r + 0.919540f * g + 0.011362f * b);
            dst[2] = encode(0.016391f * r + 0.088013f * g + 0.895595f * b);
        }
    }

private:
    std::vector<float> halves;
    std::vector<std::uint16_t> pq;
};

void SaveStill(const std::filesystem::path& file, UINT width, UINT height, bool hdr,
               std::vector<std::uint8_t>& pixels) {
    bool created = false;
    auto check = [&](HRESULT hr) {
        if (SUCCEEDED(hr)) return;
        std::error_code ignored;
        if (created) std::filesystem::remove(file, ignored);
        char code[16];
        std::snprintf(code, sizeof code, "0x%08lX", static_cast<unsigned long>(hr));
        throw std::runtime_error("could not write " + file.u8string() + " (" + code + ")");
    };
    const bool jxr = Extension(file) == L".jxr";
    ComPtr<IWICImagingFactory> wic;
    check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)));
    ComPtr<IWICBitmapEncoder> encoder;
    check(wic->CreateEncoder(jxr ? GUID_ContainerFormatWmp : GUID_ContainerFormatPng, nullptr, &encoder));
    ComPtr<IWICStream> stream;
    check(wic->CreateStream(&stream));
    check(stream->InitializeFromFilename(file.c_str(), GENERIC_WRITE));
    created = true;
    check(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache));
    ComPtr<IWICBitmapFrameEncode> frame;
    check(encoder->CreateNewFrame(&frame, nullptr));
    check(frame->Initialize(nullptr));
    check(frame->SetSize(width, height));

    const WICPixelFormatGUID source = hdr ? GUID_WICPixelFormat64bppRGBAHalf : GUID_WICPixelFormat32bppRGBA;
    const UINT stride = width * (hdr ? 8 : 4);
    ComPtr<IWICBitmap> bitmap;
    check(wic->CreateBitmapFromMemory(width, height, source, stride, static_cast<UINT>(pixels.size()),
                                      pixels.data(), &bitmap));
    WICPixelFormatGUID format = hdr ? GUID_WICPixelFormat64bppRGBAHalf : GUID_WICPixelFormat24bppBGR;
    check(frame->SetPixelFormat(&format));
    ComPtr<IWICFormatConverter> converter;
    IWICBitmapSource* out = bitmap.Get();
    if (format != source) {
        check(wic->CreateFormatConverter(&converter));
        check(converter->Initialize(bitmap.Get(), format, WICBitmapDitherTypeNone, nullptr, 0,
                                    WICBitmapPaletteTypeCustom));
        out = converter.Get();
    }
    check(frame->WriteSource(out, nullptr));
    check(frame->Commit());
    check(encoder->Commit());
}

std::wstring EncoderArguments(const RendererConfig& config, const ExportOptions& o, Format format) {
    const std::wstring size = std::to_wstring(config.width) + L"x" + std::to_wstring(config.height);
    std::wstring a = L"-hide_banner -loglevel warning -y -f rawvideo -pix_fmt ";
    a += o.hdr ? L"rgb48le" : L"rgba";
    a += L" -video_size " + size + L" -framerate " + std::to_wstring(o.fps) + L" -i pipe:0 ";

    const std::wstring hdrTags = L",setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc:range=tv ";
    if (format == Format::Avif) {
        a += L"-vf scale=out_color_matrix=bt2020:out_range=tv,format=yuv444p10le" + hdrTags +
             L"-frames:v 1 -c:v libaom-av1 -still-picture 1 -crf 10 -cpu-used 6 ";
    } else if (o.hdr) {
        const long peak = std::lround(config.peakNits > 0.0 ? config.peakNits : 1000.0);
        a += L"-vf scale=out_color_matrix=bt2020:out_range=tv,format=yuv420p10le" + hdrTags +
             L"-c:v libx265 -preset medium -crf 16 -tag:v hvc1 "
             L"-x265-params colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:range=limited:"
             L"hdr10=1:repeat-headers=1:master-display=G(13250,34500)B(7500,3000)R(34000,16000)"
             L"WP(15635,16450)L(" + std::to_wstring(peak * 10000) + L",1) ";
    } else {
        a += L"-vf scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,"
             L"setparams=color_primaries=bt709:color_trc=iec61966-2-1:colorspace=bt709:range=tv "
             L"-c:v libx264 -preset medium -crf 16 ";
    }
    if (format == Format::Video && Extension(o.output) != L".mkv") a += L"-movflags +faststart ";
    return a + L"\"" + std::filesystem::absolute(o.output).wstring() + L"\"";
}

}  // namespace

void RunExport(RendererConfig config, const ExportOptions& o) {
    const Format format = FormatOf(o);
    const bool video = format == Format::Video;
    if ((video || format == Format::Avif) && (config.width % 2 || config.height % 2))
        throw std::runtime_error("--size needs an even width and height for this output.");

    std::filesystem::path ffmpeg;
    if (video || format == Format::Avif) ffmpeg = FindFfmpeg(o.ffmpeg);
    const auto folder = std::filesystem::absolute(o.output).parent_path();
    if (!std::filesystem::is_directory(folder))
        throw std::runtime_error("no such folder: " + folder.u8string());

    struct Com {
        bool owned = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
        ~Com() { if (owned) CoUninitialize(); }
    } com;

    config.offscreen = true;
    config.offscreenHdr = o.hdr;
    auto renderer = D3D11RendererFactory(nullptr, config);

    FrameState frame;
    frame.body = o.body;
    frame.zoom = static_cast<float>(o.zoom);
    frame.exposure = static_cast<float>(std::exp2(o.ev));
    auto place = [&](double videoSeconds) {
        frame.time = static_cast<float>(videoSeconds * o.speed / camera::kTimeScale);
        if (o.aim) Aim(frame, o.latitude, o.longitude);
    };

    const int warmup = o.body <= 1 ? kWarmupFrames : 1;
    double clock = 0.0;
    place(0.0);
    for (int i = 0; i < warmup; ++i, clock += 1.0 / 60.0) {
        frame.animation = static_cast<float>(clock);
        renderer->Render(frame);
    }

    const long total = video ? std::max(1L, std::lround(o.duration * o.fps)) : 1L;
    std::unique_ptr<Encoder> encoder;
    if (video || format == Format::Avif)
        encoder = std::make_unique<Encoder>(ffmpeg, EncoderArguments(config, o, format));
    const PqConverter pq;
    std::vector<std::uint8_t> pixels, converted;

    for (long n = 0; n < total; ++n, clock += 1.0 / o.fps) {
        place(n / o.fps);
        frame.animation = static_cast<float>(clock);
        renderer->Render(frame);
        if (renderer->Busy()) {
            const ULONGLONG start = GetTickCount64();
            while (renderer->Busy() && GetTickCount64() - start < kMapWaitMs) {
                Sleep(50);
                renderer->Render(frame);
            }
            renderer->Render(frame);
        }
        renderer->ReadFrame(pixels);
        if (!encoder) {
            SaveStill(o.output, config.width, config.height, o.hdr, pixels);
        } else if (o.hdr) {
            pq.Convert(pixels, converted);
            encoder->Write(converted);
        } else {
            encoder->Write(pixels);
        }
        if (video && (n % 30 == 29 || n + 1 == total)) {
            std::printf("frame %ld of %ld\n", n + 1, total);
            std::fflush(stdout);
        }
    }
    if (encoder) encoder->Finish();
    std::printf("saved %s\n", std::filesystem::absolute(o.output).u8string().c_str());
}

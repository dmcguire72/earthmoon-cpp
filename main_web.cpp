#include <emscripten.h>
#include <emscripten/html5.h>
#include <webgpu/webgpu_cpp.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <stdexcept>
#include <string>

#include "renderer.h"
#include "renderer_webgpu.h"

EM_JS_DEPS(earth_main, "$UTF8ToString");

EM_JS(int, QueryIs8k, (), {
    return new URLSearchParams(location.search).get("res") === "8k";
});
EM_JS(int, QueryNoSatelliteView, (), {
    return new URLSearchParams(location.search).has("no-satellite-view");
});
EM_JS(double, QueryNumber, (const char* name, double fallback), {
    const text = new URLSearchParams(location.search).get(UTF8ToString(name));
    return text === null ? fallback : Number(text);
});
EM_JS(int, DisplayIsHdr, (), { return matchMedia("(dynamic-range: high)").matches; });
EM_JS(void, ShowStatus, (const char* text), {
    const element = document.getElementById("status");
    if (element) element.textContent = UTF8ToString(text);
});

EM_JS(void, LoadImages, (const char* prefixPtr), {
    const p = UTF8ToString(prefixPtr);
    const set = (name) => `assets/${p}/${p}_${name}.png`;
    const urls = [set("earth_day"), set("moon"), set("earth_night"), set("earth_water"),
                  set("earth_clouds"), set("earth_normal"), set("moon_normal"),
                  "assets/sky/milkyway.webp"];
    let done = 0;
    Promise.all(urls.map(async (url) => {
        const response = await fetch(url);
        if (!response.ok) throw new Error(`missing asset: ${url} (HTTP ${response.status})`);
        const image = await createImageBitmap(await response.blob(),
            { colorSpaceConversion: "none", premultiplyAlpha: "none" });
        const status = document.getElementById("status");
        if (status) status.textContent = `Loading textures (${++done} of ${urls.length})`;
        return image;
    })).then((images) => {
        Module.earthImages = images;
        _OnImagesLoaded();
    }).catch((error) => {
        console.error(error);
        const status = document.getElementById("status");
        if (status) status.textContent = error.message;
    });
});

namespace {

constexpr uint32_t kWidth = 1920, kHeight = 1080;
constexpr float kMinEv = -3.0f, kMaxEv = 10.0f, kEvPerNotch = 1.0f / 3.0f;

RendererConfig config;
WebGPUWindow window;
std::unique_ptr<Renderer> renderer;
float targetEv = 0.0f, ev = 0.0f;
double start = 0.0;
FrameState frame;

void Fail(const std::string& message) {
    std::fprintf(stderr, "error: %s\n", message.c_str());
    ShowStatus(message.c_str());
    emscripten_cancel_main_loop();
}

bool OnWheel(int, const EmscriptenWheelEvent* e, void*) {
    const double perNotch = e->deltaMode == DOM_DELTA_PIXEL ? 100.0
                          : e->deltaMode == DOM_DELTA_LINE ? 3.0 : 1.0;
    const float notches = static_cast<float>(-e->deltaY / perNotch);
    targetEv = std::fmax(kMinEv, std::fmin(kMaxEv, targetEv + notches * kEvPerNotch));
    return true;
}

bool OnMouseDown(int, const EmscriptenMouseEvent* e, void*) {
    if (e->button != 1) return false;
    targetEv = 0.0f;
    return true;
}

void Frame() {
    const float time = static_cast<float>((emscripten_get_now() - start) / 1000.0);
    ev += (targetEv - ev) * (1.0f - std::exp(-(time - frame.time) * 8.0f));
    frame.time = time;
    frame.exposure = std::exp2(ev);
    renderer->Render(frame);
}

} // namespace

extern "C" EMSCRIPTEN_KEEPALIVE void OnImagesLoaded() {
    try {
        renderer = WebGPURendererFactory(&window, config);
    } catch (const std::exception& e) {
        Fail(e.what());
        return;
    }
    ShowStatus("");
    emscripten_set_wheel_callback("#canvas", nullptr, false, OnWheel);
    emscripten_set_mousedown_callback("#canvas", nullptr, false, OnMouseDown);
    start = emscripten_get_now();
    emscripten_set_main_loop(Frame, 0, false);
}

int main() {
    config.width = kWidth;
    config.height = kHeight;
    config.rootDir = "/";
    config.textureSet = QueryIs8k() ? "8k" : "2k";
    config.paperWhite = QueryNumber("paperWhite", 203.0);
    config.peakNits = QueryNumber("peakNits", 0.0);
    config.satelliteView = !QueryNoSatelliteView();
    if (!(config.paperWhite > 0.0)) return Fail("paperWhite must be greater than zero."), 1;
    if (!(config.peakNits >= 0.0)) return Fail("peakNits cannot be negative."), 1;
    window.hdr = DisplayIsHdr();

    window.instance = wgpu::CreateInstance();
    if (!window.instance) return Fail("This browser does not support WebGPU."), 1;

    wgpu::RequestAdapterOptions options;
    options.powerPreference = wgpu::PowerPreference::HighPerformance;
    window.instance.RequestAdapter(
        &options, wgpu::CallbackMode::AllowSpontaneous,
        [](wgpu::RequestAdapterStatus status, wgpu::Adapter adapter, wgpu::StringView) {
            if (status != wgpu::RequestAdapterStatus::Success)
                return Fail("No WebGPU adapter. Try a current browser with hardware acceleration on.");

            static wgpu::FeatureName features[2];
            size_t count = 0;
            for (auto feature : {wgpu::FeatureName::DualSourceBlending,
                                 wgpu::FeatureName::Float32Filterable})
                if (adapter.HasFeature(feature)) features[count++] = feature;
            wgpu::DeviceDescriptor desc;
            desc.requiredFeatureCount = count;
            desc.requiredFeatures = features;
            window.adapter = adapter;
            desc.SetDeviceLostCallback(
                wgpu::CallbackMode::AllowSpontaneous,
                [](const wgpu::Device&, wgpu::DeviceLostReason reason, wgpu::StringView) {
                    if (reason != wgpu::DeviceLostReason::Destroyed)
                        Fail("The GPU device was lost. Reload the page.");
                });
            desc.SetUncapturedErrorCallback(
                [](const wgpu::Device&, wgpu::ErrorType, wgpu::StringView message) {
                    Fail("WebGPU error: " + std::string(std::string_view(message)));
                });
            adapter.RequestDevice(
                &desc, wgpu::CallbackMode::AllowSpontaneous,
                [](wgpu::RequestDeviceStatus status, wgpu::Device device, wgpu::StringView) {
                    if (status != wgpu::RequestDeviceStatus::Success)
                        return Fail("Could not create a WebGPU device.");
                    window.device = std::move(device);
                    LoadImages(config.textureSet.c_str());
                });
        });
    return 0;
}

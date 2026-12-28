#include <emscripten.h>
#include <webgpu/webgpu_cpp.h>

#include <algorithm>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>

#include "renderer.h"
#include "renderer_webgpu.h"

EM_JS_DEPS(earth_renderer, "$WebGPU");

EM_JS(int, ImageWidth, (int slot), { return Module.earthImages[slot].width; });
EM_JS(int, ImageHeight, (int slot), { return Module.earthImages[slot].height; });
EM_JS(void, CopyImage, (int slot, WGPUQueue queue, WGPUTexture texture), {
    const image = Module.earthImages[slot];
    WebGPU.getJsObject(queue).copyExternalImageToTexture(
        { source: image }, { texture: WebGPU.getJsObject(texture) },
        [image.width, image.height]);
    image.close();
    Module.earthImages[slot] = null;
});

namespace {

constexpr uint32_t kSphereVertices = 96 * 48 * 6;
constexpr wgpu::TextureFormat kHdrFormat = wgpu::TextureFormat::RGBA16Float;
constexpr wgpu::TextureFormat kDepthFormat = wgpu::TextureFormat::Depth24Plus;

struct Constants {
    float time, width, height, exposure;
    float hdrPeakRatio, scRgbScale, isHdr, encodeSrgb;
    float lutSliceW, deltaTime, resetAurora, satelliteView;
};
static_assert(sizeof(Constants) == 48);

constexpr uint32_t kAuroraWidth = 1024, kAuroraHeight = 512;
constexpr uint32_t kAuroraMips = 5;
constexpr uint32_t kSceneSamples = 4;
constexpr uint32_t kSunLutWidth = 512, kSunLutHeight = 128, kSunLutDepth = 8;

constexpr const char* kDualSourceEntry = R"(
struct AtmosOut {
    @location(0) @blend_src(0) color: vec4f,
    @location(0) @blend_src(1) trans: vec4f,
}
@fragment
fn atmosDualPs(i: V) -> AtmosOut {
    let s = atmosphereScattering(viewRayFromPixel(i.pos.xy), SUN_DIR, i.pos.xy);
    return AtmosOut(vec4f(s.color, 1.0), vec4f(s.trans, 1.0));
}
)";

constexpr const char* kMipShader = R"(
@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var samp: sampler;
struct V { @builtin(position) pos: vec4f, @location(0) uv: vec2f }
@vertex fn vs(@builtin(vertex_index) id: u32) -> V {
    let p = vec2f(f32((id << 1u) & 2u), f32(id & 2u));
    return V(vec4f(p * vec2f(2, -2) + vec2f(-1, 1), 0.0, 1.0), p);
}
@fragment fn fs(i: V) -> @location(0) vec4f { return textureSample(src, samp, i.uv); }
)";

wgpu::ShaderModule MakeModule(const wgpu::Device& device, const std::string& code) {
    wgpu::ShaderSourceWGSL wgsl;
    wgsl.code = code.c_str();
    wgpu::ShaderModuleDescriptor desc;
    desc.nextInChain = &wgsl;
    return device.CreateShaderModule(&desc);
}

class WebGPURenderer final : public Renderer {
public:
    WebGPURenderer(const WebGPUWindow& window, const RendererConfig& config);
    void Render(const FrameState& frame) override;

private:
    wgpu::TextureView MakeTexture(uint32_t w, uint32_t h, wgpu::TextureFormat format,
                                  wgpu::TextureUsage usage, uint32_t samples = 1);
    wgpu::TextureView LoadTexture(int slot, bool srgb);

    struct MipPass { wgpu::RenderPipeline pipeline; wgpu::BindGroup group; wgpu::TextureView target; };
    std::vector<MipPass> MakeMipPasses(const wgpu::Texture& texture, uint32_t levels);
    void EncodeMips(const wgpu::CommandEncoder& encoder, const std::vector<MipPass>& passes);
    wgpu::TextureView BakeSunLut(const wgpu::BindGroupLayout& layout, wgpu::TextureFormat format);
    wgpu::RenderPipeline MakePipeline(const wgpu::PipelineLayout& layout, const char* vertex,
                                      const char* fragment, wgpu::TextureFormat format,
                                      const wgpu::DepthStencilState* depth = nullptr,
                                      const wgpu::BlendState* blend = nullptr,
                                      uint32_t samples = 1);
    void Fullscreen(const wgpu::CommandEncoder& encoder, const wgpu::TextureView& target,
                    const wgpu::RenderPipeline& pipeline, const wgpu::BindGroup& group,
                    uint32_t slice = wgpu::kDepthSliceUndefined);

    wgpu::Device device;
    wgpu::Queue queue;
    wgpu::Surface surface;
    wgpu::ShaderModule shader;
    wgpu::Buffer cb;
    wgpu::Sampler sampler, mipSampler;
    wgpu::TextureView scene, sceneSamples, depth, bloomA, bloomB;
    wgpu::RenderPipeline skyPipeline, spherePipeline, atmosPipeline;
    wgpu::RenderPipeline extractPipeline, blurHPipeline, blurVPipeline, toneMapPipeline;
    wgpu::BindGroup extractGroup, blurHGroup, blurVGroup, toneMapGroup;

    wgpu::TextureView auroraViews[2];
    std::vector<MipPass> auroraMips[2];
    wgpu::BindGroup sceneGroups[2], footprintGroups[2];
    wgpu::RenderPipeline footprintPipeline;
    wgpu::Sampler lutSampler;
    uint32_t auroraWrite = 0;
    float prevTime = 0.0f;
    bool hasPrevFrame = false;
    float xScale = 1.0f;
    Constants constants{};
};

wgpu::TextureView WebGPURenderer::MakeTexture(uint32_t w, uint32_t h, wgpu::TextureFormat format,
                                              wgpu::TextureUsage usage, uint32_t samples) {
    wgpu::TextureDescriptor desc;
    desc.size = {w, h, 1};
    desc.sampleCount = samples;
    desc.format = format;
    desc.usage = usage;
    return device.CreateTexture(&desc).CreateView();
}

std::vector<WebGPURenderer::MipPass> WebGPURenderer::MakeMipPasses(const wgpu::Texture& texture,
                                                                  uint32_t levels) {
    const wgpu::ShaderModule module = MakeModule(device, kMipShader);
    wgpu::ColorTargetState target;
    target.format = texture.GetFormat();
    wgpu::FragmentState fragment;
    fragment.module = module;
    fragment.targetCount = 1;
    fragment.targets = &target;
    wgpu::RenderPipelineDescriptor pd;
    pd.vertex.module = module;
    pd.fragment = &fragment;
    const wgpu::RenderPipeline pipeline = device.CreateRenderPipeline(&pd);

    std::vector<MipPass> passes;
    for (uint32_t level = 1; level < levels; ++level) {
        wgpu::TextureViewDescriptor vd;
        vd.mipLevelCount = 1;
        vd.baseMipLevel = level - 1;
        wgpu::BindGroupEntry entries[2];
        entries[0].binding = 0;
        entries[0].textureView = texture.CreateView(&vd);
        entries[1].binding = 1;
        entries[1].sampler = mipSampler;
        wgpu::BindGroupDescriptor gd;
        gd.layout = pipeline.GetBindGroupLayout(0);
        gd.entryCount = 2;
        gd.entries = entries;
        vd.baseMipLevel = level;
        passes.push_back({pipeline, device.CreateBindGroup(&gd), texture.CreateView(&vd)});
    }
    return passes;
}

void WebGPURenderer::EncodeMips(const wgpu::CommandEncoder& encoder,
                                const std::vector<MipPass>& passes) {
    for (const MipPass& p : passes) Fullscreen(encoder, p.target, p.pipeline, p.group);
}

wgpu::TextureView WebGPURenderer::BakeSunLut(const wgpu::BindGroupLayout& layout,
                                             wgpu::TextureFormat format) {
    wgpu::TextureDescriptor td;
    td.dimension = wgpu::TextureDimension::e3D;
    td.size = {kSunLutWidth, kSunLutHeight, kSunLutDepth};
    td.format = format;
    td.usage = wgpu::TextureUsage::RenderAttachment | wgpu::TextureUsage::TextureBinding;
    const wgpu::TextureView view = device.CreateTexture(&td).CreateView();

    wgpu::BindGroupEntry entry;
    entry.binding = 0;
    entry.buffer = cb;
    wgpu::BindGroupDescriptor gd;
    gd.layout = layout;
    gd.entryCount = 1;
    gd.entries = &entry;
    const wgpu::BindGroup group = device.CreateBindGroup(&gd);

    wgpu::PipelineLayoutDescriptor pl;
    pl.bindGroupLayoutCount = 1;
    pl.bindGroupLayouts = &layout;
    const wgpu::RenderPipeline pipeline =
        MakePipeline(device.CreatePipelineLayout(&pl), "skyVs", "sunLutPs", format);

    for (uint32_t z = 0; z < kSunLutDepth; ++z) {
        constants.lutSliceW = static_cast<float>(z) / (kSunLutDepth - 1);
        queue.WriteBuffer(cb, 0, &constants, sizeof constants);
        const wgpu::CommandEncoder encoder = device.CreateCommandEncoder();
        Fullscreen(encoder, view, pipeline, group, z);
        const wgpu::CommandBuffer commands = encoder.Finish();
        queue.Submit(1, &commands);
    }
    return view;
}

wgpu::TextureView WebGPURenderer::LoadTexture(int slot, bool srgb) {
    const uint32_t w = ImageWidth(slot), h = ImageHeight(slot);
    uint32_t levels = 1;
    for (uint32_t size = std::max(w, h); size > 1; size >>= 1) ++levels;

    wgpu::TextureDescriptor desc;
    desc.size = {w, h, 1};
    desc.format = srgb ? wgpu::TextureFormat::RGBA8UnormSrgb : wgpu::TextureFormat::RGBA8Unorm;
    desc.mipLevelCount = levels;
    desc.usage = wgpu::TextureUsage::TextureBinding | wgpu::TextureUsage::CopyDst |
                 wgpu::TextureUsage::RenderAttachment;
    const wgpu::Texture texture = device.CreateTexture(&desc);
    CopyImage(slot, queue.Get(), texture.Get());
    const wgpu::CommandEncoder encoder = device.CreateCommandEncoder();
    EncodeMips(encoder, MakeMipPasses(texture, levels));
    const wgpu::CommandBuffer commands = encoder.Finish();
    queue.Submit(1, &commands);
    return texture.CreateView();
}

wgpu::RenderPipeline WebGPURenderer::MakePipeline(
    const wgpu::PipelineLayout& layout, const char* vertex, const char* fragment,
    wgpu::TextureFormat format, const wgpu::DepthStencilState* depthState,
    const wgpu::BlendState* blend, uint32_t samples) {
    wgpu::ColorTargetState target;
    target.format = format;
    target.blend = blend;
    wgpu::FragmentState fs;
    fs.module = shader;
    fs.entryPoint = fragment;
    fs.targetCount = 1;
    fs.targets = &target;
    wgpu::ConstantEntry scale;
    scale.key = "X_SCALE";
    scale.value = xScale;

    wgpu::RenderPipelineDescriptor desc;
    desc.layout = layout;
    desc.vertex.module = shader;
    desc.vertex.entryPoint = vertex;
    if (std::string(vertex) == "vs") {
        desc.vertex.constantCount = 1;
        desc.vertex.constants = &scale;
    }

    desc.primitive.frontFace = wgpu::FrontFace::CW;
    desc.primitive.cullMode = wgpu::CullMode::Back;
    desc.depthStencil = depthState;
    desc.multisample.count = samples;
    desc.fragment = &fs;
    return device.CreateRenderPipeline(&desc);
}

WebGPURenderer::WebGPURenderer(const WebGPUWindow& window, const RendererConfig& config)
    : device(window.device), queue(window.device.GetQueue()) {
    wgpu::EmscriptenSurfaceSourceCanvasHTMLSelector source;
    source.selector = window.canvasSelector;
    wgpu::SurfaceDescriptor surfaceDesc;
    surfaceDesc.nextInChain = &source;
    surface = window.instance.CreateSurface(&surfaceDesc);

    wgpu::SurfaceCapabilities caps;
    surface.GetCapabilities(window.adapter, &caps);
    if (caps.formatCount == 0) throw std::runtime_error("the canvas has no usable WebGPU format.");
    const wgpu::TextureFormat backFormat = window.hdr ? kHdrFormat : caps.formats[0];

    wgpu::SurfaceColorManagement color;
    color.colorSpace = wgpu::PredefinedColorSpace::SRGB;
    color.toneMappingMode = window.hdr ? wgpu::ToneMappingMode::Extended
                                       : wgpu::ToneMappingMode::Standard;
    wgpu::SurfaceConfiguration sc;
    sc.nextInChain = &color;
    sc.device = device;
    sc.format = backFormat;
    sc.width = config.width;
    sc.height = config.height;
    surface.Configure(&sc);

    using Usage = wgpu::TextureUsage;
    const Usage targetUsage = Usage::RenderAttachment | Usage::TextureBinding;
    scene = MakeTexture(config.width, config.height, kHdrFormat, targetUsage);
    sceneSamples = MakeTexture(config.width, config.height, kHdrFormat, Usage::RenderAttachment,
                               kSceneSamples);
    depth = MakeTexture(config.width, config.height, kDepthFormat, Usage::RenderAttachment,
                        kSceneSamples);
    bloomA = MakeTexture(config.width / 4, config.height / 4, kHdrFormat, targetUsage);
    bloomB = MakeTexture(config.width / 4, config.height / 4, kHdrFormat, targetUsage);

    wgpu::SamplerDescriptor samp;
    samp.addressModeU = wgpu::AddressMode::Repeat;
    samp.magFilter = samp.minFilter = wgpu::FilterMode::Linear;
    samp.mipmapFilter = wgpu::MipmapFilterMode::Linear;
    samp.maxAnisotropy = 16;
    sampler = device.CreateSampler(&samp);
    wgpu::SamplerDescriptor mip;
    mip.magFilter = mip.minFilter = wgpu::FilterMode::Linear;
    mipSampler = device.CreateSampler(&mip);

    wgpu::BufferDescriptor bd;
    bd.size = sizeof(Constants);
    bd.usage = wgpu::BufferUsage::Uniform | wgpu::BufferUsage::CopyDst;
    cb = device.CreateBuffer(&bd);

    const struct { int slot; bool srgb; } bindings[8] = {
        {kEarthDay, true},    {kMoon, true},          {kEarthNight, true},
        {kEarthWater, false}, {kEarthClouds, true},   {kEarthNormal, false},
        {kMoonNormal, false}, {kSky, true}};
    wgpu::TextureView textures[8];
    for (int i = 0; i < 8; ++i) textures[i] = LoadTexture(bindings[i].slot, bindings[i].srgb);

    wgpu::SamplerDescriptor lut;
    lut.magFilter = lut.minFilter = wgpu::FilterMode::Linear;
    lut.mipmapFilter = wgpu::MipmapFilterMode::Linear;
    lutSampler = device.CreateSampler(&lut);

    using Stage = wgpu::ShaderStage;
    auto uniformEntry = [] {
        wgpu::BindGroupLayoutEntry e;
        e.binding = 0;
        e.visibility = Stage::Vertex | Stage::Fragment;
        e.buffer.type = wgpu::BufferBindingType::Uniform;
        return e;
    };
    auto samplerEntry = [](uint32_t binding) {
        wgpu::BindGroupLayoutEntry e;
        e.binding = binding;
        e.visibility = Stage::Fragment;
        e.sampler.type = wgpu::SamplerBindingType::Filtering;
        return e;
    };
    auto textureEntry = [](uint32_t binding,
                           wgpu::TextureViewDimension dim = wgpu::TextureViewDimension::e2D) {
        wgpu::BindGroupLayoutEntry e;
        e.binding = binding;
        e.visibility = Stage::Fragment;
        e.texture.sampleType = wgpu::TextureSampleType::Float;
        e.texture.viewDimension = dim;
        return e;
    };
    auto makeLayout = [&](const std::vector<wgpu::BindGroupLayoutEntry>& entries) {
        wgpu::BindGroupLayoutDescriptor desc;
        desc.entryCount = entries.size();
        desc.entries = entries.data();
        return device.CreateBindGroupLayout(&desc);
    };

    std::vector<wgpu::BindGroupLayoutEntry> sceneEntries{uniformEntry(), samplerEntry(1)};
    for (uint32_t b = 2; b <= 9; ++b) sceneEntries.push_back(textureEntry(b));
    sceneEntries.push_back(samplerEntry(12));
    sceneEntries.push_back(textureEntry(13, wgpu::TextureViewDimension::e3D));
    sceneEntries.push_back(textureEntry(14));
    const wgpu::BindGroupLayout sceneBgl = makeLayout(sceneEntries);
    const wgpu::BindGroupLayout postBgl =
        makeLayout({uniformEntry(), samplerEntry(1), textureEntry(10), textureEntry(11)});
    const wgpu::BindGroupLayout footprintBgl =
        makeLayout({uniformEntry(), samplerEntry(12), textureEntry(15)});
    const wgpu::BindGroupLayout lutBgl = makeLayout({uniformEntry()});

    auto bindBuffer = [&] {
        wgpu::BindGroupEntry e;
        e.binding = 0;
        e.buffer = cb;
        return e;
    };
    auto bindSampler = [](uint32_t binding, const wgpu::Sampler& s) {
        wgpu::BindGroupEntry e;
        e.binding = binding;
        e.sampler = s;
        return e;
    };
    auto bindView = [](uint32_t binding, const wgpu::TextureView& view) {
        wgpu::BindGroupEntry e;
        e.binding = binding;
        e.textureView = view;
        return e;
    };
    auto makeGroup = [&](const wgpu::BindGroupLayout& layout,
                         const std::vector<wgpu::BindGroupEntry>& entries) {
        wgpu::BindGroupDescriptor desc;
        desc.layout = layout;
        desc.entryCount = entries.size();
        desc.entries = entries.data();
        return device.CreateBindGroup(&desc);
    };
    auto postGroup = [&](const wgpu::TextureView& a, const wgpu::TextureView& b) {
        return makeGroup(postBgl, {bindBuffer(), bindSampler(1, sampler), bindView(10, a), bindView(11, b)});
    };
    extractGroup = postGroup(scene, scene);
    blurHGroup = postGroup(bloomA, bloomA);
    blurVGroup = postGroup(bloomB, bloomB);
    toneMapGroup = postGroup(scene, bloomA);

    auto pipelineLayout = [&](const wgpu::BindGroupLayout& group) {
        wgpu::PipelineLayoutDescriptor desc;
        desc.bindGroupLayoutCount = 1;
        desc.bindGroupLayouts = &group;
        return device.CreatePipelineLayout(&desc);
    };
    const wgpu::PipelineLayout sceneLayout = pipelineLayout(sceneBgl);
    const wgpu::PipelineLayout postLayout = pipelineLayout(postBgl);
    const wgpu::PipelineLayout footprintLayout = pipelineLayout(footprintBgl);

    const bool dualSource = device.HasFeature(wgpu::FeatureName::DualSourceBlending);
    std::ifstream file(config.rootDir / "shaders.wgsl");
    if (!file) throw std::runtime_error("shaders.wgsl is missing.");
    std::string code{std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
    if (dualSource) code = "enable dual_source_blending;\n" + code + kDualSourceEntry;
    shader = MakeModule(device, code);
    xScale = 2.0f * config.height / config.width;

    wgpu::DepthStencilState opaque;
    opaque.format = kDepthFormat;
    opaque.depthWriteEnabled = true;
    opaque.depthCompare = wgpu::CompareFunction::Less;
    wgpu::DepthStencilState readOnly = opaque;
    readOnly.depthWriteEnabled = false;
    wgpu::DepthStencilState ignore = opaque;
    ignore.depthWriteEnabled = false;
    ignore.depthCompare = wgpu::CompareFunction::Always;

    wgpu::BlendState blend;
    blend.color.srcFactor = wgpu::BlendFactor::One;
    blend.color.dstFactor = dualSource ? wgpu::BlendFactor::Src1 : wgpu::BlendFactor::SrcAlpha;
    blend.alpha.srcFactor = wgpu::BlendFactor::One;
    blend.alpha.dstFactor = wgpu::BlendFactor::Zero;

    footprintPipeline = MakePipeline(footprintLayout, "skyVs", "auroraFootprintPs", kHdrFormat);
    skyPipeline = MakePipeline(sceneLayout, "skyVs", "skyPs", kHdrFormat, &ignore, nullptr,
                               kSceneSamples);
    spherePipeline = MakePipeline(sceneLayout, "vs", "ps", kHdrFormat, &opaque, nullptr,
                                  kSceneSamples);
    atmosPipeline = MakePipeline(sceneLayout, "vs", dualSource ? "atmosDualPs" : "atmosPs",
                                 kHdrFormat, &readOnly, &blend, kSceneSamples);
    extractPipeline = MakePipeline(postLayout, "skyVs", "bloomExtractPs", kHdrFormat);
    blurHPipeline = MakePipeline(postLayout, "skyVs", "bloomBlurHPs", kHdrFormat);
    blurVPipeline = MakePipeline(postLayout, "skyVs", "bloomBlurVPs", kHdrFormat);
    toneMapPipeline = MakePipeline(postLayout, "skyVs", "toneMapPs", backFormat);

    const double peakNits = config.peakNits > 0.0 ? config.peakNits : 1000.0;
    constants.width = static_cast<float>(config.width);
    constants.height = static_cast<float>(config.height);
    constants.exposure = 1.0f;
    constants.satelliteView = config.satelliteView ? 1.0f : 0.0f;

    constants.hdrPeakRatio = window.hdr
        ? static_cast<float>(std::max(1.01654, peakNits / std::max(config.paperWhite, 80.0)))
        : static_cast<float>(1.0 / 0.983729);
    constants.scRgbScale = 1.0f;
    constants.isHdr = window.hdr ? 1.0f : 0.0f;
    constants.encodeSrgb = 1.0f;

    const bool float32 = device.HasFeature(wgpu::FeatureName::Float32Filterable);
    const wgpu::TextureView sunLut =
        BakeSunLut(lutBgl, float32 ? wgpu::TextureFormat::RGBA32Float : kHdrFormat);

    wgpu::TextureView auroraFull[2];
    for (int i = 0; i < 2; ++i) {
        wgpu::TextureDescriptor td;
        td.size = {kAuroraWidth, kAuroraHeight, 1};
        td.format = kHdrFormat;
        td.mipLevelCount = kAuroraMips;
        td.usage = Usage::RenderAttachment | Usage::TextureBinding;
        const wgpu::Texture texture = device.CreateTexture(&td);
        wgpu::TextureViewDescriptor level0;
        level0.mipLevelCount = 1;
        auroraViews[i] = texture.CreateView(&level0);
        auroraFull[i] = texture.CreateView();
        auroraMips[i] = MakeMipPasses(texture, kAuroraMips);
    }
    for (int i = 0; i < 2; ++i) {
        std::vector<wgpu::BindGroupEntry> entries{bindBuffer(), bindSampler(1, sampler)};
        for (uint32_t t = 0; t < 8; ++t) entries.push_back(bindView(2 + t, textures[t]));
        entries.push_back(bindSampler(12, lutSampler));
        entries.push_back(bindView(13, sunLut));
        entries.push_back(bindView(14, auroraFull[i]));
        sceneGroups[i] = makeGroup(sceneBgl, entries);
        footprintGroups[i] = makeGroup(
            footprintBgl, {bindBuffer(), bindSampler(12, lutSampler), bindView(15, auroraViews[i ^ 1])});
    }

    std::printf("webgpu: hdr=%d dualSourceBlending=%d float32Filterable=%d peakRatio=%.2f\n",
                window.hdr, dualSource, float32, constants.hdrPeakRatio);
}

void WebGPURenderer::Fullscreen(const wgpu::CommandEncoder& encoder, const wgpu::TextureView& target,
                                const wgpu::RenderPipeline& pipeline, const wgpu::BindGroup& group,
                                uint32_t slice) {
    wgpu::RenderPassColorAttachment color;
    color.view = target;
    color.depthSlice = slice;
    color.loadOp = wgpu::LoadOp::Clear;
    color.storeOp = wgpu::StoreOp::Store;
    color.clearValue = {0, 0, 0, 1};
    wgpu::RenderPassDescriptor desc;
    desc.colorAttachmentCount = 1;
    desc.colorAttachments = &color;
    const wgpu::RenderPassEncoder pass = encoder.BeginRenderPass(&desc);
    pass.SetPipeline(pipeline);
    pass.SetBindGroup(0, group);
    pass.Draw(3);
    pass.End();
}

void WebGPURenderer::Render(const FrameState& frame) {
    wgpu::SurfaceTexture back;
    surface.GetCurrentTexture(&back);
    if (!back.texture) return;

    constants.time = frame.time;
    constants.exposure = frame.exposure;
    constants.deltaTime = hasPrevFrame ? std::clamp(frame.time - prevTime, 0.0f, 0.1f) : 0.0f;
    constants.resetAurora = hasPrevFrame ? 0.0f : 1.0f;
    prevTime = frame.time;
    hasPrevFrame = true;
    queue.WriteBuffer(cb, 0, &constants, sizeof constants);

    const wgpu::CommandEncoder encoder = device.CreateCommandEncoder();

    Fullscreen(encoder, auroraViews[auroraWrite], footprintPipeline, footprintGroups[auroraWrite]);
    EncodeMips(encoder, auroraMips[auroraWrite]);

    wgpu::RenderPassColorAttachment color;
    color.view = sceneSamples;
    color.resolveTarget = scene;
    color.loadOp = wgpu::LoadOp::Clear;
    color.storeOp = wgpu::StoreOp::Discard;
    color.clearValue = {0, 0, 0, 1};
    wgpu::RenderPassDepthStencilAttachment z;
    z.view = depth;
    z.depthLoadOp = wgpu::LoadOp::Clear;
    z.depthStoreOp = wgpu::StoreOp::Discard;
    z.depthClearValue = 1.0f;
    wgpu::RenderPassDescriptor desc;
    desc.colorAttachmentCount = 1;
    desc.colorAttachments = &color;
    desc.depthStencilAttachment = &z;

    const wgpu::RenderPassEncoder pass = encoder.BeginRenderPass(&desc);
    pass.SetBindGroup(0, sceneGroups[auroraWrite]);
    pass.SetPipeline(skyPipeline);
    pass.Draw(3);
    pass.SetPipeline(spherePipeline);
    pass.Draw(kSphereVertices * 2);
    pass.SetPipeline(atmosPipeline);
    pass.Draw(kSphereVertices * 3);
    pass.End();

    if (constants.satelliteView > 0.5f) {
        Fullscreen(encoder, bloomA, extractPipeline, extractGroup);
        for (int i = 0; i < 2; ++i) {
            Fullscreen(encoder, bloomB, blurHPipeline, blurHGroup);
            Fullscreen(encoder, bloomA, blurVPipeline, blurVGroup);
        }
    }
    Fullscreen(encoder, back.texture.CreateView(), toneMapPipeline, toneMapGroup);

    const wgpu::CommandBuffer commands = encoder.Finish();
    queue.Submit(1, &commands);
    auroraWrite ^= 1;
}

} // namespace

std::unique_ptr<Renderer> WebGPURendererFactory(void* nativeWindow, const RendererConfig& config) {
    return std::make_unique<WebGPURenderer>(*static_cast<const WebGPUWindow*>(nativeWindow), config);
}

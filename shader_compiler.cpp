#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "shader_compiler.h"
#include <d3dcompiler.h>
#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <fstream>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <thread>
#include <unordered_map>
#include <vector>
#include "renderer.h"

using Microsoft::WRL::ComPtr;

namespace {   

void LogLoading(const std::filesystem::path& path) {
    static std::mutex logMutex;
    const std::string name = path.lexically_normal().u8string();
    std::lock_guard<std::mutex> lock(logMutex);
    std::printf("loading %s\n", name.c_str());
    std::fflush(stdout);
}

class IncludeHandler final : public ID3DInclude {
public:
    explicit IncludeHandler(std::filesystem::path rootDir)
        : rootDir(std::move(rootDir)) {}

    COM_DECLSPEC_NOTHROW HRESULT STDMETHODCALLTYPE Open(
        D3D_INCLUDE_TYPE /*includeType*/, LPCSTR fileName,
        LPCVOID parentData, LPCVOID* data, UINT* bytes) override {
        if (!fileName || !data || !bytes) return E_INVALIDARG;

        const std::filesystem::path rel = std::filesystem::u8path(fileName);
        std::vector<std::filesystem::path> candidates;
        if (parentData) {
            if (const auto it = openFiles.find(parentData); it != openFiles.end())
                candidates.push_back(it->second->dir / rel);
        }
        candidates.push_back(rootDir / rel);
        candidates.push_back(rootDir / "include" / rel);

        for (const auto& candidate : candidates) {
            std::ifstream in(candidate, std::ios::binary | std::ios::ate);
            if (!in) continue;
            const auto pos = in.tellg();
            if (pos < 0) continue;
            const auto size = static_cast<std::size_t>(pos);
            auto entry = std::make_unique<OpenFile>();
            entry->dir = candidate.parent_path();
            entry->bytes.resize(size);
            in.seekg(0);
            if (size > 0 && !in.read(entry->bytes.data(), static_cast<std::streamsize>(size)))
                continue;
            LogLoading(candidate);
            const void* ptr = entry->bytes.empty()
                ? static_cast<const void*>(entry.get())
                : entry->bytes.data();
            *data = ptr;
            *bytes = static_cast<UINT>(size);
            openFiles.emplace(ptr, std::move(entry));
            return S_OK;
        }
        return E_FAIL;
    }

    COM_DECLSPEC_NOTHROW HRESULT STDMETHODCALLTYPE Close(LPCVOID data) override {
        openFiles.erase(data);
        return S_OK;
    }

private:
    struct OpenFile {
        std::vector<char> bytes;
        std::filesystem::path dir;
    };
    std::filesystem::path rootDir;
    std::unordered_map<const void*, std::unique_ptr<OpenFile>> openFiles;
};

ComPtr<ID3DBlob> Compile(const std::filesystem::path& file, const ShaderFile::Entry& entry,
                         const D3D_SHADER_MACRO* macros) {
    ComPtr<ID3DBlob> code, errors;
    IncludeHandler include(file.parent_path());
    const HRESULT hr = D3DCompileFromFile(file.c_str(), macros, &include,
                                          entry.function, entry.profile, 0, 0, &code, &errors);
    if (SUCCEEDED(hr)) return code;
    if (errors) throw std::runtime_error(static_cast<const char*>(errors->GetBufferPointer()));
    char reason[16];
    std::snprintf(reason, sizeof reason, "0x%08lX", static_cast<unsigned long>(hr));
    throw std::runtime_error(std::string("compiling ") + entry.function + " from " + file.u8string() +
                             " failed: " + reason);
}
} // namespace

ShaderBlobs CompileShaders(const std::filesystem::path& directory, const std::vector<ShaderFile>& files,
                           const D3D_SHADER_MACRO* macros,
                           const std::function<bool(std::size_t done)>& onProgress) {
    ShaderBlobs blobs;
    std::mutex mutex;
    std::condition_variable finished;
    std::size_t next = 0, done = 0, running = 0;
    bool stop = false;
    std::string error;
    auto work = [&] {
        std::unique_lock<std::mutex> lock(mutex);
        while (!stop && next < files.size()) {
            const ShaderFile& file = files[next++];
            lock.unlock();
            ShaderBlobs built;
            std::string failure;
            try {
                for (const auto& entry : file.entries)
                    built[entry.function] = Compile(directory / file.name, entry, macros);
            } catch (const std::exception& e) {
                failure = e.what();
            }
            lock.lock();
            if (failure.empty()) {
                blobs.insert(built.begin(), built.end());
                ++done;
            } else {
                if (error.empty()) error = failure;
                stop = true;
            }
            finished.notify_all();
        }
        --running;
        finished.notify_all();
    };
    const std::size_t count = std::min<std::size_t>(std::max(1u, std::thread::hardware_concurrency()), files.size());
    std::vector<std::thread> workers;
    auto join = [&] {
        for (auto& worker : workers) worker.join();
        workers.clear();
    };
    bool cancelled = false;
    try {
        for (std::size_t i = 0; i < count; ++i) {
            { std::lock_guard<std::mutex> lock(mutex); ++running; }
            workers.emplace_back(work);
        }
        for (;;) {
            std::size_t soFar;
            bool over;
            {
                std::unique_lock<std::mutex> lock(mutex);
                finished.wait_for(lock, std::chrono::milliseconds(15));
                soFar = done;
                over = running == 0;
            }
            if (!cancelled && onProgress && !onProgress(soFar)) {
                cancelled = true;
                std::lock_guard<std::mutex> lock(mutex);
                stop = true;
            }
            if (over) break;
        }
    } catch (...) {
        { std::lock_guard<std::mutex> lock(mutex); stop = true; }
        join();
        throw;
    }
    join();
    if (cancelled) throw LoadCancelled{};
    if (!error.empty()) throw std::runtime_error(error);
    return blobs;
}
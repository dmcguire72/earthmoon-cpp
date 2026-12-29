#pragma once
#include <d3dcommon.h>
#include <wrl/client.h>

#include <cstddef>
#include <filesystem>
#include <functional>
#include <map>
#include <string>
#include <vector>

struct ShaderFile {
    const char* name;
    struct Entry { const char* function; const char* profile; };
    std::vector<Entry> entries;
};

using ShaderBlobs = std::map<std::string, Microsoft::WRL::ComPtr<ID3DBlob>>;

ShaderBlobs CompileShaders(const std::filesystem::path& directory, const std::vector<ShaderFile>& files,
                           const D3D_SHADER_MACRO* macros,
                           const std::function<bool(std::size_t done)>& onProgress);

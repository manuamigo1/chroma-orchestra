#include "safe_file.h"

#include <filesystem>
#include <system_error>

#include <godot_cpp/core/class_db.hpp>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#ifndef NOMINMAX // godot-cpp ya lo define
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <cstdio>
#include <unistd.h>
#endif

using namespace godot;

namespace {

// Con lo escrito ya en el disco, no solo en la memoria del sistema.
bool write_through(const std::filesystem::path& path, const std::uint8_t* data, std::size_t size) {
#ifdef _WIN32
    const HANDLE file = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return false;
    DWORD written = 0;
    const bool ok = size <= MAXDWORD && WriteFile(file, data, static_cast<DWORD>(size), &written, nullptr) && written == size && FlushFileBuffers(file);
    return CloseHandle(file) && ok;
#else
    std::FILE* const file = std::fopen(path.c_str(), "wb");
    if (!file) return false;
    const bool ok = std::fwrite(data, 1, size, file) == size && std::fflush(file) == 0 && fsync(fileno(file)) == 0;
    return std::fclose(file) == 0 && ok;
#endif
}

} // namespace

bool SafeFile::write(const String& path, const PackedByteArray& bytes) {
    const CharString utf8 = path.utf8();
    const std::filesystem::path target = reinterpret_cast<const char8_t*>(utf8.get_data());
    std::filesystem::path partial = target;
    partial += ".parte";
    std::error_code failed;
    if (write_through(partial, bytes.ptr(), static_cast<std::size_t>(bytes.size()))) {
        std::filesystem::rename(partial, target, failed); // Sustituye al que hubiera, de una vez
        if (!failed) return true;
    }
    std::filesystem::remove(partial, failed);
    return false;
}

void SafeFile::_bind_methods() { ClassDB::bind_static_method("SafeFile", D_METHOD("write", "path", "bytes"), &SafeFile::write); }

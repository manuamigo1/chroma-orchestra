// Verificación de video_writer. Uso: video_writer_test [carpeta]
// Escribe varios .mp4 y los vuelve a abrir con el lector del sistema: no hace falta ningún programa externo.
// Con una carpeta, los deja en ella; si no, van a la temporal y se borran.

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <thread>
#include <vector>

#include "chroma/own_scenes.h"
#include "chroma/role_layers.h"
#include "chroma/video_export.h"
#include "chroma/video_writer.h"
#include "nv12.h"

using namespace chroma;
using namespace std::chrono_literals;
namespace fs = std::filesystem;

namespace {

int g_failures = 0;
fs::path g_folder;

void check(bool ok, const char* what) {
    std::printf("[%s] %s\n", ok ? " OK " : "FALLO", what);
    if (!ok) ++g_failures;
}

struct Rgb {
    std::uint8_t r, g, b;
};
using Yuv = std::array<double, 3>;

// BT.709 de rango limitado, con la fórmula en vez de la tabla de nv12.cpp.
Yuv bt709(Rgb c) {
    const double y = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
    return {16.0 + y * 219.0 / 255.0, 128.0 + (c.b - y) / 1.8556 * 224.0 / 255.0, 128.0 + (c.r - y) / 1.5748 * 224.0 / 255.0};
}
double distance(const Yuv& a, const Yuv& b) {
    return std::max({std::abs(a[0] - b[0]), std::abs(a[1] - b[1]), std::abs(a[2] - b[2])});
}

struct Nv12 {
    std::uint32_t width = 0, height = 0; // Con el relleno del decodificador
    std::vector<std::uint8_t> data;
    Yuv at(std::uint32_t x, std::uint32_t y) const {
        const std::size_t color = static_cast<std::size_t>(width) * height + static_cast<std::size_t>(y / 2) * width + (x & ~1u);
        return {static_cast<double>(data[static_cast<std::size_t>(y) * width + x]), static_cast<double>(data[color]), static_cast<double>(data[color + 1])};
    }
};

constexpr Rgb kTop{210, 60, 40}, kBottom{30, 70, 190}, kLeft{20, 24, 44}, kRight{236, 228, 208}, kFlash{255, 255, 255};
constexpr std::uint32_t kFlashFrame = 30;

// Arriba rojo, abajo azul y, en medio, noche a la izquierda y papel a la derecha. Un fotograma es un destello.
std::vector<std::uint8_t> picture(const VideoFormat& format, std::uint32_t index) {
    std::vector<std::uint8_t> rgba(format.frame_bytes());
    for (std::uint32_t y = 0; y < format.height; ++y) {
        for (std::uint32_t x = 0; x < format.width; ++x) {
            const Rgb c = index == kFlashFrame ? kFlash
                          : y < format.height / 4 ? kTop
                          : y >= format.height * 3 / 4 ? kBottom
                          : x < format.width / 2 ? kLeft : kRight;
            std::uint8_t* const p = rgba.data() + 4 * (static_cast<std::size_t>(y) * format.width + x);
            p[0] = c.r, p[1] = c.g, p[2] = c.b, p[3] = 255;
        }
    }
    return rgba;
}

void test_nv12() {
    double worst = 0.0;
    for (const Rgb c : {kTop, kBottom, kLeft, kRight, kFlash, Rgb{0, 0, 0}, Rgb{255, 0, 0}, Rgb{0, 255, 0}, Rgb{0, 0, 255}}) {
        std::array<std::uint8_t, 16> rgba{};
        for (std::size_t i = 0; i < 4; ++i) rgba[4 * i] = c.r, rgba[4 * i + 1] = c.g, rgba[4 * i + 2] = c.b;
        Nv12 out{2, 2, std::vector<std::uint8_t>(6)};
        rgba_to_nv12(rgba.data(), 2, 2, out.data.data());
        worst = std::max(worst, distance(out.at(0, 0), bt709(c)));
    }
    check(worst <= 0.6, "NV12: BT.709 de rango limitado, sin mas error que el redondeo");
    bool neutral = true;
    for (int level = 0; level < 256; ++level) {
        std::array<std::uint8_t, 16> rgba;
        rgba.fill(static_cast<std::uint8_t>(level));
        std::array<std::uint8_t, 6> out{};
        rgba_to_nv12(rgba.data(), 2, 2, out.data());
        neutral = neutral && out[4] == 128 && out[5] == 128;
    }
    check(neutral, "NV12: ningun gris se tine");
}

} // namespace

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propvarutil.h>
#include <wrl/client.h>

using Microsoft::WRL::ComPtr;

namespace {

struct Movie {
    bool opened = false, h264 = false, aac = false;
    std::uint32_t width = 0, height = 0; // Lo que se enseña, sin el relleno
    double fps = 0.0, seconds = 0.0;
    std::vector<double> times;
    std::vector<double> brightness; // Luma media de cada fotograma
    Nv12 first, last;
    std::uint32_t sample_rate = 0, channels = 0;
    double sound_start = 0.0;
    std::vector<float> sound; // Intercalado
};

GUID subtype_of(IMFMediaType* type) {
    GUID found{};
    type->GetGUID(MF_MT_SUBTYPE, &found);
    return found;
}

bool ask(IMFSourceReader* reader, DWORD stream, const GUID& major, const GUID& subtype) {
    ComPtr<IMFMediaType> wanted;
    return SUCCEEDED(MFCreateMediaType(&wanted)) && SUCCEEDED(wanted->SetGUID(MF_MT_MAJOR_TYPE, major)) &&
           SUCCEEDED(wanted->SetGUID(MF_MT_SUBTYPE, subtype)) && SUCCEEDED(reader->SetCurrentMediaType(stream, nullptr, wanted.Get()));
}

template <typename Take>
void read_all(IMFSourceReader* reader, DWORD stream, Take take) {
    for (;;) {
        DWORD flags = 0;
        LONGLONG time = 0;
        ComPtr<IMFSample> sample;
        if (FAILED(reader->ReadSample(stream, 0, nullptr, &flags, &time, &sample)) || flags & MF_SOURCE_READERF_ENDOFSTREAM) return;
        if (!sample) continue;
        ComPtr<IMFMediaBuffer> buffer;
        BYTE* data = nullptr;
        DWORD bytes = 0;
        if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) || FAILED(buffer->Lock(&data, nullptr, &bytes))) return;
        take(static_cast<double>(time) * 1.0e-7, data, bytes);
        buffer->Unlock();
    }
}

Movie watch(const fs::path& path) {
    constexpr auto kVideo = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), kAudio = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);
    Movie movie;
    ComPtr<IMFSourceReader> reader;
    ComPtr<IMFMediaType> type;
    if (FAILED(MFCreateSourceReaderFromURL(path.c_str(), nullptr, &reader))) return movie;
    movie.opened = true;
    PROPVARIANT length;
    PropVariantInit(&length);
    if (SUCCEEDED(reader->GetPresentationAttribute(static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION, &length))) {
        movie.seconds = static_cast<double>(length.uhVal.QuadPart) * 1.0e-7;
    }
    PropVariantClear(&length);
    if (SUCCEEDED(reader->GetNativeMediaType(kVideo, 0, &type))) {
        movie.h264 = subtype_of(type.Get()) == MFVideoFormat_H264;
        UINT32 over = 0, under = 1;
        MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &movie.width, &movie.height);
        MFGetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, &over, &under);
        movie.fps = static_cast<double>(over) / under;
    }
    if (SUCCEEDED(reader->GetNativeMediaType(kAudio, 0, &type))) {
        movie.aac = subtype_of(type.Get()) == MFAudioFormat_AAC;
        type->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &movie.sample_rate);
        type->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &movie.channels);
    }
    if (ask(reader.Get(), kVideo, MFMediaType_Video, MFVideoFormat_NV12)) {
        read_all(reader.Get(), kVideo, [&](double time, const BYTE* data, DWORD bytes) {
            if (movie.times.empty()) {
                reader->GetCurrentMediaType(kVideo, &type);
                MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &movie.first.width, &movie.first.height);
                movie.first.data.assign(data, data + bytes);
            }
            movie.last.width = movie.first.width;
            movie.last.height = movie.first.height;
            movie.last.data.assign(data, data + bytes);
            const std::size_t luma = static_cast<std::size_t>(movie.first.width) * movie.height;
            double sum = 0.0;
            for (std::size_t i = 0; i < std::min<std::size_t>(luma, bytes); i += 101) sum += data[i];
            movie.brightness.push_back(sum * 101.0 / static_cast<double>(luma));
            movie.times.push_back(time);
        });
    }
    if (ask(reader.Get(), kAudio, MFMediaType_Audio, MFAudioFormat_PCM)) {
        read_all(reader.Get(), kAudio, [&](double time, const BYTE* data, DWORD bytes) {
            if (movie.sound.empty()) movie.sound_start = time;
            const auto* const samples = reinterpret_cast<const std::int16_t*>(data);
            for (DWORD i = 0; i < bytes / sizeof(std::int16_t); ++i) movie.sound.push_back(samples[i] / 32768.0f);
        });
    }
    return movie;
}

float peak(const std::vector<float>& sound) {
    float top = 0.0f;
    for (const float s : sound) top = std::max(top, std::abs(s));
    return top;
}

// Un segundo y medio con un destello y un chasquido a la vez, en varias medidas.
void test_writer(std::uint32_t width, std::uint32_t height, std::uint32_t frames, bool hardware = true) {
    const VideoFormat format{width, height, 30};
    char label[160];
    std::snprintf(label, sizeof label, "directo_%ux%u%s.mp4", width, height, hardware ? "" : "_sin_tarjeta");
    const fs::path path = g_folder / label;
    constexpr std::uint32_t kStep = VideoWriter::kSampleRate / 30;
    const auto writer = make_video_writer(hardware);
    bool written = writer && writer->open(path, format);
    const auto begin = std::chrono::steady_clock::now();
    const std::vector<std::uint8_t> scene = picture(format, 0), flash = picture(format, kFlashFrame);
    for (std::uint32_t i = 0; written && i < frames; ++i) {
        std::vector<float> sound(2 * kStep);
        for (std::uint32_t n = 0; n < kStep; ++n) {
            const double t = static_cast<double>(n) / VideoWriter::kSampleRate;
            const float s = i == kFlashFrame ? static_cast<float>(0.8 * std::exp(-t * 200.0) * std::sin(6283.0 * t)) : 0.0f;
            sound[2 * n] = s;
            sound[2 * n + 1] = 0.5f * s;
        }
        written = writer->write_frame((i == kFlashFrame ? flash : scene).data()) && writer->write_audio(sound.data(), kStep);
    }
    written = written && writer->close();
    const std::chrono::duration<double, std::milli> spent = std::chrono::steady_clock::now() - begin;
    if (writer && !written) std::printf("       %s\n", writer->last_error().c_str());
    const Movie movie = watch(path);
    const double wanted = frames / 30.0;
    std::printf("[INFO] %u x %u: %.1f ms por fotograma, %.2f s, %zu fotogramas, %.0f kB\n", width, height, spent.count() / frames,
                movie.seconds, movie.times.size(), static_cast<double>(fs::file_size(path)) / 1000.0);
    std::snprintf(label, sizeof label, "%u x %u%s: se escribe y se abre, H.264 y AAC", width, height, hardware ? "" : " sin la tarjeta grafica");
    check(written && movie.opened && movie.h264 && movie.aac, label);
    check(movie.width == width && movie.height == height && std::abs(movie.fps - 30.0) < 0.01, "  con su medida exacta y a 30 fps");
    check(std::abs(movie.seconds - wanted) < 0.08 && movie.times.size() == frames, "  dura lo que debe y no falta ningun fotograma");
    double drift = 0.0;
    for (std::size_t i = 0; i < movie.times.size(); ++i) drift = std::max(drift, std::abs(movie.times[i] - i / 30.0));
    check(!movie.times.empty() && drift < 0.001, "  cada uno en su instante");
    if (movie.first.data.empty()) return;
    const auto looks = [&](std::uint32_t x, std::uint32_t y, Rgb c) { return distance(movie.first.at(x, y), bt709(c)) < 5.0; };
    check(looks(width / 2, 2, kTop) && looks(width / 2, height - 3, kBottom), "  del derecho: lo de arriba, arriba, hasta el borde");
    check(looks(4, height / 2, kLeft) && looks(width - 5, height / 2, kRight), "  y sin espejar, con sus colores");
    check(movie.sample_rate == 48000 && movie.channels == 2, "  sonido a 48 kHz y estereo");
    if (frames <= kFlashFrame) return;
    const auto brightest = std::max_element(movie.brightness.begin(), movie.brightness.end()) - movie.brightness.begin();
    std::size_t click = 0;
    while (click < movie.sound.size() / 2 && std::abs(movie.sound[2 * click]) < 0.2f) ++click;
    const double heard = movie.sound_start + static_cast<double>(click) / 48000.0;
    const double seen = movie.times[static_cast<std::size_t>(brightest)];
    std::printf("[INFO] Destello en %.4f s y chasquido en %.4f s\n", seen, heard);
    check(brightest == kFlashFrame && std::abs(heard - seen) < 0.025, "  imagen y sonido van juntos");
}

Score small_score(int role, double beats) {
    Score score;
    score.seed = 7;
    score.sample_rate = 44100.0; // El vídeo no hace caso: siempre a 48 kHz
    score.beats = beats;
    score.scenes.push_back(*own_scene(0));
    score.layers.push_back(role_layer(role));
    score.events.push_back({0.0, ScoreEvent::SetScene{0}});
    score.events.push_back({0.0, ScoreEvent::AddLayer{0, 0, ModulationValues{}}});
    return score;
}

bool wait_for(const VideoExport& video) {
    const auto limit = std::chrono::steady_clock::now() + 60s;
    while (video.state() == VideoState::Running && std::chrono::steady_clock::now() < limit) std::this_thread::sleep_for(2ms);
    return video.state() == VideoState::Done;
}

void test_export() {
    const VideoFormat format{640, 360, 30};
    const fs::path path = g_folder / L"exportación.mp4"; // Con tilde, como los pone cualquiera
    const fs::path partial = VideoExport::partial_path(path);
    std::ofstream(path) << "lo de antes";
    VideoExport video;
    const Score score = small_score(1, 4.0); // 2 s y la cola
    constexpr std::uint32_t kFrames = 180;
    check(!video.start(score, path, {641, 360, 30}), "Exportar: una medida impar no se admite");
    check(video.start(score, path, format) && !video.start(score, path, format), "Exportar: de uno en uno");
    const std::vector<std::uint8_t> frame = picture(format, 0);
    check(!video.push_frame(frame.data(), frame.size() - 4), "Exportar: un fotograma de otra medida se rechaza");
    std::uint32_t refused = 0;
    for (std::uint32_t i = 0; i < kFrames && video.state() == VideoState::Running;) {
        if (video.push_frame(frame.data(), frame.size())) {
            ++i;
        } else {
            ++refused;
            std::this_thread::sleep_for(1ms);
        }
    }
    check(fs::file_size(path) == 11 && fs::exists(partial), "Exportar: hasta el final, el que habia sigue intacto");
    video.finish();
    check(!video.has_room(), "Exportar: tras acabar no entran mas");
    check(wait_for(video) && video.progress() > 0.999f && video.frames_written() == kFrames, "Exportar: termina con todos los fotogramas");
    std::printf("[INFO] La cola ha hecho esperar %u veces\n", refused);
    check(!fs::exists(partial), "Exportar: sin temporal");
    const Movie movie = watch(path);
    check(movie.h264 && movie.aac && movie.times.size() == kFrames && std::abs(movie.seconds - 6.0) < 0.08, "Exportar: 6 s, con la cola");

    // Lo que se oye es lo de offline_render, en su sitio.
    Score same = score;
    same.sample_rate = VideoWriter::kSampleRate;
    OfflineRenderer renderer(same);
    std::vector<float> wanted(2 * 6 * VideoWriter::kSampleRate);
    renderer.render(wanted.data(), 6 * VideoWriter::kSampleRate);
    const auto shift = static_cast<long>(std::lround(movie.sound_start * 48000.0));
    double best = 0.0;
    long lag = 0;
    for (long l = -2400; l <= 2400; l += 8) {
        double cross = 0.0, a = 1e-12, b = 1e-12;
        for (long n = 9600; n < 86400; n += 3) {
            const long m = n + l - shift;
            if (m < 0 || 2 * m >= static_cast<long>(movie.sound.size())) continue;
            const double x = wanted[2 * static_cast<std::size_t>(n)], y = movie.sound[2 * static_cast<std::size_t>(m)];
            cross += x * y, a += x * x, b += y * y;
        }
        if (cross / std::sqrt(a * b) > best) best = cross / std::sqrt(a * b), lag = l;
    }
    std::printf("[INFO] Parecido con offline_render: %.4f, con %ld muestras de retraso; pico %.3f\n", best, lag, peak(movie.sound));
    check(best > 0.99 && std::abs(lag) < 1200, "Exportar: suena lo mismo que offline_render, a su tiempo");
    std::vector<float> ending(movie.sound.end() - std::min<std::ptrdiff_t>(960, static_cast<std::ptrdiff_t>(movie.sound.size())), movie.sound.end());
    check(peak(movie.sound) > 0.02f && peak(ending) < 0.001f, "Exportar: se apaga hasta el silencio");
}

void test_cancel() {
    const VideoFormat format{640, 360, 30};
    const fs::path path = g_folder / "cancelado.mp4";
    const std::vector<std::uint8_t> frame = picture(format, 0);
    {
        VideoExport video;
        video.start(small_score(1, 64.0), path, format);
        for (int i = 0; i < 40;) {
            if (video.push_frame(frame.data(), frame.size())) ++i;
            else std::this_thread::sleep_for(1ms);
        }
        const auto begin = std::chrono::steady_clock::now();
        video.cancel();
        const std::chrono::duration<double, std::milli> spent = std::chrono::steady_clock::now() - begin;
        std::printf("[INFO] Cancelar tarda %.0f ms\n", spent.count());
        check(video.state() == VideoState::Idle && !fs::exists(path) && !fs::exists(VideoExport::partial_path(path)), "Cancelar: no queda nada");
        check(video.start(small_score(1, 64.0), path, format) && video.push_frame(frame.data(), frame.size()), "Cancelar: se puede volver a empezar");
        std::this_thread::sleep_for(100ms);
    } // Cerrar la app es destruirlo
    check(!fs::exists(path) && !fs::exists(VideoExport::partial_path(path)), "Cerrar la app a medias: tampoco");
    VideoExport video;
    video.start(small_score(1, 4.0), g_folder / "no_existe" / "x.mp4", format);
    while (video.state() == VideoState::Running) std::this_thread::sleep_for(1ms);
    check(video.state() == VideoState::Failed && !video.push_frame(frame.data(), frame.size()), "Una carpeta que no existe: falla sin colgarse");
}

// Un vídeo ya hecho, el que exporta la app en godot/tests/video_check.gd. `grid` es un texto con su duración en segundos, sus
// medidas y la luma de 16 x 9 casillas del último fotograma que se dibujó, por filas y de arriba abajo.
void check_file(const fs::path& path, const fs::path& grid) {
    constexpr std::uint32_t kColumns = 16, kRows = 9;
    std::ifstream file(grid);
    double seconds = 0.0;
    std::uint32_t width = 0, height = 0;
    std::vector<double> wanted(kColumns * kRows), seen(kColumns * kRows);
    file >> seconds >> width >> height;
    for (double& cell : wanted) file >> cell;
    check(static_cast<bool>(file), "Se sabe lo que se dibujo");

    const Movie movie = watch(path);
    std::printf("[INFO] %u x %u, %.2f s, %zu fotogramas, %.0f kB, pico del sonido %.2f\n", movie.width, movie.height, movie.seconds, movie.times.size(),
                static_cast<double>(fs::file_size(path)) / 1000.0, peak(movie.sound));
    check(movie.opened && movie.h264 && movie.aac && movie.sample_rate == 48000 && movie.channels == 2, "H.264 y AAC, a 48 kHz y en estereo");
    check(movie.width == width && movie.height == height && std::max(width, height) == 1920 && std::abs(movie.fps - 30.0) < 0.01, "  a su medida y a 30 fps");
    check(std::abs(movie.seconds - seconds) < 0.1 && std::abs(static_cast<double>(movie.times.size()) - seconds * 30.0) <= 1.0, "  dura lo que la pieza");
    double drift = 0.0;
    for (std::size_t i = 0; i < movie.times.size(); ++i) drift = std::max(drift, std::abs(movie.times[i] - static_cast<double>(i) / 30.0));
    check(!movie.times.empty() && drift < 0.001, "  con cada fotograma en su instante");
    if (movie.times.empty() || movie.sound.empty()) return check(false, "Hay imagen y sonido");

    const auto [darkest, brightest] = std::minmax_element(movie.brightness.begin(), movie.brightness.end());
    check(*darkest > 17.0 && *brightest - *darkest > 2.0, "La imagen no esta vacia y cambia");
    double right = 0.0, flipped = 0.0;
    for (std::uint32_t row = 0; row < kRows; ++row) {
        for (std::uint32_t column = 0; column < kColumns; ++column) {
            double sum = 0.0;
            int count = 0;
            for (std::uint32_t y = row * height / kRows; y < (row + 1) * height / kRows; y += 4) {
                for (std::uint32_t x = column * width / kColumns; x < (column + 1) * width / kColumns; x += 4, ++count) {
                    sum += movie.last.data[static_cast<std::size_t>(y) * movie.last.width + x];
                }
            }
            seen[row * kColumns + column] = sum / count;
        }
    }
    for (std::uint32_t i = 0; i < seen.size(); ++i) {
        right = std::max(right, std::abs(seen[i] - wanted[i]));
        flipped = std::max(flipped, std::abs(seen[i] - wanted[(kRows - 1 - i / kColumns) * kColumns + i % kColumns]));
    }
    std::printf("[INFO] Diferencia con lo dibujado: %.1f niveles; del reves, %.1f\n", right, flipped);
    check(right < 3.0 && flipped > 3.0 * right, "  y el ultimo fotograma es el que se dibujo, del derecho");

    const std::size_t second = 2 * 48000;
    int silent = 0;
    for (std::size_t at = 0; at + second <= movie.sound.size() - std::min(movie.sound.size(), 4 * second); at += second) {
        silent += peak({movie.sound.begin() + static_cast<std::ptrdiff_t>(at), movie.sound.begin() + static_cast<std::ptrdiff_t>(at + second)}) < 0.003f;
    }
    check(peak(movie.sound) > 0.05f && peak(movie.sound) <= 1.0f && silent <= 1, "Suena de principio a fin, sin saturar");
    const auto wanted_end = static_cast<std::size_t>(seconds * 48000.0) * 2;
    const std::size_t end = std::min(wanted_end, movie.sound.size());
    check(peak({movie.sound.begin() + static_cast<std::ptrdiff_t>(end - 960), movie.sound.begin() + static_cast<std::ptrdiff_t>(end)}) < 0.003f, "  y acaba en silencio");
}

} // namespace
#endif

// Sin argumentos, todas las pruebas; con una carpeta, deja en ella los vídeos; con `ver <vídeo> <casillas>`, mira uno hecho.
int main(int argc, char** argv) {
#ifdef _WIN32
    if (argc == 4 && std::string(argv[1]) == "ver") {
        CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        MFStartup(MF_VERSION, MFSTARTUP_LITE);
        check_file(argv[2], argv[3]);
        MFShutdown();
        CoUninitialize();
        std::printf("\n%s (%d fallos)\n", g_failures == 0 ? "TODO CORRECTO" : "HAY FALLOS", g_failures);
        return g_failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
    }
#endif
    test_nv12();
#ifdef _WIN32
    if (!can_write_video()) {
        std::printf("[INFO] Este Windows no trae Media Foundation\n");
        check(make_video_writer() == nullptr, "Sin Media Foundation: no hay escritor, y no pasa nada");
    } else {
        g_folder = argc > 1 ? fs::path(argv[1]) : fs::temp_directory_path() / ("chroma_video_" + std::to_string(GetCurrentProcessId()));
        fs::create_directories(g_folder);
        CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        MFStartup(MF_VERSION, MFSTARTUP_LITE);
        test_writer(1920, 1080, 45);
        test_writer(1152, 648, 45);
        test_writer(1152, 648, 45, false);
        test_writer(1918, 1078, 10);
        test_writer(1080, 1920, 10);
        test_export();
        test_cancel();
        MFShutdown();
        CoUninitialize();
        if (argc < 2) fs::remove_all(g_folder);
    }
#else
    (void)argc, (void)argv;
    check(make_video_writer() == nullptr, "Sin escritor en esta plataforma");
#endif
    std::printf("\n%s (%d fallos)\n", g_failures == 0 ? "TODO CORRECTO" : "HAY FALLOS", g_failures);
    return g_failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}

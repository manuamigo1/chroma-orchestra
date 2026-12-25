// VideoWriter de Windows, con Media Foundation.
#include "chroma/video_writer.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <vector>

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <codecapi.h>
#include <wrl/client.h>

#include "nv12.h"

using Microsoft::WRL::ComPtr;

namespace chroma {
namespace {

constexpr LONGLONG kSecond = 10'000'000; // Media Foundation cuenta en unidades de 100 ns
constexpr UINT32 kChannels = 2;
constexpr UINT32 kAacBytesPerSecond = 24000; // 192 kbps, el tope del codificador de Windows
constexpr UINT32 kKeyframeSeconds = 2;

// Las dos DLL se cargan en diferido: antes de llamar a nada hay que saber que están.
bool has_media_foundation() noexcept {
    static const bool found = LoadLibraryExW(L"mfplat.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32) != nullptr &&
                              LoadLibraryExW(L"mfreadwrite.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32) != nullptr;
    return found;
}

LONGLONG time_of(std::uint64_t index, std::uint32_t rate) noexcept {
    return static_cast<LONGLONG>(index * static_cast<std::uint64_t>(kSecond) / rate);
}

class MediaFoundationWriter final : public VideoWriter {
public:
    explicit MediaFoundationWriter(bool hardware) : hardware_(hardware) {}
    ~MediaFoundationWriter() override {
        release();
        if (started_) MFShutdown();
        if (com_) CoUninitialize();
    }

    bool open(const std::filesystem::path& path, const VideoFormat& format) override {
        if (sink_ || !format.is_valid()) return fail("Formato de video", E_INVALIDARG);
        // Con COM ya iniciado de otra forma en este hilo, Media Foundation funciona igual.
        com_ = com_ || SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
        if (!started_) {
            const HRESULT hr = MFStartup(MF_VERSION, MFSTARTUP_LITE);
            if (FAILED(hr)) return fail("Media Foundation", hr);
            started_ = true;
        }
        format_ = format;
        // Si el codificador de la tarjeta grafica no quiere este formato, el de Windows por software.
        return (hardware_ && open_sink(path, true)) || (release(), open_sink(path, false));
    }

    bool write_frame(const std::uint8_t* rgba) override {
        if (!sink_) return false;
        const DWORD bytes = format_.width * format_.height * 3 / 2;
        ComPtr<IMFMediaBuffer> buffer;
        BYTE* data = nullptr;
        HRESULT hr = MFCreateMemoryBuffer(bytes, &buffer);
        if (SUCCEEDED(hr)) hr = buffer->Lock(&data, nullptr, nullptr);
        if (FAILED(hr)) return fail("Fotograma", hr);
        rgba_to_nv12(rgba, format_.width, format_.height, data);
        buffer->Unlock();
        buffer->SetCurrentLength(bytes);
        const std::uint64_t index = frames_++;
        return send(video_, buffer.Get(), time_of(index, format_.fps), time_of(index + 1, format_.fps), "Fotograma");
    }

    bool write_audio(const float* stereo, std::uint32_t frames) override {
        if (!sink_) return false;
        if (frames == 0) return true;
        const DWORD bytes = frames * kChannels * sizeof(std::int16_t);
        ComPtr<IMFMediaBuffer> buffer;
        BYTE* data = nullptr;
        HRESULT hr = MFCreateMemoryBuffer(bytes, &buffer);
        if (SUCCEEDED(hr)) hr = buffer->Lock(&data, nullptr, nullptr);
        if (FAILED(hr)) return fail("Sonido", hr);
        auto* const out = reinterpret_cast<std::int16_t*>(data);
        for (std::uint32_t i = 0; i < frames * kChannels; ++i) {
            out[i] = static_cast<std::int16_t>(std::lround(std::clamp(stereo[i], -1.0f, 1.0f) * 32767.0f));
        }
        buffer->Unlock();
        buffer->SetCurrentLength(bytes);
        const std::uint64_t from = samples_;
        samples_ += frames;
        return send(audio_, buffer.Get(), time_of(from, kSampleRate), time_of(samples_, kSampleRate), "Sonido");
    }

    bool close() override {
        if (!sink_) return false;
        const HRESULT hr = sink_->Finalize(); // Espera a los codificadores y escribe el indice
        release();
        return SUCCEEDED(hr) || fail("Cierre", hr);
    }

private:
    bool open_sink(const std::filesystem::path& path, bool hardware) {
        ComPtr<IMFAttributes> options;
        // Con un flujo propio, y no con la ruta, el archivo puede llamarse como sea y se cierra cuando se le dice.
        HRESULT hr = MFCreateFile(MF_ACCESSMODE_READWRITE, MF_OPENMODE_DELETE_IF_EXIST, MF_FILEFLAGS_NONE, path.c_str(), &file_);
        if (FAILED(hr)) return fail("Archivo", hr);
        if (SUCCEEDED(hr)) hr = MFCreateAttributes(&options, 2);
        if (SUCCEEDED(hr)) hr = options->SetGUID(MF_TRANSCODE_CONTAINERTYPE, MFTranscodeContainerType_MPEG4);
        if (SUCCEEDED(hr)) hr = options->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, hardware ? TRUE : FALSE);
        if (SUCCEEDED(hr)) hr = MFCreateSinkWriterFromURL(nullptr, file_.Get(), options.Get(), &sink_);
        if (FAILED(hr)) return fail("Contenedor", hr);
        hr = add_video();
        if (FAILED(hr)) return fail("Codificador H.264", hr);
        hr = add_audio();
        if (FAILED(hr)) return fail("Codificador AAC", hr);
        hr = sink_->BeginWriting();
        return SUCCEEDED(hr) || fail("Inicio", hr);
    }

    HRESULT video_type(const GUID& subtype, ComPtr<IMFMediaType>& type) const {
        HRESULT hr = MFCreateMediaType(&type);
        if (SUCCEEDED(hr)) hr = type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
        if (SUCCEEDED(hr)) hr = type->SetGUID(MF_MT_SUBTYPE, subtype);
        if (SUCCEEDED(hr)) hr = type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
        if (SUCCEEDED(hr)) hr = MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, format_.width, format_.height);
        if (SUCCEEDED(hr)) hr = MFSetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, format_.fps, 1);
        if (SUCCEEDED(hr)) hr = MFSetAttributeRatio(type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
        // Sin esto, cada reproductor supone un color distinto segun el tamaño.
        if (SUCCEEDED(hr)) hr = type->SetUINT32(MF_MT_VIDEO_PRIMARIES, MFVideoPrimaries_BT709);
        if (SUCCEEDED(hr)) hr = type->SetUINT32(MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709);
        if (SUCCEEDED(hr)) hr = type->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709);
        if (SUCCEEDED(hr)) hr = type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
        return hr;
    }

    HRESULT add_video() {
        ComPtr<IMFMediaType> coded, raw;
        HRESULT hr = video_type(MFVideoFormat_H264, coded);
        if (SUCCEEDED(hr)) hr = coded->SetUINT32(MF_MT_AVG_BITRATE, format_.bit_rate());
        if (SUCCEEDED(hr)) hr = coded->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_High);
        if (SUCCEEDED(hr)) hr = sink_->AddStream(coded.Get(), &video_);
        if (SUCCEEDED(hr)) hr = video_type(MFVideoFormat_NV12, raw);
        if (SUCCEEDED(hr)) hr = raw->SetUINT32(MF_MT_DEFAULT_STRIDE, format_.width); // Positivo: la fila de arriba, primero
        if (SUCCEEDED(hr)) hr = raw->SetUINT32(MF_MT_ALL_SAMPLES_INDEPENDENT, TRUE);
        if (FAILED(hr)) return hr;
        ComPtr<IMFAttributes> tuning;
        hr = MFCreateAttributes(&tuning, 2);
        if (SUCCEEDED(hr)) hr = tuning->SetUINT32(CODECAPI_AVEncMPVGOPSize, kKeyframeSeconds * format_.fps);
        // Con fotogramas B, el .mp4 de Windows empieza un fotograma tarde y la imagen se atrasa del sonido.
        if (SUCCEEDED(hr)) hr = tuning->SetUINT32(CODECAPI_AVEncMPVDefaultBPictureCount, 0);
        if (SUCCEEDED(hr)) hr = sink_->SetInputMediaType(video_, raw.Get(), tuning.Get());
        if (FAILED(hr)) hr = sink_->SetInputMediaType(video_, raw.Get(), nullptr); // Uno que no se deja ajustar
        return hr;
    }

    static HRESULT audio_type(const GUID& subtype, ComPtr<IMFMediaType>& type) {
        HRESULT hr = MFCreateMediaType(&type);
        if (SUCCEEDED(hr)) hr = type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        if (SUCCEEDED(hr)) hr = type->SetGUID(MF_MT_SUBTYPE, subtype);
        if (SUCCEEDED(hr)) hr = type->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        if (SUCCEEDED(hr)) hr = type->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, kSampleRate);
        if (SUCCEEDED(hr)) hr = type->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, kChannels);
        return hr;
    }

    HRESULT add_audio() {
        ComPtr<IMFMediaType> coded, raw;
        HRESULT hr = audio_type(MFAudioFormat_AAC, coded);
        if (SUCCEEDED(hr)) hr = coded->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, kAacBytesPerSecond);
        if (SUCCEEDED(hr)) hr = sink_->AddStream(coded.Get(), &audio_);
        if (SUCCEEDED(hr)) hr = audio_type(MFAudioFormat_PCM, raw);
        constexpr UINT32 kAlign = kChannels * sizeof(std::int16_t);
        if (SUCCEEDED(hr)) hr = raw->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, kAlign);
        if (SUCCEEDED(hr)) hr = raw->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, kAlign * kSampleRate);
        if (SUCCEEDED(hr)) hr = sink_->SetInputMediaType(audio_, raw.Get(), nullptr);
        return hr;
    }

    bool send(DWORD stream, IMFMediaBuffer* buffer, LONGLONG from, LONGLONG to, const char* what) {
        ComPtr<IMFSample> sample;
        HRESULT hr = MFCreateSample(&sample);
        if (SUCCEEDED(hr)) hr = sample->AddBuffer(buffer);
        if (SUCCEEDED(hr)) hr = sample->SetSampleTime(from);
        if (SUCCEEDED(hr)) hr = sample->SetSampleDuration(to - from);
        if (SUCCEEDED(hr)) hr = sink_->WriteSample(stream, sample.Get());
        return SUCCEEDED(hr) || fail(what, hr);
    }

    void release() {
        sink_.Reset();
        if (file_) file_->Close(); // Aunque algo de Media Foundation lo retenga todavia, el archivo ya se puede borrar
        file_.Reset();
        frames_ = samples_ = 0;
    }

    bool fail(const char* what, HRESULT hr) {
        char text[96];
        std::snprintf(text, sizeof text, "%s: error 0x%08lX", what, static_cast<unsigned long>(hr));
        error_ = text;
        return false;
    }

    const bool hardware_;
    VideoFormat format_;
    ComPtr<IMFByteStream> file_;
    ComPtr<IMFSinkWriter> sink_;
    DWORD video_ = 0;
    DWORD audio_ = 0;
    std::uint64_t frames_ = 0;
    std::uint64_t samples_ = 0;
    bool com_ = false;
    bool started_ = false;
};

} // namespace

bool can_write_video() { return has_media_foundation(); }

std::unique_ptr<VideoWriter> make_video_writer(bool hardware) {
    if (!can_write_video()) return nullptr;
    return std::make_unique<MediaFoundationWriter>(hardware);
}

} // namespace chroma

#include "chroma/video_writer.h"

// Plataformas que aún no tienen su VideoWriter: AVAssetWriter en iOS, y AMediaCodec con AMediaMuxer en Android.
namespace chroma {

std::unique_ptr<VideoWriter> make_video_writer(bool) { return nullptr; }
bool can_write_video() { return false; }

} // namespace chroma

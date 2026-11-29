#include "debug_wav.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

namespace intono_shim {

namespace {

void put32(uint8_t* p, uint32_t v) {
  p[0] = uint8_t(v);
  p[1] = uint8_t(v >> 8);
  p[2] = uint8_t(v >> 16);
  p[3] = uint8_t(v >> 24);
}
void put16(uint8_t* p, uint16_t v) {
  p[0] = uint8_t(v);
  p[1] = uint8_t(v >> 8);
}

}  // namespace

double write_debug_wav(const ReplayRing& ring, const char* path) {
  if (!path || !ring.armed() || !ring.frozen()) return -1.0;
  const int64_t first = ring.first_frame();
  const int64_t end = ring.end_frame();
  const int rate = ring.sample_rate();
  if (end <= first || rate <= 0 || end - first > 0x7fffffff / 2 - 44) return -1.0;
  const uint32_t frames = uint32_t(end - first);

  FILE* f = std::fopen(path, "wb");
  if (!f) return -1.0;
  uint8_t h[44] = {'R', 'I', 'F', 'F', 0, 0, 0, 0, 'W', 'A', 'V', 'E', 'f', 'm', 't', ' ', 16, 0, 0, 0, 1, 0, 1, 0,
                   0,   0,   0,   0,   0, 0, 0, 0,   2,   0,   16,  0,   'd', 'a', 't', 'a', 0, 0, 0, 0};
  put32(h + 4, 36 + frames * 2);
  put32(h + 24, uint32_t(rate));
  put32(h + 28, uint32_t(rate) * 2);   // byte rate
  put32(h + 40, frames * 2);
  bool ok = std::fwrite(h, 1, sizeof h, f) == sizeof h;

  std::vector<float> in(4096);
  std::vector<uint8_t> out(4096 * 2);
  for (int64_t at = first; ok && at < end;) {
    const int n = int(std::min<int64_t>(4096, end - at));
    if (ring.copy(at, in.data(), n) != n) {
      ok = false;
      break;
    }
    for (int i = 0; i < n; ++i) {
      const float v = std::clamp(in[i], -1.0f, 1.0f);
      put16(&out[size_t(i) * 2], uint16_t(int16_t(std::lrintf(v * 32767.0f))));
    }
    ok = std::fwrite(out.data(), 1, size_t(n) * 2, f) == size_t(n) * 2;
    at += n;
  }
  ok = (std::fclose(f) == 0) && ok;
  if (!ok) {
    std::remove(path);
    return -1.0;
  }
  return double(first) / double(rate);
}

}  // namespace intono_shim

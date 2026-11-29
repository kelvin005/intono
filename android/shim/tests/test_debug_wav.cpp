// Debug-only WAV export of a frozen replay ring (Kelechi, 2026-11-29; ADR 0013 note). Compiled only into debug and profile builds of the
// Android library (INTONO_DEBUG_AUDIO_EXPORT); a release library has no code that writes audio. Written before the writer.
#include <gtest/gtest.h>

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "debug_wav.hpp"
#include "replay_ring.hpp"

using intono_shim::ReplayRing;

namespace {

std::string tmp_path(const char* name) {
  const char* d = std::getenv("TMPDIR");
  return std::string(d ? d : "/tmp") + "/" + name;
}

std::vector<uint8_t> slurp(const std::string& p) {
  std::vector<uint8_t> b;
  FILE* f = std::fopen(p.c_str(), "rb");
  if (!f) return b;
  uint8_t buf[4096];
  size_t n;
  while ((n = std::fread(buf, 1, sizeof buf, f)) > 0) b.insert(b.end(), buf, buf + n);
  std::fclose(f);
  return b;
}

uint32_t u32(const std::vector<uint8_t>& b, size_t o) { return b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (uint32_t(b[o + 3]) << 24); }
uint16_t u16(const std::vector<uint8_t>& b, size_t o) { return uint16_t(b[o] | (b[o + 1] << 8)); }

// feeds `seconds` of a 440 Hz sine (amplitude 0.5) starting at absolute frame `from`, in blocks of 192
void feed(ReplayRing& r, int rate, int from, int frames) {
  std::vector<float> blk(192);
  for (int done = 0; done < frames; done += 192) {
    const int n = std::min(192, frames - done);
    for (int i = 0; i < n; ++i) blk[i] = 0.5f * std::sin(6.2831853f * 440.0f * float(from + done + i) / float(rate));
    r.on_input(blk.data(), n);
  }
}

}  // namespace

TEST(DebugWav, AFrozenRingBecomesAMono16BitWavAndTheStartOffsetIsReturned) {
  ReplayRing r;
  const int rate = 48000;
  feed(r, rate, 0, 24000);                 // half a second heard before the run: not part of it
  ASSERT_TRUE(r.arm(rate, 10.0));
  feed(r, rate, 24000, 48000);            // one second of the run
  r.freeze();
  const std::string p = tmp_path("intono_debug_wav_test.wav");
  const double offset = intono_shim::write_debug_wav(r, p.c_str());
  EXPECT_NEAR(offset, 0.5, 1e-9);          // the engine's clock: the run's first frame is at 0.5 s
  const auto b = slurp(p);
  ASSERT_GE(b.size(), 44u);
  EXPECT_EQ(std::memcmp(b.data(), "RIFF", 4), 0);
  EXPECT_EQ(std::memcmp(b.data() + 8, "WAVEfmt ", 8), 0);
  EXPECT_EQ(u16(b, 20), 1);                // PCM
  EXPECT_EQ(u16(b, 22), 1);                // mono
  EXPECT_EQ(u32(b, 24), uint32_t(rate));
  EXPECT_EQ(u16(b, 34), 16);
  EXPECT_EQ(std::memcmp(b.data() + 36, "data", 4), 0);
  EXPECT_EQ(u32(b, 40), 48000u * 2u);
  EXPECT_EQ(b.size(), 44u + 48000u * 2u);
  EXPECT_EQ(u32(b, 4), uint32_t(b.size() - 8));
  // the samples are the ring's, to 16-bit resolution
  int worst = 0;
  for (int i = 0; i < 48000; i += 97) {
    const int16_t s = int16_t(u16(b, 44 + 2 * i));
    const double want = 0.5 * std::sin(6.2831853 * 440.0 * double(24000 + i) / rate) * 32767.0;
    worst = std::max(worst, int(std::fabs(double(s) - want)));
  }
  EXPECT_LE(worst, 4);
  std::remove(p.c_str());
}

TEST(DebugWav, NothingIsWrittenUnlessTheRingIsFrozenAndHoldsAudio) {
  ReplayRing r;
  const std::string p = tmp_path("intono_debug_wav_none.wav");
  std::remove(p.c_str());
  EXPECT_LT(intono_shim::write_debug_wav(r, p.c_str()), 0.0) << "not armed";
  ASSERT_TRUE(r.arm(48000, 5.0));
  feed(r, 48000, 0, 4800);
  EXPECT_LT(intono_shim::write_debug_wav(r, p.c_str()), 0.0) << "armed but still recording";
  EXPECT_TRUE(slurp(p).empty()) << "no file is created";
  r.freeze();
  EXPECT_LT(intono_shim::write_debug_wav(r, nullptr), 0.0);
  EXPECT_LT(intono_shim::write_debug_wav(r, "/nonexistent-dir/x.wav"), 0.0);
}

TEST(DebugWav, ALongRunKeepsOnlyWhatTheRingKeptAndClips) {
  ReplayRing r;
  const int rate = 8000;
  ASSERT_TRUE(r.arm(rate, 1.0));          // a one second ring
  std::vector<float> loud(rate * 3, 2.0f); // three seconds, over full scale
  for (size_t i = 0; i < loud.size(); i += 160) r.on_input(loud.data() + i, 160);
  r.freeze();
  const std::string p = tmp_path("intono_debug_wav_long.wav");
  const double offset = intono_shim::write_debug_wav(r, p.c_str());
  EXPECT_NEAR(offset, 2.0, 1e-9);          // the last second of three
  const auto b = slurp(p);
  ASSERT_EQ(b.size(), 44u + rate * 2u);
  EXPECT_EQ(int16_t(u16(b, 44)), 32767);   // clipped, not wrapped
  std::remove(p.c_str());
}

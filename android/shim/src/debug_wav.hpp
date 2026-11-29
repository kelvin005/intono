// Debug-only WAV export of a frozen replay ring (Kelechi, 2026-11-29; ADR 0013 note).
//
// ADR 0013: audio stays in RAM and is never written to disk. This is the single, deliberate exception, for developer analysis of a
// run, and it exists only in debug and profile builds of the Android library: Gradle compiles it in (INTONO_DEBUG_AUDIO_EXPORT) for
// every build type except release, the app asks for it only when the player turned on "Keep this run's audio" (off by default), and
// a release library contains no code that writes audio.
#pragma once
#include "replay_ring.hpp"

namespace intono_shim {

// Writes the frozen ring (everything it kept) to `path` as a mono 16-bit PCM WAV at the ring's sample rate. Returns the engine-clock
// time in seconds of the file's first sample, or a negative number if nothing was written (not armed, not frozen, empty, or the file
// cannot be created).
double write_debug_wav(const ReplayRing& ring, const char* path);

}  // namespace intono_shim

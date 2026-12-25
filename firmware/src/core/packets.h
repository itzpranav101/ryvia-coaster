#pragma once
#include <stddef.h>
#include <string.h>
#include "clock.h"

struct Settings {
  uint16_t intervalMin = 60, goalSips = 16, minLiftMs = 2000, spare = 0;
  uint32_t maxLiftMs = 300000;
  uint8_t hue = 140, escalate = 0b111, quietStart = 22, quietEnd = 7;
  int32_t tzOffsetMin = 0;
  uint16_t psEmpty = 0, psBottle = 0;
};
static_assert(sizeof(Settings) == 24 && offsetof(Settings, maxLiftMs) == 8 && offsetof(Settings, hue) == 12 &&
              offsetof(Settings, tzOffsetMin) == 16 && offsetof(Settings, psEmpty) == 20, "the app expects this layout");

struct __attribute__((packed)) Status {
  uint16_t drinksToday, goal; uint8_t mode, bottle, reminding, calibrated; uint16_t prox, lux;
  uint32_t sinceDrinkS, unixTime; uint16_t logCount;
};
struct LogEntry { uint32_t t; uint16_t liftMs, flags; };
struct __attribute__((packed)) LogEntry2 { uint32_t seq; LogEntry e; };
static_assert(sizeof(Status) == 22 && offsetof(Status, sinceDrinkS) == 12 && offsetof(Status, logCount) == 20, "status layout");
static_assert(sizeof(LogEntry) == 8 && sizeof(LogEntry2) == 12, "packet sizes");
struct TimerCmd { uint8_t op, flags, hue, spare; uint32_t seconds; };
struct TimerState { uint8_t state, flags, hue, spare; uint32_t totalMs, remainingMs; };
struct Presence { uint8_t enabled = 0, minutes = 5; };
struct __attribute__((packed)) SharedDay {
  int32_t localDay = 0; uint16_t sipsElsewhere = 0;
  uint16_t on(int32_t today) const { return today >= 0 && today == localDay ? sipsElsewhere : 0; }
};
static_assert(sizeof(TimerCmd) == 8 && sizeof(TimerState) == 12 && sizeof(Presence) == 2 && sizeof(SharedDay) == 6, "packet sizes");

template <class T> T clampTo(T v, T lo, T hi) { return v < lo ? lo : v > hi ? hi : v; }

inline Settings acceptSettings(Settings n, const Settings &cur) {
  n.intervalMin = clampTo<uint16_t>(n.intervalMin, 1, 1440);
  n.goalSips = clampTo<uint16_t>(n.goalSips, 1, 200);
  if (n.minLiftMs < 200) n.minLiftMs = 200;
  n.maxLiftMs = clampTo<uint32_t>(n.maxLiftMs, n.minLiftMs + 1000u, 3600000u);
  n.escalate &= 7;
  if (n.quietStart > 23) n.quietStart = cur.quietStart;
  if (n.quietEnd > 23) n.quietEnd = cur.quietEnd;
  if (n.tzOffsetMin < -1440 || n.tzOffsetMin > 1440) n.tzOffsetMin = cur.tzOffsetMin;
  n.psEmpty = cur.psEmpty; n.psBottle = cur.psBottle;
  return n;
}

inline Presence acceptPresence(Presence n) { n.enabled = n.enabled != 0; n.minutes = clampTo<uint8_t>(n.minutes, 1, 60); return n; }

constexpr size_t MAX_NAME = 20;
inline bool nameOk(const uint8_t *s, size_t n) {
  if (n < 1 || n > MAX_NAME) return false;
  for (size_t i = 0; i < n;) {
    const uint8_t c = s[i]; const int more = c < 0x80 ? 0 : c >> 5 == 6 ? 1 : c >> 4 == 14 ? 2 : c >> 3 == 30 ? 3 : -1;
    if (more < 0 || i + more >= n) return false;
    uint32_t p = more ? c & (0x3F >> more) : c;
    for (int k = 1; k <= more; k++) { if (s[i + k] >> 6 != 2) return false; p = p << 6 | (s[i + k] & 0x3F); }
    constexpr uint32_t LEAST[] = {0, 0x80, 0x800, 0x10000};
    if (p < LEAST[more] || p > 0x10FFFF || (p >= 0xD800 && p < 0xE000) || p < 0x20 || (p >= 0x7F && p < 0xA0)) return false;
    i += more + 1;
  }
  return true;
}

inline Settings echoSettings(Settings own, const Settings &sent) { own.spare = sent.spare; own.psEmpty = sent.psEmpty; own.psBottle = sent.psBottle; return own; }

struct DayCount {
  uint16_t drinks = 0, early = 0; int32_t day = -1;
  void add(bool clockSet) { if (drinks < 65535) drinks++; if (!clockSet && early < 65535) early++; }
  bool undo() { if (!drinks) return false; drinks--; if (early) early--; return true; }
  bool tick(int32_t today) {
    if (today < 0) return false;
    bool fresh = today != day; if (fresh) { day = today; drinks = early; }
    early = 0; return fresh;
  }
};

struct Party {
  static constexpr ms_t LASTS_MS = 4000;
  bool done = true;
  void powerUp(uint32_t here, uint16_t goal) { done = here >= goal; }
  void newDay() { done = false; elsewhere = 0; }
  void sip(uint32_t here, uint16_t goal) { if (here + elsewhere == goal) done = false; }
  bool tick(uint32_t here, uint32_t others, uint16_t goal, ms_t now) {
    if (here + elsewhere < goal && here + others >= goal) done = true;
    elsewhere = others;
    if (done || here + others < goal) { t0 = -1; return false; }
    if (t0 < 0) t0 = now;
    if (now - t0 > LASTS_MS) { done = true; t0 = -1; }
    return !done;
  }
 private:
  uint32_t elsewhere = 0;
  ms_t t0 = -1;
};

inline bool quietAt(const Settings &s, bool clockSet, int hour, bool ifUnknown) {
  if (s.quietStart == s.quietEnd) return false;
  if (!clockSet) return ifUnknown;
  return s.quietStart > s.quietEnd ? (hour >= s.quietStart || hour < s.quietEnd) : (hour >= s.quietStart && hour < s.quietEnd);
}

struct DrinkLog {
  static constexpr uint32_t N = 256, MAGIC = 0x31475243;
  uint32_t magic = MAGIC, next = 0;
  uint16_t count = 0, spare = 0;
  LogEntry e[N] = {};
  void add(const LogEntry &x) { e[next % N] = x; next++; if (count < N) count++; }
  uint32_t first() const { return next - count; }
  const LogEntry &at(uint32_t seq) const { return e[seq % N]; }
  bool valid() const { return magic == MAGIC && count <= N && count <= next; }
};
static_assert(sizeof(DrinkLog) == 12 + 8 * 256, "stored in flash");

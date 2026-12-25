#pragma once
#include <stdint.h>

using ms_t = int64_t;

struct ClockRule {
  static constexpr int64_t SET_FROM = 1700000000000, WRITTEN = 1798000000000, TOO_LATE = WRITTEN + 20 * 365 * 86400000LL;
  static constexpr int64_t SMALL = 120000, SAME = 2000;
  static bool known(int64_t ms) { return ms > SET_FROM; }
  bool app(int64_t ms, int64_t own) { if (!known(ms)) return false; byApp = true; if (fine && far(ms, own) < SAME) return false; fine = false; return true; }
  bool service(int64_t ms, int64_t own) {
    if (ms < WRITTEN || ms > TOO_LATE || (byApp && known(own) && far(ms, own) > SMALL)) return false;
    return fine = true;
  }
 private:
  bool byApp = false, fine = false;
  static int64_t far(int64_t a, int64_t b) { return a > b ? a - b : b - a; }
};

struct RelayClock {
  static constexpr int64_t DAY = 86400000, LONG = 183 * DAY;
  void begin(uint64_t newest) { if (newest <= (uint64_t)ClockRule::TOO_LATE && (int64_t)newest > seen) seen = (int64_t)newest; }
  void app() { byApp = true; }
  void service(int64_t ms, ms_t up) { if (ms >= ClockRule::WRITTEN && ms <= ClockRule::TOO_LATE) { heard = true; zero = ms - up; } }
  int64_t at(int64_t own, ms_t up) const { return heard && own - (zero + up) > DAY ? zero + up : own; }
  bool counts(int64_t own, ms_t up) const {
    const int64_t apart = own - (zero + up); return (byApp && heard && apart <= DAY && apart >= -DAY) || at(own, up) <= seen + up + LONG;
  }
 private:
  int64_t zero = 0, seen = ClockRule::WRITTEN; bool heard = false, byApp = false;
};

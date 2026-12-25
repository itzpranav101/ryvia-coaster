#pragma once
#include "clock.h"

enum class Bottle : uint8_t { Unknown, On, Lifted };
enum class BottleEvent : uint8_t { None, Placed, Lifted, Drink, LongReturn, Nudge };

inline uint32_t irLevel(uint32_t on, uint32_t off, uint32_t reads, uint32_t mul) {
  uint32_t v = on > off && reads ? (on - off) * 16 * mul / reads : 0; return v > 65520 ? 65520 : v;
}
constexpr uint16_t MIN_SPAN = 160;

struct BottleSense {
  Bottle state = Bottle::Unknown;
  ms_t liftStart = 0, lastLiftMs = 0;
  bool liftBySun = false;
  bool liftSeen = false;

  BottleEvent update(ms_t now, uint16_t prox, bool sun, uint16_t high, uint16_t low, uint32_t minLift, uint32_t maxLift) {
    Bottle s = sun ? Bottle::Lifted : prox >= high ? Bottle::On : prox <= low ? Bottle::Lifted : state;
    if (s != cand) { cand = s; same = 0; }
    if (same < 200) same++;
    if (s == state || same < (sun ? 6 : 2)) return BottleEvent::None;
    Bottle old = state; state = s;
    if (s == Bottle::Lifted) { liftStart = now; liftBySun = sun; liftSeen = old == Bottle::On; return BottleEvent::Lifted; }
    if (old != Bottle::Lifted || !liftSeen) return BottleEvent::Placed;
    lastLiftMs = now - liftStart;
    return lastLiftMs > (ms_t)maxLift ? BottleEvent::LongReturn : lastLiftMs >= (ms_t)minLift ? BottleEvent::Drink : BottleEvent::Nudge;
  }
  void force(Bottle b) { state = cand = b; same = 200; liftSeen = false; }
  void settle() { cand = state; same = 200; }
 private:
  Bottle cand = Bottle::Unknown;
  uint8_t same = 0;
};

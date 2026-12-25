#pragma once
#include "../../src/core/heat.h"
#include "../../src/core/light.h"
#include "../../src/core/timer.h"

template <int N, class T> Frame<N, Rgb> coolDown(Frame<N> f, const T (&tab)[N], LightBudget &b, const HeatGuard &h, bool everyday, bool load, float pulse, ms_t now) {
  LightBudget::Caps c = b.caps(now); float m = c.total;
  if (everyday && m > GLOW_MA) m = GLOW_MA;
  if (load && m > b.max.load) m = b.max.load;
  if (m > h.cap()) m = h.cap();
  applyTrim(f, tab); f.limit(m, c.led); f.breathe(pulse); f.scale(h.level());
  return f.toLeds(m, c.led);
}

template <int N> void arcOnFaint(Frame<N> &f, const Ring<N> &ring, float turns, uint8_t hue, float room) {
  const Mix m = mixOf(hue, 230);
  f.fill(light(m, levelFor(L_GAUGE_REST, room))); ring.arc(f, turns, m, levelFor(L_GAUGE, room));
}
template <int N> void timerArc(Frame<N> &f, const Ring<N> &ring, float share, uint8_t hue, float room) {
  arcOnFaint(f, ring, fmaxf(share, ring.from[1] / 360), hue, room);
  const Light rest = light(mixOf(hue, 230), levelFor(L_GAUGE_REST, room));
  for (auto &p : f.px) if (p.r + p.g + p.b < rest.r + rest.g + rest.b) p = rest;
}

enum class Show : uint8_t { Dark = 0, Gauge = 2, Timer = 3, TimerRings = 4, AlarmRings = 5, Reminder = 6, Party = 7, Pairing = 8, Calibration = 9, Test = 11 };
struct ShowIn {
  bool test = false, calibration = false, pairing = false;
  Rings ringing = Rings::Nothing;
  bool reminder = false, timer = false, away = false, party = false;
};
inline Show whatShows(const ShowIn &i) {
  if (i.test) return Show::Test;
  if (i.calibration) return Show::Calibration;
  if (i.pairing) return Show::Pairing;
  if (i.ringing != Rings::Nothing) return i.ringing == Rings::Timer ? Show::TimerRings : Show::AlarmRings;
  if (i.reminder) return Show::Reminder;
  if (i.timer) return Show::Timer;
  return i.away ? Show::Dark : i.party ? Show::Party : Show::Gauge;
}

inline float shareOf(const Timer &t, ms_t now) { TimerState s = t.state(now); return s.totalMs ? s.remainingMs / (float)s.totalMs : 0; }
inline bool lastSeconds(const Timer &t, ms_t now) { return t.phase == TimerPhase::Running && t.leftMs(now) <= 10000; }
inline float lastPulse(const Timer &t, ms_t now) { return 0.5f + 0.5f * cosf((t.leftMs(now) % 1000) * 0.0062831853f); }

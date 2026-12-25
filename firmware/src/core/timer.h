#pragma once
#include <initializer_list>
#include "heat.h"
#include "packets.h"
#include "reminder.h"

enum class Rings : uint8_t { Nothing, Timer, Alarm };
constexpr uint8_t RING_BUZZ = 2, RING_VIBRATE = 4, RING_LIFT = 8;
constexpr ms_t RING_MS = 3 * 60000, RING_EVERY_MS = 20000;
constexpr ms_t RING_DEAF_MS = 500;

struct Ringer {
  Rings who = Rings::Nothing;
  bool on() const { return who != Rings::Nothing; }
  void start(Rings w, uint8_t f, ms_t now) { cut |= on(); who = w; flags = f; t0 = now; step = 0; }
  void stop() { cut |= on(); who = Rings::Nothing; }
  bool lifted(ms_t now) {
    if (!on() || !(flags & RING_LIFT) || now - t0 < RING_DEAF_MS) return false;
    stop(); return true;
  }
  AlertOut tick(ms_t now) {
    if (on() && now - t0 >= RING_MS) { stop(); cut = false; AlertOut o; o.stopSound = o.gaveUp = true; return o; }
    AlertOut o; o.stopSound = cut; cut = false;
    if (!on() || now - t0 < step * RING_EVERY_MS) return o;
    step = (int)((now - t0) / RING_EVERY_MS) + 1;
    o.buzzer = flags & RING_BUZZ; o.motor = flags & RING_VIBRATE; if (o.buzzer || o.motor) o.play = Sound::Ring;
    return o;
  }
 private:
  uint8_t flags = 0;
  bool cut = false;
  int step = 0;
  ms_t t0 = 0;
};

struct Step { uint16_t ms; uint8_t what; };
constexpr Step S_CHIRP2[] = {{400, B}, {200, 0}, {400, B}}, S_CHIRP1[] = {{300, B}}, S_VIBE[] = {{600, M}};
constexpr Step S_RING[] = {{400, B}, {200, 0}, {400, B}, {600, M}};
constexpr Step S_FIND[] = {{120, B}, {120, 0}, {120, B}, {120, 0}, {120, B}};
constexpr Step S_FEEL_CHIRP[] = {{120, B}}, S_FEEL_VIBE[] = {{250, M}};
constexpr uint8_t PR_FEEL = 0, PR_REMINDER = 1, PR_RING = 2, PR_FIND = 4;

constexpr uint8_t SILENT_FORCE = 50, BUZZ_DUTY_LEAST = 2;
struct Strength {
  uint8_t vibration = 100, chirp = 100; bool silent = false;
  uint8_t force() const { return silent && vibration > SILENT_FORCE ? SILENT_FORCE : vibration; }
};
inline uint8_t motorDuty(uint8_t force, uint8_t full, uint8_t least) { const uint8_t d = (uint8_t)(full * sqrtf(force / 100.0f) + 0.5f); return !force ? 0 : d < least ? least : d; }
inline uint8_t buzzDuty(uint8_t chirp, uint8_t full) {
  constexpr float HALF_TURN = 3.14159265f / 256; if (!chirp || chirp >= 100) return chirp ? full : 0;
  const float a = chirp / 100.0f, d = asinf(a * sqrtf(a) * sinf(full * HALF_TURN)) / HALF_TURN + 0.5f; return d < BUZZ_DUTY_LEAST ? BUZZ_DUTY_LEAST : (uint8_t)d;
}

struct Player {
  template <int N> void start(const Step (&s)[N], uint8_t pr, uint8_t mk, ms_t now, bool still = false) { if (!mk || (p && pr < prio)) return; rest = p && prio == PR_FEEL; p = s; n = N; i = 0; over = -1; prio = pr; mask = mk; standIn = pr != PR_FEEL && !still; t = now; started = false; }
  void play(const AlertOut &o, uint8_t pr, ms_t now) {
    if (o.stopSound && p && prio == pr) p = nullptr;
    const uint8_t mk = (o.buzzer ? B : 0) | (o.motor ? M : 0);
    switch (o.play) {
      case Sound::Chirp1: start(S_CHIRP1, pr, mk, now, o.still); break;
      case Sound::Chirp2: start(S_CHIRP2, pr, mk, now, o.still); break;
      case Sound::Vibe: start(S_VIBE, pr, mk, now); break;
      case Sound::Ring: start(S_RING, pr, mk, now); break;
      case Sound::None: break;
    }
  }
  bool calls() const { return p && prio > PR_FEEL; }
  bool needsRail(Strength s = {}) const { return p && s.vibration && (mask & M || (s.silent && standIn)); }
  uint8_t want(ms_t now, bool railOk, Strength s = {}) {
    if (!p) return 0;
    if (rest) { rest = false; t = now; return 0; }
    if (!started) { if (needsRail(s) && !railOk && now - t < 100) return 0; started = true; t = now; }
    while (now - t >= p[i].ms) { t += p[i].ms; if (++i >= n) { p = nullptr; return 0; } }
    if (over == i) return 0;
    uint8_t w = p[i].what & mask; if (s.silent) w = mask & M ? w & M : w && standIn ? M : 0;
    return (w & M && !s.vibration) || (w & B && !s.chirp) ? 0 : w;
  }
  void cut() { over = i; }
 private:
  const Step *p = nullptr; int n = 0, i = 0, over = -1; ms_t t = 0; uint8_t prio = 0, mask = 0; bool started = false, rest = false, standIn = false;
};

enum class TimerPhase : uint8_t { Idle, Running, Paused, Ringing };
constexpr uint8_t TIMER_HOLD = 1, TIMER_FLAGS = TIMER_HOLD | RING_BUZZ | RING_VIBRATE | RING_LIFT;
constexpr uint32_t TIMER_MAX_S = 86400;

struct Timer {
  TimerPhase phase = TimerPhase::Idle;
  uint8_t flags = 0, hue = 0;
  bool idle() const { return phase == TimerPhase::Idle; }
  bool holds() const { return !idle() && (flags & TIMER_HOLD); }
  bool tick(Ringer &r, ms_t now) {
    if (phase == TimerPhase::Running && now >= endAt) { phase = TimerPhase::Ringing; r.start(Rings::Timer, flags, now); return true; }
    if (phase == TimerPhase::Ringing && r.who != Rings::Timer) { *this = {}; return true; }
    return false;
  }
  bool command(const TimerCmd &c, Ringer &r, ms_t now) {
    bool changed = tick(r, now);
    const bool fits = c.seconds >= 1 && c.seconds <= TIMER_MAX_S; const uint32_t ms = fits ? c.seconds * 1000 : 0;
    switch (c.op) {
      case 1: if (!fits) break;
        flags = c.flags & TIMER_FLAGS; hue = c.hue; run(ms, r, now); return true;
      case 2: if (phase != TimerPhase::Running) break;
        left = leftMs(now); phase = TimerPhase::Paused; return true;
      case 3: if (phase != TimerPhase::Paused) break;
        endAt = now + left; phase = TimerPhase::Running; return true;
      case 4: if (r.who == Rings::Alarm) { r.stop(); break; }
        r.stop(); if (!idle()) { *this = {}; changed = true; } break;
      case 5: if (!fits || idle()) break;
        if (phase == TimerPhase::Ringing) { run(ms, r, now); return true; }
        total = total + ms < TIMER_MAX_S * 1000 ? total + ms : TIMER_MAX_S * 1000;
        left = leftMs(now) + ms < total ? leftMs(now) + ms : total; endAt = now + left; return true;
    }
    return changed;
  }
  uint32_t leftMs(ms_t now) const { return phase == TimerPhase::Paused ? left : phase == TimerPhase::Running && endAt > now ? (uint32_t)(endAt - now) : 0; }
  TimerState state(ms_t now) const { return idle() ? TimerState{} : TimerState{(uint8_t)phase, flags, hue, 0, total, leftMs(now)}; }
 private:
  uint32_t total = 0, left = 0;
  ms_t endAt = 0;
  void run(uint32_t ms, Ringer &r, ms_t now) { if (r.who == Rings::Timer) r.stop(); total = ms; endAt = now + ms; phase = TimerPhase::Running; }
};

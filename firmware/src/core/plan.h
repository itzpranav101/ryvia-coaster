#pragma once
#include <initializer_list>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include "heat.h"
#include "reminder.h"

enum : uint8_t { FX_DARK, FX_STEADY, FX_BREATHE, FX_PROGRESS, FX_COUNTDOWN, FX_DRIFT, FX_EMBER, FX_WAVE, FX_COMET, FX_STARS, FX_RAINBOW, FX_AURORA, FX_FIRE, FX_OCEAN, FX_LAVA, FX_RAIN, FX_STORM, FX_COUNT };
enum : uint8_t { PAT_BREATHE, PAT_FLASH, PAT_ORBIT, PAT_RIPPLE, PAT_COUNT };
enum : uint8_t { SRC_DARK, SRC_PLAN, SRC_GAUGE, SRC_TIMER, SRC_TIMER_RINGS, SRC_ALARM_RINGS, SRC_REMINDER, SRC_PARTY, SRC_PAIRING, SRC_CALIBRATION, SRC_LIVE, SRC_TEST };
enum : uint8_t { NEXT_NONE, NEXT_REMINDER, NEXT_ALARM, NEXT_TIMER };
enum : uint8_t { TM_IDLE, TM_RUNNING, TM_PAUSED, TM_RINGING };
enum : uint8_t { RINGS_NOTHING, RINGS_TIMER, RINGS_ALARM };

struct __attribute__((packed)) Look {
  uint8_t effect = FX_DARK, hue = 0, sat = 0, level = 0, hue2 = 0, speed = 1;
  bool operator==(const Look &o) const { return !memcmp(this, &o, sizeof o); }
  bool operator!=(const Look &o) const { return !(*this == o); }
  bool ok() const { return effect < FX_COUNT && level <= 100 && speed <= 2; }
  bool arc() const { return effect == FX_PROGRESS || effect == FX_COUNTDOWN; }
  bool dark() const { return effect == FX_DARK || level == 0; }
  bool lamp() const { return ok() && effect != FX_DARK && !arc(); }
  bool pair() const { return effect == FX_AURORA || (effect >= FX_OCEAN && effect <= FX_STORM); }
  int way() const { return (int8_t)(hue - hue2); }
};
enum : uint8_t { PF_REMIND = 1, PF_NO_CHIRP = 2, PF_NO_VIBRATION = 4 };
struct __attribute__((packed)) Period { uint16_t start = 0; uint8_t days = 127, flags = PF_REMIND; Look look; };
constexpr int PLAN_PERIODS = 12;
struct __attribute__((packed)) LightPlan {
  uint8_t version = 1, flags = 0, count = 1, spare = 0, pattern = PAT_BREATHE, hue = 140, sat = 230, aflags = 0;
  Period p[PLAN_PERIODS];
  size_t size() const { return 8 + 10u * count; }
  bool on() const { return flags & 1; }
};
struct __attribute__((packed)) Alarm { uint8_t id = 0, flags = 0; uint16_t minute = 0; uint8_t days = 0, hue = 0, sat = 0, pattern = 0; };
enum : uint8_t { AL_ON = 1, AL_BUZZ = 2, AL_VIBRATE = 4, AL_LIFT = 8, AL_ONCE = 16, AL_PERIOD_COLOUR = 32 };
struct __attribute__((packed)) AlarmList { uint8_t version = 1, count = 0; Alarm a[8]; size_t size() const { return 2 + 8u * count; } };
enum : uint8_t { PRESS_LAMP, PRESS_OFF, PRESS_COUNT };
constexpr uint8_t PRESS_SILENT = 1;
constexpr uint8_t PRESS_VERSION = 2, BRIGHTNESS_MIN = 10;
struct __attribute__((packed)) Press {
  uint8_t version = PRESS_VERSION, action = PRESS_LAMP, lampOn = 0, flags = 0; Look lamp{FX_STEADY, 20, 125, 100, 0, 0};
  uint8_t vibration = 100, chirp = 100, brightness = 100;
  bool silent() const { return flags & PRESS_SILENT; }
};
constexpr uint8_t VIA_FLOW = 255, VIA_QUICK = 254, VIA_AFTER = 240;
struct __attribute__((packed)) LightNow {
  uint32_t ms = 0; uint8_t source = SRC_DARK, period = 255; Look look, before; uint32_t changedAt = 0;
  uint8_t via = VIA_FLOW, alarmId = 255; uint16_t share = 0; uint32_t nextIn = 0, nextSpan = 0;
  uint8_t nextKind = NEXT_NONE, nextHue = 0, nextSat = 0, room = 255, heat = 255, shareBefore = 0;
};
static_assert(sizeof(Look) == 6 && sizeof(Period) == 10 && sizeof(LightPlan) == 128 && sizeof(Alarm) == 8 && sizeof(AlarmList) == 66 && sizeof(Press) == 13, "packet sizes");
static_assert(sizeof(LightNow) == 40 && offsetof(LightNow, changedAt) == 18 && offsetof(LightNow, share) == 24 && offsetof(LightNow, nextKind) == 34 && offsetof(LightNow, shareBefore) == 39, "light now layout");

inline bool acceptPlan(const uint8_t *d, size_t n, LightPlan &out) {
  if (n < 18 || d[0] != 1 || d[2] < 1 || d[2] > PLAN_PERIODS || n != 8 + 10u * d[2] || d[4] >= PAT_COUNT) return false;
  LightPlan t; memcpy((void *)&t, d, n); t.flags &= 1; t.spare = 0; t.aflags &= 1;
  for (int i = 0; i < t.count; i++) { Period &p = t.p[i]; if (p.start >= 1440 || p.days > 127 || !p.look.ok()) return false; p.flags &= PF_REMIND | PF_NO_CHIRP | PF_NO_VIBRATION; }
  out = t; return true;
}
inline bool acceptAlarms(const uint8_t *d, size_t n, AlarmList &out) {
  if (n < 2 || d[0] != 1 || d[1] > 8 || n != 2 + 8u * d[1]) return false;
  AlarmList t; memcpy((void *)&t, d, n);
  for (int i = 0; i < t.count; i++) { Alarm &a = t.a[i]; if (a.id == 255 || a.minute >= 1440 || a.days > 127 || a.pattern >= PAT_COUNT) return false; a.flags &= 63; }
  out = t; return true;
}

inline bool acceptPress(const uint8_t *d, size_t n, Press &out) {
  if (n != sizeof(Press) || d[0] != PRESS_VERSION || d[1] >= PRESS_COUNT || d[3] & ~PRESS_SILENT) return false;
  Press t; memcpy((void *)&t, d, n); if (!t.lamp.lamp() || t.vibration > 100 || t.chirp > 100 || t.brightness < BRIGHTNESS_MIN || t.brightness > 100) return false;
  t.lampOn = out.lampOn; out = t; return true;
}

constexpr int64_t NEVER = INT64_MAX, DAY_MIN = 1440;
inline int64_t dayOf(int64_t min) { return (min >= 0 ? min : min - (DAY_MIN - 1)) / DAY_MIN; }
inline int weekday(int64_t day) { return (int)(((day + 3) % 7 + 7) % 7); }
inline int64_t lastStart(uint16_t start, uint8_t days, int64_t at) {
  int64_t d = dayOf(at); const int w = weekday(d) + 7; for (int b = 0; b <= 7; b++) { int64_t t = (d - b) * DAY_MIN + start; if (days >> (w - b) % 7 & 1 && t <= at) return t; } return -1;
}
inline int64_t nextStart(uint16_t start, uint8_t days, int64_t after) {
  int64_t d = dayOf(after); const int w = weekday(d); for (int b = 0; b <= 7; b++) { int64_t t = (d + b) * DAY_MIN + start; if (days >> (w + b) % 7 & 1 && t > after) return t; } return NEVER;
}
inline int periodAt(const LightPlan &p, int64_t at, int64_t *since = nullptr) {
  int best = 0; int64_t t = -1; if (at >= 0) for (int i = 0; i < p.count; i++) { int64_t s = lastStart(p.p[i].start, p.p[i].days, at); if (s > t) { t = s; best = i; } }
  if (since) *since = t;
  return best;
}
inline int64_t alarmNext(const Alarm &a, int64_t after) {
  return a.flags & AL_ON ? nextStart(a.minute, a.flags & AL_ONCE && !a.days ? 127 : a.days, after) : NEVER;
}

struct AlarmClock {
  AlarmList list; Alarm ringing;
  enum { CHANGED = 1, STARTS = 2 };
  int tick(int64_t min, bool away) {
    if (min < 0) { seen = -1; return 0; }
    int64_t was = seen; if (was < 0 || min > was || was - min > 2) seen = min;
    if (was < 0 || min <= was) return 0;
    int out = 0; int64_t best = -1; Alarm hit;
    for (int i = 0; i < list.count; i++) {
      Alarm &a = list.a[i]; int64_t t = alarmNext(a, was); if (t > min) continue;
      if (t > best) { best = t; hit = a; }
      if (a.flags & AL_ONCE) { a.flags &= ~AL_ON; out |= CHANGED; }
    }
    if (best > min - 2 && !away) { ringing = hit; out |= STARTS; }
    return out;
  }
 private:
  int64_t seen = -1;
};

constexpr uint32_t turnsPerMs(double periodMs) { return (uint32_t)(4294967296.0 / periodMs + 0.5); }
constexpr float TURN = 1 / 4294967296.0f;
constexpr int ARRIVE_MS = 1200, QUICK_MS = 250, FADE_MS = 300, GLIDE_MS = 900, REST_MS = 1000;
constexpr float SOFT_EDGE = 0.8f;
constexpr uint32_t PH_SLOW = turnsPerMs(3141.592653589793), PH_FLASH = turnsPerMs(1000), PH_ORBIT = turnsPerMs(2000), PH_RIPPLE = turnsPerMs(2600),
                   PH_PARTY = turnsPerMs(2400), PH_PAIR = turnsPerMs(960), PH_PAUSED = turnsPerMs(4000),
                   PH_BREATHE[3] = {turnsPerMs(9000), turnsPerMs(6000), turnsPerMs(4000)}, PH_DRIFT[3] = {turnsPerMs(90000), turnsPerMs(40000), turnsPerMs(16000)},
                   PH_WAVE[3] = {turnsPerMs(14000), turnsPerMs(8000), turnsPerMs(5000)}, PH_COMET[3] = {turnsPerMs(12000), turnsPerMs(7000), turnsPerMs(4000)};
constexpr int CAL_FLASH_MS = 1000;

struct Curves {
  float hump[257]; Tone rainbow[33];
  Curves() {
    for (int i = 0; i <= 256; i++) hump[i] = 0.5f - 0.5f * cosf(i * (6.283185307179586f / 256));
    for (int i = 0; i <= 32; i++) rainbow[i] = toTone(light(mixOf((uint8_t)(i * 8), 255), 1));
  }
};
inline const Curves CURVES;
inline float smooth(float x) { return x <= 0 ? 0 : x >= 1 ? 1 : x * x * (3 - 2 * x); }
inline float hump(uint32_t phase) { int i = phase >> 24; float f = (phase & 0xFFFFFF) / 16777216.0f; return CURVES.hump[i] + (CURVES.hump[i + 1] - CURVES.hump[i]) * f; }
inline float breath(uint32_t phase) { constexpr uint32_t IN = 1803886265u; return hump(phase < IN ? (uint32_t)(phase * (0.5f / 0.42f)) : 0x80000000u + (uint32_t)((phase - IN) * (0.5f / 0.58f))); }
inline float noise(uint32_t i, uint32_t k) {
  uint32_t h = i * 0x9E3779B1u ^ k * 0x85EBCA77u; h ^= h >> 15; h *= 0x2C1B3C6Du; h ^= h >> 12; h *= 0x297A2D39u; h ^= h >> 15; return (h >> 8) / 16777216.0f;
}
inline float drifting(uint32_t ms, int shift, uint32_t k) {
  uint32_t i = ms >> shift; float f = smooth((ms & ((1u << shift) - 1)) / (float)(1u << shift)), a = noise(i, k);
  return a + (noise((i + 1) & (0xFFFFFFFFu >> shift), k) - a) * f;
}
inline float comet(float d, float tail, float edge = 0.1f) {
  if (d > 1 - edge) return smooth((d - (1 - edge)) / edge);
  float q = 1 - d / tail; return q <= 0 ? 0 : q * (0.5f + 0.5f * q);
}
inline float star(uint32_t ms, int shift, float often, uint32_t k) {
  uint32_t at = ms + (k * 0x9E3779B9u >> (32 - shift)), i = at >> shift; float n = noise(i, 128 + k); if (n >= often) return 0;
  float u = (at & ((1u << shift) - 1)) / ((1u << shift) * (0.6f + 0.4f * noise(i, 192 + k)));
  return u >= 1 ? 0 : (0.6f + 0.4f * n / often) * breath((uint32_t)(u * 4294967296.0f));
}
inline float swell(uint32_t phase) { constexpr uint32_t UP = 1632087572u; const float h = hump(phase < UP ? (uint32_t)(phase * (0.5f / 0.38f)) : 0x80000000u + (uint32_t)((phase - UP) * (0.5f / 0.62f))); return h * h; }
inline float foam(uint32_t phase, float last) { const float x = phase * TURN; return x < 0.42f ? smooth((x - 0.28f) / 0.14f) : 1 - smooth((x - 0.42f) / last); }
constexpr uint32_t PH_SWELL[3][3] = {{turnsPerMs(17000), turnsPerMs(12300), turnsPerMs(8900)}, {turnsPerMs(11000), turnsPerMs(7900), turnsPerMs(5700)}, {turnsPerMs(7300), turnsPerMs(5300), turnsPerMs(3900)}},
                   PH_SIDE[3] = {turnsPerMs(190000), 0u - turnsPerMs(140000), turnsPerMs(97000)};
constexpr float SWELL_BIG[3] = {0.62f, 0.45f, 0.25f};
struct Shower { int shift, lanes; float often, late, life, ring, wide; };
constexpr Shower SHOWER[3] = {{13, 4, 0.55f, 2100, 6000, 0.78f, 0.13f}, {13, 5, 0.8f, 1900, 4800, 0.78f, 0.13f}, {12, 5, 0.85f, 400, 3680, 0.58f, 0.18f}};

constexpr float LOOK_MIN = MIN_MAIN, ARC_MIN = 8;
constexpr float STAYS_LIT = 0.9f * LOOK_MIN;
constexpr float GLOW_USE = 0.93f;
constexpr float LOW_BREATHE = 0.2f, LOW_WAVE = 0.25f, LOW_FAINT = 0.15f;
constexpr float COMET_TAIL = 0.75f, COMET_EDGE = 0.18f;
constexpr float STAR_OFTEN[3] = {0.3125f, 0.375f, 0.5f}, STAR_PALE = 0.6f;
constexpr int WHEEL = 24;
constexpr int CURTAINS = 5, CURTAIN_PACE[CURTAINS] = {2, -1, 3, -2, 1};
constexpr uint32_t PH_CURTAIN[3] = {turnsPerMs(180000), turnsPerMs(90000), turnsPerMs(60000)}, PH_SHIMMER[3] = {turnsPerMs(3000), turnsPerMs(2400), turnsPerMs(2000)},
                   PH_CLOUD[3] = {turnsPerMs(100000), turnsPerMs(50000), turnsPerMs(30000)};
constexpr float MELT_MIN = 1.1f * LOOK_MIN;
constexpr float LOW_NIGHT = 0.13f, LOW_CLOUD = 0.5066f;
constexpr float CLOUD_TOP = 0.45f, CLOUD_TINT = 0.05f;
constexpr float HEART = 0.42f;
constexpr float STORM_PACE[3] = {0.75f, 1, 1}, STORM_WAIT[3] = {0.4f, 0.4f, 0.25f};
constexpr int FLAMES = 5, LICKS = 4;
constexpr float LOW_FIRE = 0.05f;
constexpr uint32_t PACE_FIRE[3] = {8, 14, 19};
constexpr int BLOBS = 3;
constexpr float LOW_LAVA = 0.26f;
constexpr uint32_t PH_LAVA[3] = {turnsPerMs(16 * 480000.0), turnsPerMs(16 * 340000.0), turnsPerMs(16 * 230000.0)};
constexpr float NIGHT = L_GAUGE.dark / L_GAUGE.bright;
constexpr Range L_WAITING{10, 40};
constexpr Range L_ASKING{40, 96};
constexpr float ASK_NEAR = 0.30f;
constexpr uint32_t PH_ASK = turnsPerMs(1600);
inline float askLevel(bool close, float in) { return close ? 0.25f + in : 0.04f + 0.05f * in; }
constexpr float ALERT_REST = 0.28f;
constexpr float ALERT_MIN = 8;
template <int N> float glowMain(const Mix &m) { return GLOW_USE * (GLOW_MA - MA_IDLE) * 255 / (MA_PER_COLOUR * N) / (m.r + m.g + m.b); }
inline float levelTone(float level, float low) { float c = cbrtf(low); return c + (1 - c) * (level - 1) / 99; }

struct Dimmer {
  float from, goal; ms_t since = -(QUICK_MS + REST_MS);
  explicit Dimmer(float percent = 100) : from(percent), goal(percent) {}
  void to(float percent, ms_t now) { if (percent != goal) { from = at(now); goal = percent; since = now; } }
  float at(ms_t now) const { if (now - since >= QUICK_MS) return goal; const float x = now <= since ? 0 : (now - since) / (float)QUICK_MS; return from + (goal - from) * x * (2 - x); }
  float motion(ms_t now) const { const ms_t a = now - since - QUICK_MS; return a <= 0 ? 1 : a >= REST_MS ? 0 : 1 - a / (float)REST_MS; }
};

template <int N> struct Painter {
  const Ring<N> ring;
  template <class T> explicit Painter(const T (&tab)[N]) : ring(tab) {
    float mean = 0; for (auto &t : tab) mean += t.trimPct / (float)N;
    for (int k = 0; k < N; k++) { deg[k] = tab[ring.pos[k]].cwDeg; turn[k] = (uint32_t)(int64_t)(deg[k] / 360.0 * 4294967296.0); trim[k] = tab[ring.pos[k]].trimPct / mean; if (trim[k] > trimTop) trimTop = trim[k]; }
    for (int k = 0; k < N; k++) { float x = askLevel(back(k) < ASK_NEAR, 1) * trim[k]; askSum += x; if (x > askTop) askTop = x; }
  }

  static bool alert(uint8_t src) { return src >= SRC_TIMER_RINGS && src <= SRC_REMINDER; }
  static bool special(uint8_t src) { return src >= SRC_TIMER_RINGS && src <= SRC_CALIBRATION; }
  static bool calFlash(uint8_t src, const Look &l) { return src == SRC_CALIBRATION && l.effect == FX_STEADY; }
  static uint8_t beforeSource(const LightNow &p) { return special(p.source) ? 0 : p.via < PAT_COUNT ? (uint8_t)SRC_REMINDER : p.via >= VIA_AFTER + SRC_PARTY && p.via <= VIA_AFTER + SRC_CALIBRATION ? p.via - VIA_AFTER : 0; }
  static int age(const LightNow &p, uint32_t ms) { int32_t a = (int32_t)(ms - p.changedAt); return a < 0 ? 0 : a; }
  static bool glides(const LightNow &p) { return p.look == p.before && p.look.arc() && p.via == VIA_FLOW && p.share && p.shareBefore && !special(p.source); }
  static int arriveMs(const LightNow &p) {
    if (special(p.source)) return FADE_MS;
    if (beforeSource(p)) return p.look.dark() ? FADE_MS : ARRIVE_MS;
    return p.via == VIA_QUICK ? QUICK_MS : glides(p) ? GLIDE_MS : ARRIVE_MS;
  }
  static float shareAt(const LightNow &p, uint32_t ms) {
    float s = p.share / 65535.0f; bool timer = p.source == SRC_TIMER;
    if (p.look.effect == FX_COUNTDOWN && p.nextSpan && (timer ? p.nextKind == NEXT_TIMER : p.nextKind == NEXT_REMINDER || p.nextKind == NEXT_ALARM)) {
      float left = s - (float)(int32_t)(ms - p.ms) / p.nextSpan; if (s > 0) s = left < 1 / 65535.0f ? 1 / 65535.0f : left > 1 ? 1 : left;
    }
    int a = age(p, ms); if (a < GLIDE_MS && glides(p)) { float b = p.shareBefore / 255.0f; s = b + (s - b) * smooth(a / (float)GLIDE_MS); }
    return s;
  }
  static float strong(const LightNow &p, uint32_t ms) { float q = smooth(age(p, ms) / (float)FADE_MS); return special(p.source) ? q : beforeSource(p) ? 1 - q : 0; }
  static float motion(const LightNow &p, uint32_t ms, float bright = 100) {
    if (p.source == SRC_TEST) return 0;
    bool still = special(p.source) ? p.source == SRC_REMINDER && p.period == 255 && bright >= 100 : p.look.effect <= FX_STEADY || p.look.arc();
    int a = age(p, ms) - arriveMs(p); return !still || a <= 0 ? 1 : a >= REST_MS ? 0 : 1 - a / (float)REST_MS;
  }

  void frame(const LightNow &p, uint32_t ms, Frame<N> &f, float cut = 1, float brightness = 100) {
    bright = brightness; int a = age(p, ms); if (p.source == SRC_TEST) { testFrame(f, a); return; }
    float room = p.room / 255.0f; Tone was[N], is[N]; uint8_t from = beforeSource(p);
    int len = arriveMs(p); bool moving = a < len && !glides(p);
    if (!moving && p.look.arc() && !p.look.dark() && p.look.speed == 1 && !special(p.source)) { arcAtRest(p.look, shareAt(p, ms), room, f); return; }
    if (!moving && alert(p.source) && p.via == PAT_BREATHE) { load(p.source, p.look, room); f.fill(kept(light(mixAlarm, alarmMain * cut * breathing(cut, ms)), 1 / alarmDim)); return; }
    float q[N], up = 1, upWas = 0;
    if (special(p.source)) {
      drawSpecial(p.source, p.via, p.look, ms, a, room, cut, is); up = 1 / alarmDim;
      if (moving) { drawLook(before, p.before, p.shareBefore / 255.0f, ms, room, was); upWas = before.up; for (auto &x : q) x = smooth(a / (float)FADE_MS); }
    } else {
      drawLook(now, p.look, shareAt(p, ms), ms, room, is); up = now.up;
      if (moving) {
        if (!from) { drawLook(before, p.before, p.shareBefore / 255.0f, ms, room, was); upWas = before.up; }
        else if (a < FADE_MS) { drawSpecial(from, p.via, p.before, ms, CAL_FLASH_MS, room, cut, was); float g = 1 - smooth(a / (float)FADE_MS); const float to = up > 0 ? up : 1; upWas = to + (1 / alarmDim - to) * g; for (auto &t : was) t = dimTone(t, g); }
        float x = a / (float)len;
        if (p.via == VIA_QUICK) for (auto &y : q) y = x * (2 - x);
        else { float edge = smooth(x) * (1 + SOFT_EDGE); for (int k = 0; k < N; k++) q[k] = smooth((edge - back(k)) / SOFT_EDGE); }
      }
    }
    if (!(up > 0)) up = upWas;
    if (!(upWas > 0)) upWas = up;
    for (int k = 0; k < N; k++) { if (moving) is[k] = mixTone(was[k], is[k], q[k]); f.px[ring.pos[k]] = kept(toLight(is[k]), moving ? upWas + (up - upWas) * q[k] : up); }
  }

  template <class T> Frame<N, Rgb> out(const LightNow &p, const T (&tab)[N], LightBudget &b, const HeatGuard &h, bool load, ms_t ms, float ask = 0, const Dimmer &dim = Dimmer{}) {
    bright = dim.at(ms);
    LightBudget::Caps c = b.caps(ms); float w = strong(p, (uint32_t)ms), m = c.total; ask = smooth(ask); const float alone = w; if (ask > w) w = ask;
    if (p.source != SRC_TEST && m > GLOW_MA) m = GLOW_MA + (m - GLOW_MA) * w;
    if (load && m > b.max.load) m = b.max.load;
    if (m > h.cap()) m = h.cap();
    float ma = c.total; if (load) ma = fminf(ma, b.max.load); ma = fminf(ma, h.cap());
    Frame<N> f; if (ask < 1) frame(p, (uint32_t)ms, f, alone > 0 && p.source != SRC_TEST ? cutFor(p, ma, c.led) : 1, bright);
    if (ask > 0) askFrame(p.room / 255.0f, (uint32_t)ms, ma, c.led, ask, f);
    applyTrim(f, tab); f.limit(m, c.led); f.scale(h.level());
    return toLedsMoving(f, ring, ask > 0 ? 1 : p.source == SRC_TEST ? 0 : fmaxf(motion(p, (uint32_t)ms, bright), dim.motion(ms)), m, c.led);
  }

  static Look between(const Look &x, const Look &y, float q) {
    auto part = [q](float a, float b) { return (uint8_t)(a + (b - a) * q + 0.5f); };
    Look r = y; if (x.arc()) { colourOf(mixTone(toTone(light(mixOf(x.hue, x.sat), 1)), toTone(light(mixOf(y.hue, y.sat), 1)), q), r.hue, r.sat); r.level = part(x.level, y.level); return r; }
    if (y.pair()) r.hue2 = (uint8_t)(int)floorf(x.hue2 + (int8_t)(y.hue2 - x.hue2) * q + 0.5f);
    if (y.effect == FX_RAINBOW || y.pair()) { r.hue = (uint8_t)(int)floorf(x.hue + (int8_t)(y.hue - x.hue) * q + 0.5f); r.sat = part(x.sat, y.sat); r.level = part(x.level, y.level); return r; }
    Tone t = mixTone(glow(x.hue, x.sat, x.level), glow(y.hue, y.sat, y.level), q);
    float main = colourOf(t, r.hue, r.sat), top = glowMain<N>(mixOf(r.hue, r.sat)), lo = cbrtf(LOOK_MIN / top), l = 1 + 99 * (cbrtf(main / top) - lo) / (1 - lo);
    r.level = l < 1 ? 1 : l > 100 ? 100 : (uint8_t)(l + 0.5f);
    uint8_t s; colourOf(mixTone(glow(x.hue2, x.sat, x.level), glow(y.hue2, y.sat, y.level), q), r.hue2, s);
    return r;
  }

  void askFrame(float room, uint32_t ms, float ma, float ledMa, float q, Frame<N> &f) const {
    const float main = levelFor(L_ASKING, room), u = 3 * MA_PER_COLOUR * main / 255, idle = MA_IDLE / N, in = hump(ms * PH_ASK);
    const float cut = fminf(fminf(1, 255 / (main * askTop)), fminf(ma <= MA_IDLE ? 0 : (ma - MA_IDLE) / (u * askSum), ledMa <= idle ? 0 : (ledMa - idle) / (u * askTop)));
    float v[2]; Tone t[2]; for (int i = 0; i < 2; i++) { v[i] = fmaxf(main * cut * askLevel(i, in), MIN_MAIN); if (q < 1) t[i] = toTone({v[i], v[i], v[i]}); }
    for (int k = 0; k < N; k++) { Light &x = f.px[ring.pos[k]]; const int i = back(k) < ASK_NEAR; x = q < 1 ? toLight(mixTone(toTone(x), t[i], q)) : Light{v[i], v[i], v[i]}; }
  }

 private:
  float deg[N], trim[N], trimTop = 0, askSum = 0, askTop = 0; uint32_t turn[N];
  float bright = 100;
  struct Paint { Look look; float room = -1, level = 0, up = 1; bool ok = false; Tone a, b, wheel[WHEEL + 1]; float top[WHEEL + 1], least[WHEEL + 1], faint[WHEEL + 1], low = 1, rest = 1, hi = 0, lo = 0; Mix m{}; } before, now, alarm;
  struct Peak { int key = -1; float sum = 0, led = 0, top = 0; } peak;
  float levelAt(uint8_t level) const { return bright >= 100 ? level : 1 + (level - 1) * bright / 100; }
  Light kept(const Light &c, float up) const {
    if (bright >= 100) return c;
    const float m = fmaxf(c.r, fmaxf(c.g, c.b)); if (m >= STAYS_LIT || m <= 0) return c;
    const float k = fmaxf(1, fminf(STAYS_LIT / m, up)); return {c.r * k, c.g * k, c.b * k};
  }
  float back(int k) const { return (deg[k] < 180 ? deg[k] : 360 - deg[k]) / 180; }

  static Tone glow(uint8_t hue, uint8_t sat, float level) { Mix m = mixOf(hue, sat); float top = glowMain<N>(m); return dimTone(toTone(light(m, top)), levelTone(level, LOOK_MIN / top)); }
  static float colourOf(const Tone &t, uint8_t &hue, uint8_t &sat) {
    Light c = toLight(t); float v = fmaxf(c.r, fmaxf(c.g, c.b)); if (!(v > 0)) { hue = sat = 0; return 0; }
    float r = powf(c.r / v, 1 / 2.6f), g = powf(c.g / v, 1 / 2.6f), b = powf(c.b / v, 1 / 2.6f), lo = fminf(r, fminf(g, b)), d = 1 - lo;
    sat = (uint8_t)(d * 255 + 0.5f); if (d < 1e-4f) { hue = 0; return v; }
    float h = r >= g && r >= b ? (g - b) / d : g >= b ? 2 + (b - r) / d : 4 + (r - g) / d;
    hue = (uint8_t)(int)(h * 256 / 6 + 256.5f); return v;
  }
  static uint8_t deeper(uint8_t hue) { int d = hue < 128 ? hue : 256 - hue; if (d > 10) d = 10; return hue < 128 ? hue - d : hue + d; }

  static void paintWheel(Paint &p, const Look &l) {
    float least = 1e9f; for (int i = 0; i < WHEEL; i++) { p.wheel[i] = glow((uint8_t)((i * 256 + WHEEL / 2) / WHEEL), l.sat, p.level); float m = toMain(p.wheel[i]); if (m < least) { least = m; p.a = p.wheel[i]; } }
    p.wheel[WHEEL] = p.wheel[0];
  }
  static Tone glowOf(const Tone &t, float level) {
    const Light c = toLight(t); const float k = glowMain<N>({1, 0, 0}) / (c.r + c.g + c.b), low = cbrtf(MELT_MIN / (k * fmaxf(c.r, fmaxf(c.g, c.b)))); return dimTone(t, cbrtf(k) * (low + (1 - low) * (level - 1) / 99));
  }
  static float seen(const Tone &t) { const Light c = toLight(t); return cbrtf(0.164f * c.r + 0.713f * c.g + 0.123f * c.b); }
  static void rising(Tone (&way)[WHEEL + 1], float level) {
    float is[WHEEL + 1], most[WHEEL + 1], mid[WHEEL + 2], later = 1e9f, need = 0; mid[0] = mid[WHEEL + 1] = 1e9f;
    for (int i = WHEEL; i >= 0; i--) { const Tone &x = way[i]; is[i] = seen(x); most[i] = later = fminf(later, is[i]); if (i) { const Tone &y = way[i - 1]; mid[i] = toMain({(x.l + y.l) / 2, (x.a + y.a) / 2, (x.b + y.b) / 2}); } }
    for (int i = 0; i <= WHEEL; i++) {
      const float m = toMain(way[i]), own = is[i] * cbrtf(1.04f * LOOK_MIN / fminf(m, fminf(mid[i], mid[i + 1]))) * (1 + 0.001f * (level - 1)); need = fmaxf(need, own); const float want = fmaxf(need, most[i]);
      const float k = want <= is[i] ? want / is[i] : fmaxf(1, fminf(want, own) / is[i]), has = is[i] * k; way[i] = dimTone(way[i], k);
      if (want > has) { const float white = cbrtf(m) * k; const Tone t = mixTone(way[i], {white, 0, 0}, (want - has) / (white - has)); way[i] = dimTone(t, want / seen(t)); }
    }
  }
  static void paintMelt(Paint &p, const Look &l) {
    const bool storm = l.effect == FX_STORM; const int way = (int8_t)(l.hue2 - l.hue); const float near = storm ? 0 : smooth((124 - abs(way)) / 32.0f);
    const Tone a = glow(l.hue, l.sat, 100), b = glow(l.hue2, l.sat, 100), c = glow(l.hue2, l.sat / 4, 100);
    for (int i = 0; i <= WHEEL; i++) {
      const float q = i / (float)WHEEL; Tone t = !storm ? mixTone(a, b, q) : q < HEART ? mixTone(a, b, q / HEART) : mixTone(b, c, smooth((q - HEART) / HEART));
      if (near > 0 && i % WHEEL) t = mixTone(t, glow((uint8_t)(int)(l.hue + way * q + 256.5f), l.sat, 100), near);
      p.wheel[i] = glowOf(t, p.level);
    }
    if (storm) { Tone low[WHEEL + 1]; for (int i = 0; i <= WHEEL; i++) low[i] = dimTone(p.wheel[i], cbrtf(MELT_MIN / toMain(p.wheel[i]))); rising(low, 1); rising(p.wheel, p.level); for (int i = 0; i <= WHEEL; i++) p.faint[i] = seen(low[i]) / seen(p.wheel[i]); }
  }
  static float nightOf(const Tone &t, float room) { return cbrtf(fmaxf(NIGHT + (1 - NIGHT) * room, fminf(1, MELT_MIN / toMain(t)))); }
  static void nightMelt(Paint &p, bool storm, float room) {
    if (storm) { const float night = cbrtf(NIGHT + (1 - NIGHT) * room); for (int i = 0; i <= WHEEL; i++) { const float r = p.faint[i], top = fmaxf(night, fminf(1, r)); p.top[i] = top; p.least[i] = fminf(top, fmaxf(LOW_CLOUD * top, r)); } return; }
    for (int i = 0; i <= WHEEL; i++) { const Tone &t = p.wheel[i]; const float top = nightOf(t, room); p.top[i] = top; p.least[i] = top * fminf(1, cbrtf(fmaxf(LOW_NIGHT, MELT_MIN / (toMain(t) * top * top * top)))); }
  }
  static Tone melt(const Paint &p, float q, float up) {
    q *= WHEEL; const int i = q < WHEEL - 1 ? (int)q : WHEEL - 1; q -= i; auto mid = [q](float x, float y) { return x + (y - x) * q; };
    const Tone &x = p.wheel[i], &y = p.wheel[i + 1]; const float lo = mid(p.least[i], p.least[i + 1]), k = lo + (mid(p.top[i], p.top[i + 1]) - lo) * up; return {mid(x.l, y.l) * k, mid(x.a, y.a) * k, mid(x.b, y.b) * k};
  }
  static float cloud(const float *v, int m, uint32_t at) { const float x = at * TURN * m; int i = (int)x; if (i >= m) i = m - 1; return v[i] + (v[(i + 1) % m] - v[i]) * smooth(x - i); }
  static float bolt(float s, float t, bool twice) {
    const float far = s > 0 ? 2 * s : -4 * s; if (far >= 1 || t <= 0) return 0;
    const float near = smooth(1.15f * (1 - far)); float a = 0;
    if (twice) { a = t < 260 ? smooth(t / 260) : 1 - (t - 260) / 900; a = a <= 0 ? 0 : 0.6f * a * a * near * near; t -= 600; }
    t -= far * 600; if (t <= 0) return a;
    const float rise = 390 + 420 * far; float b = t < rise ? smooth(t / rise) : 1 - (t - rise) / 3000; if (b <= 0) return a;
    b *= b * b * near; return a + b - a * b;
  }
  static uint8_t toward(uint8_t hue, bool pale, int most) {
    static const uint8_t GOAL[2][3] = {{0, 85, 170}, {43, 128, 213}}, STAY[2][3] = {{64, 106, 213}, {97, 170, 240}}; const uint8_t *stay = STAY[pale];
    const int d = (int8_t)(GOAL[pale][hue < stay[0] || hue >= stay[2] ? 0 : hue < stay[1] ? 1 : 2] - hue);
    for (int i = 0; i < 3; i++) { const int far = abs((int8_t)(stay[i] - hue)); if (far < most) most = far; }
    return (uint8_t)(hue + (d > most ? most : d < -most ? -most : d));
  }
  static void weakest(Paint &p, int steps) { p.a = p.wheel[0]; for (int i = 1; i <= steps; i++) if (toMain(p.wheel[i]) < toMain(p.a)) p.a = p.wheel[i]; }
  static void paintFire(Paint &p, const Look &l) {
    p.wheel[0] = glow(toward(l.hue, false, 12), l.sat, p.level); p.wheel[1] = glow(toward(l.hue, false, 6), l.sat, p.level); p.wheel[2] = glow(l.hue, l.sat, p.level);
    p.wheel[3] = glow(toward(l.hue, true, 6), (uint8_t)(l.sat * 0.87f), p.level); p.wheel[4] = glow(toward(l.hue, true, 12), (uint8_t)(l.sat * 0.6f), p.level); weakest(p, 4);
  }
  static void paintLava(Paint &p, const Look &l) {
    for (int i = 0; i <= 8; i++) p.wheel[i] = glow((uint8_t)(l.hue2 + l.way() * i / 8), l.sat, p.level);
    p.wheel[9] = glow(toward(l.hue, true, 3), (uint8_t)(l.sat * 0.93f), p.level); p.wheel[10] = glow(toward(l.hue, true, 6), (uint8_t)(l.sat * 0.85f), p.level); weakest(p, 10);
  }
  static Tone lit(const Tone &t) { const float m = toMain(t); return m < LOOK_MIN ? dimTone(t, cbrtf(LOOK_MIN / m)) : t; }
  static Tone along(const Tone *way, int steps, float x) { x *= steps; const int i = (int)x; return i >= steps ? way[steps] : mixTone(way[i], way[i + 1], x - i); }
  static Tone shade(const Paint &p, float x) {
    if (x <= 0) return p.wheel[0]; if (x >= 1) return p.wheel[WHEEL];
    const int i = (int)(x *= WHEEL); const Tone &a = p.wheel[i], &b = p.wheel[i + 1]; x -= i; return {a.l + (b.l - a.l) * x, a.a + (b.a - a.a) * x, a.b + (b.b - a.b) * x};
  }
  static void shades(Paint &p, const Look &l, float room, float pale, float deep, bool same) {
    const Tone lo = glow(l.hue, l.sat, 100), mid = glow(l.hue2, l.sat, 100), top = glow(l.hue2, (uint8_t)(l.sat * pale), 100);
    const float from = fmaxf(deep, lo.l / top.l * cbrtf(LOOK_MIN / toMain(lo))), night = cbrtf(NIGHT + (1 - NIGHT) * room);
    auto fit = [&](const Tone &t, float x) { const float k = top.l * (from + (1 - from) * x) / t.l; return k < 1 ? dimTone(t, k) : t; };
    const Tone s[4] = {fit(lo, 0), fit(lo, 0.2f), fit(mid, 0.55f), top};
    auto at = [&](float x) { const int j = x < 1 ? 0 : x < 2 ? 1 : 2; return mixTone(s[j], s[j + 1], x - j); };
    const float least = 1.04f * LOOK_MIN; float full[WHEEL + 1];
    for (int i = 0; i <= WHEEL; i++) { const Tone t = at(i * (3.0f / WHEEL)); const float c = cbrtf(least / toMain(t)); p.wheel[i] = dimTone(t, c); full[i] = 1 / c; }
    for (int i = 0; i < WHEEL; i++) {
      const float m = toMain(shade(p, (i + 0.5f) / WHEEL)), g = m < least ? cbrtf(least / m) : 1; for (int j = i; j < i + 2; j++) { p.wheel[j] = dimTone(p.wheel[j], g); full[j] /= g; }
    }
    if (!same) {
      Tone low[WHEEL + 1]; float far[WHEEL + 1]; for (int i = 0; i <= WHEEL; i++) low[i] = p.wheel[i]; rising(low, 1);
      for (int i = 0; i <= WHEEL; i++) { const Tone &b = low[i], &a = i ? low[i - 1] : b; far[i] = (i ? far[i - 1] + 0.001f : 0) + sqrtf((b.l - a.l) * (b.l - a.l) + (b.a - a.a) * (b.a - a.a) + (b.b - a.b) * (b.b - a.b)); }
      for (int i = 0, j = 0; i < WHEEL; i++) { const float at = far[WHEEL] * i / WHEEL; while (far[j + 1] < at) j++; p.least[i] = fmaxf(0, i - j - (at - far[j]) / (far[j + 1] - far[j])); }
    }
    for (int i = 0; i <= WHEEL; i++) p.wheel[i] = dimTone(p.wheel[i], fmaxf(1, night * (1 + (full[i] - 1) * (p.level - 1) / 99)));
    rising(p.wheel, p.level);
    for (int i = WHEEL - 1; i > 0; i--) p.wheel[i] = shade(p, (i - p.least[i] * (100 - p.level) / 99) / WHEEL);
  }
  void prepare(Paint &p, const Look &l, float room) {
    const float level = levelAt(l.level); bool same = p.ok && p.look == l && p.level == level; if (same && p.room == room) return;
    p.look = l; p.level = level; p.room = room; p.ok = true; p.up = !l.dark();
    if (l.dark()) return;
    if (l.arc()) {
      p.m = mixOf(l.hue, l.sat); p.hi = levelFor(L_GAUGE, room); p.lo = levelFor(L_GAUGE_REST, room); p.low = 0.15f;
      if (level < 100) { float k = levelTone(level, ARC_MIN / L_GAUGE.bright), lo = p.lo; p.hi *= k * k * k; p.lo = LOOK_MIN + (lo - LOOK_MIN) * level / 100; p.up = (LOOK_MIN + (lo - LOOK_MIN) * l.level / 100) / p.lo; }
      if (level < 100 || l.effect == FX_COUNTDOWN) p.low = fmaxf(p.low, p.lo / p.hi * 1.0001f);
      p.a = toTone(light(p.m, p.hi)); p.rest = cbrtf(p.lo / p.hi); return;
    }
    if (l.effect == FX_AURORA || l.effect == FX_STORM) { if (!same) paintMelt(p, l); nightMelt(p, l.effect == FX_STORM, room); return; }
    if (l.effect == FX_OCEAN || l.effect == FX_RAIN) { shades(p, l, room, l.effect == FX_OCEAN ? 0.35f : 0.45f, l.effect == FX_OCEAN ? 0.38f : 0.34f, same); return; }
    if (!same && l.effect == FX_RAINBOW) paintWheel(p, l);
    else if (!same && l.effect == FX_FIRE) paintFire(p, l);
    else if (!same && l.effect == FX_LAVA) paintLava(p, l);
    else if (!same) { p.a = glow(l.hue, l.sat, level); p.b = l.effect == FX_DRIFT ? glow(l.hue2, l.sat, level) : l.effect == FX_EMBER ? dimTone(glow(deeper(l.hue), l.sat, level), 0.62f) : p.a; }
    auto nightAt = [room](float m) { return fmaxf(NIGHT + (1 - NIGHT) * room, fminf(1, LOOK_MIN / m)); };
    float main = toMain(p.a), full = 0, night = nightAt(main);
    if (level < l.level) { constexpr float least = 1.44224957f; static_assert(LOOK_MIN == 3, "cube root of LOOK_MIN"); full = least + (cbrtf(main) - least) * 100 / bright; full *= full * full; }
    p.rest = cbrtf(night); main *= night; if (full > 0) p.up = full * nightAt(full) / main;
    float low = l.effect == FX_FIRE ? LOW_FIRE : l.effect == FX_LAVA ? LOW_LAVA : l.effect == FX_COMET || l.effect == FX_STARS ? LOW_FAINT : l.effect == FX_WAVE ? fmaxf(LOW_WAVE, fminf(4 / main, 0.5f)) : fmaxf(LOW_BREATHE, fminf(7 / main, 0.5f));
    p.low = fminf(1, cbrtf(fmaxf(low, LOOK_MIN / main)));
  }
  float covered(int k, const Look &l, float share) const { return l.effect == FX_COUNTDOWN && share > 0 && k == 0 ? 1 : ring.share(k, share * 360); }
  void arcAtRest(const Look &l, float share, float room, Frame<N> &f) {
    prepare(now, l, room); f.fill(light(now.m, now.lo));
    for (int k = 0; k < N; k++) { float s = covered(k, l, share); if (s > 0) f.px[ring.pos[k]] = light(now.m, now.hi * (s < now.low ? now.low : s)); }
  }
  static float toMain(const Tone &t) { Light c = toLight(t); return fmaxf(c.r, fmaxf(c.g, c.b)); }

  void drawLook(Paint &p, const Look &l, float share, uint32_t ms, float room, Tone (&o)[N]) {
    prepare(p, l, room); if (l.dark()) { for (auto &t : o) t = {}; return; }
    switch (l.effect) {
      case FX_PROGRESS: case FX_COUNTDOWN: {
        float g = 1;
        if (l.effect == FX_COUNTDOWN && l.speed == 0) g = 1 - 0.38f * hump(ms * PH_PAUSED);
        if (l.effect == FX_COUNTDOWN && l.speed == 2) g = 1 - 0.38f * hump(ms * PH_FLASH);
        Tone rest = dimTone(p.a, p.rest * g);
        for (int k = 0; k < N; k++) { float s = covered(k, l, share); o[k] = s <= 0 ? rest : s >= 1 ? dimTone(p.a, g) : dimTone(p.a, g * cbrtf(s < p.low ? p.low : s)); }
        return;
      }
      case FX_BREATHE: { Tone t = dimTone(p.a, p.rest * (p.low + (1 - p.low) * breath(ms * PH_BREATHE[l.speed]))); for (auto &x : o) x = t; return; }
      case FX_DRIFT: { uint32_t at = ms * PH_DRIFT[l.speed]; for (int k = 0; k < N; k++) o[k] = dimTone(mixTone(p.a, p.b, hump(turn[k] - at)), p.rest); return; }
      case FX_EMBER: {
        int sh = 12 - l.speed; float patch[N / 2], all = 0.25f * drifting(ms, sh + 1, 99);
        for (int j = 0; j < N / 2; j++) patch[j] = drifting(ms, sh, j);
        for (int k = 0; k < N; k++) {
          float n = k % 2 ? 0.5f * (patch[k / 2] + patch[(k / 2 + 1) % (N / 2)]) : patch[k / 2];
          n = smooth(all + 0.45f * n + 0.3f * drifting(ms, sh - 1, 32 + k)); o[k] = dimTone(mixTone(p.b, p.a, n), p.rest);
        }
        return;
      }
      case FX_WAVE: { uint32_t at = ms * PH_WAVE[l.speed]; for (int k = 0; k < N; k++) o[k] = dimTone(p.a, p.rest * (p.low + (1 - p.low) * breath(at - turn[k]))); return; }
      case FX_COMET: { uint32_t at = ms * PH_COMET[l.speed]; for (int k = 0; k < N; k++) o[k] = dimTone(p.a, p.rest * (p.low + (1 - p.low) * comet((uint32_t)(at - turn[k]) * TURN, COMET_TAIL, COMET_EDGE))); return; }
      case FX_STARS:
        for (int k = 0; k < N; k++) {
          float up = (1 - p.low) * star(ms, 13 - l.speed, STAR_OFTEN[l.speed], k), pale = 1 - STAR_PALE * up; Tone t = dimTone(p.a, p.rest * (p.low + up)); o[k] = {t.l, t.a * pale, t.b * pale};
        }
        return;
      case FX_RAINBOW: {
        uint32_t at = ((uint32_t)l.hue << 24) - ms * PH_DRIFT[l.speed];
        for (int k = 0; k < N; k++) { float h = (uint32_t)(turn[k] + at) * (WHEEL * TURN); int i = (int)h; o[k] = dimTone(i >= WHEEL ? p.wheel[WHEEL] : mixTone(p.wheel[i], p.wheel[i + 1], h - i), p.rest); }
        return;
      }
      case FX_AURORA: {
        const int sh = 15 - l.speed; uint32_t edge[CURTAINS]; float up[CURTAINS], ray[CURTAINS]; const float turns[2] = {drifting(ms, sh, 232), drifting(ms, sh, 233)};
        for (int i = 0; i < CURTAINS; i++) {
          edge[i] = ms * (PH_CURTAIN[l.speed] * (uint32_t)CURTAIN_PACE[i]) + i * 0x9E3779B9u + (uint32_t)(drifting(ms, sh, 224 + i) * 0x48000000);
          up[i] = i < 4 ? smooth(1.9f * (i < 2 ? turns[i] : 1 - turns[i - 2]) - 0.4f) : smooth(1.9f * drifting(ms, sh, 234) - 0.8f); ray[i] = 0.5f * smooth(3 * drifting(ms, sh - 2, 240 + i) - 1.5f);
        }
        for (int k = 0; k < N; k++) {
          float dark = 1, w[2] = {0, 0};
          for (int i = 0; i < CURTAINS; i++) {
            const uint32_t d = CURTAIN_PACE[i] > 0 ? edge[i] - turn[k] : turn[k] - edge[i]; float x = up[i] * comet(d * TURN, 0.36f, 0.13f); if (x <= 0) continue;
            if (ray[i] > 0) x *= 1 - ray[i] * x * hump(5 * d + ms * PH_SHIMMER[l.speed]) * hump(3 * d - ms * (PH_SHIMMER[l.speed] / 3));
            dark *= 1 - x; w[i & 1] += x;
          }
          o[k] = melt(p, (w[1] + 0.06f) / (w[0] + w[1] + 0.08f), 1 - dark);
        }
        return;
      }
      case FX_FIRE: {
        constexpr int LIFE = 16; const uint32_t t = ms * PACE_FIRE[l.speed]; float heat[N];
        const uint32_t log = t >> (LIFE + 4), spot = (uint32_t)(noise(log, 93) * 4294967040.0f); const bool back = noise(log, 94) < 0.5f;
        const float since = (t & ((1u << (LIFE + 4)) - 1)) / (float)(1u << (LIFE - 2)) - 4 - 24 * noise(log, 92), calm = smooth((since + 2) / 2) * (1 - smooth((since - 9) / 7));
        const float draught = 0.1f * (drifting(t, LIFE - 1, 90) - 0.5f), fierce = (0.7f + 0.6f * drifting(t, LIFE + 1, 91)) * (1 - 0.7f * calm);
        for (int k = 0; k < N; k++) { if (k % 2 == 0) heat[k] = 0.03f + 0.18f * drifting(t, LIFE - 1, k / 2); else heat[k] = heat[k - 1]; }
        for (int k = 0; k < N; k++) heat[k] += 0.07f * drifting(ms, 8, 128 + k);
        if (since > 0 && since < 13) for (int k = 0; k < N; k++) {
          const float d = (uint32_t)((back ? spot - turn[k] : turn[k] - spot) + 0x14000000u) * TURN, v = since - 6 * d;
          if (v > 0 && v < 10 && d < 0.5f) heat[k] += 1.1f * smooth(d / 0.08f) * smooth((0.5f - d) / 0.2f) * (v < 1.5f ? smooth(v / 1.5f) : (10 - v) * (10 - v) / 72.25f);
        }
        for (int j = 0; j < FLAMES + LICKS; j++) {
          const bool tall = j < FLAMES; const int s = tall ? LIFE : LIFE - 1; const uint32_t at = t + j * ((1u << s) / (tall ? FLAMES : LICKS)), i = at >> s; const float u = (at & ((1u << s) - 1)) / (float)(1u << s);
          float up = u < 0.4f ? smooth(u / 0.4f) : 1 - smooth((u - 0.4f) / 0.6f), wide = 0.07f, lean = draught;
          if (tall) { up *= fierce * (0.35f + 0.65f * noise(i, 64 + j)) * (0.85f + 0.3f * drifting(t, LIFE - 2, 100 + j)); wide = 0.09f + 0.07f * noise(i, 80 + j); lean += 0.12f * (noise(i, 96 + j) - 0.5f) * u; }
          else up *= 0.12f + 0.2f * noise(i, 64 + j);
          const uint32_t place = (uint32_t)(noise(i, 72 + j) * 4294967040.0f) + (uint32_t)(int32_t)(lean * 4294967296.0f); const int32_t reach = (int32_t)(wide * 4294967296.0f);
          for (int k = 0; k < N; k++) { const int32_t d = (int32_t)(turn[k] - place); if (d < reach && d > -reach) { float q = d * TURN / wide; q = 1 - q * q; heat[k] += up * q * q; } }
        }
        for (int k = 0; k < N; k++) { const float x = 1.12f * (heat[k] < 0.6f ? heat[k] : 1 - 0.16f / (heat[k] - 0.2f)); o[k] = lit(dimTone(along(p.wheel, 4, x), p.rest * (p.low + (1 - p.low) * (x < 0.95f ? x / 0.95f : 1)))); }
        return;
      }
      case FX_OCEAN: {
        const int sh = 14 - l.speed; const uint32_t *ph = PH_SWELL[l.speed]; float big[3]; uint32_t from[3];
        for (int j = 0; j < 3; j++) { big[j] = SWELL_BIG[j] * (0.55f + 0.65f * drifting(ms, sh, 40 + j)); from[j] = ms * PH_SIDE[j] + j * 0x55555555u; }
        for (int k = 0; k < N; k++) {
          const float lace = drifting(ms, sh - 2, 64 + k); float own[3], h = 0, white = 0; uint32_t at[3];
          for (int j = 0; j < 3; j++) { const float way = hump(turn[k] - from[j]); at[j] = ms * ph[j] - (uint32_t)(way * (0.7f * 4294967296.0f)); own[j] = big[j] * (0.55f + 0.45f * way); h += own[j] * swell(at[j]); }
          for (int j = 0; j < 2; j++) white += (1 - white) * foam(at[j], 0.24f + 0.3f * lace) * smooth((own[j] + 0.5f * h - 0.42f) / 0.42f);
          const float water = 0.42f * lace * (0.2f + 0.8f * hump(3 * turn[k] + ms * ph[1])) + 0.74f * h * (0.6f + 0.4f * h); o[k] = shade(p, water + (1 - water) * white);
        }
        return;
      }
      case FX_LAVA: {
        static const uint8_t WANDER[BLOBS] = {47, 79, 65}, SWELL[BLOBS] = {83, 109, 96}; const uint32_t slow = ms * PH_LAVA[l.speed]; float body[N] = {};
        for (int j = 0; j < BLOBS; j++) {
          const uint32_t own = (uint32_t)j * 0x9E3779B9u, place = 16 * slow + (uint32_t)j * (0xFFFFFFFFu / BLOBS + 1) + (uint32_t)(int32_t)(24.0f / WANDER[j] * (hump(slow * WANDER[j] + own) - 0.5f) * 4294967296.0f);
          const float size = 0.7f + 0.7f * hump(slow * SWELL[j] + own * 3), wide = 0.07f + 0.10f * size; const int32_t reach = (int32_t)(wide * 4294967296.0f);
          for (int k = 0; k < N; k++) { const int32_t d = (int32_t)(turn[k] - place); if (d < reach && d > -reach) { float q = d * TURN / wide; q = 1 - q * q; body[k] += size * q * q; } }
        }
        for (int k = 0; k < N; k++) {
          const float skin = smooth((body[k] - 0.06f) / 0.8f), core = smooth((body[k] - 0.6f) / 0.8f);
          o[k] = lit(dimTone(along(p.wheel, 10, 0.8f * skin + 0.2f * core), p.rest * (p.low + (1 - p.low) * (0.85f * skin + 0.15f * core))));
        }
        return;
      }
      case FX_RAIN: {
        const Shower &w = SHOWER[l.speed]; const uint32_t len = 1u << w.shift; float x[N], sky[4];
        for (int j = 0; j < 4; j++) sky[j] = drifting(ms, 14 - l.speed, 64 + j);
        for (int k = 0; k < N; k++) { const float q = turn[k] * (4 * TURN); const int j = (int)q & 3; x[k] = 0.24f * (sky[j] + (sky[(j + 1) & 3] - sky[j]) * smooth(q - j)); }
        for (int j = 0; j < w.lanes; j++) {
          const uint32_t at = ms + j * (len / w.lanes), i = at >> w.shift; const float luck = noise(i, 160 + j) / w.often; if (luck >= 1) continue;
          const float heavy = 0.5f + 0.5f * luck, t = (at & (len - 1)) - w.late * noise(i, 176 + j), u = t / (w.life * (0.6f + 0.4f * heavy)); if (u <= 0 || u >= 1) continue;
          const uint32_t where = (i * w.lanes - j) * 0x9E3779B9u + (uint32_t)(noise(i, 192 + j) * (0.2f * 4294967296.0f));
          const float r = (0.5f + 0.5f * heavy) * u * (1.5f - 0.5f * u), wide = w.wide + 0.2f * u, ring = heavy * w.ring * (1 - u * u) * smooth(t / 500), drop = heavy * smooth(t / 440) * (1 - smooth((t - 380) / 900));
          for (int k = 0; k < N; k++) { const float d = fabsf((float)(int32_t)(turn[k] - where)) * (2 * TURN); x[k] += (1 - x[k]) * fmaxf(ring * smooth(1 - fabsf(d - r) / wide), drop * smooth(1 - d / 0.17f)); }
        }
        for (int k = 0; k < N; k++) o[k] = shade(p, x[k]);
        return;
      }
      case FX_STORM: {
        const int sh = 14 - l.speed; const uint32_t len = 1u << sh, roll = ms * PH_CLOUD[l.speed]; float big[3], small[5], mean = 0;
        for (int i = 0; i < 3; i++) { big[i] = drifting(ms, sh, 224 + i); mean += big[i] * (0.55f / 3); }
        for (int i = 0; i < 5; i++) { small[i] = drifting(ms, sh - 1, 232 + i); mean += small[i] * (0.45f / 5); }
        struct { float t, power; uint32_t at; bool left, twice, answer; } bolts[2];
        for (int j = 0; j < 2; j++) {
          const uint32_t i = ((ms >> sh) - j) & (0xFFFFFFFFu >> sh); auto dice = [i](uint32_t k) { return noise(i, k); };
          bolts[j] = {((ms & (len - 1)) + j * (float)len - STORM_WAIT[l.speed] * len * dice(240)) * STORM_PACE[l.speed], l.speed == 2 && dice(241) < 0.3f ? 0 : 0.75f + 0.25f * dice(242),
                      (uint32_t)(dice(243) * 4294967040.0f), dice(244) < 0.5f, dice(245) < 0.6f, dice(246) < 0.45f && (l.speed < 2 || dice(240) < 0.6f)};
        }
        for (int k = 0; k < N; k++) {
          const float c = smooth(0.5f + 3 * (0.55f * cloud(big, 3, turn[k] - roll) + 0.45f * cloud(small, 5, turn[k] - 2 * roll) - mean)); float f = 0;
          for (auto &y : bolts) {
            float s = (int32_t)(turn[k] - y.at) * TURN; if (y.left) s = -s;
            f = fmaxf(f, y.power * bolt(s, y.t, y.twice)); if (y.answer) f = fmaxf(f, 0.6f * y.power * bolt(s > -0.05f ? 0.45f - s : -0.55f - s, y.t - 1900, false));
          }
          f *= f + (1 - f) * (0.4f + 0.6f * c);
          const float up = CLOUD_TOP * c, q = CLOUD_TINT * c; o[k] = melt(p, q + (1 - q) * f, up + (1 - up) * f);
        }
        return;
      }
      default: { Tone t = dimTone(p.a, p.rest); for (auto &x : o) x = t; }
    }
  }

  float shape(uint8_t src, uint8_t pattern, int k, uint32_t ms) const {
    if (src == SRC_PAIRING) return comet((uint32_t)(ms * PH_PAIR - turn[k]) * TURN, 0.42f);
    float s = 1;
    if (pattern == PAT_ORBIT) s = comet((uint32_t)(ms * PH_ORBIT - turn[k]) * TURN, 0.88f);
    else if (pattern == PAT_FLASH) { float u = ms * PH_FLASH * TURN; s = u < 0.3f ? smooth(u / 0.16f) : 1 - smooth((u - 0.3f) / 0.42f); }
    else if (pattern == PAT_RIPPLE) { float d = 1 - fabsf(back(k) - hump(ms * PH_RIPPLE)) / 0.45f; s = smooth(d); }
    return ALERT_REST + (1 - ALERT_REST) * s;
  }
  Tone rainbow(int k, uint32_t ms) const { float h = (uint32_t)(ms * PH_PARTY + (uint32_t)k * (0xFFFFFFFFu / N + 1)) * (32 * TURN); int i = (int)h; return i >= 32 ? CURVES.rainbow[32] : mixTone(CURVES.rainbow[i], CURVES.rainbow[i + 1], h - i); }
  float mainOf(uint8_t src, const Look &l, float room, float &dim) const {
    dim = 1; if (src == SRC_PAIRING) return levelFor(L_PAIRING, room);
    if (src == SRC_CALIBRATION) return l.effect == FX_STEADY ? l.level : L_WAITING.bright;
    const float main = levelFor(src == SRC_PARTY ? L_PARTY : L_REMINDER, room); if (bright >= 100) return main;
    const float k = levelTone(levelAt(100), ALERT_MIN / main); dim = k * k * k; return main * dim;
  }

  void load(uint8_t src, const Look &l, float room) {
    if (alarm.ok && alarm.look == l && alarm.room == room && alarm.level == bright && alarmSrc == src) return;
    alarm.ok = true; alarm.look = l; alarm.room = room; alarm.level = bright; alarmSrc = src; alarmMain = mainOf(src, l, room, alarmDim); mixAlarm = mixOf(l.hue, l.sat);
    if (src != SRC_PARTY) alarm.a = toTone(light(mixAlarm, alarmMain)); else alarm.a.l = cbrtf(alarmMain);
  }
  float breathing(float cut, uint32_t ms) const { float t = fminf(255, alarmMain * trimTop * cut), lo = fminf(1, fmaxf(BREATHE_MIN * alarmDim / t, BREATHE_LOW)); return lo + (1 - lo) * hump(ms * PH_SLOW); }
  void drawSpecial(uint8_t src, uint8_t pattern, const Look &l, uint32_t ms, int age, float room, float cut, Tone (&o)[N]) {
    load(src, l, room); float k3 = cut >= 1 ? 1 : cbrtf(cut); const Tone &a = alarm.a;
    if (src == SRC_PARTY) { for (int k = 0; k < N; k++) o[k] = dimTone(rainbow(k, ms), a.l * k3); return; }
    if (src == SRC_CALIBRATION) {
      float g = l.effect == FX_STEADY ? (age < CAL_FLASH_MS ? hump(age * turnsPerMs(CAL_FLASH_MS / 2)) : 0) : cbrtf((L_WAITING.dark + (L_WAITING.bright - L_WAITING.dark) * hump(ms * PH_SLOW)) / L_WAITING.bright);
      for (int k = 0; k < N; k++) o[k] = l.effect == FX_STEADY || k % 2 == 0 ? dimTone(a, g * k3) : Tone{};
      return;
    }
    if (src != SRC_PAIRING && (pattern == PAT_BREATHE || pattern >= PAT_COUNT)) { Tone x = dimTone(a, cbrtf(cut * breathing(cut, ms))); for (auto &q : o) q = x; return; }
    for (int k = 0; k < N; k++) o[k] = dimTone(a, shape(src, pattern, k, ms) * k3);
  }

  float cutFor(const LightNow &p, float ma, float ledMa) {
    bool after = !special(p.source); uint8_t src = after ? beforeSource(p) : p.source, pat = p.via < PAT_COUNT ? p.via : 0; const Look &l = after ? p.before : p.look;
    int key = src << 24 | pat << 16 | l.hue << 8 | l.sat; if (src == SRC_CALIBRATION) key |= 1 << 30;
    if (peak.key != key) {
      peak = Peak{}; peak.key = key; Mix m = mixOf(l.hue, l.sat); float mix = m.r + m.g + m.b; bool moves = src == SRC_PARTY || src == SRC_PAIRING || (alert(src) && pat >= PAT_ORBIT);
      uint32_t inc = src == SRC_PARTY ? PH_PARTY : src == SRC_PAIRING ? PH_PAIR : pat == PAT_ORBIT ? PH_ORBIT : PH_RIPPLE;
      for (int i = 0; i < (moves ? 32 : 1); i++) {
        uint32_t t = (uint32_t)((uint64_t)i * 0x8000000u / inc); float sum = 0;
        for (int k = 0; k < N; k++) {
          float x, y = trim[k]; if (src == SRC_PARTY) { Light c = toLight(rainbow(k, t)); x = c.r + c.g + c.b; } else if (moves) { x = shape(src, pat, k, t); y *= x * x * x; x = mix; } else x = mix;
          sum += x * y; peak.led = fmaxf(peak.led, x * y); peak.top = fmaxf(peak.top, y);
        }
        peak.sum = fmaxf(peak.sum, sum);
      }
    }
    float dim, main = mainOf(src, l, p.room / 255.0f, dim), k = main * peak.top > 255 ? 255 / (main * peak.top) : 1, u = MA_PER_COLOUR * main / 255, idle = MA_IDLE / N;
    k = fminf(k, ma <= MA_IDLE ? 0 : (ma - MA_IDLE) / (u * peak.sum)); return fminf(k, ledMa <= idle ? 0 : (ledMa - idle) / (u * peak.led));
  }
  uint8_t alarmSrc = 0; float alarmMain = 0, alarmDim = 1; Mix mixAlarm{};
};

struct LightIn {
  ms_t now = 0;
  int64_t localMs = -1;
  bool away = false;
  uint8_t hue = 140;
  float progress = 0;
  float lux = 300, heat = 1;
  int testMs = -1;
  bool waiting = false, pairing = false, party = false;
  bool reminding = false;
  int64_t reminderIn = -1; uint32_t reminderSpan = 0;
  uint8_t ringing = RINGS_NOTHING;
  bool asking = false;
  uint8_t timer = TM_IDLE, timerHue = 0; uint32_t timerTotal = 0, timerLeft = 0;
};
enum : uint16_t {
  LE_NOTIFY = 1,
  LE_RESTART_REMINDER = 2,
  LE_DROP_REMINDER = 4,
  LE_SAVE_ALARMS = 8,
  LE_SAVE_HOLD = 16,
  LE_ALARM_STARTS = 32,
  LE_ALARM_STOPS = 64,
  LE_NEWS = 128,
  LE_SAVE_PRESS = 256,
};
inline int64_t reminderIn(const Reminder &r, ms_t now, uint32_t intervalMin) {
  if (r.on) return -1;
  ms_t at = r.base + intervalMin * 60000LL, q = r.snoozeUntil(intervalMin); if (q > at) at = q;
  return at > now ? at - now : 0;
}

struct LightBrain {
  LightPlan plan; AlarmClock alarms; LightNow pkt; Press press;
  float asks = 0; ms_t asksSince = -1;
  Dimmer dim;
  LightBrain() { plan.p[0].look = {FX_PROGRESS, 140, 230, 100, 140, 1}; }

  bool setPlan(const uint8_t *d, size_t n) { if (!acceptPlan(d, n, plan)) return false; fresh = true; return true; }
  bool setAlarms(const uint8_t *d, size_t n) { return acceptAlarms(d, n, alarms.list); }
  bool setPress(const uint8_t *d, size_t n) { return acceptPress(d, n, press); }
  bool setLight(const uint8_t *d, size_t n, ms_t now) {
    if (n != 7 || d[0] > 4) return false;
    Look l; memcpy((void *)&l, d + 1, 6);
    if (d[0] == 4) { if (l.effect != FX_DARK) { if (!l.lamp()) return false; press.lamp = l; } previewAt = -1; startLamp(); return true; }
    if (d[0] && !l.ok()) return false;
    if (d[0] == 1) { preview = l; previewAt = now; return true; }
    previewAt = -1; endLamp(); bool stored = holdMode == 3; Look old = held;
    holdMode = d[0]; held = d[0] ? l : Look{}; saveHold |= stored != (holdMode == 3) || (stored && held != old); return true;
  }
  void hold(uint8_t (&o)[7]) const { Look l = holdMode == 3 ? held : Look{}; o[0] = holdMode == 3 ? 3 : 0; memcpy(o + 1, &l, 6); }
  void loadHold(const uint8_t *d, size_t n) { if (n == 7 && d[0] == 3 && setLight(d, n, 0)) saveHold = false; }
  bool lampOn() const { return press.lampOn; }
  void startLamp() { saveHold |= holdMode == 3; holdMode = 0; held = Look{}; press.lampOn = 1; }
  void endLamp() { press.lampOn = 0; }
  void loadPress(const uint8_t *d, size_t n, bool away) {
    if (n != sizeof(Press) || d[2] > 1 || !acceptPress(d, n, press)) return;
    pressTold = press; pressTold.lampOn = d[2]; press.lampOn = d[2] && !away && holdMode != 3;
  }
  void flash(int what) {
    Look l = what == 0 ? Look{FX_STEADY, 0, 0, 40, 0, 1} : what == 1 ? Look{FX_STEADY, 113, 255, 60, 113, 1} : Look{FX_STEADY, 0, 255, 80, 0, 1};
    if (flashOn && flashAt >= 0) { flashNext = l; flashAgain = true; } else { flashLook = l; flashOn = true; }
  }
  bool remindersOn() const { return wants && !press.lampOn; }
  uint8_t mutes = 0;

  uint16_t tick(const LightIn &in) {
    uint16_t todo = 0; int64_t min = in.localMs < 0 ? -1 : in.localMs / 60000;
    if (fresh || min != lastMin) {
      int64_t s; int i = periodAt(plan, min, &s); bool known = started >= 0;
      if (!fresh && plan.on() && known && s > started && holdMode == 2) { holdMode = 0; held = Look{}; }
      started = s; period = plan.on() ? i : 255; lastMin = min; fresh = false;
      const uint8_t f = plan.on() ? plan.p[i].flags : (uint8_t)PF_REMIND; wants = f & PF_REMIND; mutes = f & (PF_NO_CHIRP | PF_NO_VIBRATION);
    }
    const bool may = remindersOn(); if (ticked && may != remOn) todo |= may ? LE_RESTART_REMINDER : LE_DROP_REMINDER;
    remOn = may; ticked = true;
    if (memcmp(&press, &pressTold, sizeof press)) { pressTold = press; todo |= LE_SAVE_PRESS; }
    if (lastTick < 0) dim = Dimmer(press.brightness); else dim.to(press.brightness, in.now);
    if (saveHold) { saveHold = false; todo |= LE_SAVE_HOLD; }
    if (previewAt >= 0 && in.now - previewAt >= PREVIEW_MS) previewAt = -1;
    int al = alarms.tick(min, in.away); if (al & AlarmClock::CHANGED) todo |= LE_SAVE_ALARMS;
    if (al & AlarmClock::STARTS) todo |= LE_ALARM_STARTS; else if (in.away && in.ringing == RINGS_ALARM) todo |= LE_ALARM_STOPS;
    if (in.lux != lux) { lux = in.lux; roomGoal = roomFactor(lux); }
    const float passed = lastTick < 0 ? 1e9f : (float)(in.now - lastTick); lastTick = in.now; float r = roomGoal, dt = passed * 0.0002f;
    room = fabsf(r - room) <= dt || (pkt.source == SRC_DARK && !(asks > 0) && age(in.now) > ARRIVE_MS) ? r : r > room ? room + dt : room - dt;

    findNext(in, min);
    show(in);
    const bool ask = in.asking && in.testMs < 0 && !flashOn && !in.waiting && in.ringing == RINGS_NOTHING;
    if (!ask) asksSince = -1; else if (asksSince < 0) asksSince = in.now;
    asks = in.testMs >= 0 ? 0 : ask ? fminf(1, asks + passed / FADE_MS) : fmaxf(0, asks - passed / FADE_MS);
    pkt.ms = (uint32_t)in.now; pkt.period = period; pkt.room = (uint8_t)(room * 255 + 0.5f); pkt.heat = (uint8_t)(in.heat * 255 + 0.5f);
    if (changed(in.now)) { dirty = true; todo |= LE_NEWS; }
    if ((dirty && in.now - told >= TELL_GAP_MS) || in.now - told >= TELL_MS) { dirty = false; told = in.now; todo |= LE_NOTIFY; }
    return todo;
  }

 private:
  static constexpr ms_t PREVIEW_MS = 10000, TELL_GAP_MS = 100, TELL_MS = 5000, OLD_MS = 1LL << 29;
  using P = Painter<16>;
  Look preview, held, flashLook, flashNext; ms_t previewAt = -1, flashAt = -1; bool flashOn = false, flashAgain = false, saveHold = false; uint8_t holdMode = 0;
  bool fresh = true, ticked = false, wants = true, remOn = true, dirty = true; uint8_t period = 255;
  Press pressTold; bool lampShown = false;
  int64_t started = -1, lastMin = -2;
  float lux = -1, roomGoal = 1, room = 1; ms_t lastTick = -1, told = -TELL_MS;
  ms_t changedAt = -OLD_MS; float share = 0;
  uint8_t waitKind = NEXT_NONE; int64_t waitFor = 0, waitFrom = 0; float waitShare = 0; uint8_t waitHue = 0, waitSat = 0; int64_t waitIn = 0, waitSpan = 0;
  LightNow sent; int64_t sentDue = 0;

  int64_t age(ms_t now) const { return now - changedAt; }
  void periodColour(uint8_t settingsHue, uint8_t &hue, uint8_t &sat) const { if (period < PLAN_PERIODS) { hue = plan.p[period].look.hue; sat = plan.p[period].look.sat; } else { hue = settingsHue; sat = 230; } }
  void alertColour(const Alarm &a, uint8_t settingsHue, uint8_t &hue, uint8_t &sat) const { hue = a.hue; sat = a.sat; if (a.flags & AL_PERIOD_COLOUR) periodColour(settingsHue, hue, sat); }
  void reminderColour(uint8_t settingsHue, uint8_t &hue, uint8_t &sat) const { hue = plan.hue; sat = plan.sat; if (!plan.on() || !(plan.aflags & 1)) periodColour(settingsHue, hue, sat); }

  void findNext(const LightIn &in, int64_t min) {
    int64_t rem = in.away || !remOn || in.reminding ? -1 : in.reminderIn, at = NEVER; const Alarm *a = nullptr;
    if (min >= 0 && !in.away) for (int i = 0; i < alarms.list.count; i++) { int64_t t = alarmNext(alarms.list.a[i], min); if (t < at) { at = t; a = &alarms.list.a[i]; } }
    int64_t al = a ? at * 60000 - in.localMs : -1;
    if (rem >= 0 && (al < 0 || rem <= al)) {
      waitKind = NEXT_REMINDER; waitIn = rem > 0 ? rem : 1;
      waitSpan = in.reminderSpan > waitIn ? in.reminderSpan : waitIn; reminderColour(in.hue, waitHue, waitSat);
    } else if (a) {
      if (waitKind != NEXT_ALARM || waitFor != at || waitFrom > in.localMs) { waitFor = at; waitFrom = in.localMs; }
      waitKind = NEXT_ALARM; waitIn = al; waitSpan = at * 60000 - waitFrom; alertColour(*a, in.hue, waitHue, waitSat);
    } else { waitKind = NEXT_NONE; waitIn = waitSpan = 0; waitHue = waitSat = 0; }
    waitShare = waitSpan > 0 ? (float)waitIn / waitSpan : 0;
    bool timer = in.timer == TM_RUNNING && in.timerTotal && (waitKind == NEXT_NONE || in.timerLeft <= waitIn);
    pkt.nextKind = timer ? (uint8_t)NEXT_TIMER : waitKind; pkt.nextIn = timer ? in.timerLeft : (uint32_t)waitIn; pkt.nextSpan = timer ? in.timerTotal : (uint32_t)waitSpan;
    pkt.nextHue = timer ? in.timerHue : waitHue; pkt.nextSat = timer ? 230 : waitSat;
    if (pkt.nextKind && !pkt.nextIn) pkt.nextIn = 1;
  }

  struct Want { uint8_t source; Look look; uint8_t pattern = 0, alarmId = 255; };
  Want wanted(const LightIn &in) {
    auto call = [](uint8_t src, uint8_t hue, uint8_t sat, uint8_t pattern, uint8_t id = 255) { return Want{src, {FX_BREATHE, hue, sat, 100, hue, 1}, pattern, id}; };
    uint8_t hue, sat, pat = plan.on() ? plan.pattern : (uint8_t)PAT_BREATHE;
    if (in.testMs >= 0) return {SRC_TEST, Look{FX_STEADY, 0, 0, 100, 0, 1}};
    if (flashOn) return {SRC_CALIBRATION, flashLook};
    if (in.waiting) return {SRC_CALIBRATION, Look{FX_BREATHE, 0, 0, 100, 0, 1}};
    if (in.pairing) return {SRC_PAIRING, Look{FX_BREATHE, 170, 255, 100, 170, 1}};
    if (in.ringing == RINGS_ALARM) { alertColour(alarms.ringing, in.hue, hue, sat); return call(SRC_ALARM_RINGS, hue, sat, alarms.ringing.pattern, alarms.ringing.id); }
    if (in.ringing == RINGS_TIMER) return call(SRC_TIMER_RINGS, in.timerHue, 230, pat);
    if (previewAt >= 0) return {SRC_LIVE, still(preview)};
    if (press.lampOn && !in.away) return {SRC_LIVE, press.lamp};
    if (in.reminding && !in.away) { reminderColour(in.hue, hue, sat); return call(SRC_REMINDER, hue, sat, pat); }
    if (in.timer == TM_RUNNING || in.timer == TM_PAUSED) return {SRC_TIMER, Look{FX_COUNTDOWN, in.timerHue, 230, 100, in.timerHue, (uint8_t)(in.timer == TM_PAUSED ? 0 : in.timerLeft <= 10000 && pkt.nextKind == NEXT_TIMER ? 2 : 1)}};
    if (in.away) return {SRC_DARK, Look{}};
    if (in.party) return {SRC_PARTY, Look{FX_DRIFT, 0, 255, 100, 128, 2}};
    if (holdMode) return {SRC_LIVE, still(held)};
    if (plan.on() && period < PLAN_PERIODS) return {SRC_PLAN, still(plan.p[period].look)};
    return {SRC_GAUGE, Look{FX_PROGRESS, in.hue, 230, 100, in.hue, 1}};
  }
  static bool blends(const Look &l) { return l.effect == FX_STEADY || l.effect == FX_BREATHE || l.effect == FX_DRIFT; }
  static bool near(const Look &x, const Look &y) { return abs((int8_t)(x.hue - y.hue)) <= (y.effect == FX_RAINBOW || y.pair() ? 12 : 24) && abs(x.sat - y.sat) <= 40 && abs(x.level - y.level) <= 20 && (!y.pair() || (abs((int8_t)(x.hue2 - y.hue2)) <= 12 && sameWay(x, y))); }
  static bool sameWay(const Look &x, const Look &y) { return y.effect != FX_LAVA || (abs(x.way()) < 120 && abs(y.way()) < 120 && abs(x.way() - y.way()) <= 24); }
  static Look still(Look l) { if (l.arc()) l.speed = 1; return l; }

  void show(const LightIn &in) {
    ms_t now = in.now;
    if (flashOn && flashAt >= 0 && now - flashAt >= CAL_FLASH_MS) { flashAt = -1; flashOn = flashAgain; flashLook = flashNext; flashAgain = false; }
    Want w = wanted(in); bool test = w.source == SRC_TEST;
    bool wasSp = P::special(pkt.source), sp = P::special(w.source), same = w.look == pkt.look && wasSp == sp && (!sp || (w.source == pkt.source && (!P::alert(w.source) || (w.pattern == pkt.via && w.alarmId == pkt.alarmId))));
    if (flashOn && flashAt < 0) same = false;
    if (test || pkt.source == SRC_TEST) {
      lampShown = false;
      if (test) { pkt.source = SRC_TEST; pkt.look = pkt.before = w.look; pkt.via = VIA_FLOW; pkt.alarmId = 255; changedAt = now - in.testMs; }
      else { pkt.source = SRC_DARK; pkt.look = Look{}; pkt.via = VIA_FLOW; changedAt = now - ARRIVE_MS; }
      pkt.changedAt = (uint32_t)changedAt; if (test) return;
      show(in); return;
    }
    pkt.ms = (uint32_t)now;
    int a = P::age(pkt, (uint32_t)now); bool busy = age(now) < P::arriveMs(pkt);
    const bool lamp = w.source == SRC_LIVE && previewAt < 0 && press.lampOn;
    if (!same) {
      bool live = w.source == SRC_LIVE && (previewAt >= 0 || (lamp && lampShown));
      if (busy && live && pkt.via == VIA_QUICK && !wasSp && pkt.look.effect == w.look.effect && pkt.look.speed == w.look.speed && !w.look.dark() && !pkt.look.dark() && !pkt.before.dark() && pkt.before.effect == pkt.look.effect && pkt.before.speed == pkt.look.speed && (blends(pkt.look) || near(pkt.before, pkt.look))) {
        float x = a / (float)QUICK_MS; pkt.look = P::between(pkt.before, pkt.look, x * (2 - x)); busy = false;
      }
      if (!busy) {
        uint8_t was = pkt.source; if (wasSp && sp) w = {SRC_DARK, Look{}};
        pkt.before = pkt.look; pkt.shareBefore = small(share); pkt.look = w.look;
        pkt.via = P::alert(w.source) ? w.pattern : sp && w.source ? VIA_FLOW : wasSp ? (P::alert(was) ? pkt.via : (uint8_t)(VIA_AFTER + was)) : live || (w.source == SRC_TIMER && was == SRC_TIMER) ? VIA_QUICK : VIA_FLOW;
        pkt.source = w.source; pkt.alarmId = w.alarmId; changedAt = now; busy = false; share = target(in); lampShown = lamp && w.source == SRC_LIVE;
        if (w.source == SRC_CALIBRATION && flashOn) flashAt = now;
      }
    } else { pkt.source = w.source; pkt.alarmId = w.alarmId; lampShown = lamp; }
    float t = target(in);
    if (!pkt.look.arc()) share = 0;
    else if (fabsf(t - share) <= 0.002f + step(now)) share = t;
    else if (!busy || P::glides(pkt)) {
      pkt.share = units(share); float shown = P::shareAt(pkt, (uint32_t)now);
      if (age(now) > 0) { pkt.before = pkt.look; pkt.shareBefore = small(shown); pkt.via = VIA_FLOW; changedAt = now; }
      share = t;
    }
    shareAt = now; pkt.share = units(share);
    if (age(now) > 2 * OLD_MS) { changedAt = now - OLD_MS; pkt.before = pkt.look; pkt.via = P::alert(pkt.source) ? pkt.via : VIA_FLOW; }
    pkt.changedAt = (uint32_t)changedAt;
  }
  ms_t shareAt = 0;
  static uint16_t units(float s) { return s <= 0 ? 0 : s >= 1 ? 65535 : s < 1 / 65535.0f ? 1 : (uint16_t)(s * 65535 + 0.01f); }
  static uint8_t small(float s) { return s <= 0 ? 0 : s >= 1 ? 255 : s < 1 / 255.0f ? 1 : (uint8_t)(s * 255 + 0.5f); }
  float target(const LightIn &in) const { return pkt.look.effect == FX_PROGRESS ? in.progress : pkt.source == SRC_TIMER ? (in.timerTotal ? (float)(in.timerLeft ? in.timerLeft : 1) / in.timerTotal : 0) : waitShare; }
  float step(ms_t now) const { return pkt.look.effect == FX_COUNTDOWN && pkt.nextSpan ? 1.5f * (now - shareAt) / pkt.nextSpan : 0; }

  bool changed(ms_t now) {
    int64_t due = now + pkt.nextIn; bool c = pkt.source != sent.source || pkt.period != sent.period || pkt.look != sent.look || pkt.changedAt != sent.changedAt || pkt.via != sent.via || pkt.alarmId != sent.alarmId ||
      pkt.nextKind != sent.nextKind || pkt.nextSpan != sent.nextSpan || pkt.nextHue != sent.nextHue || pkt.nextSat != sent.nextSat || (pkt.nextKind && (due - sentDue > 1500 || sentDue - due > 1500));
    if (c) { sent = pkt; sentDue = due; }
    return c;
  }
};

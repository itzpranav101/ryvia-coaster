#pragma once
#include "light.h"

struct HeatGuard {
  void reading(float c, ms_t now) {
    if (!(c >= HEAT_VALID_MIN_C && c <= HEAT_VALID_MAX_C)) return;
    if (!known(now)) n = 0;
    if (n < HEAT_AVERAGE) t[n++] = c; else { for (int i = 1; i < n; i++) t[i - 1] = t[i]; t[n - 1] = c; }
    last = now; temp = 0; for (int i = 0; i < n; i++) temp += t[i] / n;
    if (temp >= HEAT_OFF_C) off = true; else if (temp < HEAT_ON_C) off = false;
  }
  bool known(ms_t now) const { return last >= 0 && now - last <= HEAT_STALE_MS; }
  void tick(ms_t now) { move(now, lastTick < 0 ? 0 : (now - lastTick) / 1000.0f); }
  void begin(ms_t now) { move(now, 1000); }
  float level() const { return lvl; }
  float cap() const { return ma; }
  float celsius() const { return temp; }
  bool tooHot() const { return off; }
 private:
  float t[HEAT_AVERAGE] = {}, temp = 0, lvl = 1, ma = LIMIT_MA_FAULT;
  ms_t last = -1, lastTick = -1;
  int n = 0;
  bool off = false;
  static float toward(float v, float goal, float down, float up) { return goal < v ? (v - down < goal ? goal : v - down) : (v + up > goal ? goal : v + up); }
  void move(ms_t now, float s) {
    lastTick = now;
    float k = off ? 0 : (HEAT_OFF_C - temp) / (HEAT_OFF_C - HEAT_DIM_C); k = k < 0 ? 0 : k > 1 ? 1 : k;
    lvl = toward(lvl, k, s * HEAT_DOWN_PER_S, s * HEAT_UP_PER_S);
    ma = toward(ma, known(now) ? LIMIT_MA : LIMIT_MA_FAULT, s * HEAT_DOWN_PER_S * LIMIT_MA, s * HEAT_UP_PER_S * LIMIT_MA);
  }
};

struct LedLimits { float peak = LIMIT_MA, longer = LIMIT_MA_LONG, load = LIMIT_MA_LOAD; };

struct LightBudget {
  struct Caps { float total, led; };
  LedLimits max;
  void add(float ma, float ledMa, ms_t now) {
    settle(now); cur = ma;
    if ((ma > max.longer || ledMa > LED_MA_LONG) && (burst < 0 || now - burst >= BURST_EVERY_MS)) burst = now;
  }
  Caps caps(ms_t now) {
    settle(now);
    float half = (max.longer * 30 - old30 - part) / 2, day = (LIMIT_MA_DAY * 120 - old120 - part) / 4;
    float p = peak(now), a = max.longer + p * (max.peak - max.longer);
    return {a < half ? (a < day ? a : day) : (half < day ? half : day), LED_MA_LONG + p * (LED_MA_PEAK - LED_MA_LONG)};
  }
 private:
  float bin[120] = {}, old30 = 0, old120 = 0, part = 0, cur = 0;
  int at = 0;
  ms_t last = -1, minute = 0, burst = -1;
  float peak(ms_t now) const {
    if (burst < 0 || now - burst >= BURST_EVERY_MS) return 1;
    ms_t left = burst + BURST_MS - now; return left <= 0 ? 0 : left >= BURST_FADE_MS ? 1 : left / (float)BURST_FADE_MS;
  }
  void settle(ms_t now) {
    if (last < 0) { last = minute = now; return; }
    while (now - minute >= 60000) {
      part += cur * (minute + 60000 - last) / 60000.0f; last = minute += 60000;
      bin[at] = part; part = 0; at = (at + 1) % 120;
      old30 = old120 = 0; for (int i = 1; i <= 120; i++) { float b = bin[(at + 120 - i) % 120]; old120 += b; if (i <= 30) old30 += b; }
    }
    if (now > last) { part += cur * (now - last) / 60000.0f; last = now; }
  }
};

struct OnLimit {
  explicit constexpr OnLimit(OnTime t) : lim(t) {}
  bool allow(bool want, ms_t now) {
    int64_t dt = last < 0 || now < last ? 0 : now - last; last = now;
    if (on) { run += dt; used += dt * lim.slow; } else used = used > dt ? used - dt : 0;
    if (!want) { on = cut = false; run = 0; return false; }
    if (run >= lim.maxOnMs || used >= (int64_t)lim.storeMs * lim.slow) cut = true;
    return on = !cut;
  }
  bool leaves(uint32_t keepMs, uint32_t ms) const { return used + (int64_t)(keepMs + ms) * lim.slow <= (int64_t)lim.storeMs * lim.slow; }
 private:
  OnTime lim;
  ms_t last = -1;
  int64_t run = 0, used = 0;
  bool on = false, cut = false;
};
constexpr uint8_t B = 1, M = 2;
struct Loads {
  uint8_t allow(uint8_t want, bool forbidden, ms_t now) {
    if (forbidden) want = 0;
    if (want & M) want &= ~B;
    return (motor.allow(want & M, now) ? M : 0) | (buzzer.allow(want & B, now) ? B : 0);
  }
  bool mayTry(uint8_t what, uint32_t ms) const { return (what & M ? motor : buzzer).leaves(CALL_KEEP_MS, ms); }
 private:
  OnLimit motor{MOTOR_ON}, buzzer{BUZZER_ON};
};

inline uint32_t lampPauseMs(uint32_t onUs, uint32_t roundUs, uint32_t atLeastMs) {
  uint32_t need = onUs * IR_SHARE; uint32_t ms = need > roundUs ? (need - roundUs) / 1000 + 1 : 0;
  return ms > atLeastMs ? ms : atLeastMs;
}

struct CrashLog {
  static constexpr uint32_t MAGIC = 0x48454154;
  uint32_t magic; uint32_t locked; int64_t at[CRASH_LOCK];
  bool start(bool crash, int64_t now) {
    if (magic != MAGIC || !crash) { magic = MAGIC; locked = 0; for (auto &a : at) a = -1; }
    if (!crash) return false;
    for (int i = 1; i < CRASH_LOCK; i++) at[i - 1] = at[i];
    at[CRASH_LOCK - 1] = now;
    if (at[0] >= 0 && now - at[0] <= CRASH_WINDOW_MS) locked = 1;
    return locked;
  }
  bool oneLeft(int64_t now) const { return at[CRASH_LOCK - 2] >= 0 && now - at[CRASH_LOCK - 2] <= CRASH_WINDOW_MS; }
};

#pragma once
#include <math.h>
#include <stdint.h>
#include "limits.h"

struct Rgb { uint8_t r = 0, g = 0, b = 0; };
struct Light { float r = 0, g = 0, b = 0; };
struct Mix { float r, g, b; };

constexpr float MA_IDLE = 16, MA_PER_COLOUR = 12;
constexpr int MIN_MAIN = 3;
constexpr float BREATHE_LOW = 0.12f, BREATHE_MIN = 8;

inline Mix mixOf(uint8_t hue, uint8_t sat) {
  float h = hue * 6 / 256.0f, f = h - (int)h, s = sat / 255.0f, lo = 1 - s, up = 1 - s * (1 - f), dn = 1 - s * f, r, g, b;
  switch ((int)h) {
    case 0: r = 1; g = up; b = lo; break;
    case 1: r = dn; g = 1; b = lo; break;
    case 2: r = lo; g = 1; b = up; break;
    case 3: r = lo; g = dn; b = 1; break;
    case 4: r = up; g = lo; b = 1; break;
    default: r = 1; g = lo; b = dn; break;
  }
  return {powf(r, 2.6f), powf(g, 2.6f), powf(b, 2.6f)};
}
inline Light light(const Mix &m, float level) { return level <= 0 ? Light{} : Light{m.r * level, m.g * level, m.b * level}; }
inline Rgb toLed(const Light &p) {
  float t = fmaxf(p.r, fmaxf(p.g, p.b)); if (!(t > 0)) return {};
  float s[3] = {p.r / t, p.g / t, p.b / t}; int best = (int)(fminf(t, 255) + 0.5f);
  if (t < 24) {
    if (t < MIN_MAIN) t = MIN_MAIN;
    static float ln[33] = {}; if (ln[2] == 0) for (int v = 1; v < 33; v++) ln[v] = logf(v);
    const float lt = logf(t); float least = 1e9f; int from = (int)ceilf(t * 0.74f), to = (int)(t * 1.34f);
    for (int v = from < MIN_MAIN ? MIN_MAIN : from; v <= to; v++) {
      float e = 0; for (float c : s) e += fabsf((int)(c * v + 0.5f) - c * v);
      e = e / v + 0.4f * fabsf(ln[v] - lt);
      if (e < least) { least = e; best = v; }
    }
  }
  return {(uint8_t)(s[0] * best + 0.5f), (uint8_t)(s[1] * best + 0.5f), (uint8_t)(s[2] * best + 0.5f)};
}

constexpr float ROOM_DARK = 3, ROOM_FULL = 300;
inline float roomFactor(float lux) {
  if (lux <= ROOM_DARK) return 0;
  if (lux >= ROOM_FULL) return 1;
  return logf(lux / ROOM_DARK) / logf(ROOM_FULL / ROOM_DARK);
}
struct Range { float dark, bright; };
inline float levelFor(Range r, float room) { return r.dark * powf(r.bright / r.dark, room); }
constexpr Range L_REMINDER{24, 255}, L_GAUGE{20, 32}, L_GAUGE_REST{4, 5}, L_PAIRING{16, 160}, L_PARTY{16, 160};
template <int N, class P = Light> struct Frame {
  P px[N];
  void clear() { for (auto &p : px) p = {}; }
  void fill(P c) { for (auto &p : px) p = c; }
  float sum() const { float s = 0; for (auto &p : px) s += p.r + p.g + p.b; return s; }
  float milliamps() const { return MA_IDLE + MA_PER_COLOUR * sum() / 255; }
  float brightestMa() const { float m = 0; for (auto &p : px) { float x = p.r + p.g + p.b; if (x > m) m = x; } return MA_IDLE / N + MA_PER_COLOUR * m / 255; }
  float top() const { float t = 0; for (auto &p : px) for (float v : {(float)p.r, (float)p.g, (float)p.b}) if (v > t) t = v; return t; }
  void scale(float k) { for (auto &p : px) p = {p.r * k, p.g * k, p.b * k}; }
  void limit(float maxMa, float maxLedMa = 1e9f) {
    float all = milliamps(), one = brightestMa(), k = 1;
    if (all > maxMa) k = maxMa <= MA_IDLE ? 0 : (maxMa - MA_IDLE) / (all - MA_IDLE);
    if (one > maxLedMa) k = fminf(k, maxLedMa <= MA_IDLE / N ? 0 : (maxLedMa - MA_IDLE / N) / (one - MA_IDLE / N));
    if (k < 1) scale(k);
  }
  void breathe(float phase01) {
    float t = top(); if (phase01 >= 1 || t <= 0) return;
    float lo = fminf(fmaxf(BREATHE_MIN / t, BREATHE_LOW), 1);
    scale(lo + (1 - lo) * phase01);
  }
  Frame<N, Rgb> toLeds(float maxMa, float maxLedMa) const {
    Frame<N> f = *this; Frame<N, Rgb> o;
    for (int i = 0; i < 12; i++) {
      for (int k = 0; k < N; k++) o.px[k] = toLed(f.px[k]);
      if (o.milliamps() <= maxMa && o.brightestMa() <= maxLedMa) return o;
      f.scale(i < 4 ? 0.97f : 0.75f);
    }
    o.clear(); return o;
  }
};

template <int N> struct Ring {
  uint8_t pos[N];
  float from[N + 1];
  template <class T> explicit Ring(const T (&tab)[N]) {
    for (int i = 0; i < N; i++) pos[i] = (uint8_t)i;
    for (int i = 1; i < N; i++) for (int j = i; j > 0 && tab[pos[j]].cwDeg < tab[pos[j - 1]].cwDeg; j--) { uint8_t t = pos[j]; pos[j] = pos[j - 1]; pos[j - 1] = t; }
    from[0] = 0; from[N] = 360;
    for (int k = 1; k < N; k++) from[k] = (tab[pos[k - 1]].cwDeg + tab[pos[k]].cwDeg) / 2;
  }
  float share(int k, float deg) const { float s = (deg - from[k]) / (from[k + 1] - from[k]); return s <= 0 ? 0 : s >= 1 ? 1 : s; }
  void arc(Frame<N> &f, float turns, const Mix &m, float level) const {
    for (int k = 0; k < N; k++) { float s = share(k, turns * 360); if (s > 0) f.px[pos[k]] = light(m, level * (s < 0.15f ? 0.15f : s)); }
  }
};
template <int N, class T> void applyTrim(Frame<N> &f, const T (&tab)[N]) {
  float mean = 0; for (auto &t : tab) mean += t.trimPct / (float)N;
  if (mean <= 0) { f.clear(); return; }
  for (int i = 0; i < N; i++) { float k = tab[i].trimPct / mean; Light &p = f.px[i]; p = {p.r * k, p.g * k, p.b * k}; }
  float t = f.top(); if (t > 255) f.scale(255 / t);
}

struct Tone { float l = 0, a = 0, b = 0; };
inline Tone toTone(const Light &c) {
  float l = cbrtf(0.4122214708f * c.r + 0.5363325363f * c.g + 0.0514459929f * c.b), m = cbrtf(0.2119034982f * c.r + 0.6806995451f * c.g + 0.1073969566f * c.b),
        s = cbrtf(0.0883024619f * c.r + 0.2817188376f * c.g + 0.6299787005f * c.b);
  return {0.2104542553f * l + 0.7936177850f * m - 0.0040720468f * s, 1.9779984951f * l - 2.4285922050f * m + 0.4505937099f * s,
          0.0259040371f * l + 0.7827717662f * m - 0.8086757660f * s};
}
inline Light toLight(const Tone &t) {
  if (t.l <= 0) return {};
  float l = t.l + 0.3963377774f * t.a + 0.2158037573f * t.b, m = t.l - 0.1055613458f * t.a - 0.0638541728f * t.b, s = t.l - 0.0894841775f * t.a - 1.2914855480f * t.b;
  l *= l * l; m *= m * m; s *= s * s;
  float r = 4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s, g = -1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s,
        b = -0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s;
  return {r > 0 ? r : 0, g > 0 ? g : 0, b > 0 ? b : 0};
}
constexpr float COLOUR_GLOW = 0.12f;
inline float chroma(const Tone &t) { return sqrtf(t.a * t.a + t.b * t.b); }
inline Tone mixTone(const Tone &x, const Tone &y, float p) {
  if (p <= 0) return x;
  if (p >= 1) return y;
  Tone t{x.l + (y.l - x.l) * p, x.a + (y.a - x.a) * p, x.b + (y.b - x.b) * p}; float cx = chroma(x), cy = chroma(y);
  t.l += COLOUR_GLOW * (cx + (cy - cx) * p - chroma(t)); return t;
}
inline Tone dimTone(const Tone &t, float k) { return {t.l * k, t.a * k, t.b * k}; }

inline Rgb toLedMoving(const Light &p, int k) {
  static const uint8_t ORDER[8] = {0, 4, 2, 6, 1, 5, 3, 7};
  float c[3] = {p.r, p.g, p.b}; uint8_t o[3];
  for (int i = 0; i < 3; i++) { float v = c[i] + 0.5f + 0.75f * ((ORDER[(k + 3 * i) & 7] + 0.5f) / 8 - 0.5f); o[i] = c[i] <= 0 || v < 1 ? 0 : v >= 255 ? 255 : (uint8_t)v; }
  return {o[0], o[1], o[2]};
}
template <int N> Frame<N, Rgb> toLedsMoving(Frame<N> f, const Ring<N> &ring, float motion, float maxMa, float maxLedMa) {
  Frame<N, Rgb> o;
  for (int i = 0; i < 12; i++) {
    for (int k = 0; k < N; k++) { const Light &p = f.px[ring.pos[k]]; o.px[ring.pos[k]] = motion * N > (k * 7) % N ? toLedMoving(p, k) : toLed(p); }
    if (o.milliamps() <= maxMa && o.brightestMa() <= maxLedMa) return o;
    f.scale(i < 4 ? 0.97f : 0.75f);
  }
  o.clear(); return o;
}

constexpr int TEST_ALL_MS = 250, TEST_DOT_MS = 60;
template <int N> bool testFrame(Frame<N> &f, uint32_t t) {
  constexpr float L = 60; f.clear();
  if (t < 3u * TEST_ALL_MS) { int c = t / TEST_ALL_MS; f.fill({c == 0 ? L : 0, c == 1 ? L : 0, c == 2 ? L : 0}); return true; }
  uint32_t i = (t - 3 * TEST_ALL_MS) / TEST_DOT_MS;
  if (i >= (uint32_t)N) return false;
  f.px[i] = {L, L, L}; return true;
}

constexpr uint32_t LED_TICK_HZ = 20000000;
struct BitTime { uint16_t high, low; };
constexpr BitTime LED_BIT0{6, 19}, LED_BIT1{13, 12};
template <int N> void eachBit(const Frame<N, Rgb> &f, void (*emit)(int, BitTime, void *), void *ctx) {
  int n = 0;
  for (auto &p : f.px) { uint32_t w = (uint32_t)p.g << 16 | (uint32_t)p.r << 8 | p.b; for (int b = 23; b >= 0; b--) emit(n++, (w >> b) & 1 ? LED_BIT1 : LED_BIT0, ctx); }
}

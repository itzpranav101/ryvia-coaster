#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <string>
#include <vector>
#include "../../src/board_layout.h"
#include "../../src/core/bottle.h"
#include "../../src/core/clock.h"
#include "../../src/core/controls.h"
#include "../../src/core/heat.h"
#include "../../src/core/light.h"
#include "../../src/core/packets.h"
#include "../../src/core/timer.h"
#include "before.h"

static int checks = 0, failed = 0;
#define CK(c) do { checks++; if (!(c)) { failed++; printf("   FAIL line %d: %s\n", __LINE__, #c); } } while (0)
static void title(const char *s) { printf("- %s\n", s); }
static const ms_t MIN = 60000;
static const ms_t WRAP = 4294967296LL;

struct Sense { BottleSense b; uint16_t f = 3000; Sense() { b.force(Bottle::On); }
  BottleEvent feed(ms_t now, uint16_t target) { f = (uint16_t)(f + (target - (int)f) * 0.35); return b.update(now, f, false, 1650, 1000, 2000, 300000); } };
static void bottleTests() {
  title("bottle: sensor reading from converter sums, fractions of a step kept, never past the top or below zero");
  CK(irLevel(32 * 110, 32 * 100, 32, 1) == MIN_SPAN && irLevel(32 * 100 + 1, 32 * 100, 32, 1) == 0 && irLevel(32 * 100 + 2, 32 * 100, 32, 1) == 1 && irLevel(32 * 101, 32 * 100, 32, 11) == 176);
  CK(irLevel(5, 9, 32, 1) == 0 && irLevel(9, 5, 0, 1) == 0 && irLevel(32 * 4095, 0, 32, 11) == 65520 && irLevel(32 * 4095, 0, 32, 1) == 65520);
  title("bottle: drink, nudge, long absence, sensor noise, and across the 32-bit point");
  for (ms_t base : {(ms_t)10000, WRAP - 1500}) {
    for (int lift : {500, 5000, 299000, 400000}) {
      Sense s; int drinks = 0, longs = 0, nudges = 0; ms_t now = base;
      auto run = [&](ms_t len, uint16_t tgt) { for (ms_t e = now + len; now < e; now += 40) { auto v = s.feed(now, tgt); drinks += v == BottleEvent::Drink; longs += v == BottleEvent::LongReturn; nudges += v == BottleEvent::Nudge; } };
      run(1000, 3000); run(lift, 100); run(2000, 3000);
      CK(drinks == (lift >= 2000 && lift <= 300000)); CK(longs == (lift > 300000)); CK(nudges == (lift < 2000));
    }
  }
  { BottleSense b; b.force(Bottle::On); int ev = 0; std::mt19937 r(3); for (ms_t n = 0; n < 1000000; n += 40) ev += b.update(n, 1100 + r() % 900, false, 1650, 1000, 2000, 300000) != BottleEvent::None; CK(ev == 0); }
}

struct Sim {
  Reminder r; Alerts a; Controls c; bool away = false, pairing = false, quiet = false; uint8_t esc = 7; uint32_t interval = 60; ms_t now;
  std::string log; int starts = 0, recals = 0; bool pressed = false;
  explicit Sim(ms_t n0 = 0) : now(n0) { r.drink(n0); }
  void to(ms_t end, ms_t dt = 10) {
    for (; now < end; now += dt) {
      Act x = c.tick(pressed, now, r, pairing);
      if (x == Act::ToggleMode) { away = !away; if (!away) r.drink(now); }
      if (x == Act::PairingOn) pairing = true;
      if (x == Act::PairingOff || x == Act::Recalibrate) pairing = false;
      recals += x == Act::Recalibrate;
      if (!away && r.due(now, interval)) { r.start(now); starts++; }
      if (away && r.on) r.drop();
      AlertOut o = a.tick({now, esc, quiet}, r);
      static const char N[] = "-12V"; if (o.play != Sound::None) { log += N[(int)o.play]; CK(o.buzzer != o.motor && o.motor == (o.play == Sound::Vibe)); }
      if (o.stopSound) log += 'x';
    }
  }
  void press(ms_t len) { pressed = true; to(now + len); pressed = false; to(now + 50); }
};
static void reminderTests() {
  title("reminder: glow, two chirps, vibration, chirps every 5 min, gives up after 30 min, asks again one interval later");
  { Sim s; s.to(60 * MIN + 5); CK(s.starts == 1); s.to(89 * MIN); CK(s.log == "2V11111"); s.to(91 * MIN); CK(s.log == "2V11111x"); CK(!s.r.on); s.to(149 * MIN); CK(s.starts == 1); s.to(151 * MIN); CK(s.starts == 2); }
  title("reminder: a dismissed one stays away for one interval, and the next tap reaches Away");
  { Sim s; s.to(61 * MIN); CK(s.r.on); s.press(100); CK(!s.r.on && !s.away); s.to(s.now + 59 * MIN); CK(s.starts == 1); s.to(s.now + 2 * MIN); CK(s.starts == 2);
    s.press(100); CK(!s.r.on); s.press(100); CK(s.away); s.to(s.now + 300 * MIN); CK(s.starts == 2 && !s.r.on); }
  title("reminder: a drink stamped later than 'now' does not start one (rev D fault)");
  { Reminder r; r.drink(1005); CK(!r.due(1000, 60)); CK(r.clockS(1000) == 0); r.start(2000); r.drink(3000); CK(!r.on && !r.due(3000, 60) && !r.due(3000 + 60 * MIN - 1, 60) && r.due(3000 + 60 * MIN, 60)); }
  title("reminder: across the 32-bit point, and after 60 days away");
  { Sim s(WRAP - 30 * MIN); s.to(WRAP + 30 * MIN - 1000); CK(s.starts == 0); s.to(WRAP + 30 * MIN + 1000); CK(s.starts == 1); }
  { Reminder r; r.drink(0); CK(r.due(60LL * 86400000, 60)); CK(r.clockS(60LL * 86400000) == 60u * 86400); }
  title("reminder: the app's 'next reminder' (interval minus the reported seconds) is right after a dismissal");
  { Reminder r; r.drink(0); r.start(60 * MIN); r.dismiss(62 * MIN); CK(r.clockS(72 * MIN) == 600); CK(r.due(122 * MIN, 60) && !r.due(122 * MIN - 1, 60)); }
  title("reminder: quiet hours silence it and cut a chirp that is playing");
  { Sim s; s.quiet = true; s.to(80 * MIN); CK(s.r.on); CK(s.log == "x"); }
  { Sim s; s.to(61 * MIN + 100); CK(s.log == "2"); s.quiet = true; s.to(s.now + 20); CK(s.log == "2x"); }
  title("reminder: each escalation switch turns off only its own part");
  { Sim s; s.esc = 1; s.to(89 * MIN); CK(s.r.on && s.log == ""); } { Sim s; s.esc = 3; s.to(89 * MIN); CK(s.log == "211111"); } { Sim s; s.esc = 5; s.to(89 * MIN); CK(s.log == "V"); }
}
static void buttonTests() {
  title("button: a tap of any length under 3 s silences a reminder, otherwise switches desk / away");
  for (int len : {40, 120, 400, 1000, 1200, 2900}) { Sim s; s.to(61 * MIN); CK(s.r.on); s.press(len); CK(!s.r.on && !s.away && !s.pairing); s.press(len); CK(s.away); s.press(len); CK(!s.away && !s.r.on); }
  title("button: silencing cuts the chirp that is playing");
  { Sim s; s.to(61 * MIN + 100); CK(s.log == "2"); s.press(60); CK(s.log == "2x"); }
  title("button: with pairing on, a tap silences the reminder first, then ends pairing, then switches desk / away");
  { Sim s; s.to(60 * MIN - 1000); s.press(3500); CK(s.pairing && s.r.on); s.press(80); CK(!s.r.on && s.pairing && !s.away); s.press(80); CK(!s.pairing && !s.away); s.press(80); CK(s.away); }
  title("button: a long press during a reminder does not silence it when let go");
  { Sim s; s.to(61 * MIN); s.press(3500); CK(s.r.on && s.pairing && !s.away); }
  title("button: bounce, 2 s, 3 s and 10 s presses");
  { Sim s; for (int i = 0; i < 20; i++) { s.pressed = !s.pressed; s.to(s.now + 5, 1); } s.pressed = false; s.to(s.now + 100); CK(!s.away); s.press(40); CK(s.away); s.press(2000); CK(!s.away); s.press(3500); CK(s.pairing && !s.away); s.press(50); CK(!s.pairing && !s.away); CK(s.recals == 0); s.press(11000); CK(!s.pairing && !s.away && s.recals == 1); }
}

static void dataTests() {
  title("settings: values from the app are checked and the calibration is kept");
  { Settings cur; cur.psEmpty = 310; cur.psBottle = 2680; Settings n; memset(&n, 0xFF, sizeof n); Settings a = acceptSettings(n, cur); CK(a.psEmpty == 310 && a.psBottle == 2680 && a.intervalMin == 1440 && a.goalSips == 200 && a.maxLiftMs == 3600000 && a.escalate == 7 && a.quietStart == 22 && a.quietEnd == 7 && a.tzOffsetMin == -1);
    n.tzOffsetMin = 99999; CK(acceptSettings(n, cur).tzOffsetMin == 0);
    memset(&n, 0, sizeof n); a = acceptSettings(n, cur); CK(a.intervalMin == 1 && a.goalSips == 1 && a.minLiftMs == 200 && a.maxLiftMs == 1200); n = Settings{}; a = acceptSettings(n, cur); CK(a.intervalMin == 60 && a.minLiftMs == 2000 && a.hue == 140); }
  title("quiet hours, also before the clock is set");
  { Settings s; CK(quietAt(s, true, 23, false) && quietAt(s, true, 6, false) && !quietAt(s, true, 7, true) && !quietAt(s, true, 12, true)); CK(quietAt(s, false, 0, true) && !quietAt(s, false, 0, false)); s.quietStart = s.quietEnd = 5; CK(!quietAt(s, false, 0, true) && !quietAt(s, true, 5, true)); }
  title("drink log: 1500 drinks, saved and loaded as one block each time");
  { static DrinkLog a, b; int bad = 0; for (uint32_t i = 1; i <= 1500; i++) { a.add({1700000000u + i, (uint16_t)i, 0}); memcpy((void *)&b, &a, sizeof a); a = DrinkLog{}; if (!b.valid()) bad++; a = b; if (a.count != std::min(i, 256u)) bad++; for (uint32_t q = a.first(); q < a.next; q++) if (a.at(q).t != 1700000001u + q) bad++; } CK(bad == 0); b.count = 300; CK(!b.valid()); }
}

using F = Frame<NUM_LEDS>;
using Out = Frame<NUM_LEDS, Rgb>;
static Out leds(const F &f, float maxMa = LIMIT_MA) { F t = f; applyTrim(t, LED_TABLE); t.limit(maxMa); return t.toLeds(maxMa, 1000); }
static int topOf(const Rgb &p) { return std::max({p.r, p.g, p.b}); }
static const Ring<NUM_LEDS> D(LED_TABLE);
static double lux(const Out &f) { double s = 0; for (auto &p : f.px) s += p.r * 0.240 + p.g * 1.045 + p.b * 0.180; return 364 * s / (NUM_LEDS * 255 * 1.465); }
static void lightTests() {
  title("light: estimated desk light 10 mm past the edge after the current limit (364 lux = full white, LED datasheet brightness)");
  const Mix drink = mixOf(140, 230);
  auto row = [&](const char *n, float room, auto fn) { F f; float cap = fn(f, room); Out o = leds(f, cap); if (cap == LIMIT_MA && n[6] == 'r' && strstr(n, "low")) { applyTrim(f, LED_TABLE); f.limit(cap); f.breathe(0); o = f.toLeds(cap, 1000); } Rgb m{}; for (auto &p : o.px) if (p.r + p.g + p.b > m.r + m.g + m.b) m = p; double l = lux(o); printf("   %-22s %-6s LED %3d,%3d,%3d  %5.0f mA  %6.1f lux\n", n, room > 0.5 ? "normal" : "dark", m.r, m.g, m.b, o.milliamps(), l); CK(o.milliamps() <= cap); return l; };
  for (float room : {1.f, 0.f}) {
    double a = row("drink reminder, peak", room, [&](F &f, float r) { f.fill(light(drink, levelFor(L_REMINDER, r))); return LIMIT_MA; });
    double b = row("drink reminder, low", room, [&](F &f, float r) { f.fill(light(drink, levelFor(L_REMINDER, r))); return LIMIT_MA; });
    double g = row("drink gauge full", room, [&](F &f, float r) { D.arc(f, 1, drink, levelFor(L_GAUGE, r)); return GLOW_MA; });
    double h = row("drink gauge empty", room, [&](F &f, float r) { f.fill(light(drink, levelFor(L_GAUGE_REST, r))); return GLOW_MA; });
    if (room > 0.5) { CK(a >= 60); }
    CK(b > 0 && g > 0 && h > 0);
  }
  title("light: after trim and rounding no lit LED is dark and no colour shifts, at any colour, room, state and dimming");
  { double worst[4] = {}; int dark = 0, wrong = 0, back = 0; const int from[4] = {3, 6, 12, 24};
    for (int hue = 0; hue < 256; hue++) for (int sat : {230, 255}) { Mix m = mixOf((uint8_t)hue, (uint8_t)sat); const float s[3] = {m.r, m.g, m.b};
      auto look = [&](const Rgb &p) { const int v[3] = {p.r, p.g, p.b}; int t = topOf(p); dark += t < MIN_MAIN; if (!t) return; double e = 0; for (int c = 0; c < 3; c++) e = std::max(e, std::fabs(v[c] / (double)t - s[c])); int k = 3; while (k && t < from[k]) k--; worst[k] = std::max(worst[k], e);
        for (int a = 0; a < 3; a++) for (int b = 0; b < 3; b++) wrong += s[a] > s[b] + .001 && v[a] < v[b]; };
      for (Range r : {L_REMINDER, L_GAUGE, L_GAUGE_REST, L_PAIRING, L_PARTY}) for (float room : {0.f, .3f, 1.f}) for (float k : {1.f, .3f, .12f, .02f}) { F f; f.fill(light(m, levelFor(r, room) * k)); Out o = leds(f); for (auto &p : o.px) look(p); }
      int last = 0; for (float t = .1f; t < 256; t += .1f) { int v = topOf(toLed(light(m, t))); back += v < last - (t > 23.9f && t < 24.1f ? 9 : 0); last = v; } }
    printf("   largest error of a colour share at LED level 3..5: %.2f, 6..11: %.2f, 12..23: %.2f, 24 up: %.2f\n", worst[0], worst[1], worst[2], worst[3]);
    CK(dark == 0); CK(wrong == 0); CK(back == 0); CK(worst[0] <= .17 && worst[1] <= .09 && worst[2] <= .05 && worst[3] <= .025); }
  { Rgb c = toLed(light(mixOf(0, 255), 255)); CK(c.r == 255 && c.g == 0 && c.b == 0); c = toLed(light(mixOf(140, 230), 0)); CK(c.r + c.g + c.b == 0); CK(roomFactor(0) == 0 && roomFactor(500) == 1 && roomFactor(NAN) != roomFactor(NAN)); }
  title("light: current limit on random frames");
  { std::mt19937 r(5); float worst = 0, worst2 = 0; for (int i = 0; i < 20000; i++) { F f; float top = 1 + r() % 255; for (auto &p : f.px) p = {r() % 256 * top / 255, r() % 256 * top / 255, r() % 256 * top / 255}; worst = std::max(worst, leds(f).milliamps()); worst2 = std::max(worst2, leds(f, LIMIT_MA_LOAD).milliamps()); }
    F w; w.fill({255, 255, 255}); CK(std::fabs(w.milliamps() - 592) < 0.5); Out o = leds(w); printf("   worst %.1f mA (limit %.0f), %.1f mA with motor or buzzer (limit %.0f), full white limited to %.1f mA\n", std::max(worst, o.milliamps()), LIMIT_MA, worst2, LIMIT_MA_LOAD, o.milliamps()); CK(worst <= LIMIT_MA && worst2 <= LIMIT_MA_LOAD && o.milliamps() <= LIMIT_MA && o.milliamps() > LIMIT_MA - 15); F s; s.fill({10, 5, 0}); F s2 = s; s2.limit(LIMIT_MA, 10); CK(s2.sum() == s.sum()); }
  title("light: the whole coaster stays under 500 mA at the USB socket (loads from circuit-final.md section 9)");
  { const float radio = 100, regulator = 6, irPulse = 43, motor = 66, buzzer = 95, quiet = radio + regulator + irPulse + LIMIT_MA, alert = radio + regulator + irPulse + motor + buzzer + LIMIT_MA_LOAD;
    printf("   without motor and buzzer %.0f mA, during an alert %.0f mA\n", quiet, alert); CK(quiet <= 500 && alert <= 500); }
  title("light: the trims are those of the case work, and the LEDs keep their ratios, colour and total current");
  { static const int TRIM[NUM_LEDS] = {48, 75, 72, 54, 23, 100, 100, 23, 54, 72, 75, 48, 41, 79, 79, 41}; for (int i = 0; i < NUM_LEDS; i++) CK(LED_TABLE[i].trimPct == TRIM[i]);
    LedPos u[4] = {{300, 100}, {20, 100}, {200, 50}, {45, 150}}; Frame<4> f; f.fill({100, 50, 0}); applyTrim(f, u); auto is = [](float a, float b) { return std::fabs(a - b) < .01f; }; CK(is(f.px[0].r, 100) && is(f.px[2].r, 50) && is(f.px[2].g, 25) && is(f.px[3].r, 150) && is(f.px[3].g, 75) && f.px[3].b == 0);
    f.fill({255, 128, 0}); applyTrim(f, u); CK(is(f.px[3].r, 255) && is(f.px[3].g, 128) && is(f.px[0].r, 170) && is(f.px[2].r, 85)); f.clear(); applyTrim(f, u); CK(f.sum() == 0);
    LedPos off[NUM_LEDS]; for (auto &l : off) l = {0, 0}; F g; g.fill({255, 9, 1}); applyTrim(g, off); CK(g.sum() == 0); g.fill(light(drink, 40)); float before = g.milliamps(); applyTrim(g, LED_TABLE); CK(std::fabs(g.milliamps() - before) < .01f);
    for (float level : {255.f, 100.f, 32.f, 16.f, 6.f, 4.f}) { F h; h.fill(light(drink, level)); Out o = leds(h, level > 50 ? LIMIT_MA : GLOW_MA); double lo = 9, hi = 0; for (int i = 0; i < NUM_LEDS; i++) { double e = topOf(o.px[i]) * 100.0 / TRIM[i]; lo = i ? std::min(lo, e) : e; hi = std::max(hi, e); } printf("   level %3.0f: LED5 %d,%d,%d  LED6 %d,%d,%d  most and least light against plan %.2f : 1\n", level, o.px[4].r, o.px[4].g, o.px[4].b, o.px[5].r, o.px[5].g, o.px[5].b, hi / lo); CK(hi / lo < (level >= 32 ? 1.25 : level >= 16 ? 1.5 : 2.2)); } }
  title("light: the LED angles are those of the 16 LED centres in case-interface.md section 2 and decision 10");
  { static const float XY[NUM_LEDS][2] = {{42.34f, 8.91f}, {38.56f, 26.20f}, {26.20f, 38.56f}, {8.91f, 42.34f}, {-8.91f, 42.34f}, {-18.00f, 40.30f}, {-40.30f, 18.00f}, {-42.34f, 8.91f},
                                          {-42.34f, -8.91f}, {-38.56f, -26.20f}, {-26.20f, -38.56f}, {-8.91f, -42.34f}, {8.91f, -42.34f}, {26.20f, -38.56f}, {38.56f, -26.20f}, {42.34f, -8.91f}};
    for (int i = 0; i < NUM_LEDS; i++) { double a = std::atan2(-XY[i][0], -XY[i][1]) * 180 / M_PI; if (a < 0) a += 360; CK(std::fabs(a - LED_TABLE[i].cwDeg) < .02); CK(LED_TABLE[i].trimPct > 0); }
    CK(D.pos[0] == 11 && D.pos[1] == 10 && D.pos[4] == 7 && D.pos[15] == 12); }
  title("light: arc runs clockwise from the button, for the table and for uneven angles");
  { CK(LED_TABLE[D.pos[0]].cwDeg < 23); for (int k = 1; k < NUM_LEDS; k++) CK(LED_TABLE[D.pos[k]].cwDeg > LED_TABLE[D.pos[k - 1]].cwDeg);
    F f; D.arc(f, 0.25f, {1, 1, 1}, 200); int lit = 0; for (int i = 0; i < NUM_LEDS; i++) { bool on = f.px[i].r > 0; lit += on; CK(on == (LED_TABLE[i].cwDeg < 90)); } CK(lit == 4);
    F n; D.arc(n, 0, {1, 1, 1}, 200); CK(n.sum() == 0); F o; D.arc(o, 1 / 60.f, {1, 1, 1}, 200); CK(o.px[D.pos[0]].r > 0 && o.px[D.pos[1]].r == 0); F z; D.arc(z, 1, {1, 1, 1}, 200); for (auto &p : z.px) CK(p.r == 200); }
  { LedPos u[4] = {{300, 100}, {20, 100}, {200, 50}, {45, 200}}; Ring<4> d(u); CK(d.pos[0] == 1 && d.pos[1] == 3 && d.pos[2] == 2 && d.pos[3] == 0); }
  title("light: power-up test shows every LED in every colour, then a dot along the chain");
  { int seen[NUM_LEDS][3] = {}, dot[NUM_LEDS] = {}, last = -1; bool order = true; uint32_t t = 0; F f; for (; testFrame(f, t); t += 33) { Out o = leds(f); CK(o.milliamps() < 120); for (int i = 0; i < NUM_LEDS; i++) CK((f.px[i].r > 0) == (o.px[i].r > 0) && (f.px[i].g > 0) == (o.px[i].g > 0) && (f.px[i].b > 0) == (o.px[i].b > 0)); int n = 0, at = 0; for (int i = 0; i < NUM_LEDS; i++) { if (f.px[i].r > 0) seen[i][0]++; if (f.px[i].g > 0) seen[i][1]++; if (f.px[i].b > 0) seen[i][2]++; if (f.px[i].r > 0 && f.px[i].g > 0) { n++; at = i; } } if (n) { CK(n == 1); if (at < last) order = false; last = at; dot[at]++; } }
    for (int i = 0; i < NUM_LEDS; i++) CK(seen[i][0] && seen[i][1] && seen[i][2] && dot[i]); CK(order); printf("   lasts %u ms\n", 3u * TEST_ALL_MS + NUM_LEDS * TEST_DOT_MS); }
  title("light: LED data timing and bit order against the SK6812MINI-EA table");
  { auto us = [](int t) { return t * 1e6 / LED_TICK_HZ; }; double h0 = us(LED_BIT0.high), l0 = us(LED_BIT0.low), h1 = us(LED_BIT1.high), l1 = us(LED_BIT1.low); printf("   0: %.2f/%.2f us, 1: %.2f/%.2f us\n", h0, l0, h1, l1);
    CK(std::fabs(h0 - .30) < 1e-6 && std::fabs(l0 - .95) < 1e-6 && std::fabs(h1 - .65) < 1e-6 && std::fabs(l1 - .60) < 1e-6); CK(h0 >= .2 && h0 <= .4 && l0 >= .8 && h1 >= .58 && h1 <= 1 && l1 >= .2 && h0 + l0 >= 1.25 - 1e-9 && h1 + l1 >= 1.2 - 1e-9);
    Out f; f.px[0] = {0x81, 0xF0, 0x01}; static std::string s; s = ""; eachBit(f, [](int, BitTime b, void *) { s += b.high == LED_BIT1.high ? '1' : '0'; }, nullptr); CK(s.size() == 16 * 24); CK(s.substr(0, 24) == "111100001000000100000001"); }
}

static void reviewTests() {
  title("review: putting the bottle down after power-up or a calibration is no drink; the next lift is");
  { BottleSense b; int dr = 0; auto run = [&](ms_t from, ms_t to, uint16_t p) { for (ms_t n = from; n < to; n += 40) dr += b.update(n, p, false, 1650, 1000, 2000, 300000) == BottleEvent::Drink; };
    run(0, 30000, 100); run(30000, 60000, 3000); CK(dr == 0 && b.state == Bottle::On); run(60000, 65000, 100); run(65000, 70000, 3000); CK(dr == 1);
    b.force(Bottle::Unknown); run(70000, 80000, 100); run(80000, 90000, 3000); CK(dr == 1); run(90000, 95000, 100); run(95000, 99000, 3000); CK(dr == 2); }
  title("review: a calibration that starts in the middle of a change forgets the half-seen change");
  { BottleSense b; b.force(Bottle::On); CK(b.update(1000, 100, false, 1650, 1000, 2000, 300000) == BottleEvent::None); b.settle(); CK(b.update(9000, 100, false, 1650, 1000, 2000, 300000) == BottleEvent::None && b.state == Bottle::On); CK(b.update(9040, 100, false, 1650, 1000, 2000, 300000) == BottleEvent::Lifted); }
  title("review: the Mac app's save check holds after it calibrated with its own slightly different numbers");
  { Settings own; own.psEmpty = 310; own.psBottle = 2680; std::mt19937 r(9);
    for (int i = 0; i < 2000; i++) { Settings a = acceptSettings(own, own); a.psBottle = 2600 + r() % 200; a.psEmpty = 280 + r() % 60; a.intervalMin = 1 + r() % 1440; a.goalSips = 1 + r() % 200; a.minLiftMs = 200 + r() % 65336; a.maxLiftMs = a.minLiftMs + 1000 + r() % 3000000; a.hue = r(); a.escalate = r() % 8; a.quietStart = r() % 24; a.quietEnd = r() % 24; a.tzOffsetMin = (int)(r() % 1561) - 720;
      Settings k = acceptSettings(a, own), e = echoSettings(k, a); if (memcmp(&e, &a, sizeof a) || k.psEmpty != 310 || k.psBottle != 2680) CK(false); } CK(sizeof(Settings) == 24); }
  title("review: drinks before the clock is set are not lost on a new day, and not counted twice on the same day");
  { DayCount d; d.day = 100; d.drinks = 9; d.add(false); d.add(false); CK(d.drinks == 11); CK(d.undo()); CK(!d.tick(-1)); CK(d.tick(101)); CK(d.drinks == 1 && d.day == 101); d.add(true); CK(!d.tick(101) && d.drinks == 2); CK(d.tick(102) && d.drinks == 0); CK(!d.undo()); }
  { DayCount d; d.day = 100; d.drinks = 9; d.add(false); CK(!d.tick(100) && d.drinks == 10); CK(d.tick(101) && d.drinks == 0); }
  title("review: 2 million random inputs (button, bottle, drinks, quiet hours, away, waiting) never leave the reminder in a wrong state");
  { std::mt19937 r(11); Reminder m; Alerts a; Controls c; ms_t n = 0, dismissed = -1; bool away = false, pairing = false, quiet = false, pressed = false; int bad = 0, starts = 0, dismissals = 0, toggles = 0, gaveUp = 0; m.drink(0);
    for (int i = 0; i < 2000000; i++) {
      n += r() % 50 == 0 ? r() % 400000 : r() % 300; if (r() % 60 == 0) pressed = !pressed; if (r() % 5000 == 0) quiet = !quiet;
      if (r() % 3000 == 0) { m.drink(n); dismissed = -1; }
      bool was = m.on, wasAway = away; Act x = c.tick(pressed, n, m, pairing);
      if (x == Act::ReminderDismissed) { dismissals++; dismissed = n; bad += !was || m.on; }
      if (x == Act::ToggleMode) { toggles++; bad += was; away = !away; if (!away) { m.drink(n); dismissed = -1; } }
      if (x == Act::PairingOff) bad += was || away != wasAway;
      if (x == Act::PairingOn) pairing = true;
      if (x == Act::PairingOff || x == Act::Recalibrate) pairing = false;
      if (!away && m.due(n, 60)) { m.start(n); starts++; bad += dismissed >= 0 && n - dismissed < 60 * MIN; }
      if (away) m.drop();
      AlertOut o = a.tick({n, 7, quiet}, m); if (o.gaveUp) { gaveUp++; dismissed = n; }
      bad += quiet && o.play != Sound::None; bad += !was && !m.on && o.play != Sound::None; bad += m.on && n - m.t0 >= 30 * MIN;
    }
    printf("   reminders %d, silenced %d, gave up %d, desk/away %d; wrong %d\n", starts, dismissals, gaveUp, toggles, bad); CK(bad == 0); CK(starts > 100 && dismissals > 100 && toggles > 100 && gaveUp > 10); }
}

struct Warm {
  HeatGuard g; ms_t n = 0, r = 0; float biggest = 0;
  explicit Warm(float c) { g.reading(c, 0); g.begin(0); }
  void run(ms_t len, float c) { for (ms_t e = n + len; n < e;) { n += 5; if (n - r >= HEAT_READ_MS) { r = n; g.reading(c, n); }
      float b = g.level(); g.tick(n); biggest = std::fmax(biggest, std::fabs(g.level() - b)); } }
};
static void clockTests() {
  title("who sets the time of day: the app always, the time service only while no app has, or by two minutes at most; bounds; no to and fro");
  constexpr int64_t APP = 1800000000000, W = ClockRule::WRITTEN; const int64_t own = 5000;
  CK(!ClockRule::known(own) && !ClockRule::known(ClockRule::SET_FROM) && ClockRule::known(APP));
  { ClockRule c; CK(!c.app(0, own) && !c.app(ClockRule::SET_FROM, own) && c.app(APP, own) && c.app(APP + 86400000, APP) && c.app(APP - 86400000, APP)); }
  { ClockRule c; CK(!c.service(W - 1, own) && !c.service(0, own) && !c.service(-1, own) && !c.service(ClockRule::TOO_LATE + 1, own) && c.service(W, own) && c.service(ClockRule::TOO_LATE, own)); CK(c.service(APP, W)); }
  { ClockRule c; CK(c.app(APP, own)); for (int64_t d : {120001LL, 3600000LL, 86400000LL}) CK(!c.service(APP + d, APP) && !c.service(APP - d, APP)); CK(c.service(APP + 120000, APP) && c.service(APP - 120000, APP)); }
  { ClockRule c; CK(c.app(APP, own) && c.service(APP + 700, APP)); for (int d : {-1999, -1000, 0, 1999}) CK(!c.app(APP + d, APP)); CK(c.app(APP - 2000, APP)); CK(c.app(APP - 1000, APP)); }
  { ClockRule c; CK(!c.app(5, own) && c.service(APP, own) && c.app(APP + 400000, APP) && !c.service(APP, APP + 400000)); }
  { std::mt19937 r(4); ClockRule c; int64_t clock = own, turned = 0; const int64_t phone = 170000; bool set = false; for (int i = 0; i < 100000; i++) { int64_t now = APP + i * 60000LL; if (set) clock += 60000; if (r() % 3) { if (c.app((now + phone) / 1000 * 1000, clock)) { clock = (now + phone) / 1000 * 1000; set = true; } } else { int64_t was = clock; if (c.service(now, clock)) { turned += set && llabs(clock - was) > 120000; clock = now; set = true; } } if (i > 20) CK(llabs(clock - now - phone) <= 1000); } CK(!turned); }
  title("relay clock: a clock that somebody set far ahead does not date messages, and moves no counter");
  { constexpr int64_t DAY = 86400000, LONG = RelayClock::LONG, Y2106 = 4294967295000, UP = 7000; const int64_t t = APP;
    { RelayClock r; r.begin((uint64_t)t - DAY); CK(r.at(t, UP) == t && r.counts(t, UP)); CK(r.at(Y2106, UP) == Y2106 && !r.counts(Y2106, UP)); CK(r.counts(t - DAY + UP + LONG, UP) && !r.counts(t - DAY + UP + LONG + 1, UP)); CK(r.counts(t + LONG, 2 * DAY)); CK(r.counts(ClockRule::SET_FROM + 1, UP)); r.app(); CK(!r.counts(Y2106, UP)); }
    { RelayClock r; r.begin((uint64_t)t); r.app(); r.service(t, UP); for (int64_t d : {-DAY, -1LL, 0LL, 7000LL, DAY}) CK(r.at(t + d, UP) == t + d && r.counts(t + d, UP)); for (int64_t own : {t + DAY + 1, t + 100 * DAY, Y2106}) CK(r.at(own, UP) == t && r.at(own + 5000, UP + 5000) == t + 5000 && r.counts(own, UP)); CK(r.at(t - 400 * DAY, UP) == t - 400 * DAY); }
    { RelayClock r; r.begin(0); CK(r.counts(W + LONG + UP, UP) && !r.counts(W + LONG + UP + 1, UP)); const int64_t late = W + 1500 * DAY; r.service(late, UP); CK(r.at(late, UP) == late && !r.counts(late, UP)); r.app(); CK(r.counts(late, UP) && r.counts(late + DAY, UP) && !r.counts(late + DAY + 1, UP) && !r.counts(late - DAY - 1, UP)); }
    { RelayClock r; r.begin((uint64_t)t); r.app(); r.service(ClockRule::TOO_LATE + 1, UP); r.service(W - 1, UP); r.service(-1, UP); CK(r.at(Y2106, UP) == Y2106); r.service(t + 3000 * DAY, UP); CK(r.at(t, UP) == t && r.counts(t, UP) && !r.counts(t + 2999 * DAY - 1, UP)); }
    { RelayClock r; r.begin((uint64_t)t); r.begin((uint64_t)t - LONG); r.begin((uint64_t)Y2106); r.begin(UINT64_MAX); CK(r.counts(t + LONG + UP, UP) && !r.counts(t + LONG + UP + 1, UP)); } }
}
static void heatTests() {
  title("heat: the limits are those of thermal.md section 5 and decision 13, with the lower peak from the supply simulation");
  CK(LIMIT_MA == 140 && LIMIT_MA_LONG == 120 && LIMIT_MA_DAY == 50 && LIMIT_MA_LOAD == 100 && LIMIT_MA_FAULT == 30 && LED_MA_LONG == 10 && BURST_MS == 120000);
  CK(HEAT_DIM_C == 60 && HEAT_OFF_C == 70 && HEAT_ON_C == 55 && HEAT_AVERAGE == 4 && HEAT_READ_MS <= 5000 && HEAT_READ_MS * 3 <= HEAT_STALE_MS);
  CK(MOTOR_ON.hardMs == 1000 && BUZZER_ON.hardMs == 500 && MOTOR_ON.maxOnMs < 1000 && BUZZER_ON.maxOnMs < 500 && MOTOR_DUTY_MAX == 145 && IR_MAX_ON_MS == 5 && IR_SHARE >= 5 && CRASH_LOCK == 3 && CRASH_WINDOW_MS == 600000);
  title("heat: light falls evenly from 60 to 70 degrees, is off at 70, back under 55, and never jumps");
  { Warm w(25); CK(w.g.level() == 1 && w.g.cap() == LIMIT_MA); for (float c = 25; c < 70; c += .5f) { w.run(40000, c); CK(std::fabs(w.g.level() - (c <= 60 ? 1 : (70 - c) / 10)) < .001f && !w.g.tooHot()); }
    w.run(20000, 70); CK(w.g.tooHot() && w.g.level() == 0); printf("   biggest change per 5 ms: %.4f of full light\n", w.biggest); CK(w.biggest < .002f);
    w.run(600000, 56); CK(w.g.tooHot() && w.g.level() == 0); w.run(60000, 54); CK(!w.g.tooHot() && w.g.level() == 1); }
  title("heat: swinging round the limit does not switch on and off");
  { Warm w(25); int flips = 0; bool was = false; for (int i = 0; i < 500; i++) { w.run(20000, i % 2 ? 71 : 56); flips += w.g.tooHot() != was; was = w.g.tooHot(); } CK(flips == 1 && w.g.level() == 0); }
  title("heat: one stray reading does not switch off");
  for (float odd : {100.f, 90.f, NAN, 500.f, -300.f, INFINITY, -INFINITY}) { Warm w(30); w.run(60000, 30); w.run(2000, odd); CK(!w.g.tooHot()); w.run(60000, 30); CK(w.g.level() == 1 && w.g.cap() == LIMIT_MA); }
  title("heat: a failed or impossible sensor means 30 mA at most");
  auto white = [](const HeatGuard &g) { F f; f.fill({255, 255, 255}); LightBudget b; return coolDown(f, LED_TABLE, b, g, false, false, 1, 0).milliamps(); };
  for (float bad : {NAN, 500.f, -100.f, INFINITY}) {
    Warm b(bad); CK(white(b.g) <= 30 && white(b.g) > 20); b.run(3600000, bad); CK(white(b.g) <= 30);
    b.run(120000, 30); CK(white(b.g) > LIMIT_MA - 10); b.run(HEAT_STALE_MS + 5000, bad); CK(white(b.g) <= 30);
    Warm h(30); h.run(30000, 75); CK(h.g.tooHot()); h.run(3600000, bad); CK(h.g.tooHot() && white(h.g) <= MA_IDLE);
    h.run(60000, 40); CK(!h.g.tooHot() && white(h.g) > LIMIT_MA - 10); }
  { HeatGuard g; g.reading(30, 0); g.begin(0); for (ms_t n = 5; n < 30000; n += 5) g.tick(n); CK(white(g) <= 30); }
  { HeatGuard g; g.begin(0); CK(white(g) <= 30); }
  { Warm w(80); CK(w.g.tooHot() && w.g.level() == 0); }
  { std::mt19937 r(5); Warm w(30); int bad = 0; float c = 30; for (int i = 0; i < 1000000; i++) { c += (int)(r() % 5) - 2; c = c < 0 ? 0 : c > 110 ? 110 : c; w.n += 2000; w.g.reading(r() % 10 ? c : NAN, w.n); w.g.tick(w.n);
      bad += !(w.g.level() >= 0 && w.g.level() <= 1) || w.g.cap() < 30 || w.g.cap() > LIMIT_MA; } CK(bad == 0); }

  title("heat: whatever the lights ask for, every current limit holds (10 hours each, checked over every window)");
  { std::mt19937 r(8); HeatGuard g; g.reading(30, 0); g.begin(0);
    const char *names[] = {"all white all the time", "one LED white", "random pictures", "reminder every 40 min", "half the ring white", "with 1 min pauses"};
    for (int k = 0; k < 6; k++) { LightBudget b; const int dt = 100, n = 10 * 36000; std::vector<double> sum(n + 1, 0); std::vector<float> led(n); double top = 0; F want;
      for (int i = 0; i < n; i++) { ms_t now = (ms_t)i * dt; bool everyday = false; float pulse = 1; F f;
        if (k == 0) f.fill({255, 255, 255}); else if (k == 1) f.px[3] = {255, 255, 255}; else if (k == 4) for (int j = 0; j < 8; j++) f.px[j] = {255, 255, 255};
        else if (k == 2) { if (i % 300 == 0) for (auto &p : want.px) p = {r() % 256 * 1.f, r() % 256 * 1.f, r() % 256 * 1.f}; f = want; }
        else if (k == 5) { if (i / 600 % 2) f.fill({255, 255, 255}); }
        else if (i % 24000 < 18000) { f.fill(light(mixOf(140, 230), 255)); pulse = .5f - .5f * std::cos(now * .002); } else { D.arc(f, 1, mixOf(140, 230), levelFor(L_GAUGE, 1)); everyday = true; }
        Out o = coolDown(f, LED_TABLE, b, g, everyday, false, pulse, now); double m = o.sum() > 0 ? o.milliamps() : 0; b.add(m, m > 0 ? o.brightestMa() : 0, now); sum[i + 1] = sum[i] + m; top = std::max(top, m); led[i] = o.brightestMa(); }
      auto win = [&](int len) { double w = 0; for (int i = len; i <= n; i++) w = std::max(w, (sum[i] - sum[i - len]) / len); return w; };
      int over = 0, overLed = 0, worst = 0, worstLed = 0; for (int i = 0; i < n; i++) { bool o = sum[i + 1] - sum[i] > LIMIT_MA_LONG + .01; over = o ? over + 1 : 0; worst = std::max(worst, over); overLed = led[i] > LED_MA_LONG + .01 ? overLed + 1 : 0; worstLed = std::max(worstLed, overLed); }
      double w30 = win(18000), w120 = win(72000); printf("   %-24s peak %3.0f mA, over 120 for %3d s, 30 min %3.0f mA, 2 h %2.0f mA, one LED over 10 for %3d s\n", names[k], top, worst / 10, w30, w120, worstLed / 10);
      CK(top <= LIMIT_MA + .01 && worst <= 1200 && worstLed <= 1200 && w30 <= LIMIT_MA_LONG + .01 && w120 <= LIMIT_MA_DAY + .01); } }
  title("heat: the everyday glow never fades by itself, at any colour, room light and fill");
  { HeatGuard g; g.reading(30, 0); g.begin(0); LightBudget b; Out first; bool same = true; float top = 0; for (ms_t n = 0; n < 24 * 60 * MIN; n += 1000) { F f; f.fill(light(mixOf(43, 255), 255)); Out o = coolDown(f, LED_TABLE, b, g, true, false, 1, n); if (!n) first = o; same &= o.sum() == first.sum(); b.add(o.milliamps(), o.brightestMa(), n); top = std::max(top, o.milliamps()); } CK(same && top <= GLOW_MA && top > 41);
    int bad = 0; double least = 99; for (int hue = 0; hue < 256; hue++) for (float room : {0.f, .3f, 1.f}) { LightBudget e; Mix m = mixOf((uint8_t)hue, 230);
      auto show = [&](int d) { F f; f.fill(light(m, levelFor(L_GAUGE_REST, room))); D.arc(f, d / 16.f, m, levelFor(L_GAUGE, room)); return coolDown(f, LED_TABLE, e, g, true, false, 1, 0); }; Out none = show(0);
      for (int d = 0; d <= 16; d++) { Out o = show(d); bad += o.milliamps() > GLOW_MA || o.brightestMa() > LED_MA_LONG; for (int k = 0; k < 16; k++) if (D.share(k, d * 22.5f) >= 1) least = std::min(least, topOf(o.px[D.pos[k]]) / (double)topOf(none.px[D.pos[k]])); else bad += topOf(o.px[D.pos[k]]) < MIN_MAIN; } }
    printf("   a filled LED is at least %.1f times as strong as the same LED unfilled; too much current or too weak: %d\n", least, bad); CK(bad == 0 && least >= 2); }
  title("heat: a reminder that starts after hours of glow is clearly brighter than the glow, for all of its 30 minutes");
  { HeatGuard g; g.reading(30, 0); g.begin(0); LightBudget b; ms_t n = 0; auto step = [&](bool rem) { F f; Mix m = mixOf(140, 230); if (rem) f.fill(light(m, 255)); else D.arc(f, 1, m, 30); Out o = coolDown(f, LED_TABLE, b, g, !rem, false, rem ? .5f - .5f * std::cos(n * .002f) : 1, n); b.add(o.milliamps(), o.brightestMa(), n); n += 33; return o.milliamps(); };
    while (n < 180 * MIN) step(false);
    printf("   strongest mA in minute 1, 2, 3, 5, 10, 20, 30:"); for (int k = 1; k <= 30; k++) { float top = 0; for (int i = 0; i < 60000 / 33; i++) top = std::max(top, step(true)); if (k <= 3 || k == 5 || k % 10 == 0) printf(" %.0f", top); CK(top > (k <= 1 ? 120 : k <= 10 ? 60 : 44)); }
    float after = 1000; for (int i = 0; i < 120 * 60000 / 33; i++) after = std::min(after, step(false)); printf("; weakest glow in the 2 hours after it: %.0f mA\n", after); CK(after > 36); }
  title("heat: with motor or buzzer 100 mA, dimmed pictures keep lit LEDs lit and go black at 0");
  { HeatGuard g; g.reading(30, 0); g.begin(0); LightBudget b; F f; f.fill({255, 255, 255}); float m = coolDown(f, LED_TABLE, b, g, false, true, 1, 0).milliamps(); CK(m <= 100 && m > 90);
    f.fill({255, 100, 1}); f.scale(.01f); for (auto &p : f.toLeds(LIMIT_MA, 99).px) CK(p.r == 3 && p.g == 1 && p.b == 0); f.scale(0); CK(f.toLeds(LIMIT_MA, 99).sum() == 0); f.fill({9, 9, 9}); CK(f.toLeds(10, 99).sum() == 0); f.limit(10); CK(f.sum() == 0);
    auto is = [](float a, float b) { return std::fabs(a - b) < .01f; }; f.fill({100, 47, 0}); F l = f; l.breathe(0); CK(is(l.px[0].r, 12) && is(l.px[0].g, 5.64f)); l = f; l.breathe(1); CK(l.px[0].r == 100); f.fill({5, 2, 0}); f.breathe(0); CK(is(f.px[0].r, 5)); f.clear(); f.breathe(0); CK(f.sum() == 0); }
  title("heat: motor and buzzer stuck on are cut after their longest time and stay off");
  for (OnTime t : {BUZZER_ON, MOTOR_ON}) for (int step : {1, 5, 7, 40}) { OnLimit l(t); ms_t on = 0; bool late = false; for (ms_t n = 0; n < 24 * 60 * MIN; n += step) { bool a = l.allow(true, n); on += a ? step : 0; late |= a && n > t.maxOnMs; } CK(!late && on <= t.hardMs); }
  title("heat: at most 10 percent of any minute, whatever commands arrive");
  { std::mt19937 r(3); double worst = 0; for (OnTime t : {BUZZER_ON, MOTOR_ON}) for (int k = 0; k < 12; k++) { OnLimit l(t); std::vector<int> s(1, 0); int onMs = 5 + r() % 990, offMs = 5 + r() % (k % 3 ? 60 : 2000);
      for (ms_t n = 0; n < 60 * MIN; n += 5) s.push_back(s.back() + (l.allow(k < 2 ? r() % 4 != 0 : n % (onMs + offMs) < onMs, n) ? 5 : 0)); for (size_t i = 12000; i < s.size(); i++) worst = std::max(worst, (s[i] - s[i - 12000]) / 600.0); }
    printf("   worst minute: %.1f %%\n", worst); CK(worst <= 10); }
  title("heat: never motor and buzzer together, neither while forbidden (too hot, after a crash)");
  { Loads l; CK(l.allow(B | M, false, 0) == M); CK(l.allow(B | M, true, 5) == 0); CK(l.allow(B, false, 10) == B); CK(l.allow(0, false, 15) == 0); }
  title("heat: every real signal passes the limits uncut");
  { auto play = [](Loads &l, uint8_t what, ms_t &n, std::initializer_list<int> p) { int k = 0; for (int d : p) { for (ms_t e = n + d; n < e; n += 5) { uint8_t w = k % 2 ? 0 : what; if (l.allow(w, false, n) != w) return false; } k++; } return true; };
    Loads l; ms_t n = 0; bool ok = true; for (int day = 0; day < 30; day++) { ok &= play(l, B, n, {400, 200, 400, 60000}); ok &= play(l, M, n, {600, 60000}); for (int i = 0; i < 6; i++) ok &= play(l, B, n, {300, 299700}); for (int i = 0; i < 5; i++) ok &= play(l, B, n, {120, 120, 120, 120, 120, 400}); n += 3600000; } CK(ok); }
  { OnLimit l(MOTOR_ON); CK(l.allow(true, 5000)); CK(l.allow(true, 4000)); CK(l.allow(true, 4500)); CK(!l.allow(true, 6000)); CK(!l.allow(true, 90000000)); CK(!l.allow(false, 90000005)); CK(l.allow(true, 90000010)); }
  title("heat: the infrared lamp keeps to its share, also when every pulse runs into its cut-off");
  { double worst = 0; for (uint32_t on = 0; on <= 20000; on += 100) for (uint32_t gap = 0; gap <= 40000; gap += 1000) { uint32_t p = lampPauseMs(on, on + gap, 24); CK(p >= 24); worst = std::max(worst, on / (on + gap + (p - 1) * 1000.0)); }
    printf("   normal pause %u ms, worst share %.1f %%\n", lampPauseMs(9200, 18000, 24), worst * 100); CK(worst <= .20); }
  title("heat: three crashes in 10 minutes lock the LED supply until the cable is pulled");
  { CrashLog c; memset(&c, 0xA5, sizeof c); CK(!c.start(false, 100)); CK(!c.start(true, 1000)); CK(!c.start(true, 200000)); CK(c.start(true, 600000)); CK(c.start(true, 9000000));
    CK(!c.start(false, 9100000)); CK(!c.start(true, 9200000));
    CrashLog d; memset(&d, 0xA5, sizeof d); CK(!d.start(true, 5)); for (int i = 1; i < 50; i++) CK(!d.start(true, i * 301000LL)); CK(!d.start(true, 50 * 301000LL)); CK(d.start(true, 50 * 301000LL + 5)); }
}

static const char *PH = "IRPB";
struct Whole {
  Place place; Presence presence; BottleSense bottle; Reminder rem; ReminderGate gate; Alerts alerts; Controls controls; Ringer ring; Timer timer; Player player; Loads loads;
  ms_t now, at = 0; bool pressed = false, pairing = false, on = true, quiet = false, hot = false; int clients = 0; uint32_t came = 0, went = 0, cameSeen = 0, wentSeen = 0; ms_t askedAt = -1; int permissions = 0, pushes = 0, cutShort = 0;
  uint32_t interval = 60; uint8_t applied = 0; std::string acts; std::vector<std::pair<ms_t, uint8_t>> pins;
  explicit Whole(ms_t n0 = 0) : now(n0), at(n0) { rem.drink(n0); bottle.force(Bottle::On); }
  void moved(bool c) { if (c) { if (place.away()) rem.drop(); else rem.drink(now); } }
  void write(uint8_t op, uint32_t seconds = 0, uint8_t flags = 0, uint8_t hue = 0) { if (timer.command({op, flags, hue, 0, seconds}, ring, now) && op == 1 && timer.holds()) rem.drop(); pushes++; }
  void control(uint8_t op) { if (op == 5) { if (!place.away()) rem.start(now); } else moved(place.command(op)); }
  void join() { clients++; came++; } void leave() { clients--; went++; }
  void pass() {
    moved(place.link(clients > 0, came != cameSeen, went != wentSeen, now)); cameSeen = came; wentSeen = went;
    Act a = controls.tick(pressed, now, rem, pairing, {ring.on(), askedAt});
    if (a != Act::None) { place.touched(now); acts += "-pcrdtsw"[(int)a]; }
    if (a == Act::PairingOn) pairing = true;
    if (a == Act::PairingOff || a == Act::Recalibrate) pairing = false;
    if (a == Act::ToggleMode) moved(place.tap());
    if (a == Act::RingSilenced) ring.stop();
    if (a == Act::Permission) { askedAt = -1; permissions++; }
    if (now - at >= 60) { at = now; BottleEvent e = bottle.update(now, on ? 3000 : 100, false, 1650, 1000, 2000, 300000);
      if (e == BottleEvent::Lifted && bottle.liftSeen) ring.lifted(now);
      if (e == BottleEvent::Drink || e == BottleEvent::LongReturn) rem.drink(now); }
    bool c = timer.tick(ring, now); player.play(ring.tick(now), PR_RING, now); c |= timer.tick(ring, now); pushes += c;
    moved(place.tick(presence, !timer.idle() || ring.on(), now));
    gate.tick(rem, {now, interval, place.away(), timer.holds(), bottle.state == Bottle::Lifted});
    player.play(alerts.tick({now, 7, quiet}, rem), PR_REMINDER, now);
    uint8_t p = player.want(now, true), w = loads.allow(p, hot, now); cutShort += p != w && !hot; if (w != applied) pins.push_back({now, applied = w});
  }
  void to(ms_t end) { for (; now < end; now += 5) pass(); }
  void wait(ms_t len) { to(now + len); }
  void press(ms_t len) { pressed = true; wait(len); pressed = false; wait(50); }
  char phase() const { return PH[(int)timer.phase]; }
  uint32_t left() const { return timer.leftMs(now); }
  int starts(uint8_t what) const { int k = 0; for (auto &p : pins) k += p.second == what; return k; }
};
static void timerTests() {
  title("timer: packets byte by byte, idle is all zero");
  { const uint8_t w[8] = {1, 0x0F, 43, 0, 0x2C, 0x01, 0, 0}; TimerCmd c; memcpy(&c, w, 8); CK(c.op == 1 && c.flags == 15 && c.hue == 43 && c.seconds == 300);
    Ringer r; Timer t; uint8_t b[12]; const uint8_t zero[12] = {}; auto bytes = [&](ms_t n) { TimerState s = t.state(n); memcpy(b, &s, 12); };
    bytes(5); CK(!memcmp(b, zero, 12)); c.flags = 0xFF; CK(t.command(c, r, 1000)); bytes(1000 + 100000); const uint8_t run[12] = {1, 15, 43, 0, 0xE0, 0x93, 4, 0, 0x40, 0x0D, 3, 0}; CK(!memcmp(b, run, 12));
    CK(t.command({2, 0, 9, 0, 0}, r, 101000)); bytes(900000); CK(b[0] == 2 && b[2] == 43 && !memcmp(b + 4, run + 4, 8)); CK(t.command({4, 0, 0, 0, 0}, r, 900001)); bytes(900001); CK(!memcmp(b, zero, 12)); }
  title("timer: runs, rings to the millisecond, and across the 32-bit point; the longest one is a day");
  for (ms_t n0 : {(ms_t)0, WRAP - 30000}) { Whole w(n0); w.write(1, 60, 0); CK(w.phase() == 'R' && w.left() == 60000); w.wait(59995); CK(w.phase() == 'R' && w.left() == 5); w.wait(5); CK(w.phase() == 'R' && w.left() == 0 && w.timer.state(w.now).remainingMs == 0); w.wait(5); CK(w.phase() == 'B' && w.timer.state(w.now).totalMs == 60000 && w.timer.state(w.now).remainingMs == 0); }
  { Ringer r; Timer t; CK(t.command({1, 0, 0, 0, 86400}, r, WRAP) && t.leftMs(WRAP) == 86400000 && !t.tick(r, WRAP + 86399999) && t.tick(r, WRAP + 86400000) && r.who == Rings::Timer); }
  title("timer: what makes no sense is ignored and changes nothing");
  { Whole w; for (uint8_t op : {2, 3, 4, 5, 0, 6, 255}) { CK(!w.timer.command({op, 15, 1, 0, 60}, w.ring, 0) && w.phase() == 'I' && !w.ring.on()); }
    w.write(1, 100, 7, 85); w.wait(1000); for (TimerCmd c : {TimerCmd{1, 0, 0, 0, 0}, {1, 0, 0, 0, 86401}, {1, 0, 0, 0, 0xFFFFFFFF}, {5, 0, 0, 0, 0}, {5, 0, 0, 0, 86401}, {3, 0, 0, 0, 9}, {0, 0, 0, 0, 9}, {9, 0, 0, 0, 9}}) CK(!w.timer.command(c, w.ring, w.now) && w.phase() == 'R' && w.left() == 99000 && w.timer.flags == 7 && w.timer.hue == 85); }
  title("timer: pause and resume, at the last millisecond, and when time is up but not yet seen");
  { Ringer r; Timer t; t.command({1, 0, 0, 0, 10}, r, 0); CK(t.command({2, 0, 0, 0, 0}, r, 9999) && t.phase == TimerPhase::Paused && t.leftMs(9999) == 1 && t.leftMs(99999) == 1); CK(!t.command({2, 0, 0, 0, 0}, r, 20000)); CK(!t.tick(r, 999999) && !r.on());
    CK(t.command({3, 0, 0, 0, 0}, r, 50000) && !t.tick(r, 50000) && t.tick(r, 50001) && t.phase == TimerPhase::Ringing);
    t = {}; r = {}; t.command({1, 0, 0, 0, 10}, r, 0); CK(t.command({2, 0, 0, 0, 0}, r, 10000) && t.phase == TimerPhase::Ringing && r.who == Rings::Timer); CK(!t.command({2, 0, 0, 0, 0}, r, 10001) && !t.command({3, 0, 0, 0, 0}, r, 10001) && t.phase == TimerPhase::Ringing); }
  title("timer: adding time while running, paused, at the cap of a day, and while it rings");
  { Ringer r; Timer t; t.command({1, 2, 7, 0, 100}, r, 0); CK(t.command({5, 0, 0, 0, 50}, r, 40000)); CK(t.leftMs(40000) == 110000 && t.state(40000).totalMs == 150000 && t.flags == 2 && t.hue == 7); t.command({2, 0, 0, 0, 0}, r, 50000); CK(t.command({5, 0, 0, 0, 10}, r, 60000) && t.phase == TimerPhase::Paused && t.leftMs(70000) == 110000 && t.state(0).totalMs == 160000);
    t.command({3, 0, 0, 0, 0}, r, 70000); CK(t.command({5, 0, 0, 0, 86400}, r, 70000)); CK(t.leftMs(70000) == 86400000 && t.state(70000).totalMs == 86400000);
    CK(t.command({5, 0, 0, 0, 60}, r, 70000 + 3600000)); CK(t.leftMs(70000 + 3600000) == 86400000 - 3600000 + 60000 && t.state(0).totalMs == 86400000);
    CK(t.tick(r, 70000 + 86400000 + 60000)); CK(t.command({5, 0, 0, 0, 30}, r, 90000000) && t.phase == TimerPhase::Running && !r.on() && t.leftMs(90000000) == 30000 && t.state(90000000).totalMs == 30000 && t.flags == 2 && t.hue == 7);
    AlertOut o = r.tick(90000005); CK(o.stopSound && o.play == Sound::None); }
  title("ringing: chirps at once and every 20 s, the motor 1 s after, an end after 3 minutes, nothing cut by the heat limits");
  { Whole w; w.quiet = true; w.write(1, 1, RING_BUZZ | RING_VIBRATE); w.wait(1005 + 181000); const ms_t t0 = w.pins.empty() ? 0 : w.pins[0].first; CK(t0 == 1000); CK(w.pins.size() == 9 * 5); CK(w.phase() == 'I' && !w.ring.on() && w.cutShort == 0);
    for (int k = 0; k < 9; k++) { const ms_t e = t0 + k * 20000; const std::pair<ms_t, uint8_t> want[5] = {{e, B}, {e + 400, 0}, {e + 600, B}, {e + 1000, M}, {e + 1600, 0}}; for (int j = 0; j < 5 && w.pins.size() == 45; j++) CK(w.pins[k * 5 + j] == want[j]); } }
  { Whole w; w.write(1, 1, RING_BUZZ); w.wait(200000); CK(w.starts(B) == 18 && w.starts(M) == 0); } { Whole w; w.write(1, 1, RING_VIBRATE); w.wait(200000); CK(w.starts(B) == 0 && w.starts(M) == 9 && w.pins[0].first == 2000); } { Whole w; w.write(1, 1, 0); w.wait(170000); CK(w.phase() == 'B' && w.pins.empty()); w.wait(20000); CK(w.phase() == 'I'); }
  { Whole w; w.write(1, 60, 6); w.to(60000 + RING_MS); CK(w.phase() == 'B'); w.wait(5); CK(w.phase() == 'I'); }
  { Whole w; w.write(1, 1, RING_BUZZ); w.wait(3000); w.now += 50000; w.wait(5000); CK(w.starts(B) == 4); w.to(1000 + 59990); CK(w.starts(B) == 4); w.wait(1000); CK(w.starts(B) == 6); }
  { Player p; p.start(S_FIND, PR_FIND, B, 0); p.start(S_RING, PR_RING, B | M, 0); CK(p.want(0, true) == B && !p.needsRail() && p.want(130, true) == 0); p.start(S_FIND, PR_FIND, B, 140); CK(p.want(145, true) == B); CK(p.want(2000, true) == 0); p.start(S_CHIRP1, PR_REMINDER, B, 3000); p.start(S_RING, PR_RING, M, 3000);
    CK(p.needsRail() && p.want(3000, false) == 0 && p.want(3050, true) == 0 && p.want(4049, true) == 0 && p.want(4050, true) == M && p.want(4650, true) == 0); p.start(S_VIBE, PR_RING, 0, 5000); CK(!p.needsRail() && p.want(5000, true) == 0); }
  title("ringing: too hot means no sound, and it still ends; a hundred timers in a row stay within the limits");
  { Whole w; w.hot = true; w.write(1, 1, 6); w.wait(190000); CK(w.pins.empty() && w.phase() == 'I'); }
  { Whole w; ms_t on = 0, worst = 0; std::vector<ms_t> bins; for (int i = 0; i < 100; i++) { w.write(i % 2 ? 5 : 1, 1, 6); w.wait(1200 + i * 137 % 3000); } w.wait(200000); for (size_t i = 0; i + 1 < w.pins.size(); i++) if (w.pins[i].second) { on += w.pins[i + 1].first - w.pins[i].first; }
    for (size_t i = 0; i < w.pins.size(); i++) { ms_t s = 0; for (size_t j = i; j + 1 < w.pins.size() && w.pins[j].first < w.pins[i].first + 60000; j++) if (w.pins[j].second == B) s += w.pins[j + 1].first - w.pins[j].first; worst = std::max(worst, s); } printf("   buzzer at most %d ms in a minute\n", (int)worst); CK(on > 0 && worst <= 6000); }
  title("ringing: a tap silences it within the chirp and does nothing else; the next taps do what they always did");
  { Whole w; w.interval = 1; w.write(1, 90, RING_BUZZ | RING_VIBRATE); w.wait(60010); CK(w.rem.on); w.wait(30100); CK(w.phase() == 'B' && w.applied == B && w.rem.on); w.pressed = true; w.wait(60); w.pressed = false; w.wait(30); CK(w.applied == 0 && w.phase() == 'I' && w.rem.on && !w.place.away() && w.acts == "s"); w.wait(5000); w.press(80); CK(w.acts == "sd" && !w.rem.on); w.press(80); CK(w.acts == "sdt" && w.place.away()); }
  { Whole w; w.write(1, 5, 2); w.press(3500); CK(w.pairing); w.wait(2000); CK(w.phase() == 'B' && w.pairing); w.press(80); CK(w.phase() == 'I' && w.pairing && w.acts == "ps"); w.press(80); CK(!w.pairing && w.acts == "psc" && !w.place.away()); }
  { Whole w; w.write(1, 5, 2); w.wait(5100); w.press(3500); CK(w.phase() == 'B' && w.acts == "p"); w.press(50); CK(w.acts == "ps" && w.phase() == 'I'); }
  { Whole w; w.write(1, 2, 2); w.wait(1950); w.press(100); CK(w.acts == "s" && !w.place.away() && w.phase() == 'I'); }
  title("ringing: lifting the bottle silences it if asked, but not a lift that was already on its way or never seen as one");
  { Whole w; w.write(1, 60, RING_BUZZ | RING_LIFT); w.wait(65000); CK(w.phase() == 'B'); w.on = false; w.wait(200); CK(w.phase() == 'I'); }
  { Whole w; w.write(1, 60, RING_BUZZ); w.wait(65000); w.on = false; w.wait(1000); CK(w.phase() == 'B'); }
  { Whole w; w.write(1, 60, RING_BUZZ | RING_LIFT); w.wait(57000); w.on = false; w.wait(8000); CK(w.phase() == 'B'); w.on = true; w.wait(1000); CK(w.phase() == 'B'); w.on = false; w.wait(200); CK(w.phase() == 'I'); }
  for (int early = -200; early <= 0; early += 20) { Whole w; w.write(1, 60, RING_LIFT); w.wait(60000 + early); w.on = false; w.wait(2000); CK(w.phase() == 'B'); }
  { Whole w; w.bottle.force(Bottle::Unknown); w.on = false; w.write(1, 1, RING_LIFT); w.wait(990); w.bottle.force(Bottle::Unknown); w.wait(5000); CK(w.bottle.state == Bottle::Lifted && w.phase() == 'B'); }
  title("timer: starting one while it rings, stopping, and one signal for timer and alarm");
  { Whole w; w.write(1, 1, RING_BUZZ, 10); w.wait(1100); CK(w.applied == B); w.write(1, 30, RING_VIBRATE, 20); w.wait(5); CK(w.applied == 0 && w.phase() == 'R' && w.timer.hue == 20 && w.left() == 29995); w.wait(30000); CK(w.phase() == 'B'); w.write(4); CK(w.phase() == 'I' && !w.ring.on()); w.wait(5000); CK(w.starts(M) == 0); }
  { Whole w; w.ring.start(Rings::Alarm, RING_BUZZ | RING_LIFT, 0); w.write(1, 100, 0); w.wait(20); CK(w.phase() == 'R' && w.ring.who == Rings::Alarm && w.applied == B); w.write(5, 5); w.write(2); CK(w.ring.who == Rings::Alarm && w.phase() == 'P'); w.write(4); CK(!w.ring.on() && w.phase() == 'P'); w.wait(10); CK(w.applied == 0); w.write(4); CK(w.phase() == 'I'); }
  { Ringer r; Timer t; r.start(Rings::Alarm, 0, 0); t.command({1, 0, 0, 0, 1}, r, 0); CK(t.command({4, 0, 0, 0, 0}, r, 1000) && t.idle() && !r.on()); }
  { Ringer r; Timer t; t.command({1, 0, 0, 0, 1}, r, 0); CK(t.tick(r, 1000)); r.start(Rings::Alarm, 0, 1001); CK(t.command({4, 0, 0, 0, 0}, r, 1002) && t.idle() && !r.on()); }
  { Whole w; w.ring.start(Rings::Alarm, RING_LIFT, 0); w.wait(1000); w.on = false; w.wait(200); CK(!w.ring.on()); } { Whole w; w.ring.start(Rings::Alarm, 0, 0); w.wait(1000); w.press(60); CK(!w.ring.on() && w.acts == "s" && !w.place.away()); }
  { Whole w; w.write(1, 10, 2); w.ring.start(Rings::Alarm, 2, 0); w.wait(10005); CK(w.phase() == 'B' && w.ring.who == Rings::Timer); w.ring.start(Rings::Alarm, 2, w.now); w.wait(5); CK(w.phase() == 'I' && w.ring.who == Rings::Alarm); w.press(60); CK(!w.ring.on() && w.acts == "s"); }
  { Whole w; w.write(1, 1, 0); w.ring.start(Rings::Alarm, RING_BUZZ, 900); w.wait(995); CK(w.applied == B); w.wait(10); CK(w.applied == 0 && w.ring.who == Rings::Timer); w.wait(60000); CK(w.starts(B) == 1); }
  title("timer: drink reminders held back come as soon as the timer is gone, on their old clock");
  { Whole w; w.write(1, 70 * 60, TIMER_HOLD); w.to(70 * MIN); CK(!w.rem.on && w.pins.empty()); w.wait(1000); CK(w.phase() == 'B' && !w.rem.on); w.press(60); CK(w.phase() == 'I' && w.rem.on && w.acts == "s"); }
  { Whole w; w.write(1, 70 * 60, 0); w.to(60 * MIN + 100); CK(w.rem.on); }
  { Whole w; w.to(61 * MIN + 100); CK(w.rem.on && w.applied == B); w.write(1, 600, TIMER_HOLD); CK(!w.rem.on); w.wait(5); CK(w.applied == 0); w.wait(5 * MIN); w.write(2); w.wait(60 * MIN); CK(!w.rem.on && w.rem.base == 0); w.write(4); w.wait(5); CK(w.rem.on && w.rem.clockS(w.now) == (uint32_t)(w.now / 1000)); }
  { Whole w; w.to(61 * MIN); w.write(1, 600, 6); w.wait(1000); CK(w.rem.on); }
  { Whole w; w.write(1, 600, TIMER_HOLD); w.wait(1000); w.control(5); w.wait(1000); CK(w.rem.on); w.write(1, 600, TIMER_HOLD); CK(!w.rem.on); w.wait(1000); CK(!w.rem.on); }
  { Whole w; w.write(1, 3600, TIMER_HOLD); w.to(30 * MIN); w.on = false; w.wait(4000); w.on = true; w.to(80 * MIN); w.write(4); w.wait(1000); CK(!w.rem.on); w.to(90 * MIN + 5000); CK(w.rem.on); }
  title("reminder: a light plan can switch reminders off for a period, and nothing is due at once in the next");
  { Whole w; w.gate.setPeriod(false, w.rem, 0); w.to(200 * MIN); CK(!w.rem.on); w.gate.setPeriod(false, w.rem, w.now); w.gate.setPeriod(true, w.rem, w.now); w.wait(59 * MIN); CK(!w.rem.on); w.gate.setPeriod(true, w.rem, w.now); w.wait(1 * MIN + 10); CK(w.rem.on); w.gate.setPeriod(false, w.rem, w.now); w.wait(5); CK(!w.rem.on); }
}
static void placeTests() {
  title("away: the reason in flash; what older firmware wrote and what makes no sense mean the button");
  title("silent: never a chirp, whoever calls; a call that also vibrates keeps only that, one that would only chirp vibrates at the same moments, one that does neither stays without");
  { auto played = [](auto &steps, uint8_t mk, bool silent, uint8_t vibration = 100, uint8_t chirp = 100) { Player p; p.start(steps, PR_RING, mk, 0); std::vector<std::pair<int, int>> v; int last = 0; for (int t = 0; t < 3000; t++) { int w = p.want(t, true, {vibration, chirp, silent}); if (w != last) v.push_back({t, last = w}); } return v; }; using V = std::vector<std::pair<int, int>>;
    CK(played(S_CHIRP2, B, true) == (V{{0, M}, {400, 0}, {600, M}, {1000, 0}}) && played(S_CHIRP1, B, true) == (V{{0, M}, {300, 0}}) && played(S_RING, B, true) == (V{{0, M}, {400, 0}, {600, M}, {1000, 0}})); CK(played(S_RING, B | M, true) == (V{{1000, M}, {1600, 0}}) && played(S_RING, M, true) == played(S_RING, M, false) && played(S_VIBE, M, true) == (V{{0, M}, {600, 0}})); CK(played(S_FIND, B, true) == (V{{0, M}, {120, 0}, {240, M}, {360, 0}, {480, M}, {600, 0}}));
    CK(played(S_RING, 0, true).empty() && played(S_RING, B | M, false) == (V{{0, B}, {400, 0}, {600, B}, {1000, M}, {1600, 0}})); Player q; q.start(S_CHIRP2, PR_RING, B, 0); const Strength quiet{100, 100, true}; CK(!q.needsRail() && q.needsRail(quiet) && q.want(10, false, quiet) == 0 && q.want(50, true, quiet) == M && q.want(60, true) == B && q.want(70, true, quiet) == M);
    title("vibration 0 and chirp 0: that part is never heard or felt, whoever calls, and nothing takes its place; silent beats the chirp, 0 or not");
    for (uint8_t mk : {B, M, (uint8_t)(B | M)}) for (uint8_t v : {0, 1, 100}) for (uint8_t c : {0, 1, 100}) for (bool hush : {false, true}) { V want; const V all = played(S_RING, mk, false); if (hush) { if (v) want = played(S_RING, mk, true); } else { int last = 0; for (auto x : all) { const int w = (x.second & M && !v) || (x.second & B && !c) ? 0 : x.second; if (w != last) want.push_back({x.first, last = w}); } } CK(played(S_RING, mk, hush, v, c) == want); }
    CK(played(S_RING, B | M, false, 0, 100) == (V{{0, B}, {400, 0}, {600, B}, {1000, 0}}) && played(S_RING, B | M, false, 100, 0) == (V{{1000, M}, {1600, 0}}) && played(S_CHIRP2, B, false, 100, 0).empty() && played(S_CHIRP2, B, true, 100, 0) == (V{{0, M}, {400, 0}, {600, M}, {1000, 0}}) && played(S_CHIRP2, B, true, 0, 0).empty());
    { Player p; p.start(S_RING, PR_RING, B | M, 0); CK(p.needsRail() && !p.needsRail({0, 100, false}) && !p.needsRail({0, 100, true}) && p.want(0, false, {0, 100, false}) == B); }
    title("strengths in percent: the duties of the motor and the buzzer, from the least on to that of today, never down when the percent goes up");
    { const int MT[][2] = {{0, 0}, {1, 70}, {10, 70}, {26, 70}, {27, 70}, {28, 71}, {30, 74}, {40, 85}, {50, 95}, {60, 105}, {75, 117}, {90, 128}, {99, 134}, {100, 135}}, BT[][2] = {{0, 0}, {1, 2}, {10, 2}, {12, 3}, {15, 4}, {20, 6}, {25, 9}, {30, 12}, {40, 18}, {50, 25}, {60, 34}, {75, 49}, {90, 68}, {99, 83}, {100, 85}};
      for (auto &x : MT) CK(motorDuty((uint8_t)x[0], 135, 70) == x[1]); for (auto &x : BT) CK(buzzDuty((uint8_t)x[0], 85) == x[1]);
      double worst = 0; for (int i = 1; i <= 100; i++) { const int m = motorDuty((uint8_t)i, 135, 70), b = buzzDuty((uint8_t)i, 85); CK(m >= motorDuty((uint8_t)(i - 1), 135, 70) && m >= 70 && m <= 135 && b >= buzzDuty((uint8_t)(i - 1), 85) && b >= 2 && b <= 85); if (i >= 28) worst = std::max(worst, fabs(m * m / 182.25 - i)); if (i >= 10) CK(fabs(sin(M_PI * b / 256) / sin(M_PI * 85 / 256) - pow(i / 100., 1.5)) < .009); }
      printf("   force within %.2f percent of what is asked from 28 on\n", worst); CK(worst < .8); CK(motorDuty(255, 135, 70) > 135 && buzzDuty(255, 85) == 85); }
    { const Strength loud{100, 100, true}, soft{30, 100, true}, edge{50, 0, true}, none{0, 100, true}, open{80, 100, false}; CK(loud.force() == 50 && soft.force() == 30 && edge.force() == 50 && none.force() == 0 && open.force() == 80); }
    title("Feel: one chirp of 120 ms, one vibration of 250 ms, below everything that calls; silent: no chirp and nothing for it; a time limit that has cut a step has ended it");
    { auto feel = [](auto &steps, uint8_t mk, Strength s) { Player p; p.start(steps, PR_FEEL, mk, 0); CK(!p.calls()); std::vector<std::pair<int, int>> v; int last = 0; for (int t = 0; t < 1000; t++) { const int w = p.want(t, true, s); if (w != last) v.push_back({t, last = w}); } return v; };
      CK(feel(S_FEEL_CHIRP, B, {}) == (V{{0, B}, {120, 0}}) && feel(S_FEEL_VIBE, M, {}) == (V{{0, M}, {250, 0}}) && feel(S_FEEL_CHIRP, B, {100, 100, true}).empty() && feel(S_FEEL_VIBE, M, {100, 100, true}) == (V{{0, M}, {250, 0}}) && feel(S_FEEL_CHIRP, B, {100, 0, false}).empty() && feel(S_FEEL_VIBE, M, {0, 100, false}).empty());
      Player p; p.start(S_FEEL_CHIRP, PR_FEEL, B, 0); CK(!p.needsRail({100, 100, true})); p.want(5, true); for (int pr : {PR_REMINDER, PR_RING, PR_FIND}) { Player q = p; q.start(S_CHIRP1, (uint8_t)pr, B, 10); CK(q.calls() && q.want(10, true) == 0 && q.want(12, true) == B); q.start(S_FEEL_VIBE, PR_FEEL, M, 20); CK(q.want(30, true) == B && q.want(311, true) == B && q.want(312, true) == 0 && !q.calls()); }
      p.start(S_FEEL_VIBE, PR_FEEL, M, 50); CK(p.want(50, true) == 0 && p.want(52, true) == M && p.want(301, true) == M && p.want(302, true) == 0); p.start(S_CHIRP1, PR_RING, B, 400); CK(p.want(400, true) == B);
      Player c; c.start(S_CHIRP2, PR_RING, B, 0); CK(c.want(1, true) == B); c.cut(); for (int t = 2; t < 600; t += 7) CK(c.want(t, true, {100, (uint8_t)(t % 2 ? 100 : 0), t % 3 == 0}) == 0); CK(c.want(601, true) == B); c.cut(); c.start(S_CHIRP2, PR_RING, B, 700); CK(c.want(701, true) == B); } }
  title("silent, and a call that may not vibrate (a drink reminder in such a time of the light plan): nothing takes the place of its chirps, nor is the motor's supply asked for");
  { Player p; const Strength loud{}, hush{100, 100, true}; AlertOut o; o.play = Sound::Chirp2; o.buzzer = o.still = true; p.play(o, PR_REMINDER, 0); CK(!p.needsRail(loud) && !p.needsRail(hush) && p.want(0, false, hush) == 0 && p.want(100, true, loud) == B && p.want(200, true, hush) == 0 && p.want(700, true, loud) == B && p.want(1000, true, loud) == 0 && !p.calls());
    o.still = false; p.play(o, PR_REMINDER, 2000); CK(p.needsRail(hush) && p.want(2000, true, hush) == M); o.still = true; p.play(o, PR_REMINDER, 2100); CK(p.want(2100, true, hush) == 0); p.start(S_RING, PR_RING, B, 2200); CK(p.needsRail(hush) && p.want(2200, true, hush) == M); }
  { auto fits = [](auto &steps) { bool shook = false, ok = true; for (const Step &s : steps) { ok &= !(s.what & B) || (!shook && s.ms <= MOTOR_ON.maxOnMs); shook |= s.what & M; } return ok; }; CK(fits(S_CHIRP1) && fits(S_CHIRP2) && fits(S_VIBE) && fits(S_RING) && fits(S_FIND)); }
  title("Feel leaves enough of the time limits for a whole round of whatever calls next, silent or not, however fast it was pressed");
  { auto round = [](auto &steps) { uint32_t b = 0, m = 0; for (const Step &s : steps) { b += s.what & B ? s.ms : 0; m += s.what & M ? s.ms : 0; } return std::max(b, m); }; for (uint32_t ms : {round(S_CHIRP1), round(S_CHIRP2), round(S_VIBE), round(S_RING), round(S_FIND)}) CK(ms + 50 <= CALL_KEEP_MS);
    std::mt19937 r(8); int tried = 0, not_ = 0; for (int k = 0; k < 400; k++) { Loads l; Player p; const uint8_t what = k % 2 ? B : M; const bool silent = k % 4 > 1; const Strength s{100, 100, silent}; ms_t t = 0; const int often = 20 + r() % 700, n = r() % 200; auto pass = [&] { const uint8_t w = p.want(t, true, s), a = l.allow(w, false, t); if (w & ~a) p.cut(); t += 5 + r() % 20; return a; };
      for (int i = 0; i < n; i++) { const bool may = l.mayTry(what, what == B ? 120 : 250); tried += may; not_ += !may; if (may) { if (what == B) p.start(S_FEEL_CHIRP, PR_FEEL, B, t); else p.start(S_FEEL_VIBE, PR_FEEL, M, t); } const ms_t to = t + often; while (t < to) pass(); }
      p.start(S_RING, PR_RING, silent ? B : B | M, t); ms_t on[3] = {}; const ms_t to = t + 3000; while (t < to) { const ms_t t0 = t; const uint8_t a = pass(); on[a] += t - t0; } CK(silent ? on[M] >= 750 && !on[B] : on[B] >= 750 && on[M] >= 550); }
    CK(tried > 1000 && not_ > 1000); }
  title("the last meaning of a tap: out of the lamp and back from away it always leads; from the desk to where the person chose");
  for (int off : {0, 1}) { CK(tapMeans(true, false, off) == Tap::LampEnds && tapMeans(true, true, off) == Tap::LampEnds && tapMeans(false, true, off) == Tap::BackToDesk); } CK(tapMeans(false, false, false) == Tap::LampStarts && tapMeans(false, false, true) == Tap::GoAway);
  { Place p; p.load(0); CK(!p.away()); p.load(1); CK(p.why == Away::Button); p.load(3); CK(p.why == Away::UntilBack); p.load(4); CK(p.why == Away::Presence); p.load(5); CK(p.why == Away::Button); p.load(255); CK(p.why == Away::Button); CK((int)Away::App == 2); }
  title("away: on, off and off until I'm back from the app");
  { Whole w; w.join(); w.wait(100); w.control(7); CK(w.place.why == Away::App); w.leave(); w.wait(1000); w.join(); w.wait(1000); CK(w.place.why == Away::App); w.press(60); CK(!w.place.away()); w.control(7); w.control(6); CK(!w.place.away()); ms_t b = w.rem.base; w.wait(500); w.control(6); CK(w.rem.base == b); }
  { Whole w; w.interval = 1; w.wait(61000); CK(w.rem.on); w.control(7); CK(!w.rem.on); w.wait(10 * MIN); CK(!w.rem.on); w.control(6); w.wait(59000); CK(!w.rem.on); w.wait(1100); CK(w.rem.on); }
  { Whole w; for (uint8_t op : {0, 1, 2, 3, 4, 9, 255}) CK(!w.place.command(op) && !w.place.away()); }
  { Whole w; w.join(); w.wait(100); w.control(8); w.wait(60 * MIN); CK(w.place.why == Away::UntilBack); w.leave(); w.wait(1000); CK(w.place.away()); w.join(); w.wait(5); CK(!w.place.away()); }
  { Whole w; w.control(8); w.wait(1000); CK(w.place.away()); w.join(); w.wait(5); CK(!w.place.away()); }
  { Whole w; w.join(); w.join(); w.wait(100); w.control(8); w.leave(); w.wait(1000); CK(w.place.away()); w.join(); w.wait(5); CK(!w.place.away()); }
  { Whole w; w.join(); w.wait(100); w.control(8); w.join(); w.wait(1000); CK(w.place.why == Away::UntilBack); w.leave(); w.join(); w.wait(5); CK(!w.place.away()); }
  { Whole w; w.join(); w.wait(100); w.control(8); w.press(60); CK(!w.place.away()); w.control(8); w.control(6); CK(!w.place.away()); w.control(8); w.control(7); w.leave(); w.wait(10); w.join(); w.wait(10); CK(w.place.why == Away::App); }
  { Place p; p.load(3); CK(!p.link(false, false, false, 5) && p.link(true, true, false, 10) && !p.away()); }
  title("away: by itself when nobody is connected, and back with a client, but only if it left by itself");
  auto gone = [](Whole &w, uint8_t min) { w.presence = {1, min}; w.join(); w.wait(1000); w.leave(); };
  { Whole w; w.presence = {1, 5}; w.wait(60 * MIN); CK(!w.place.away()); }
  { Whole w; w.presence = {0, 1}; w.join(); w.wait(1000); w.leave(); w.wait(60 * MIN); CK(!w.place.away()); }
  { Whole w; gone(w, 5); w.wait(5 * MIN - 100); CK(!w.place.away()); w.wait(200); CK(w.place.why == Away::Presence); w.wait(60 * MIN); CK(!w.rem.on); w.join(); w.wait(5); CK(!w.place.away() && w.rem.base >= w.now - 5); }
  { Whole w; w.join(); w.join(); w.presence = {1, 1}; w.wait(1000); w.leave(); w.wait(10 * MIN); CK(!w.place.away()); w.leave(); w.wait(1 * MIN + 10); CK(w.place.away()); }
  { Whole w; gone(w, 1); w.wait(30000); w.join(); w.wait(5); w.leave(); w.wait(50000); CK(!w.place.away()); w.wait(11000); CK(w.place.away()); }
  { Whole w; gone(w, 1); w.wait(30000); w.press(60); CK(w.place.why == Away::Button); w.join(); w.wait(1000); CK(w.place.why == Away::Button); }
  { Whole w; gone(w, 1); w.wait(2 * MIN); CK(w.place.why == Away::Presence); w.press(60); CK(!w.place.away()); w.wait(60 * MIN); CK(!w.place.away()); w.join(); w.wait(1000); w.leave(); w.wait(61000); CK(w.place.away()); }
  { Whole w; gone(w, 1); w.wait(2 * MIN); w.control(6); w.wait(60 * MIN); CK(!w.place.away()); }
  { Whole w; gone(w, 1); w.wait(30000); w.control(6); w.wait(31000); CK(w.place.why == Away::Presence); }
  { Whole w; gone(w, 1); w.wait(2 * MIN); w.control(7); w.join(); w.wait(1000); CK(w.place.why == Away::App); }
  { Whole w; gone(w, 1); w.wait(2 * MIN); w.presence.enabled = 0; w.wait(1000); CK(w.place.away()); w.join(); w.wait(5); CK(!w.place.away()); }
  title("away: never by itself while a timer runs, waits or rings, and a timer goes on while away");
  { Whole w; gone(w, 1); w.write(1, 600, 6); w.wait(5 * MIN); CK(!w.place.away()); w.write(2); w.wait(60 * MIN); CK(!w.place.away()); w.write(3); w.wait(5 * MIN + 1000); CK(w.phase() == 'B' && !w.place.away()); w.wait(3 * MIN); CK(w.phase() == 'I' && w.place.why == Away::Presence); }
  { Whole w; gone(w, 5); w.write(1, 360, 6); w.wait(6 * MIN + 100); CK(w.phase() == 'B'); w.press(60); CK(w.phase() == 'I' && !w.place.away()); w.wait(4 * MIN); CK(!w.place.away()); w.wait(61000); CK(w.place.away()); }
  { Whole w; w.control(7); w.write(1, 60, RING_BUZZ); w.wait(61000); CK(w.phase() == 'B' && w.place.why == Away::App && w.starts(B) == 2); w.press(60); CK(w.place.why == Away::App && w.phase() == 'I'); }
  title("button: a permission the app asks for takes one tap, given after the question, and never from a tap meant for the ringing");
  { Whole w; w.askedAt = 0; w.wait(100); w.press(80); CK(w.permissions == 1 && w.acts == "w" && !w.place.away()); w.press(80); CK(w.permissions == 1 && w.place.away()); }
  { Whole w; w.pressed = true; w.wait(100); w.askedAt = w.now; w.wait(100); w.pressed = false; w.wait(50); CK(w.permissions == 0 && w.acts == "t"); w.press(80); CK(w.permissions == 1 && w.place.away()); }
  { Whole w; w.write(1, 1, 2); w.askedAt = 0; w.wait(1100); w.press(80); CK(w.permissions == 0 && w.acts == "s"); w.press(80); CK(w.permissions == 1); }
  { Whole w; w.interval = 1; w.wait(60010); w.askedAt = 0; w.press(80); CK(w.permissions == 1 && w.rem.on); w.askedAt = w.now; w.press(3500); CK(w.permissions == 1 && w.pairing); }
}
static void shareTests() {
  title("name: every single character of Unicode, and everything that is not proper UTF-8");
  { int bad = 0; for (uint32_t p = 0; p <= 0x10FFFF; p++) { uint8_t b[4]; size_t n; if (p < 0x80) { b[0] = p; n = 1; } else if (p < 0x800) { b[0] = 0xC0 | p >> 6; b[1] = 0x80 | (p & 63); n = 2; } else if (p < 0x10000) { b[0] = 0xE0 | p >> 12; b[1] = 0x80 | (p >> 6 & 63); b[2] = 0x80 | (p & 63); n = 3; } else { b[0] = 0xF0 | p >> 18; b[1] = 0x80 | (p >> 12 & 63); b[2] = 0x80 | (p >> 6 & 63); b[3] = 0x80 | (p & 63); n = 4; }
      bool control = p < 32 || (p >= 127 && p < 160), half = p >= 0xD800 && p < 0xE000; bad += nameOk(b, n) != (!control && !half); } CK(bad == 0);
    auto ok = [](std::string s) { return nameOk((const uint8_t *)s.data(), s.size()); }; CK(ok("Coaster") && ok("a") && ok("12345678901234567890") && ok("K\xC3\xBC" "che \xF0\x9F\x8D\xB5")); CK(!ok("") && !ok("123456789012345678901") && !ok("two\nlines") && !ok(std::string("a\0b", 3)));
    for (const char *s : {"\x80", "\xFF", "\xC3", "a\xE2\x82", "\xF0\x9F\x8D", "\xC0\x80", "\xC1\x81", "\xE0\x81\x81", "\xF0\x80\x81\x81", "\xE0\x80\x80", "\xF0\x80\x80\x80", "\xF4\x90\x80\x80", "\xF8\x88\x80\x80\x80", "\xED\xA0\x80", "\xC3(", "\xE2\x28\xA1", "1234567890123456789\xC3\xBC"}) CK(!ok(s)); CK(!nameOk(nullptr, 0) && !nameOk((const uint8_t *)"\xC3\xBC", 1) && nameOk((const uint8_t *)"\xC3\xBC", 2)); }
  title("presence: values from the app are kept in range");
  { Presence p; CK(!p.enabled && p.minutes == 5); p = acceptPresence({7, 0}); CK(p.enabled == 1 && p.minutes == 1); p = acceptPresence({0, 61}); CK(!p.enabled && p.minutes == 60); p = acceptPresence({1, 60}); CK(p.enabled && p.minutes == 60); }
  title("shared day: counts on its own day only, and never before the clock is set");
  { const uint8_t w[6] = {0x5A, 0x51, 0, 0, 7, 1}; SharedDay s; CK(s.on(-1) == 0 && s.on(20826) == 0); memcpy((void *)&s, w, 6); CK(s.localDay == 20826 && s.on(20826) == 263 && s.on(20825) == 0 && s.on(20827) == 0 && s.on(-1) == 0); s.localDay = -1; CK(s.on(-1) == 0); }
  title("party: a sip here that reaches the shared goal, for 4 seconds; a number from the app never starts one");
  struct Day { Party p; uint32_t here = 0, others = 0; uint16_t goal = 16; ms_t now = 0; int run(ms_t len) { int on = 0; for (ms_t e = now + len; now < e; now += 10) on += p.tick(here, others, goal, now) ? 10 : 0; return on; } void sip() { here++; p.sip(here, goal); } };
  { Day d; d.p.powerUp(0, 16); for (int i = 0; i < 15; i++) { d.sip(); CK(d.run(1000) == 0); } d.sip(); int len = d.run(10000); CK(len >= 4000 && len <= 4020); d.sip(); CK(d.run(10000) == 0); d.p.newDay(); d.here = 0; CK(d.run(1000) == 0); }
  { Day d; d.p.powerUp(0, 16); for (int i = 0; i < 5; i++) d.sip(); d.run(100); d.others = 10; CK(d.run(5000) == 0); d.sip(); CK(d.run(9000) > 0); }
  { Day d; d.p.powerUp(0, 16); for (int i = 0; i < 5; i++) d.sip(); d.run(100); d.others = 20; CK(d.run(5000) == 0); d.sip(); CK(d.run(5000) == 0); d.others = 9; CK(d.run(5000) == 0); d.sip(); CK(d.run(9000) > 0); }
  { Day d; d.p.powerUp(20, 16); d.here = 20; CK(d.run(9000) == 0); d.others = 5; CK(d.run(9000) == 0); } { Day d; d.p.powerUp(10, 16); d.here = 10; d.run(10); d.goal = 8; CK(d.run(9000) > 0); }
  { Day d; d.p.powerUp(0, 1); d.goal = 1; d.sip(); d.run(1000); d.others = 3; CK(d.run(9000) >= 2900); }
  { Day d; d.p.powerUp(16, 16); d.here = 16; d.others = 30; d.run(100); d.p.newDay(); d.here = 0; d.others = 17; CK(d.run(9000) == 0); d.p.newDay(); d.here = 16; d.others = 0; CK(d.run(9000) > 0); }
  { Day d; d.p.powerUp(0, 2); d.goal = 2; d.sip(); d.sip(); d.run(1000); d.here--; CK(d.run(1000) == 0); d.sip(); CK(d.run(9000) >= 4000); }
}
static void showTests() {
  title("light: which one wins, for every combination");
  { int bad = 0; for (int b = 0; b < 128; b++) for (Rings r : {Rings::Nothing, Rings::Timer, Rings::Alarm}) { ShowIn i; i.test = b & 1; i.calibration = b & 2; i.pairing = b & 4; i.reminder = b & 8; i.timer = b & 16; i.away = b & 32; i.party = b & 64; i.ringing = r;
      const std::pair<bool, Show> order[] = {{i.test, Show::Test}, {i.calibration, Show::Calibration}, {i.pairing, Show::Pairing}, {r == Rings::Timer, Show::TimerRings}, {r == Rings::Alarm, Show::AlarmRings}, {i.reminder, Show::Reminder}, {i.timer, Show::Timer}, {i.away, Show::Dark}, {i.party, Show::Party}, {true, Show::Gauge}};
      Show want = Show::Dark; for (auto &o : order) if (o.first) { want = o.second; break; } bad += whatShows(i) != want; } CK(bad == 0); }
  title("light: the time left as an arc that only shrinks, clearly above the faint rest to the last second, at every colour and in every room");
  { HeatGuard g; g.reading(30, 0); g.begin(0); int grew = 0, faint = 0, over = 0, noBreath = 0; double least = 99; for (int hue = 0; hue < 256; hue += 5) for (float room : {0.f, .5f, 1.f}) { LightBudget b; auto leds16 = [&](float share, float pulse) { F f; timerArc(f, D, share, (uint8_t)hue, room); return coolDown(f, LED_TABLE, b, g, true, false, pulse, 0); };
      float last = 1e9f; for (int s = 1000; s >= 0; s--) { F f; timerArc(f, D, s / 1000.f, (uint8_t)hue, room); grew += f.sum() > last + 1e-3f; last = f.sum(); }
      F r; arcOnFaint(r, D, 0, (uint8_t)hue, room); LightBudget e; Out rest = coolDown(r, LED_TABLE, e, g, true, false, 1, 0); int first = D.pos[0];
      for (float s : {1.f, .5f, .01f, .0001f, 0.f}) { Out o = leds16(s, 1), low = leds16(s, 0); over += o.milliamps() > GLOW_MA; least = std::min(least, topOf(o.px[first]) / (double)topOf(rest.px[first])); for (auto &p : o.px) faint += topOf(p) < MIN_MAIN; noBreath += topOf(o.px[first]) < topOf(low.px[first]) * 1.7; } }
    printf("   the first LED is at least %.1f times as strong as the faint rest\n", least); CK(grew == 0); CK(faint == 0 && over == 0); CK(least >= 2 && noBreath == 0); }
  { F a, b; arcOnFaint(a, D, .3f, 140, 1); b.fill(light(mixOf(140, 230), levelFor(L_GAUGE_REST, 1))); D.arc(b, .3f, mixOf(140, 230), levelFor(L_GAUGE, 1)); CK(!memcmp(&a, &b, sizeof a)); }
  title("light: the last 10 seconds breathe once a second, start and end at full light, and never before");
  { Ringer r; Timer t; t.command({1, 0, 0, 0, 25}, r, 0); int peaks = 0; float prev = 1, prev2 = 1; CK(!lastSeconds(t, 14999) && lastSeconds(t, 15000)); CK(lastPulse(t, 15000) > .999f && lastPulse(t, 24999) > .999f && lastPulse(t, 15500) < .001f);
    for (ms_t n = 15000; n <= 25000; n += 10) { float p = lastPulse(t, n); CK(p >= 0 && p <= 1 && std::fabs(p - prev) < .04f); peaks += prev < prev2 && prev <= p && prev < .01f; prev2 = prev; prev = p; } CK(peaks == 10); t.command({2, 0, 0, 0, 0}, r, 20000); CK(!lastSeconds(t, 20000)); CK(std::fabs(shareOf(t, 99999) - .2f) < 1e-6f); }
  title("heat: timers that ring to the end, for 10 hours: every current limit holds, and at a normal length the light never fails");
  for (int cycle : {2400, 16800}) {
    HeatGuard g; g.reading(30, 0); g.begin(0); LightBudget b; const int n = 360000, arc = cycle - 1800; std::vector<double> sum(n + 1, 0); double top = 0, weakest = 999, loud = 999; int over = 0, worst = 0, load = 0; float ringTop = 0;
    for (int i = 0; i < n; i++) { ms_t now = i * 100LL; const int k = i % cycle; const bool rings = k >= arc, sounds = rings && (k - arc) % 200 < 16; F f; if (rings) f.fill(light(mixOf(43, 230), levelFor(L_REMINDER, 1))); else timerArc(f, D, 1 - k / (float)arc, 43, 1);
      Out o = coolDown(f, LED_TABLE, b, g, !rings, sounds, rings ? .5f - .5f * std::cos(now % 3142 * .002f) : 1, now); double m = o.sum() > 0 ? o.milliamps() : 0; b.add(m, m > 0 ? o.brightestMa() : 0, now); load += sounds && m > LIMIT_MA_LOAD;
      if (!rings) weakest = std::min(weakest, (double)topOf(o.px[D.pos[0]])); else ringTop = std::max(ringTop, (float)m); if (k == cycle - 1) { loud = std::min(loud, (double)ringTop); ringTop = 0; }
      sum[i + 1] = sum[i] + m; top = std::max(top, m); over = m > LIMIT_MA_LONG + .01 ? over + 1 : 0; worst = std::max(worst, over); }
    double w30 = 0, w120 = 0; for (int i = 18000; i <= n; i++) w30 = std::max(w30, (sum[i] - sum[i - 18000]) / 18000); for (int i = 72000; i <= n; i++) w120 = std::max(w120, (sum[i] - sum[i - 72000]) / 72000);
    printf("   timer of %2d min: peak %.0f mA, 30 min %.0f mA, 2 h %.1f mA; weakest arc LED at %.0f, weakest ringing reaches %.0f mA\n", arc / 600, top, w30, w120, weakest, loud);
    CK(top <= LIMIT_MA + .01 && worst <= 1200 && load == 0 && w30 <= LIMIT_MA_LONG + .01 && w120 <= LIMIT_MA_DAY + .01); if (cycle > 10000) CK(weakest >= 8 && loud > 60); }
}
static void fuzzTests() {
  title("2 million random passes (button, bottle, clients, app, waiting): timer, ringing, reminders and away never contradict each other");
  std::mt19937 r(21); Whole w; w.presence = {1, 2}; int bad = 0, rang = 0, silenced = 0, seen[4] = {}, aways[5] = {}; char was = 'I'; ms_t ringFrom = 0; uint32_t lastLeft = 0;
  for (int i = 0; i < 2000000; i++) {
    w.now += r() % 40 == 0 ? r() % 90000 : r() % 200; const size_t acts = w.acts.size(); const Away why = w.place.why; const bool clientWas = w.clients > 0; const char before = w.phase(); const bool remWas = w.rem.on; bool told = false;
    if (r() % 50 == 0) w.pressed = !w.pressed; if (r() % 70 == 0) w.on = !w.on; if (r() % 200 == 0 && w.clients < 3) w.join(); else if (r() % 200 == 0 && w.clients) w.leave();
    if (r() % 90 == 0) { w.write(r() % 7, r() % 4 ? r() % 200 : r() % 90000, (uint8_t)r(), (uint8_t)r()); told = true; } if (r() % 2000 == 0) { w.control(5 + r() % 4); told = true; } if (r() % 9000 == 0) w.ring.start(Rings::Alarm, (uint8_t)r(), w.now);
    if (r() % 5000 == 0) w.presence = {(uint8_t)(r() % 2), (uint8_t)(1 + r() % 3)};
    w.pass(); char p = w.phase(); seen[(int)w.timer.phase]++; aways[(int)w.place.why]++; TimerState s = w.timer.state(w.now);
    bad += s.remainingMs > s.totalMs || s.totalMs > 86400000 || (s.state == 0) != (s.totalMs == 0) || (p == 'I' && (s.flags || s.hue || s.remainingMs)) || (p == 'P' && !s.remainingMs);
    bad += (p == 'B') != (w.ring.who == Rings::Timer);
    if (p == 'B' && was != 'B') { rang++; ringFrom = w.now; } if (p == 'B') bad += w.now - ringFrom >= RING_MS;
    bad += p == 'R' && before == 'R' && !told && s.remainingMs > lastLeft; lastLeft = s.remainingMs;
    bad += w.timer.holds() && w.rem.on && !remWas && !told; bad += w.place.away() && w.rem.on; bad += (w.applied & B) && (w.applied & M);
    if (w.acts.size() > acts && w.acts.back() == 's') { silenced++; bad += w.ring.on() || (w.place.why != why && !(w.clients && !clientWas) && !told && w.place.why != Away::Presence && w.place.why != Away::No); }
    bad += w.place.why == Away::Presence && why != Away::Presence && (w.clients > 0 || p != 'I' || w.ring.on()); bad += w.place.why == Away::Presence && w.clients > 0;
    was = p;
  }
  printf("   timers rang %d times, %d taps silenced something, passes idle/running/paused/ringing %d/%d/%d/%d, away by presence %d, until back %d; wrong %d\n", rang, silenced, seen[0], seen[1], seen[2], seen[3], aways[4], aways[3], bad);
  CK(bad == 0 && rang > 500 && silenced > 100 && seen[0] > 1000 && seen[1] > 1000 && seen[2] > 1000 && seen[3] > 1000 && aways[4] > 1000 && aways[3] > 1000);
}

int main() {
  bottleTests(); reminderTests(); buttonTests(); dataTests(); lightTests(); reviewTests(); clockTests(); heatTests(); timerTests(); placeTests(); shareTests(); showTests(); fuzzTests();
  printf("%d checks, %d failed\n", checks, failed);
  return failed ? 1 : 0;
}

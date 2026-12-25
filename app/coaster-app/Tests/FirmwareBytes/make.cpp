#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <initializer_list>
#include <random>
#include <string>
#include <vector>
#include "packets.h"
#include "light.h"
#include "bottle.h"
#include "controls.h"
#include "net_packets.h"
#include "plan.h"
#include "timer.h"
#include "../board_layout.h"

using Bytes = std::vector<uint8_t>;
void list(const char *name, const Bytes &v) {
  printf("    static let %s: [UInt8] = [", name);
  for (size_t i = 0; i < v.size(); i++) printf("%s0x%02X", i ? ", " : "", v[i]);
  printf("]\n");
}
template <class T> Bytes raw(const T &v, size_t n = sizeof(T)) { return Bytes((const uint8_t *)&v, (const uint8_t *)&v + n); }
template <class T> void bytes(const char *name, const T &v) { list(name, raw(v)); }

std::string hex(const Bytes &b) { std::string s; char t[3]; for (uint8_t c : b) { snprintf(t, sizeof t, "%02x", c); s += t; } return s; }
using Take = std::function<bool(const Bytes &in, Bytes &out)>;
void writes(const char *name, const char *what, std::initializer_list<Bytes> good, int changed, uint8_t mask, Take take) {
  std::mt19937 r(7); int ok = 0, no = 0; std::vector<Bytes> all(good);
  for (auto &g : good) for (int i = 0; i < changed; i++) {
    Bytes b = g; const int how = r() % 10;
    if (how == 0 && !b.empty()) b.pop_back(); else if (how == 1) b.push_back((uint8_t)r() & mask); else for (int k = r() % 2; k >= 0; k--) if (!b.empty()) b[r() % (r() % 3 ? b.size() : b.size() < 9 ? b.size() : 9)] = (uint8_t)(r() % 2 ? r() % 8 : r()) & mask;
    all.push_back(b);
  }
  printf("    /// %s\n    static let %s: [String] = [\n", what, name);
  for (auto &b : all) { Bytes out; const bool t = take(b, out); (t ? ok : no)++; printf("        \"%s>%s\",\n", hex(b).c_str(), t ? hex(out).c_str() : "-"); }
  puts("    ]");
  if (!ok || !no) { fprintf(stderr, "%s shows only one side\n", name); exit(1); }
}
Bytes text(const char *s) { return Bytes(s, s + strlen(s)); }
Bytes operator+(Bytes a, const Bytes &b) { a.insert(a.end(), b.begin(), b.end()); return a; }
Bytes field(const Bytes &b) { return Bytes{(uint8_t)b.size()} + b; }

LightPlan examplePlan() {
  LightPlan p; p.flags = 1; p.count = 2; p.pattern = PAT_ORBIT; p.hue = 18; p.sat = 240; p.aflags = 1;
  p.p[0] = {480, 0x1F, 1, {FX_PROGRESS, 140, 230, 100, 28, 1}}; p.p[1] = {1320, 127, 0, {FX_EMBER, 12, 250, 15, 12, 0}}; return p;
}
LightPlan callsPlan() {
  LightPlan p; p.flags = 1; p.count = 4; const Look l{FX_STEADY, 28, 160, 70, 28, 1};
  p.p[0] = {540, 0x1F, PF_REMIND | PF_NO_CHIRP, l}; p.p[1] = {780, 127, PF_REMIND | PF_NO_VIBRATION, l}; p.p[2] = {1200, 127, PF_REMIND | PF_NO_CHIRP | PF_NO_VIBRATION, l}; p.p[3] = {1380, 127, PF_NO_CHIRP | PF_NO_VIBRATION, l}; return p;
}
LightPlan longestPlan() {
  LightPlan p; p.flags = 1; p.count = PLAN_PERIODS; for (int i = 0; i < PLAN_PERIODS; i++) p.p[i] = {(uint16_t)(i * 120), 127, (uint8_t)(i % 2), {(uint8_t)(FX_COUNT - PLAN_PERIODS + i), (uint8_t)(i * 20), 230, (uint8_t)(100 - i * 8), (uint8_t)(i * 21), (uint8_t)(i % 3)}}; return p;
}
AlarmList exampleAlarms() {
  AlarmList l; l.count = 2; l.a[0] = {3, AL_ON | AL_BUZZ | AL_LIFT, 420, 0x1F, 28, 230, PAT_RIPPLE}; l.a[1] = {9, AL_VIBRATE | AL_ONCE | AL_PERIOD_COLOUR, 1439, 0, 200, 100, PAT_FLASH}; return l;
}
std::vector<LightNow> morning() {
  std::vector<LightNow> out; LightBrain b; LightIn in; in.now = 5000; in.progress = 0.25f; in.lux = 300; in.reminderIn = 1800000; auto run = [&](int ms) { for (int i = 0; i < ms; i += 20) { in.now += 20; if (in.localMs >= 0) in.localMs += 20; if (in.reminderIn > 0) in.reminderIn -= 20; b.tick(in); } out.push_back(b.pkt); };
  run(3000);
  const LightPlan p = examplePlan(); b.setPlan((const uint8_t *)&p, p.size()); const AlarmList a = exampleAlarms(); b.setAlarms((const uint8_t *)&a, a.size());
  in.localMs = 20819 * 86400000LL + 419 * 60000LL; run(2000);
  in.ringing = RINGS_ALARM; in.localMs += 60000; run(600);
  in.ringing = RINGS_NOTHING; run(100);
  in.timer = TM_RUNNING; in.timerHue = 200; in.timerTotal = 300000; in.timerLeft = 150000; run(2000); in.timer = TM_PAUSED; run(1500); in.timer = TM_IDLE;
  in.reminding = true; in.reminderIn = -1; run(2000); in.reminding = false; in.reminderIn = 3600000;
  { const uint8_t live[7] = {1, FX_DRIFT, 60, 200, 80, 90, 2}; b.setLight(live, 7, in.now); } run(300);
  in.party = true; run(12000); in.party = false; run(400); in.pairing = true; run(2000); in.pairing = false; in.away = true; in.heat = 0.5f; in.lux = 0; run(3000);
  return out;
}
const Look LAMP{FX_BREATHE, 60, 200, 80, 60, 2}, OTHER_LAMP{FX_BREATHE, 90, 200, 80, 90, 2};
std::vector<LightNow> lampMoments() {
  std::vector<LightNow> out; LightBrain b; LightIn in; in.now = 5000; in.progress = 0.25f; in.lux = 300; in.reminderIn = 1800000; auto run = [&](int ms) { for (int i = 0; i < ms; i += 20) { in.now += 20; if (in.reminderIn > 0) in.reminderIn -= 20; b.tick(in); } out.push_back(b.pkt); };
  auto light = [&](uint8_t mode, Look l) { const Bytes w = Bytes{mode} + raw(l); if (!b.setLight(w.data(), w.size(), in.now)) { fprintf(stderr, "lamp write refused\n"); exit(1); } };
  run(3000); light(4, LAMP); run(100); run(2000);
  { const Press p{PRESS_VERSION, PRESS_OFF, 0, 0, OTHER_LAMP}; b.setPress((const uint8_t *)&p, sizeof p); } run(40); run(2000);
  in.timer = TM_RUNNING; in.timerHue = 200; in.timerTotal = 300000; in.timerLeft = 150000; in.reminding = in.party = true; run(2000);
  in.reminding = in.party = false; in.timer = TM_IDLE; in.ringing = RINGS_TIMER; run(600); in.ringing = RINGS_NOTHING; run(1500);
  light(1, {FX_STEADY, 1, 200, 80, 1, 0}); run(1000); run(12000); light(0, {}); run(2000);
  return out;
}
int main() {
  puts("// Made by Tests/FirmwareBytes/make.sh from the headers in coaster-hw-revE/firmware/src/core. Do not edit.\n\nenum FirmwareBytes {");
  bytes("settingsDefault", Settings{});
  Settings s; s.intervalMin = 45; s.goalSips = 12; s.minLiftMs = 3000; s.maxLiftMs = 600000; s.hue = 200; s.escalate = 5;
  s.quietStart = 21; s.quietEnd = 8; s.tzOffsetMin = -330; s.psEmpty = 310; s.psBottle = 2680;
  bytes("settings", s);
  Settings own; own.psEmpty = 500; own.psBottle = 3000;
  bytes("settingsAccepted", acceptSettings(s, own));
  bytes("settingsEcho", echoSettings(acceptSettings(s, own), s));
  bytes("status", Status{7, 16, 1, 2, 1, 1, 2680, 180, 3600, 1800000000u, 256});
  bytes("logEntry", LogEntry{1800000123u, 5000, 1});
  bytes("numberedEntry", LogEntry2{70000, {1800000123u, 5000, 1}});
  bytes("numberedEnd", LogEntry2{70001, {0, 0, 0xFFFF}});
  printf("    static let minSpan = %d\n", MIN_SPAN);
  printf("    static let ledDegrees: [Double] = [");
  const Ring<NUM_LEDS> ring(LED_TABLE);
  for (int k = 0; k < NUM_LEDS; k++) printf("%s%g", k ? ", " : "", LED_TABLE[ring.pos[k]].cwDeg);
  puts("]");
  puts("    /// the part of each light, clockwise from the button, that the drink gauge covers at 0/32, 1/32 ... 32/32 of the goal\n    static let gaugeShares: [[Double]] = [");
  for (int d = 0; d <= 32; d++) { printf("        ["); for (int k = 0; k < NUM_LEDS; k++) printf("%s%.4f", k ? ", " : "", ring.share(k, d / 32.0f * 360)); puts("],"); }
  puts("    ]");
  printf("    /// room light, then the levels of: reminder, gauge, gauge rest, goal reached\n    static let levels: [[Double]] = [");
  for (float lux : {0.f, 3.f, 20.f, 100.f, 300.f, 5000.f}) {
    float r = roomFactor(lux); printf("[%g", lux);
    for (Range x : {L_REMINDER, L_GAUGE, L_GAUGE_REST, L_PARTY}) printf(", %.4f", levelFor(x, r));
    printf("], ");
  }
  puts("]");

  { Timer t; Ringer g; t.command({1, TIMER_HOLD | RING_BUZZ | RING_VIBRATE, 140, 0, 1500}, g, 0); bytes("timerRunning", t.state(1000)); t.command({2, 0, 0, 0, 0}, g, 1438766); bytes("timerPaused", t.state(1500000));
    t.command({3, 0, 0, 0, 0}, g, 1500000); t.tick(g, 1561234); bytes("timerRinging", t.state(1561300)); t.command({4, 0, 0, 0, 0}, g, 1562000); bytes("timerIdle", t.state(1562000)); }
  bytes("timerStart", TimerCmd{1, TIMER_HOLD | RING_VIBRATE | RING_LIFT, 200, 0, 5400}); bytes("timerPause", TimerCmd{2, 0, 0, 0, 0}); bytes("timerResume", TimerCmd{3, 0, 0, 0, 0}); bytes("timerStop", TimerCmd{4, 0, 0, 0, 0}); bytes("timerAdd", TimerCmd{5, 0, 0, 0, 300});
  writes("timerWrites", "written to 0A while a timer of 100 s runs > what the timer reads right after, its hold and sound included", {raw(TimerCmd{1, 9, 77, 0, 60}), raw(TimerCmd{5, 0, 0, 0, 30})}, 40, 0xFF, [](const Bytes &in, Bytes &out) {
    if (in.size() != sizeof(TimerCmd)) return false;
    TimerCmd c; memcpy(&c, in.data(), sizeof c); if (c.op != 1 && c.op != 5) { if (c.op >= 2 && c.op <= 4) { out = in; return true; } return false; }
    Timer t; Ringer g; t.command({1, 0, 5, 0, 100}, g, 0); if (!t.command(c, g, 0)) return false;
    out = raw(t.state(0)); return true; });
  {
    printf("    /// 0A after `stop`, and whether anything still rings: over an alarm with a timer that runs, is paused, is up this moment; while the timer rings; when an alarm took its place\n    static let timerStops: [(state: [UInt8], rings: Bool)] = [\n");
    for (int k = 0; k < 5; k++) {
      Timer t; Ringer g; t.command({1, RING_BUZZ, 9, 0, 100}, g, 0); if (k == 1) t.command({2, 0, 0, 0, 0}, g, 1000);
      if (k < 3) g.start(Rings::Alarm, RING_BUZZ, 50000); else { t.tick(g, 100000); if (k == 4) g.start(Rings::Alarm, RING_BUZZ, 101000); }
      const ms_t at = k < 2 ? 60000 : 102000; t.command({4, 0, 0, 0, 0}, g, at); const Bytes b = raw(t.state(at));
      printf("        (["); for (size_t i = 0; i < b.size(); i++) printf("%s%d", i ? ", " : "", b[i]); printf("], %s),\n", g.on() ? "true" : "false");
    }
    puts("    ]"); }
  bytes("presence", Presence{1, 45}); bytes("presenceDefault", Presence{}); bytes("presenceTooLong", acceptPresence({1, 200})); bytes("presenceTooShort", acceptPresence({1, 0}));
  bytes("sharedDay", SharedDay{20811, 7});
  printf("    static let maxName = %d, maxTimerSeconds = %u, ringSeconds = %d, ringRepeatSeconds = %d, maxNetworkCommand = %d\n", (int)MAX_NAME, TIMER_MAX_S, (int)(RING_MS / 1000), (int)(RING_EVERY_MS / 1000), (int)NET_COMMAND_MAX);
  writes("nameWrites", "written to 0C", {text("Office"), text("K\xC3\xBC" "che"), text("\xF0\x9F\x8D\xB5 desk"), text("The one by the windo"), text("The one by the window"), text(""), text("a\nb"), text("\xC2\x85"), text("\xED\xA0\x80"), text("\xF4\x90\x80\x80"), text("\xC0\xAF")}, 12, 0xFF,
         [](const Bytes &in, Bytes &out) { out = in; return nameOk(in.data(), in.size()); });
  list("awayReasons", {(uint8_t)Away::No, (uint8_t)Away::Button, (uint8_t)Away::App, (uint8_t)Away::UntilBack, (uint8_t)Away::Presence});

  { uint8_t o[NET_PACKET_MAX]; auto state = [&](NetPhase s, int rssi, uint8_t f, const char *ssid) { size_t n = netStatePacket(o, s, rssi, f, ssid, strlen(ssid)); return Bytes(o, o + n); };
    list("networkOff", state(NetPhase::Off, 0, 0, "")); list("networkOnline", state(NetPhase::Online, -57, NET_WIFI_SAVED | NET_RELAY_SAVED, "Home")); list("networkWaits", state(NetPhase::Off, 0, NET_WAITS_BUTTON | NET_TOO_WARM, "Home"));
    list("networkPhases", {(uint8_t)NetPhase::Off, (uint8_t)NetPhase::Joining, (uint8_t)NetPhase::Reaching, (uint8_t)NetPhase::Online, (uint8_t)NetPhase::WrongPassword, (uint8_t)NetPhase::NotFound, (uint8_t)NetPhase::Refused, (uint8_t)NetPhase::Unreachable});
    FoundList f; auto found = [&](const char *name, int i) { size_t n = f.packet(i, o); list(name, Bytes(o, o + n)); }; found("networkNoneFound", 0);
    f.add("Guest", 5, -80, 0); f.add("Home", 4, -48, 1); f.add("Work", 4, -60, 3); f.add("Home", 4, -70, 1); found("networkFound0", 0); found("networkFound1", 1); found("networkFound2", 2); }
  { Bytes key(32); for (int i = 0; i < 32; i++) key[i] = (uint8_t)(i + 1);
    const Bytes relay = Bytes{3, 0xB3, 0x22} + field(text("relay.example.com")) + field(text("me")) + field(text("pw"));
    writes("networkWrites", "written to 0E, plain ASCII only: other text the app never sends", {{1}, {2, 4, 'H', 'o', 'm', 'e', 8, '1', '2', '3', '4', '5', '6', '7', '8'}, Bytes{2} + field(text("Guest")) + Bytes{0}, relay + key, {4}, {5, 1}, relay + Bytes(32, 0), Bytes(241, 0)}, 24, 0x7F,
           [](const Bytes &in, Bytes &out) { NetCommand c; if (!parseNetCommand(in.data(), in.size(), c)) return false; out = in; return true; }); }

  const LightPlan plan = examplePlan(), longest = longestPlan(), calls = callsPlan(), plain = LightBrain().plan; const AlarmList alarms = exampleAlarms();
  list("lightPlan", raw(plan, plan.size())); list("lightPlanLongest", raw(longest, longest.size())); list("lightPlanCalls", raw(calls, calls.size())); list("lightPlanDefault", raw(plain, plain.size())); list("alarms", raw(alarms, alarms.size())); list("alarmsNone", raw(AlarmList{}, 2));
  writes("lightPlanWrites", "written to 0F", {raw(plan, plan.size()), raw(plain, plain.size()), raw(longest, longest.size()), raw(calls, calls.size())}, 60, 0xFF, [](const Bytes &in, Bytes &out) { LightPlan p; if (!acceptPlan(in.data(), in.size(), p)) return false; out = raw(p, p.size()); return true; });
  writes("alarmWrites", "written to 10", {raw(alarms, alarms.size()), {1, 0}}, 60, 0xFF, [](const Bytes &in, Bytes &out) { AlarmList l; if (!acceptAlarms(in.data(), in.size(), l)) return false; out = raw(l, l.size()); return true; });
  writes("lightWrites", "written to 11 > the look and how it is held (0 = the plan, whatever look came with it)", {{0, 0, 0, 0, 0, 0, 0}, {1, FX_STEADY, 20, 200, 80, 20, 1}, {2, FX_BREATHE, 20, 200, 80, 20, 2}, {3, FX_DRIFT, 90, 200, 100, 20, 0}, {4, FX_WAVE, 90, 200, 100, 20, 0}, {4, 0, 0, 0, 0, 0, 0}}, 30, 0xFF, [](const Bytes &in, Bytes &out) {
    LightBrain b; LightIn i; i.now = 5000; b.tick(i); if (!b.setLight(in.data(), in.size(), i.now)) return false;
    const bool kept = in[0] == 4 && in[1] == FX_DARK; const Bytes look = kept ? raw(Press{}.lamp) : Bytes(in.begin() + 1, in.end());
    out = in[0] ? in : Bytes(7, 0); if (kept) { out = Bytes(7, 0); out[0] = 4; } i.now += 5000; b.tick(i); if (b.lampOn() != (in[0] == 4) || (in[0] && (b.pkt.source != SRC_LIVE || memcmp(&b.pkt.look, look.data(), 5)))) { fprintf(stderr, "light write not shown\n"); exit(1); } return true; });
  const Press press{PRESS_VERSION, PRESS_OFF, 1, 0, LAMP}; bytes("press", press); bytes("pressDefault", Press{}); list("pressActions", {PRESS_LAMP, PRESS_OFF});
  bytes("pressSilent", Press{PRESS_VERSION, PRESS_OFF, 0, PRESS_SILENT, LAMP}); bytes("pressStrengths", Press{PRESS_VERSION, PRESS_OFF, 0, 0, LAMP, 30, 0, 45});
  writes("pressWrites", "written to 12 while the lamp is on > what 12 reads afterwards", {raw(press), raw(Press{}), raw(Press{PRESS_VERSION, PRESS_LAMP, 0, PRESS_SILENT, OTHER_LAMP}), raw(Press{PRESS_VERSION, PRESS_OFF, 0, 0, LAMP, 30, 0, BRIGHTNESS_MIN}), raw(Press{PRESS_VERSION, PRESS_OFF, 0, 0, LAMP, 0, 101, 100}), raw(Press{PRESS_VERSION, PRESS_OFF, 0, 0, LAMP, 0, 0, BRIGHTNESS_MIN - 1}), {1, PRESS_OFF, 0, 0, FX_STEADY, 20, 125, 100, 0, 0}}, 60, 0xFF, [](const Bytes &in, Bytes &out) { Press p; p.lampOn = 1; if (!acceptPress(in.data(), in.size(), p)) return false; out = raw(p); return true; });
  LightNow n; n.ms = 4000000001u; n.source = SRC_ALARM_RINGS; n.period = 1; n.look = {FX_BREATHE, 28, 230, 100, 28, 1}; n.before = {FX_EMBER, 12, 250, 15, 12, 0}; n.changedAt = 3999999000u; n.via = PAT_RIPPLE; n.alarmId = 3; n.share = 65535;
  n.nextIn = 1800000; n.nextSpan = 3600000; n.nextKind = NEXT_REMINDER; n.nextHue = 140; n.nextSat = 231; n.room = 180; n.heat = 254; n.shareBefore = 128; bytes("lightNow", n);
  printf("    /// from the firmware's light engine: gauge, plan, alarm, after it, timer, paused, reminder, preview, party, after it, pairing, away\n    static let lightNowMoments: [[UInt8]] = [\n");
  for (const LightNow &m : morning()) { printf("        ["); for (size_t i = 0; i < sizeof m; i++) printf("%s%d", i ? ", " : "", ((const uint8_t *)&m)[i]); puts("],"); }
  puts("    ]");
  printf("    /// lamp mode: gauge, flowing in, on, another lamp blending in, on, over a timer, a reminder and a party, timer rings, after it, preview, after it, ended\n    static let lampMoments: [[UInt8]] = [\n");
  for (const LightNow &m : lampMoments()) { printf("        ["); for (size_t i = 0; i < sizeof m; i++) printf("%s%d", i ? ", " : "", ((const uint8_t *)&m)[i]); puts("],"); }
  puts("    ]");
  list("lightSources", {SRC_DARK, SRC_PLAN, SRC_GAUGE, SRC_TIMER, SRC_TIMER_RINGS, SRC_ALARM_RINGS, SRC_REMINDER, SRC_PARTY, SRC_PAIRING, SRC_CALIBRATION, SRC_LIVE, SRC_TEST});
  list("lightEffects", {FX_DARK, FX_STEADY, FX_BREATHE, FX_PROGRESS, FX_COUNTDOWN, FX_DRIFT, FX_EMBER, FX_WAVE, FX_COMET, FX_STARS, FX_RAINBOW, FX_AURORA, FX_FIRE, FX_OCEAN, FX_LAVA, FX_RAIN, FX_STORM}); list("alertPatterns", {PAT_BREATHE, PAT_FLASH, PAT_ORBIT, PAT_RIPPLE}); list("nextKinds", {NEXT_REMINDER, NEXT_ALARM, NEXT_TIMER});

  { Bytes c, x; for (int op = 0; op < 256; op++) { const uint8_t b = (uint8_t)op; if (relayBody('c', 0x05, &b, 1) == Verdict::Accept) c.push_back(b); if (relayBody('x', 0x05, &b, 1) == Verdict::Accept) x.push_back(b); }
    list("relayOrdersThatWait", c); list("relayOrdersNowOrNever", x); }
  { Counters k; k.last[relayIndex(0x0a)] = 1798761600123; k.last[relayIndex(0x0f)] = 5; uint8_t o[STATE_MAX], l[LOG_MAX];
    size_t m = stateText(o, 1798761600500, (uint8_t)Away::Presence, 2, -57, k, [&](uint8_t cc, uint8_t *to, size_t room) -> size_t {
      Bytes b; switch (cc) { case 0x01: b = raw(s); break; case 0x02: b = raw(Status{7, 16, 1, 2, 1, 1, 2680, 180, 3600, 1800000000u, 256}); break; case 0x0a: b = raw(TimerState{2, 7, 140, 0, 1500000, 61234}); break; case 0x0b: b = raw(Presence{1, 45}); break;
        case 0x0c: b = text("Office"); break; case 0x0f: b = raw(plan, plan.size()); break; case 0x10: b = raw(alarms, alarms.size()); break; case 0x11: b = raw(n); break; case 0x12: b = raw(press); break; }
      if (b.size() > room) return 0; memcpy(to, b.data(), b.size()); return b.size(); });
    list("relayState", Bytes(o, o + m)); list("relayStateCodes", Bytes(STATE_CC, STATE_CC + sizeof STATE_CC));
    m = stateText(o, 61000, 0, 0, 0, Counters{}, [](uint8_t, uint8_t *, size_t) { return (size_t)0; }); list("relayStateEmpty", Bytes(o, o + m));
    const LogEntry2 e[2] = {{70000, {1800000123u, 5000, 1}}, {70001, {0, 0, 0xFFFF}}}; m = logText(l, 1798761600500, (const uint8_t *)e, 2); list("relayLog", Bytes(l, l + m)); }
  puts("}");
}

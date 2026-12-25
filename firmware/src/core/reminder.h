#pragma once
#include "clock.h"

struct Reminder {
  bool on = false;
  ms_t base = 0, quietFrom = -1, t0 = 0;
  void start(ms_t now) { if (!on) { on = true; t0 = now; } }
  void drink(ms_t now) { on = false; base = now; quietFrom = -1; }
  void dismiss(ms_t now) { on = false; quietFrom = now; }
  void drop() { on = false; }
  ms_t snoozeUntil(uint32_t intervalMin) const { return quietFrom < 0 ? 0 : quietFrom + intervalMin * 60000LL; }
  bool due(ms_t now, uint32_t intervalMin) const { return !on && now - base >= intervalMin * 60000LL && now >= snoozeUntil(intervalMin); }
  uint32_t clockS(ms_t now) const { ms_t b = quietFrom > base ? quietFrom : base; return now > b ? (uint32_t)((now - b) / 1000) : 0; }
};

struct GateIn {
  ms_t now;
  uint32_t intervalMin;
  bool away, held, lifted;
};
struct ReminderGate {
  void setPeriod(bool wanted, Reminder &r, ms_t now) { if (wanted && !period) r.drink(now); period = wanted; }
  bool tick(Reminder &r, const GateIn &in) {
    bool may = period && !in.held, closes = open && !may; open = may;
    if (r.on) { if (!in.away && !closes) return false; r.drop(); return true; }
    if (in.away || !may || in.lifted || !r.due(in.now, in.intervalMin)) return false;
    r.start(in.now); return true;
  }
 private:
  bool period = true, open = true;
};

enum class Sound : uint8_t { None, Chirp1, Chirp2, Vibe, Ring };
struct AlertIn {
  ms_t now;
  uint8_t escalate;
  bool quiet;
};
struct AlertOut { Sound play = Sound::None; bool buzzer = false, motor = false, stopSound = false, gaveUp = false, still = false; };

struct Alerts {
  AlertOut tick(const AlertIn &in, Reminder &r) {
    AlertOut o;
    if (in.quiet && !wasQuiet) o.stopSound = true;
    wasQuiet = in.quiet;
    if (!r.on) { if (remOn) o.stopSound = true; remOn = false; return o; }
    if (!remOn || r.t0 != remT0) { remOn = true; remT0 = r.t0; step = 0; }
    ms_t s = in.now - r.t0;
    if (s >= 30 * 60000LL) { r.dismiss(in.now); remOn = false; o.stopSound = o.gaveUp = true; return o; }
    bool buzz = (in.escalate & 2) && !in.quiet, vib = (in.escalate & 4) && !in.quiet;
    if (step == 0 && s >= 60000) { step = 1; say(o, Sound::Chirp2, buzz, false); }
    else if (step == 1 && s >= 120000) { step = 2; say(o, Sound::Vibe, false, vib); }
    else if (step >= 2 && s >= (step - 1) * 300000LL) { step++; say(o, Sound::Chirp1, buzz, false); }
    return o;
  }
 private:
  int step = 0;
  bool remOn = false, wasQuiet = false;
  ms_t remT0 = -1;
  static void say(AlertOut &o, Sound s, bool buzzer, bool motor) { if (buzzer || motor) { o.play = s; o.buzzer = buzzer; o.motor = motor; } }
};

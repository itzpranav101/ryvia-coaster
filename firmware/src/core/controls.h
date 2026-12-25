#pragma once
#include "packets.h"
#include "reminder.h"

enum class Act : uint8_t { None, PairingOn, PairingOff, Recalibrate, ReminderDismissed, ToggleMode, RingSilenced, Permission };

struct Claims {
  bool ringing = false;
  ms_t askedAt = -1;
};

struct Controls {
  Act tick(bool pressed, ms_t now, Reminder &r, bool pairing, Claims c = {}) {
    if (pressed != raw) { raw = pressed; tRaw = now; }
    if (raw != stable && now - tRaw >= 15) {
      stable = raw;
      if (stable) { down = tRaw; stage = 0; return Act::None; }
      if (stage) return Act::None;
      if (c.ringing) return Act::RingSilenced;
      if (c.askedAt >= 0 && down >= c.askedAt) return Act::Permission;
      if (r.on) { r.dismiss(now); return Act::ReminderDismissed; }
      return pairing ? Act::PairingOff : Act::ToggleMode;
    }
    if (!stable) return Act::None;
    ms_t h = now - down;
    if (stage == 0 && h >= 3000) { stage = 1; return Act::PairingOn; }
    if (stage == 1 && h >= 10000) { stage = 2; return Act::Recalibrate; }
    return Act::None;
  }
 private:
  bool raw = false, stable = false;
  uint8_t stage = 0;
  ms_t tRaw = 0, down = 0;
};

enum class Tap : uint8_t { LampEnds, BackToDesk, LampStarts, GoAway };
inline Tap tapMeans(bool lampOn, bool away, bool offChosen) { return lampOn ? Tap::LampEnds : away ? Tap::BackToDesk : offChosen ? Tap::GoAway : Tap::LampStarts; }

enum class Away : uint8_t { No, Button, App, UntilBack, Presence };

struct Place {
  Away why = Away::No;
  bool away() const { return why != Away::No; }
  void load(uint8_t stored) { why = stored <= (uint8_t)Away::Presence ? (Away)stored : Away::Button; }
  bool tap() { return away() ? comeBack() : set(Away::Button); }
  bool command(uint8_t op) {
    if (op == 6) return away() && comeBack();
    if (op == 7) return set(Away::App);
    if (op != 8) return false;
    parted = !linked; return set(Away::UntilBack);
  }
  bool link(bool connected, bool came, bool went, ms_t now) {
    linked = connected; if (went) parted = true;
    if (connected || came) { met = true; alone = now; }
    bool back = why == Away::Presence ? connected || came : why == Away::UntilBack && parted && came;
    return back && set(Away::No);
  }
  void touched(ms_t now) { alone = now; }
  bool tick(const Presence &p, bool busy, ms_t now) {
    if (away() || !p.enabled || !met || linked || busy || now - alone < p.minutes * 60000LL) return false;
    return set(Away::Presence);
  }
 private:
  bool linked = false, parted = true;
  bool met = false;
  ms_t alone = 0;
  bool comeBack() { met = false; return set(Away::No); }
  bool set(Away w) { bool c = w != why; why = w; return c; }
};

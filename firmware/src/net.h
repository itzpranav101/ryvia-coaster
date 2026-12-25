#pragma once
#include "core/net_packets.h"

namespace net {
struct Hooks {
  size_t (*read)(uint8_t cc, uint8_t *out, size_t room);
  void (*write)(uint8_t cc, const uint8_t *d, size_t n);
  void (*show)(const uint8_t *d, size_t n, bool keep);
  uint8_t (*awayReason)();
  uint8_t (*clients)();
  void (*clock)(int64_t unixMs);
};
void begin(const Hooks &h, ms_t notBefore);
void tick(ms_t now, float chipC, bool chipKnown, bool tooHot);
void command(const uint8_t *d, size_t n, ms_t now, uint16_t conn);
ms_t askedAt();
void button(ms_t now);
int asker();
void askerLeft();
void changed();
void made(uint8_t cc);
bool overtaken(uint8_t cc);
void appTime();
bool radioOn();
bool online();
bool sendLog(const uint8_t *entries, int count);
}

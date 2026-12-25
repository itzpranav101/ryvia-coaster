#pragma once
#include <stddef.h>
#include <string.h>
#include "heat.h"

constexpr float RADIO_PULSE_MA = 190, WIFI_PULSE_MA = 240, IR_LAMP_MA = 51;
constexpr float LIMIT_MA_WIFI = 80;
constexpr float LIMIT_MA_LOAD_WIFI = 45;
constexpr float WIFI_AWAKE_MA = 93, STUDY_CHIP_MA = 50;
constexpr float LIMIT_MA_LONG_WIFI = 70;
constexpr LedLimits WIFI_LIMITS{LIMIT_MA_WIFI, LIMIT_MA_LONG_WIFI, LIMIT_MA_LOAD_WIFI};
static_assert(LIMIT_MA_WIFI + WIFI_PULSE_MA <= LIMIT_MA + RADIO_PULSE_MA && LIMIT_MA_LOAD_WIFI + WIFI_PULSE_MA <= LIMIT_MA_LOAD + RADIO_PULSE_MA, "3.3 V supply");
static_assert(LIMIT_MA_LONG_WIFI + WIFI_AWAKE_MA <= LIMIT_MA_LONG + STUDY_CHIP_MA && LIMIT_MA_LONG_WIFI <= LIMIT_MA_WIFI, "heat");
static_assert(LIMIT_MA_LOAD_WIFI >= GLOW_MA, "the everyday glow must not dip when the buzzer starts");

constexpr int8_t WIFI_POWER_QUARTER_DBM = 44;
constexpr float WIFI_PAUSE_C = HEAT_DIM_C + 5;
constexpr ms_t WIFI_PAUSE_AFTER_MS = 60000;
constexpr ms_t NET_RETRY_MS = 5000, NET_RETRY_MAX_MS = 300000, NET_GOOD_MS = 60000, NET_JOIN_MS = 20000;
constexpr ms_t NET_BUTTON_MS = 60000;
constexpr ms_t STATE_EVERY_MS = 60000, STATE_GAP_MS = 1000, COUNTER_SAVE_MS = 60000;

inline void wipe(void *p, size_t n) { volatile uint8_t *v = (volatile uint8_t *)p; while (n--) *v++ = 0; }

struct Reader {
  const uint8_t *p; size_t left; bool ok = true;
  Reader(const uint8_t *d, size_t n) : p(d), left(n) {}
  const uint8_t *take(size_t n) { if (!ok || n > left) { ok = false; left = 0; return nullptr; } const uint8_t *r = p; p += n; left -= n; return r; }
  template <class T> T get() { T v = 0; if (const uint8_t *b = take(sizeof v)) memcpy(&v, b, sizeof v); return v; }
  uint16_t big16() { const uint8_t *b = take(2); return b ? (uint16_t)(b[0] << 8 | b[1]) : 0; }
  template <size_t N> uint8_t text(char (&out)[N], size_t lo, size_t hi) {
    size_t n = get<uint8_t>(); const uint8_t *b = n < lo || n > hi || n >= N ? nullptr : take(n);
    if (!b || memchr(b, 0, n)) { ok = false; return 0; }
    memcpy(out, b, n); out[n] = 0; return (uint8_t)n;
  }
};
struct Writer {
  uint8_t *p; size_t room, n = 0; bool ok = true;
  Writer(uint8_t *d, size_t r) : p(d), room(r) {}
  void bytes(const void *d, size_t k) { if (!ok || k > room - n) { ok = false; return; } if (k) memcpy(p + n, d, k); n += k; }
  template <class T> void put(T v) { bytes(&v, sizeof v); }
  void big16(size_t v) { put<uint8_t>((uint8_t)(v >> 8)); put<uint8_t>((uint8_t)v); }
  void text16(const void *d, size_t k) { big16(k); bytes(d, k); }
};

enum NetOp : uint8_t { NET_SCAN = 1, NET_WIFI, NET_RELAY, NET_FORGET, NET_SWITCH };
constexpr size_t NET_COMMAND_MAX = 240;
struct WifiDetails { char ssid[33] = {}, pass[64] = {}; uint8_t nSsid = 0, nPass = 0; };
struct RelayDetails { char host[65] = {}, user[41] = {}, pass[65] = {}; uint16_t port = 0; uint8_t nUser = 0, nPass = 0, key[32] = {}; };
struct NetCommand { uint8_t op = 0; bool on = false; WifiDetails wifi; RelayDetails relay; };
inline bool parseNetCommand(const uint8_t *d, size_t n, NetCommand &c) {
  if (n < 1 || n > NET_COMMAND_MAX) return false;
  Reader r(d, n); c.op = r.get<uint8_t>();
  switch (c.op) {
    case NET_SCAN: case NET_FORGET: break;
    case NET_SWITCH: { uint8_t v = r.get<uint8_t>(); if (v > 1) return false; c.on = v; break; }
    case NET_WIFI: c.wifi.nSsid = r.text(c.wifi.ssid, 1, 32); c.wifi.nPass = r.text(c.wifi.pass, 0, 63); if (c.wifi.nPass && c.wifi.nPass < 8) return false; break;
    case NET_RELAY: {
      RelayDetails &t = c.relay; t.port = r.get<uint16_t>(); uint8_t h = r.text(t.host, 1, 64); t.nUser = r.text(t.user, 0, 40); t.nPass = r.text(t.pass, 0, 64);
      if (const uint8_t *k = r.take(32)) memcpy(t.key, k, 32);
      for (int i = 0; i < h; i++) { char ch = t.host[i]; if (!((ch >= '0' && ch <= '9') || ((ch | 32) >= 'a' && (ch | 32) <= 'z') || ch == '.' || ch == '-' || ch == '_')) return false; }
      uint8_t any = 0; for (uint8_t b : t.key) any |= b;
      if (!t.port || !any) return false;
      break;
    }
    default: return false;
  }
  return r.ok && r.left == 0;
}

enum class NetPhase : uint8_t { Off, Joining, Reaching, Online, WrongPassword, NotFound, Refused, Unreachable };
enum NetFlag : uint8_t { NET_WIFI_SAVED = 1, NET_RELAY_SAVED = 2, NET_WAITS_BUTTON = 4, NET_TOO_WARM = 8 };
constexpr size_t NET_PACKET_MAX = 6 + 32;
inline size_t netStatePacket(uint8_t (&out)[NET_PACKET_MAX], NetPhase s, int rssi, uint8_t flags, const char *ssid, size_t n) {
  if (n > 32) n = 32;
  Writer w(out, sizeof out); w.put<uint8_t>(0); w.put(s); w.put((int8_t)(rssi < -127 ? -127 : rssi > 0 ? 0 : rssi)); w.put(flags); w.put((uint8_t)n); w.bytes(ssid, n); return w.n;
}
struct Found { int8_t rssi = 0; uint8_t flags = 0, n = 0; char ssid[32] = {}; };
struct FoundList {
  static constexpr int MAX = 12;
  Found f[MAX]; uint8_t count = 0;
  void add(const void *ssid, size_t n, int8_t rssi, uint8_t flags) {
    if (!n || n > 32) return;
    for (int i = 0; i < count; i++) if (f[i].n == n && !memcmp(f[i].ssid, ssid, n)) { if (rssi <= f[i].rssi) return; for (int k = i + 1; k < count; k++) f[k - 1] = f[k]; count--; break; }
    int at = count; while (at > 0 && f[at - 1].rssi < rssi) at--;
    if (at >= MAX) return;
    if (count < MAX) count++;
    for (int k = count - 1; k > at; k--) f[k] = f[k - 1];
    f[at] = Found{}; f[at].rssi = rssi; f[at].flags = flags; f[at].n = (uint8_t)n; memcpy(f[at].ssid, ssid, n);
  }
  size_t packet(int i, uint8_t (&out)[NET_PACKET_MAX]) const {
    Writer w(out, sizeof out); Found none; const Found &x = i < count ? f[i] : none;
    w.put<uint8_t>(1); w.put((uint8_t)i); w.put(count); w.put(x.rssi); w.put(x.flags); w.put(x.n); w.bytes(x.ssid, x.n); return w.n;
  }
};

struct NeedsButton {
  static constexpr int NOBODY = -1;
  static constexpr uint8_t flag(uint8_t op) { return (uint8_t)(1 << op); }
  uint8_t ask(uint8_t op, ms_t now, int from = 0) {
    tick(now);
    if (now < closedUntil) return 0;
    if (from != who) {
      const bool two = pending && who != NOBODY; pending = 0; sharedUntil = 0;
      if (two) { closedUntil = now + NET_BUTTON_MS; return 0; }
      who = from;
    }
    if (op != NET_FORGET && now < sharedUntil && sharedOp == op) { sharedUntil = 0; return flag(op); }
    sharedUntil = 0;
    pending = op == NET_FORGET ? flag(op) : (uint8_t)((pending & ~flag(NET_FORGET)) | flag(op));
    if (op != NET_FORGET) asked = now;
    until = now + NET_BUTTON_MS; return 0;
  }
  uint8_t press(ms_t now) {
    tick(now); uint8_t p = pending; pending = 0;
    if (p == flag(NET_WIFI) || p == flag(NET_RELAY)) { sharedOp = p == flag(NET_WIFI) ? NET_RELAY : NET_WIFI; sharedUntil = asked + NET_BUTTON_MS; }
    return p;
  }
  void tick(ms_t now) { if (pending && now >= until) pending = 0; }
  void left() { who = NOBODY; sharedUntil = 0; }
  int asker() const { return who; }
  bool waits(uint8_t op) const { return pending & flag(op); }
  bool waiting() const { return pending; }
  ms_t since() const { return pending ? until - NET_BUTTON_MS : -1; }
 private:
  uint8_t pending = 0, sharedOp = 0; int who = NOBODY; ms_t asked = 0, until = 0, sharedUntil = 0, closedUntil = 0;
};

struct HeatPause {
  bool tick(float c, bool known, bool tooHot, ms_t now) {
    if (known && c <= WIFI_PAUSE_C) since = -1; else if (since < 0) since = now;
    if (tooHot || (since >= 0 && now - since >= WIFI_PAUSE_AFTER_MS)) paused = true; else if (paused && known && c < HEAT_ON_C) paused = false;
    return paused;
  }
  bool paused = false;
 private:
  ms_t since = -1;
};
struct Backoff {
  bool due(ms_t now) const { return now >= at; }
  void failed(ms_t now) { at = now + wait; wait = wait * 2 > NET_RETRY_MAX_MS ? NET_RETRY_MAX_MS : wait * 2; }
  void good() { wait = NET_RETRY_MS; }
  void restart() { wait = NET_RETRY_MS; at = 0; }
 private:
  ms_t wait = NET_RETRY_MS, at = 0;
};

enum class JoinFail : uint8_t { WrongPassword, NotFound, Other };
inline JoinFail joinFail(uint8_t reason) {
  switch (reason) {
    case 14: case 15: case 202: case 204: return JoinFail::WrongPassword;
    case 210: case 211: return JoinFail::WrongPassword;
    case 201: case 212: return JoinFail::NotFound;
    default: return JoinFail::Other;
  }
}

enum class NetDo : uint8_t { Nothing, RadioOn, RadioOff, Join, LeaveWifi, Reach, LeaveRelay, Scan };
enum class Reached : uint8_t { Ok, Refused, Unreachable, Stopped };
struct NetFsm {
  bool on = false, haveWifi = false, haveRelay = false, paused = false, scan = false;
  bool link() const { return on && haveWifi && !paused; }
  bool wanted() const { return link() || (scan && !paused); }
  bool dark() const { return stage == Dark; }
  bool online() const { return stage == Online; }
  bool joinedWifi() const { return stage >= Joined; }
  NetPhase phase() const { return link() ? ph : NetPhase::Off; }
  void newWifi() { wifiNew = true; }
  void newRelay() { relayNew = true; }

  NetDo next(ms_t now) {
    if (stage == Online && now - since >= NET_GOOD_MS) relay.good();
    if (stage >= Joined && now - joinedAt >= NET_GOOD_MS) wifi.good();
    if (!wanted()) return stage == Dark ? NetDo::Nothing : NetDo::RadioOff;
    if (stage == Dark) return radio.due(now) ? NetDo::RadioOn : NetDo::Nothing;
    if (stage == Online && (relayNew || wifiNew || !link() || !haveRelay)) return NetDo::LeaveRelay;
    if (relayNew) { relayNew = false; relay.restart(); if (stage == Joined) ph = NetPhase::Reaching; }
    if (stage >= Joining && (wifiNew || !link())) return NetDo::LeaveWifi;
    if (wifiNew) { wifiNew = false; wifi.restart(); ph = NetPhase::Joining; }
    if (scan && stage != Joining) return NetDo::Scan;
    if (stage == Joining && now >= joinBy) { joinFailed(JoinFail::Other, now); return NetDo::LeaveWifi; }
    if (stage == Idle && wifi.due(now)) { stage = Joining; joinBy = now + NET_JOIN_MS; return NetDo::Join; }
    if (stage == Joined && haveRelay && relay.due(now)) return NetDo::Reach;
    return NetDo::Nothing;
  }
  void radioIsOn(bool ok, ms_t now) { if (ok) { stage = Idle; radio.restart(); } else radio.failed(now); }
  void radioIsOff() { stage = Dark; ph = NetPhase::Joining; wifi.restart(); relay.restart(); wifiNew = relayNew = false; }
  void leftWifi() { if (stage > Idle) stage = Idle; }
  void leftRelay() { if (stage == Online) stage = Joined; }
  void scanned() { scan = false; }
  void joined(ms_t now) { if (stage != Joining) return; stage = Joined; joinedAt = now; ph = NetPhase::Reaching; relay.restart(); }
  void joinFailed(JoinFail why, ms_t now) {
    if (stage < Joining) return;
    bool was = stage >= Joined; stage = Idle; wifi.failed(now);
    if (was) ph = NetPhase::Joining; else if (why != JoinFail::Other) ph = why == JoinFail::NotFound ? NetPhase::NotFound : NetPhase::WrongPassword;
  }
  void reached(Reached r, ms_t now) {
    if (stage != Joined || r == Reached::Stopped) return;
    if (r == Reached::Ok) { stage = Online; since = now; ph = NetPhase::Online; return; }
    relay.failed(now); ph = r == Reached::Refused ? NetPhase::Refused : NetPhase::Unreachable;
  }
  void lostRelay(ms_t now) { if (stage != Online) return; stage = Joined; ph = NetPhase::Reaching; relay.failed(now); }
 private:
  enum Stage : uint8_t { Dark, Idle, Joining, Joined, Online } stage = Dark;
  NetPhase ph = NetPhase::Joining;
  Backoff radio, wifi, relay; bool wifiNew = false, relayNew = false; ms_t joinBy = 0, joinedAt = 0, since = 0;
};

struct StatePacer {
  void changed() { dirty = true; }
  void online() { last = -1; }
  bool due(ms_t now) const { return last < 0 || now - last >= (dirty ? STATE_GAP_MS : STATE_EVERY_MS); }
  void sent(ms_t now) { last = now; dirty = false; }
 private:
  bool dirty = false; ms_t last = -1;
};

using HmacSha256 = bool (*)(const uint8_t *key, size_t nKey, const uint8_t *d, size_t n, uint8_t out[32]);
using GcmOpen = bool (*)(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad, size_t nAad, const uint8_t *textAndTag, size_t n, uint8_t *plain);
using GcmSeal = bool (*)(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad, size_t nAad, const uint8_t *plain, size_t n, uint8_t *textAndTag);
constexpr uint8_t SEAL_VERSION = 1;
constexpr size_t SEAL_MAX = 600, SEAL_HEAD = 13, SEAL_TAG = 16, SEAL_EXTRA = SEAL_HEAD + SEAL_TAG, TOPIC_MAX = 3 + 32 + 5;

inline bool hkdf(HmacSha256 mac, const uint8_t *key, size_t nKey, const char *salt, const char *info, uint8_t *out, size_t n) {
  uint8_t prk[32], in[33], full[32]; size_t k = strlen(info); if (n > 32 || k >= sizeof in) return false;
  memcpy(in, info, k); in[k] = 1;
  bool ok = mac((const uint8_t *)salt, strlen(salt), key, nKey, prk) && mac(prk, sizeof prk, in, k + 1, full);
  if (ok) memcpy(out, full, n);
  wipe(prk, sizeof prk); wipe(full, sizeof full); return ok;
}
struct RelayKeys {
  char t[33] = {}; uint8_t down[32] = {}, up[32] = {};
  bool derive(HmacSha256 mac, const uint8_t key[32]) {
    uint8_t b[16];
    if (!hkdf(mac, key, 32, "coaster-relay-v1", "topic", b, 16) || !hkdf(mac, key, 32, "coaster-relay-v1", "to-coaster", down, 32) || !hkdf(mac, key, 32, "coaster-relay-v1", "from-coaster", up, 32)) return false;
    for (int i = 0; i < 16; i++) { t[2 * i] = "0123456789abcdef"[b[i] >> 4]; t[2 * i + 1] = "0123456789abcdef"[b[i] & 15]; }
    return true;
  }
  size_t topic(char (&out)[TOPIC_MAX + 1], const char *end) const { size_t n = strlen(end); if (n > 5) n = 5; memcpy(out, "ck/", 3); memcpy(out + 3, t, 32); memcpy(out + 35, end, n); out[35 + n] = 0; return 35 + n; }
  bool parse(const char *s, size_t n, char &lane, uint8_t &cc) const {
    if (n != TOPIC_MAX || memcmp(s, "ck/", 3) || memcmp(s + 3, t, 32) || s[35] != '/' || (s[36] != 'c' && s[36] != 'x') || s[37] != '/') return false;
    int v = 0; for (int i = 38; i < 40; i++) { char c = s[i]; int d = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1; if (d < 0) return false; v = v * 16 + d; }
    lane = s[36]; cc = (uint8_t)v; return true;
  }
};
inline int openSealed(GcmOpen open, const uint8_t key[32], const char *topic, size_t nTopic, const uint8_t *d, size_t n, uint8_t *plain, size_t room) {
  if (n < SEAL_EXTRA || n > SEAL_MAX || d[0] != SEAL_VERSION || n - SEAL_EXTRA > room) return -1;
  return open(key, d + 1, (const uint8_t *)topic, nTopic, d + SEAL_HEAD, n - SEAL_HEAD, plain) ? (int)(n - SEAL_EXTRA) : -1;
}
inline size_t sealInto(GcmSeal seal, const uint8_t key[32], const uint8_t nonce[12], const char *topic, size_t nTopic, const uint8_t *plain, size_t n, uint8_t *out) {
  if (n + SEAL_EXTRA > SEAL_MAX) return 0;
  out[0] = SEAL_VERSION; memcpy(out + 1, nonce, 12);
  return seal(key, nonce, (const uint8_t *)topic, nTopic, plain, n, out + SEAL_HEAD) ? n + SEAL_EXTRA : 0;
}

constexpr uint8_t RELAY_CC[] = {0x01, 0x05, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0f, 0x10, 0x11, 0x12};
constexpr int RELAY_CCS = sizeof RELAY_CC;
constexpr size_t RELAY_PERIODS = 12, RELAY_BODY_MAX = 8 + RELAY_PERIODS * 10, RELAY_PLAIN_MAX = 12 + RELAY_BODY_MAX;
inline int relayIndex(uint8_t cc) { for (int i = 0; i < RELAY_CCS; i++) if (RELAY_CC[i] == cc) return i; return -1; }

struct Counters {
  static constexpr uint8_t VERSION = 1;
  static constexpr uint64_t MARGIN_MS = 3000;
  uint8_t version = VERSION, spare = 0; char tag[14] = {}; uint64_t last[RELAY_CCS] = {};
  void use(const RelayKeys &k) { if (version == VERSION && !memcmp(tag, k.t, sizeof tag)) return; *this = Counters{}; memcpy(tag, k.t, sizeof tag); }
  bool made(uint8_t cc, uint64_t unixMs) {
    const int i = relayIndex(cc); if (i < 0 || unixMs < MARGIN_MS || unixMs - MARGIN_MS <= last[i]) return false;
    last[i] = unixMs - MARGIN_MS; return true;
  }
};
static_assert(sizeof(Counters) == 16 + 8 * RELAY_CCS && offsetof(Counters, last) == 16, "stored in flash");
inline bool countersFit(size_t stored) { return stored >= offsetof(Counters, last) && stored <= sizeof(Counters) && (stored - offsetof(Counters, last)) % 8 == 0; }

struct RelayCommand { char lane = 0; uint8_t cc = 0; uint64_t counter = 0; uint32_t notAfter = 0; const uint8_t *d = nullptr; size_t n = 0; };
enum class Verdict : uint8_t { Accept, Refused, BadLength, NoClock, Expired, Replay };
inline const char *verdictName(Verdict v) { static const char *const N[] = {"accepted", "refused", "wrong length", "clock not set", "expired", "already seen"}; return N[(int)v]; }

inline Verdict relayBody(char lane, uint8_t cc, const uint8_t *d, size_t n) {
  const bool c = lane == 'c', x = lane == 'x'; auto len = [](bool ok) { return ok ? Verdict::Accept : Verdict::BadLength; };
  switch (cc) {
    case 0x01: return c ? len(n == 24) : Verdict::Refused;
    case 0x05: if (n == 2 && d[0] == 10) return Verdict::Refused;
      if (n != 1) return Verdict::BadLength;
      return (c && d[0] >= 6 && d[0] <= 8) || (x && ((d[0] >= 3 && d[0] <= 5) || d[0] == 9 || d[0] == 11)) ? Verdict::Accept : Verdict::Refused;
    case 0x09: return x ? len(n == 4) : Verdict::Refused;
    case 0x0a: return x ? len(n == 8) : Verdict::Refused;
    case 0x0b: return c ? len(n == 2) : Verdict::Refused;
    case 0x0c: return c ? len(n >= 1 && n <= 20) : Verdict::Refused;
    case 0x0d: return x ? len(n == 6) : Verdict::Refused;
    case 0x0f: return c ? len(n >= 18 && d[2] >= 1 && d[2] <= RELAY_PERIODS && n == 8 + 10u * d[2]) : Verdict::Refused;
    case 0x10: return c ? len(n >= 2 && d[1] <= 8 && n == 2 + 8u * d[1]) : Verdict::Refused;
    case 0x11: if (n != 7) return Verdict::BadLength; return (c && d[0] != 1 && d[0] <= 4) || (x && d[0] == 1) ? Verdict::Accept : Verdict::Refused;
    case 0x12: return c ? len(n == 13) : Verdict::Refused;
    default: return Verdict::Refused;
  }
}
inline Verdict judge(char lane, uint8_t cc, const uint8_t *plain, size_t n, Counters &k, bool clockSet, uint32_t unixNow, RelayCommand &out) {
  Reader r(plain, n); int i = relayIndex(cc); if (i < 0) return Verdict::Refused;
  out.lane = lane; out.cc = cc; out.counter = r.get<uint64_t>(); out.notAfter = r.get<uint32_t>(); out.d = r.p; out.n = r.left;
  if (!r.ok) return Verdict::BadLength;
  if (Verdict v = relayBody(lane, cc, out.d, out.n); v != Verdict::Accept) return v;
  if (lane == 'x' && !out.notAfter) return Verdict::Refused;
  if (out.notAfter && !clockSet) return Verdict::NoClock;
  if (out.notAfter && unixNow > out.notAfter) return Verdict::Expired;
  if (out.counter <= k.last[i]) return Verdict::Replay;
  k.last[i] = out.counter; return Verdict::Accept;
}
struct CounterSaver {
  void accepted(uint8_t cc) { dirty = true; if (cc == 0x05) urgent = true; }
  void changed() { dirty = urgent = true; }
  bool due(ms_t now) const { return urgent || (dirty && (last < 0 || now - last >= COUNTER_SAVE_MS)); }
  void saved(ms_t now) { dirty = urgent = false; last = now; }
 private:
  bool dirty = false, urgent = false; ms_t last = -1;
};

constexpr uint8_t STATE_CC[] = {0x01, 0x02, 0x0a, 0x0b, 0x0c, 0x0f, 0x10, 0x11, 0x12};
constexpr size_t STATE_MAX = SEAL_MAX - SEAL_EXTRA;
template <class Read> size_t stateText(uint8_t (&out)[STATE_MAX], uint64_t counter, uint8_t away, uint8_t clients, int8_t rssi, const Counters &k, Read read) {
  Writer w(out, sizeof out); w.put(counter); w.put(away); w.put(clients); w.put(rssi);
  uint8_t n = 0; for (uint64_t l : k.last) n += l != 0;
  w.put(n); for (int i = 0; i < RELAY_CCS; i++) if (k.last[i]) { w.put(RELAY_CC[i]); w.put(k.last[i]); }
  for (uint8_t cc : STATE_CC) {
    if (w.room - w.n < 3) break;
    size_t room = w.room - w.n - 2; if (room > 255) room = 255;
    size_t got = read(cc, out + w.n + 2, room); if (!got || got > room) continue;
    w.put(cc); w.put((uint8_t)got); w.n += got;
  }
  return w.n;
}
constexpr int LOG_ENTRIES = 16; constexpr size_t LOG_ENTRY = 12, LOG_MAX = 9 + LOG_ENTRIES * LOG_ENTRY;
inline size_t logText(uint8_t (&out)[LOG_MAX], uint64_t counter, const uint8_t *entries, int count) {
  if (count < 1 || count > LOG_ENTRIES) return 0;
  Writer w(out, sizeof out); w.put(counter); w.put((uint8_t)count); w.bytes(entries, count * LOG_ENTRY); return w.n;
}
struct SendCounter {
  uint64_t next(uint64_t t) { last = t > last || last - t > 60000 ? t : last + 1; return last; }
 private:
  uint64_t last = 0;
};

constexpr size_t MQTT_ROOM = 5 + 2 + TOPIC_MAX + 2 + SEAL_MAX + 3;
constexpr uint32_t MQTT_LONGEST = 65536;
constexpr uint16_t MQTT_KEEP_S = 60; constexpr ms_t MQTT_PING_MS = 45000, MQTT_ANSWER_MS = 20000;
struct MqttReader {
  enum Got : uint8_t { More, Packet, Bad };
  uint8_t head = 0, d[MQTT_ROOM]; uint32_t n = 0, full = 0;
  Got feed(uint8_t b) {
    if (stage == 0) { head = b; n = full = 0; shift = 0; stage = 1; return More; }
    if (stage == 1) {
      full |= (uint32_t)(b & 127) << shift; shift += 7;
      if (b & 128) return shift >= 28 ? Bad : More;
      if (full > MQTT_LONGEST) return Bad;
      seen = 0; stage = full ? 2 : 0; return full ? More : Packet;
    }
    if (n < sizeof d) d[n++] = b;
    if (++seen < full) return More;
    stage = 0; return Packet;
  }
  bool cut() const { return full > n; }
  void restart() { stage = 0; }
 private:
  uint8_t stage = 0, shift = 0; uint32_t seen = 0;
};

struct MqttSession {
  enum class Is : uint8_t { Closed, Connecting, Subscribing, Online, Refused, Broken } is = Is::Closed;
  struct Io {
    bool (*send)(void *, const uint8_t *, size_t);
    bool (*message)(void *, const char *topic, size_t nTopic, const uint8_t *d, size_t n);
    void *ctx;
  };
  void start(const Io &i, const RelayKeys &k, const RelayDetails &r, ms_t now) {
    io = i; in.restart(); is = Is::Connecting; started = heard = sent = now; pingAt = -1; waitId = 0;
    memcpy(name, "c", 1); memcpy(name + 1, k.t, 22);
    k.topic(filterC, "/c/+"); k.topic(filterX, "/x/+");
    const bool u = r.nUser || r.nPass, p = r.nPass;
    size_t len = 10 + 2 + sizeof name + (u ? 2 + r.nUser : 0) + (p ? 2 + r.nPass : 0);
    Writer w(out, sizeof out); head(w, 0x10, len); w.text16("MQTT", 4); w.put<uint8_t>(4); w.put((uint8_t)(2 | (u ? 0x80 : 0) | (p ? 0x40 : 0))); w.big16(MQTT_KEEP_S);
    w.text16(name, sizeof name); if (u) w.text16(r.user, r.nUser); if (p) w.text16(r.pass, r.nPass);
    push(w, now); wipe(out, sizeof out);
  }
  void feed(const uint8_t *d, size_t n, ms_t now) {
    heard = now;
    for (; n && live(); n--) { auto g = in.feed(*d++); if (g == MqttReader::Bad) is = Is::Broken; else if (g == MqttReader::Packet) handle(now); }
  }
  void tick(ms_t now) {
    if (!live()) return;
    if (is != Is::Online && now - started > MQTT_ANSWER_MS) is = Is::Broken;
    if ((waitId && now - waitAt > MQTT_ANSWER_MS) || (pingAt >= 0 && now - pingAt > MQTT_ANSWER_MS)) is = Is::Broken;
    if (is == Is::Online && pingAt < 0 && (now - sent >= MQTT_PING_MS || now - heard >= 2 * MQTT_PING_MS)) { const uint8_t p[2] = {0xC0, 0}; pingAt = now; push(p, 2, now); }
  }
  bool idle() const { return is == Is::Online && !waitId; }
  uint8_t *reserve(const char *topic, size_t nTopic, size_t n, bool retain) {
    if (!idle() || n > SEAL_MAX || nTopic > TOPIC_MAX) return nullptr;
    if (++id == 0) id = 1;
    Writer w(out, sizeof out); head(w, retain ? 0x33 : 0x32, 2 + nTopic + 2 + n); w.text16(topic, nTopic); w.big16(id); ready = w.n + n; return out + w.n;
  }
  void publish(ms_t now) { waitId = id; waitAt = now; push(out, ready, now); }
  void leave(ms_t now) { if (live()) { const uint8_t p[2] = {0xE0, 0}; push(p, 2, now); } is = Is::Closed; }
  void hungUp() { if (live()) is = Is::Broken; }
  bool live() const { return is == Is::Connecting || is == Is::Subscribing || is == Is::Online; }
 private:
  Io io{}; MqttReader in; uint8_t out[MQTT_ROOM]; size_t ready = 0; char name[23] = {}, filterC[TOPIC_MAX + 1] = {}, filterX[TOPIC_MAX + 1] = {};
  uint16_t id = 1, waitId = 0; ms_t started = 0, heard = 0, sent = 0, waitAt = 0, pingAt = -1;
  static constexpr uint16_t SUB_ID = 1;
  static void head(Writer &w, uint8_t type, size_t len) { w.put(type); do { uint8_t b = len & 127; len >>= 7; w.put((uint8_t)(b | (len ? 128 : 0))); } while (len); }
  void push(const uint8_t *d, size_t n, ms_t now) { sent = now; if (!io.send(io.ctx, d, n)) is = Is::Broken; }
  void push(const Writer &w, ms_t now) { if (w.ok) push(w.p, w.n, now); else is = Is::Broken; }
  void handle(ms_t now) {
    Reader r(in.d, in.n);
    switch (in.head >> 4) {
      case 2: {
        if (is != Is::Connecting || in.full != 2) { is = Is::Broken; return; }
        if (in.d[1]) { is = Is::Refused; return; }
        uint8_t b[2 + 2 + 2 * (2 + TOPIC_MAX + 1)]; size_t c = strlen(filterC), x = strlen(filterX);
        Writer w(b, sizeof b); head(w, 0x82, 2 + 2 + c + 1 + 2 + x + 1); w.big16(SUB_ID); w.text16(filterC, c); w.put<uint8_t>(1); w.text16(filterX, x); w.put<uint8_t>(1);
        is = Is::Subscribing; push(w, now); return;
      }
      case 9:
        if (is != Is::Subscribing || in.full != 4 || r.big16() != SUB_ID) { is = Is::Broken; return; }
        is = in.d[2] > 1 || in.d[3] > 1 ? Is::Refused : Is::Online; return;
      case 3: {
        uint8_t qos = in.head >> 1 & 3; if (is == Is::Connecting || qos > 1) { is = Is::Broken; return; }
        size_t nt = r.big16(); const uint8_t *t = r.take(nt); uint16_t pid = qos ? r.big16() : 0;
        if (!r.ok || (qos && !pid)) { is = Is::Broken; return; }
        if (!in.cut() && !io.message(io.ctx, (const char *)t, nt, r.p, r.left)) return;
        if (qos && live()) { const uint8_t a[4] = {0x40, 2, (uint8_t)(pid >> 8), (uint8_t)pid}; push(a, 4, now); }
        return;
      }
      case 4: if (in.full != 2) { is = Is::Broken; return; } if (r.big16() == waitId) waitId = 0; return;
      case 13: pingAt = -1; return;
      default: is = Is::Broken; return;
    }
  }
};

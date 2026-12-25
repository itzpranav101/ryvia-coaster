#include <CommonCrypto/CommonCrypto.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <map>
#include <memory>
#include <random>
#include <sstream>
#include <string>
#include <vector>
#include "../../src/core/net_packets.h"

static int checks = 0, failed = 0;
#define CK(c) do { checks++; if (!(c)) { failed++; printf("   FAIL line %d: %s\n", __LINE__, #c); } } while (0)
static void title(const char *s) { printf("- %s\n", s); }
static const ms_t SEC = 1000, MIN = 60000;
using Bytes = std::vector<uint8_t>;
static Bytes hex(const std::string &s) { Bytes b; for (size_t i = 0; i + 1 < s.size(); i += 2) b.push_back((uint8_t)strtol(s.substr(i, 2).c_str(), nullptr, 16)); return b; }
static Bytes operator+(Bytes a, const Bytes &b) { a.insert(a.end(), b.begin(), b.end()); return a; }
static Bytes txt(const std::string &s) { return Bytes(s.begin(), s.end()); }
static Bytes lv(const std::string &s) { return Bytes{(uint8_t)s.size()} + txt(s); }
template <class T> static Bytes le(T v) { Bytes b(sizeof v); memcpy(b.data(), &v, sizeof v); return b; }

static bool macHmac(const uint8_t *k, size_t nk, const uint8_t *d, size_t n, uint8_t out[32]) { CCHmac(kCCHmacAlgSHA256, k, nk, d, n, out); return true; }
static void aesBlock(const uint8_t k[32], const uint8_t in[16], uint8_t out[16]) { size_t moved = 0; if (CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionECBMode, k, 32, nullptr, in, 16, out, 16, &moved) != kCCSuccess) abort(); }
static void gmul(uint8_t x[16], const uint8_t h[16]) {
  uint8_t z[16] = {}, v[16]; memcpy(v, h, 16);
  for (int i = 0; i < 128; i++) {
    if (x[i / 8] >> (7 - i % 8) & 1) for (int k = 0; k < 16; k++) z[k] ^= v[k];
    bool low = v[15] & 1; for (int k = 15; k > 0; k--) v[k] = (uint8_t)(v[k] >> 1 | v[k - 1] << 7);
    v[0] >>= 1; if (low) v[0] ^= 0xE1;
  }
  memcpy(x, z, 16);
}
static void gcm(const uint8_t k[32], const uint8_t nonce[12], const uint8_t *aad, size_t na, const uint8_t *in, size_t n, uint8_t *out, uint8_t tag[16], bool seal) {
  uint8_t h[16], zero[16] = {}, y[16] = {}, ctr[16] = {}, s[16]; aesBlock(k, zero, h); memcpy(ctr, nonce, 12); ctr[15] = 1;
  uint8_t first[16]; aesBlock(k, ctr, first);
  auto hash = [&](const uint8_t *d, size_t len) { for (size_t i = 0; i < len; i += 16) { for (size_t j = 0; j < 16 && i + j < len; j++) y[j] ^= d[i + j]; gmul(y, h); } };
  hash(aad, na); if (!seal) hash(in, n);
  for (size_t i = 0; i < n; i += 16) { for (int j = 15; j >= 12 && !++ctr[j]; j--) {} aesBlock(k, ctr, s); for (size_t j = 0; j < 16 && i + j < n; j++) out[i + j] = in[i + j] ^ s[j]; }
  if (seal) hash(out, n);
  uint8_t len[16] = {}; for (int i = 0; i < 8; i++) { len[7 - i] = (uint8_t)((uint64_t)na * 8 >> 8 * i); len[15 - i] = (uint8_t)((uint64_t)n * 8 >> 8 * i); }
  hash(len, 16); for (int i = 0; i < 16; i++) tag[i] = y[i] ^ first[i];
}
static int opened = 0;
static bool macOpen(const uint8_t k[32], const uint8_t nonce[12], const uint8_t *aad, size_t na, const uint8_t *d, size_t n, uint8_t *plain) {
  opened++; uint8_t tag[16]; Bytes p(n - 16); gcm(k, nonce, aad, na, d, n - 16, p.data(), tag, false);
  if (memcmp(tag, d + n - 16, 16)) return false;
  if (!p.empty()) memcpy(plain, p.data(), p.size());
  return true;
}
static bool macSeal(const uint8_t k[32], const uint8_t nonce[12], const uint8_t *aad, size_t na, const uint8_t *p, size_t n, uint8_t *out) { gcm(k, nonce, aad, na, p, n, out, out + n, true); return true; }

struct Json {
  std::string s; std::map<std::string, Json> o; std::vector<Json> a; bool has = false;
  const Json &operator[](const char *k) const { static const Json none; auto i = o.find(k); return i == o.end() ? none : i->second; }
  uint64_t num() const { return strtoull(s.c_str(), nullptr, 10); }
};
static Json parseJson(const char *&p) {
  auto skip = [&] { while (*p && strchr(" \n\r\t,:", *p)) p++; }; Json j; j.has = true; skip();
  auto text = [&] { std::string t; for (p++; *p && *p != '"'; p++) { if (*p == '\\') p++; t += *p; } p++; return t; };
  if (*p == '{') { p++; for (skip(); *p && *p != '}'; skip()) { std::string k = text(); j.o[k] = parseJson(p); } p++; }
  else if (*p == '[') { p++; for (skip(); *p && *p != ']'; skip()) j.a.push_back(parseJson(p)); p++; }
  else if (*p == '"') j.s = text();
  else while (*p && !strchr(",]} \n", *p)) j.s += *p++;
  return j;
}
static Json V; static std::vector<RelayKeys> K;

static void vectorTests() {
  title("relay keys: topic and both keys from HKDF are those CryptoKit made; RFC 5869 test case 1 in its first 32 bytes");
  { uint8_t out[32]; Bytes ikm(22, 0x0b);
    uint8_t s[13], prk[32], in[11]; for (int i = 0; i < 13; i++) s[i] = (uint8_t)i; for (int i = 0; i < 10; i++) in[i] = (uint8_t)(0xf0 + i); in[10] = 1;
    macHmac(s, 13, ikm.data(), ikm.size(), prk); macHmac(prk, 32, in, 11, out);
    CK(Bytes(out, out + 32) == hex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf")); }
  for (auto &k : V["keys"].a) {
    RelayKeys r; Bytes key = hex(k["key"].s); CK(key.size() == 32 && r.derive(macHmac, key.data()));
    CK(k["topic"].s == r.t); CK(hex(k["kc"].s) == Bytes(r.down, r.down + 32)); CK(hex(k["ks"].s) == Bytes(r.up, r.up + 32)); K.push_back(r);
  }
  CK(K.size() == 2);
  { uint8_t out[33]; CK(!hkdf(macHmac, out, 32, "s", "i", out, 33)); CK(!hkdf([](const uint8_t *, size_t, const uint8_t *, size_t, uint8_t *) { return false; }, out, 32, "s", "i", out, 32)); }

  title("sealed messages: every CryptoKit vector opens or does not open as marked, and is then carried out or refused as marked");
  const uint32_t clock = (uint32_t)V["clock"].num(); std::map<std::string, int> seen;
  for (auto &m : V["messages"].a) {
    const RelayKeys &k = K[m["key"].num()]; bool down = m["direction"].s == "toCoaster"; std::string topic = m["topic"].s, verdict = m["verdict"].s; Bytes sealed = hex(m["sealed"].s), plain = hex(m["plaintext"].s);
    CK(hex(m["aad"].s) == txt(topic));
    uint8_t out[STATE_MAX]; int n = openSealed(macOpen, down ? k.down : k.up, topic.data(), topic.size(), sealed.data(), sealed.size(), out, sizeof out);
    bool ok = (n >= 0) == (m["opens"].s == "true"); if (n >= 0) ok &= Bytes(out, out + n) == plain;
    if (n >= 0 && down) {
      char lane; uint8_t cc; RelayCommand c; Counters cs; cs.use(k); ok &= k.parse(topic.data(), topic.size(), lane, cc);
      Verdict v = judge(lane, cc, out, (size_t)n, cs, true, clock, c);
      ok &= verdict == (v == Verdict::Accept ? "accept" : v == Verdict::Expired ? "expired" : "refused");
      if (v == Verdict::Accept) ok &= Bytes(c.d, c.d + c.n) == hex(m["body"].s) && c.counter == m["counter"].num() && c.notAfter == m["notAfter"].num();
    }
    if (n >= 0 && !down && verdict == "accept") {
      Bytes again(plain.size() + SEAL_EXTRA), nonce = hex(m["nonce"].s); size_t len = sealInto(macSeal, k.up, nonce.data(), topic.data(), topic.size(), plain.data(), plain.size(), again.data()); ok &= len == again.size() && again == sealed;
    }
    if (!ok) printf("   vector \"%s\"\n", m["name"].s.c_str());
    CK(ok); seen[verdict]++;
  }
  printf("   "); for (auto &s : seen) printf("%s %d  ", s.first.c_str(), s.second); printf("\n");
  CK(seen["accept"] > 20 && seen["refused"] > 15 && seen["tampered"] >= 6 && seen["wrongTopic"] >= 4 && seen["malformed"] >= 4 && seen["expired"] == 1);

  title("sealed messages: any single changed bit and any other length is refused; too long, too short and other versions before the key is used");
  { Bytes body = le<uint64_t>(5) + le<uint32_t>(0) + Bytes{7}, nonce(12, 9), s(body.size() + SEAL_EXTRA); char t[TOPIC_MAX + 1]; size_t nt = K[0].topic(t, "/c/05"); CK(nt == TOPIC_MAX && K[0].topic(t, "/c/05") == 40);
    CK(sealInto(macSeal, K[0].down, nonce.data(), t, nt, body.data(), body.size(), s.data()) == s.size()); uint8_t out[RELAY_PLAIN_MAX];
    CK(openSealed(macOpen, K[0].down, t, nt, s.data(), s.size(), out, sizeof out) == (int)body.size());
    int bad = 0; for (size_t i = 0; i < s.size() * 8; i++) { Bytes x = s; x[i / 8] ^= 1 << i % 8; bad += openSealed(macOpen, K[0].down, t, nt, x.data(), x.size(), out, sizeof out) >= 0; } CK(bad == 0);
    for (size_t i = 0; i < nt; i++) { std::string u(t, nt); u[i] ^= 1; bad += openSealed(macOpen, K[0].down, u.data(), nt, s.data(), s.size(), out, sizeof out) >= 0; } CK(bad == 0);
    for (size_t n = 0; n < s.size(); n++) bad += openSealed(macOpen, K[0].down, t, nt, s.data(), n, out, sizeof out) >= 0; CK(bad == 0);
    int before = opened; Bytes big(601, 1); CK(openSealed(macOpen, K[0].down, t, nt, big.data(), 601, out, sizeof out) < 0 && openSealed(macOpen, K[0].down, t, nt, big.data(), 28, out, sizeof out) < 0 && openSealed(macOpen, K[0].down, t, nt, big.data(), 0, out, sizeof out) < 0);
    CK(openSealed(macOpen, K[0].down, t, nt, big.data(), SEAL_EXTRA + sizeof out + 1, out, sizeof out) < 0);
    big[0] = 0; CK(openSealed(macOpen, K[0].down, t, nt, big.data(), 60, out, sizeof out) < 0); CK(opened == before);
    Bytes o(700); CK(sealInto(macSeal, K[0].up, nonce.data(), t, nt, big.data(), SEAL_MAX - SEAL_EXTRA + 1, o.data()) == 0 && sealInto(macSeal, K[0].up, nonce.data(), t, nt, big.data(), SEAL_MAX - SEAL_EXTRA, o.data()) == 600); }

  title("topics: only ck/T/c|x/two lower-case hex digits of this coaster");
  { const RelayKeys &k = K[0]; std::string T = k.t; char lane = 0; uint8_t cc = 0; auto ok = [&](const std::string &s) { return k.parse(s.data(), s.size(), lane, cc); };
    CK(ok("ck/" + T + "/c/0b") && lane == 'c' && cc == 0x0b); CK(ok("ck/" + T + "/x/11") && lane == 'x' && cc == 0x11); CK(ok("ck/" + T + "/x/ff") && cc == 255);
    for (std::string s : {"ck/" + T + "/s", "ck/" + T + "/l", "ck/" + T + "/s/01", "ck/" + T + "/c/0B", "ck/" + T + "/c/1", "ck/" + T + "/c/001", "ck/" + T + "/c/0g", "ck/" + T + "/c/ 1", "CK/" + T + "/c/01", "ck/" + std::string(K[1].t) + "/c/01", "ck/" + T + "/c", std::string(), "ck/" + T + "xc/01"}) CK(!ok(s)); }
}

static Bytes plainText(uint64_t counter, uint32_t notAfter, const Bytes &body) { return le(counter) + le(notAfter) + body; }
static void gateTests() {
  const uint32_t T0 = 1798761600; Counters k; k.use(K[0]); RelayCommand c;
  auto say = [&](char lane, uint8_t cc, uint64_t counter, uint32_t notAfter, const Bytes &b, bool clock = true, uint32_t now = T0) { Bytes p = plainText(counter, notAfter, b); return judge(lane, cc, p.data(), p.size(), k, clock, now, c); };
  title("replay: only a higher counter acts; c and x share it, other characteristics do not");
  CK(say('c', 0x05, 100, 0, {7}) == Verdict::Accept); CK(say('c', 0x05, 100, 0, {7}) == Verdict::Replay); CK(say('c', 0x05, 99, 0, {6}) == Verdict::Replay);
  CK(say('x', 0x05, 100, T0 + 30, {3}) == Verdict::Replay); CK(say('x', 0x05, 101, T0 + 30, {3}) == Verdict::Accept); CK(say('c', 0x05, 101, 0, {6}) == Verdict::Replay);
  CK(say('c', 0x0b, 1, 0, {1, 5}) == Verdict::Accept); CK(say('c', 0x0b, 0, 0, {1, 5}) == Verdict::Replay);
  CK(say('c', 0x0b, UINT64_MAX, 0, {1, 5}) == Verdict::Accept); CK(say('c', 0x0b, UINT64_MAX, 0, {1, 5}) == Verdict::Replay);
  title("replay: a refused, expired or malformed message does not use up its counter");
  { uint64_t before = k.last[relayIndex(0x05)]; CK(say('x', 0x05, 900, T0 + 30, {1}) == Verdict::Refused && say('x', 0x05, 900, T0 - 1, {3}) == Verdict::Expired && say('x', 0x05, 900, T0 + 30, {3, 3}) == Verdict::BadLength && say('x', 0x05, 900, T0 + 30, {3}, false) == Verdict::NoClock);
    CK(k.last[relayIndex(0x05)] == before); CK(say('x', 0x05, 900, T0 + 30, {3}) == Verdict::Accept); }
  title("expiry: until its very second, also far in the future; without a clock only messages that never end");
  CK(say('x', 0x0a, 10, T0, Bytes(8, 0)) == Verdict::Accept); CK(say('x', 0x0a, 11, T0 - 1, Bytes(8, 0)) == Verdict::Expired); CK(say('x', 0x0a, 11, UINT32_MAX, Bytes(8, 0)) == Verdict::Accept);
  CK(say('c', 0x0c, 5, 0, txt("Desk"), false, 12) == Verdict::Accept); CK(say('c', 0x0c, 6, T0 + 30, txt("Desk"), false, 12) == Verdict::NoClock); CK(say('c', 0x0c, 6, T0 + 30, txt("Desk")) == Verdict::Accept); CK(say('c', 0x0c, 7, T0 - 30, txt("Desk")) == Verdict::Expired);
  title("one-off actions without an end time are refused, so the relay can not keep them back and use them later");
  CK(say('x', 0x05, 5000, 0, {3}) == Verdict::Refused && say('x', 0x05, 5000, 0, {9}) == Verdict::Refused && say('x', 0x05, 5000, 0, {11}) == Verdict::Refused); CK(say('x', 0x11, 5000, 0, {1, 0, 0, 0, 0, 0, 0}) == Verdict::Refused);
  for (uint8_t what : {0, 1, 2}) CK(say('c', 0x05, 5000, 0, {10, what}) == Verdict::Refused && say('x', 0x05, 5000, T0 + 30, {10, what}) == Verdict::Refused && say('x', 0x05, 5000, T0 + 30, {10}) == Verdict::Refused);
  title("block list: for every characteristic, lane and first byte, exactly the messages of the contract");
  { std::map<int, std::vector<size_t>> cLen{{0x01, {24}}, {0x05, {1}}, {0x0b, {2}}, {0x0f, {18, 28, 38, 48, 58, 68, 78, 88, 98, 108, 118, 128}}, {0x10, {2, 10, 18, 26, 34, 42, 50, 58, 66}}, {0x11, {7}}, {0x12, {13}}}, xLen{{0x05, {1}}, {0x09, {4}}, {0x0a, {8}}, {0x0d, {6}}, {0x11, {7}}};
    for (size_t n = 1; n <= 20; n++) cLen[0x0c].push_back(n);
    int wrong = 0, yes = 0;
    for (int cc = 0; cc < 256; cc++) for (char lane : {'c', 'x', 's'}) for (size_t n = 0; n <= 150; n++) for (int b0 = 0; b0 < 16; b0++) {
      Bytes b(n, 0); if (n) b[0] = (uint8_t)b0;
      if (cc == 0x0f && n > 2) b[2] = (uint8_t)b0;
      if (cc == 0x10 && n > 1) b[1] = (uint8_t)b0;
      auto &m = lane == 'c' ? cLen : xLen; bool want = lane != 's' && m.count(cc) && std::count(m[cc].begin(), m[cc].end(), n);
      if (cc == 0x05) want &= lane == 'c' ? b0 >= 6 && b0 <= 8 : (b0 >= 3 && b0 <= 5) || b0 == 9 || b0 == 11;
      if (cc == 0x11) want &= lane == 'c' ? b0 == 0 || b0 == 2 || b0 == 3 || b0 == 4 : b0 == 1;
      if (cc == 0x0f) want &= b0 >= 1 && b0 <= 12 && n == 8 + 10u * b0;
      if (cc == 0x10) want &= b0 <= 8 && n == 2 + 8u * b0;
      Counters q; RelayCommand r; Bytes p = plainText(1, T0 + 5, b); bool got = judge(lane, (uint8_t)cc, p.data(), p.size(), q, true, T0, r) == Verdict::Accept; wrong += got != want; yes += got;
    }
    CK(wrong == 0); CK(yes > 100); }
  CK(say('x', 0x0e, 9999, T0 + 30, {4}) == Verdict::Refused && say('c', 0x0e, 9999, 0, {5, 0}) == Verdict::Refused && relayIndex(0x0e) < 0 && relayIndex(0x04) < 0 && relayIndex(0x02) < 0);
  { uint8_t p[12] = {}; for (size_t n = 0; n < 12; n++) CK(judge('c', 0x05, p, n, k, true, T0, c) == Verdict::BadLength); }

  title("counters: kept over a restart and over 'forget' with the same key, from zero with another key; damaged flash is not trusted");
  { uint8_t flash[sizeof(Counters)]; memcpy(flash, &k, sizeof k); Counters again; memcpy(&again, flash, sizeof again); again.use(K[0]); CK(!memcmp(again.last, k.last, sizeof k.last)); CK(again.last[relayIndex(0x05)] == 900);
    again.use(K[1]); for (auto l : again.last) CK(l == 0); again.last[2] = 7; again.use(K[1]); CK(again.last[2] == 7);
    memcpy(&again, flash, sizeof again); again.version = 9; again.use(K[0]); CK(again.last[1] == 0 && again.version == Counters::VERSION); }
  title("counters stored by a program that knew fewer characteristics still count; the order of the list is their place in flash");
  { const uint8_t before[] = {0x01, 0x05, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0f, 0x10, 0x11}; CK(!memcmp(before, RELAY_CC, sizeof before) && relayIndex(0x12) == 10); for (size_t n = 0; n <= 200; n++) CK(countersFit(n) == (n >= 16 && n <= 16 + 8 * RELAY_CCS && n % 8 == 0));
    Counters full; full.use(K[0]); for (int i = 0; i < RELAY_CCS; i++) full.last[i] = 1000 + i; Counters back; memcpy((void *)&back, &full, 16 + 8 * sizeof before); back.use(K[0]); for (int i = 0; i < 10; i++) CK(back.last[i] == 1000u + i); CK(!back.last[10]); }
  title("the newest change wins: one made beside the coaster moves its own counter to 3 s before now, never down, and only one that relay messages have");
  { Counters mine; mine.use(K[0]); const uint64_t now = 1798761600500ULL; for (int cc = 0; cc < 256; cc++) { Counters was = mine; const bool known = relayIndex((uint8_t)cc) >= 0; CK(mine.made((uint8_t)cc, now) == known); if (known) { CK(mine.last[relayIndex((uint8_t)cc)] == now - 3000); was.last[relayIndex((uint8_t)cc)] = now - 3000; } CK(!memcmp(&was, &mine, sizeof mine)); }
    CK(!mine.made(5, now) && !mine.made(5, now - 5000) && mine.last[relayIndex(5)] == now - 3000 && mine.made(5, now + 1) && mine.last[relayIndex(5)] == now - 2999); Counters z; CK(!z.made(5, 0) && !z.made(5, 2999) && !z.made(5, 3000) && !z.last[relayIndex(5)] && z.made(5, 3001));
    RelayCommand r; auto says = [&](uint64_t counter) { Counters k2 = mine; Bytes p = plainText(counter, 0, {7}); return judge('c', 5, p.data(), p.size(), k2, true, T0, r); }; CK(says(now - 5000) == Verdict::Replay && says(now - 2999) == Verdict::Replay && says(now - 2998) == Verdict::Accept && says(now + 1000 - 2000) == Verdict::Accept);
    mine.last[relayIndex(5)] = now + 60000; CK(!mine.made(5, now) && mine.last[relayIndex(5)] == now + 60000); }
  title("counters in flash: control at once, the rest at most once a minute, and the last one always gets written");
  { CounterSaver s; int writes = 0; ms_t now = 1000; CK(!s.due(now)); s.accepted(0x01); CK(s.due(now)); s.saved(now);
    for (ms_t end = now + 10 * MIN; now < end; now += 100) { s.accepted(0x11); if (s.due(now)) { writes++; s.saved(now); } } CK(writes >= 9 && writes <= 10);
    CK(s.due(now)); s.saved(now); CK(!s.due(now + 10 * MIN)); s.accepted(0x01); CK(!s.due(now)); s.accepted(0x05); CK(s.due(now)); s.saved(now); s.accepted(0x01); CK(!s.due(now + MIN - 1) && s.due(now + MIN)); }
}

static bool parse(const Bytes &b, NetCommand &c) { c = NetCommand{}; return parseNetCommand(b.data(), b.size(), c); }
static Bytes relayOp(uint16_t port, const std::string &host, const std::string &user, const std::string &pass, const Bytes &key) { return Bytes{3} + le(port) + lv(host) + lv(user) + lv(pass) + key; }
static void commandTests() {
  NetCommand c; const Bytes key(32, 0x5a);
  title("network commands: scan, forget and on/off have exactly their length");
  CK(parse({1}, c) && c.op == NET_SCAN); CK(!parse({1, 0}, c)); CK(parse({4}, c) && c.op == NET_FORGET); CK(!parse({4, 4}, c)); CK(parse({5, 1}, c) && c.on); CK(parse({5, 0}, c) && !c.on); CK(!parse({5}, c)); CK(!parse({5, 2}, c)); CK(!parse({5, 1, 0}, c));
  for (int op : {0, 6, 7, 128, 255}) CK(!parse({(uint8_t)op}, c)); CK(!parse({}, c)); CK(!parseNetCommand(nullptr, 0, c));
  title("network commands: Wi-Fi name 1 to 32 bytes, password none or 8 to 63, no zero bytes, no byte more or less");
  for (size_t n = 0; n <= 40; n++) for (size_t m = 0; m <= 70; m++) { Bytes b = Bytes{2} + lv(std::string(n, 'n')) + lv(std::string(m, 'p')); CK(parse(b, c) == (n >= 1 && n <= 32 && (m == 0 || (m >= 8 && m <= 63)))); }
  { Bytes b = Bytes{2} + lv("Caf\xc3\xa9 5") + lv("12345678"); CK(parse(b, c) && c.wifi.nSsid == 7 && !strcmp(c.wifi.ssid, "Caf\xc3\xa9 5") && !strcmp(c.wifi.pass, "12345678") && c.wifi.nPass == 8);
    for (size_t n = 0; n < b.size(); n++) CK(!parse(Bytes(b.begin(), b.begin() + n), c)); CK(!parse(b + Bytes{0}, c));
    b[4] = 0; CK(!parse(b, c)); CK(!parse(Bytes{2} + lv(std::string("ab\0cdefgh", 9)) + lv(""), c)); CK(!parse(Bytes{2} + lv("net") + lv(std::string("1234\0" "5678", 9)), c)); CK(!parse({2, 255}, c)); CK(!parse({2, 1, 'a'}, c)); }
  title("network commands: relay host, port, user, password and key, the longest and the shortest");
  { Bytes b = relayOp(8883, "relay.example.org", "me", "pa ss", key); CK(parse(b, c) && c.relay.port == 8883 && !strcmp(c.relay.host, "relay.example.org") && !strcmp(c.relay.user, "me") && !strcmp(c.relay.pass, "pa ss") && c.relay.nUser == 2 && c.relay.nPass == 5 && Bytes(c.relay.key, c.relay.key + 32) == key);
    for (size_t n = 0; n < b.size(); n++) CK(!parse(Bytes(b.begin(), b.begin() + n), c)); CK(!parse(b + Bytes{1}, c)); }
  { Bytes b = relayOp(65535, std::string(64, 'h'), std::string(40, 'u'), std::string(64, 'p'), key); CK(b.size() == 206 && b.size() <= NET_COMMAND_MAX && parse(b, c) && strlen(c.relay.host) == 64 && strlen(c.relay.user) == 40 && strlen(c.relay.pass) == 64); }
  CK(parse(relayOp(1, "h", "", "", key), c) && c.relay.nUser == 0 && c.relay.nPass == 0);
  CK(!parse(relayOp(8883, "", "", "", key), c)); CK(!parse(relayOp(8883, std::string(65, 'h'), "", "", key), c)); CK(!parse(relayOp(8883, "h", std::string(41, 'u'), "", key), c)); CK(!parse(relayOp(8883, "h", "", std::string(65, 'p'), key), c));
  CK(!parse(relayOp(0, "h", "", "", key), c)); CK(!parse(relayOp(8883, "h", "", "", Bytes(32, 0)), c)); CK(!parse(relayOp(8883, "h", "", "", Bytes(31, 1)), c));
  for (const char *h : {"a b", "a/b", "mqtt://a", "a:1", "a\nb", "\xc3\xa9", "a%b"}) CK(!parse(relayOp(8883, h, "", "", key), c));
  CK(!parse(Bytes(241, 1), c));
  title("network commands: a million random packets never pass by accident with lengths that do not add up");
  { std::mt19937 r(5); int ok = 0; for (int i = 0; i < 1000000; i++) { Bytes b(r() % 250); for (auto &x : b) x = (uint8_t)(r() % 7 ? r() % 40 : r()); if (!b.empty()) b[0] = (uint8_t)(1 + r() % 5); if (!parse(b, c)) continue; ok++;
      size_t want = c.op == 1 || c.op == 4 ? 1 : c.op == 5 ? 2 : c.op == 2 ? 3 + strlen(c.wifi.ssid) + strlen(c.wifi.pass) : 38 + strlen(c.relay.host) + strlen(c.relay.user) + strlen(c.relay.pass); if (want != b.size()) CK(!"length"); }
    printf("   %d of 1000000 random packets were real commands\n", ok); CK(ok > 100); }

  title("network state: layout, longest name, odd signal values; the packet has no place for a password");
  { uint8_t p[NET_PACKET_MAX]; size_t n = netStatePacket(p, NetPhase::Online, -61, NET_WIFI_SAVED | NET_RELAY_SAVED, "Home", 4); CK(Bytes(p, p + n) == (Bytes{0, 3, 0xC3, 3, 4} + txt("Home")));
    CK(netStatePacket(p, NetPhase::Off, 0, 0, "", 0) == 5 && p[1] == 0 && p[4] == 0); std::string s(40, 'x'); CK(netStatePacket(p, NetPhase::Unreachable, -200, 4, s.data(), 40) == 37 && p[1] == 7 && (int8_t)p[2] == -127 && p[4] == 32); CK(netStatePacket(p, NetPhase::NotFound, 5, 0, "", 0) && p[2] == 0 && p[1] == 5);
    CK((int)NetPhase::Joining == 1 && (int)NetPhase::Reaching == 2 && (int)NetPhase::WrongPassword == 4 && (int)NetPhase::Refused == 6); }
  title("scan list: strongest first, one line per name, hidden ones left out, at most 12, none found says so");
  { FoundList f; uint8_t p[NET_PACKET_MAX]; size_t n = f.packet(0, p); CK(Bytes(p, p + n) == (Bytes{1, 0, 0, 0, 0, 0}));
    f.add("A", 1, -70, 1); f.add("B", 1, -50, 0); f.add("A", 1, -40, 1); f.add("A", 1, -80, 1); f.add("", 0, -10, 0); f.add("C", 1, -60, 3); CK(f.count == 3 && f.f[0].ssid[0] == 'A' && f.f[1].ssid[0] == 'B' && f.f[2].ssid[0] == 'C');
    n = f.packet(2, p); CK(Bytes(p, p + n) == (Bytes{1, 2, 3, (uint8_t)-60, 3, 1, 'C'}));
    std::mt19937 r(1); for (int t = 0; t < 2000; t++) { FoundList g; std::map<std::string, int> best; for (int i = 0; i < 40; i++) { std::string name = "net" + std::to_string(r() % 25); int s = -30 - (int)(r() % 60); g.add(name.data(), name.size(), (int8_t)s, 1); auto it = best.find(name); if (it == best.end() || it->second < s) best[name] = s; }
      std::vector<int> all; for (auto &b : best) all.push_back(b.second); std::sort(all.rbegin(), all.rend()); bool ok = g.count == std::min<size_t>(12, all.size()); std::map<std::string, int> once; for (int i = 0; i < g.count; i++) { ok &= g.f[i].rssi == all[i] && ++once[std::string(g.f[i].ssid, g.f[i].n)] == 1; } if (!ok) CK(!"scan list"); }
    std::string s(32, 'z'); FoundList h; h.add(s.data(), 32, -5, 1); CK(h.packet(0, p) == NET_PACKET_MAX); h.add(s.data(), 33, -5, 1); CK(h.count == 1); }
}

static void ruleTests() {
  title("button: nothing acts without it, one press within 60 s, a press nobody waits for keeps its meaning");
  { NeedsButton b; CK(b.press(0) == 0); CK(b.ask(NET_WIFI, 1000) == 0 && b.waiting() && b.waits(NET_WIFI)); CK(b.press(60999) == NeedsButton::flag(NET_WIFI)); CK(!b.waiting() && b.press(61000) == 0); }
  { NeedsButton b; b.ask(NET_WIFI, 1000); b.tick(60999); CK(b.waiting()); b.tick(61000); CK(!b.waiting()); CK(b.press(61000) == 0); }
  { NeedsButton b; CK(b.since() == -1); b.ask(NET_WIFI, 1000); CK(b.since() == 1000); b.ask(NET_RELAY, 9000); CK(b.since() == 9000); b.press(9500); CK(b.since() == -1); }
  { NeedsButton b; b.ask(NET_WIFI, 1000); CK(b.press(61000) == 0); }
  title("button: Wi-Fi and relay within 60 s share a press, before and after it, in both orders; later ones do not");
  for (uint8_t first : {NET_WIFI, NET_RELAY}) { uint8_t second = first == NET_WIFI ? NET_RELAY : NET_WIFI, both = NeedsButton::flag(NET_WIFI) | NeedsButton::flag(NET_RELAY);
    { NeedsButton b; b.ask(first, 0); b.ask(second, 5000); CK(b.press(6000) == both); CK(b.ask(second, 7000) == 0 && b.ask(first, 7000) == 0); }
    { NeedsButton b; b.ask(first, 0); CK(b.press(3000) == NeedsButton::flag(first)); CK(b.ask(second, 59999) == NeedsButton::flag(second) && !b.waiting()); CK(b.ask(second, 59999) == 0 && b.waiting()); }
    { NeedsButton b; b.ask(first, 0); b.press(3000); CK(b.ask(second, 60000) == 0 && b.waiting()); }
    { NeedsButton b; b.ask(first, 0); b.press(3000); CK(b.ask(first, 4000) == 0); CK(b.ask(second, 5000) == 0); CK(b.press(5500) == both); } }
  title("button: 'forget' always needs its own press, and against new details the last word counts");
  { NeedsButton b; b.ask(NET_WIFI, 0); b.press(100); CK(b.ask(NET_FORGET, 200) == 0); CK(b.press(300) == NeedsButton::flag(NET_FORGET)); CK(b.ask(NET_RELAY, 400) == 0); }
  { NeedsButton b; b.ask(NET_WIFI, 0); b.ask(NET_FORGET, 100); CK(b.press(200) == NeedsButton::flag(NET_FORGET)); b.ask(NET_FORGET, 300); b.ask(NET_WIFI, 400); CK(b.press(500) == NeedsButton::flag(NET_WIFI)); }

  title("button: a press is for one client; two at once get nothing, nor does anybody for a minute");
  { NeedsButton b; b.ask(NET_WIFI, 0, 1); CK(b.ask(NET_RELAY, 100, 2) == 0 && !b.waiting() && b.press(200) == 0); CK(b.ask(NET_RELAY, 300, 2) == 0 && b.ask(NET_WIFI, 60099, 1) == 0 && !b.waiting()); CK(b.ask(NET_WIFI, 60100, 1) == 0 && b.press(60200) == NeedsButton::flag(NET_WIFI)); }
  { NeedsButton b; b.ask(NET_WIFI, 0, 1); b.press(100); CK(b.ask(NET_RELAY, 200, 2) == 0 && b.waiting()); CK(b.ask(NET_RELAY, 300, 1) == 0 && !b.waiting()); }
  { NeedsButton b; b.ask(NET_WIFI, 0, 1); b.ask(NET_FORGET, 100, 2); CK(b.press(200) == 0); }
  { NeedsButton b; b.ask(NET_WIFI, 0, 1); b.press(100); b.left(); CK(b.ask(NET_RELAY, 200, 1) == 0 && b.waiting()); }
  { NeedsButton b; b.ask(NET_WIFI, 0, 1); b.left(); CK(b.waiting()); CK(b.ask(NET_RELAY, 100, 3) == 0 && b.press(200) == NeedsButton::flag(NET_RELAY)); }

  title("heat: a minute above 65 deg C pauses Wi-Fi until below 55; too hot or no reading for a minute as well");
  { HeatPause h; ms_t t = 0; auto run = [&](float c, bool known, bool hot, ms_t len) { bool p = h.paused; for (ms_t e = t + len; t < e; t += 1000) p = h.tick(c, known, hot, t); return p; };
    CK(!run(65, true, false, 10 * MIN)); CK(!run(66, true, false, MIN)); CK(!run(64, true, false, SEC)); CK(!run(66, true, false, MIN)); CK(run(66, true, false, 2 * SEC));
    CK(run(56, true, false, 10 * MIN)); CK(run(55, true, false, MIN)); CK(!run(54.9f, true, false, SEC));
    CK(run(71, true, true, SEC)); CK(run(56, true, false, MIN)); CK(!run(40, true, false, SEC));
    CK(!run(40, false, false, MIN)); CK(run(40, false, false, 2 * SEC)); CK(run(40, false, false, 10 * MIN)); CK(!run(40, true, false, SEC)); }
  title("LED limits with Wi-Fi: no more current in a radio pulse than the simulated case, and never above the limits for Bluetooth alone");
  CK(LIMIT_MA_WIFI + WIFI_PULSE_MA + IR_LAMP_MA <= 381 && LIMIT_MA_WIFI < LIMIT_MA && LIMIT_MA_LOAD_WIFI < LIMIT_MA_LOAD && LIMIT_MA_LONG_WIFI < LIMIT_MA_LONG && LIMIT_MA_LONG_WIFI > LIMIT_MA_DAY);

  title("back-off: 5, 10, 20, 40, 80, 160, 300, 300 s; back to 5 only after it worked for a while");
  { Backoff b; ms_t now = 0; CK(b.due(now)); for (ms_t w : {5, 10, 20, 40, 80, 160, 300, 300, 300}) { b.failed(now); CK(!b.due(now + w * SEC - 1) && b.due(now + w * SEC)); now += w * SEC; } b.good(); b.failed(now); CK(b.due(now + 5 * SEC) && !b.due(now + 5 * SEC - 1)); b.failed(now); b.restart(); CK(b.due(0)); }
  title("Wi-Fi errors: wrong password, not found, everything else tries again without a verdict");
  for (int r : {14, 15, 202, 204, 210, 211}) CK(joinFail((uint8_t)r) == JoinFail::WrongPassword); for (int r : {201, 212}) CK(joinFail((uint8_t)r) == JoinFail::NotFound); for (int r : {0, 1, 2, 8, 200, 203, 205, 255}) CK(joinFail((uint8_t)r) == JoinFail::Other);
  title("state messages: a change at once, then at most one a second with the last one always sent, and one a minute in quiet times");
  { StatePacer p; std::vector<ms_t> sent; ms_t lastChange = 0; p.online(); for (ms_t t = 0; t < 5 * MIN; t += 5) { if (t >= 60 * SEC && t < 70 * SEC && t % 50 == 0) { p.changed(); lastChange = t; } if (p.due(t)) { p.sent(t); sent.push_back(t); } }
    CK(sent[0] == 0); for (size_t i = 1; i < sent.size(); i++) CK(sent[i] - sent[i - 1] >= SEC && sent[i] - sent[i - 1] <= MIN); CK(std::any_of(sent.begin(), sent.end(), [&](ms_t s) { return s > lastChange && s <= lastChange + SEC; })); CK(sent.size() >= 13 && sent.size() <= 17); p.online(); CK(p.due(5 * MIN)); }
  title("counters we send: always rising, also when the clock is set back a little; a real step back is followed");
  { SendCounter s; CK(s.next(5000) == 5000 && s.next(5000) == 5001 && s.next(4000) == 5002 && s.next(6000) == 6000); CK(s.next(1798761600000ULL) == 1798761600000ULL && s.next(1798761599000ULL) == 1798761600001ULL && s.next(1798000000000ULL) == 1798000000000ULL); }
}

struct World {
  NetFsm f; ms_t now = 0; bool wifiThere = true, passwordOk = true, relayThere = true, relayWants = true, startFails = false, radioOn = false, reaching = false; ms_t joinTakes = 2 * SEC, reachTakes = 3 * SEC, joinEnd = -1;
  int joins = 0, reaches = 0, scans = 0, starts = 0, scansWhileReaching = 0; std::vector<ms_t> reachAt; std::vector<NetPhase> phases;
  void to(ms_t end) {
    while (now < end) {
      if (joinEnd >= 0 && now >= joinEnd) { joinEnd = -1; if (!wifiThere) f.joinFailed(joinFail(201), now); else if (!passwordOk) f.joinFailed(joinFail(15), now); else f.joined(now); }
      if (f.online() && !wifiThere) { f.lostRelay(now); f.joinFailed(joinFail(200), now); }
      else if (f.online() && !relayThere) f.lostRelay(now);
      NetDo d = f.next(now); if (phases.empty() || phases.back() != f.phase()) phases.push_back(f.phase());
      CK(d == NetDo::Nothing || d == NetDo::RadioOn || radioOn);
      switch (d) {
        case NetDo::RadioOn: starts++; radioOn = !startFails; f.radioIsOn(radioOn, now); break;
        case NetDo::RadioOff: radioOn = false; joinEnd = -1; f.radioIsOff(); break;
        case NetDo::Join: joins++; joinEnd = now + joinTakes; break;
        case NetDo::LeaveWifi: joinEnd = -1; f.leftWifi(); break;
        case NetDo::Reach: reaches++; reachAt.push_back(now); now += reachTakes; f.reached(relayThere ? (relayWants ? Reached::Ok : Reached::Refused) : Reached::Unreachable, now); break;
        case NetDo::LeaveRelay: f.leftRelay(); break;
        case NetDo::Scan: scans++; CK(joinEnd < 0); f.scanned(); now += 2 * SEC; break;
        case NetDo::Nothing: now += 50; break;
      }
    }
  }
  void setUp(bool relay = true) { f.on = f.haveWifi = true; f.haveRelay = relay; f.newWifi(); if (relay) f.newRelay(); }
};
static void courseTests() {
  using P = NetPhase;
  title("course: nothing saved or switched off = radio never on; set up = joining, reaching, online");
  { World w; w.f.on = true; w.to(MIN); CK(!w.radioOn && w.starts == 0 && w.f.phase() == P::Off); w.f.haveRelay = true; w.to(2 * MIN); CK(w.starts == 0); w.f.haveWifi = true; w.f.on = false; w.to(3 * MIN); CK(w.starts == 0);
    w.setUp(); w.to(4 * MIN); CK((w.phases == std::vector<P>{P::Off, P::Joining, P::Reaching, P::Online})); CK(w.joins == 1 && w.reaches == 1); w.f.on = false; w.to(5 * MIN); CK(!w.radioOn && w.f.phase() == P::Off && w.f.dark()); w.f.on = true; w.to(6 * MIN); CK(w.f.online() && w.joins == 2); }
  title("course: without a relay it joins and stays there; the relay comes later and is asked at once");
  { World w; w.setUp(false); w.to(MIN); CK(w.f.phase() == P::Reaching && w.reaches == 0); w.f.haveRelay = true; w.f.newRelay(); w.to(MIN + 5 * SEC); CK(w.f.online()); }
  title("course: wrong password and network not found keep their message while it tries again, slower and slower");
  { World w; w.passwordOk = false; w.setUp(); w.to(30 * MIN); CK((w.phases == std::vector<P>{P::Joining, P::WrongPassword})); CK(w.joins >= 8 && w.joins <= 13); w.passwordOk = true; w.f.newWifi(); w.to(w.now + 10 * SEC); CK(w.f.online()); }
  { World w; w.wifiThere = false; w.setUp(); w.to(10 * MIN); CK(w.f.phase() == P::NotFound); w.wifiThere = true; w.to(20 * MIN); CK(w.f.online()); }
  title("course: relay not reachable or refusing: 5 s doubling to 5 min between tries, for a whole day");
  for (bool refuses : {false, true}) { World w; w.relayThere = refuses; w.relayWants = false; w.setUp(); w.to(24 * 60 * MIN); CK(w.f.phase() == (refuses ? P::Refused : P::Unreachable)); const ms_t gap[] = {5, 10, 20, 40, 80, 160, 300, 300}; for (int i = 0; i < 8; i++) { ms_t g = w.reachAt[i + 1] - w.reachAt[i] - w.reachTakes; CK(g >= gap[i] * SEC && g <= gap[i] * SEC + 100); } CK(w.reaches < 300 && w.joins == 1);
    w.relayThere = w.relayWants = true; w.f.newRelay(); w.to(w.now + 4 * SEC); CK(w.f.online()); }
  title("course: a relay that lets us in and throws us out at once is asked less and less often too");
  { World w; w.setUp(); for (ms_t t = 0; t < 60 * MIN; t += 100) { w.to(t); if (w.f.online()) w.f.lostRelay(w.now); } CK(w.reaches <= 18 && w.reaches >= 10); }
  title("course: after a good hour a broken connection is tried again after 5 s; Wi-Fi that goes away is joined again");
  { World w; w.setUp(); w.to(60 * MIN); CK(w.reaches == 1); w.relayThere = false; w.to(60 * MIN + 100); w.relayThere = true; w.to(60 * MIN + 9 * SEC); CK(w.f.online() && w.reaches == 2); w.wifiThere = false; w.to(62 * MIN); CK(!w.f.joinedWifi() && w.f.phase() == P::NotFound); w.wifiThere = true; w.to(70 * MIN); CK(w.f.online()); }
  title("course: scan with nothing saved turns the radio on and off again; never while joining; while online the connection stays");
  { World w; w.f.on = true; w.f.scan = true; w.to(MIN); CK(w.scans == 1 && w.starts == 1 && !w.radioOn && w.f.phase() == P::Off); }
  { World w; w.setUp(); w.joinTakes = 10 * SEC; w.to(5 * SEC); w.f.scan = true; w.to(9 * SEC); CK(w.scans == 0); w.to(20 * SEC); CK(w.scans == 1 && w.f.online()); w.f.scan = true; w.to(30 * SEC); CK(w.scans == 2 && w.f.online() && w.reaches == 1); }
  { World w; w.wifiThere = false; w.setUp(); w.joinTakes = 1000 * SEC; w.f.scan = true; w.f.next(0); w.to(MIN); CK(w.scans == 1); w.f.scan = true; w.to(2 * MIN); CK(w.scans == 2); }
  title("course: too warm = everything off, scan as well, and back by itself");
  { World w; w.setUp(); w.to(MIN); w.f.paused = true; w.f.scan = true; w.to(2 * MIN); CK(!w.radioOn && w.f.phase() == P::Off && w.scans == 0); w.f.scan = false; w.f.paused = false; w.to(3 * MIN); CK(w.f.online()); }
  title("course: new Wi-Fi or relay details, or forgetting them, while online");
  { World w; w.setUp(); w.to(MIN); w.f.newWifi(); w.to(MIN + 10 * SEC); CK(w.joins == 2 && w.reaches == 2 && w.f.online()); w.f.newRelay(); w.to(MIN + 20 * SEC); CK(w.joins == 2 && w.reaches == 3 && w.f.online()); w.f.haveRelay = w.f.haveWifi = false; w.to(2 * MIN); CK(!w.radioOn && w.f.phase() == P::Off); }
  title("course: a radio that does not start (no memory) is tried again after 5 s, 10 s ...");
  { World w; w.startFails = true; w.setUp(); w.to(10 * MIN); CK(w.starts >= 6 && w.starts <= 8 && w.joins == 0); w.startFails = false; w.to(20 * MIN); CK(w.f.online()); }
  title("course: late answers from the radio after leaving do no harm");
  { NetFsm f; f.joined(0); f.joinFailed(JoinFail::Other, 0); f.reached(Reached::Ok, 0); f.lostRelay(0); CK(f.dark() && !f.online()); f.on = f.haveWifi = true; CK(f.next(0) == NetDo::RadioOn); f.radioIsOn(true, 0); f.joined(0); CK(!f.joinedWifi()); CK(f.next(0) == NetDo::Join); f.reached(Reached::Ok, 0); CK(!f.online()); f.joined(1); CK(f.joinedWifi()); f.haveRelay = true; CK(f.next(2) == NetDo::Reach); f.reached(Reached::Stopped, 3); CK(f.next(3) == NetDo::Reach); }
}

static void textTests() {
  title("state text: byte for byte the CryptoKit vector, and the largest one still fits in 600 bytes sealed");
  Counters k; std::map<std::string, Json> m; for (auto &x : V["messages"].a) m[x["name"].s] = x;
  auto blocksOf = [](const Bytes &p) { std::map<int, Bytes> b; size_t i = 12 + 9 * p[11]; while (i + 2 <= p.size()) { b[p[i]] = Bytes(p.begin() + i + 2, p.begin() + i + 2 + p[i + 1]); i += 2 + p[i + 1]; } return b; };
  for (const char *name : {"state with all blocks", "largest state", "state while the clock is not set"}) {
    Bytes want = hex(m[name]["plaintext"].s); auto b = blocksOf(want); Counters c; for (int i = 0; i < want[11]; i++) { uint64_t v; memcpy(&v, &want[13 + 9 * i], 8); c.last[relayIndex(want[12 + 9 * i])] = v; }
    uint8_t out[STATE_MAX]; size_t n = stateText(out, m[name]["counter"].num(), want[8], want[9], (int8_t)want[10], c, [&](uint8_t cc, uint8_t *o, size_t room) -> size_t { auto it = b.find(cc); if (it == b.end() || it->second.size() > room) return 0; memcpy(o, it->second.data(), it->second.size()); return it->second.size(); });
    CK(Bytes(out, out + n) == want); CK(n + SEAL_EXTRA <= SEAL_MAX);
  }
  title("state text: blocks that do not fit are left out whole, the rest stays readable");
  for (size_t size : {1u, 60u, 100u, 200u, 255u, 300u}) { uint8_t out[STATE_MAX]; for (auto &l : k.last) l = 1; size_t n = stateText(out, 1, 0, 0, 0, k, [&](uint8_t cc, uint8_t *o, size_t room) -> size_t { if (size > room) return 0; memset(o, cc, size); return size; });
    CK(n <= STATE_MAX && out[11] == RELAY_CCS); size_t i = 12 + 9 * RELAY_CCS, count = 0; while (i + 2 <= n) { size_t len = out[i + 1]; CK(len == size && out[i + 2] == out[i]); i += 2 + len; count++; } CK(i == n && count == std::min<size_t>(sizeof STATE_CC, size > 255 ? 0 : (STATE_MAX - 12 - 9 * RELAY_CCS) / (size + 2))); }
  title("log text: 1 to 16 entries, as in the vectors");
  for (const char *name : {"log, 16 entries", "log, the rest and the end mark"}) { Bytes want = hex(m[name]["plaintext"].s); uint8_t out[LOG_MAX]; size_t n = logText(out, m[name]["counter"].num(), want.data() + 9, want[8]); CK(Bytes(out, out + n) == want); }
  { uint8_t out[LOG_MAX], e[17 * 12] = {}; CK(logText(out, 1, e, 0) == 0 && logText(out, 1, e, 17) == 0 && logText(out, 1, e, 16) == LOG_MAX); }
}

struct Wire {
  MqttSession s; Bytes sent; std::vector<std::pair<std::string, Bytes>> got; bool room = true, broken = false; ms_t now = 0; RelayDetails relay;
  static bool send(void *c, const uint8_t *d, size_t n) { Wire &w = *(Wire *)c; if (w.broken) return false; w.sent.insert(w.sent.end(), d, d + n); return true; }
  static bool message(void *c, const char *t, size_t nt, const uint8_t *d, size_t n) { Wire &w = *(Wire *)c; if (!w.room) return false; w.got.push_back({std::string(t, nt), Bytes(d, d + n)}); return true; }
  void start() { s.start({send, message, this}, K[0], relay, now); }
  Bytes take() { Bytes b = sent; sent.clear(); return b; }
  void hear(const Bytes &b) { Bytes copy = b; s.feed(copy.data(), copy.size(), now); }
  void login() { start(); take(); hear({0x20, 2, 0, 0}); take(); hear({0x90, 4, 0, 1, 1, 1}); }
};
static Bytes mqttText(const std::string &s) { return Bytes{(uint8_t)(s.size() >> 8), (uint8_t)s.size()} + txt(s); }
static Bytes packet(uint8_t head, const Bytes &body) { Bytes b{head}; size_t n = body.size(); do { uint8_t x = n & 127; n >>= 7; b.push_back((uint8_t)(x | (n ? 128 : 0))); } while (n); return b + body; }
static void mqttTests() {
  using Is = MqttSession::Is; const std::string T = K[0].t, top = "ck/" + T + "/c/05";
  title("MQTT: login and subscription are byte for byte as in the standard; clean session, 60 s, no last will");
  { Wire w; w.start(); CK(w.take() == packet(0x10, mqttText("MQTT") + Bytes{4, 0x02, 0, 60} + mqttText("c" + T.substr(0, 22)))); CK(w.s.is == Is::Connecting && !w.s.idle());
    w.hear({0x20, 2, 0, 0}); CK(w.take() == packet(0x82, Bytes{0, 1} + mqttText("ck/" + T + "/c/+") + Bytes{1} + mqttText("ck/" + T + "/x/+") + Bytes{1})); CK(w.s.is == Is::Subscribing); w.hear({0x90, 4, 0, 1, 1, 1}); CK(w.s.is == Is::Online && w.s.idle()); }
  auto fill = [](RelayDetails &r, const char *u, const char *p) { strcpy(r.user, u); strcpy(r.pass, p); r.nUser = (uint8_t)strlen(u); r.nPass = (uint8_t)strlen(p); };
  { Wire w; fill(w.relay, "me", "secret"); w.start(); CK(w.take() == packet(0x10, mqttText("MQTT") + Bytes{4, 0xC2, 0, 60} + mqttText("c" + T.substr(0, 22)) + mqttText("me") + mqttText("secret"))); }
  { Wire w; fill(w.relay, "me", ""); w.start(); CK(w.take()[9] == 0x82); } { Wire w; fill(w.relay, "", "secret"); w.start(); Bytes b = w.take(); CK(b[9] == 0xC2 && b.size() == 2u + b[1]); }
  { Wire w; fill(w.relay, std::string(40, 'u').c_str(), std::string(64, 'p').c_str()); w.start(); Bytes b = w.take(); CK(w.s.is == Is::Connecting && b[1] == (143 & 127) + 128 && b[2] == 1 && b.size() == 3 + 143); }
  title("MQTT: refused name, refused subscription, wrong order and nonsense end the connection");
  for (int code = 1; code <= 5; code++) { Wire w; w.start(); w.hear({0x20, 2, 0, (uint8_t)code}); CK(w.s.is == Is::Refused); }
  { Wire w; w.start(); w.hear({0x20, 2, 0, 0}); w.hear({0x90, 4, 0, 1, 1, 0x80}); CK(w.s.is == Is::Refused); } { Wire w; w.start(); w.hear({0x20, 2, 0, 0}); w.hear({0x90, 4, 0, 1, 0, 1}); CK(w.s.is == Is::Online); }
  for (Bytes b : {Bytes{0x20, 1, 0}, Bytes{0x20, 3, 0, 0, 0}, Bytes{0x90, 4, 0, 1, 1, 1}, Bytes{0xD0, 0, 0x20, 2, 0, 0, 0x20, 2, 0, 0}, Bytes{0x00, 0}, Bytes{0xF0, 0}, Bytes{0x10, 0}, Bytes{0x30, 5, 0, 1, 'a', 'b', 'c'}, Bytes{0x20, 0xFF, 0xFF, 0xFF, 0xFF, 1}, Bytes{0x20, 0xFF, 0xFF, 0x7F}}) { Wire w; w.start(); w.hear(b); CK(w.s.is == Is::Broken); }
  { Wire w; w.start(); w.hear({0x20, 2, 0, 0}); w.hear({0x90, 4, 0, 2, 1, 1}); CK(w.s.is == Is::Broken); } { Wire w; w.start(); w.hear({0x20, 2, 0, 0}); w.hear({0x90, 3, 0, 1, 1}); CK(w.s.is == Is::Broken); }
  title("MQTT: messages arrive whole however the bytes are cut, QoS 1 is confirmed, QoS 0 is not, also before the subscription answer");
  { Bytes pay(600); for (size_t i = 0; i < 600; i++) pay[i] = (uint8_t)i; Bytes in = packet(0x33, mqttText(top) + Bytes{0x12, 0x34} + pay) + packet(0x30, mqttText(top) + Bytes{1, 2}) + packet(0x3B, mqttText(top) + Bytes{0, 7});
    for (size_t cut : {1u, 2u, 3u, 7u, 64u, 1000u}) { Wire w; w.login(); w.take(); for (size_t i = 0; i < in.size(); i += cut) w.hear(Bytes(in.begin() + i, in.begin() + std::min(in.size(), i + cut))); CK(w.got.size() == 3 && w.got[0].first == top && w.got[0].second == pay && w.got[1].second == (Bytes{1, 2}) && w.got[2].second.empty()); CK(w.take() == (Bytes{0x40, 2, 0x12, 0x34, 0x40, 2, 0, 7})); CK(w.s.is == Is::Online); }
    Wire w; w.start(); w.hear({0x20, 2, 0, 0}); w.take(); w.hear(packet(0x33, mqttText(top) + Bytes{0, 9, 5})); CK(w.got.size() == 1 && w.take() == (Bytes{0x40, 2, 0, 9})); w.hear({0x90, 4, 0, 1, 1, 1}); CK(w.s.is == Is::Online); }
  title("MQTT: a message too long is dropped but confirmed, the next one is fine; QoS 2, no number and lengths past the end break off");
  { Wire w; w.login(); w.hear(packet(0x33, mqttText(top) + Bytes{0, 8} + Bytes(5000, 1)) + packet(0x32, mqttText(top) + Bytes{0, 9, 1})); CK(w.got.size() == 1 && w.got[0].second == Bytes{1}); CK(w.take() == (Bytes{0x40, 2, 0, 8, 0x40, 2, 0, 9}) && w.s.is == Is::Online); }
  for (Bytes b : {packet(0x34, mqttText(top) + Bytes{0, 9, 1}), packet(0x36, mqttText(top)), packet(0x32, mqttText(top) + Bytes{0, 0, 1}), packet(0x32, mqttText(top) + Bytes{1}), packet(0x30, Bytes{0xFF, 0xFF, 1}), packet(0x30, Bytes{0}), Bytes{0x30, 0}}) { Wire w; w.login(); w.hear(b); CK(w.s.is == Is::Broken && w.got.empty()); }
  { Wire w; w.login(); w.room = false; w.hear(packet(0x32, mqttText(top) + Bytes{0, 9, 1})); CK(w.take().empty() && w.s.is == Is::Online); }
  title("MQTT: publish with QoS 1, one at a time; no answer within 20 s means the connection is dead");
  { Wire w; w.login(); w.take(); std::string st = "ck/" + T + "/s"; uint8_t *p = w.s.reserve(st.data(), st.size(), 600, true); CK(p != nullptr); if (p) { memset(p, 0xAB, 600); w.s.publish(w.now); } Bytes b = w.take(); uint8_t hi = 0, lo = 2; CK(b == packet(0x33, mqttText(st) + Bytes{hi, lo} + Bytes(600, 0xAB)));
    CK(!w.s.idle() && !w.s.reserve(st.data(), st.size(), 10, false)); w.hear({0x40, 2, 0, 9}); CK(!w.s.idle()); w.hear({0x40, 2, hi, lo}); CK(w.s.idle()); CK(!w.s.reserve(st.data(), st.size(), 601, false));
    p = w.s.reserve(st.data(), st.size(), 1, false); CK(p != nullptr); if (p) { *p = 5; w.s.publish(w.now); } CK(w.take() == packet(0x32, mqttText(st) + Bytes{0, 3, 5})); w.now += 20 * SEC; w.s.tick(w.now); CK(w.s.is == Is::Online); w.now += 1; w.s.tick(w.now); CK(w.s.is == Is::Broken); }
  { Wire w; w.login(); std::string st = "ck/" + T + "/s"; bool zero = false; for (int i = 0; i < 70000; i++) { uint8_t *p = w.s.reserve(st.data(), st.size(), 0, false); if (!p) { CK(!"reserve"); break; } w.s.publish(0); Bytes b = w.take(); uint8_t h = b[b.size() - 2], l = b[b.size() - 1]; zero |= !h && !l; w.hear({0x40, 2, h, l}); } CK(!zero && w.s.idle()); }
  title("MQTT: a ping after 45 quiet seconds, always inside the 60 s promised; an answer missing for 20 s ends it; no login answer too");
  { Wire w; w.login(); w.take(); int pings = 0; ms_t last = 0; for (; w.now < 10 * MIN; w.now += 100) { w.s.tick(w.now); Bytes b = w.take(); if (!b.empty()) { CK(b == (Bytes{0xC0, 0})); pings++; CK(w.now - last <= 60 * SEC); last = w.now; w.hear({0xD0, 0}); } } CK(pings >= 12 && pings <= 14 && w.s.is == Is::Online);
    ms_t quiet = w.now; while (w.s.is == Is::Online && w.now < quiet + 5 * MIN) { w.s.tick(w.now); w.now += 100; } CK(w.s.is == Is::Broken && w.now - quiet <= 70 * SEC); }
  { Wire w; w.start(); w.now = 20001; w.s.tick(w.now); CK(w.s.is == Is::Broken); } { Wire w; w.start(); w.hear({0x20, 2, 0, 0}); w.now = 20001; w.s.tick(w.now); CK(w.s.is == Is::Broken); }
  title("MQTT: a dead socket is noticed in every step, and nothing is sent after the end");
  { Wire w; w.broken = true; w.start(); CK(w.s.is == Is::Broken); } { Wire w; w.start(); w.broken = true; w.hear({0x20, 2, 0, 0}); CK(w.s.is == Is::Broken); } { Wire w; w.login(); w.broken = true; w.hear(packet(0x32, mqttText(top) + Bytes{0, 9, 1})); CK(w.s.is == Is::Broken); w.broken = false; w.take(); w.s.tick(1000 * SEC); w.s.leave(0); CK(w.take().empty()); }
  { Wire w; w.login(); w.take(); w.s.leave(0); CK(w.take() == (Bytes{0xE0, 0}) && w.s.is == Is::Closed); w.hear({0xD0, 0}); w.login(); CK(w.s.is == Is::Online); }
  title("MQTT: random bytes and cut packets never run past a buffer");
  { std::mt19937 r(11); int alive = 0; for (int i = 0; i < 20000; i++) { auto w = std::make_unique<Wire>(); w->login(); Bytes b(r() % 900); for (auto &x : b) x = (uint8_t)(r() % 3 ? r() % 8 : r()); if (b.size() > 2) { b[0] = (uint8_t)(0x30 | r() % 16); } w->hear(b); alive += w->s.live(); } CK(alive > 0 && alive < 20000); }

  title("together: a sealed 'off' from the vectors goes through MQTT, the tag, the counters, and comes back in our sealed state");
  { std::map<std::string, Json> m; for (auto &x : V["messages"].a) m[x["name"].s] = x; Wire w; w.login(); w.take(); Counters c; c.use(K[0]); Bytes off = hex(m["off"]["sealed"].s); int acted = 0;
    for (int round = 0; round < 2; round++) { w.hear(packet(0x33, mqttText(top) + Bytes{0, (uint8_t)(round + 1)} + off)); auto &g = w.got.back(); char lane; uint8_t cc, plain[RELAY_PLAIN_MAX]; RelayCommand rc; CK(K[0].parse(g.first.data(), g.first.size(), lane, cc)); int n = openSealed(macOpen, K[0].down, g.first.data(), g.first.size(), g.second.data(), g.second.size(), plain, sizeof plain); CK(n > 0); acted += judge(lane, cc, plain, (size_t)n, c, false, 0, rc) == Verdict::Accept; }
    CK(acted == 1); w.take(); char t[TOPIC_MAX + 1]; size_t nt = K[0].topic(t, "/s"); uint8_t text[STATE_MAX]; size_t n = stateText(text, 77, 2, 0, -50, c, [](uint8_t, uint8_t *, size_t) { return (size_t)0; }); uint8_t nonce[12] = {1}; uint8_t *p = w.s.reserve(t, nt, n + SEAL_EXTRA, true); CK(p && sealInto(macSeal, K[0].up, nonce, t, nt, text, n, p) == n + SEAL_EXTRA); w.s.publish(0);
    Bytes b = w.take(); uint8_t back[STATE_MAX]; size_t at = 2 + 2 + nt + 2; int k = openSealed(macOpen, K[0].up, t, nt, b.data() + at, b.size() - at, back, sizeof back); CK(k == (int)n && back[8] == 2 && back[11] == 1 && back[12] == 0x05); uint64_t last; memcpy(&last, back + 13, 8); CK(last == m["off"]["counter"].num()); }
}

int main(int argc, char **argv) {
  std::ifstream f(argc > 1 ? argv[1] : "relay_vectors.json"); std::stringstream ss; ss << f.rdbuf(); std::string all = ss.str(); const char *p = all.c_str();
  if (all.empty()) { printf("relay_vectors.json is missing\n"); return 2; }
  V = parseJson(p); if (V["keys"].a.size() != 2 || V["messages"].a.empty()) { printf("relay_vectors.json can not be read\n"); return 2; }
  vectorTests(); gateTests(); commandTests(); ruleTests(); courseTests(); textTests(); mqttTests();
  printf("%d checks, %d failed\n", checks, failed);
  return failed ? 1 : 0;
}

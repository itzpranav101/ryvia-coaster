#include "../stubs/chip.h"
#include "../../src/net.cpp"
#define main packetTestsMain
#include "net_tests.cpp"
#undef main
#include "../stubs/world.h"

struct Desk { std::vector<std::pair<int, Bytes>> done; Bytes state; std::vector<Bytes> lists, notes; std::map<int, Bytes> chars; uint8_t away = 0; } desk;
static const net::Hooks HOOKS = {[](uint8_t cc, uint8_t *o, size_t room) -> size_t { auto &b = desk.chars[cc]; if (b.size() > room) return 0; if (!b.empty()) memcpy(o, b.data(), b.size()); return b.size(); }, [](uint8_t cc, const uint8_t *d, size_t n) { desk.done.push_back({cc, Bytes(d, d + n)}); if (cc == 5) CK(flash.count("netno/last") && !memcmp(flash["netno/last"].data(), &net::counters, sizeof net::counters)); if (cc == 5 && *d == 7) desk.away = 2; },
  [](const uint8_t *d, size_t n, bool keep) { if (keep) { desk.state = Bytes(d, d + n); desk.notes.push_back(desk.state); } else desk.lists.push_back(Bytes(d, d + n)); }, [] { return desk.away; }, []() -> uint8_t { return 1; }, [](int64_t ms) { clockOff = ms - T; }};
static int maxWritesPerPass = 0;
static void run(int64_t len, std::function<void()> each = nullptr) { for (int64_t end = T + len; T < end;) { house.step(); int w0 = flashWrites; if (each) each(); net::tick(T, chipC, true, chipC >= 70); maxWritesPerPass = std::max(maxWritesPerPass, flashWrites - w0); pauseMs(5); } }
static void cmd(const Bytes &b) { net::command(b.data(), b.size(), T, 1); }
static int phase() { return desk.state.size() > 1 ? desk.state[1] : -1; } static int flags() { return desk.state[3]; }
int main() { openWorld();
  Bytes key(32); for (int i = 0; i < 32; i++) key[i] = (uint8_t)i; RelayKeys k; k.derive(macHmac, key.data()); std::string T1 = std::string("ck/") + k.t;
  desk.chars[1] = Bytes(24, 1); desk.chars[2] = Bytes(22, 2); desk.chars[0x0f] = Bytes(128, 3); desk.chars[0x10] = Bytes(66, 4); desk.chars[0x11] = Bytes(40, 5); desk.chars[0x0a] = Bytes(12, 0); desk.chars[0x0b] = {0, 5}; desk.chars[0x0c] = txt("Desk");

  title("net.cpp: nothing saved = no radio, no task"); net::begin(HOOKS, 0); run(5000); CK(phase() == 0 && flags() == 0 && tasksMade == 0 && house.inits == 0 && !net::radioOn());
  title("net.cpp: scan with nothing saved, list, radio off again");
  house.add("Home", -50, WIFI_AUTH_WPA2_PSK); house.add("Cafe", -70, WIFI_AUTH_OPEN); house.add("Office", -40, WIFI_AUTH_WPA2_ENTERPRISE); house.add("Home", -80, WIFI_AUTH_WPA2_PSK); house.add("", -20, WIFI_AUTH_WPA2_PSK); house.add("Old", -60, WIFI_AUTH_WEP);
  cmd({1}); run(10000); CK(desk.lists.size() == 4 && desk.lists[0] == (Bytes{1, 0, 4, (uint8_t)-40, 2, 6} + txt("Office")) && desk.lists[1] == (Bytes{1, 1, 4, (uint8_t)-50, 1, 4} + txt("Home")) && desk.lists[2][4] == 3 && desk.lists[3][4] == 0); CK(!net::radioOn() && !house.inited && wake[1] < 0 && phase() == 0);
  desk.lists.clear(); house.seen.clear(); cmd({1}); run(10000); CK(desk.lists.size() == 1 && desk.lists[0] == (Bytes{1, 0, 0, 0, 0, 0}));

  title("net.cpp: details wait for the button; after 60 s they are gone, with a press they act and are saved");
  Bytes wifi = Bytes{2} + lv("Home") + lv("12345678"), rel = relayOp(8883, "relay.test", "me", "topsecret", key);
  cmd(wifi); CK(flags() == 4 && net::askedAt() == T); run(61000); net::button(T); CK(flags() == 0 && net::askedAt() < 0 && flash.empty() && Bytes(net::asked.wifi.pass, net::asked.wifi.pass + 64) == Bytes(64, 0));
  cmd(wifi); cmd(rel); CK(flags() == 4); run(5000); CK(tasksMade == 2 && flash.empty()); net::button(T); CK(net::askedAt() < 0); CK(flags() == 3);
  bool sawRadioFirst = false; int64_t radioAt = -1; run(12000, [&] { if (net::radioOn() && radioAt < 0) { radioAt = T; sawRadioFirst = !house.started; } });
  CK(sawRadioFirst); CK(phase() == 3 && net::online() && far.host == "relay.test" && far.port == 8883); CK(house.power <= 44 && house.fullPowerJoins == 0); CK(flash.count("net/wifi") && flash.count("net/relay") && flash["net/wifi"] == wifi && flash["net/relay"] == rel); CK(maxWritesPerPass <= 1);
  { std::vector<int> ph; for (auto &n : desk.notes) if (ph.empty() || ph.back() != n[1]) ph.push_back(n[1]); CK((ph == std::vector<int>{0, 1, 2, 3})); } CK((int8_t)desk.state[2] == -55 && Bytes(desk.state.begin() + 5, desk.state.end()) == txt("Home"));
  CK(Bytes(net::newKey, net::newKey + 32) == Bytes(32, 0) && Bytes(net::wish.relay.key, net::wish.relay.key + 32) == Bytes(32, 0));

  title("net.cpp: the state arrives sealed, on connect, once a minute, and at most once a second when things change");
  { Bytes s = lastState(k); CK(s.size() > 12 && s[8] == 0 && s[9] == 1 && (int8_t)s[10] == -55 && s[11] == 0); uint64_t c; memcpy(&c, s.data(), 8); CK(c / 1000 >= 1798761600 && c / 1000 <= unixNow()); }
  { size_t n = relay.stateAt.size(); run(180000); CK(relay.stateAt.size() - n == 3); n = relay.stateAt.size(); run(10000, [] { net::changed(); }); CK(relay.stateAt.size() - n >= 9 && relay.stateAt.size() - n <= 11); for (size_t i = 1; i < relay.stateAt.size(); i++) CK(relay.stateAt[i] - relay.stateAt[i - 1] >= 900); desk.chars[0x0b] = {1, 9}; run(1500); Bytes s = lastState(k); const Bytes part{0x0b, 2, 1, 9}; CK(std::search(s.begin(), s.end(), part.begin(), part.end()) != s.end()); }

  title("net.cpp: messages act once; replayed, expired, foreign and refused ones do not; control is saved before it acts");
  Bytes off = sealed(k, T1 + "/c/05", {7}, 0); relay.send(T1 + "/c/05", off, true); run(300); CK(desk.done.size() == 1 && desk.done[0].first == 5 && desk.done[0].second == Bytes{7}); { Counters c; memcpy(&c, flash["netno/last"].data(), sizeof c); CK(c.last[relayIndex(5)] == cnt); }
  run(1500); { Bytes s = lastState(k); CK(s[8] == 2 && s[11] == 1 && s[12] == 5); }
  relay.send(T1 + "/c/05", off, false); relay.send(T1 + "/x/05", sealed(k, T1 + "/x/05", {3}, unixNow() - 5), false); relay.send(T1 + "/x/05", sealed(k, T1 + "/x/05", {1}, unixNow() + 30), false); relay.send(T1 + "/x/0e", sealed(k, T1 + "/x/0e", {4}, unixNow() + 30), false); relay.send(T1 + "/c/05", Bytes(50, 1), false); relay.send(T1 + "/x/05", off, false); relay.send("ck/other/c/05", off, false); run(1000); CK(desk.done.size() == 1);
  relay.send(T1 + "/x/05", sealed(k, T1 + "/x/05", {3}, unixNow() + 30), false); run(300); CK(desk.done.size() == 2 && desk.done[1].second == Bytes{3});
  { int before = relay.acks; for (int i = 0; i < 30; i++) relay.send(T1 + "/c/0b", sealed(k, T1 + "/c/0b", {1, (uint8_t)(i + 1)}, 0), true); run(3000); CK(desk.done.size() == 32 && desk.done.back().second == (Bytes{1, 30})); CK(relay.acks - before == 30); }

  title("net.cpp: the log goes out in parts, one at a time, not kept by the relay");
  { uint8_t e[16 * 12]; memset(e, 7, sizeof e); size_t n = relay.heard.size(); CK(net::sendLog(e, 16)); int more = 0; run(3000, [&] { if (more < 3 && net::sendLog(e, more == 2 ? 1 : 16)) more++; }); int logs = 0; for (size_t i = n; i < relay.heard.size(); i++) if (relay.heard[i].first == T1 + "/l") { auto &h = relay.heard[i]; uint8_t o[STATE_MAX]; int len = openSealed(macOpen, k.up, h.first.data(), h.first.size(), h.second.data(), h.second.size(), o, sizeof o); logs++; CK(len == 9 + o[8] * 12 && o[8] == (logs == 4 ? 1 : 16)); } CK(logs == 4); CK(!net::sendLog(e, 17) && !net::sendLog(e, 0)); }

  title("net.cpp: relay gone and back, Wi-Fi gone and back; kept messages come again and do nothing");
  { int opens = far.opens; size_t did = desk.done.size(); far.open = false; far.there = false; run(4000); CK(phase() == 2 || phase() == 7); run(30000); CK(phase() == 7 && !net::online()); uint8_t e[12] = {}; CK(!net::sendLog(e, 1)); far.there = true; run(60000); CK(phase() == 3 && far.opens == opens + 1 && desk.done.size() == did);
    house.there = false; house.drop(200); run(3000); CK(phase() == 1); run(20000); CK(phase() == 5); house.there = true; run(60000); CK(phase() == 3 && desk.done.size() == did && tlsLive == 1); }
  title("net.cpp: a relay that stops answering is noticed and left"); { relay.ackStates = false; int opens = far.opens; run(90000); CK(far.opens > opens); relay.ackStates = true; run(40000); CK(phase() == 3); }
  title("net.cpp: certificate not good or name refused = refused, and slower and slower"); { far.badCert = true; far.open = false; run(30000); run(60000); CK(phase() == 6); far.badCert = false; far.refuse = 5; run(60000); CK(phase() == 6); far.refuse = 0; run(200000); CK(phase() == 3); }
  title("net.cpp: scan while online keeps the connection"); { int opens = far.opens; desk.lists.clear(); house.add("Home", -50, WIFI_AUTH_WPA2_PSK); cmd({1}); run(5000); CK(desk.lists.size() == 1 && phase() == 3 && far.opens == opens && house.inits - house.deinits == 1); }

  title("net.cpp: too warm = off and all memory back, later on again by itself; a scan meanwhile finds nothing");
  chipC = 66; run(59000); CK(phase() == 3); run(3000); CK(phase() == 0 && (flags() & 8) && !house.inited && !net::radioOn() && net::w == nullptr && relay.bye); desk.lists.clear(); cmd({1}); run(1000); CK(desk.lists.size() == 1 && desk.lists[0][2] == 0); chipC = 60; run(60000); CK(phase() == 0); chipC = 50; run(10000); CK(phase() == 3 && !(flags() & 8));
  title("net.cpp: off and on by op 5, details kept, also over a restart");
  cmd({5, 0}); run(2000); CK(phase() == 0 && flags() == 3 && net::w == nullptr && tlsLive == 0 && keysIn.empty()); CK(flash["net/on"] == Bytes{0}); cmd({5, 1}); run(10000); CK(phase() == 3 && flash["net/on"] == Bytes{1});
  title("net.cpp: too little memory = no try and no crash; enough again = online"); { cmd({5, 0}); run(2000); int inits = house.inits; freeHeap = 100000; cmd({5, 1}); run(20000); CK(house.inits == inits && phase() == 1); freeHeap = 190000; bigPiece = 12000; run(20000); CK(phase() == 7 && house.joined); bigPiece = 110000; run(60000); CK(phase() == 3); }
  title("net.cpp: wrong password; the old one is not put back"); { cmd(Bytes{2} + lv("Home") + lv("wrongwrong")); CK(phase() == 3); net::button(T); run(15000); CK(phase() == 4); cmd(wifi); net::button(T); run(12000); CK(phase() == 3); }
  title("net.cpp: forget needs its own press, wipes flash and memory, keeps only the counters"); { run(61000); cmd({4}); run(1000); CK(phase() == 3); net::button(T); run(3000); CK(phase() == 0 && flags() == 0 && desk.state.size() == 5 && !flash.count("net/wifi") && !flash.count("net/relay") && !flash.count("net/on") && flash.count("netno/last"));
    CK(Bytes((uint8_t *)&net::wish.wifi, (uint8_t *)&net::wish.wifi + sizeof net::wish.wifi) == Bytes(sizeof net::wish.wifi, 0) && Bytes((uint8_t *)&net::wish.keys, (uint8_t *)&net::wish.keys + sizeof net::wish.keys) == Bytes(sizeof net::wish.keys, 0) && keysIn.empty());
    size_t did = desk.done.size(); cmd(wifi); cmd(rel); net::button(T); run(15000); CK(phase() == 3 && desk.done.size() == did);
    cmd(relayOp(443, "relay.two", "", "", Bytes(32, 9))); net::button(T); run(8000); CK(phase() == 3 && far.host == "relay.two" && far.port == 443); }
  title("net.cpp: messages of a relay that is just being forgotten do not reach the new one"); { cmd(rel); net::button(T); run(8000); CK(phase() == 3); size_t did = desk.done.size(); relay.send(T1 + "/c/05", sealed(k, T1 + "/c/05", {6}, 0), true); pauseMs(60); cmd({4}); net::button(T); run(3000); CK(desk.done.size() == did && phase() == 0); }
  title("net.cpp: what the relay handed over before Wi-Fi went off is still carried out"); { cmd(wifi); cmd(rel); net::button(T); run(15000); CK(phase() == 3); size_t did = desk.done.size(); for (int i = 0; i < 6; i++) relay.send(T1 + "/x/05", sealed(k, T1 + "/x/05", {3}, unixNow() + 30), false); pauseMs(200); cmd({5, 0}); pauseMs(500); CK(net::w && net::w->gone); run(1000); CK(desk.done.size() == did + 6 && !net::w); cmd({5, 1}); }
  title("net.cpp: a crash restart holds Wi-Fi back for a minute"); { cmd(wifi); cmd(rel); net::button(T); run(100); net::holdUntil = T + 60000; run(50000); CK(phase() == 0 && !house.inited); run(30000); CK(phase() == 3); }
  title("net.cpp: a router that throws us out again and again is asked less and less"); { int j = house.joins; run(1200000, [] { if (house.joined) house.drop(2); }); int n = house.joins - j; printf("   (%d joins in 20 min)\n", n); CK(n >= 5 && n <= 14); run(400000); CK(phase() == 3); }
  title("net.cpp: never full power while a relay connection is up"); CK(house.power == 44 && !house.tooLoud);
  title("net.cpp: serial output never holds the password, the key or the name of the network"); for (const char *s : {"12345678", "topsecret", "wrongwrong", "Home", "000102", (const char *)k.t}) CK(Serial.all.find(s) == std::string::npos);
  printf("%d checks, %d failed, simulated %.1f min, tasks %d, radio starts %d stops %d, flash writes %d\n", checks, failed, T / 60000.0, tasksMade, house.inits, house.deinits, flashWrites); fflush(stdout); _exit(failed != 0);
}

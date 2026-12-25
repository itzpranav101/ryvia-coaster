#pragma once
#include "chip.h"
int64_t T = 0, clockOff = 0; Pins pins; SerialPort Serial; Esp ESP; int resetReason = ESP_RST_POWERON, suspended = 0, notified = 0, passMs = 5, flashWrites = 0, tlsLive = 0; float chipC = 45; bool grew = false, torn = false, radioFull = false; std::function<void()> onePass;
std::vector<std::unique_ptr<esp_timer>> cutoffs; std::vector<std::unique_ptr<Q>> allQueues; std::vector<std::unique_ptr<Client>> clients; size_t freeHeap = 190000, bigPiece = 110000; std::map<std::string, std::vector<uint8_t>> flash; std::vector<std::string> spaces;
const char *WIFI_EVENT = "w", *IP_EVENT = "i"; House house; Far far;

std::mutex mu; std::condition_variable cv; int running = 0; int64_t wake[2] = {0, -1}; std::thread::id netId; int tasksMade = 0; struct Ended {};
static int me() { return std::this_thread::get_id() == netId ? 1 : 0; }
static void giveWay() {
  int next = wake[1] < 0 ? 0 : wake[0] < 0 ? 1 : wake[1] < wake[0] ? 1 : 0; if (wake[next] > T) T = wake[next];
  running = next; cv.notify_all();
}
void pauseMs(int64_t n) { std::unique_lock<std::mutex> l(mu); int m = me(); wake[m] = T + n; giveWay(); cv.wait(l, [&] { return running == m; }); }
int xTaskCreate(void (*f)(void *), const char *name, uint32_t, void *p, int, TaskHandle_t *) {
  if (strcmp(name, "net")) return pdPASS;
  std::unique_lock<std::mutex> l(mu); tasksMade++; wake[1] = T;
  std::thread([f, p] { { std::unique_lock<std::mutex> k(mu); netId = std::this_thread::get_id(); cv.notify_all(); cv.wait(k, [] { return running == 1; }); } try { f(p); } catch (Ended &) {} }).detach();
  cv.wait(l, [] { return netId != std::thread::id(); }); return pdPASS;
}
void vTaskDelete(void *) { { std::unique_lock<std::mutex> l(mu); wake[1] = -1; netId = std::thread::id(); running = 0; cv.notify_all(); } throw Ended{}; }

bool rmtWrite(int, rmt_data_t *d, size_t n, uint32_t) {
  pins.frames++; for (size_t i = 0; i < n / 24; i++) { uint32_t w = 0; for (int b = 0; b < 24; b++) w = w << 1 | (d[i * 24 + b].duration0 > 9); pins.leds[i] = (w >> 8 & 0xFF) << 16 | (w >> 16) << 8 | (w & 0xFF); }
  return true;
}
extern "C" int __real_esp_bt_controller_init(esp_bt_controller_config_t *) { return 0; }

static std::map<uint32_t, Bytes> keysIn; static uint32_t keyNo = 0;
int psa_import_key(const psa_key_attributes_t *, const uint8_t *k, size_t n, psa_key_id_t *id) { *id = ++keyNo; keysIn[*id] = Bytes(k, k + n); return 0; } int psa_destroy_key(psa_key_id_t id) { keysIn.erase(id); return 0; }
int psa_mac_compute(psa_key_id_t id, int, const uint8_t *d, size_t n, uint8_t *o, size_t, size_t *g) { macHmac(keysIn[id].data(), keysIn[id].size(), d, n, o); *g = 32; return 0; }
int psa_aead_decrypt(psa_key_id_t id, int, const uint8_t *no, size_t, const uint8_t *a, size_t na, const uint8_t *d, size_t n, uint8_t *o, size_t, size_t *g) { *g = n - 16; return macOpen(keysIn[id].data(), no, a, na, d, n, o) ? 0 : -1; }
int psa_aead_encrypt(psa_key_id_t id, int, const uint8_t *no, size_t, const uint8_t *a, size_t na, const uint8_t *d, size_t n, uint8_t *o, size_t, size_t *g) { *g = n + 16; macSeal(keysIn[id].data(), no, a, na, d, n, o); return 0; }

void House::step() {
  for (auto &c : cutoffs) if (c->due >= 0 && T >= c->due) { c->due = -1; c->cb(nullptr); }
  if (sntpAt >= 0 && T >= sntpAt && joined) { int64_t now = realTime + T; timeval v{(time_t)(now / 1000), (suseconds_t)(now % 1000 * 1000)}; sntp_sync_time(&v); answers++; sntpAt = T + 3 * 3600000; }
  if (joined && ipAt >= 0 && T >= ipAt) { ipAt = -1; cb(nullptr, IP_EVENT, IP_EVENT_STA_GOT_IP, nullptr); }
  if (joined && T > joinedAt + 200 && power > 44) tooLoud++;
  if (eventAt < 0 || T < eventAt) return;
  eventAt = -1; auto no = [&](uint8_t why) { wifi_event_sta_disconnected_t e{why}; cb(nullptr, WIFI_EVENT, WIFI_EVENT_STA_DISCONNECTED, &e); };
  if (!there || trySsid != ssid) { no(201); return; }
  if (tryPass != pass) { no(15); return; }
  joined = true; power = 80;
  joinedAt = T; ipAt = T + 800; cb(nullptr, WIFI_EVENT, WIFI_EVENT_STA_CONNECTED, nullptr);
}
void House::drop(int reason) { joined = false; far.open = false; wifi_event_sta_disconnected_t e{(uint8_t)reason}; cb(nullptr, WIFI_EVENT, WIFI_EVENT_STA_DISCONNECTED, &e); }
int esp_wifi_init(const wifi_init_config_t *) { if (house.inited) abort(); house.inited = true; house.inits++; return 0; }
int esp_wifi_deinit() { if (house.inited) house.deinits++; house.inited = house.started = house.joined = false; house.eventAt = -1; house.power = 80; return 0; }
int esp_wifi_start() { house.started = true; return 0; }
int esp_wifi_connect() { if (!house.started || house.joined) abort(); house.joins++; if (house.power > 44) house.fullPowerJoins++; house.eventAt = T + 1500; return 0; }
int esp_wifi_disconnect() { if (!house.started) return 1; house.eventAt = -1; house.joined = false; wifi_event_sta_disconnected_t e{8}; house.cb(nullptr, WIFI_EVENT, WIFI_EVENT_STA_DISCONNECTED, &e); return 0; }
int esp_wifi_scan_start(const wifi_scan_config_t *, bool) { if (!house.started || house.eventAt >= 0) abort(); house.scans++; house.next = 0; pauseMs(2500); return 0; }

int esp_tls_conn_new_async(const char *h, int, int port, const esp_tls_cfg_t *c, esp_tls_t *t) { if (!c->crt_bundle_attach || !house.joined) return -1; if (++t->steps < 20) return 0; far.host = h; far.port = port; if (!far.there || far.badCert) return -1; far.open = true; far.opens++; far.toCoaster.clear(); return 1; }
ssize_t esp_tls_conn_read(esp_tls_t *, void *d, size_t n) { if (!far.open) return 0; if (far.toCoaster.empty()) return ESP_TLS_ERR_SSL_WANT_READ; n = std::min({n, far.toCoaster.size(), (size_t)97}); memcpy(d, far.toCoaster.data(), n); far.toCoaster.erase(far.toCoaster.begin(), far.toCoaster.begin() + n); return (ssize_t)n; }
ssize_t esp_tls_conn_write(esp_tls_t *, const void *d, size_t n) { if (!far.open) return -1; n = std::min(n, (size_t)200); far.hear((const uint8_t *)d, n); return (ssize_t)n; }
int mockSelect(timeval *t) { if (far.toCoaster.empty() && far.open) pauseMs(t->tv_usec / 1000); return !far.toCoaster.empty() || !far.open; }
struct Relay {
  MqttReader in; std::map<std::string, Bytes> kept; std::vector<std::pair<std::string, Bytes>> heard; std::vector<int64_t> stateAt; Bytes login; uint16_t pid = 100; bool subscribed = false, bye = false; int acks = 0; bool ackStates = true;
  void out(const Bytes &b) { far.toCoaster.insert(far.toCoaster.end(), b.begin(), b.end()); }
  void deliver(const std::string &t, const Bytes &p, bool retain) { pid++; out(packet((uint8_t)(0x32 | retain), mqttText(t) + Bytes{(uint8_t)(pid >> 8), (uint8_t)pid} + p)); }
  void send(const std::string &t, const Bytes &p, bool keep) { if (keep) kept[t] = p; if (far.open && subscribed) deliver(t, p, false); }
  void take(const uint8_t *d, size_t n) {
    for (; n; n--) if (auto g = in.feed(*d++); g == MqttReader::Bad) CK(!"bad packet from the coaster"); else if (g == MqttReader::Packet) {
      Bytes b(in.d, in.d + in.n);
      switch (in.head >> 4) {
        case 1: login = b; subscribed = false; out({0x20, 2, 0, (uint8_t)far.refuse}); break;
        case 8: subscribed = true; out({0x90, 4, b[0], b[1], 1, 1}); for (auto &k : kept) deliver(k.first, k.second, true); break;
        case 3: { size_t nt = b[0] << 8 | b[1]; std::string t(b.begin() + 2, b.begin() + 2 + nt); heard.push_back({t, Bytes(b.begin() + 4 + nt, b.end())}); if (in.head & 1) CK(t.back() == 's'); if (t.back() == 's') { CK(in.head & 1); stateAt.push_back(T); } if (ackStates) out({0x40, 2, b[2 + nt], b[3 + nt]}); break; }
        case 4: acks++; break; case 12: out({0xD0, 0}); break; case 14: bye = true; break; default: CK(!"unexpected packet");
      }
    }
  }
} relay;
static void openWorld() { setvbuf(stdout, nullptr, _IOLBF, 0); far.hear = [](const uint8_t *d, size_t n) { relay.take(d, n); }; }

static uint64_t cnt = 1798761600000ULL;
static uint32_t unixNow() { return (uint32_t)mockTime(nullptr); }
static Bytes sealed(const RelayKeys &k, const std::string &topic, const Bytes &body, uint32_t notAfter, uint64_t c = 0) { Bytes p = plainText(c ? c : ++cnt, notAfter, body), o(p.size() + SEAL_EXTRA); uint8_t n[12]; arc4random_buf(n, 12); sealInto(macSeal, k.down, n, topic.data(), topic.size(), p.data(), p.size(), o.data()); return o; }
static Bytes unsealed(const RelayKeys &k, const std::pair<std::string, Bytes> &h) { uint8_t o[STATE_MAX]; int n = openSealed(macOpen, k.up, h.first.data(), h.first.size(), h.second.data(), h.second.size(), o, sizeof o); return n < 0 ? Bytes{} : Bytes(o, o + n); }
static Bytes lastState(const RelayKeys &k) { for (size_t i = relay.heard.size(); i-- > 0;) if (relay.heard[i].first == "ck/" + std::string(k.t) + "/s") return unsealed(k, relay.heard[i]); return {}; }

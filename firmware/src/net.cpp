#include "net.h"
#include <Arduino.h>
#include <esp_crt_bundle.h>
#include <esp_event.h>
#include <esp_heap_caps.h>
#include <esp_netif.h>
#include <esp_netif_sntp.h>
#include <esp_random.h>
#include <esp_sntp.h>
#include <esp_timer.h>
#include <esp_tls.h>
#include <esp_wifi.h>
#include <freertos/queue.h>
#include <lwip/sockets.h>
#include <new>
#include <nvs.h>
#include <psa/crypto.h>
#include <sys/time.h>

namespace net {
namespace {
ms_t ms() { return esp_timer_get_time() / 1000; }
bool clockSet() { return time(nullptr) > 1700000000; }
int64_t ownMs() { timeval t; gettimeofday(&t, nullptr); return t.tv_sec * 1000LL + t.tv_usec / 1000; }
RelayClock relayClock;
uint64_t counterMs() { const ms_t up = ms(); return (uint64_t)(clockSet() ? relayClock.at(ownMs(), up) : up); }

struct PsaKey {
  psa_key_id_t id = 0; bool ok;
  PsaKey(const uint8_t *k, size_t n, psa_key_type_t type, psa_key_usage_t use, psa_algorithm_t alg) {
    psa_key_attributes_t a = PSA_KEY_ATTRIBUTES_INIT; psa_set_key_type(&a, type); psa_set_key_usage_flags(&a, use); psa_set_key_algorithm(&a, alg);
    ok = psa_import_key(&a, k, n, &id) == PSA_SUCCESS;
  }
  ~PsaKey() { if (ok) psa_destroy_key(id); }
};
bool hmac(const uint8_t *key, size_t nKey, const uint8_t *d, size_t n, uint8_t out[32]) {
  const psa_algorithm_t alg = PSA_ALG_HMAC(PSA_ALG_SHA_256); PsaKey k(key, nKey, PSA_KEY_TYPE_HMAC, PSA_KEY_USAGE_SIGN_MESSAGE, alg); size_t got = 0;
  return k.ok && psa_mac_compute(k.id, alg, d, n, out, 32, &got) == PSA_SUCCESS && got == 32;
}
bool gcmOpen(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad, size_t nAad, const uint8_t *d, size_t n, uint8_t *plain) {
  PsaKey k(key, 32, PSA_KEY_TYPE_AES, PSA_KEY_USAGE_DECRYPT, PSA_ALG_GCM); size_t got = 0;
  return k.ok && psa_aead_decrypt(k.id, PSA_ALG_GCM, nonce, 12, aad, nAad, d, n, plain, n - SEAL_TAG, &got) == PSA_SUCCESS && got == n - SEAL_TAG;
}
bool gcmSeal(const uint8_t key[32], const uint8_t nonce[12], const uint8_t *aad, size_t nAad, const uint8_t *plain, size_t n, uint8_t *out) {
  PsaKey k(key, 32, PSA_KEY_TYPE_AES, PSA_KEY_USAGE_ENCRYPT, PSA_ALG_GCM); size_t got = 0;
  return k.ok && psa_aead_encrypt(k.id, PSA_ALG_GCM, nonce, 12, aad, nAad, plain, n, out, n + SEAL_TAG, &got) == PSA_SUCCESS && got == n + SEAL_TAG;
}

struct Wish {
  bool on = true, haveWifi = false, haveRelay = false, paused = false; uint8_t wifiNo = 0, relayNo = 0, scanNo = 0;
  WifiDetails wifi; RelayDetails relay; RelayKeys keys;
};
struct In { char lane; uint8_t cc, n, relayNo, d[RELAY_PLAIN_MAX]; };
struct State { uint16_t n; uint8_t d[STATE_MAX]; };
struct Log { uint16_t n; uint8_t d[LOG_MAX]; };
template <class T, int N> struct Box {
  QueueHandle_t q; StaticQueue_t head; uint8_t room[N * sizeof(T)];
  void begin() { q = xQueueCreateStatic(N, sizeof(T), room, &head); }
  bool put(const T &v, uint32_t waitMs = 0) { return xQueueSend(q, &v, pdMS_TO_TICKS(waitMs)) == pdTRUE; }
  void replace(const T &v) { xQueueOverwrite(q, &v); }
  bool take(T &v) { return xQueueReceive(q, &v, 0) == pdTRUE; }
  bool peek(T &v) { return xQueuePeek(q, &v, 0) == pdTRUE; }
  bool isEmpty() { return !uxQueueMessagesWaiting(q); }
  bool full() { return !uxQueueSpacesAvailable(q); }
  void empty() { xQueueReset(q); }
};

constexpr size_t TLS_RECORD = 16717 + 64, HEAP_FOR_TLS = 2 * TLS_RECORD + 4500 + 10000 + 12000, HEAP_FOR_WIFI = 6952 + 8192 + 35000 + 8000 + HEAP_FOR_TLS;
constexpr uint32_t STACK = 8192;
struct Work {
  Box<Wish, 1> wish; Box<In, 6> in; Box<State, 1> state; Box<Log, 1> log;
  Wish now, look; State sendState; Log sendLogText; State build; In got; MqttSession mqtt; uint8_t rx[256]; FoundList found; int rejected = 0;
  volatile bool foundReady = false, isOnline = false, gone = false; volatile NetPhase phase = NetPhase::Off; volatile int8_t rssi = 0;
};
static_assert(sizeof(Work) <= 6952, "correct the table above");
Work *w = nullptr;
TaskHandle_t loopTask = nullptr;
volatile bool radio = false;
struct Heard { int64_t unixMs; ms_t at; };
Box<Heard, 1> heard;

esp_netif_t *sta = nullptr; esp_event_handler_instance_t onWifi, onIp;
volatile bool evIp = false, evLost = false, evJoined = false; volatile uint8_t evReason = 0;
void onEvent(void *, esp_event_base_t base, int32_t id, void *d) {
  if (base == WIFI_EVENT && id == WIFI_EVENT_STA_CONNECTED) evJoined = true;
  else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) { evReason = ((wifi_event_sta_disconnected_t *)d)->reason; evLost = true; }
  else if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) evIp = true;
  else if (base == IP_EVENT && id == IP_EVENT_STA_LOST_IP) { evReason = 0; evLost = true; }
}
static_assert(WIFI_REASON_MIC_FAILURE == 14 && WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT == 15 && WIFI_REASON_NO_AP_FOUND == 201 && WIFI_REASON_AUTH_FAIL == 202 && WIFI_REASON_HANDSHAKE_TIMEOUT == 204 &&
              WIFI_REASON_NO_AP_FOUND_W_COMPATIBLE_SECURITY == 210 && WIFI_REASON_NO_AP_FOUND_IN_AUTHMODE_THRESHOLD == 211 && WIFI_REASON_NO_AP_FOUND_IN_RSSI_THRESHOLD == 212, "joinFail() in net_packets.h");
void clearEvents() { evIp = false; evLost = false; evJoined = false; }
bool limitPower() { int8_t p = 127; return esp_wifi_set_max_tx_power(WIFI_POWER_QUARTER_DBM) == ESP_OK && esp_wifi_get_max_tx_power(&p) == ESP_OK && p <= WIFI_POWER_QUARTER_DBM; }

bool radioStarted = false, timeService = false;
void radioStop() {
  if (timeService) { esp_netif_sntp_deinit(); timeService = false; }
  if (radioStarted) { esp_wifi_disconnect(); esp_wifi_stop(); }
  esp_wifi_deinit();
  if (onWifi) { esp_event_handler_instance_unregister(WIFI_EVENT, ESP_EVENT_ANY_ID, onWifi); onWifi = nullptr; }
  if (onIp) { esp_event_handler_instance_unregister(IP_EVENT, ESP_EVENT_ANY_ID, onIp); onIp = nullptr; }
  if (sta) { esp_netif_destroy_default_wifi(sta); sta = nullptr; }
  radioStarted = false; radio = false;
}
bool radioStart() {
  if (heap_caps_get_free_size(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT) < HEAP_FOR_WIFI - STACK - sizeof(Work)) { Serial.println("Wi-Fi: not enough memory to start"); return false; }
  radio = true; vTaskDelay(pdMS_TO_TICKS(150));
  esp_netif_init(); esp_event_loop_create_default();
  sta = esp_netif_create_default_wifi_sta();
  wifi_init_config_t c = WIFI_INIT_CONFIG_DEFAULT();
  c.static_rx_buf_num = 4; c.dynamic_rx_buf_num = 8; c.dynamic_tx_buf_num = 8; c.ampdu_rx_enable = c.ampdu_tx_enable = c.csi_enable = 0;
  c.nvs_enable = 0;
  esp_err_t e = sta ? esp_wifi_init(&c) : ESP_ERR_NO_MEM;
  if (e == ESP_OK) e = esp_wifi_set_storage(WIFI_STORAGE_RAM);
  if (e == ESP_OK) e = esp_event_handler_instance_register(WIFI_EVENT, ESP_EVENT_ANY_ID, onEvent, nullptr, &onWifi);
  if (e == ESP_OK) e = esp_event_handler_instance_register(IP_EVENT, ESP_EVENT_ANY_ID, onEvent, nullptr, &onIp);
  if (e == ESP_OK) e = esp_wifi_set_mode(WIFI_MODE_STA);
  clearEvents();
  if (e == ESP_OK) { e = esp_wifi_start(); radioStarted = e == ESP_OK; }
  if (e == ESP_OK && !limitPower()) e = ESP_FAIL;
  if (e == ESP_OK) e = esp_wifi_set_ps(WIFI_PS_MIN_MODEM);
  if (e == ESP_OK) { esp_wifi_set_bandwidth(WIFI_IF_STA, WIFI_BW20); esp_netif_set_hostname(sta, "coaster"); return true; }
  Serial.printf("Wi-Fi: does not start (%s)\n", esp_err_to_name(e)); radioStop(); return false;
}
bool join(const WifiDetails &d) {
  wifi_config_t c{}; memcpy(c.sta.ssid, d.ssid, d.nSsid); memcpy(c.sta.password, d.pass, d.nPass);
  c.sta.scan_method = WIFI_ALL_CHANNEL_SCAN; c.sta.sort_method = WIFI_CONNECT_AP_BY_SIGNAL;
  c.sta.threshold.authmode = d.nPass ? WIFI_AUTH_WPA_PSK : WIFI_AUTH_OPEN;
  c.sta.pmf_cfg.capable = true; c.sta.sae_pwe_h2e = WPA3_SAE_PWE_BOTH;
  clearEvents(); esp_err_t e = esp_wifi_set_config(WIFI_IF_STA, &c); wipe(&c, sizeof c);
  return e == ESP_OK && esp_wifi_connect() == ESP_OK;
}
void leaveWifi() {
  evLost = false; if (esp_wifi_disconnect() == ESP_OK) for (int i = 0; i < 25 && !evLost; i++) vTaskDelay(pdMS_TO_TICKS(20));
  clearEvents();
}
void scan(FoundList &f) {
  f = FoundList{}; wifi_scan_config_t s{}; s.scan_type = WIFI_SCAN_TYPE_ACTIVE;
  if (esp_wifi_scan_start(&s, true) != ESP_OK) return;
  static wifi_ap_record_t r;
  while (esp_wifi_scan_get_ap_record(&r) == ESP_OK) {
    uint8_t flags = 3;
    switch (r.authmode) {
      case WIFI_AUTH_OPEN: case WIFI_AUTH_OWE: flags = 0; break;
      case WIFI_AUTH_WPA_PSK: case WIFI_AUTH_WPA2_PSK: case WIFI_AUTH_WPA_WPA2_PSK: case WIFI_AUTH_WPA3_PSK: case WIFI_AUTH_WPA2_WPA3_PSK: flags = 1; break;
      case WIFI_AUTH_WPA2_ENTERPRISE: case WIFI_AUTH_WPA3_ENTERPRISE: case WIFI_AUTH_WPA2_WPA3_ENTERPRISE: case WIFI_AUTH_WPA_ENTERPRISE: case WIFI_AUTH_WPA3_ENT_192: flags = 2; break;
      default: break;
    }
    f.add(r.ssid, strnlen((const char *)r.ssid, 32), r.rssi, flags);
  }
  esp_wifi_clear_ap_list();
}
void startClock() {
  if (timeService) return;
  esp_sntp_config_t c = ESP_NETIF_SNTP_DEFAULT_CONFIG_MULTIPLE(2, ESP_SNTP_SERVER_LIST("pool.ntp.org", "time.google.com")); c.wait_for_sync = false;
  timeService = esp_netif_sntp_init(&c) == ESP_OK;
}

esp_tls_t *tls = nullptr;
void hangUp() { if (tls) { esp_tls_conn_destroy(tls); tls = nullptr; } }
bool wantsMore(int r) { return r == ESP_TLS_ERR_SSL_WANT_READ || r == ESP_TLS_ERR_SSL_WANT_WRITE; }
bool sendAll(void *, const uint8_t *d, size_t n) {
  for (ms_t end = ms() + 10000; n;) {
    int r = tls ? (int)esp_tls_conn_write(tls, d, n) : -1;
    if (r > 0) { d += r; n -= r; continue; }
    if (!wantsMore(r) || ms() > end) return false;
    vTaskDelay(pdMS_TO_TICKS(10));
  }
  return true;
}
bool message(void *p, const char *topic, size_t nTopic, const uint8_t *d, size_t n) {
  Work &k = *(Work *)p; In &m = k.got;
  if (!k.now.keys.parse(topic, nTopic, m.lane, m.cc)) { k.rejected++; return true; }
  int got = openSealed(gcmOpen, k.now.keys.down, topic, nTopic, d, n, m.d, sizeof m.d); if (got < 0) { k.rejected++; return true; }
  m.n = (uint8_t)got; m.relayNo = k.now.relayNo; if (!k.in.put(m, 500)) return false;
  xTaskNotifyGive(loopTask); return true;
}
void pump(Work &k, int waitMs) {
  int fd = -1; esp_tls_get_conn_sockfd(tls, &fd);
  bool ready = esp_tls_get_bytes_avail(tls) > 0;
  if (!ready && fd >= 0) { fd_set f; FD_ZERO(&f); FD_SET(fd, &f); timeval t{0, waitMs * 1000}; ready = select(fd + 1, &f, nullptr, nullptr, &t) > 0; }
  for (int i = 0; ready && i < 8 && k.mqtt.live(); i++) {
    int r = esp_tls_conn_read(tls, k.rx, sizeof k.rx);
    if (r > 0) k.mqtt.feed(k.rx, r, ms()); else { if (!wantsMore(r)) k.mqtt.hungUp(); break; }
  }
  k.mqtt.tick(ms());
}
bool stillWanted(Work &k) {
  if (!k.wish.peek(k.look)) return true;
  const Wish &a = k.look, &b = k.now; bool yes = a.on && a.haveWifi && a.haveRelay && !a.paused && a.wifiNo == b.wifiNo && a.relayNo == b.relayNo; wipe(&k.look, sizeof k.look); return yes && !evLost;
}
Reached reach(Work &k) {
  const uint32_t caps = MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT; size_t all = heap_caps_get_free_size(caps), piece = heap_caps_get_largest_free_block(caps);
  if (all < HEAP_FOR_TLS || piece < TLS_RECORD) { Serial.printf("relay: not enough memory (%u free, %u in one piece)\n", (unsigned)all, (unsigned)piece); return Reached::Unreachable; }
  esp_tls_cfg_t c{}; c.crt_bundle_attach = esp_crt_bundle_attach; c.non_block = true; c.timeout_ms = 100;
  tls = esp_tls_init(); if (!tls) return Reached::Unreachable;
  Reached no = Reached::Unreachable; int r = 0;
  for (ms_t end = ms() + 30000; !(r = esp_tls_conn_new_async(k.now.relay.host, strlen(k.now.relay.host), k.now.relay.port, &c, tls));) {
    if (!stillWanted(k)) { no = Reached::Stopped; r = -1; break; }
    if (ms() > end) { r = -1; break; }
    vTaskDelay(pdMS_TO_TICKS(10));
  }
  if (r < 0) {
    esp_tls_error_handle_t h; int code = 0, flags = 0; esp_err_t e = ESP_OK;
    if (esp_tls_get_error_handle(tls, &h) == ESP_OK) e = esp_tls_get_and_clear_last_error(h, &code, &flags);
    if (no != Reached::Stopped) {
      code = abs(code);
      if (flags || (code >= 0x2080 && code <= 0x3000) || code == -MBEDTLS_ERR_SSL_FATAL_ALERT_MESSAGE || code == -MBEDTLS_ERR_SSL_BAD_CERTIFICATE) no = Reached::Refused;
      Serial.printf("relay: no connection (%s, -0x%04x)\n", esp_err_to_name(e), (unsigned)code);
    }
    hangUp(); return no;
  }
  k.mqtt.start({sendAll, message, &k}, k.now.keys, k.now.relay, ms());
  using Is = MqttSession::Is;
  while (k.mqtt.live() && k.mqtt.is != Is::Online) { pump(k, 100); if (!stillWanted(k)) { k.mqtt.leave(ms()); hangUp(); return Reached::Stopped; } }
  if (k.mqtt.is == Is::Online) { Serial.println("relay: online"); return Reached::Ok; }
  no = k.mqtt.is == Is::Refused ? Reached::Refused : Reached::Unreachable; Serial.printf("relay: %s\n", no == Reached::Refused ? "refuses name, password or topics" : "no answer"); hangUp(); return no;
}
void publish(Work &k, const char *end, const uint8_t *text, size_t n, bool retain) {
  char topic[TOPIC_MAX + 1]; size_t nt = k.now.keys.topic(topic, end); uint8_t nonce[12];
  uint8_t *out = k.mqtt.reserve(topic, nt, n + SEAL_EXTRA, retain); if (!out) return;
  esp_fill_random(nonce, sizeof nonce);
  if (sealInto(gcmSeal, k.now.keys.up, nonce, topic, nt, text, n, out)) k.mqtt.publish(ms());
}

void task(void *p) {
  Work &k = *(Work *)p; NetFsm f; ms_t tRssi = 0, tLog = 0;
  for (;;) {
    ms_t now = ms(); Wish &v = k.now; uint8_t wifiNo = v.wifiNo, relayNo = v.relayNo, scanNo = v.scanNo;
    if (k.wish.take(v)) {
      f.on = v.on; f.haveWifi = v.haveWifi; f.haveRelay = v.haveRelay; f.paused = v.paused;
      if (v.wifiNo != wifiNo) f.newWifi();
      if (v.relayNo != relayNo) f.newRelay();
      if (v.scanNo != scanNo) f.scan = true;
    }
    if (evJoined) { evJoined = false; limitPower(); }
    if (evLost) { evLost = false; evIp = false; if (!f.dark()) Serial.printf("Wi-Fi: not connected (reason %d)\n", evReason); if (f.online()) { hangUp(); f.lostRelay(now); } f.joinFailed(joinFail(evReason), now); }
    else if (evIp) { evIp = false; limitPower(); startClock(); f.joined(now); tRssi = 0; }
    NetDo todo = f.next(now);
    k.phase = f.phase(); k.isOnline = f.online(); if (!f.joinedWifi()) k.rssi = 0;
    switch (todo) {
      case NetDo::RadioOn: f.radioIsOn(radioStart(), ms()); break;
      case NetDo::RadioOff: if (f.online()) k.mqtt.leave(now); hangUp(); radioStop(); f.radioIsOff(); break;
      case NetDo::Join: if (!join(v.wifi)) f.joinFailed(JoinFail::Other, now); break;
      case NetDo::LeaveWifi: leaveWifi(); f.leftWifi(); break;
      case NetDo::LeaveRelay: k.mqtt.leave(now); hangUp(); f.leftRelay(); break;
      case NetDo::Scan: scan(k.found); f.scanned(); k.foundReady = true; xTaskNotifyGive(loopTask); break;
      case NetDo::Reach: k.state.empty(); k.log.empty(); f.reached(reach(k), ms()); break;
      case NetDo::Nothing:
        if (f.dark() && !f.wanted()) {
          k.isOnline = false; k.gone = true; vTaskDelete(nullptr);
        }
        if (!f.online()) { vTaskDelay(pdMS_TO_TICKS(50)); break; }
        pump(k, 50);
        if (k.mqtt.idle()) { if (k.state.take(k.sendState)) publish(k, "/s", k.sendState.d, k.sendState.n, true); else if (k.log.take(k.sendLogText)) publish(k, "/l", k.sendLogText.d, k.sendLogText.n, false); }
        if (!k.mqtt.live()) { Serial.println("relay: connection lost"); hangUp(); f.lostRelay(ms()); }
        break;
    }
    if (f.joinedWifi() && ms() - tRssi >= 5000) { tRssi = ms(); int r = 0; if (esp_wifi_sta_get_rssi(&r) == ESP_OK) k.rssi = (int8_t)r; }
    if (radio && ms() - tLog >= 60000) {
      tLog = ms(); const uint32_t caps = MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT;
      Serial.printf("Wi-Fi: state %d, %d dBm, memory free %u, in one piece %u, least ever %u, task stack left %u, not genuine %d\n", (int)f.phase(), k.rssi, (unsigned)heap_caps_get_free_size(caps), (unsigned)heap_caps_get_largest_free_block(caps),
                    (unsigned)heap_caps_get_minimum_free_size(caps), (unsigned)uxTaskGetStackHighWaterMark(nullptr), k.rejected);
    }
  }
}

Hooks hooks; Wish wish; NeedsButton gate; HeatPause heatPause; Counters counters; CounterSaver saver; StatePacer pacer; SendCounter sendNo;
struct Asked { WifiDetails wifi; RelayDetails relay; } asked;
uint64_t carried = 0;
uint8_t newKey[32]; bool saveOn = false, saveWifi = false, saveRelay = false, eraseAll = false, wasWaiting = false, wasOnline = false, hadClock = false;
bool scanAsked = false; int scanLine = -1; FoundList scanList; ms_t scanSince = 0, startAt = 0, holdUntil = 0, tShown = 0;
uint8_t shown[NET_PACKET_MAX]; size_t nShown = 0;

nvs_handle_t secrets = 0, numbers = 0;
bool store(nvs_handle_t h, const char *name, const void *d, size_t n) { bool ok = nvs_set_blob(h, name, d, n) == ESP_OK && nvs_commit(h) == ESP_OK; if (!ok) Serial.printf("flash: \"%s\" not saved\n", name); return ok; }
size_t load(nvs_handle_t h, const char *name, void *d, size_t room) { size_t n = room; return nvs_get_blob(h, name, d, &n) == ESP_OK ? n : 0; }
void saveCounters(ms_t now) { store(numbers, "last", &counters, sizeof counters); saver.saved(now); }
void flashTick(ms_t now) {
  static uint8_t b[NET_COMMAND_MAX]; Writer o(b, sizeof b);
  auto text = [&](const char *s, uint8_t n) { o.put(n); o.bytes(s, n); };
  if (eraseAll) { eraseAll = false; nvs_erase_all(secrets); nvs_commit(secrets); }
  else if (saveWifi) { saveWifi = false; o.put(NET_WIFI); text(wish.wifi.ssid, wish.wifi.nSsid); text(wish.wifi.pass, wish.wifi.nPass); store(secrets, "wifi", b, o.n); }
  else if (saveRelay) { saveRelay = false; o.put(NET_RELAY); o.put(wish.relay.port); text(wish.relay.host, (uint8_t)strlen(wish.relay.host)); text(wish.relay.user, wish.relay.nUser); text(wish.relay.pass, wish.relay.nPass); o.bytes(newKey, 32); store(secrets, "relay", b, o.n); wipe(newKey, sizeof newKey); }
  else if (saveOn) { saveOn = false; uint8_t v = wish.on; store(secrets, "on", &v, 1); }
  else if (saver.due(now)) saveCounters(now);
  else return;
  wipe(b, sizeof b);
}

void tell() { if (w) w->wish.replace(wish); }
bool useRelay(RelayDetails &d) {
  if (!wish.keys.derive(hmac, d.key)) return false;
  counters.use(wish.keys); wish.relay = d; wipe(wish.relay.key, sizeof wish.relay.key); wish.haveRelay = true; wish.relayNo++; return true;
}
void act(uint8_t ops) {
  if (ops & NeedsButton::flag(NET_WIFI)) { wish.wifi = asked.wifi; wish.haveWifi = true; wish.on = true; wish.wifiNo++; saveWifi = saveOn = true; }
  if (ops & NeedsButton::flag(NET_RELAY) && useRelay(asked.relay)) { memcpy(newKey, asked.relay.key, 32); saveRelay = true; saver.changed(); }
  if (ops & NeedsButton::flag(NET_FORGET)) {
    if (saver.due(INT64_MAX)) saveCounters(ms());
    wipe(&wish.wifi, sizeof wish.wifi); wipe(&wish.relay, sizeof wish.relay); wipe(&wish.keys, sizeof wish.keys); wipe(newKey, sizeof newKey);
    wish.haveWifi = wish.haveRelay = false; wish.on = true; wish.wifiNo++; wish.relayNo++; saveWifi = saveRelay = saveOn = false; eraseAll = true;
  }
  if (!gate.waits(NET_WIFI)) wipe(&asked.wifi, sizeof asked.wifi);
  if (!gate.waits(NET_RELAY)) wipe(&asked.relay, sizeof asked.relay);
  if (ops) tell();
}
bool start() {
  if (heap_caps_get_free_size(MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT) < HEAP_FOR_WIFI || !(w = new (std::nothrow) Work)) return false;
  w->wish.begin(); w->in.begin(); w->state.begin(); w->log.begin(); w->now.scanNo = wish.scanNo - (scanAsked ? 1 : 0); w->now.wifiNo = wish.wifiNo; w->now.relayNo = wish.relayNo;
  if (wish.on && wish.haveWifi && !wish.paused) w->phase = NetPhase::Joining;
  tell();
  if (xTaskCreate(task, "net", STACK, w, 1, nullptr) == pdPASS) return true;
  wipe(w, sizeof *w); delete w; w = nullptr; return false;
}
void showState(ms_t now) {
  uint8_t p[NET_PACKET_MAX]; NetPhase ph = w ? w->phase : NetPhase::Off; if (!w && wish.on && wish.haveWifi && !wish.paused) ph = NetPhase::Joining;
  uint8_t flags = (wish.haveWifi ? NET_WIFI_SAVED : 0) | (wish.haveRelay ? NET_RELAY_SAVED : 0) | (gate.waiting() ? NET_WAITS_BUTTON : 0) | (heatPause.paused ? NET_TOO_WARM : 0);
  size_t n = netStatePacket(p, ph, w ? w->rssi : 0, flags, wish.wifi.ssid, wish.wifi.nSsid); int moved = abs((int8_t)p[2] - (int8_t)shown[2]);
  bool same = n == nShown && !memcmp(p, shown, 2) && !memcmp(p + 3, shown + 3, n - 3);
  if (same && (!moved || now - tShown < 10000 || (moved < 6 && shown[2]))) return;
  memcpy(shown, p, n); nShown = n; tShown = now; hooks.show(p, n, true);
}
}

void begin(const Hooks &h, ms_t notBefore) {
  hooks = h; holdUntil = notBefore; loopTask = xTaskGetCurrentTaskHandle(); heard.begin(); psa_crypto_init();
  if (nvs_open("net", NVS_READWRITE_PURGE, &secrets) != ESP_OK || nvs_open("netno", NVS_READWRITE, &numbers) != ESP_OK) Serial.println("flash: network settings can not be opened");
  if (!countersFit(load(numbers, "last", &counters, sizeof counters))) counters = Counters{};
  for (uint64_t l : counters.last) relayClock.begin(l);
  static uint8_t b[NET_COMMAND_MAX]; NetCommand c; uint8_t v = 1; load(secrets, "on", &v, 1); wish.on = v;
  if (size_t n = load(secrets, "wifi", b, sizeof b); n && parseNetCommand(b, n, c) && c.op == NET_WIFI) { wish.wifi = c.wifi; wish.haveWifi = true; }
  if (size_t n = load(secrets, "relay", b, sizeof b); n && parseNetCommand(b, n, c) && c.op == NET_RELAY) useRelay(c.relay);
  wipe(b, sizeof b); wipe(&c, sizeof c); wish.paused = holdUntil > ms(); showState(ms());
}

void tick(ms_t now, float chipC, bool chipKnown, bool tooHot) {
  gate.tick(now); if (wasWaiting && !gate.waiting()) act(0);
  wasWaiting = gate.waiting();
  if (Heard t; heard.take(t)) { const int64_t unixMs = t.unixMs + now - t.at; relayClock.service(unixMs, now); hooks.clock(unixMs); }
  bool pause = heatPause.tick(chipC, chipKnown, tooHot, now) || now < holdUntil;
  if (pause != wish.paused) { wish.paused = pause; if (heatPause.paused) Serial.println("Wi-Fi: paused, the chip is too warm"); tell(); }
  if (scanAsked && (wish.paused || now - scanSince > 45000)) { scanAsked = false; scanList = FoundList{}; scanLine = 0; }
  if (!w && ((wish.on && wish.haveWifi && !wish.paused) || scanAsked) && now >= startAt && !start()) { startAt = now + NET_RETRY_MS; Serial.println("Wi-Fi: not enough memory"); }

  for (int i = 0; w && i < 4; i++) {
    static In m; if (!w->in.take(m)) break;
    if (m.relayNo != wish.relayNo) continue;
    RelayCommand c; Verdict v = judge(m.lane, m.cc, m.d, m.n, counters, clockSet(), (uint32_t)(counterMs() / 1000), c);
    if (v != Verdict::Accept) { if (v != Verdict::Replay) Serial.printf("relay: message for %02x not carried out: %s\n", m.cc, verdictName(v)); continue; }
    saver.accepted(m.cc); if (m.cc == 0x05) saveCounters(now);
    carried = c.counter; hooks.write(m.cc, c.d, c.n); carried = 0; pacer.changed();
  }
  if (w && w->foundReady) { w->foundReady = false; if (scanAsked) { scanAsked = false; scanList = w->found; scanLine = 0; } }
  if (w && w->gone && w->in.isEmpty()) { wipe(w, sizeof *w); delete w; w = nullptr; }
  if (scanLine >= 0) {
    uint8_t p[NET_PACKET_MAX]; size_t n = scanList.packet(scanLine, p); hooks.show(p, n, false); if (++scanLine >= scanList.count) scanLine = -1;
  }
  showState(now);

  bool up = online(); if (up && !wasOnline) pacer.online();
  wasOnline = up;
  if (clockSet() != hadClock) { hadClock = clockSet(); pacer.changed(); }
  if (up && pacer.due(now)) {
    State &s = w->build; s.n = (uint16_t)stateText(s.d, sendNo.next(counterMs()), hooks.awayReason(), hooks.clients(), w->rssi, counters, hooks.read); w->state.replace(s); pacer.sent(now);
  }
  flashTick(now);
}

void command(const uint8_t *d, size_t n, ms_t now, uint16_t conn) {
  static NetCommand c; if (!parseNetCommand(d, n, c)) c.op = 0;
  switch (c.op) {
    case NET_SCAN: if (!scanAsked) { scanAsked = true; scanSince = now; wish.scanNo++; tell(); } break;
    case NET_SWITCH: if (wish.on != c.on) { wish.on = c.on; saveOn = true; tell(); } break;
    case NET_WIFI: asked.wifi = c.wifi; act(gate.ask(c.op, now, conn)); break;
    case NET_RELAY: asked.relay = c.relay; act(gate.ask(c.op, now, conn)); break;
    case NET_FORGET: act(gate.ask(c.op, now, conn)); break;
  }
  wipe(&c, sizeof c); nShown = 0; showState(now);
}
ms_t askedAt() { return gate.since(); }
int asker() { return gate.asker(); }
void askerLeft() { gate.left(); }
void button(ms_t now) { act(gate.press(now)); showState(now); }
void changed() { pacer.changed(); }
void appTime() { relayClock.app(); }
void made(uint8_t cc) {
  if (!wish.haveRelay || !clockSet() || !relayClock.counts(ownMs(), ms()) || !counters.made(cc, counterMs())) return;
  saver.accepted(cc); pacer.changed(); if (cc == 0x05) saveCounters(ms());
}
bool overtaken(uint8_t cc) { const int i = relayIndex(cc); return i >= 0 && carried && carried < counters.last[i]; }
bool radioOn() { return radio; }
bool online() { return w && w->isOnline && !w->gone; }
bool sendLog(const uint8_t *entries, int count) {
  if (!online() || w->log.full()) return false;
  static Log l; l.n = (uint16_t)logText(l.d, sendNo.next(counterMs()), entries, count); return l.n && w->log.put(l);
}
}

extern "C" void sntp_sync_time(struct timeval *t) {
  net::heard.replace({t->tv_sec * 1000LL + t->tv_usec / 1000, net::ms()}); sntp_set_sync_status(SNTP_SYNC_STATUS_COMPLETED);
}

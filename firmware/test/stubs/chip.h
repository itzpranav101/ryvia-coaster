#pragma once
#include <algorithm>
#include <condition_variable>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <sys/select.h>
#include <sys/time.h>
#include <thread>
#include <time.h>
#include <unistd.h>
#include <vector>

extern int64_t T, clockOff;
void pauseMs(int64_t ms);
inline time_t mockTime(time_t *t) { time_t v = (time_t)((T + clockOff) / 1000); if (t) *t = v; return v; }
inline int mockGet(timeval *t, void *) { t->tv_sec = (T + clockOff) / 1000; t->tv_usec = (T + clockOff) % 1000 * 1000; return 0; }
inline int mockSet(const timeval *t, void *) { clockOff = t->tv_sec * 1000LL + t->tv_usec / 1000 - T; return 0; }
#define time(x) mockTime(x)
#define gettimeofday(a, b) mockGet(a, b)
#define settimeofday(a, b) mockSet(a, b)
inline int64_t esp_timer_get_time() { return T * 1000; }
inline int64_t esp_rtc_get_time_us() { return T * 1000; }
inline uint32_t millis() { return (uint32_t)T; }
using esp_err_t = int;
constexpr int ESP_OK = 0, ESP_FAIL = -1, ESP_ERR_NO_MEM = 0x101;
inline const char *esp_err_to_name(int e) { return e ? "error" : "ESP_OK"; }

using std::abs; using std::max; using std::min;
constexpr int LOW = 0, HIGH = 1, INPUT = 1, OUTPUT = 3, INPUT_PULLUP = 5, ADC_11db = 3;
struct Pins { int level[32] = {}; bool button = false, plugged[2] = {}; uint32_t leds[16] = {}; int frames = 0; std::function<void(int, int)> watch; void set(int p, int v) { if (level[p] == v) return; level[p] = v; if (watch) watch(p, v); } };
extern Pins pins;
inline void pinMode(int, int) {} inline void digitalWrite(int p, int v) { pins.set(p, v); } inline int digitalRead(int p) { return p == 3 ? !pins.button : pins.level[p]; }
inline int analogRead(int) { return 0; } inline void analogReadResolution(int) {} inline void analogSetPinAttenuation(int, int) {}
inline bool ledcAttach(int, uint32_t, int) { return true; } inline void ledcWrite(int p, uint32_t duty) { pins.set(p, (int)duty); }
struct rmt_data_t { uint32_t duration0 : 15, level0 : 1, duration1 : 15, level1 : 1; };
constexpr int RMT_TX_MODE = 1, RMT_MEM_NUM_BLOCKS_4 = 4, RMT_MEM_NUM_BLOCKS_2 = 2;
inline bool rmtInit(int, int, int, uint32_t) { return true; }
bool rmtWrite(int pin, rmt_data_t *d, size_t n, uint32_t timeoutMs);
inline void delayMicroseconds(uint32_t) {} inline void setCpuFrequencyMhz(int) {} inline void enableLoopWDT() {}
struct SerialPort { std::string all; void begin(int) {} void setTxTimeoutMs(int) {} void println(const char *s) { all += s; all += '\n'; } void printf(const char *f, ...) { char b[500]; va_list a; va_start(a, f); vsnprintf(b, sizeof b, f, a); va_end(a); all += b; } };
extern SerialPort Serial;
struct Esp { uint32_t getFreeHeap() { return 1; } uint32_t getMinFreeHeap() { return 1; } }; extern Esp ESP;
#define RTC_NOINIT_ATTR
enum { ESP_RST_POWERON, ESP_RST_PANIC, ESP_RST_INT_WDT, ESP_RST_TASK_WDT, ESP_RST_WDT, ESP_RST_BROWNOUT }; extern int resetReason; inline int esp_reset_reason() { return resetReason; }
inline int esp_task_wdt_add(void *) { return 0; } inline int esp_task_wdt_reset() { return 0; }
struct esp_timer { void (*cb)(void *); int64_t due = -1; }; using esp_timer_handle_t = esp_timer *; struct esp_timer_create_args_t { void (*callback)(void *); const char *name; }; extern std::vector<std::unique_ptr<esp_timer>> cutoffs;
inline int esp_timer_create(const esp_timer_create_args_t *a, esp_timer_handle_t *h) { cutoffs.push_back(std::make_unique<esp_timer>()); *h = cutoffs.back().get(); (*h)->cb = a->callback; return 0; }
inline int esp_timer_stop(esp_timer_handle_t h) { h->due = -1; return 0; } inline bool esp_timer_is_active(esp_timer_handle_t h) { return h->due >= 0; } inline int esp_timer_start_once(esp_timer_handle_t h, uint64_t us) { h->due = T + (int64_t)us / 1000; return 0; }
extern float chipC;
using temperature_sensor_handle_t = int *; struct temperature_sensor_config_t { int lo, hi; };
#define TEMPERATURE_SENSOR_CONFIG_DEFAULT(a, b) temperature_sensor_config_t{a, b}
inline int temperature_sensor_install(const temperature_sensor_config_t *, temperature_sensor_handle_t *h) { static int one; *h = &one; return 0; } inline int temperature_sensor_enable(temperature_sensor_handle_t) { return 0; } inline int temperature_sensor_uninstall(temperature_sensor_handle_t) { return 0; }
inline int temperature_sensor_get_celsius(temperature_sensor_handle_t, float *t) { *t = chipC; return chipC == chipC ? 0 : 1; }
struct esp_bt_controller_config_t { int sleep_mode, sleep_clock; }; constexpr int ESP_BT_SLEEP_MODE_1 = 1, ESP_BT_SLEEP_CLOCK_MAIN_XTAL = 1; inline int esp_bt_sleep_enable() { return 0; }

extern std::map<std::string, std::vector<uint8_t>> flash; extern int flashWrites; extern std::vector<std::string> spaces;
struct Preferences {
  std::string room; std::string at(const char *k) const { return room + "/" + k; }
  bool begin(const char *n, bool) { room = n; return true; }
  size_t getBytesLength(const char *k) { auto i = flash.find(at(k)); return i == flash.end() ? 0 : i->second.size(); }
  size_t getBytes(const char *k, void *d, size_t n) { auto i = flash.find(at(k)); if (i == flash.end() || i->second.size() > n) return 0; memcpy(d, i->second.data(), i->second.size()); return i->second.size(); }
  size_t putBytes(const char *k, const void *d, size_t n) { flash[at(k)] = std::vector<uint8_t>((const uint8_t *)d, (const uint8_t *)d + n); flashWrites++; return n; }
  template <class V> V get(const char *k, V otherwise) { V v; return getBytes(k, &v, sizeof v) == sizeof v ? v : otherwise; } template <class V> size_t put(const char *k, V v) { return putBytes(k, &v, sizeof v); }
  uint16_t getUShort(const char *k, uint16_t o) { return get(k, o); } int32_t getInt(const char *k, int32_t o) { return get(k, o); } uint8_t getUChar(const char *k, uint8_t o) { return get(k, o); }
  size_t putUShort(const char *k, uint16_t v) { size_t n = put(k, v); flashWrites--; return n; } size_t putInt(const char *k, int32_t v) { return put(k, v); } size_t putUChar(const char *k, uint8_t v) { return put(k, v); }
};
using nvs_handle_t = uint32_t; constexpr int NVS_READWRITE = 1, NVS_READWRITE_PURGE = 2;
inline int nvs_open(const char *s, int, nvs_handle_t *h) { spaces.push_back(s); *h = (uint32_t)spaces.size(); return 0; }
inline int nvs_set_blob(nvs_handle_t h, const char *k, const void *d, size_t n) { flash[spaces[h - 1] + "/" + k] = std::vector<uint8_t>((const uint8_t *)d, (const uint8_t *)d + n); flashWrites++; return 0; }
inline int nvs_get_blob(nvs_handle_t h, const char *k, void *d, size_t *n) { auto i = flash.find(spaces[h - 1] + "/" + k); if (i == flash.end() || i->second.size() > *n) return 1; *n = i->second.size(); memcpy(d, i->second.data(), *n); return 0; }
inline int nvs_commit(nvs_handle_t) { return 0; } inline int nvs_erase_all(nvs_handle_t h) { std::string p = spaces[h - 1] + "/"; for (auto i = flash.begin(); i != flash.end();) if (!i->first.compare(0, p.size(), p)) i = flash.erase(i); else ++i; flashWrites++; return 0; }

using TickType_t = uint32_t; using BaseType_t = int; using TaskHandle_t = void *; constexpr int pdTRUE = 1, pdPASS = 1; inline uint32_t pdMS_TO_TICKS(uint32_t m) { return m; }
extern int suspended, notified;
inline void vTaskSuspendAll() { suspended++; } inline int xTaskResumeAll() { return --suspended; }
inline void vTaskDelay(uint32_t n) { pauseMs(n ? n : 1); }
int xTaskCreate(void (*f)(void *), const char *, uint32_t, void *p, int, TaskHandle_t *); void vTaskDelete(void *); inline TaskHandle_t xTaskGetCurrentTaskHandle() { return (void *)1; } inline void vTaskPrioritySet(void *, int) {} inline int uxTaskGetStackHighWaterMark(void *) { return 2000; }
inline void xTaskNotifyGive(void *) { notified++; } extern int passMs; inline uint32_t ulTaskNotifyTake(int, uint32_t) { pauseMs(notified ? 1 : passMs); notified = 0; return 1; }
struct StaticQueue_t { int dummy; }; struct Q { size_t n, size; std::vector<std::vector<uint8_t>> v; }; using QueueHandle_t = Q *; extern std::vector<std::unique_ptr<Q>> allQueues;
inline Q *xQueueCreate(size_t n, size_t size) { allQueues.push_back(std::make_unique<Q>()); Q *q = allQueues.back().get(); q->n = n; q->size = size; return q; } inline Q *xQueueCreateStatic(size_t n, size_t size, uint8_t *, StaticQueue_t *) { return xQueueCreate(n, size); }
inline int xQueueSend(Q *q, const void *d, uint32_t wait) { while (q->v.size() >= q->n) { if (!wait) return 0; wait--; pauseMs(1); } q->v.emplace_back((const uint8_t *)d, (const uint8_t *)d + q->size); return 1; }
inline int xQueueOverwrite(Q *q, const void *d) { q->v.clear(); return xQueueSend(q, d, 0); }
inline int xQueuePeek(Q *q, void *d, uint32_t) { if (q->v.empty()) return 0; memcpy(d, q->v[0].data(), q->size); return 1; }
inline int xQueueReceive(Q *q, void *d, uint32_t) { if (!xQueuePeek(q, d, 0)) return 0; q->v.erase(q->v.begin()); return 1; }
inline int uxQueueMessagesWaiting(Q *q) { return (int)q->v.size(); } inline int uxQueueSpacesAvailable(Q *q) { return (int)(q->n - q->v.size()); } inline void xQueueReset(Q *q) { q->v.clear(); }
using SemaphoreHandle_t = int *; inline SemaphoreHandle_t xSemaphoreCreateBinary() { static int s; return &s; } inline int xSemaphoreGive(SemaphoreHandle_t) { return 1; }
extern std::function<void()> onePass; inline int xSemaphoreTake(SemaphoreHandle_t, uint32_t) { onePass(); return 1; }

struct Client { uint16_t h; bool encrypted, there = true; std::vector<std::pair<int, std::vector<uint8_t>>> heard; }; extern std::vector<std::unique_ptr<Client>> clients; extern bool grew, torn, radioFull;
struct NimBLEConnInfo { Client *c = nullptr; uint16_t getConnHandle() const { return c ? c->h : 0xFFFF; } bool isEncrypted() const { return c && c->encrypted; } };
struct NimBLEAttValue { std::vector<uint8_t> v; size_t size() const { return v.size(); } const uint8_t *data() const { return v.data(); } };
struct NIMBLE_PROPERTY { enum { READ = 1, READ_ENC = 2, WRITE = 4, WRITE_ENC = 8, NOTIFY = 16 }; };
struct NimBLECharacteristic; struct NimBLECharacteristicCallbacks { virtual ~NimBLECharacteristicCallbacks() = default; virtual void onWrite(NimBLECharacteristic *, NimBLEConnInfo &) {} };
struct NimBLECharacteristic {
  int no = 0; uint32_t props = 0; size_t most = 512, room = 20; NimBLEAttValue value; NimBLECharacteristicCallbacks *cb = nullptr;
  void setCallbacks(NimBLECharacteristicCallbacks *c) { cb = c; } NimBLEAttValue getValue() const { return value; }
  bool setValue(const uint8_t *d, size_t n) { if (n > most) return false; if (n > room) { room = n; if (suspended) grew = true; } value.v.assign(d, d + n); return true; }
  bool notify() { for (auto &c : clients) if (c->there) c->heard.push_back({no, value.v}); return true; }
  bool notify(const uint8_t *d, size_t n, uint16_t to = 0xFFFF) { if (radioFull) return false; bool any = false; for (auto &c : clients) if (c->there && (to == 0xFFFF || c->h == to)) { c->heard.push_back({no, std::vector<uint8_t>(d, d + n)}); any = true; } return any || to == 0xFFFF; }
};
struct NimBLEService { std::vector<std::unique_ptr<NimBLECharacteristic>> all; NimBLECharacteristic *createCharacteristic(const char *uuid, uint32_t props, size_t most = 512) { all.push_back(std::make_unique<NimBLECharacteristic>()); auto *c = all.back().get(); c->no = (int)strtol(std::string(uuid + 6, 2).c_str(), nullptr, 16); c->props = props; c->most = most; return c; } };
struct NimBLEServer; struct NimBLEServerCallbacks { virtual ~NimBLEServerCallbacks() = default; virtual void onConnect(NimBLEServer *, NimBLEConnInfo &) {} virtual void onDisconnect(NimBLEServer *, NimBLEConnInfo &, int) {} };
struct NimBLEServer {
  NimBLEService s; NimBLEServerCallbacks *cb = nullptr; void setCallbacks(NimBLEServerCallbacks *c, bool) { cb = c; } NimBLEService *createService(const char *) { return &s; }
  std::vector<uint16_t> getPeerDevices() const { std::vector<uint16_t> v; for (auto &c : clients) if (c->there) v.push_back(c->h); return v; } uint8_t getConnectedCount() const { return (uint8_t)getPeerDevices().size(); }
  NimBLEConnInfo getPeerInfoByHandle(uint16_t h) const { for (auto &c : clients) if (c->there && c->h == h) return {c.get()}; return {}; } void updateConnParams(uint16_t, uint16_t, uint16_t, uint16_t, uint16_t) {}
};
struct NimBLEAdvertising { std::string name; bool on = false; int starts = 0; void enableScanResponse(bool) {} void addServiceUUID(const char *) {} void setName(const std::string &n) { torn |= on && !suspended; name = n; } void setMinInterval(int) {} void setMaxInterval(int) {} bool refreshAdvertisingData() { return true; } bool start() { on = true; starts++; return true; } };
constexpr int NIMBLE_MAX_CONNECTIONS = 3;
struct NimBLEDevice { static inline NimBLEServer server; static inline NimBLEAdvertising adv; static bool init(const std::string &) { return true; } static void setSecurityAuth(bool, bool, bool) {} static NimBLEServer *createServer() { return &server; } static NimBLEServer *getServer() { return &server; } static NimBLEAdvertising *getAdvertising() { return &adv; } static bool startAdvertising() { return adv.start(); } static bool setDeviceName(const std::string &) { return true; } };

extern size_t freeHeap, bigPiece; constexpr int MALLOC_CAP_INTERNAL = 1, MALLOC_CAP_8BIT = 2; inline size_t heap_caps_get_free_size(int) { return freeHeap; } inline size_t heap_caps_get_largest_free_block(int) { return bigPiece; } inline size_t heap_caps_get_minimum_free_size(int) { return freeHeap; }
inline void esp_fill_random(void *d, size_t n) { arc4random_buf(d, n); }

using psa_key_id_t = uint32_t; using psa_status_t = int; using psa_key_type_t = int; using psa_key_usage_t = int; using psa_algorithm_t = int; struct psa_key_attributes_t {}; constexpr int PSA_SUCCESS = 0, PSA_KEY_TYPE_HMAC = 1, PSA_KEY_TYPE_AES = 2, PSA_KEY_USAGE_SIGN_MESSAGE = 1, PSA_KEY_USAGE_DECRYPT = 2, PSA_KEY_USAGE_ENCRYPT = 4, PSA_ALG_SHA_256 = 1, PSA_ALG_GCM = 5;
#define PSA_KEY_ATTRIBUTES_INIT psa_key_attributes_t{}
constexpr int PSA_ALG_HMAC(int x) { return x + 10; } inline void psa_set_key_type(psa_key_attributes_t *, int) {} inline void psa_set_key_usage_flags(psa_key_attributes_t *, int) {} inline void psa_set_key_algorithm(psa_key_attributes_t *, int) {} inline int psa_crypto_init() { return 0; }
int psa_import_key(const psa_key_attributes_t *, const uint8_t *, size_t, psa_key_id_t *); int psa_destroy_key(psa_key_id_t); int psa_mac_compute(psa_key_id_t, int, const uint8_t *, size_t, uint8_t *, size_t, size_t *);
int psa_aead_decrypt(psa_key_id_t, int, const uint8_t *, size_t, const uint8_t *, size_t, const uint8_t *, size_t, uint8_t *, size_t, size_t *); int psa_aead_encrypt(psa_key_id_t, int, const uint8_t *, size_t, const uint8_t *, size_t, const uint8_t *, size_t, uint8_t *, size_t, size_t *);

struct esp_netif_t {}; using esp_event_base_t = const char *; using esp_event_handler_instance_t = void *; extern const char *WIFI_EVENT, *IP_EVENT; enum { ESP_EVENT_ANY_ID = -1, WIFI_EVENT_STA_CONNECTED = 4, WIFI_EVENT_STA_DISCONNECTED = 5, IP_EVENT_STA_GOT_IP = 0, IP_EVENT_STA_LOST_IP = 1 };
struct wifi_event_sta_disconnected_t { uint8_t reason; }; enum { WIFI_REASON_MIC_FAILURE = 14, WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT = 15, WIFI_REASON_NO_AP_FOUND = 201, WIFI_REASON_AUTH_FAIL = 202, WIFI_REASON_HANDSHAKE_TIMEOUT = 204, WIFI_REASON_NO_AP_FOUND_W_COMPATIBLE_SECURITY = 210, WIFI_REASON_NO_AP_FOUND_IN_AUTHMODE_THRESHOLD, WIFI_REASON_NO_AP_FOUND_IN_RSSI_THRESHOLD };
enum wifi_auth_mode_t { WIFI_AUTH_OPEN, WIFI_AUTH_WEP, WIFI_AUTH_WPA_PSK, WIFI_AUTH_WPA2_PSK, WIFI_AUTH_WPA_WPA2_PSK, WIFI_AUTH_WPA2_ENTERPRISE, WIFI_AUTH_WPA3_PSK, WIFI_AUTH_WPA2_WPA3_PSK, WIFI_AUTH_WAPI_PSK, WIFI_AUTH_OWE, WIFI_AUTH_WPA3_ENT_192, WIFI_AUTH_WPA3_ENTERPRISE, WIFI_AUTH_WPA2_WPA3_ENTERPRISE, WIFI_AUTH_WPA_ENTERPRISE };
struct wifi_init_config_t { int static_rx_buf_num, dynamic_rx_buf_num, dynamic_tx_buf_num, ampdu_rx_enable, ampdu_tx_enable, csi_enable, nvs_enable; };
#define WIFI_INIT_CONFIG_DEFAULT() wifi_init_config_t{}
struct wifi_config_t { struct { uint8_t ssid[32], password[64]; int scan_method, sort_method; struct { wifi_auth_mode_t authmode; } threshold; struct { bool capable; } pmf_cfg; int sae_pwe_h2e; } sta; };
struct wifi_scan_config_t { int scan_type; }; struct wifi_ap_record_t { uint8_t ssid[33]; int8_t rssi; wifi_auth_mode_t authmode; };
enum { WIFI_STORAGE_RAM, WIFI_MODE_STA, WIFI_PS_MIN_MODEM, WIFI_IF_STA, WIFI_BW20, WIFI_ALL_CHANNEL_SCAN, WIFI_CONNECT_AP_BY_SIGNAL, WPA3_SAE_PWE_BOTH, WIFI_SCAN_TYPE_ACTIVE };
struct House {
  bool inited = false, started = false, joined = false; int8_t power = 80; std::string ssid = "Home", pass = "12345678"; bool there = true; int64_t eventAt = -1, ipAt = -1, joinedAt = 0; std::string trySsid, tryPass; std::vector<wifi_ap_record_t> seen; size_t next = 0;
  int inits = 0, deinits = 0, joins = 0, scans = 0, fullPowerJoins = 0, tooLoud = 0; void (*cb)(void *, esp_event_base_t, int32_t, void *) = nullptr;
  int64_t realTime = 1798761600000, sntpAt = -1; int answers = 0;
  void step(); void drop(int reason); void add(const char *name, int rssi, wifi_auth_mode_t a) { wifi_ap_record_t r{}; strcpy((char *)r.ssid, name); r.rssi = (int8_t)rssi; r.authmode = a; seen.push_back(r); }
}; extern House house;
inline int esp_netif_init() { return 0; } inline int esp_event_loop_create_default() { return 0; } inline esp_netif_t *esp_netif_create_default_wifi_sta() { static esp_netif_t n; return &n; } inline void esp_netif_destroy_default_wifi(void *) {} inline int esp_netif_set_hostname(void *, const char *) { return 0; }
int esp_wifi_init(const wifi_init_config_t *); int esp_wifi_deinit(); inline int esp_wifi_set_storage(int) { return 0; } inline int esp_wifi_set_mode(int) { return 0; } int esp_wifi_start(); inline int esp_wifi_stop() { house.started = false; return 0; } inline int esp_wifi_set_ps(int) { return 0; } inline int esp_wifi_set_bandwidth(int, int) { return 0; }
inline int esp_wifi_set_max_tx_power(int8_t p) { if (!house.started) return 1; house.power = p; return 0; } inline int esp_wifi_get_max_tx_power(int8_t *p) { *p = house.power; return 0; }
inline int esp_event_handler_instance_register(esp_event_base_t, int, void (*f)(void *, esp_event_base_t, int32_t, void *), void *, void **h) { house.cb = f; *h = (void *)1; return 0; } inline int esp_event_handler_instance_unregister(esp_event_base_t, int, void *) { return 0; }
inline int esp_wifi_set_config(int, wifi_config_t *c) { house.trySsid = std::string((char *)c->sta.ssid, strnlen((char *)c->sta.ssid, 32)); house.tryPass = std::string((char *)c->sta.password, strnlen((char *)c->sta.password, 64)); return 0; }
int esp_wifi_connect(); int esp_wifi_disconnect(); int esp_wifi_scan_start(const wifi_scan_config_t *, bool);
inline int esp_wifi_scan_get_ap_record(wifi_ap_record_t *r) { if (house.next >= house.seen.size()) return 1; *r = house.seen[house.next++]; return 0; } inline int esp_wifi_clear_ap_list() { return 0; } inline int esp_wifi_sta_get_rssi(int *r) { *r = -55; return 0; }
struct esp_sntp_config_t { bool wait_for_sync; }; enum { SNTP_SYNC_STATUS_COMPLETED = 1 }; inline void sntp_set_sync_status(int) {} extern "C" void sntp_sync_time(struct timeval *);
#define ESP_SNTP_SERVER_LIST(...) {}
#define ESP_NETIF_SNTP_DEFAULT_CONFIG_MULTIPLE(n, l) esp_sntp_config_t{}
inline int esp_netif_sntp_init(const esp_sntp_config_t *) { house.sntpAt = T + 3000; return 0; } inline void esp_netif_sntp_deinit() { house.sntpAt = -1; }

struct esp_tls_t { int steps = 0; }; using esp_tls_error_handle_t = void *; struct esp_tls_cfg_t { int (*crt_bundle_attach)(void *); bool non_block; int timeout_ms; }; inline int esp_crt_bundle_attach(void *) { return 0; }
constexpr int ESP_TLS_ERR_SSL_WANT_READ = -0x6900, ESP_TLS_ERR_SSL_WANT_WRITE = -0x6880, MBEDTLS_ERR_SSL_FATAL_ALERT_MESSAGE = -0x7780, MBEDTLS_ERR_SSL_BAD_CERTIFICATE = -0x7A00;
struct Far { bool there = true, badCert = false; int refuse = 0; bool open = false; std::vector<uint8_t> toCoaster; std::function<void(const uint8_t *, size_t)> hear; std::string host; int port = 0, opens = 0; }; extern Far far;
extern int tlsLive; inline esp_tls_t *esp_tls_init() { tlsLive++; return new esp_tls_t; } inline int esp_tls_conn_destroy(esp_tls_t *t) { tlsLive--; far.open = false; delete t; return 0; }
int esp_tls_conn_new_async(const char *, int, int, const esp_tls_cfg_t *, esp_tls_t *); ssize_t esp_tls_conn_read(esp_tls_t *, void *, size_t); ssize_t esp_tls_conn_write(esp_tls_t *, const void *, size_t); inline ssize_t esp_tls_get_bytes_avail(esp_tls_t *) { return 0; }
inline int esp_tls_get_conn_sockfd(esp_tls_t *, int *fd) { *fd = 5; return 0; } inline int esp_tls_get_error_handle(esp_tls_t *, void **h) { *h = nullptr; return 0; } inline int esp_tls_get_and_clear_last_error(void *, int *code, int *flags) { *code = far.badCert ? 0x2700 : 0; *flags = 0; return 1; }
int mockSelect(timeval *t);
#define select(n, r, w, e, t) mockSelect(t)

#include <Arduino.h>
#include <Preferences.h>
#include <NimBLEDevice.h>
#include <driver/temperature_sensor.h>
#include <esp_bt.h>
#include <esp_rtc_time.h>
#include <esp_task_wdt.h>
#include <esp_timer.h>
#include <sys/time.h>
#include "board_layout.h"
#include "core/bottle.h"
#include "core/controls.h"
#include "core/heat.h"
#include "core/packets.h"
#include "core/plan.h"
#include "core/timer.h"
#include "net.h"

#if !LAYOUT_CHECKED
#warning "board_layout.h holds LED angles that are not yet checked against the finished board"
#endif

constexpr int PIN_MOTOR = 0, PIN_BUZZER = 1, PIN_BUTTON = 3, PIN_PT = 4, PIN_IR_EN = 5;
constexpr int PIN_FREE_A = 6, PIN_FREE_B = 20;
constexpr int PIN_LED_DATA = 7, PIN_LED_PWR = 10;
constexpr int PIN_PT_RANGE = 21;
constexpr uint32_t BUZZ_HZ = 2700;
constexpr uint8_t BUZZ_DUTY = 85;
constexpr uint8_t MOTOR_DUTY = 135;
static_assert(RELAY_BODY_MAX == sizeof(LightPlan), "the relay must let the longest plan through");
static_assert(12 + 9 * RELAY_CCS + 2 * sizeof STATE_CC + sizeof(Settings) + sizeof(Status) + sizeof(TimerState) + sizeof(Presence) + MAX_NAME + sizeof(LightPlan) + sizeof(AlarmList) + sizeof(LightNow) + sizeof(Press) <= STATE_MAX, "the longest state must fit into one message, or its last blocks are left out");
constexpr uint8_t MOTOR_DUTY_LEAST = 70;
constexpr ms_t MOTOR_KICK_MS = 60;
static_assert(MOTOR_DUTY <= MOTOR_DUTY_MAX && MOTOR_DUTY_LEAST < MOTOR_DUTY, "heat limit");
constexpr bool QUIET_IF_CLOCK_UNKNOWN = true;

ms_t nowMs() { return esp_timer_get_time() / 1000; }

struct Cutoff {
  esp_timer_handle_t h = nullptr;
  bool begin(void (*off)(void *), const char *name) { esp_timer_create_args_t a{}; a.callback = off; a.name = name; return esp_timer_create(&a, &h) == ESP_OK; }
  bool arm(uint32_t ms) { esp_timer_stop(h); return esp_timer_start_once(h, ms * 1000ULL) == ESP_OK; }
  void disarm() { esp_timer_stop(h); }
  bool armed() const { return esp_timer_is_active(h); }
} cutMotor, cutBuzzer, cutLamp;

HeatGuard heat;
namespace chip {
temperature_sensor_handle_t sensor = nullptr;
float read() {
  if (!sensor) {
    temperature_sensor_config_t c = TEMPERATURE_SENSOR_CONFIG_DEFAULT(-10, 80);
    if (temperature_sensor_install(&c, &sensor) != ESP_OK) { sensor = nullptr; return NAN; }
    if (temperature_sensor_enable(sensor) != ESP_OK) { temperature_sensor_uninstall(sensor); sensor = nullptr; return NAN; }
  }
  float t = NAN;
  return temperature_sensor_get_celsius(sensor, &t) == ESP_OK ? t : t >= HEAT_OFF_C ? t : NAN;
}
}
ms_t holdUntil = 0;
RTC_NOINIT_ATTR CrashLog crashLog;
bool ledLocked = false;
esp_err_t radioSleep = ESP_FAIL;
bool crashed() {
  switch (esp_reset_reason()) {
    case ESP_RST_PANIC: case ESP_RST_INT_WDT: case ESP_RST_TASK_WDT: case ESP_RST_WDT: case ESP_RST_BROWNOUT: return true;
    default: return false;
  }
}

constexpr bool RADIO_SLEEP = true;
extern "C" esp_err_t __real_esp_bt_controller_init(esp_bt_controller_config_t *cfg);
extern "C" esp_err_t __wrap_esp_bt_controller_init(esp_bt_controller_config_t *cfg) {
  if (RADIO_SLEEP) { cfg->sleep_mode = ESP_BT_SLEEP_MODE_1; cfg->sleep_clock = ESP_BT_SLEEP_CLOCK_MAIN_XTAL; }
  return __real_esp_bt_controller_init(cfg);
}

enum class Cal : uint8_t { None, Empty, Bottle, WaitBottle };
Preferences prefs;
Settings cfg;
Place place; Presence presence;
BottleSense bottle; Reminder rem; ReminderGate gate; Alerts alerts; Controls controls;
Ringer ring; Timer timer;
DrinkLog drinkLog;
bool pairing = false;
DayCount today; SharedDay shared; Party party; bool partyOn = false;
LightBrain brain;
char name[MAX_NAME + 1] = "Coaster";
float ambientLux = 100;
TaskHandle_t mainTask = nullptr;

bool dirtyCfg = false, dirtyLog = false, dirtyToday = false, dirtyMode = false, dirtyPresence = false, dirtyName = false, dirtyPlan = false, dirtyAlarms = false, dirtyHold = false, dirtyPress = false;
constexpr ms_t PRESS_REST_MS = 1000;
ms_t pressAt = 0;
void flashTick() {
  if (dirtyCfg) { dirtyCfg = false; prefs.putBytes("cfg", &cfg, sizeof cfg); }
  else if (dirtyLog) { dirtyLog = false; prefs.putBytes("log", &drinkLog, sizeof drinkLog); }
  else if (dirtyToday) { dirtyToday = false; prefs.putUShort("today", today.drinks); prefs.putInt("day", today.day); }
  else if (dirtyMode) { dirtyMode = false; prefs.putUChar("mode", (uint8_t)place.why); }
  else if (dirtyPresence) { dirtyPresence = false; prefs.putBytes("presence", &presence, sizeof presence); }
  else if (dirtyName) { dirtyName = false; prefs.putBytes("name", name, strlen(name)); }
  else if (dirtyPlan) { dirtyPlan = false; prefs.putBytes("plan", &brain.plan, brain.plan.size()); }
  else if (dirtyAlarms) { dirtyAlarms = false; prefs.putBytes("alarms", &brain.alarms.list, brain.alarms.list.size()); }
  else if (dirtyHold) { dirtyHold = false; uint8_t h[7]; brain.hold(h); prefs.putBytes("hold", h, sizeof h); }
  else if (dirtyPress && nowMs() - pressAt >= PRESS_REST_MS) { dirtyPress = false; prefs.putBytes("press", &brain.press, sizeof brain.press); }
}
void loadFlash() {
  if (prefs.getBytesLength("cfg") == sizeof cfg) { Settings s; prefs.getBytes("cfg", &s, sizeof s); cfg = acceptSettings(s, s); }
  if (cfg.quietStart > 23 || cfg.quietEnd > 23) { cfg.quietStart = 22; cfg.quietEnd = 7; }
  if (prefs.getBytesLength("log") == sizeof drinkLog) { prefs.getBytes("log", &drinkLog, sizeof drinkLog); if (!drinkLog.valid()) drinkLog = DrinkLog{}; }
  today.drinks = prefs.getUShort("today", 0); today.day = prefs.getInt("day", -1);
  place.load(prefs.getUChar("mode", 0));
  if (prefs.getBytesLength("presence") == sizeof presence) { prefs.getBytes("presence", &presence, sizeof presence); presence = acceptPresence(presence); }
  uint8_t n[MAX_NAME]; size_t len = prefs.getBytesLength("name");
  if (len <= sizeof n && prefs.getBytes("name", n, sizeof n) == len && nameOk(n, len)) { memcpy(name, n, len); name[len] = 0; }
  uint8_t b[sizeof(LightPlan)]; auto blob = [&](const char *key) { size_t k = prefs.getBytesLength(key); return k <= sizeof b && prefs.getBytes(key, b, sizeof b) == k ? k : 0; };
  if (size_t k = blob("plan")) brain.setPlan(b, k);
  if (size_t k = blob("alarms")) brain.setAlarms(b, k);
  if (size_t k = blob("hold")) brain.loadHold(b, k);
  if (size_t k = blob("press")) brain.loadPress(b, k, place.away());
  party.powerUp(today.drinks, cfg.goalSips);
}

ClockRule clockRule;
int64_t unixMs() { timeval t; gettimeofday(&t, nullptr); return t.tv_sec * 1000LL + t.tv_usec / 1000; }
void setClock(int64_t ms) { timeval t{(time_t)(ms / 1000), (suseconds_t)(ms % 1000 * 1000)}; settimeofday(&t, nullptr); }
uint32_t nowUnix() { return (uint32_t)(unixMs() / 1000); }
bool clockSet() { return ClockRule::known(unixMs()); }
int64_t localMs() { return unixMs() + cfg.tzOffsetMin * 60000LL; }
int64_t localSeconds() { return localMs() / 1000; }
bool quietNow(bool ifUnknown) { return quietAt(cfg, clockSet(), (int)((localSeconds() / 3600) % 24), ifUnknown); }
int32_t localDay() { return clockSet() ? (int32_t)(localSeconds() / 86400) : -1; }

namespace ir {
volatile uint16_t prox = 0, ambient = 0; volatile uint32_t count = 0; volatile bool sun = false;
constexpr uint32_t PAIRS = 4, READS = 8;
uint32_t adc() { uint32_t s = 0; for (uint32_t i = 0; i < READS; i++) s += analogRead(PIN_PT); return s; }
void range(bool low) { if (low) { pinMode(PIN_PT_RANGE, OUTPUT); digitalWrite(PIN_PT_RANGE, LOW); } else pinMode(PIN_PT_RANGE, INPUT); }
void task(void *) {
  bool low = false, first = true; float f = 0; int64_t t0 = esp_timer_get_time(); uint32_t onUs = 0;
  esp_task_wdt_add(nullptr);
  for (;;) {
    esp_task_wdt_reset();
    uint32_t on = 0, off = 0, n = 0; bool pinned = false;
    for (uint32_t tries = 0; n < PAIRS && tries < 2 * PAIRS; tries++) {
      vTaskDelay(2); uint32_t a = adc();
      bool ok = cutLamp.arm(IR_MAX_ON_MS);
      int64_t t1 = esp_timer_get_time(); digitalWrite(PIN_IR_EN, ok); vTaskDelay(2); uint32_t b = adc();
      int64_t lit = esp_timer_get_time() - t1; digitalWrite(PIN_IR_EN, LOW); cutLamp.disarm();
      if (ok) onUs += min<int64_t>(lit, IR_MAX_ON_MS * 1000);
      if (!ok || lit > IR_MAX_ON_MS * 1000 - 200) continue;
      off += a; on += b; n++; if (a > 3000 * READS || b > 3000 * READS) pinned = true;
    }
    if (pinned && !low) { low = true; range(true); continue; }
    if (n) {
      uint32_t mul = low ? 11 : 1, d = irLevel(on, off, n * READS, mul);
      on /= n * READS; off /= n * READS;
      sun = low && off > 3000;
      if (!sun) { if (first) { f = d; first = false; } f += (d - f) * 0.35f; }
      prox = (uint16_t)f; ambient = (uint16_t)min<uint32_t>(off * mul, 65535); count = count + 1;
      if (low && max(on, off) < 180) { low = false; range(false); }
    }
    vTaskDelay(lampPauseMs(onUs, (uint32_t)(esp_timer_get_time() - t0), 24));
    t0 = esp_timer_get_time(); onUs = 0;
  }
}
void begin() {
  range(false); analogReadResolution(12); analogSetPinAttenuation(PIN_PT, ADC_11db);
  xTaskCreate(task, "ir", 3072, nullptr, 1, nullptr);
}
}
uint16_t threshold(int pct) { return cfg.psEmpty + (uint32_t)(cfg.psBottle - cfg.psEmpty) * pct / 100; }
bool calibrated() { return cfg.psBottle > cfg.psEmpty + 20; }

namespace leds {
enum class Rail : uint8_t { Off, Rising, On } rail = Rail::Off;
constexpr ms_t RISE_MS = 12;
ms_t tOn = 0; int fails = 0;
rmt_data_t sym[NUM_LEDS * 24];

void send(const Frame<NUM_LEDS, Rgb> &f) {
  if (rail != Rail::On) return;
  eachBit(f, [](int i, BitTime t, void *) { sym[i].level0 = 1; sym[i].duration0 = t.high; sym[i].level1 = 0; sym[i].duration1 = t.low; }, nullptr);
  fails = rmtWrite(PIN_LED_DATA, sym, NUM_LEDS * 24, 20) ? 0 : fails + 1;
  if (fails >= LED_SEND_FAILS) { fails = 0; digitalWrite(PIN_LED_PWR, LOW); rail = Rail::Off; return; }
  delayMicroseconds(100);
}
bool want(bool on, ms_t now) {
  if (on && rail == Rail::Off) { digitalWrite(PIN_LED_PWR, HIGH); tOn = now; rail = Rail::Rising; }
  else if (on && rail == Rail::Rising && now - tOn > RISE_MS) rail = Rail::On;
  else if (!on && rail != Rail::Off) { send(Frame<NUM_LEDS, Rgb>{}); digitalWrite(PIN_LED_PWR, LOW); rail = Rail::Off; }
  return rail == Rail::On;
}
void begin() {
  pinMode(PIN_LED_DATA, OUTPUT); digitalWrite(PIN_LED_DATA, LOW);
  if (!rmtInit(PIN_LED_DATA, RMT_TX_MODE, RMT_MEM_NUM_BLOCKS_4, LED_TICK_HZ) && !rmtInit(PIN_LED_DATA, RMT_TX_MODE, RMT_MEM_NUM_BLOCKS_2, LED_TICK_HZ)) Serial.println("LED data: RMT start failed");
}
}

Player player;
Loads loads;
uint8_t applied = 0;

#define U(x) "c0a5e0" x "-7b1d-4c1a-9a5e-0c0a57e00001"
enum Ch : uint8_t { CH_NONE, CH_SETTINGS, CH_STATUS, CH_LOG, CH_TIME, CH_CONTROL, CH_LOG2 = 0x09, CH_TIMER, CH_PRESENCE, CH_NAME, CH_SHARED, CH_NET, CH_PLAN, CH_ALARMS, CH_LIGHT, CH_PRESS, CH_COUNT };
NimBLECharacteristic *ch[CH_COUNT] = {};
constexpr int NOTIFYING = 9;
#ifdef MYNEWT_VAL_BLE_STORE_MAX_CCCDS
static_assert(MYNEWT_VAL_BLE_STORE_MAX_CCCDS >= MYNEWT_VAL_BLE_STORE_MAX_BONDS * (NOTIFYING + 1), "a paired phone could not subscribe to everything");
#endif
volatile bool bleConnected = false;
volatile uint32_t came = 0, went = 0;
volatile uint16_t newest = 0;
constexpr ms_t CALM_AFTER_MS = 10000;
constexpr uint16_t CALM_MIN = 24, CALM_MAX = 48, CALM_SKIP = 4, CALM_TIMEOUT = 500;

constexpr size_t MAX_WRITE = 240, MAX_WRITE_OLD = 24;
constexpr uint16_t BY_RELAY = 0xFFF0;
struct Msg { uint8_t id, len; uint16_t conn; uint32_t no; const uint8_t *d; };
QueueHandle_t msgs; SemaphoreHandle_t msgDone; volatile uint32_t doneNo = 0;
struct LogStream { bool on = false, v2 = false; uint16_t conn = 0; uint32_t at = 0, end = 0; ms_t progress = 0; } logTx[NIMBLE_MAX_CONNECTIONS + 1];
class ServerCB : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer *, NimBLEConnInfo &ci) override { bleConnected = true; newest = ci.getConnHandle(); came = came + 1; }
  void onDisconnect(NimBLEServer *s, NimBLEConnInfo &, int) override { bleConnected = s->getConnectedCount() > 0;
    went = went + 1; NimBLEDevice::startAdvertising(); }
} serverCB;
class WriteCB : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic *c, NimBLEConnInfo &ci) override {
    static uint32_t no = 0;
    NimBLEAttValue v = c->getValue(); size_t n = v.size(); Msg m{}; m.conn = ci.getConnHandle();
    for (uint8_t i = 1; i < CH_COUNT; i++) if (ch[i] == c) m.id = i;
    if (!m.id || (m.id <= CH_LOG2 && (n == 0 || n > MAX_WRITE_OLD))) return;
    uint8_t *d = n && n <= MAX_WRITE ? (uint8_t *)malloc(n) : nullptr;
    if (d) { memcpy(d, v.data(), n); m.d = d; m.len = n; }
    if (m.id == CH_NET) {
      static const uint8_t zeros[MAX_WRITE] = {}; c->setValue(zeros, n <= MAX_WRITE ? n : MAX_WRITE); wipe((void *)v.data(), n);
    }
    m.no = ++no;
    if (xQueueSend(msgs, &m, pdMS_TO_TICKS(250)) != pdTRUE) { if (d) wipe(d, n); free(d); return; }
    if (mainTask) xTaskNotifyGive(mainTask);
    uint32_t t0 = millis();
    while (doneNo != m.no && millis() - t0 < 250) xSemaphoreTake(msgDone, pdMS_TO_TICKS(20));
  }
} writeCB;

void showBytes(Ch c, const void *v, size_t n) { vTaskSuspendAll(); ch[c]->setValue((const uint8_t *)v, n); xTaskResumeAll(); }
Settings shownCfg;
Status statusNow() {
  return {today.drinks, cfg.goalSips, place.away(), (uint8_t)bottle.state, rem.on, calibrated(), ir::prox, (uint16_t)min(ambientLux, 65535.0f), rem.clockS(nowMs()), nowUnix(), drinkLog.count};
}
size_t valueOf(uint8_t c, uint8_t *o, size_t room) {
  auto give = [&](const void *v, size_t n) -> size_t { if (n > room) return 0; memcpy(o, v, n); return n; };
  switch (c) {
    case CH_SETTINGS: return give(&shownCfg, sizeof shownCfg);
    case CH_STATUS: { const Status s = statusNow(); return give(&s, sizeof s); }
    case CH_TIMER: { const TimerState s = timer.state(nowMs()); return give(&s, sizeof s); }
    case CH_PRESENCE: return give(&presence, sizeof presence);
    case CH_NAME: return give(name, strlen(name));
    case CH_SHARED: return give(&shared, sizeof shared);
    case CH_PLAN: return give(&brain.plan, brain.plan.size());
    case CH_ALARMS: return give(&brain.alarms.list, brain.alarms.list.size());
    case CH_LIGHT: return give(&brain.pkt, sizeof brain.pkt);
    case CH_PRESS: return give(&brain.press, sizeof brain.press);
    default: return 0;
  }
}
void publish(Ch c) { uint8_t b[sizeof(LightPlan)]; showBytes(c, b, valueOf(c, b, sizeof b)); }
void push(Ch c) { publish(c); if (bleConnected) ch[c]->notify(); }
void publishSettings() { shownCfg = cfg; publish(CH_SETTINGS); net::changed(); }
void pushStatus() {
  push(CH_STATUS);
  static Status told{}; static int64_t toldFrom = 0; const Status s = statusNow(); const int64_t from = nowMs() / 1000 - s.sinceDrinkS;
  if (memcmp(&s, &told, offsetof(Status, prox)) || s.logCount != told.logCount || from > toldFrom + 2 || from < toldFrom - 2) { told = s; toldFrom = from; net::changed(); }
}
ms_t timerSent = 0;
void pushTimer(ms_t now) { timerSent = now; push(CH_TIMER); }
void advertiseName() {
  std::string n(name); NimBLEAdvertising *adv = NimBLEDevice::getAdvertising();
  vTaskSuspendAll(); NimBLEDevice::setDeviceName(n); adv->setName(n); xTaskResumeAll();
  adv->refreshAdvertisingData();
}
bool moved(bool changed, ms_t now, bool byItself = true) {
  if (changed && byItself) net::made(CH_CONTROL);
  if (changed) { dirtyMode = true; net::changed(); if (place.away()) { rem.drop(); brain.endLamp(); } else rem.drink(now); }
  return changed;
}
void lampTick(ms_t now) { gate.setPeriod(brain.remindersOn(), rem, now); if (brain.lampOn()) rem.drop(); }

Cal cal = Cal::None;
uint32_t calSum = 0; ms_t calT = 0, stableT = 0; uint8_t calN = 0; bool calThenBottle = false; uint16_t stableP = 0;
void calStart(Cal c, bool chain = false) { bottle.settle(); cal = c; calSum = 0; calN = 0; calT = nowMs(); calThenBottle = chain; }
void calTick(ms_t now, uint16_t p) {
  if (ir::sun) {
    if (now - calT > (cal == Cal::WaitBottle ? 60000 : 10000)) { cal = Cal::None; brain.flash(2); pushStatus(); }
    return;
  }
  if (cal == Cal::WaitBottle) {
    if (now - calT > 60000) { cal = Cal::None; return; }
    if (p < cfg.psEmpty + MIN_SPAN || abs((int)p - stableP) > stableP / 8 + 64) { stableP = p; stableT = now; }
    else if (now - stableT > 3000) calStart(Cal::Bottle);
    return;
  }
  if (now - calT < 400) return;
  calSum += p; if (++calN < 16) return;
  uint16_t avg = calSum / 16; bool ok = true; Cal was = cal; cal = Cal::None;
  if (was == Cal::Empty) { cfg.psEmpty = avg ? avg : 1; if (cfg.psBottle < cfg.psEmpty + MIN_SPAN) cfg.psBottle = 0; bottle.force(Bottle::Unknown); }
  else if (avg >= cfg.psEmpty + MIN_SPAN) { cfg.psBottle = avg; bottle.force(Bottle::On); }
  else ok = false;
  if (ok) { dirtyCfg = true; publishSettings(); }
  brain.flash(!ok ? 2 : was == Cal::Empty ? 0 : 1);
  if (was == Cal::Empty && calThenBottle) { cal = Cal::WaitBottle; calT = stableT = now; stableP = 0; }
  pushStatus();
}

LogStream &streamFor(uint16_t conn) {
  for (auto &t : logTx) if (t.on && t.conn == conn) return t;
  for (auto &t : logTx) if (!t.on) return t;
  return logTx[0];
}
void lightTick(ms_t now);
void handle(const Msg &m) {
  ms_t now = nowMs();
  auto u32 = [&](int o) { uint32_t v; memcpy(&v, m.d + o, 4); return v; };
  bool wanted = false;
  switch (m.id) {
    case CH_SETTINGS:
      if (m.len == sizeof(Settings)) { Settings n; memcpy(&n, m.d, sizeof n); cfg = acceptSettings(n, cfg); dirtyCfg = true; shownCfg = echoSettings(cfg, n); publish(CH_SETTINGS); wanted = true; }
      else publishSettings();
      break;
    case CH_TIME:
      if (m.len < 4 || u32(0) <= 1700000000UL) break;
      net::appTime();
      if (clockRule.app(u32(0) * 1000LL, unixMs())) setClock(u32(0) * 1000LL);
      if (m.len >= 8) { int32_t tz = (int32_t)u32(4); if (tz >= -1440 && tz <= 1440 && tz != cfg.tzOffsetMin) { cfg.tzOffsetMin = tz; dirtyCfg = true; publishSettings(); } }
      break;
    case CH_CONTROL:
      switch (m.len ? m.d[0] : 0) {
        case 1: if (m.conn != BY_RELAY) calStart(Cal::Bottle); break;
        case 2: if (m.conn != BY_RELAY) calStart(Cal::Empty); break;
        case 3: player.start(S_FIND, PR_FIND, B, now); break;
        case 4: if (today.undo()) dirtyToday = true; break;
        case 5: if (!place.away() && !brain.lampOn()) rem.start(now); break;
        case 9: if (rem.on) rem.dismiss(now); break;
        case 11: if (m.len == 1 && !place.away() && !brain.lampOn()) rem.drink(now); break;
        case 10:
          if (m.conn == BY_RELAY || m.len != 2 || place.away() || rem.on || ring.on() || player.calls()) break;
          if (m.d[1] == 1 && loads.mayTry(B, S_FEEL_CHIRP[0].ms)) player.start(S_FEEL_CHIRP, PR_FEEL, B, now); else if (m.d[1] == 2 && loads.mayTry(M, S_FEEL_VIBE[0].ms)) player.start(S_FEEL_VIBE, PR_FEEL, M, now);
          break;
        case 6: case 7: case 8: moved(place.command(m.d[0]), now, false); wanted = true; break;
      }
      break;
    case CH_LOG: {
      if (m.len < 2) break;
      uint32_t back = min<uint32_t>(m.d[0] | m.d[1] << 8, drinkLog.count);
      streamFor(m.conn) = {back > 0, false, m.conn, drinkLog.next - back, drinkLog.next, now}; break;
    }
    case CH_LOG2: {
      if (m.len < 4) break;
      uint32_t from = u32(0); if (from < drinkLog.first() || from > drinkLog.next) from = drinkLog.first();
      streamFor(m.conn) = {true, true, m.conn, from, drinkLog.next, now}; break;
    }
    case CH_TIMER:
      if (m.len == sizeof(TimerCmd)) {
        TimerCmd c; memcpy(&c, m.d, sizeof c);
        if (timer.command(c, ring, now) && c.op == 1 && timer.holds()) rem.drop();
      }
      pushTimer(now); break;
    case CH_PRESENCE:
      if (m.len == sizeof presence) { memcpy(&presence, m.d, sizeof presence); presence = acceptPresence(presence); dirtyPresence = wanted = true; }
      publish(CH_PRESENCE); break;
    case CH_NAME:
      wanted = nameOk(m.d, m.len);
      if (wanted && (m.len != strlen(name) || memcmp(name, m.d, m.len))) { memcpy(name, m.d, m.len); name[m.len] = 0; dirtyName = true; advertiseName(); }
      publish(CH_NAME); break;
    case CH_SHARED:
      if (m.len == sizeof shared) memcpy(&shared, m.d, sizeof shared);
      publish(CH_SHARED); break;
    case CH_NET: if (m.conn != BY_RELAY) net::command(m.d, m.len, now, m.conn); return;
    case CH_PLAN: if (brain.setPlan(m.d, m.len)) dirtyPlan = wanted = true; push(CH_PLAN); break;
    case CH_ALARMS: if (brain.setAlarms(m.d, m.len)) dirtyAlarms = wanted = true; push(CH_ALARMS); break;
    case CH_LIGHT: {
      const bool lit = brain.lampOn();
      if (!brain.setLight(m.d, m.len, now)) break;
      wanted = m.d[0] != 1;
      if (m.d[0] != 4) break;
      if (m.conn == BY_RELAY && place.away() && net::overtaken(CH_CONTROL)) brain.endLamp();
      else if (!moved(place.command(6), now, m.conn != BY_RELAY) && !lit && m.conn != BY_RELAY) net::made(CH_CONTROL);
      break;
    }
    case CH_PRESS: wanted = brain.setPress(m.d, m.len); publish(CH_PRESS); break;
  }
  lampTick(now);
  if (wanted && m.conn != BY_RELAY) net::made(m.id);
  if (m.id != CH_LOG && m.id != CH_LOG2) net::changed();
  lightTick(now); publish(CH_LIGHT);
  if (m.conn == BY_RELAY) pressAt = now - PRESS_REST_MS;
  pushStatus();
}
void relayLogTick(LogStream &t, ms_t now) {
  if (!net::online() || now - t.progress > 60000) { t.on = false; return; }
  LogEntry2 e[LOG_ENTRIES]; int n = 0; bool last = false; uint32_t at = max(t.at, drinkLog.first());
  while (n < LOG_ENTRIES && !last) { last = at >= t.end; e[n++] = last ? LogEntry2{t.end, {0, 0, 0xFFFF}} : LogEntry2{at, drinkLog.at(at)}; at++; }
  if (net::sendLog((const uint8_t *)e, n)) { t.at = at; t.progress = now; t.on = !last; }
}
void streamTick(LogStream &t, ms_t now) {
  if (!t.on) return;
  if (t.conn == BY_RELAY) { relayLogTick(t, now); return; }
  if (!bleConnected || now - t.progress > 5000) { t.on = false; return; }
  for (int k = 0; k < 4; k++) {
    if (t.at < drinkLog.first()) t.at = drinkLog.first();
    bool last = t.at >= t.end, ok = true;
    LogEntry e = last ? LogEntry{0, 0, 0xFFFF} : drinkLog.at(t.at);
    if (t.v2) { LogEntry2 l{last ? t.end : t.at, e}; ok = ch[CH_LOG2]->notify((const uint8_t *)&l, sizeof l, t.conn); }
    else if (!last) ok = ch[CH_LOG]->notify((const uint8_t *)&e, sizeof e, t.conn);
    if (!ok) return;
    t.progress = now;
    if (last) { t.on = false; return; }
    t.at++;
  }
}
void linkTick(ms_t now) {
  static uint32_t cameSeen = 0, wentSeen = 0; static ms_t calmAt = 0;
  const uint32_t c = came, w = went; const bool isNew = c != cameSeen, gone = w != wentSeen; cameSeen = c; wentSeen = w;
  if (isNew || gone) net::changed();
  if (const int who = net::asker(); who >= 0 && (isNew || gone)) {
    bool here = false; for (uint16_t h : NimBLEDevice::getServer()->getPeerDevices()) here |= h == who;
    if (!here || (isNew && newest == who)) net::askerLeft();
  }
  if (isNew) {
    pairing = false; publishSettings(); calmAt = now + CALM_AFTER_MS;
    if (NimBLEDevice::getServer()->getConnectedCount() < NIMBLE_MAX_CONNECTIONS) NimBLEDevice::startAdvertising();
  }
  bool busy = false; for (auto &t : logTx) busy |= t.on;
  if (calmAt && now >= calmAt && !busy) {
    calmAt = 0; for (uint16_t h : NimBLEDevice::getServer()->getPeerDevices()) NimBLEDevice::getServer()->updateConnParams(h, CALM_MIN, CALM_MAX, CALM_SKIP, CALM_TIMEOUT);
  }
  if (moved(place.link(bleConnected, isNew, gone, now), now)) pushStatus();
}
void bleBegin() {
  using P = NIMBLE_PROPERTY;
  NimBLEDevice::init(name); NimBLEDevice::setSecurityAuth(true, false, true);
  NimBLEServer *srv = NimBLEDevice::createServer(); srv->setCallbacks(&serverCB, false);
  NimBLEService *s = srv->createService(U("00"));
  ch[CH_SETTINGS]  = s->createCharacteristic(U("01"), P::READ | P::WRITE | P::WRITE_ENC);
  ch[CH_STATUS]    = s->createCharacteristic(U("02"), P::READ | P::NOTIFY);
  ch[CH_LOG]       = s->createCharacteristic(U("03"), P::WRITE | P::NOTIFY);
  ch[CH_TIME]      = s->createCharacteristic(U("04"), P::WRITE);
  ch[CH_CONTROL]   = s->createCharacteristic(U("05"), P::WRITE | P::WRITE_ENC);
  ch[CH_LOG2]      = s->createCharacteristic(U("09"), P::WRITE | P::NOTIFY);
  ch[CH_TIMER]     = s->createCharacteristic(U("0a"), P::READ | P::NOTIFY | P::WRITE | P::WRITE_ENC);
  ch[CH_PRESENCE]  = s->createCharacteristic(U("0b"), P::READ | P::WRITE | P::WRITE_ENC);
  ch[CH_NAME]      = s->createCharacteristic(U("0c"), P::READ | P::WRITE | P::WRITE_ENC);
  ch[CH_SHARED]    = s->createCharacteristic(U("0d"), P::READ | P::WRITE | P::WRITE_ENC);
  ch[CH_NET]       = s->createCharacteristic(U("0e"), P::READ | P::READ_ENC | P::NOTIFY | P::WRITE | P::WRITE_ENC, MAX_WRITE);
  ch[CH_PLAN]      = s->createCharacteristic(U("0f"), P::READ | P::NOTIFY | P::WRITE | P::WRITE_ENC);
  ch[CH_ALARMS]    = s->createCharacteristic(U("10"), P::READ | P::NOTIFY | P::WRITE | P::WRITE_ENC);
  ch[CH_LIGHT]     = s->createCharacteristic(U("11"), P::READ | P::NOTIFY | P::WRITE | P::WRITE_ENC);
  ch[CH_PRESS]     = s->createCharacteristic(U("12"), P::READ | P::NOTIFY | P::WRITE | P::WRITE_ENC);
  for (auto c : ch) if (c) c->setCallbacks(&writeCB);
  radioSleep = esp_bt_sleep_enable();
  Serial.printf("Bluetooth modem sleep: %s\n", esp_err_to_name(radioSleep));
  const uint8_t room[sizeof(LightPlan)] = {}; for (Ch c : {CH_NET, CH_PLAN, CH_ALARMS, CH_LIGHT}) showBytes(c, room, sizeof room);
  publishSettings(); for (Ch c : {CH_STATUS, CH_TIMER, CH_PRESENCE, CH_NAME, CH_SHARED, CH_PLAN, CH_ALARMS, CH_LIGHT, CH_PRESS}) publish(c);
  NimBLEAdvertising *adv = NimBLEDevice::getAdvertising(); adv->enableScanResponse(true); adv->addServiceUUID(U("00")); adv->setName(name);
  adv->setMinInterval(244); adv->setMaxInterval(338);
  adv->start();
}

ms_t testStart = -1, testFirst = 0;
LightBudget budget;
Painter<NUM_LEDS> painter(LED_TABLE);
Strength strength() { return {brain.press.vibration, brain.press.chirp, brain.press.silent()}; }
void testTick(ms_t now) {
  if (testStart < 0 || now - testStart < 3 * TEST_ALL_MS + NUM_LEDS * TEST_DOT_MS) return;
  testStart = digitalRead(PIN_BUTTON) == LOW && now - testFirst < LED_TEST_MAX_MS ? now : -1;
}
bool blocked(ms_t now) { return now < holdUntil || heat.tooHot(); }
void lightTick(ms_t now) {
  LightIn in; in.now = now; if (clockSet()) in.localMs = localMs();
  in.away = place.away(); in.hue = cfg.hue; in.lux = ambientLux; in.heat = heat.level();
  in.progress = fminf(1, (today.drinks + shared.on(localDay())) / (float)cfg.goalSips);
  if (testStart >= 0) in.testMs = (int)(now - testStart);
  in.waiting = cal == Cal::WaitBottle; in.pairing = pairing; in.party = partyOn; in.reminding = rem.on && (cfg.escalate & 1);
  if (!timer.holds()) in.reminderIn = reminderIn(rem, now, cfg.intervalMin);
  in.reminderSpan = cfg.intervalMin * 60000UL;
  const TimerState t = timer.state(now); in.timer = t.state; in.timerHue = t.hue; in.timerTotal = t.totalMs; in.timerLeft = t.remainingMs;
  in.ringing = (uint8_t)ring.who; in.asking = net::askedAt() >= 0 && cal == Cal::None && !blocked(now) && !ledLocked;
  const uint16_t todo = brain.tick(in);
  if (todo & LE_ALARM_STARTS) ring.start(Rings::Alarm, brain.alarms.ringing.flags, now);
  if (todo & LE_ALARM_STOPS) ring.stop();
  if (todo & LE_SAVE_ALARMS) { dirtyAlarms = true; push(CH_ALARMS); net::changed(); }
  if (todo & LE_SAVE_HOLD) dirtyHold = true;
  if (todo & LE_SAVE_PRESS) { dirtyPress = true; pressAt = now; push(CH_PRESS); net::changed(); }
  if (todo & LE_NEWS) net::changed();
  if (todo & LE_NOTIFY) push(CH_LIGHT);
}
void render(ms_t now, bool load) {
  static ms_t litAt = -DARK_OFF_MS;
  budget.max = net::radioOn() ? WIFI_LIMITS : LedLimits{};
  auto f = painter.out(brain.pkt, LED_TABLE, budget, heat, load, now, brain.asks, brain.dim);
  if (blocked(now)) f.clear();
  if (f.sum()) litAt = now;
  bool on = !blocked(now) && !ledLocked && (now - litAt < DARK_OFF_MS || player.needsRail(strength()) || (applied & M));
  bool sent = leds::want(on, now); if (sent) leds::send(f);
  budget.add(sent ? f.milliamps() : leds::rail == leds::Rail::Off ? 0 : MA_IDLE, sent ? f.brightestMa() : 0, now);
}

void bottleTick(ms_t now) {
  static uint32_t seen = 0; if (ir::count == seen) return; seen = ir::count;
  uint16_t p = ir::prox;
  if (testStart >= 0) return;
  if (cal != Cal::None) { calTick(now, p); return; }
  if (!calibrated()) return;
  BottleEvent e = bottle.update(now, p, ir::sun, threshold(50), threshold(30), cfg.minLiftMs, cfg.maxLiftMs);
  if (e == BottleEvent::None) return;
  if (e == BottleEvent::Lifted && bottle.liftSeen) ring.lifted(now);
  if (e == BottleEvent::Drink) {
    today.add(clockSet()); dirtyToday = true;
    drinkLog.add({nowUnix(), (uint16_t)min<ms_t>(bottle.lastLiftMs, 65535), (uint16_t)bottle.liftBySun}); dirtyLog = true;
    party.sip(today.drinks, cfg.goalSips);
    rem.drink(now);
  } else if (e == BottleEvent::LongReturn) rem.drink(now);
  pushStatus();
}
ms_t askedAt() {
  const ms_t t = net::askedAt(); if (t < 0 || cal == Cal::WaitBottle) return t;
  return brain.asksSince < 0 ? INT64_MAX : max(t, brain.asksSince);
}
void buttonTick(ms_t now) {
  if (testStart >= 0) return;
  Act a = controls.tick(digitalRead(PIN_BUTTON) == LOW, now, rem, pairing, {ring.on(), askedAt()});
  if (a == Act::None) return;
  place.touched(now);
  if (a == Act::PairingOn) { pairing = true; NimBLEDevice::startAdvertising(); }
  else if (a == Act::PairingOff) pairing = false;
  else if (a == Act::Recalibrate) { pairing = false; calStart(Cal::Empty, true); }
  else if (a == Act::ToggleMode) switch (tapMeans(brain.lampOn(), place.away(), brain.press.action == PRESS_OFF)) {
    case Tap::LampStarts: case Tap::LampEnds:
      if (brain.lampOn()) brain.endLamp(); else brain.startLamp();
      net::made(CH_LIGHT); net::made(CH_CONTROL); break;
    case Tap::BackToDesk: case Tap::GoAway: moved(place.tap(), now); break;
  }
  else if (a == Act::RingSilenced) ring.stop();
  else if (a == Act::Permission) net::button(now);
  lampTick(now); pushStatus();
}
void alertTick(ms_t now) {
  AlertOut o = alerts.tick({now, (uint8_t)(cfg.escalate & ~brain.mutes), quietNow(QUIET_IF_CLOCK_UNKNOWN)}, rem);
  o.still = brain.mutes & PF_NO_VIBRATION;
  player.play(o, PR_REMINDER, now);
  if (o.gaveUp) pushStatus();
}
void timerTick(ms_t now) {
  bool changed = timer.tick(ring, now);
  player.play(ring.tick(now), PR_RING, now);
  changed |= timer.tick(ring, now);
  if (changed) net::changed();
  if (changed || (!timer.idle() && now - timerSent >= 5000)) pushTimer(now);
}
void heatTick(ms_t now) {
  static ms_t tRead = 0, tLog = 0;
  if (now - tRead >= HEAT_READ_MS) { tRead = now; heat.reading(chip::read(), now); }
  heat.tick(now);
  if (now - tLog >= 10000) { tLog = now; Serial.printf("chip %.1f C%s%s, light %d %%, LEDs may use %.0f mA%s, radio sleep %s, memory free %u (least %u), loop stack left %u\n", heat.celsius(), heat.known(now) ? "" : " (old, sensor fails)", heat.tooHot() ? " TOO HOT" : "",
      (int)(heat.level() * 100), min(budget.caps(now).total, heat.cap()), ledLocked ? " (locked off after crashes)" : "", esp_err_to_name(radioSleep), (unsigned)ESP.getFreeHeap(), (unsigned)ESP.getMinFreeHeap(), (unsigned)uxTaskGetStackHighWaterMark(nullptr)); }
}
void outputTick(ms_t now) {
  static ms_t motorAt = 0; static uint8_t motorIs = 0, buzzIs = 0, buzz = BUZZ_DUTY, buzzFor = 100;
  const Strength s = strength();
  if ((applied & M && !cutMotor.armed()) || (applied & B && !cutBuzzer.armed())) player.cut();
  const uint8_t p = player.want(now, leds::rail == leds::Rail::On, s), w = loads.allow(p, blocked(now), now);
  if (p & ~w && !blocked(now)) player.cut();
  if (w & B && buzzFor != s.chirp) buzz = buzzDuty(buzzFor = s.chirp, BUZZ_DUTY);
  auto follow = [&](uint8_t bit, int pin, uint8_t &is, uint8_t duty, Cutoff &cut) {
    if (!(w & applied & bit) || duty == is) return;
    ledcWrite(pin, is = duty); if (!cut.armed()) ledcWrite(pin, 0);
  };
  follow(M, PIN_MOTOR, motorIs, now - motorAt < MOTOR_KICK_MS ? MOTOR_DUTY : motorDuty(s.force(), MOTOR_DUTY, MOTOR_DUTY_LEAST), cutMotor); follow(B, PIN_BUZZER, buzzIs, buzz, cutBuzzer);
  if (w == applied) return;
  if (w && !applied) render(now, true);
  auto set = [&](uint8_t bit, int pin, uint8_t duty, Cutoff &cut, uint32_t hardMs) {
    if ((w & bit) == (applied & bit)) return;
    if (!(w & bit)) { ledcWrite(pin, 0); cut.disarm(); }
    else if (cut.arm(hardMs)) ledcWrite(pin, duty);
  };
  set(B, PIN_BUZZER, buzz, cutBuzzer, BUZZER_ON.hardMs); set(M, PIN_MOTOR, MOTOR_DUTY, cutMotor, MOTOR_ON.hardMs);
  if (w & ~applied & M) { motorAt = nowMs(); motorIs = MOTOR_DUTY; }
  if (w & ~applied & B) buzzIs = buzz;
  applied = w;
}

void showNetwork(const uint8_t *d, size_t n, bool keep) {
  if (keep) showBytes(CH_NET, d, n);
  NimBLEServer *srv = NimBLEDevice::getServer();
  if (bleConnected) for (uint16_t h : srv->getPeerDevices()) if (srv->getPeerInfoByHandle(h).isEncrypted()) ch[CH_NET]->notify(d, n, h);
}
const net::Hooks NET_HOOKS = {
  valueOf,
  [](uint8_t cc, const uint8_t *d, size_t n) { handle({cc, (uint8_t)n, BY_RELAY, 0, d}); },
  showNetwork,
  []() -> uint8_t { return (uint8_t)place.why; },
  []() -> uint8_t { return NimBLEDevice::getServer()->getConnectedCount(); },
  [](int64_t ms) { if (clockRule.service(ms, unixMs())) setClock(ms); },
};

void setup() {
  pinMode(PIN_LED_PWR, OUTPUT); digitalWrite(PIN_LED_PWR, LOW);
  pinMode(PIN_LED_DATA, OUTPUT); digitalWrite(PIN_LED_DATA, LOW);
  for (int p : {PIN_IR_EN, PIN_MOTOR, PIN_BUZZER}) { pinMode(p, OUTPUT); digitalWrite(p, LOW); }
  setCpuFrequencyMhz(80);
  cutMotor.begin([](void *) { ledcWrite(PIN_MOTOR, 0); }, "motor"); cutBuzzer.begin([](void *) { ledcWrite(PIN_BUZZER, 0); }, "buzzer");
  cutLamp.begin([](void *) { digitalWrite(PIN_IR_EN, LOW); }, "lamp");
  pinMode(PIN_BUTTON, INPUT_PULLUP); pinMode(PIN_FREE_A, INPUT_PULLUP); pinMode(PIN_FREE_B, INPUT_PULLUP);
  ledcAttach(PIN_BUZZER, BUZZ_HZ, 8); ledcWrite(PIN_BUZZER, 0); ledcAttach(PIN_MOTOR, 20000, 8); ledcWrite(PIN_MOTOR, 0);
  Serial.begin(115200); Serial.setTxTimeoutMs(0);
  mainTask = xTaskGetCurrentTaskHandle();
  prefs.begin("coasterE", false); loadFlash();
  leds::begin(); ir::begin();
  if (!cfg.psEmpty) calStart(Cal::Empty, true);
  msgs = xQueueCreate(12, sizeof(Msg)); msgDone = xSemaphoreCreateBinary();
  rem.drink(nowMs()); bleBegin();
  vTaskPrioritySet(nullptr, 2);
  if (!LAYOUT_CHECKED) Serial.println("rev E firmware, LED angles not yet checked against the board");
  ms_t t = nowMs(); heat.reading(chip::read(), t); heat.begin(t);
  ledLocked = crashLog.start(crashed(), esp_rtc_get_time_us() / 1000);
  if (ledLocked) Serial.println("LED supply stays off: 3 restarts after faults within 10 minutes. Pull the cable to reset.");
  if (crashed()) { holdUntil = t + CRASH_HOLD_MS; Serial.printf("restart after a fault (reason %d)\n", (int)esp_reset_reason()); }
  else testStart = testFirst = t;
  if (cal != Cal::None) calT = t + 2000;
  net::begin(NET_HOOKS, ledLocked ? INT64_MAX : crashed() ? t + 60000 + (crashLog.oneLeft(esp_rtc_get_time_us() / 1000) ? CRASH_WINDOW_MS : 0) : 0);
  enableLoopWDT();
}
void loop() {
  static ms_t tAls = 0, tStatus = 0, tFrame = 0;
  ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(5));
  ms_t now = nowMs();

  linkTick(now);
  Msg m; while (xQueueReceive(msgs, &m, 0) == pdTRUE) { handle(m); if (m.id == CH_NET) wipe((void *)m.d, m.len); free((void *)m.d); doneNo = m.no; xSemaphoreGive(msgDone); }
  now = nowMs();
  heatTick(now); net::tick(now, heat.celsius(), heat.known(now), heat.tooHot());
  testTick(now); buttonTick(now); bottleTick(now);

  if (now - tAls > 2000) { tAls = now; if (bottle.state != Bottle::On) ambientLux = 0.7f * ambientLux + 0.3f * ir::ambient * 0.5f; }
  if (today.tick(localDay())) { party.newDay(); dirtyToday = true; }
  partyOn = party.tick(today.drinks, shared.on(localDay()), cfg.goalSips, now);

  if (moved(place.tick(presence, !timer.idle() || ring.on(), now), now)) pushStatus();
  lightTick(now); timerTick(now);
  gate.setPeriod(brain.remindersOn(), rem, now);
  if (gate.tick(rem, {now, cfg.intervalMin, place.away(), timer.holds(), bottle.state == Bottle::Lifted})) pushStatus();
  alertTick(now); outputTick(now);

  if (now - tFrame >= 33 || leds::rail == leds::Rail::Rising) {
    tFrame = now; if (bleConnected) { if (!timer.idle()) publish(CH_TIMER); publish(CH_LIGHT); }
    render(now, applied);
  }
  if (now - tStatus > 5000) { tStatus = now; pushStatus(); }
  for (auto &t : logTx) streamTick(t, now);
  flashTick();
}

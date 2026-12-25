#pragma once
#include "clock.h"

constexpr float LIMIT_MA = 140;
constexpr float LIMIT_MA_LONG = 120;
constexpr float LIMIT_MA_DAY = 50;
constexpr float LIMIT_MA_LOAD = 100;
constexpr float LIMIT_MA_FAULT = 30;
constexpr float GLOW_MA = 44;
constexpr float LED_MA_LONG = 10, LED_MA_PEAK = 37;
constexpr ms_t BURST_MS = 120000, BURST_FADE_MS = 10000, BURST_EVERY_MS = 30 * 60000;
constexpr ms_t DARK_OFF_MS = 1000;

constexpr float HEAT_DIM_C = 60;
constexpr float HEAT_OFF_C = 70;
constexpr float HEAT_ON_C = 55;
constexpr float HEAT_VALID_MIN_C = -20, HEAT_VALID_MAX_C = 125;
constexpr ms_t HEAT_READ_MS = 2000, HEAT_STALE_MS = 10000;
constexpr int HEAT_AVERAGE = 4;
constexpr float HEAT_DOWN_PER_S = 0.25f, HEAT_UP_PER_S = 0.05f;

struct OnTime { uint32_t maxOnMs, hardMs, storeMs, slow; };
constexpr OnTime MOTOR_ON{900, 1000, 2900, 20}, BUZZER_ON{450, 500, 2900, 20};
static_assert(MOTOR_ON.storeMs + 60000 / MOTOR_ON.slow < 6000 && BUZZER_ON.storeMs + 60000 / BUZZER_ON.slow < 6000, "10 percent of a minute");
constexpr uint32_t CALL_KEEP_MS = 900;
constexpr uint8_t MOTOR_DUTY_MAX = 145;

constexpr uint32_t IR_MAX_ON_MS = 5;
constexpr uint32_t IR_SHARE = 6;

constexpr ms_t CRASH_HOLD_MS = 10000;
constexpr int CRASH_LOCK = 3;
constexpr ms_t CRASH_WINDOW_MS = 10 * 60000;
constexpr ms_t LED_TEST_MAX_MS = 60000;
constexpr int LED_SEND_FAILS = 10;

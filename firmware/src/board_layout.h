#pragma once
#include <stdint.h>

#define LAYOUT_CHECKED 1

struct LedPos {
  float cwDeg;
  uint8_t trimPct;
};
constexpr int NUM_LEDS = 16;
constexpr LedPos LED_TABLE[NUM_LEDS] = {
  {258.12f,  48},
  {235.81f,  75},
  {214.19f,  72},
  {191.88f,  54},
  {168.12f,  23},
  {155.93f, 100},
  {114.07f, 100},
  {101.88f,  23},
  { 78.12f,  54},
  { 55.81f,  72},
  { 34.19f,  75},
  { 11.88f,  48},
  {348.12f,  41},
  {325.81f,  79},
  {304.19f,  79},
  {281.88f,  41},
};

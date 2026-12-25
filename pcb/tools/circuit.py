import os
SYMDIR = os.environ['KICAD10_SYMBOL_DIR']
LIBS = {'coaster': None}

R0805 = 'Resistor_SMD:R_0805_2012Metric'
C0805 = 'Capacitor_SMD:C_0805_2012Metric'
C1206 = 'Capacitor_SMD:C_1206_3216Metric'
R1206 = 'Resistor_SMD:R_1206_3216Metric'
SOT23 = 'Package_TO_SOT_SMD:SOT-23'
IR0805 = 'coaster:IR_0805_Everlight_17-21C'
RLCSC = {'10k': 'C17414', '5.1k': 'C27834', '100k': 'C149504', '330R': 'C17630', '33R': 'C17634', '10R': 'C17415', '1k': 'C17513', '51k': 'C17737'}
RLCSC_1206 = {'1R': 'C17928', '10R': 'C17903'}
CLCSC = {'100nF': 'C49678', '1uF': 'C28323', '10uF': 'C15850', '22uF': 'C45783', '47uF': 'C96123'}
NUM_LEDS = 16

HEIGHT = {'C2894731': 3.8, 'C165948': 3.4, 'C110293': 3.5, 'C94599': 3.3, 'C2934560': 3.35, 'C720477': 2.1, 'C6186': 1.8,
          'C96123': 1.8, 'C5378731': 1.5, 'C20617903': 1.45, 'C15127': 1.25, 'C20917': 1.25, 'C8545': 1.15,
          'C8598': 1.25, **{c: 0.65 for c in ('C17414', 'C27834', 'C149504', 'C17630', 'C17634', 'C17415', 'C17513', 'C17737', 'C17928', 'C17903')}, 'C111738': 1.45, 'C264434': 1.1, 'C100090': 1.1, 'C15850': 1.45, 'C45783': 1.45, 'C28323': 1.45, 'C49678': 1.45}

parts = []


def P(ref, lib, value, fp, lcsc, pins, block, mpn='', jlc=True):
    parts.append(dict(ref=ref, lib=lib, value=value, fp=fp, lcsc=lcsc, pins=pins, block=block, mpn=mpn, jlc=jlc))


def R(ref, val, a, b, block):
    P(ref, 'Device:R', val, R0805, RLCSC[val], {'1': a, '2': b}, block)


def R_1206(ref, val, a, b, block):
    P(ref, 'Device:R', val, R1206, RLCSC_1206[val], {'1': a, '2': b}, block)


def C(ref, val, a, b, block):
    P(ref, 'Device:C', val, C1206 if val == '47uF' else C0805, CLCSC[val], {'1': a, '2': b}, block)


P('J1', 'Connector:USB_C_Receptacle_USB2.0_16P', 'USB-C', 'coaster:USB_C_HRO_TYPE-C-31-M-12', 'C165948',
  {'A1': 'GND', 'A12': 'GND', 'B1': 'GND', 'B12': 'GND', 'A4': 'VBUS', 'A9': 'VBUS', 'B4': 'VBUS', 'B9': 'VBUS',
   'A5': 'CC1', 'B5': 'CC2', 'A6': 'USB_DP', 'B6': 'USB_DP', 'A7': 'USB_DN', 'B7': 'USB_DN',
   'A8': None, 'B8': None, 'SH': 'GND'}, 'power', 'HRO TYPE-C-31-M-12')
R('R1', '5.1k', 'CC1', 'GND', 'power')
R('R2', '5.1k', 'CC2', 'GND', 'power')
P('U9', 'coaster:TPS2553DBV', 'TPS2553DBVR-1', 'Package_TO_SOT_SMD:SOT-23-6', 'C111738',
  {'1': 'VBUS', '2': 'GND', '3': 'VBUS', '4': None, '5': 'ILIM', '6': '+5V'}, 'power', 'TPS2553DBVR-1')
R('R36', '51k', 'ILIM', 'GND', 'power')
C('C37', '100nF', 'VBUS', 'GND', 'power')
R_1206('R37', '1R', 'VBUS', 'VBUS_D', 'power')
C('C38', '22uF', 'VBUS_D', 'VBUS_M', 'power')
C('C39', '22uF', 'VBUS_M', 'GND', 'power')
R('R38', '10k', 'VBUS_D', 'GND', 'power')
P('U4', 'Regulator_Linear:AMS1117-3.3', 'AMS1117-3.3', 'Package_TO_SOT_SMD:SOT-223-3_TabPin2', 'C6186',
  {'1': 'GND', '2': '+3V3', '3': '+5V'}, 'power', 'AMS1117-3.3')
C('C3', '10uF', '+5V', 'GND', 'power')
C('C4', '22uF', '+3V3', 'GND', 'power')

esp = {'1': '+3V3', '2': 'EN', '3': 'PT_OUT', '4': 'IR_EN', '5': 'IO6', '6': 'LED_DATA', '7': 'IO8', '8': 'BOOT',
       '9': 'GND', '10': 'LED_EN', '11': 'RXD', '12': 'PT_RANGE', '13': 'USB_DN', '14': 'USB_DP', '15': 'BTN',
       '16': 'IO2', '17': 'BUZZER', '18': 'MOTOR', '19': 'GND'}
P('U1', 'RF_Module:ESP32-C3-WROOM-02', 'ESP32-C3-WROOM-02-N4', 'coaster:ESP32-C3-WROOM-02', 'C2934560', esp, 'mcu', 'ESP32-C3-WROOM-02-N4')
C('C6', '10uF', '+3V3', 'GND', 'mcu')
C('C7', '100nF', '+3V3', 'GND', 'mcu')
R('R3', '10k', '+3V3', 'EN', 'mcu')
C('C8', '1uF', 'EN', 'GND', 'mcu')
SWTS = 'Button_Switch_SMD:SW_SPST_TS-1088-xR020'
P('SW3', 'Switch:SW_Push', 'RESET', SWTS, 'C720477', {'1': 'EN', '2': 'GND'}, 'mcu', 'TS-1088-AR02016')
R('R4', '10k', '+3V3', 'BOOT', 'mcu')
P('SW2', 'Switch:SW_Push', 'BOOT', SWTS, 'C720477', {'1': 'BOOT', '2': 'GND'}, 'mcu', 'TS-1088-AR02016')
R('R5', '10k', '+3V3', 'IO2', 'mcu')
R('R6', '10k', '+3V3', 'IO8', 'mcu')
for i, (n, net) in enumerate([('+5V', '+5V'), ('3V3', '+3V3'), ('GND', 'GND'), ('IO21', 'PT_RANGE'), ('IO20', 'RXD'),
                              ('LED IN', 'LED_DATA_5V'), ('LED OUT', 'LED_DOUT'), ('IO6', 'IO6')]):
    P(f'TP{i+1}', 'Connector:TestPoint', n, 'coaster:TestPad_D1.5mm', '', {'1': net}, 'mcu', jlc=False)

P('SW1', 'Switch:SW_Push', 'CLICK', 'coaster:SW_Alps_SKRTLAE010', 'C110293',
  {'1': 'BTN', '2': 'GND'}, 'io', 'Alps SKRTLAE010')
P('D4', 'Device:LED', 'IR 850nm', IR0805, 'C264434', {'1': 'IR_K', '2': 'IR_A'}, 'io', 'HIR17-21C/L289/TR8')
R('R27', '10R', '+3V3', 'IR_R', 'io')
R('R12', '33R', 'IR_R', 'IR_A', 'io')
P('Q6', 'Transistor_FET:AO3400A', 'AO3400A', SOT23, 'C20917', {'1': 'IR_EN', '2': 'GND', '3': 'IR_K'}, 'io', 'AO3400A')
R('R11', '100k', 'IR_EN', 'GND', 'io')
P('Q7', 'coaster:PT17-21C', 'PT17-21C', IR0805, 'C100090', {'1': 'PT_OUT', '2': '+3V3'}, 'io', 'PT17-21C/L41/TR8')
R('R9', '10k', 'PT_OUT', 'GND', 'io')
R('R10', '1k', 'PT_OUT', 'PT_RANGE', 'io')

P('Q2', 'Transistor_FET:AO3401A', 'AO3401A', SOT23, 'C15127', {'1': 'LED_PG', '2': '+5V', '3': '+5V_LED'}, 'drv', 'AO3401A')
R('R13', '100k', '+5V', 'LED_PG', 'drv')
C('C11', '1uF', '+5V', 'LED_PG', 'drv')
P('Q3', 'Transistor_FET:2N7002', '2N7002', SOT23, 'C8545', {'1': 'LED_EN', '2': 'GND', '3': 'LED_PGD'}, 'drv', '2N7002')
R('R14', '10k', 'LED_PGD', 'LED_PG', 'drv')
C('C5', '100nF', 'LED_PG', '+5V_LED', 'drv')
R('R15', '100k', 'LED_EN', 'GND', 'drv')
C('C1', '47uF', '+5V_LED', 'GND', 'drv')
C('C2', '47uF', '+5V_LED', 'GND', 'drv')

P('U5', '74xGxx:74AHCT1G125', 'SN74AHCT1G125', 'Package_TO_SOT_SMD:SOT-23-5', 'C20617903',
  {'1': 'GND', '2': 'LED_DATA', '3': 'GND', '4': 'LED_DATA_5V', '5': '+5V_LED'}, 'ring', 'SN74AHCT1G125DBVR(UMW)')
C('C36', '100nF', '+5V_LED', 'GND', 'ring')
R('R26', '100k', 'LED_DATA', 'GND', 'ring')
R('R17', '330R', 'LED_DATA_5V', 'LED1_DIN', 'ring')
din = lambda i: 'LED_DOUT' if i > NUM_LEDS else f'LED{i}_DIN'
for i in range(1, NUM_LEDS + 1):
    P(f'LED{i}', 'coaster:SK6812MINI-EA', 'SK6812MINI-EA', 'coaster:LED_SK6812MINI-EA_ReverseMount', 'C5378731',
      {'1': '+5V_LED', '2': din(i + 1), '3': 'GND', '4': din(i)}, 'ring', 'SK6812MINI-EA')
for i in range(NUM_LEDS):
    C(f'C{20 + i}', '100nF', '+5V_LED', 'GND', 'ring')

P('M1', 'coaster:MOTOR_SMD', 'Vibration motor', 'coaster:Motor_KOTL_Z3OC1T8219731', 'C2894731',
  {'1': '+5V_LED', '2': 'MOT_N', 'MP': 'GND'}, 'drv', 'KOTL Z3OC1T8219731')
P('D1', 'Device:D_Schottky', 'B5819W', 'Diode_SMD:D_SOD-123', 'C8598', {'1': '+5V_LED', '2': 'MOT_N'}, 'drv', 'B5819W SL')
P('Q4', 'Transistor_FET:AO3400A', 'AO3400A', SOT23, 'C20917', {'1': 'MOTOR', '2': 'GND', '3': 'MOT_N'}, 'drv', 'AO3400A')
R('R19', '100k', 'MOTOR', 'GND', 'drv')
P('BZ1', 'Device:Buzzer', 'MLT-8530', 'coaster:Buzzer_MLT-8530', 'C94599', {'1': 'BUZ_P', '2': 'BUZ_N'}, 'drv', 'MLT-8530')
R_1206('R20', '10R', '+5V', 'BUZ_P', 'drv')
P('D2', 'Device:D_Schottky', 'B5819W', 'Diode_SMD:D_SOD-123', 'C8598', {'1': 'BUZ_P', '2': 'BUZ_N'}, 'drv', 'B5819W SL')
P('Q5', 'Transistor_FET:AO3400A', 'AO3400A', SOT23, 'C20917', {'1': 'BUZZER', '2': 'GND', '3': 'BUZ_N'}, 'drv', 'AO3400A')
R('R22', '100k', 'BUZZER', 'GND', 'drv')

for i in range(3):
    P(f'H{i+1}', 'Mechanical:MountingHole', 'M2', 'coaster:Hole_2.4mm_bare', '', {}, 'mcu', jlc=False)

BY_REF = {p['ref']: p for p in parts}
assert len(BY_REF) == len(parts), 'duplicate reference'

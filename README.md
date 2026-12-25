# ryvia

a smart coaster for your water bottle. it glows when it's time to drink.

![ryvia](pictures/coaster.png)

## how it works

- an infrared sensor under the bottle sees when you lift it
- no sip for a while? it glows, chirps and vibrates
- 16 rgb leds shine down onto the desk through windows in the board
- the button turns it into a lamp
- the iphone app sets the timer, alarms, lights and drink goal

## why

my bottle is always on my desk and i still forget to drink.

## inside

![parts](pictures/parts.png)
![board](pictures/pcb_iso_3d.png)
![app](pictures/app.png)

the board is 91 x 91 x 1 mm, with an esp32-c3, usb-c, a vibration motor and a buzzer.

## files

- `pcb` kicad files, schematic pdf, gerbers, and the python scripts that draw and route the board
- `firmware` c++ for the esp32-c3, made with platformio
- `cad` the four case parts as step files
- `app` the iphone app and the bluetooth library it uses
- `BOM.csv` every part, with links

the lettering on the ordered board was added straight to the gerbers, so the pictures here show the older lettering.

## try it

- firmware: `cd firmware && pio run -t upload`
- firmware tests: `sh firmware/test/host/run.sh`
- app: open `app/coaster-ios/Coaster.xcodeproj` in xcode, pick your team, press play, then tap try the demo

## status

the first boards are being made at jlcpcb. nothing has run on a real coaster yet, only in tests on a computer.

more at [ryvia.xyz](https://ryvia.xyz)

#!/bin/zsh
cd "${0:A:h}"; source env.sh; set -e
q() { "$@" 2> >(grep -v Fontconfig >&2) }
q "$KPY" gen_pcb.py; q "$KPY" route.py
q "$KCLI" pcb drc --severity-all --schematic-parity --exit-code-violations -o ../coaster-drc.rpt ../coaster.kicad_pcb
python3 export_jlc.py

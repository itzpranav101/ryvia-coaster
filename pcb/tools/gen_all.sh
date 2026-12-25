#!/bin/zsh
cd "${0:A:h}"; source env.sh; set -e
python3 symlib.py; python3 make_fps.py; python3 gen_sch.py; cd ..
q() { "$@" 2> >(grep -v Fontconfig >&2) }
q "$KCLI" sch erc --severity-all -o coaster-erc.rpt coaster.kicad_sch
q "$KCLI" sch export netlist -o coaster.net coaster.kicad_sch
q "$KCLI" sch export pdf -o coaster-schematic.pdf coaster.kicad_sch

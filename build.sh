#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/oss-cad-suite/bin:$PATH"
SRCS="rtl/life_top.v rtl/life_engine.v rtl/life_core.v rtl/sdpram.v rtl/spi_slave.v dvi/pll720.v dvi/tmds-channel.v"
mkdir -p build
echo ">>> synth"
yosys -D INV_BTN=1 -D IS_ELVDS=0 -q -p "read_verilog -sv $SRCS; synth_gowin -json build/life.json -family gw2a -setundef"
echo ">>> place & route"
nextpnr-himbaechel --timing-allow-fail -r --json build/life.json --write build/life_pnr.json \
  --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=tangnano20k.cst
echo ">>> pack"
gowin_pack -d GW2A-18C -o build/life.fs build/life_pnr.json
echo ">>> built build/life.fs"
[ "${1:-}" != "noflash" ] && openFPGALoader -b tangnano20k build/life.fs || true

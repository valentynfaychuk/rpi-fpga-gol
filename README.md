# rpi5-fpga-gol

**Conway's Game of Life** running **entirely on FPGA** (Tang Nano 20K), driven by a Raspberry Pi 5 over 5 dupont wires (SPI).

- 320×180 grid
- 1280×720@60 HDMI output directly from the FPGA
- ~45 generations per second
- Pi acts as a "conductor" injecting small disturbances to keep the simulation lively and interesting forever

## Hardware it was tested on

- **Raspberry Pi 5** (aarch64, Void Linux, `pixi-void`)
- **Sipeed Tang Nano 20K** (Gowin GW2AR-18C)
- 5 dupont wires for SPI + USB cable for power + JTAG
- Open-source Gowin toolchain (oss-cad-suite)

## Features

- Pure hardware cellular automaton (no soft CPU)
- Clean single-color blue-white shaded 4×4 cell rendering with subtle animation
- High-rate small "droplets" (gliders, R-pentominoes, LWSS, tiny raw seeds) injected constantly
- Big **EQTYLAB** text cast in the center every ~60 seconds as a major visual event
- No automatic full reseeds — the Pi keeps the world from turning into static ash

## Wiring

**Full detailed map (including tips, pull resistors, and verification) is in [WIRING.md](WIRING.md).**

Quick reference:

| Signal | Pi 40-pin | Dir     | Tang Nano pin |
|--------|-----------|---------|---------------|
| MOSI   | 19        | Pi → FPGA | 29          |
| MISO   | 21        | FPGA → Pi | 31          |
| SCLK   | 23        | Pi → FPGA | 30          |
| CS_n   | 24        | Pi → FPGA | 27          |
| GND    | 25 (or any) | —       | Any GND     |

**Always** also plug in the USB cable between Pi and Tang Nano (power + JTAG + extra ground path).

See **WIRING.md** for the complete pinout, connection tips, SPI configuration, and troubleshooting.

## Build & Deploy (on the Raspberry Pi 5)

You need `oss-cad-suite` installed on the Pi.

```bash
cd rpi5-fpga-gol
./build.sh
```

This will:
1. Synthesize with yosys
2. Place & route with nextpnr-himbaechel
3. Pack with gowin_pack
4. Flash to the Tang Nano 20K SRAM

## Run the Conductor

The Pi constantly feeds the FPGA with disturbances:

```bash
sudo python3 pi/conduct.py
```

This keeps the simulation from ever going static. You will see:
- Constant small droplets of activity
- A big "EQTYLAB" text shape appearing in the center roughly every minute

## SPI Protocol (Pi → FPGA)

- `0x00` — force full reseed
- `0x10 <pid> <x> <y>` — drop a pre-defined pattern (0=glider, 1=R-pent, 2=LWSS, ...)
- `0x20 <al> <ah> <v>` — raw single cell set at address
- `0x42` — small droplet shower in the center (diagnostic / manual trigger)

## Project Structure

```
rpi5-fpga-gol/
├── build.sh
├── tangnano20k.cst
├── rtl/
│   ├── life_top.v          # video + color + SPI command parser
│   ├── life_engine.v       # double-buffered Life + injection
│   ├── life_core.v         # streaming 3x3 neighborhood updater
│   └── ...
├── dvi/                    # TMDS + PLL (720p)
├── pi/
│   └── conduct.py          # the disturbance injector (run on Pi)
└── sim/                    # optional iverilog testbenches
```

## Notes

- Both sides are 3.3V — direct wiring, no level shifters.
- The FPGA does all the heavy lifting (parallel CA + video). The Pi only sends small commands.
- Pull-downs on SCLK/MOSI and pull-up on CS in the .cst keep the design quiet when the link is idle or temporarily disconnected.

## License

Public domain / MIT — do whatever you want with it.

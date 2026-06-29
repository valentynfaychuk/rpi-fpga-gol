# Dupont Wires Map (SPI Link)

This project uses a 5-wire SPI connection between the **Raspberry Pi 5** and the **Tang Nano 20K** FPGA board.

**Important:**
- Both sides are 3.3V logic — **direct connection, no level shifters**.
- Always connect the USB cable as well (provides power to the FPGA + common ground + JTAG programming).
- On the Pi, enable SPI once: `dtparam=spi=on` in `/boot/config.txt`.

## Pin Mapping

| Signal | Raspberry Pi 40-pin Header | Direction     | Tang Nano 20K Pin | Notes |
|--------|----------------------------|---------------|-------------------|-------|
| MOSI   | 19                         | Pi → FPGA     | 29                | Master Out Slave In |
| MISO   | 21                         | FPGA → Pi     | 31                | Master In Slave Out (optional but recommended) |
| SCLK   | 23                         | Pi → FPGA     | 30                | SPI Clock |
| CS_n   | 24                         | Pi → FPGA     | 27                | Chip Select (active low) |
| GND    | 25 (or 6, 9, 14, 20, 30, 34, 39) | Common | Any GND pin       | **Required** for signal reference |

### Recommended GND
- Pi pin 25 is convenient (right next to CS).
- Tang Nano: any ground pin on the header.

## Physical Connection Tips

- Use good quality female-to-female Dupont (jumper) wires.
- Keep wires as short as practical to reduce noise.
- The CST file configures:
  - `spi_sclk` and `spi_mosi`: `PULL_MODE=DOWN`
  - `spi_cs_n`: `PULL_MODE=UP`
  - This keeps the FPGA side quiet if the Pi is not driving the bus.

## SPI Configuration on Pi

```bash
# One-time setup
sudo raspi-config          # or manually:
# dtparam=spi=on  in /boot/config.txt

# Reboot after changing config.txt
sudo reboot
```

The device appears as `/dev/spidev0.0`.

All SPI commands from the conductor must be run with `sudo` (or add your user to the `spi` group).

## Verification

You can test basic link health with the conductor's diagnostic:

```bash
sudo python3 pi/conduct.py   # or use the one-off diag in README
```

If the link is broken you will typically see:
- No visible effect from injections
- Random noise on screen (floating inputs)
- LED behavior not reacting to commands

## FPGA Pin Constraints Reference

From `tangnano20k.cst`:

```
IO_LOC  "spi_sclk" 30;
IO_LOC  "spi_mosi" 29;
IO_LOC  "spi_cs_n" 27;
IO_LOC  "spi_miso" 31;
```

These numbers refer to the physical pin numbers on the Tang Nano 20K header.

## Notes from Development

- Tested with 1 MHz SPI clock (reliable over typical Dupont wires).
- Higher speeds (up to ~2 MHz) are possible with very short, high-quality wires.
- The FPGA oversamples the SPI signals on its 27 MHz clock (no PLL required on the slave side).

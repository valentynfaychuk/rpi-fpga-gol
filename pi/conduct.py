#!/usr/bin/env python3
"""
Conductor script that runs on the Raspberry Pi 5.

It constantly injects small "droplets" (gliders, R-pentominoes, LWSS, tiny seeds)
into the FPGA Game of Life over the 5-wire SPI link.

Every ~60 seconds it also casts a large "EQTYLAB" text shape as a major visual event.

This keeps the simulation from ever turning into static ash while creating
interesting ongoing evolution.

Run with:
    sudo python3 pi/conduct.py
"""
import os, fcntl, struct, ctypes, time, random, math, sys

SPEED = 1_000_000   # reliable over dupont wires; can try 1500000 if solid wiring
MAGIC = 0x6b
def _IOW(nr, sz): return (1 << 30) | (sz << 16) | (MAGIC << 8) | nr
WR_MODE, WR_BITS, WR_SPEED = _IOW(1,1), _IOW(3,1), _IOW(4,4)
def MSG(n): return _IOW(0, n*32)

W, H = 320, 180
MARGIN = 12

def spi_open():
    fd = os.open("/dev/spidev0.0", os.O_RDWR)
    fcntl.ioctl(fd, WR_MODE,  struct.pack("B", 0))
    fcntl.ioctl(fd, WR_BITS,  struct.pack("B", 8))
    fcntl.ioctl(fd, WR_SPEED, struct.pack("I", SPEED))
    return fd

def send(fd, data):
    """one CS transaction carrying command bytes"""
    n = len(data)
    tx = ctypes.create_string_buffer(bytes(data))
    rx = ctypes.create_string_buffer(n)
    tr = struct.pack("QQIIHBBBBBB", ctypes.addressof(tx), ctypes.addressof(rx),
                     n, SPEED, 0, 8, 0, 0, 0, 0, 0)
    fcntl.ioctl(fd, MSG(1), tr)
    return rx.raw

# pattern ids (match life_top.v)
PID_GLIDER = 0
PID_RPENT  = 1
PID_LWSS   = 2
PID_TOAD   = 3
PID_BEACON = 4

def cmd_reseed(): return [0x00]
def cmd_drop(pid, x, y):
    return [0x10, pid & 0xff, x & 0xff, y & 0xff]
def cmd_set(addr, val):
    al = addr & 0xff; ah = (addr >> 8) & 0xff
    return [0x20, al, ah, 1 if val else 0]

def place(fd, pid, x, y):
    send(fd, cmd_drop(pid, x, y))

def reseed(fd):
    send(fd, cmd_reseed())

def paint_cells(fd, cells):
    """cells = list of (x,y) to set live. Batched in one xfer."""
    pkt = []
    for (x,y) in cells:
        if 0 <= x < W and 0 <= y < H:
            addr = y * W + x
            pkt += cmd_set(addr, 1)
    if pkt:
        send(fd, pkt)

def clear_rect(fd, x0, y0, x1, y1):
    pkt = []
    for y in range(max(0,y0), min(H,y1)):
        for x in range(max(0,x0), min(W,x1)):
            addr = y*W + x
            pkt += cmd_set(addr, 0)
    if pkt: send(fd, pkt)

def make_ring(cx, cy, r, n=40):
    pts = []
    for i in range(n):
        a = 2*math.pi * i / n
        x = int(cx + r * math.cos(a))
        y = int(cy + r * math.sin(a) * 0.6)
        pts.append((x,y))
    return pts

def make_text_gol(cx, cy):
    # crude block letters "GOL" ~ 5x7 style, scaled x2-ish
    pts = []
    # G
    for dy in range(7):
        pts += [(cx-6, cy+dy-3), (cx-5, cy+dy-3)]
        if dy in (0,6): pts += [(cx-4,cy+dy-3),(cx-3,cy+dy-3)]
        if dy == 3: pts += [(cx-4, cy+dy-3)]
    # O
    for dy in range(7):
        pts += [(cx, cy+dy-3), (cx+4, cy+dy-3)]
        if dy in (0,6):
            for dx in range(1,4): pts.append((cx+dx, cy+dy-3))
    # L
    for dy in range(7):
        pts += [(cx+7, cy+dy-3), (cx+8, cy+dy-3)]
        if dy == 6:
            for dx in range(2,6): pts.append((cx+7+dx, cy+dy-3))
    return pts

def make_text_eqtylab(cx, cy, scale=3):
    """Big EQTYLAB text cast as a periodic (every ~60s) disturbance.
    Large scaled letters are painted live. The Life field then "eats" and interacts
    with the text shape, creating interesting evolving structures. Looks like a
    title/logo being projected onto the living field.
    """
    text = "EQTYLAB"
    # crude 5x7 bitmaps (rows top to bottom), 5 cols
    font = {
        'E': ["11111", "10000", "11110", "10000", "10000", "10000", "11111"],
        'Q': ["01110", "10001", "10001", "10001", "10001", "01101", "01110"],
        'T': ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
        'Y': ["10001", "10001", "01010", "00100", "00100", "00100", "00100"],
        'L': ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
        'A': ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
        'B': ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    }
    letter_w = 5
    spacing = 1
    pts = []
    total_w = len(text) * (letter_w + spacing) - spacing
    start_x = cx - (total_w * scale) // 2
    base_y = cy - (7 * scale) // 2
    for i, ch in enumerate(text):
        bmp = font.get(ch, ["00000"]*7)
        lx = start_x + i * (letter_w + spacing) * scale
        for ry, row in enumerate(bmp):
            for rx, c in enumerate(row):
                if c == '1':
                    for sy_ in range(scale):
                        for sx_ in range(scale):
                            px = lx + rx * scale + sx_
                            py = base_y + ry * scale + sy_
                            if 0 <= px < W and 0 <= py < H:
                                pts.append((px, py))
    return pts

def paint_rect(fd, x0, y0, w, h, val=1):
    """Fill a rectangle - very visible 'life bomb'. Sends in small batches for reliability over the wires."""
    cells = []
    for dy in range(h):
        y = y0 + dy
        if 0 <= y < H:
            for dx in range(w):
                x = x0 + dx
                if 0 <= x < W:
                    cells.append((x, y))
    # send in small groups so each CS transaction is short
    batch = []
    for i, (x,y) in enumerate(cells):
        batch += cmd_set(y*W + x, val)
        if len(batch) > 60 or i == len(cells)-1:
            if batch:
                send(fd, batch)
            batch = []
            time.sleep(0.003)  # tiny gap between batches

def spark_bar(fd, y, val=1):
    """A long horizontal line of life - produces waves/gliders often. Small batches."""
    batch = []
    for x in range(MARGIN, W-MARGIN, 2):
        batch += cmd_set(y * W + x, val)
        if len(batch) > 60:
            send(fd, batch)
            batch = []
            time.sleep(0.002)
    if batch:
        send(fd, batch)

def force_obvious_cross(fd):
    """Drop a nice 'shower' of small droplets in the center area.
    This is a manual test for a visible cluster of disturbances without a big dying rectangle.
    """
    print("Dropping a center shower of gliders and r-pents (good long disturbances)...")
    for _ in range(5):
        x = random.randint(100, 220)
        y = random.randint(50, 130)
        pid = random.choice([PID_GLIDER, PID_RPENT])
        place(fd, pid, x, y)
        time.sleep(0.08)
    print("Shower sent. Should create sustained moving/chaotic activity in center.")

def diag_test(fd):
    """Full diagnostic: send 0x00 to force a reseed (wakes a settled grid).
    Also test a center shower.
    """
    print("=== SPI link + injection diagnostic ===")
    rx2 = send(fd, [0x00])
    print("0x00 (reseed) tx, rx during it:", rx2.hex())
    print("If the screen now shows a fresh random soup, at least 0x00 command arrived and reseed works.")
    print("Watch the Tang LED when running -- it should react to injections.")
    force_obvious_cross(fd)

def tiny_raw_droplet(fd, x, y):
    """A very small raw 'droplet' using 0x20. Good minimal disturbance.
    This L-shape often creates quick local birth/death or starts a small oscillator.
    """
    cells = [(x, y), (x+1, y), (x, y+1)]  # small L
    batch = []
    for cx, cy in cells:
        if 0 <= cx < W and 0 <= cy < H:
            addr = cy * W + cx
            al = addr & 0xff
            ah = (addr >> 8) & 0xff
            batch += [0x20, al, ah, 1]
    if batch:
        send(fd, batch)

def main():
    fd = spi_open()
    print("Life conductor @ %.1f MHz  grid %dx%d" % (SPEED/1e6, W, H))
    print("Constantly dropping small 'droplets' (gliders, r-pents, tiny seeds) at random positions.")
    print("Big EQTYLAB text is cast on the field every minute as a major periodic disturbance.")
    print("Ctrl-C to stop.\n")
    t = 0
    last_text_time = time.time() - 55  # trigger first one reasonably soon, then every 60s

    while True:
        # Core: constantly drop small droplets in random places.
        # This is "sporadic external events" from the Pi over the wires.
        # FPGA does the fast parallel evolution — that's what makes it impressive and smooth.
        #
        # Considerably increased rate to prevent "desert" (mostly static ash).
        num_drops = random.randint(3, 8)
        for _ in range(num_drops):
            pid = random.choice([PID_GLIDER, PID_GLIDER, PID_RPENT, PID_RPENT, PID_LWSS])
            x = random.randint(MARGIN, W - MARGIN - 6)
            y = random.randint(MARGIN, H - MARGIN - 4)
            place(fd, pid, x, y)
            time.sleep(0.02)  # tight spacing

        # Stronger tiny raw droplets for fine-grained constant input
        num_tiny = random.randint(2, 5)
        for _ in range(num_tiny):
            x = random.randint(5, W-5)
            y = random.randint(5, H-5)
            tiny_raw_droplet(fd, x, y)

        # More frequent small local disturbances for visible activity
        if random.random() < 0.45:
            cx = random.randint(40, W-40)
            cy = random.randint(25, H-25)
            if random.random() < 0.6:
                # small horizontal or vertical spark (good for creating waves)
                length = random.randint(4, 9)
                for dx in range(length):
                    addr = cy * W + (cx + dx)
                    al = addr & 0xff
                    ah = (addr >> 8) & 0xff
                    send(fd, [0x20, al, ah, 1])
            else:
                # small rect — kept small to avoid overpopulation black hole
                paint_rect(fd, cx, cy, random.randint(4,7), random.randint(4,7))

        # Periodic big disturbance: cast large EQTYLAB text every minute.
        # This "titles" the living field with a big recognizable shape that then
        # gets beautifully mangled by the ongoing Life + small droplets.
        now = time.time()
        if now - last_text_time > 60:
            pts = make_text_eqtylab(W // 2, H // 2, scale=3)
            if pts:
                paint_cells(fd, pts)
            last_text_time = now
            print("  >>> BIG EQTYLAB TEXT CAST <<<")

        t += 1
        if t % 5 == 0:
            print("  dropped ~%d droplets at t=%d  (much higher rate for lively field)" % (num_drops + num_tiny, t))
            sys.stdout.flush()

        # Much higher rate: 0.2-0.6s between groups → considerable increase in disturbances
        time.sleep(random.uniform(0.2, 0.6))

if __name__ == "__main__":
    main()

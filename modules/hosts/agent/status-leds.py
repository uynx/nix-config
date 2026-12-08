import mmap
import os
import struct
import sys
import time

# Only these pins are proven LEDs on EC 17B1EMS1.109; GPIO7A (0x2f bit 2) cut the display and network.
PORT = 0x34C
BATTERY_LED = (0x2D, 0x06)
SATA_LED = (0xFDAE0000, 0x5C0, 0x84000600, 0x84000201)

port = os.open("/dev/port", os.O_RDWR)


def ec_rd(a):
    os.pwrite(port, bytes([a >> 8, a & 0xFF]), PORT + 1)
    return os.pread(port, 1, PORT + 3)[0]


def ec_wr(a, v):
    os.pwrite(port, bytes([a >> 8, a & 0xFF, v]), PORT + 1)


chip = (ec_rd(0xFF00), ec_rd(0xFF24))
fw = bytes(ec_rd(0xF4A0 + i) for i in range(12))
if chip != (0xC0, 0x07) or fw != b"17B1EMS1.109":
    sys.exit(f"unknown EC {chip} {fw}; not touching pins")

base, off, native, dark = SATA_LED
mem = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
pad = mmap.mmap(mem, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=base)

reg, mask = BATTERY_LED
while True:
    if struct.unpack_from("<I", pad, off)[0] == native:
        struct.pack_into("<I", pad, off, dark)
    v = ec_rd(reg)
    if v & mask:
        ec_wr(reg, v & ~mask)
    time.sleep(0.2)

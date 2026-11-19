"""Кадр видеопамяти SSD1306 (1024 байта) из вывода tools/peek.sh -> PNG, увеличенный в 5 раз.

    sh tools/peek.sh b_fb 256 > fb.txt
    py -3 tools/fb2png.py fb.txt fb.png

Формат кадра: 8 страниц по 128 байт, бит D0 байта - верхняя точка столбца страницы.
Только стандартная библиотека (zlib), PIL не нужен.
"""
import struct
import sys
import zlib

SCALE = 5
ON, OFF = (40, 200, 255), (10, 10, 30)


def main():
    words = [int(w, 16) for w in open(sys.argv[1]).read().split()[1:]]
    fb = b"".join(struct.pack("<I", w) for w in words)
    if len(fb) != 1024:
        sys.exit(f"ожидалось 1024 байта, прочитано {len(fb)}")

    w, h = 128 * SCALE, 64 * SCALE
    rows = []
    for y in range(h):
        py = y // SCALE
        row = bytearray([0])
        for x in range(w):
            px = x // SCALE
            on = (fb[(py // 8) * 128 + px] >> (py % 8)) & 1
            row += bytes(ON if on else OFF)
        rows.append(bytes(row))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(b"".join(rows)))
           + chunk(b"IEND", b""))
    with open(sys.argv[2], "wb") as f:
        f.write(png)


if __name__ == "__main__":
    main()

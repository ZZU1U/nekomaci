#!/usr/bin/env python3
"""Extract the clock's actual bitmap lettering, not the unrelated Dasaji UI font.

Usage: python3 tools/build-reference-lettering.py path/to/neko_clock.nar
Uses only Python's standard library. The source archive is never executed.
"""
import collections
import hashlib
import json
import struct
import sys
import zlib
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / 'uebersicht-widgets/lib/companion/reference-bitmaps.js'
INK = (74, 76, 89)


def png_pixels(data):
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise ValueError('Expected a PNG source image')
    offset, compressed, palette, transparency = 8, b'', [], b''
    while offset < len(data):
        length = struct.unpack('>I', data[offset:offset+4])[0]
        tag, chunk = data[offset+4:offset+8], data[offset+8:offset+8+length]
        if tag == b'IHDR':
            width, height, depth, kind, _, _, interlaced = struct.unpack('>IIBBBBB', chunk)
        elif tag == b'PLTE':
            palette = [tuple(chunk[i:i+3]) for i in range(0, len(chunk), 3)]
        elif tag == b'tRNS':
            transparency = chunk
        elif tag == b'IDAT':
            compressed += chunk
        offset += length + 12
    if depth != 8 or interlaced or kind not in (2, 3, 6):
        raise ValueError('Expected non-interlaced 8-bit RGB, RGBA or indexed source')
    channels = {2: 3, 3: 1, 6: 4}[kind]
    stride = width * channels
    raw, previous, pixels = zlib.decompress(compressed), bytearray(stride), []
    for y in range(height):
        method = raw[y*(stride+1)]
        row = bytearray(raw[y*(stride+1)+1:(y+1)*(stride+1)])
        for i in range(stride):
            left = row[i-channels] if i >= channels else 0
            above = previous[i]
            corner = previous[i-channels] if i >= channels else 0
            if method == 1:
                predictor = left
            elif method == 2:
                predictor = above
            elif method == 3:
                predictor = (left+above)//2
            elif method == 4:
                p = left+above-corner
                distances = (abs(p-left), abs(p-above), abs(p-corner))
                predictor = (left, above, corner)[distances.index(min(distances))]
            elif method == 0:
                predictor = 0
            else:
                raise ValueError('Invalid PNG filter')
            row[i] = (row[i]+predictor) & 255
        for x in range(width):
            start = x*channels
            if kind == 3:
                index = row[start]
                color = palette[index]
                alpha = transparency[index] if index < len(transparency) else 255
            else:
                color = tuple(row[start:start+3])
                alpha = row[start+3] if kind == 6 else 255
            pixels.append((*color, alpha))
        previous = row
    return width, height, pixels


def main(archive_path):
    archive_path = Path(archive_path)
    digits, words = [], {}
    with ZipFile(archive_path) as archive:
        def image(number):
            name = f'shell/master/surface{number:04}.png'
            return name, png_pixels(archive.read(name))

        def bitmap(number, color, bounds=None, trim=True):
            name, (width, height, pixels) = image(number)
            x0, y0, x1, y1 = bounds or (0, 0, width-1, height-1)
            mask = [[pixels[y*width+x][:3] == color and pixels[y*width+x][3] > 128
                     for x in range(x0, x1+1)] for y in range(y0, y1+1)]
            if trim:
                xs = [x for row in mask for x, bit in enumerate(row) if bit]
                ys = [y for y, row in enumerate(mask) if any(row)]
                if not xs or not ys:
                    raise ValueError(f'No ink found in {name}')
                left, right, top, bottom = min(xs), max(xs), min(ys), max(ys)
                mask = [row[left:right+1] for row in mask[top:bottom+1]]
                x0, x1, y0, y1 = x0+left, x0+right, y0+top, y0+bottom
            return {'source': name, 'bounds': [x0, y0, x1, y1],
                    'rows': [''.join('1' if bit else '0' for bit in row) for row in mask]}

        for digit in range(10):
            digits.append(bitmap(2000+digit, INK, trim=False))
        # The source-derived zero had only a small hole at the top and a solid
        # lower body. Keep its two-pixel strokes, but open the centre fully.
        # Apply this here, not just in generated data, so rebuilding is safe.
        zero = digits[0]
        for y in range(3, 11):
            row = list(zero['rows'][y])
            row[3:6] = '000'
            zero['rows'][y] = ''.join(row)
        zero['corrections'] = [{'kind': 'open-counter', 'bounds': [3, 3, 5, 10]}]
        for i, month in enumerate(['january','february','march','april','may','june',
                                   'july','august','september','october','november','december']):
            _, (_, _, pixels) = image(1980+i)
            colors = collections.Counter(p[:3] for p in pixels if p[3] > 128 and p[:3] != (0, 0, 0))
            words[month] = bitmap(1980+i, colors.most_common(1)[0][0])
        for day, left, right in [('sun',35,51),('mon',65,84),('tue',97,113),
                                 ('wed',127,145),('thu',158,174),('fri',191,203),('sat',219,235)]:
            words[day] = bitmap(1700, INK, (left,130,right,137))
        for word, number, bounds in [('hour',1500,(85,86,111,95)),
                                     ('minute',1500,(196,86,235,95)),
                                     ('date',1520,(4,5,30,13)),('week',1520,(75,5,103,13))]:
            words[word] = bitmap(number, (0,0,0), bounds)
    provenance = {'url': 'http://haka.sakura.ne.jp/neko/neko_clock.nar',
                  'sha256': hashlib.sha256(archive_path.read_bytes()).hexdigest()}
    content = '// Generated by tools/build-reference-lettering.py from the original clock graphics.\n'
    content += '// Original lettering artwork: personal use only; see REFERENCE-LETTERING.md.\n'
    content += 'export const REFERENCE_SOURCE = '+json.dumps(provenance, indent=2)+';\n'
    content += 'export const REFERENCE_DIGITS = '+json.dumps(digits, indent=2)+';\n'
    content += 'export const REFERENCE_WORDS = '+json.dumps(words, indent=2)+';\n'
    OUT.write_text(content)
    print(f'Extracted {len(digits)} digits and {len(words)} exact word bitmaps → {OUT.name}')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    main(sys.argv[1])

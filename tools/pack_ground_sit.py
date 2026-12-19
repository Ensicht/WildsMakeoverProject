"""Pack the floor-sit curves for Lua without changing the source table or its public shape."""
import math
import re
import struct

# Only literal frame arrays and the three existing byte streams match. Leave
# unfamiliar fields in plain Lua so an updated export remains usable.
_TRACK = re.compile(r'(\["(?:frames|seated_hands)"\]=)\{(\{[-0-9.e+,]+\}(?:,\{[-0-9.e+,]+\})+)\}')
_RAW = re.compile(r'"((?:\\[0-9]{3}){512,})"')


def _literal(blob):
    # A fixed escape width also works when the next byte is a decimal digit.
    return '"' + ''.join(chr(n) if 32 <= n < 127 and n not in (34, 92)
                         else f'\\{n:03d}' for n in blob) + '"'


def _decoder(width, scale):
    names = [f'v{i}' for i in range(width)]
    stride = width * 3
    return f'''local function points{width}(data)
    local rows = {{table.unpack({{}}, 1, #data // {stride})}}
    for offset = 1, #data, {stride} do
        local {','.join(names)} = string.unpack("<{'i3' * width}", data, offset)
        rows[1 + (offset-1) // {stride}] = {{{','.join(f'{v}/{scale}' for v in names)}}}
    end
    return rows
end
'''


def pack_ground_sit(raw):
    """Keep a track verbatim unless every scaled value round-trips bit for bit."""
    source = raw.decode('utf-8')
    decoders = {}

    def convert(match):
        rows = [row.split(',') for row in match[2][1:-1].split('},{')]
        width = len(rows[0])
        if width not in (6, 24) or any(len(row) != width for row in rows):
            return match[0]
        scale = 10_000_000 if width == 6 else 1_000_000
        blob = bytearray()
        for row in rows:
            for token in row:
                if re.fullmatch('-?[0-9]+', token):
                    return match[0]
                value = float(token)
                if not math.isfinite(value * scale):
                    return match[0]
                n = round(value * scale)
                if not -(1 << 23) <= n < 1 << 23 or struct.pack('<d', n / scale) != struct.pack('<d', value):
                    return match[0]
                blob.extend(n.to_bytes(3, 'little', signed=True))
        decoders[width] = scale
        return f'{match[1]}points{width}({_literal(blob)})'

    compact = _TRACK.sub(convert, source)
    if not decoders:
        return raw

    def rotation(match):
        stream = bytes(int(match[1][i + 1:i + 4]) for i in range(0, len(match[1]), 4))
        return _literal(stream)

    body = _RAW.sub(rotation, compact)
    header = '-- 在第一次贴地坐下时还原原始坐标。多人共用，后续动作直接读取。' + '\n'
    methods = ''.join(_decoder(width, scale) for width, scale in sorted(decoders.items()))
    return (header + methods + body).encode('utf-8')

"""Makes RAR 4 archives (format version 29, solid too): no free program does. Meant to use everything a reader must
know, not to pack well. What it makes was compared with 7-Zip's reading; the samples in data/locked/solid4_* are from it."""
import heapq, random, struct, zlib

BASE_LENGTH = [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224]
BITS_LENGTH = [0] * 8 + [1] * 4 + [2] * 4 + [3] * 4 + [4] * 4 + [5] * 4
BITS_DISTANCE = [0, 0, 0, 0] + [n for k in range(1, 16) for n in (k, k)] + [16] * 14 + [18] * 12
BASE_DISTANCE = [sum(1 << b for b in BITS_DISTANCE[:i]) for i in range(60)]
BASE_NEAR, BITS_NEAR = [0, 4, 8, 16, 32, 64, 128, 192], [2, 2, 3, 4, 5, 6, 6, 6]
SIZES = [299, 60, 17, 28]
FILTERS = {'delta': (29, 0x0E06077D), 'e8': (53, 0xAD576887), 'e8e9': (57, 0x3CD7E57E), 'rgb': (149, 0x1C2C5DC8),
           'audio': (216, 0xBC85E701), 'itanium': (120, 0x3769893F)}


class Bits:
    def __init__(self):
        self.value, self.count, self.out = 0, 0, bytearray()

    def put(self, value, n):
        assert 0 <= value < 1 << n or n == 0
        self.value = self.value << n | value
        self.count += n
        while self.count >= 8:
            self.count -= 8
            self.out.append(self.value >> self.count)
            self.value &= (1 << self.count) - 1

    def align(self):
        if self.count:
            self.put(0, 8 - self.count)

    def done(self):
        self.align()
        return bytes(self.out)


def lengths_of(counts, most=15):
    """Huffman's code lengths, none above most"""
    while True:
        heap = [(c, i, (i,)) for i, c in enumerate(counts) if c]
        result = [0] * len(counts)
        if len(heap) == 1:
            result[heap[0][1]] = 1
            return result
        heapq.heapify(heap)
        while len(heap) > 1:
            a, b = heapq.heappop(heap), heapq.heappop(heap)
            for i in a[2] + b[2]:
                result[i] += 1
            heapq.heappush(heap, (a[0] + b[0], a[1], a[2] + b[2]))
        if max(result, default=0) <= most:
            return result
        counts = [(c + 1) // 2 for c in counts]


def codes_of(lengths):
    code, result = 0, {}
    for n in range(1, 16):
        for i, l in enumerate(lengths):
            if l == n:
                result[i] = (code, n)
                code += 1
        code <<= 1
    return result


def slot(bases, value):
    return max(i for i, b in enumerate(bases) if b <= value)


def number(bits, value):
    """as the filters' machine has them"""
    if value < 16:
        bits.put(0, 2), bits.put(value, 4)
    elif value < 256:
        bits.put(1, 2), bits.put(value, 8)
    elif value >= 0xFFFFFF00:
        bits.put(1, 2), bits.put(value & 255, 12)
    elif value < 65536:
        bits.put(2, 2), bits.put(value, 16)
    else:
        bits.put(3, 2), bits.put(value, 32)


def program(name):
    """some bytes with the size and checksum that a filter of RAR is known by (its program itself is not needed)"""
    size, crc = FILTERS[name]
    table = [0] * 256
    for i in range(256):
        c = i
        for _ in range(8):
            c = c >> 1 ^ (0xEDB88320 if c & 1 else 0)
        table[i] = c
    top = {t >> 24: i for i, t in enumerate(table)}
    for k in range(1 << 20):
        head = struct.pack('<I', k) + bytes(size - 8)
        now, want = zlib.crc32(head) ^ 0xFFFFFFFF, crc ^ 0xFFFFFFFF
        steps = []
        for _ in range(4):
            i = top[want >> 24]
            steps.append(i)
            want = (want ^ table[i]) << 8 & 0xFFFFFFFF
        tail = bytearray()
        for i in reversed(steps):
            tail.append((now ^ i) & 255)
            now = now >> 8 ^ table[i]
        code = head + bytes(tail)
        x = 0
        for b in code:
            x ^= b
        if x == 0:
            assert zlib.crc32(code) == crc and len(code) == size
            return code


class Packer:
    """the files of one solid group, one call of file() for each"""
    def __init__(self, seed=1):
        self.random = random.Random(seed)
        self.history = bytearray()
        self.places = {}
        self.last = [0, 0, 0, 0]
        self.last_length = 0
        self.lengths = [0] * sum(SIZES)
        self.keep = False
        self.programs = []

    def tokens(self, data):
        h, r = self.history, self.random
        at, end = len(h), len(h) + len(data)
        h += data
        while at < end:
            room = min(end - at, 258)
            key = bytes(h[at:at + 3])
            before = self.places.get(key, -1) if len(key) == 3 else -1
            token = None
            if room >= 2:
                for i, d in enumerate(self.last):
                    n = 0
                    while d and n < room and h[at + n] == h[at - d + n]:
                        n += 1
                    if n >= 4 and r.random() < 0.7:
                        if i == 0 and n >= self.last_length > 0 and r.random() < 0.8:
                            token = ('again', self.last_length)
                            n = self.last_length
                        else:
                            n = min(n, 257)
                            token = ('rep', i, n)
                        break
            if not token and before >= 0:
                d, n = at - before, 0
                while n < room and h[at + n] == h[before + n]:
                    n += 1
                if d < 1 << 22 and n >= 3 + (d >= 0x2000) + (d >= 0x40000):
                    token = ('match', d, n)
            if not token and room >= 2 and r.random() < 0.3:
                for d in (1, 2, 3, 4, 7, 20, 60, 100, 200, 256):
                    if d <= at and h[at:at + 2] == h[at - d:at - d + 2]:
                        token, n = ('near', d), 2
                        break
            if not token:
                yield ('byte', h[at])
                n = 1
            else:
                yield token
                self.note(token, n)
            for i in range(at, min(at + n, end - 2)):
                self.places[bytes(h[i:i + 3])] = i
            at += n

    def note(self, token, n):
        kind = token[0]
        if kind == 'rep':
            d = self.last.pop(token[1])
            self.last.insert(0, d)
        elif kind in ('match', 'near'):
            self.last = [token[1]] + self.last[:3]
        self.last_length = n

    def symbols(self, tokens):
        """(table, symbol) or (None, value, bits)"""
        out, lows = [], []
        for t in tokens:
            k = t[0]
            if k == 'byte':
                out.append((0, t[1]))
            elif k == 'again':
                out.append((0, 258))
            elif k == 'filter':
                out.append((0, 257))
                out += [(None, b, 8) for b in t[1]]
            elif k == 'rep':
                out.append((0, 259 + t[1]))
                s = slot(BASE_LENGTH, t[2] - 2)
                out += [(3, s), (None, t[2] - 2 - BASE_LENGTH[s], BITS_LENGTH[s])]
            elif k == 'near':
                s = slot(BASE_NEAR, t[1] - 1)
                out += [(0, 263 + s), (None, t[1] - 1 - BASE_NEAR[s], BITS_NEAR[s])]
            else:
                d, n = t[1], t[2] - 3 - (t[1] >= 0x2000) - (t[1] >= 0x40000)
                s = slot(BASE_LENGTH, n)
                out += [(0, 271 + s), (None, n - BASE_LENGTH[s], BITS_LENGTH[s])]
                s = slot(BASE_DISTANCE, d - 1)
                rest = d - 1 - BASE_DISTANCE[s]
                out.append((1, s))
                if s < 10:
                    out.append((None, rest, BITS_DISTANCE[s]))
                else:
                    if BITS_DISTANCE[s] > 4:
                        out.append((None, rest >> 4, BITS_DISTANCE[s] - 4))
                    lows.append(len(out))
                    out.append((2, rest & 15))
        # sixteen low parts in a row like the one before them take one symbol
        i, before = 0, 0
        while i < len(lows):
            row = [out[k][1] for k in lows[i:i + 16]]
            if len(row) == 16 and set(row) == {before}:
                out[lows[i]] = (2, 16)
                for k in lows[i + 1:i + 16]:
                    out[k] = (None, 0, 0)
                i += 16
            else:
                before = row[0]
                i += 1
        return out

    def tables(self, bits, counts):
        new = sum((lengths_of(c) for c in counts), [])
        bits.align()
        bits.put(0, 1)
        differ = self.random.random() < 0.5
        bits.put(differ, 1)
        old = self.lengths if differ else [0] * len(new)
        steps, i = [], 0
        while i < len(new):
            n = 1
            while i + n < len(new) and new[i + n] == new[i]:
                n += 1
            if new[i] == 0 and n >= 3:
                n = min(n, 138)
                steps.append((19, n - 11, 7) if n >= 11 else (18, n - 3, 3))
            elif i and new[i] == new[i - 1] and n >= 3:
                n = min(n, 138)
                steps.append((17, n - 11, 7) if n >= 11 else (16, n - 3, 3))
            else:
                n = 1
                steps.append(((new[i] - old[i]) & 15, 0, 0))
            i += n
        self.lengths = new
        levels = lengths_of([sum(s[0] == k for s in steps) for k in range(20)], 14)
        i = 0
        while i < 20:
            n = 0
            while i + n < 20 and levels[i + n] == 0:
                n += 1
            if n >= 3:
                n = min(n, 17)
                bits.put(15, 4), bits.put(n - 2, 4)
                i += n
            else:
                bits.put(levels[i], 4)
                i += 1
        codes = codes_of(levels)
        for symbol, extra, n in steps:
            bits.put(*codes[symbol]), bits.put(extra, n)
        self.codes, place = [], 0
        for size in SIZES:
            self.codes.append(codes_of(new[place:place + size]))
            place += size

    def filter(self, name, start, length, registers=(), again=False):
        """for a block that begins start bytes behind the place of the token"""
        b = Bits()
        flags = 0x80 | 0x20 | (0x10 if registers else 0)
        new = name not in self.programs
        if new:
            number(b, len(self.programs) + 1)
            self.programs.append(name)
        else:
            number(b, self.programs.index(name) + 1)
        if start >= 258:
            flags |= 0x40
            start -= 258
        number(b, start), number(b, length)
        if registers:
            b.put(sum(1 << i for i, _ in registers), 7)
            for _, value in registers:
                number(b, value)
        if new:
            code = program(name)
            number(b, len(code))
            for c in code:
                b.put(c, 8)
        data = b.done()
        n = len(data)
        if n <= 6:
            return bytes([flags | n - 1]) + data
        if n < 263:
            return bytes([flags | 6, n - 7]) + data
        return bytes([flags | 7, n >> 8, n & 255]) + data

    def file(self, data, filters=(), block=5000, new_tables=None):
        """filters: (at, name, start, length, registers), at: the byte of data in front of which it is told"""
        bits, r = Bits(), self.random
        cuts = sorted({f[0] for f in filters} | {0})
        tokens = []
        for i, cut in enumerate(cuts):
            for f in filters:
                if f[0] == cut:
                    tokens.append(('filter', self.filter(*f[1:])))
            tokens += self.tokens(data[cut:cuts[i + 1] if i + 1 < len(cuts) else None])
        blocks = [tokens[i:i + block] for i in range(0, len(tokens), block)] or [[]]
        for i, part in enumerate(blocks):
            symbols = self.symbols(part) + [(0, 256)]
            counts = [[0] * n for n in SIZES]
            for s in symbols:
                if s[0] is not None:
                    counts[s[0]][s[1]] += 1
            if i or not self.keep:
                self.tables(bits, [[c + 1 for c in t] if not self.keep_small else t for t in counts])
            for s in symbols:
                if s[0] is None:
                    bits.put(s[1], s[2])
                else:
                    bits.put(*self.codes[s[0]][s[1]])
            if i < len(blocks) - 1:
                bits.put(1, 1)
        # the next file goes on with these tables, or has its own
        self.keep = r.random() < 0.5 if new_tables is None else not new_tables
        bits.put(0, 1), bits.put(not self.keep, 1)
        return bits.done()

    keep_small = False


def header(kind, flags, body=b''):
    rest = struct.pack('<BHH', kind, flags, 7 + len(body)) + body
    return struct.pack('<H', zlib.crc32(rest) & 0xFFFF) + rest


def archive(files, solid=True, volume=0):
    """files: (name, packed, size, crc, method, goes on from the one before). volume: bytes of data in each part, 0: one
    part. Gives the parts"""
    parts, room = [], 0

    def begin():
        nonlocal room
        flags = (8 if solid else 0) | ((0x11 | (0x100 if not parts else 0)) if volume else 0)
        parts.append(b'Rar!\x1a\x07\0' + header(0x73, flags, bytes(6)))
        room = volume
    begin()
    for name, packed, size, crc, method, goes_on in files:
        place, before = 0, False
        while True:
            count = min(len(packed) - place, room) if volume else len(packed)
            after = place + count < len(packed)
            flags = 0x8000 | before | after << 1 | (0x10 if goes_on else 0) | (0xE0 if method is None else 0xC0)
            raw = name.encode()
            body = struct.pack('<IIBIIBBHI', count, size, 2, zlib.crc32(packed[place:place + count]) if after else crc,
                               0x5A21_6000, 29, method or 0x30, len(raw), 0x10 if method is None else 0x20) + raw
            parts[-1] += header(0x74, flags, body) + packed[place:place + count]
            place += count
            room -= count
            if not after:
                break
            parts[-1] += header(0x7B, 1)
            begin()
            before = True
    parts[-1] += header(0x7B, 0)
    return parts


def text(r, size):
    words = [bytes(r.choices(b'abcdefghijklmnopqrstuvwxyz', k=r.randint(2, 9))) for _ in range(400)]
    out = bytearray()
    while len(out) < size:
        out += r.choice(words) + r.choice([b' ', b' ', b' ', b', ', b'.\r\n'])
    return bytes(out[:size])


def pack(files, seed=1, **more):
    """files: (name, data) or (name, data, method, filters)"""
    packer, out = Packer(seed), []
    for name, data, *rest in files:
        method = rest[0] if rest else 0x33
        filters = rest[1] if len(rest) > 1 else ()
        if data is None:
            out.append((name, b'', 0, 0, None, False))
        elif method == 0x30:
            out.append((name, data, len(data), zlib.crc32(data), 0x30, bool(out)))
        else:
            out.append((name, packer.file(data, filters), len(data), zlib.crc32(data), method, bool(out)))
    return archive(out, **more)

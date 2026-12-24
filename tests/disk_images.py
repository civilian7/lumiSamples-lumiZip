"""Makes images of disks as macOS and Windows write them, from nothing: HFS+ and FAT volumes, DMG with every way of packing,
VHD. LZFSE and LZVN are packed here too, simply: what counts is that every kind of block and code occurs."""
import base64, bz2, lzma, struct, zlib

# --- LZVN

def _matches(data, longest, farthest):
    """(literals, length, distance) one after the other; the last one has no match"""
    seen, out, i, start = {}, [], 0, 0
    while i + 4 <= len(data):
        key = data[i:i + 4]
        j = seen.get(key, -1)
        seen[key] = i
        if j >= 0 and i - j <= farthest:
            n = 4
            while n < longest and i + n < len(data) and data[j + n] == data[i + n]:
                n += 1
            out.append((data[start:i], n, i - j))
            i += n
            start = i
        else:
            i += 1
    out.append((data[start:], 0, 0))
    return out


def lzvn(data):
    out, last = bytearray(), 0
    for literals, n, distance in _matches(data, 5000, 65535):
        while len(literals) > 3 or literals and not n:
            part = literals[:271 if len(literals) >= 16 else 15]
            out += (bytes([0xE0, len(part) - 16]) if len(part) >= 16 else bytes([0xE0 | len(part)])) + part
            literals = literals[len(part):]
        if not n:
            continue
        # with literals in front there are fewer codes for the length
        count = len(literals)
        first = min(n, 10 - 2 * count)
        if distance == last and count:
            out.append(count << 6 | first - 3 << 3 | 6)
        elif distance < 1536:
            out += bytes([count << 6 | first - 3 << 3 | distance >> 8, distance & 255])
        elif distance < 16384:
            first = min(n, 34)
            rest = distance << 2 | first - 3 & 3
            out += bytes([0xA0 | count << 3 | first - 3 >> 2]) + struct.pack('<H', rest)
        else:
            out += bytes([count << 6 | first - 3 << 3 | 7]) + struct.pack('<H', distance)
        out += literals
        last, n = distance, n - first
        while n:
            part = min(n, 271)
            out += bytes([0xF0, part - 16]) if part >= 16 else bytes([0xF0 | part])
            n -= part
    return bytes(out) + b'\x06' + bytes(7)


# --- LZFSE

L_EXTRA = [0] * 16 + [2, 3, 5, 8]
M_EXTRA = [0] * 16 + [3, 5, 8, 11]
D_EXTRA = [i // 4 for i in range(64)]


def _bases(extra):
    out = [0]
    for e in extra[:-1]:
        out.append(out[-1] + (1 << e))
    return out


def _weights(symbols, count, states):
    seen = [0] * count
    for s in symbols:
        seen[s] += 1
    total = len(symbols)
    if not total:
        return seen
    out = [max(1, n * states // total) if n else 0 for n in seen]
    while sum(out) != states:
        i = max(range(count), key=lambda k: out[k])
        out[i] += max(states - sum(out), 1 - out[i])
    return out


def _table(weights, states):
    """for each symbol: (first of the next states, bits, the state itself)"""
    out, place = {}, 0
    for symbol, w in enumerate(weights):
        if not w:
            continue
        k = states.bit_length() - w.bit_length()
        long = (2 * states >> k) - w
        rows = []
        for i in range(w):
            rows.append(((w + i << k) - states, k, place) if i < long else (i - long << k - 1, k - 1, place))
            place += 1
        out[symbol] = rows
    return out


class _Bits:
    def __init__(self):
        self.value, self.count = 0, 0

    def push(self, value, count):
        self.value |= value << self.count
        self.count += count

    def done(self):
        size = (self.count + 7) // 8
        return self.value.to_bytes(size, 'little'), self.count - size * 8


def _step(bits, table, symbol, state, extra=0, extra_bits=0):
    for first, k, place in table[symbol]:
        if first <= state < first + (1 << k):
            bits.push(extra, extra_bits)
            bits.push(state - first, k)
            return place
    raise AssertionError


def _symbol(value, bases):
    s = max(i for i, b in enumerate(bases) if b <= value)
    return s, value - bases[s]


def _lzfse_block(data, packed_tables):
    lb, mb, db = _bases(L_EXTRA), _bases(M_EXTRA), _bases(D_EXTRA)
    rows, literals = [], b''
    for lit, n, distance in _matches(data, 2000, 200000):
        literals += lit
        while len(lit) > 300:
            rows.append((300, 0, 0))
            lit = lit[300:]
        if lit or n:
            rows.append((len(lit), n, distance))
    # 0: the distance of the match before
    last, coded = 0, []
    for l, m, d in rows:
        coded.append((l, m, 0 if d == last or not m else d))
        last = d or last
    literals += bytes(-len(literals) % 4)
    symbols = [[_symbol(row[i], b) for row in coded] for i, b in enumerate((lb, mb, db))]
    weights = [_weights([s for s, _ in symbols[i]], c, n) for i, (c, n) in enumerate(((20, 64), (20, 64), (64, 256)))]
    weights.append(_weights(literals, 256, 1024))
    tables = [_table(w, n) for w, n in zip(weights, (64, 64, 256, 1024))]
    bits, states = _Bits(), [0] * 4
    for i in range(len(literals) - 1, -1, -1):
        states[i % 4] = _step(bits, tables[3], literals[i], states[i % 4])
    lit_data, lit_bits = bits.done()
    bits, lmd = _Bits(), [0] * 3
    for i in range(len(coded) - 1, -1, -1):
        for t, e in ((2, D_EXTRA), (1, M_EXTRA), (0, L_EXTRA)):
            s, rest = symbols[t][i]
            lmd[t] = _step(bits, tables[t], s, lmd[t], rest, e[s])
    lmd_data, lmd_bits = bits.done()
    # as Apple's own encoder does, so that a reader may load 8 bytes at once
    lmd_data = bytes(8) + lmd_data
    if not packed_tables:
        head = b'bvx1' + struct.pack('<6Ii4Hi3H', len(data), len(lit_data) + len(lmd_data),
            len(literals), len(coded), len(lit_data), len(lmd_data), lit_bits, *states, lmd_bits, *lmd)
        head += b''.join(struct.pack('<H', w) for t in weights for w in t)
        return head.ljust(772, b'\0') + lit_data + lmd_data
    freq = _Bits()
    small = {0: (0, 2), 1: (2, 2), 2: (1, 3), 3: (5, 3), 4: (3, 5), 5: (11, 5), 6: (19, 5), 7: (27, 5)}
    for t in weights:
        for w in t:
            freq.push(*(small[w] if w < 8 else (7 | w - 8 << 4, 8) if w < 24 else (15 | w - 24 << 4, 14)))
    freq = freq.done()[0]
    a = len(literals) | len(lit_data) << 20 | len(coded) << 40 | lit_bits + 7 << 60
    b = sum(s << 10 * i for i, s in enumerate(states)) | len(lmd_data) << 40 | lmd_bits + 7 << 60
    c = 32 + len(freq) | lmd[0] << 32 | lmd[1] << 42 | lmd[2] << 52
    return b'bvx2' + struct.pack('<I3Q', len(data), a, b, c) + freq + lit_data + lmd_data


def lzfse(data, block=30000):
    """blocks of every kind in turn"""
    out = b''
    for i in range(0, len(data), block):
        part, kind = data[i:i + block], i // block % 4
        if kind == 2:
            packed = lzvn(part)
            out += b'bvxn' + struct.pack('<II', len(part), len(packed)) + packed
        elif kind == 3:
            out += b'bvx-' + struct.pack('<I', len(part)) + part
        else:
            out += _lzfse_block(part, kind == 0)
    return out + b'bvx$'


# --- DMG

DMG = {'plain': (1, bytes), 'zlib': (0x80000005, zlib.compress), 'bzip2': (0x80000006, bz2.compress),
    'lzfse': (0x80000007, lzfse), 'lzma': (0x80000008, lzma.compress)}


def dmg(disk, how, chunk=256 * 1024):
    kind, pack = DMG[how]
    data, rows = b'', b''
    for i in range(0, len(disk), chunk):
        part = disk[i:i + chunk]
        packed = pack(part) if any(part) else b''
        rows += struct.pack('>IIQQQQ', kind if packed else 0, 0, i // 512, len(part) // 512, len(data), len(packed))
        data += packed
    rows += struct.pack('>IIQQQQ', 0xFFFFFFFF, 0, len(disk) // 512, 0, len(data), 0)
    table = b'mish' + struct.pack('>IQQQII', 1, 0, len(disk) // 512, 0, 0, 0) + bytes(24 + 136) + struct.pack('>I', len(rows) // 40) + rows
    text = ('<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>resource-fork</key><dict><key>blkx</key><array>'
        '<dict><key>Attributes</key><string>0x0050</string><key>Data</key><data>\n' + base64.encodebytes(table).decode()
        + '</data><key>ID</key><string>0</string><key>Name</key><string>whole disk (Apple_HFS : 0)</string></dict></array></dict></dict></plist>').encode()
    foot = bytearray(512)
    struct.pack_into('>4sIIIQQQQQII', foot, 0, b'koly', 4, 512, 1, 0, 0, len(data), 0, 0, 1, 1)
    struct.pack_into('>QQ', foot, 216, len(data), len(text))
    struct.pack_into('>IQ', foot, 488, 1, len(disk) // 512)
    return data + text + bytes(foot)


# --- HFS+

MAC_TIME = 3786912000 + 86400 * 30  # 2024-01-31 00:00 UTC


def hfs(files, links=(), symlinks=()):
    """files: {path: data or (kind of decmpfs, data)}; links: (path, path of a file that is in files)"""
    block, node = 4096, 8192
    blocks, folders, catalog, attributes = [b'\0' * block], {'': 2}, [], []
    number = [16]

    def store(data):
        if not data:
            return struct.pack('>QII', 0, 0, 0) + bytes(64)
        first, count = len(blocks), (len(data) + block - 1) // block
        for i in range(count):
            blocks.append(data[i * block:(i + 1) * block].ljust(block, b'\0'))
        return struct.pack('>QII', len(data), 0, count) + struct.pack('>II', first, count) + bytes(56)

    def name_of(text):
        return struct.pack('>H', len(text.encode('utf-16-be')) // 2) + text.encode('utf-16-be')

    def add(parent, name, data):
        key = struct.pack('>I', parent) + name_of(name)
        catalog.append(((parent, name), struct.pack('>H', len(key)) + key + data))

    def folder(path):
        if path in folders:
            return folders[path]
        parent = folder(path.rpartition('/')[0])
        number[0] += 1
        folders[path] = number[0]
        add(parent, path.rpartition('/')[2], struct.pack('>HHII5I', 1, 0, 0, folders[path], *[MAC_TIME] * 5)
            + struct.pack('>IIBBHI', 0, 0, 0, 0, 0o40755, 0) + bytes(32 + 8))
        return folders[path]

    def add_file(parent, name, data, resources=b'', mode=0o100644, special=1, kind=bytes(8), flags=0):
        number[0] += 1
        add(parent, name, struct.pack('>HHII5I', 2, 2, 0, number[0], *[MAC_TIME] * 5)
            + struct.pack('>IIBBHI', 0, 0, 0, flags, mode, special) + kind + bytes(24 + 8) + store(data) + store(resources))
        return number[0]

    def pack(kind, data):
        head = b'fpmc' + struct.pack('<IQ', kind, len(data))
        how = {3: zlib.compress, 4: zlib.compress, 7: lzvn, 8: lzvn, 11: lzfse, 12: lzfse}[kind]
        if kind in (3, 7, 11):
            return head + how(data), b''
        parts = [how(data[i:i + 65536]) for i in range(0, len(data), 65536)]
        if kind == 4:
            place, table = 4 + 8 * len(parts), b''
            for p in parts:
                table += struct.pack('<II', place, len(p))
                place += len(p)
            body = struct.pack('<I', len(parts)) + table + b''.join(parts)
            return head, struct.pack('>IIII', 256, 256 + 4 + len(body), 4 + len(body), 50) + bytes(240) + struct.pack('>I', len(body)) + body + bytes(24) + bytes.fromhex(
                '001c00320000636d70660000000a0001ffff0000000000000000')
        place, table = 4 * (len(parts) + 1), b''
        for p in parts:
            table += struct.pack('<I', place)
            place += len(p)
        return head, table + struct.pack('<I', place) + b''.join(parts)

    private = '\0\0\0\0HFS+ Private Data'
    linked = {target for _, target in links}
    reals = {}
    for path, data in files.items():
        kind = 0
        if isinstance(data, tuple):
            kind, data = data
        head, resources = pack(kind, data) if kind else (b'', b'')
        if path in linked:
            reals[path] = len(reals) + 100
            i = add_file(folder(private), f'iNode{reals[path]}', b'' if kind else data, resources, flags=0x20 if kind else 0)
        else:
            i = add_file(folder(path.rpartition('/')[0]), path.rpartition('/')[2], b'' if kind else data, resources, flags=0x20 if kind else 0)
        if kind:
            key = struct.pack('>HII', 0, i, 0) + name_of('com.apple.decmpfs')
            attributes.append(((i,), struct.pack('>H', len(key)) + key + struct.pack('>IIII', 0x10, 0, 0, len(head)) + head + bytes(len(head) & 1)))
    for path, target in [(p, p) for p in linked] + list(links):
        add_file(folder(path.rpartition('/')[0]), path.rpartition('/')[2], b'', special=reals[target], kind=b'hlnkhfs+')
    for path, target in symlinks:
        add_file(folder(path.rpartition('/')[0]), path.rpartition('/')[2], target.encode(), mode=0o120755, kind=b'slnkrhap')
    add(1, '테스트', struct.pack('>HHII5I', 1, 0, 0, 2, *[MAC_TIME] * 5) + struct.pack('>IIBBHI', 0, 0, 0, 0, 0o40755, 0) + bytes(40))

    def tree(records, compare):
        leaves, used = [[]], 14
        for _, r in sorted(records, key=lambda x: x[0]):
            if used + len(r) + 2 * len(leaves[-1]) + 4 > node:
                leaves.append([])
                used = 14
            leaves[-1].append(r)
            used += len(r)
        leaves = [x for x in leaves if x]

        def make(kind, height, items, after=0, before=0):
            body, places = struct.pack('>IIbBHH', after, before, kind, height, len(items), 0), []
            for x in items:
                places.append(len(body))
                body += x
            places.append(len(body))
            return body.ljust(node - 2 * len(places), b'\0') + b''.join(struct.pack('>H', p) for p in reversed(places))
        n = len(leaves)
        nodes = [make(-1, 1, x, i + 2 if i + 1 < n else 0, i) for i, x in enumerate(leaves)]
        root = 1 if n else 0
        if n > 1:
            nodes.append(make(0, 2, [x[0][:2 + struct.unpack('>H', x[0][:2])[0]] + struct.pack('>I', i + 1) for i, x in enumerate(leaves)]))
            root = n + 1
        total = len(nodes) + 1
        head = struct.pack('>HIIIIHHIIHIBBI', 0 if not n else 1 if n == 1 else 2, root, sum(map(len, leaves)), 1 if n else 0, n, node, 516, total, 0, 0, node, 0, compare, 6)
        used_map = (((1 << total) - 1) << (8 * 256 - total)).to_bytes(256, 'big')
        return make(1, 0, [head.ljust(106, b'\0'), bytes(128), used_map.ljust(node - 14 - 106 - 128 - 8, b'\0')]) + b''.join(nodes)

    forks = [store(tree([], 0)), store(tree(catalog, 0xCF)), store(tree(attributes, 0) if attributes else b'')]
    total = max(len(blocks) + 3, 64)
    bitmap = store(((1 << len(blocks) + 1) - 1 << total * 8 - len(blocks) - 1).to_bytes(total, 'big')[:block])
    while len(blocks) < total:
        blocks.append(bytes(block))
    head = struct.pack('>2sHI4sI8I', b'H+', 4, 0x100, b'10.0', 0, *[MAC_TIME] * 4, len(files), len(folders), block, total)
    head += struct.pack('>IIIIIIQ', 0, 0, block, block, number[0] + 1, 1, 1) + bytes(32)
    # allocation, extents, catalog, attributes, startup
    head += bitmap + forks[0] + forks[1] + forks[2] + bytes(80)
    disk = bytearray(b''.join(blocks))
    disk[1024:1536] = head.ljust(512, b'\0')
    disk[-1024:-512] = disk[1024:1536]
    return bytes(disk)


# --- VHD

def vhd(disk, block=2 * 1024 * 1024):
    """growing: only the blocks that have something in them"""
    def foot(kind, place):
        f = bytearray(512)
        struct.pack_into('>8sIIQI4sI4sQQIII', f, 0, b'conectix', 2, 0x10000, place, 0, b'test', 0x10000, b'Wi2k', len(disk), len(disk), 0, kind, 0)
        struct.pack_into('>I', f, 64, ~sum(f) & 0xFFFFFFFF)
        return bytes(f)
    count = (len(disk) + block - 1) // block
    table_size = (count * 4 + 511) // 512 * 512
    head = bytearray(1024)
    struct.pack_into('>8sQQIII', head, 0, b'cxsparse', 0xFFFFFFFFFFFFFFFF, 1536, 0x10000, count, block)
    struct.pack_into('>I', head, 36, ~sum(head) & 0xFFFFFFFF)
    table, data, place = b'', b'', 1536 + table_size
    for i in range(count):
        part = disk[i * block:(i + 1) * block].ljust(block, b'\0')
        if any(part):
            table += struct.pack('>I', place // 512)
            data += b'\xff' * 512 + part
            place += 512 + block
        else:
            table += b'\xff' * 4
    return foot(3, 512) + bytes(head) + table.ljust(table_size, b'\xff') + data + foot(3, 512)

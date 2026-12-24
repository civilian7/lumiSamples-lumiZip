"""PAR 2.0 files, read by the book (Parity Volume Set Specification 2.0) and by nothing of lumiZip's."""
import hashlib, struct, zlib

POWERS = [1] * 65535
for _i in range(1, 65535):
    _v = POWERS[_i - 1] << 1
    POWERS[_i] = _v ^ 0x1100B if _v & 0x10000 else _v
LOGS = {v: i for i, v in enumerate(POWERS)}


def packets(data):
    """(set, kind, body) of every whole packet"""
    at = 0
    while (at := data.find(b'PAR2\0PKT', at)) >= 0:
        size = struct.unpack_from('<Q', data, at + 8)[0]
        packet = data[at:at + size]
        if size >= 64 and size % 4 == 0 and len(packet) == size and hashlib.md5(packet[32:]).digest() == packet[16:32]:
            yield packet[32:48], packet[48:64], packet[64:]
            at += size
        else:
            at += 1


def constants(count):
    n, found = 0, []
    while len(found) < count:
        n += 1
        if n % 3 and n % 5 and n % 17 and n % 257:
            found.append(n)
    return found


def check(par2, files, slices=3):
    """raises unless the recovery file is right for {name: contents}; returns (slices, recovery slices)"""
    found = list(packets(par2))
    sets = {s for s, _, _ in found}
    assert len(sets) == 1, sets
    kinds = {}
    for _, kind, body in found:
        kinds.setdefault(kind, []).append(body)
    main = kinds[b'PAR 2.0\0Main\0\0\0\0']
    assert set(main) == {main[0]} and len(main) == 2
    assert hashlib.md5(main[0]).digest() == sets.pop()
    size, count = struct.unpack_from('<QI', main[0])
    ids = [main[0][12 + i * 16:28 + i * 16] for i in range(count)]
    assert len(main[0]) == 12 + 16 * count == 12 + 16 * len(files)
    assert ids == sorted(ids, key=lambda i: i[::-1])
    about = {b[:16]: b for b in kinds[b'PAR 2.0\0FileDesc']}
    sums = {b[:16]: b[16:] for b in kinds[b'PAR 2.0\0IFSC\0\0\0\0']}
    assert b'PAR 2.0\0Creator\0' in kinds
    data = []
    for i in ids:
        whole, start, length = struct.unpack_from('<16s16sQ', about[i], 16)
        name = about[i][56:].rstrip(b'\0')
        content = files[name.decode()]
        assert length == len(content) and whole == hashlib.md5(content).digest()
        assert start == hashlib.md5(content[:16384]).digest()
        assert i == hashlib.md5(start + struct.pack('<Q', length) + name).digest()
        parts = [content[p:p + size].ljust(size, b'\0') for p in range(0, length, size)]
        assert sums[i] == b''.join(hashlib.md5(p).digest() + struct.pack('<I', zlib.crc32(p)) for p in parts)
        data += parts
    recovery = {struct.unpack_from('<I', b)[0]: b[4:] for b in kinds[b'PAR 2.0\0RecvSlic']}
    assert sorted(recovery) == list(range(len(recovery))) and all(len(r) == size for r in recovery.values())
    # words at both ends and in the middle of a few slices: Python is slow
    logs = constants(len(data))
    for exponent in sorted({0, len(recovery) // 2, len(recovery) - 1})[:slices]:
        for at in (0, 2, size // 2 // 2 * 2, size - 2):
            total = 0
            for part, base in zip(data, logs):
                word = part[at] | part[at + 1] << 8
                if word:
                    total ^= POWERS[(LOGS[word] + base * exponent) % 65535]
            assert struct.unpack_from('<H', recovery[exponent], at)[0] == total, (exponent, at)
    return len(data), len(recovery)

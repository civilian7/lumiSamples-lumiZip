"""The program's own command line (bin/LumiZip.exe), silent (-y): what a script or Explorer's menu starts."""
import _winapi, base64, concurrent.futures, ctypes, datetime, gzip, hashlib, io, json, lzma, msvcrt, os, random, re, shutil, struct, subprocess, sys, tarfile, time, unicodedata, warnings, zipfile, zlib
from compression import zstd
from pathlib import Path

import disk_images
import par2
import rar4
import udf_images

ROOT = Path(__file__).resolve().parent.parent
EXE = ROOT / 'bin' / 'LumiZip.exe'
WORK = ROOT / 'out' / 'test' / 'cli'
sys.stdout.reconfigure(encoding='utf-8')
TESTS = []


def test(f):
    TESTS.append(f)
    return f


def run(*args, ok=0, exe=EXE, env=None):
    r = subprocess.run([str(exe), *map(str, args), '-y'], capture_output=True, timeout=40, env=env)
    assert ok is None or r.returncode == ok, f'exit {r.returncode}, expected {ok}: {args}\n' + r.stderr.decode('utf-8', 'replace')[-1500:]
    return r.stdout.decode('utf-8', 'replace')


def names(path):
    with zipfile.ZipFile(path) as z:
        assert z.testzip() is None
        return sorted(z.namelist())


def files(folder):
    return {p.relative_to(folder).as_posix(): p.read_bytes() for p in folder.rglob('*') if p.is_file()}


def source(d):
    s = d / '자료'
    (s / '하위').mkdir(parents=True)
    (s / '하나.txt').write_bytes(b'one' * 1000)
    (s / '하위' / '둘.txt').write_bytes(b'two' * 5000)
    (s / 'skip.tmp').write_bytes(b'x')
    return s


@test
def create_extract(d):
    s = source(d)
    run('c', d / 'a.zip', s, '-ex:*.tmp', '-l:9', '-cmt:설명')
    assert '자료/하나.txt' in names(d / 'a.zip') and '자료/skip.tmp' not in names(d / 'a.zip')
    with zipfile.ZipFile(d / 'a.zip') as z:
        assert z.comment.decode('cp949' if b'\xec' not in z.comment else 'utf-8') == '설명'
    run('x', d / 'a.zip', f'-o:{d / "out"}')
    assert files(d / 'out')['자료/하위/둘.txt'] == b'two' * 5000
    run('x', d / 'a.zip', '자료/하위', f'-o:{d / "part"}')
    assert list(files(d / 'part')) == ['자료/하위/둘.txt']


@test
def mail_names(d):
    """programs under names that mail lets through, and back"""
    s = d / '자료'
    (s / '폴더.exe').mkdir(parents=True)
    for name in ('a.exe', 'SETUP.EXE', 'b.dll', '폴더.exe/c.bat', 'd.js', 'e.vbe', 'f.vbs', 'g.txt', 'h.exe', 'h.ex_', 'i_', 'k.a_'):
        (s / name).write_bytes(name.encode())
    want = {'자료/' + k: v for k, v in files(s).items()}
    for kind in ('zip', '7z', 'tgz'):
        a = d / f'a.{kind}'
        run('c', a, s, '-mail')
        run('x', a, f'-o:{d / kind}')
        got = files(d / kind)
        assert sorted(k[3:] for k in got) == sorted(['a.ex_', 'SETUP.EX_', 'b.dl_', '폴더.exe/c.ba_', 'd.js_', 'e.vbe_',
            'f.vb_', 'g.txt', 'h.exe_', 'h.ex_', 'i_', 'k.a_']), sorted(got)
        assert sorted(got.values()) == sorted(want.values())
    (s / 'h.ex_').unlink()
    del want['자료/h.ex_']
    run('c', d / 'b.zip', s, '-mail')
    run('x', d / 'b.zip', '-mail', f'-o:{d / "back"}')
    got = files(d / 'back')
    assert got == {('자료/SETUP.EXE' if k.endswith('SETUP.EXE') else k): v for k, v in want.items()}, sorted(got)
    assert (s / 'a.exe').exists()
    # nothing changes without it
    run('c', d / 'c.zip', s)
    assert '자료/a.exe' in names(d / 'c.zip')


@test
def list_file(d):
    """the names in a file, as lumizipmenu.dll gives them"""
    s = source(d)
    (d / '사진 & 표.txt').write_bytes(b'picture')

    def listed(*args, of):
        names_file = d / 'names.tmp'
        names_file.write_bytes(''.join(f'{p}\n' for p in of).encode())
        run(*args, f'-list:{names_file}')
        assert not names_file.exists()

    listed('c', '-fmt:zip', of=[s, d / '사진 & 표.txt'])
    made = d / (d.name + '.zip')
    assert {'자료/하나.txt', '사진 & 표.txt'} <= set(names(made))
    listed('bc', '-fmt:7z', of=[s, d / '사진 & 표.txt'])
    assert (d / '자료.7z').exists() and (d / '사진 & 표.7z').exists()
    listed('bx', '-target:name', of=[made, d / '사진 & 표.7z'])
    assert (d / d.name / '자료' / '하위' / '둘.txt').read_bytes() == b'two' * 5000
    assert (d / '사진 & 표' / '사진 & 표.txt').read_bytes() == b'picture'


@test
def extract_several(d):
    """several archives in one go, as chosen in Explorer: each beside itself, whatever happens to the others"""
    s = source(d)
    other = d / '다른 곳'
    other.mkdir()
    run('c', d / 'one.zip', s, '-storeroot:no')
    run('c', other / 'two.7z', s, '-storeroot:no')
    run('c', d / 'locked.zip', s, '-storeroot:no', '-p:secret')
    (d / 'big.bin').write_bytes(random.Random(5).randbytes(300_000))
    run('c', d / 'parts.zip', d / 'big.bin', '-v:100k')
    assert (d / 'parts.z02').exists()
    (d / 'broken.zip').write_bytes(b'nothing')
    (d / 'folder.zip').mkdir()
    chosen = [d / 'broken.zip', d / 'folder.zip', d / 'parts.z01', d / 'parts.z02', d / 'parts.zip', d / 'locked.zip',
        d / 'one.zip', other / 'two.7z']

    def listed(*args, ok, of):
        (d / 'names.tmp').write_bytes(''.join(f'{p}\n' for p in of).encode())
        run(*args, f'-list:{d / "names.tmp"}', ok=ok)

    # the broken one and the one without a password are problems, the rest is there
    listed('bx', '-target:auto', ok=1, of=chosen)
    want = files(s)
    assert files(d / 'one') == want and files(other / 'two') == want
    assert (d / 'big.bin').read_bytes() == random.Random(5).randbytes(300_000)
    assert not (d / 'broken').exists() and not (d / 'locked').exists()
    # the parts are one archive: a second time it would be there as another file
    (d / 'big.bin').unlink()
    listed('bx', '-target:here', '-aou', '-same:keep', ok=0, of=[p for p in chosen if p.name.startswith('parts')])
    assert (d / 'big.bin').exists() and not (d / 'big (2).bin').exists()
    listed('bx', '-target:name', '-p:secret', ok=0, of=[d / 'locked.zip', d / 'parts.zip'])
    assert files(d / 'locked') == want and (d / 'parts' / 'big.bin').exists()
    listed('bx', ok=1, of=[d / 'folder.zip', d / '자료'])


@test
def roots(d):
    s = source(d)
    run('c', d / 'a.zip', s, '-storeroot:no', '-root:안/쪽')
    assert '안/쪽/하나.txt' in names(d / 'a.zip')


@test
def targets(d):
    s = source(d)
    run('c', d / 'one.zip', s)
    run('c', d / 'many.zip', s, '-storeroot:no')
    run('bx', d / 'one.zip', d / 'many.zip', '-target:auto', f'-o:{d / "auto"}')
    got = files(d / 'auto')
    assert '자료/하나.txt' in got and 'many/하나.txt' in got, sorted(got)
    run('bx', d / 'one.zip', '-target:name', f'-o:{d / "name"}')
    assert 'one/자료/하나.txt' in files(d / 'name')


@test
def conflicts(d):
    s = source(d)
    run('c', d / 'a.zip', s, '-storeroot:no')
    o = d / 'out'
    o.mkdir()
    (o / '하나.txt').write_bytes(b'mine')
    run('x', d / 'a.zip', f'-o:{o}', '-aos')
    assert (o / '하나.txt').read_bytes() == b'mine'
    run('x', d / 'a.zip', f'-o:{o}', '-aou')
    assert (o / '하나.txt').read_bytes() == b'mine' and (o / '하나 (2).txt').exists()
    run('x', d / 'a.zip', f'-o:{o}', '-aoa')
    assert (o / '하나.txt').read_bytes() == b'one' * 1000


@test
def edit(d):
    s = source(d)
    a = d / 'a.zip'
    run('c', a, s)
    (d / '새.txt').write_bytes(b'new')
    run('a', a, d / '새.txt', '-root:자료')
    run('d', a, '자료/하위')
    run('rn', a, '자료', '이름')
    assert [n for n in names(a) if n[-1] != '/'] == sorted(['이름/skip.tmp', '이름/새.txt', '이름/하나.txt'])
    assert '이름/새.txt' in run('l', a)
    run('d', a, '없음', ok=1)


@test
def password(d):
    s = source(d)
    a = d / 'a.zip'
    run('c', a, s, '-p:비밀 1')
    run('t', a, '-p:비밀 1')
    run('t', a, '-p:틀림', ok=1)
    run('t', a, ok=1)
    run('x', a, '-p:비밀 1', f'-o:{d / "out"}')
    assert files(d / 'out')['자료/하나.txt'] == b'one' * 1000


@test
def formats(d):
    s = source(d)
    for name in ('7z', 'tar', 'tgz', 'txz', 'tzst', 'iso', 'zstdzip'):
        a = d / f'a.{"zip" if name == "zstdzip" else name}'
        run('c', a, s, '-fmt:' + name)
        run('x', a, f'-o:{d / name}')
        assert files(d / name)['자료/하위/둘.txt'] == b'two' * 5000, name
    run('c', d / 'b.7z', s, '-fmt:없음', ok=1)


@test
def packed_streams(d):
    """tgz, tzst, gz and zst are packed in blocks side by side: other programs read them as one stream"""
    s = source(d)
    text = b''.join(b'%d line of text\n' % (i * 7919 % 100003) for i in range(700000))
    (s / 'large.txt').write_bytes(text)
    (s / 'noise.bin').write_bytes(random.randbytes(5 << 20))
    (s / 'block.bin').write_bytes(bytes(4 << 20))
    (s / 'empty').write_bytes(b'')
    for i in range(400):
        (s / '하위' / f'{i}.txt').write_bytes(text[i * 100:i * 200])
    want = {'자료/' + k: v for k, v in files(s).items()}
    for name, level in (('tgz', 5), ('tgz', 0), ('tgz', 9), ('tzst', 5), ('tzst', 9)):
        a = d / f'{name}{level}.{name}'
        run('c', a, s, f'-l:{level}')
        run('x', a, f'-o:{d / "own"}', '-aoa')
        assert files(d / 'own') == want, a
        raw = a.read_bytes()
        with tarfile.open(fileobj=io.BytesIO(gzip.decompress(raw) if name == 'tgz' else zstd.decompress(raw))) as t:
            assert {m.name: t.extractfile(m).read() for m in t if m.isfile()} == want, a
    for name, unpack in (('gz', gzip.decompress), ('zst', zstd.decompress)):
        for f in ('large.txt', 'block.bin', 'empty', '하나.txt'):
            a = d / f'{f}.{name}'
            run('c', a, s / f)
            assert unpack(a.read_bytes()) == (s / f).read_bytes(), a
    run('c', d / 'parts.tgz', s, '-v:1m')
    joined = b''.join(p.read_bytes() for p in sorted(d.glob('parts.tgz.*')))
    assert len(list(d.glob('parts.tgz.*'))) > 3 and gzip.decompress(joined)
    run('x', d / 'parts.tgz.001', f'-o:{d / "parts"}')
    assert files(d / 'parts') == want


SEVEN = Path(r'C:\Program Files\7-Zip\7z.exe')
BANDIZIP = Path(r'C:\Program Files\Bandizip\bz.exe')
TAR = Path(r'C:\Windows\System32\tar.exe')


def other(exe, *args):
    """another program's answer; None when it is not installed"""
    if not exe.exists():
        return None
    r = subprocess.run([str(exe), *map(str, args)], capture_output=True, timeout=120, stdin=subprocess.DEVNULL)
    out = (r.stdout + r.stderr).decode('utf-8', 'replace')
    left_out = exe == TAR and 'empty or unreadable filename' in out
    assert (r.returncode == 0 or left_out) and 'WARNING' not in out.upper(), f'{exe.name} {args}: {r.returncode} {out[-600:]}'
    return out


def unpacked_by_all(d, a, want, folders=()):
    """lumiZip and every other program take the same files out of an archive"""
    readers = {'own': lambda o: run('x', a, f'-o:{o}'),
               '7z': lambda o: other(SEVEN, 'x', '-y', '-sccUTF-8', f'-o{o}', a),
               'bz': lambda o: other(BANDIZIP, 'x', '-y', f'-o:{o}', a)}
    if '.0' not in a.name:
        readers['tar'] = lambda o: other(TAR, '-xf', a, '-C', o)
    if SEVEN.exists():
        other(SEVEN, 't', '-sccUTF-8', a)
    for name, read in readers.items():
        o = d / f'{a.name}-{name}'
        o.mkdir()
        if read(o) is None:
            continue
        if name in ('7z', 'bz') and a.suffix == '.txz':
            # they stop at the tar inside
            with tarfile.open(next(o.iterdir())) as t:
                t.extractall(o / 'in', filter='data')
            o = o / 'in'
        got = files(o)
        # Windows' tar has names in the computer's code page only, and leaves the others out
        here = want if name != 'tar' else {k: v for k, v in want.items() if '\U0001f600' not in k}
        assert got == here, f'{a.name}: {name} gives something else: {sorted(set(got) ^ set(here))[:5]}'
        for f in folders:
            assert (o / f).is_dir(), f'{a.name}: {name} has no {f}'


def packing_source(d):
    """what goes over the borders of the blocks, what does not pack, small, empty and hidden files"""
    s = source(d)
    text = b''.join(b'%d line of text\n' % (i * 7919 % 100003) for i in range(400000))
    (s / 'large.txt').write_bytes(text)
    (s / 'noise.bin').write_bytes(random.randbytes(3 << 20))
    (s / 'block.bin').write_bytes(bytes(2 << 20))
    (s / 'edge.bin').write_bytes(random.randbytes(1000) * 1049 + b'x' * (1048576 - 1049000 % 1048576))
    (s / 'empty').write_bytes(b'')
    (s / '빈 폴더' / '속').mkdir(parents=True)
    (s / '한글 \U0001f600 이름.txt').write_bytes(b'name')
    for i in range(700):
        (s / '하위' / f'{i}.txt').write_bytes(text[i * 100:i * 150])
    (s / 'hidden.txt').write_bytes(b'hidden')
    (s / 'read only.txt').write_bytes(b'read only')
    ctypes.windll.kernel32.SetFileAttributesW(str(s / 'hidden.txt'), 0x22)
    ctypes.windll.kernel32.SetFileAttributesW(str(s / 'read only.txt'), 0x1)
    os.utime(s / '하나.txt', ns=(1_700_000_000_123_456_700,) * 2)
    os.utime(s / 'empty', (1_000_000_000,) * 2)
    os.utime(s / '빈 폴더', (1_100_000_000,) * 2)
    return s, {'자료/' + k: v for k, v in files(s).items()}


@test
def seven_zip(d):
    """7z is written here, in blocks side by side: every program has to read it, whatever the level"""
    s, want = packing_source(d)
    sizes = []
    for level in (0, 1, 5, 9):
        a = d / f'a{level}.7z'
        run('c', a, s, f'-l:{level}')
        unpacked_by_all(d, a, want, ['자료/빈 폴더/속'])
        sizes.append(a.stat().st_size)
    # what is random in it may cost the highest level a little more than the one below
    assert sizes[0] > sizes[1] > sizes[2] and sizes[3] < sizes[2] * 1.01, sizes
    run('c', d / 'one.7z', s, '-t:1')
    unpacked_by_all(d, d / 'one.7z', want)
    listed = other(SEVEN, 'l', '-slt', '-sccUTF-8', d / 'a5.7z')
    if listed:
        items = {}
        for part in listed.split('----------')[1].strip().replace('\r', '').split('\n\n'):
            values = dict(line.split(' = ', 1) if ' = ' in line else (line.rstrip(' ='), '') for line in part.split('\n'))
            items[values['Path'].replace('\\', '/')] = values
        on_disk = ['자료'] + ['자료/' + p.relative_to(s).as_posix() for p in s.rglob('*')]
        assert sorted(items) == sorted(on_disk)
        for name, values in items.items():
            p = d / name
            seconds, ticks = divmod(p.stat().st_mtime_ns // 100, 10_000_000)
            told = datetime.datetime.fromtimestamp(seconds).strftime('%Y-%m-%d %H:%M:%S') + f'.{ticks:07}'
            assert values['Modified'] == told, (name, values['Modified'], told)
            known = p.stat().st_file_attributes
            for letter, bit in (('D', 16), ('H', 2), ('R', 1), ('A', 32)):
                assert (letter in values['Attributes']) == bool(known & bit), (name, values['Attributes'], known)
            assert p.is_dir() or int(values['Size']) == p.stat().st_size


@test
def seven_zip_unusual(d):
    """only folders, only empty files, one small file, nothing that can be read"""
    s = d / '자료'
    (s / '가' / '나').mkdir(parents=True)
    run('c', d / 'folders.7z', s)
    unpacked_by_all(d, d / 'folders.7z', {}, ['자료/가/나'])
    (s / 'empty').write_bytes(b'')
    for level in (0, 5):
        a = d / f'empty{level}.7z'
        run('c', a, s, f'-l:{level}')
        unpacked_by_all(d, a, {'자료/empty': b''}, ['자료/가/나'])
    (d / 'x').write_bytes(b'x')
    for level in (0, 9):
        run('c', d / f'small{level}.7z', d / 'x', f'-l:{level}')
        unpacked_by_all(d, d / f'small{level}.7z', {'x': b'x'})
    unlock = lock(d / 'x')
    try:
        run('c', d / 'none.7z', d / 'x', ok=1)
    finally:
        unlock()
    if (d / 'none.7z').exists():
        other(SEVEN, 't', d / 'none.7z')


@test
def seven_zip_folders(d):
    """what is packed as one has an end: behind it a new run of blocks begins, and the header has several of each"""
    s = d / '자료'
    s.mkdir()
    page = random.randbytes(5000)
    (s / '1.bin').write_bytes(page * 27000)
    (s / '2.bin').write_bytes(b'')
    (s / '3.bin').write_bytes(page * 27000 + b'end')
    (s / '4.txt').write_bytes(b'four')
    (s / '5.txt').write_bytes(b'five')
    run('c', d / 'a.7z', s, '-l:1')
    want = {'자료/' + k: v for k, v in files(s).items()}
    unpacked_by_all(d, d / 'a.7z', want)
    run('x', d / 'a.7z', '자료/4.txt', f'-o:{d / "part"}')
    assert files(d / 'part') == {'자료/4.txt': b'four'}
    listed = other(SEVEN, 'l', d / 'a.7z')
    assert listed is None or 'Blocks = 3' in listed, listed


@test
def seven_zip_password(d):
    """encrypted here as 7-Zip does it, the names too: it reads every level, and nothing without the password"""
    s, want = packing_source(d)
    word = '비밀 pw'
    for level in (0, 1, 9):
        a = d / f'a{level}.7z'
        run('c', a, s, f'-l:{level}', f'-p:{word}')
        raw = a.read_bytes()
        assert '하나.txt'.encode('utf-16-le') not in raw and b'one' * 100 not in raw, level
        run('x', a, f'-p:{word}', f'-o:{d / f"own{level}"}')
        assert files(d / f'own{level}') == want, level
        assert (d / f'own{level}' / '자료/빈 폴더/속').is_dir()
        run('t', a, '-p:틀림', ok=1)
        run('l', a, ok=1)
        if other(SEVEN, 't', f'-p{word}', a):
            other(SEVEN, 'x', '-y', f'-p{word}', f'-o{d / f"seven{level}"}', a)
            assert files(d / f'seven{level}') == want, level
            told = other(SEVEN, 'l', '-slt', '-sccUTF-8', f'-p{word}', a)
            assert '7zAES:19' in told and 'Encrypted = +' in told, told[:900]
            wrong = subprocess.run([str(SEVEN), 'l', '-pwrong', str(a)], capture_output=True)
            assert wrong.returncode != 0
    # the same files and password: not the same bytes
    run('c', d / 'b.7z', d / 'a0.7z', '-l:0', f'-p:{word}')
    run('c', d / 'c.7z', d / 'a0.7z', '-l:0', f'-p:{word}')
    assert (d / 'b.7z').read_bytes()[32:4096] != (d / 'c.7z').read_bytes()[32:4096]


def method_source(d):
    """a program, text, what does not pack, long runs and matches further away than Deflate's window"""
    s = d / '자료'
    s.mkdir()
    far = random.randbytes(50000)
    (s / 'prog.exe').write_bytes(EXE.read_bytes()[:3000000])
    (s / '글.txt').write_bytes(b''.join(b'line %d\r\n' % (i * i) for i in range(60000)))
    (s / 'far.bin').write_bytes(far * 9)
    (s / 'zero.bin').write_bytes(bytes(1000000))
    (s / 'random.bin').write_bytes(random.randbytes(200000))
    (s / 'empty.txt').write_bytes(b'')
    return s, {'자료/' + k: v for k, v in files(s).items()}


@test
def foreign_seven_zip_methods(d):
    """what 7-Zip packs with and the library does not know, alone, behind filters and encrypted"""
    if not SEVEN.exists():
        return
    s, want = method_source(d)
    chains = {'bzip2': ['-m0=BZip2'], 'deflate64': ['-m0=Deflate64'], 'ppmd': ['-m0=PPMd'],
              'bcj': ['-m0=BCJ', '-m1=BZip2'], 'arm64': ['-m0=ARM64', '-m1=BZip2'],
              'delta': ['-m0=Delta:4', '-m1=PPMd'], 'loose': ['-m0=BZip2', '-ms=off'],
              'locked': ['-m0=BZip2', '-ppw'], 'hidden': ['-m0=PPMd', '-ppw', '-mhe=on']}
    for name, chain in chains.items():
        a = d / f'{name}.7z'
        other(SEVEN, 'a', a, s, *chain)
        word = ['-p:pw'] if '-ppw' in chain else []
        run('x', a, *word, f'-o:{d / name}')
        assert files(d / name) == want, name
        # one file out of the middle of a group
        run('x', a, '자료/글.txt', *word, f'-o:{d / (name + "-one")}')
        assert files(d / (name + '-one')) == {'자료/글.txt': want['자료/글.txt']}, name
        if word:
            run('t', a, '-p:wrong', ok=1)
        else:
            broken = bytearray(a.read_bytes())
            broken[len(broken) // 3] ^= 0x55
            (d / 'broken.7z').write_bytes(broken)
            run('t', d / 'broken.7z', ok=1)


@test
def foreign_zip_methods(d):
    if not SEVEN.exists():
        return
    s, want = method_source(d)
    for method in ('BZip2', 'Deflate64', 'LZMA'):
        for kind, lock in (('plain', []), ('aes', ['-ppw', '-mem=AES256']), ('old', ['-ppw', '-mem=ZipCrypto'])):
            a = d / f'{method}-{kind}.zip'
            other(SEVEN, 'a', a, s, f'-mm={method}', *lock)
            word = ['-p:pw'] if lock else []
            run('x', a, *word, f'-o:{d / a.stem}')
            assert files(d / a.stem) == want, a.name
            if lock:
                run('t', a, '-p:wrong', ok=1)
        broken = bytearray((d / f'{method}-plain.zip').read_bytes())
        broken[len(broken) // 3] ^= 0x55
        (d / 'broken.zip').write_bytes(broken)
        run('t', d / 'broken.zip', ok=1)


@test
def comment_on_creating(d):
    """lines are kept, in a program that unpacks itself too; one that is too long leaves nothing behind"""
    s = source(d)
    text = '첫 줄\r\n둘째 줄'
    (d / 'note.txt').write_bytes(text.encode('utf-8'))
    for name in ('a.zip', 'a.exe'):
        run('c', d / name, s, f'-cmtfile:{d / "note.txt"}')
        with zipfile.ZipFile(d / name) as z:
            assert z.comment.decode('utf-8') == text and z.testzip() is None, name
    (d / 'note.txt').write_bytes(b'x' * 65535)
    run('c', d / 'most.zip', s, f'-cmtfile:{d / "note.txt"}')
    with zipfile.ZipFile(d / 'most.zip') as z:
        assert len(z.comment) == 65535
    (d / 'note.txt').write_bytes('가'.encode('utf-8') * 21846)
    run('c', d / 'long.zip', s, f'-cmtfile:{d / "note.txt"}', ok=1)
    assert not list(d.glob('long*'))


@test
def comments_changed(d):
    """of files and of the archive; the name is marked UTF-8 with its comment, and everything else stays as it was"""
    class OldName(zipfile.ZipInfo):
        def _encodeFilenameFlags(self):
            return self.filename.encode('cp949'), 0

    old = zipfile.ZipFile(d / 'a.zip', 'w')
    for name, data in (('한글.txt', b'one' * 999), ('plain.txt', b'two' * 999), ('폴더/', b''), ('폴더/안.txt', b'three')):
        info = OldName(name, (2020, 1, 2, 3, 4, 6))
        info.compress_type = zipfile.ZIP_DEFLATED
        # the name as Windows writes it: the code page, no flag; and Info-ZIP's Unicode comment, which is the old one then
        info.comment = '옛 설명'.encode('cp949')
        info.extra = b'uc\x07\0\x01\0\0\0\0ab'
        old.writestr(info, data)
    old.close()
    before = {i.header_offset: i for i in zipfile.ZipFile(d / 'a.zip', metadata_encoding='cp949').infolist()}
    run('cm', d / 'a.zip', '한글.txt', 'plain.txt', '폴더', '-cmt:새 설명')
    run('cm', d / 'a.zip', '-cmt:전체')
    with zipfile.ZipFile(d / 'a.zip', metadata_encoding='cp949') as z:
        assert z.testzip() is None and z.comment.decode() == '전체'
        items = {i.filename: i for i in z.infolist()}
        assert list(items) == ['한글.txt', 'plain.txt', '폴더/', '폴더/안.txt']
        for name, item in items.items():
            changed = name != '폴더/안.txt'
            assert item.comment.decode('utf-8' if changed else 'cp949') == ('새 설명' if changed else '옛 설명'), name
            assert bool(item.flag_bits & 0x800) == changed and (b'uc' in item.extra) != changed, name
            assert item.date_time == (2020, 1, 2, 3, 4, 6), name
        assert [i.CRC for i in z.infolist()] == [i.CRC for i in before.values()]
    run('cm', d / 'a.zip', '한글.txt', '-cmt:')
    with zipfile.ZipFile(d / 'a.zip') as z:
        assert z.getinfo('한글.txt').comment == b'' and z.getinfo('plain.txt').comment.decode() == '새 설명'
    # an encrypted one still opens
    run('c', d / 'b.zip', d / 'a.zip', '-p:pw')
    run('cm', d / 'b.zip', 'a.zip', '-cmt:비밀')
    run('t', d / 'b.zip', '-p:pw')
    kept = (d / 'b.zip').read_bytes()
    (d / 'note.txt').write_bytes(b'x' * 65536)
    run('cm', d / 'b.zip', 'a.zip', f'-cmtfile:{d / "note.txt"}', ok=1)
    run('cm', d / 'b.zip', 'none.txt', '-cmt:x', ok=1)
    run('cm', d / 'b.zip', 'a.zip', ok=1)
    assert (d / 'b.zip').read_bytes() == kept
    run('c', d / 'c.7z', d / 'a.zip')
    run('cm', d / 'c.7z', 'a.zip', '-cmt:x', ok=1)


def passwords_change(d, archives, want):
    """on, changed and off again; archives: path -> whether it has the password 'old'"""
    for a, locked in archives.items():
        def check(word, step):
            out = d / f'{a.name}-{step}'
            run('x', a, f'-o:{out}', *([f'-p:{word}'] if word else []))
            assert files(out) == want, (a.name, step)
            other(SEVEN, 't', f'-p{word}', a)
            if word:
                run('t', a, '-p:old', ok=1)
        if locked:
            kept = a.read_bytes()
            run('pw', a, '-p:wrong', '-np:new', ok=1)
            run('pw', a, '-p:old', ok=1)
            assert a.read_bytes() == kept, a.name
        run('pw', a, '-np:새 암호', *(['-p:old'] if locked else []))
        check('새 암호', 1)
        run('pw', a, '-np:second', '-p:새 암호')
        check('second', 2)
        run('pw', a, '-np:', '-p:second')
        check('', 3)
        run('pw', a, '-np:', ok=1)


@test
def password_changed_7z(d):
    s = source(d)
    want = {s.name + '/' + k: v for k, v in files(s).items()}
    run('c', d / 'own.7z', s)
    run('c', d / 'named.7z', s, '-p:old')
    archives = {d / 'own.7z': False, d / 'named.7z': True}
    if other(SEVEN, 'a', '-pold', '-ms=off', d / 'open.7z', s) is not None:
        archives[d / 'open.7z'] = True
    passwords_change(d, archives, want)


@test
def password_changed_zip(d):
    """what was packed is not packed again, and nothing else is lost"""
    s, want = packing_source(d)
    run('c', d / 'a.zip', s, '-cmt:전체')
    one = next(k for k in want if want[k])
    run('cm', d / 'a.zip', one, '-cmt:하나')
    before = packed_items(d / 'a.zip')
    passwords_change(d, {d / 'a.zip': False}, want)
    assert packed_items(d / 'a.zip') == before
    with zipfile.ZipFile(d / 'a.zip') as z:
        assert z.comment.decode() == '전체' and z.getinfo(one).comment.decode() == '하나'
    # one damaged file, and all stays as it was
    raw = bytearray((d / 'a.zip').read_bytes())
    with zipfile.ZipFile(d / 'a.zip') as z:
        big = max(z.infolist(), key=lambda i: i.compress_size)
    raw[big.header_offset + 100 + big.compress_size // 2] ^= 0x55
    (d / 'bad.zip').write_bytes(raw)
    run('pw', d / 'bad.zip', '-np:x', ok=1)
    assert (d / 'bad.zip').read_bytes() == raw and [p.name for p in d.glob('bad*')] == ['bad.zip']
    run('c', d / 'v.zip', s, '-v:64k')
    run('pw', next(p for p in d.glob('v.zip*')), '-np:x', ok=1)


@test
def password_changed_foreign_zip(d):
    """Deflate64, BZip2, LZMA and an old password come from 7-Zip"""
    s = source(d)
    want = {s.name + '/' + k: v for k, v in files(s).items()}
    archives = {}
    for method, way in (('Deflate64', 'AES128'), ('BZip2', 'AES256'), ('LZMA', 'AES192'), ('Deflate', 'ZipCrypto')):
        if other(SEVEN, 'a', '-tzip', f'-mm={method}', f'-mem={way}', '-pold', d / f'{way}.zip', s) is not None:
            archives[d / f'{way}.zip'] = True
    def about(a):
        with zipfile.ZipFile(a) as z:
            return {i.filename: (i.file_size, i.date_time, i.comment, i.external_attr) for i in z.infolist()}
    before = {a: about(a) for a in archives}
    passwords_change(d, archives, want)
    for a in archives:
        assert about(a) == before[a], a.name
        with zipfile.ZipFile(a) as z:
            assert not any(i.flag_bits & 1 for i in z.infolist())
            # Python knows no Deflate64
            assert a.name == 'AES128.zip' or z.testzip() is None


def packed_items(path):
    """name -> what is packed, byte for byte, and what the list says of it"""
    raw, result = path.read_bytes(), {}
    with zipfile.ZipFile(path) as z:
        for i in z.infolist():
            start = i.header_offset + 30 + sum(struct.unpack_from('<HH', raw, i.header_offset + 26))
            result[i.filename] = (raw[start:start + i.compress_size], i.CRC, i.file_size, i.date_time, i.comment,
                                  i.external_attr, i.extra)
    return result


@test
def folder_compared(d):
    """byte by byte, whatever the times and the list say; the folder itself or what is in it at the top"""
    s = d / '자료'
    (s / '하위').mkdir(parents=True)
    noise = random.Random(5).randbytes(300_000)
    for name, data in {'같음.txt': b'same', '하위/큰.bin': noise, '하위/바뀜.txt': b'before', '길이.txt': b'1', '빈': b'',
                       '지움.txt': b'gone', 'tool.exe': b'MZ'}.items():
        (s / name).write_bytes(data)
    kinds = {'a.zip': [], 'mail.zip': ['-mail'], 'locked.zip': ['-p:pw'], 'locked.7z': ['-p:pw'], 'a.7z': [], 'a.tgz': [],
             'a.tar': []}
    for name, more in kinds.items():
        run('c', d / name, s, *more)
    run('c', d / 'inside.zip', s, '-storeroot:no')

    def lines(name, folder=s, ok=1, *more):
        password = ['-p:pw'] if name.startswith('locked') else []
        return sorted(run('df', d / name, folder, *password, *more, ok=ok).replace('\r\n', '\n').splitlines())

    for name in [*kinds, 'inside.zip']:
        assert lines(name, ok=0) == [], name
    # the folder above, where other files are too
    assert not [x for x in lines('a.zip', d) if x[0] != '+' or x[2:] == 'a.zip' or x.startswith('+ 자료/')]
    # another name for the folder
    shutil.copytree(s, d / '복사')
    assert lines('a.zip', d / '복사', 0) == []
    # the same size and time, other contents
    for path, data in ((s / '하위' / '바뀜.txt', b'after!'), (s / '하위' / '큰.bin', noise[:-1] + bytes([noise[-1] ^ 1]))):
        when = path.stat().st_mtime_ns
        path.write_bytes(data)
        os.utime(path, ns=(when, when))
    (s / '길이.txt').write_bytes(b'12')
    (s / '빈').write_bytes(b'x')
    (s / '지움.txt').unlink()
    (s / '새것.txt').write_bytes(b'new')
    os.utime(s / '같음.txt', (1, 1))
    want = sorted(['* 하위/바뀜.txt', '* 하위/큰.bin', '* 길이.txt', '* 빈', '- 지움.txt', '+ 새것.txt'])
    for name in [*kinds, 'inside.zip']:
        assert lines(name) == want, (name, lines(name))
    run('df', d / 'locked.zip', s, '-p:no', ok=1)
    assert run('df', d / 'a.zip', d / 'none', ok=1) == ''
    # damaged in the archive: not "the same", and not "different" either
    raw = bytearray((d / 'a.zip').read_bytes())
    with zipfile.ZipFile(d / 'a.zip') as z:
        i = z.getinfo('자료/하위/큰.bin')
    raw[i.header_offset + 5000] ^= 1
    (d / 'bad.zip').write_bytes(raw)
    (s / '하위' / '큰.bin').write_bytes(noise)
    assert '? 하위/큰.bin' in lines('bad.zip'), lines('bad.zip')
    # what somebody else keeps for himself
    with open(s / '같음.txt', 'rb') as f:
        k = ctypes.WinDLL('kernel32', use_last_error=True)
        k.CreateFileW.restype = ctypes.c_void_p
        h = k.CreateFileW(str(s / '하위' / '큰.bin'), 0x80000000, 0, None, 3, 0, None)
        try:
            assert '? 하위/큰.bin' in lines('a.zip')
        finally:
            k.CloseHandle(ctypes.c_void_p(h))


@test
def answers_for_a_program(d):
    """-json: one object on the standard output; -y without it: what went wrong, on the standard error"""
    s = source(d)

    def answer(*args, ok=0):
        got = json.loads(run(*args, '-json', ok=ok))
        assert got['command'] == args[0] and got['exitCode'] == (ok or 0), got
        return got

    made = answer('c', d / 'a', s, '-ex:*.tmp')
    assert Path(made['archive']) == d / 'a.zip' and made['problems'] == []
    listed = answer('l', d / 'a.zip')
    assert listed['format'] == 'ZIP' and listed['encrypted'] is False and listed['canModify'] is True
    items = {i['path']: i for i in listed['items']}
    assert sorted(items) == ['자료', '자료/하나.txt', '자료/하위', '자료/하위/둘.txt'], sorted(items)
    one = items['자료/하나.txt']
    assert (one['kind'], one['size'], one['crc']) == ('file', 3000, f'{zlib.crc32(b"one" * 1000):08X}'), one
    assert one['packedSize'] < 3000 and re.fullmatch(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d', one['modified']), one
    assert items['자료/하위']['kind'] == 'folder'
    assert answer('t', d / 'a.zip')['problems'] == []
    assert Path(answer('x', d / 'a.zip', f'-o:{d / "out"}')['folder']) == d / 'out'
    # what a line of text would break
    (s / 'skip.tmp').unlink()
    (s / "따옴 '표'.txt").write_bytes(b'1')
    (s / '하나.txt').write_bytes(b'ONE' * 1000)
    compared = answer('df', d / 'a.zip', s, ok=1)
    assert compared['problems'] == [] and compared['same'] == 1, compared
    assert sorted((x['difference'], x['path']) for x in compared['differences']) == [
        ('different', '하나.txt'), ('onlyInFolder', "따옴 '표'.txt")], compared
    assert answer('scan', s)['findings'] == []
    shutil.copy(s / '하위' / '둘.txt', s / '셋.txt')
    groups = answer('dup', s)['groups']
    assert [sorted(Path(x['path']).name for x in g) for g in groups] == [['둘.txt', '셋.txt']], groups
    # the reason, where a window would have said it
    assert answer('t', d / 'none.zip', ok=1)['problems'], 'no reason'
    assert answer('rn', d / 'a.zip', 'x', ok=1)['problems'], 'no reason'
    run('c', d / 'locked.zip', s, '-p:pw')
    assert answer('t', d / 'locked.zip', '-p:no', ok=1)['problems'], 'no reason'
    for args in (['l', d / 'none.zip'], ['t', d / 'locked.zip', '-p:no'], ['x', d / 'none.zip']):
        r = subprocess.run([str(EXE), *map(str, args), '-y'], capture_output=True, timeout=40)
        assert r.returncode == 1 and r.stdout == b'' and r.stderr.decode('utf-8').strip(), (args, r)
    r = subprocess.run([str(EXE), 't', str(d / 'a.zip'), '-y'], capture_output=True, timeout=40)
    assert r.returncode == 0 and r.stderr == b'', r


@test
def language_texts(d):
    """every text of the program is in the English table, with the same places for values; no key twice in a menu"""
    import texts
    found, done = texts.texts(), texts.translations('en')
    assert not set(found) - set(done), sorted(set(found) - set(done))
    assert not set(done) - set(found), sorted(set(done) - set(found))
    table = (texts.SOURCE / 'lang' / 'en.txt').read_bytes()
    program = Path(EXE).read_bytes()
    assert table in program or table.decode('latin-1').encode('utf-16-le') in program, 'the program has an older table'
    for korean, english in done.items():
        places = [re.findall(r'%[-.0-9]*[a-z]', text) for text in (korean, english)]
        assert places[0] == places[1], korean
        assert korean.count('&') == english.count('&') and korean.count('|') == english.count('|'), korean
        assert korean.startswith(' ') <= english.startswith(' ') and korean.endswith(' ') <= english.endswith(' '), korean


@test
def language(d):
    """messages follow the setting; what is made is the same"""
    s = source(d)
    for code in ('ko', 'en'):
        env = options(d, {'Language': code})
        run('c', d / f'{code}.7z', s, '-p:pw', env=env)
        run('t', d / f'{code}.7z', '-p:wrong', ok=1, env=env)
        run('x', d / f'{code}.7z', '-p:pw', f'-o:{d / code}', env=env)
        assert files(d / code) == {'자료/' + k: v for k, v in files(s).items()}, code


@test
def profiles(d):
    """a profile of the compress window from the command line; a switch says more, and nothing is deleted"""
    s = source(d)
    (s / 'a.exe').write_bytes(b'MZ')
    (s / 'big.bin').write_bytes(random.randbytes(300000))
    rows = [['메일', '3', '9', '100KB', '*.tmp', 'mtde'], ['그냥', '0', '0', '분할하지 않음', '', '']]
    env = options(d, {'Profiles': ''.join('\t'.join(r) + '\n' for r in rows)})
    run('c', d / 'a', s, '-profile:메일', env=env)
    assert len(list(d.glob('a.7z.*'))) > 1
    run('x', d / 'a.7z.001', f'-o:{d / "out"}')
    got = files(d / 'out')
    assert '자료/a.ex_' in got and '자료/a.exe' not in got and '자료/skip.tmp' not in got and '자료/big.bin' in got
    assert (s / 'a.exe').exists()
    run('c', d / 'b.zip', s, '-profile:메일', '-ex:*.bin', '-v:1m', env=env)
    assert '자료/skip.tmp' in names(d / 'b.zip') and '자료/big.bin' not in names(d / 'b.zip')
    run('bc', s, '-profile:그냥', env=env)
    with zipfile.ZipFile(d / '자료.zip') as z:
        assert all(i.compress_type == 0 for i in z.infolist()) and '자료/a.exe' in z.namelist()
    run('c', d / 'c.zip', s, '-profile:없음', ok=1, env=env)
    assert not (d / 'c.zip').exists()


@test
def convert(d):
    """from one format to the next, all the way round; then what must not get lost: a password, the original"""
    s, want = packing_source(d)
    run('c', d / 'a.zip', s, '-cmt:설명')
    before = d / 'a.zip'
    for kind, name in (('7z', 'a.7z'), ('tar', 'a.tar'), ('tgz', 'a.tgz'), ('txz', 'a.txz'), ('tzst', 'a.tzst'),
                       ('iso', 'a.iso'), ('zstdzip', 'a (2).zip'), ('zip', 'a (2) (2).zip')):
        run('cv', before, f'-fmt:{kind}')
        before = d / name
        run('x', before, f'-o:{d / ("out-" + kind)}')
        got = files(d / ('out-' + kind))
        assert got == want, (kind, set(got) ^ set(want))
        assert (d / ('out-' + kind) / '자료/빈 폴더/속').is_dir(), kind
        shutil.rmtree(d / ('out-' + kind), onexc=lambda f, p, e: (os.chmod(p, 0o600), f(p)))
    run('cv', d / 'a.zip', '-fmt:zip', f'-o:{d / "새 곳"}')
    with zipfile.ZipFile(d / '새 곳/a.zip') as z:
        assert '설명' in (z.comment.decode('utf-8', 'replace'), z.comment.decode('cp949', 'replace'))
    # what cannot be written: a single file's format
    run('cv', d / 'a.zip', '-fmt:gz', ok=1)


@test
def convert_password(d):
    s = source(d)
    want = {'자료/' + k: v for k, v in files(s).items()}
    run('c', d / 'a.zip', s, '-p:pw')
    zone = '[ZoneTransfer]\r\nZoneId=3\r\n'
    Path(str(d / 'a.zip') + ':Zone.Identifier').write_text(zone, newline='')
    # it stays locked, with the same password or a new one, or nothing is made
    run('cv', d / 'a.zip', '-fmt:7z', '-p:pw')
    run('t', d / 'a.7z', ok=1)
    run('x', d / 'a.7z', '-p:pw', f'-o:{d / "same"}')
    assert files(d / 'same') == want
    assert Path(str(d / 'a.7z') + ':Zone.Identifier').read_bytes() == zone.encode()
    run('cv', d / 'a.7z', '-fmt:zip', '-p:pw', '-np:other', f'-o:{d / "new"}')
    run('t', d / 'new/a.zip', '-p:pw', ok=1)
    run('t', d / 'new/a.zip', '-p:other')
    run('cv', d / 'a.zip', '-fmt:tar', '-p:pw', '-del', ok=1)
    run('cv', d / 'a.zip', '-fmt:7z', '-p:wrong', '-del', f'-o:{d / "none"}', ok=1)
    assert not (d / 'a.tar').exists() and not (d / 'none/a.7z').exists() and (d / 'a.zip').exists()


@test
def convert_delete(d):
    """the original goes only when all of it is in the new one"""
    s, want = method_source(d)
    run('c', d / 'v.7z', s, '-v:64k')
    run('c', d / 'bad.zip', s)
    parts = list(d.glob('v.7z.*'))
    assert len(parts) > 1
    raw = bytearray((d / 'bad.zip').read_bytes())
    raw[len(raw) // 3] ^= 0x55
    (d / 'bad.zip').write_bytes(raw)
    run('cv', d / 'v.7z.001', d / 'bad.zip', '-fmt:tgz', '-del', ok=1)
    assert (d / 'bad.zip').exists() and not any(p.exists() for p in parts)
    run('x', d / 'v.tgz', f'-o:{d / "out"}')
    assert files(d / 'out') == want


@test
def seven_zip_password_parts(d):
    """several folders and volumes; sizes around a block of the encryption; nothing but empty files"""
    word = 'pw'
    s = d / '자료'
    s.mkdir()
    page = random.randbytes(5000)
    (s / '1.bin').write_bytes(page * 27000)
    (s / '3.bin').write_bytes(page * 27000 + b'end')
    (s / '4.txt').write_bytes(b'four')
    want = {'자료/' + k: v for k, v in files(s).items()}
    run('c', d / 'a.7z', s, '-l:1', f'-p:{word}')
    listed = other(SEVEN, 'l', f'-p{word}', d / 'a.7z')
    assert listed is None or 'Blocks = 3' in listed, listed
    run('c', d / 'v.7z', s, '-l:1', f'-p:{word}', '-v:64k')
    for a in (d / 'a.7z', d / 'v.7z.001'):
        run('x', a, f'-p:{word}', f'-o:{d / (a.name + "-own")}')
        assert files(d / (a.name + '-own')) == want, a
        other(SEVEN, 't', f'-p{word}', a)
    run('x', d / 'a.7z', '자료/4.txt', f'-p:{word}', f'-o:{d / "part"}')
    assert files(d / 'part') == {'자료/4.txt': b'four'}
    for size in (0, 1, 15, 16, 17, 32):
        f = d / f'{size}.bin'
        f.write_bytes(random.randbytes(size))
        for level in (0, 5):
            a = d / f'{size}-{level}.7z'
            run('c', a, f, f'-l:{level}', f'-p:{word}')
            run('x', a, f'-p:{word}', f'-o:{d / a.stem}')
            assert files(d / a.stem) == {f.name: f.read_bytes()}, a
            other(SEVEN, 't', f'-p{word}', a)
    (d / 'none' / '가').mkdir(parents=True)
    run('c', d / 'none.7z', d / 'none', f'-p:{word}')
    run('x', d / 'none.7z', f'-p:{word}', f'-o:{d / "none-out"}')
    assert (d / 'none-out' / 'none' / '가').is_dir()
    run('l', d / 'none.7z', ok=1)


def keeping(d, *words):
    """the environment of a program whose user keeps these passwords"""
    class Blob(ctypes.Structure):
        _fields_ = [('size', ctypes.c_uint32), ('data', ctypes.POINTER(ctypes.c_char))]
    text = ''.join(f'{i}\t{w}\n' for i, w in enumerate(words)).encode()
    given, locked = Blob(len(text), ctypes.cast(ctypes.create_string_buffer(text), ctypes.POINTER(ctypes.c_char))), Blob()
    assert ctypes.windll.crypt32.CryptProtectData(ctypes.byref(given), None, None, None, None, 1, ctypes.byref(locked))
    return options(d, {'Passwords': base64.b64encode(ctypes.string_at(locked.data, locked.size)).decode()})


@test
def kept_passwords(d):
    """those the user keeps are tried, whatever the format; one that is given is the only one"""
    s = source(d)
    env = keeping(d, 'first', 'second', '비밀 pw', 'password', 'last')
    run('c', d / 'a.zip', s, '-p:비밀 pw')
    run('c', d / 'a.7z', s, '-p:비밀 pw')
    for name in ('a.zip', 'a.7z'):
        run('x', d / name, f'-o:{d / (name + "-out")}', env=env)
        assert files(d / (name + '-out')) == {'자료/' + k: v for k, v in files(s).items()}, name
        run('t', d / name, '-p:wrong', ok=1, env=env)
        run('t', d / name, ok=1, env=keeping(d, 'first', 'second'))
    expected = json.loads((LOCKED / 'expected.json').read_text(encoding='utf-8'))
    for name in expected:
        if name == 'bzip2.7z':
            continue
        run('x', LOCKED / name, f'-o:{d / name}', env=env)
        assert {k: hashlib.sha256(v).hexdigest() for k, v in files(d / name).items()} == expected[name], name
    for name in ('rar4_encrypted_filenames', 'rar5_encrypted_filenames', 'rar5_solid_encrypted'):
        run('t', LOCKED / f'{name}.rar', env=env)
    # new files get the password that opened the archive
    (s / 'new.txt').write_bytes(b'new')
    run('u', d / 'a.zip', s, env=env)
    run('x', d / 'a.zip', '자료/new.txt', '-p:비밀 pw', f'-o:{d / "new"}')
    assert files(d / 'new') == {'자료/new.txt': b'new'}


@test
def kept_passwords_old_zip(d):
    """an empty file proves nothing: with it alone 1 of 256 wrong passwords would pass"""
    if not SEVEN.exists():
        return
    (d / 'empty').write_bytes(b'')
    (d / 'full.txt').write_bytes(b'full' * 50)
    other(SEVEN, 'a', '-tzip', '-mem=ZipCrypto', '-pright', d / 'a.zip', d / 'empty', d / 'full.txt')
    run('x', d / 'a.zip', f'-o:{d / "out"}', env=keeping(d, *(f'wrong{i}' for i in range(1500)), 'right'))
    assert files(d / 'out')['full.txt'] == b'full' * 50


@test
def xz_streams(d):
    """txz and xz are packed in blocks side by side"""
    s, want = packing_source(d)
    for level in (0, 1, 5, 9):
        a = d / f'a{level}.txz'
        run('c', a, s, f'-l:{level}')
        unpacked_by_all(d, a, want, ['자료/빈 폴더/속'])
        with tarfile.open(fileobj=io.BytesIO(lzma.decompress(a.read_bytes(), lzma.FORMAT_XZ))) as t:
            assert {m.name: t.extractfile(m).read() for m in t if m.isfile()} == want, a
    for f in ('large.txt', 'block.bin', 'noise.bin', 'empty', '하나.txt'):
        a = d / f'{f}.xz'
        run('c', a, s / f, '-l:1')
        assert lzma.decompress(a.read_bytes(), lzma.FORMAT_XZ) == (s / f).read_bytes(), a
        other(SEVEN, 't', a)


@test
def lzma_split(d):
    """the start of a 7z is written last, when its first part is closed long ago"""
    s, want = packing_source(d)
    for name in ('a5.7z', 'a0.7z', 'a5.txz'):
        run('c', d / name, s, '-v:1m', f'-l:{name[1]}')
        parts = sorted(d.glob(name + '.*'))
        assert len(parts) > 3 and all(p.stat().st_size == 1 << 20 for p in parts[:-1]), parts
        if name.endswith('7z'):
            unpacked_by_all(d, parts[0], want)
        else:
            run('x', parts[0], f'-o:{d / "txz"}')
            assert files(d / 'txz') == want and lzma.decompress(b''.join(p.read_bytes() for p in parts))


@test
def locked_region(d):
    """a file that opens but whose contents the disk does not give: told about, and not in the archive as an empty one"""
    s = source(d)
    (s / 'large.bin').write_bytes(random.randbytes(900_000))
    want = {'자료/' + k: v for k, v in files(s).items() if k not in ('large.bin', '하나.txt')}
    with open(s / 'large.bin', 'r+b') as large, open(s / '하나.txt', 'r+b') as small:
        # behind what was read of it already
        large.seek(600_000)
        msvcrt.locking(large.fileno(), msvcrt.LK_NBLCK, 1000)
        msvcrt.locking(small.fileno(), msvcrt.LK_NBLCK, 10)
        run('c', d / 'a.7z', s, ok=1)
        for f in (large, small):
            f.seek(600_000 if f is large else 0)
            msvcrt.locking(f.fileno(), msvcrt.LK_UNLCK, 1000 if f is large else 10)
    unpacked_by_all(d, d / 'a.7z', want)


@test
def unreadable(d):
    """a file nobody may open is told about, the others are in the archive"""
    s = source(d)
    k = ctypes.windll.kernel32
    k.CreateFileW.restype = ctypes.c_void_p
    h = k.CreateFileW(str(s / '하나.txt'), 0x80000000, 0, None, 3, 0, None)
    try:
        for name in ('zip', 'tar', 'tgz', '7z', 'iso'):
            run('c', d / f'a.{name}', s, ok=1)
            run('x', d / f'a.{name}', f'-o:{d / name}')
            assert sorted(files(d / name)) == ['자료/skip.tmp', '자료/하위/둘.txt'], name
    finally:
        k.CloseHandle(ctypes.c_void_p(h))


@test
def split(d):
    s = source(d)
    (s / 'big.bin').write_bytes(os.urandom(300000))
    run('c', d / 'a.zip', s, '-v:100k')
    assert (d / 'a.z01').exists()
    run('t', d / 'a.zip')
    run('c', d / 'a.7z', s, '-fmt:7z', '-v:100k')
    run('x', d / 'a.7z.001', f'-o:{d / "out"}')
    assert files(d / 'out')['자료/big.bin'] == (s / 'big.bin').read_bytes()


@test
def each(d):
    s = source(d)
    run('bc', s / '하나.txt', s / '하위')
    assert names(s / '하나.zip') == ['하나.txt'] and (s / '하위.zip').exists()


@test
def self_extracting(d):
    s = source(d)
    run('c', d / 'a.exe', s, '-fmt:exe')
    assert '자료/하나.txt' in names(d / 'a.exe')
    run('x', d / 'a.exe', f'-o:{d / "out"}')
    # the made program does without its libraries
    run('x', d / 'a.exe', f'-o:{d / "own"}', exe=d / 'a.exe')
    assert files(d / 'own') == files(d / 'out') == {'자료/' + k: v for k, v in files(s).items()}


@test
def problems(d):
    (d / 'bad.zip').write_bytes(b'PK\3\4 not really')
    run('t', d / 'bad.zip', ok=1)
    run('x', d / 'missing.zip', ok=1)
    run('x', ok=1)
    run('c', d / 'a.zip', d / 'missing.txt', ok=1)
    assert not (d / 'a.zip').exists()


@test
def excludes(d):
    """'/' at the end: folders only; without switches a script gets everything, Explorer's menu what the options say"""
    s = source(d)
    for name in ('.git/config', 'sub/.git/config', 'build/x.o', 'sub/.DS_Store', 'sub/.gitignore'):
        (s / name).parent.mkdir(exist_ok=True, parents=True)
        (s / name).write_bytes(b'x')
    (s / 'sub' / 'build').write_bytes(b'a file')
    run('c', d / 'a.zip', s, '-ex:.GIT; .gitignore;build/;*.tmp')
    got = names(d / 'a.zip')
    assert not [n for n in got if '.git' in n or 'x.o' in n or n.endswith(('.tmp', 'build/'))], got
    assert '자료/sub/build' in got and '자료/sub/.DS_Store' in got
    run('c', d / 'all.zip', s)
    assert '자료/.git/config' in names(d / 'all.zip') and '자료/sub/.DS_Store' in names(d / 'all.zip')
    listed = d / 'names.tmp'
    listed.write_bytes(f'{s}\n'.encode())
    run('bc', '-fmt:zip', f'-list:{listed}', '-ex:*.tmp')
    assert '자료/skip.tmp' not in names(d / '자료.zip')
    listed.write_bytes(f'{s}\n'.encode())
    (d / '자료.zip').unlink()
    run('bc', '-fmt:zip', f'-list:{listed}', env=options(d, {}))
    got = names(d / '자료.zip')
    assert '자료/sub/.DS_Store' not in got and '자료/.git/config' in got, got


def git(folder, *args):
    env = {**os.environ, 'GIT_CONFIG_GLOBAL': 'NUL', 'GIT_CONFIG_NOSYSTEM': '1'}
    r = subprocess.run(['git', '-C', str(folder), '-c', 'core.ignorecase=true', *args], capture_output=True, env=env)
    assert r.returncode == 0, r.stderr.decode('utf-8', 'replace')
    return r.stdout


@test
def git_ignore(d):
    """what is left out is what Git leaves out: rules made at random, in several folders"""
    if not shutil.which('git'):
        return
    rnd = random.Random(11)
    names_ = ['a', 'b', 'ab', 'Build', 'x.log', 'y.LOG', 'a b', '#c', '!d', 'z.o', 'a-c', '한글.txt', '[k]', 'x1', '.env']
    s = d / 'repo'
    folders = ['', 'a', 'b', 'a/b', 'a/b/a', 'Build', 'b/Build', 'a/sub/deep']
    for folder in folders:
        (s / folder).mkdir(parents=True, exist_ok=True)
    for folder in folders:
        for n in names_:
            if not (s / folder / n).exists() and rnd.random() < .8:
                (s / folder / n).write_bytes(b'.')
    git(s, 'init', '-q')
    parts = ['a', 'b', '*', '**', '?', 'build', '*.log', 'x*', '[a-c]', '[!a]', '[^x]*', '[[:digit:]]', 'a*c', '*b*', '\\#c',
             '\\!d', '#c', 'sub', 'deep', '한글.*', '\\[k\\]', '[]a]', '***', 'a**', '*.?', 'x[[:alnum:]]', '[a', 'a\\', 'a\\ b',
             '[a\\-c]*', '**b', 'a b  ', 'a\\ ', '.env']

    def rule():
        text = '/'.join(rnd.choice(parts) for _ in range(rnd.choice((1, 1, 1, 2, 2, 3))))
        return rnd.choice(('', '', '', '!')) + rnd.choice(('', '', '/')) + text + rnd.choice(('', '', '/'))

    for n in range(60):
        for folder in ('', 'a', 'a/b'):
            f = s / folder / '.gitignore'
            f.unlink(missing_ok=True)
            if folder == '' or rnd.random() < .5:
                end = rnd.choice(('\n', '\r\n'))
                rules = [rule() for _ in range(rnd.randint(1, 5))]
                f.write_bytes((rnd.choice(('', '\ufeff')) + end.join(rules) + rnd.choice(('', end))).encode())
        for top in (s, s / 'a'):  # a part of it follows the rules above it too
            want = {n for n in git(top, 'ls-files', '-co', '--exclude-standard', '-z').decode().split('\0') if n}
            if top != s and git(s, 'ls-files', '-oi', '--directory', '--exclude-standard', '-z').decode().split('\0').count('a/'):
                continue  # chosen though it is ignored itself: Git has nothing to compare with
            z = d / 'g.zip'
            z.unlink(missing_ok=True)
            run('c', z, top, '-storeroot:no', '-gitignore', '-ex:.git/', ok=None)
            got = {n for n in names(z) if n[-1] != '/'} if z.exists() else set()
            assert got == want, (n, top.name, got ^ want, {str(p.relative_to(s)): p.read_bytes() for p in s.rglob('.gitignore')})


@test
def git_nested(d):
    s = d / 's'
    for name in ('.git/x', 'a.log', 'in/.git/x', 'in/b.log', 'in/deep/c.log'):
        (s / name).parent.mkdir(parents=True, exist_ok=True)
        (s / name).write_bytes(b'x')
    (s / '.gitignore').write_bytes(b'*.log\n')
    run('c', d / 'a.zip', s, '-gitignore', '-ex:.git')
    got = names(d / 'a.zip')
    assert 's/a.log' not in got and 's/in/b.log' in got and 's/in/deep/c.log' in got, got
    # a backup has all, whatever the options say
    run('s', s, env=options(d, {'UseGitIgnore': 'true'}))
    assert 's/a.log' in names(d / 's.zip')


@test
def links(d):
    s = source(d)
    far = d / 'far'
    (far / 'deep').mkdir(parents=True)
    (far / 'deep' / 'big.bin').write_bytes(b'far' * 100000)
    for at, to in ((s / 'join', far), (s / 'loop', s), (s / '하위' / 'up', d / '자료')):
        _winapi.CreateJunction(str(to), str(at))
    try:
        os.symlink(far / 'deep' / 'big.bin', s / 'link.bin')
        symlinks = True
    except OSError:
        symlinks = False  # needs the developer mode
    try:
        plain = {'자료/', '자료/skip.tmp', '자료/하나.txt', '자료/하위/', '자료/하위/둘.txt'}
        run('c', d / 'skip.zip', s, '-links:skip')
        assert set(names(d / 'skip.zip')) == plain, names(d / 'skip.zip')
        run('c', d / 'plain.zip', s)
        want = plain | {'자료/join/', '자료/loop/', '자료/하위/up/'} | ({'자료/link.bin'} if symlinks else set())
        assert set(names(d / 'plain.zip')) == want
        run('c', d / 'follow.zip', s, '-links:follow')
        assert set(names(d / 'follow.zip')) == want | {'자료/join/deep/', '자료/join/deep/big.bin'}, names(d / 'follow.zip')
        # among others it is left out, alone it is meant
        run('c', d / 'two.zip', s / 'join', s / '하나.txt', '-links:skip')
        assert names(d / 'two.zip') == ['하나.txt']
        run('c', d / 'one.zip', s / 'join', '-links:skip')
        assert 'join/deep/big.bin' in names(d / 'one.zip')
        # a followed file has its own size: the second time nothing has changed
        run('u', d / 'follow.zip', s, '-links:follow')
        was = (d / 'follow.zip').read_bytes()
        run('u', d / 'follow.zip', s, '-links:follow')
        assert (d / 'follow.zip').read_bytes() == was
        run('s', s, env=options(d, {}))
        assert set(names(d / '자료.zip')) == plain
        run('c', d / 'bad.zip', s, '-links:x', ok=1)
    finally:
        for at in (s / 'join', s / 'loop', s / '하위' / 'up'):
            os.rmdir(at)


def options(d, values):
    """the environment of a program with settings of its own"""
    root = d / 'app'
    root.mkdir(exist_ok=True)
    env = {**os.environ, 'LUMI_APP_ROOT': str(root)}
    env.update({'LUMIZIP_' + k.upper(): v for k, v in values.items()})
    return env


@test
def compose_names(d):
    """names from macOS: put together, but the hanja of Korean code pages stay what they are"""
    kept = '\uf90a\u2126'
    whole = f'한글 폴더/각 é {kept}.txt'
    apart = unicodedata.normalize('NFD', '한글 폴더/각 é ') + kept + '.txt'
    a = d / (unicodedata.normalize('NFD', '묶음') + '.zip')
    with zipfile.ZipFile(a, 'w') as z:
        z.writestr(apart, b'data')
        z.writestr('b.txt', b'b')
    run('x', a, f'-o:{d / "on"}', env=options(d, {}))
    assert sorted(files(d / 'on')) == sorted([whole, 'b.txt']), ascii(sorted(files(d / 'on')))
    run('bx', a, '-target:name', f'-o:{d / "name"}', env=options(d, {}))
    run('bx', a, '-target:auto', f'-o:{d / "auto"}', env=options(d, {}))
    assert os.listdir(d / 'name') == os.listdir(d / 'auto') == ['묶음']
    run('x', a, f'-o:{d / "off"}', env=options(d, {'ComposeNames': 'false'}))
    assert apart in files(d / 'off'), ascii(sorted(files(d / 'off')))
    # a part of it, by the name that is shown; and a format of the library's (it puts names together itself)
    folder = whole.split('/')[0]
    run('x', a, folder, f'-o:{d / "part"}', env=options(d, {'ComposeNames': 'false'}))
    assert list(files(d / 'part')) == [apart]
    b = d / 'b.tar'
    with tarfile.open(b, 'w', format=tarfile.PAX_FORMAT) as t:
        t.add(d / 'off' / apart, apart)
    run('x', b, f'-o:{d / "tar"}', env=options(d, {}))
    assert list(files(d / 'tar')) == [whole], ascii(files(d / 'tar'))


def undo(a):
    return Path(str(a) + '.lumizip.undo')


@test
def store(d):
    s = source(d)
    a = d / '자료.zip'
    rnd = random.Random(3)
    for i in range(300):
        p = s / f'n{i}.bin'
        p.write_bytes(rnd.randbytes(500))
        t = rnd.uniform(1e9, 1.7e9)
        os.utime(p, (t, t))
    run('s', s, '-ex:*.tmp')
    first = a.read_bytes()
    # nothing has changed: not a byte is written
    run('s', s, '-ex:*.tmp')
    assert a.read_bytes() == first
    # what is new goes behind what is there; what is gone from the disk stays
    (s / '하나.txt').write_bytes(b'changed')
    (s / '새 폴더').mkdir()
    (s / '새 폴더' / '셋.txt').write_bytes(b'three')
    (s / 'n5.bin').unlink()
    run('s', s, '-ex:*.tmp')
    now = a.read_bytes()
    assert now.startswith(first) and len(now) - len(first) < 60000 and not undo(a).exists()
    run('x', a, f'-o:{d / "out"}')
    got = files(d / 'out')
    want = {'자료/' + k: v for k, v in files(s).items() if k != 'skip.tmp'}
    assert '자료/n5.bin' in got and {k: v for k, v in got.items() if k != '자료/n5.bin'} == want
    assert len(names(a)) == len(set(names(a)))
    # -sync takes it out, but not what is only left out
    run('s', s, '-ex:n6.bin', '-sync')
    assert '자료/n5.bin' not in names(a) and '자료/n6.bin' in names(a) and '자료/skip.tmp' in names(a)


@test
def store_elsewhere(d):
    """two folders of one name keep their archives apart; the settings are put back"""
    config = Path(os.environ['APPDATA']) / 'lumiZip' / 'settings.json'
    old = config.read_bytes() if config.exists() else None
    try:
        for n in '12':
            (d / n / '같은').mkdir(parents=True)
            (d / n / '같은' / 'a.txt').write_text(n)
        for n in '12':
            run('s', d / n / '같은', f'-o:{d / "to"}')
        (d / '1' / '같은' / 'b.txt').write_text('b')
        for n in '12':
            run('s', d / n / '같은', f'-o:{d / "to"}')
        assert sorted(p.name for p in (d / 'to').iterdir()) == ['같은 (2).zip', '같은.zip']
        assert '같은/b.txt' in names(d / 'to' / '같은.zip') and '같은/b.txt' not in names(d / 'to' / '같은 (2).zip')
    finally:
        if old is not None:
            config.write_bytes(old)


@test
def update_first_entry(d):
    """the data at the start is replaced: still an archive that can be changed"""
    s = source(d)
    a = d / 'a.zip'
    run('u', a, s / '하나.txt', s / '하위')
    for n in range(3):
        (s / '하나.txt').write_bytes(b'x' * (n + 1))
        run('u', a, s / '하나.txt')
    with zipfile.ZipFile(a) as z:
        assert z.read('하나.txt') == b'xxx'
    run('d', a, '하위')
    assert names(a) == ['하나.txt']


@test
def update_kinds(d):
    s = source(d)
    a = d / 'a.zip'
    run('u', a, s)
    shutil.rmtree(s / '하위')
    (s / '하위').write_bytes(b'a file now')
    (s / '하나.txt').unlink()
    (s / '하나.txt').mkdir()
    run('u', a, s)
    assert names(a) == ['자료/', '자료/skip.tmp', '자료/하나.txt/', '자료/하위']


@test
def update_password(d):
    s = source(d)
    a = d / 'a.zip'
    run('c', a, s, '-p:비밀')
    was = a.read_bytes()
    run('u', a, s)
    (s / 'new.txt').write_bytes(b'new' * 100)
    run('u', a, s, ok=1)
    assert a.read_bytes() == was and not undo(a).exists()
    run('u', a, s, '-p:비밀')
    run('x', a, '-p:비밀', f'-o:{d / "out"}')
    assert files(d / 'out') == {'자료/' + k: v for k, v in files(s).items()}
    with zipfile.ZipFile(a) as z:
        assert z.getinfo('자료/new.txt').flag_bits & 1


@test
def update_foreign(d):
    """an archive of another program: times of DOS, names without a mark"""
    s = source(d)
    a = d / 'a.zip'
    with zipfile.ZipFile(a, 'w', zipfile.ZIP_DEFLATED) as z:
        for p in sorted(s.rglob('*')):
            z.write(p, p.relative_to(d))
    was = a.read_bytes()
    run('u', a, *s.iterdir(), '-root:자료')
    assert a.read_bytes() == was


@test
def update_touched(d):
    """only the time is another: the data is not written again, and the next time nothing is read"""
    s = source(d)
    a = d / 'a.zip'
    (s / 'big.jpg').write_bytes(os.urandom(500000))
    run('u', a, s)
    was = a.read_bytes()
    os.utime(s / 'big.jpg', (1.5e9, 1.5e9))
    run('u', a, s)
    now = a.read_bytes()
    assert now.startswith(was) and 0 < len(now) - len(was) < 3000
    run('u', a, s)
    assert a.read_bytes() == now
    # the same size and another time, but other contents
    (s / 'big.jpg').write_bytes(os.urandom(500000))
    run('u', a, s)
    with zipfile.ZipFile(a) as z:
        assert z.testzip() is None and z.read('자료/big.jpg') == (s / 'big.jpg').read_bytes()
    seven = Path(r'C:\Program Files\7-Zip\7z.exe')
    if seven.exists():
        out = subprocess.run([str(seven), 't', str(a)], capture_output=True, stdin=subprocess.DEVNULL)
        assert out.returncode == 0, out.stdout.decode('utf-8', 'replace')[-300:]


@test
def update_locked(d):
    """a file that cannot be read keeps its old contents"""
    s = source(d)
    a = d / 'a.zip'
    run('u', a, s)
    (s / '하나.txt').write_bytes(b'newer')
    (s / 'skip.tmp').write_bytes(b'newer')
    k = ctypes.WinDLL('kernel32', use_last_error=True)
    k.CreateFileW.restype = ctypes.c_void_p
    h = k.CreateFileW(str(s / '하나.txt'), 0x80000000, 0, None, 3, 0, None)
    try:
        run('u', a, s, ok=1)
    finally:
        k.CloseHandle(ctypes.c_void_p(h))
    with zipfile.ZipFile(a) as z:
        assert z.testzip() is None
        assert z.read('자료/하나.txt') == b'one' * 1000 and z.read('자료/skip.tmp') == b'newer'
    # it is open elsewhere: nothing happens to it
    was = a.read_bytes()
    with open(a, 'rb'):
        h = k.CreateFileW(str(a), 0x80000000, 1, None, 3, 0, None)
        try:
            run('u', a, s, ok=1)
        finally:
            k.CloseHandle(ctypes.c_void_p(h))
    assert a.read_bytes() == was and not undo(a).exists()


@test
def update_broken_off(d):
    """the program is ended in the middle, at several places: the archive comes back as it was"""
    s = source(d)
    a = d / 'a.zip'
    run('u', a, s)
    was = a.read_bytes()
    for n in range(40):
        (s / f'big{n}.jpg').write_bytes(os.urandom(6_000_000))
    ended = 0
    for wait in (0.02, 0.06, 0.12):
        p = subprocess.Popen([str(EXE), 'u', str(a), str(s), '-y'])
        end = time.time() + 20
        while p.poll() is None and not undo(a).exists() and time.time() < end:
            time.sleep(0.002)
        time.sleep(wait)
        p.kill()
        p.wait()
        ended += undo(a).exists() and a.stat().st_size > len(was)
        run('t', a)
        assert not undo(a).exists() and a.read_bytes() == was, wait
    assert ended, 'it was never caught in the middle'
    # a journal that belongs to another file cuts nothing
    undo(a).write_text('100 00000000')
    run('t', a)
    assert a.read_bytes() == was and not undo(a).exists()


@test
def update_slack(d):
    """too much that is not used any more: written anew"""
    s = d / 's'
    s.mkdir()
    a = d / 's.zip'
    for n in range(4):
        (s / 'a.jpg').write_bytes(os.urandom(12_000_000 + n))
        run('s', s)
    assert a.stat().st_size < 37_000_000, a.stat().st_size
    with zipfile.ZipFile(a) as z:
        assert z.testzip() is None and z.read('s/a.jpg') == (s / 'a.jpg').read_bytes()


def lock(path):
    k = ctypes.WinDLL('kernel32')
    k.CreateFileW.restype = ctypes.c_void_p
    h = k.CreateFileW(str(path), 0x80000000, 0, None, 3, 0, None)
    return lambda: k.CloseHandle(ctypes.c_void_p(h))


@test
def damaged_overwrite(d):
    """what is on the disk stays when what should replace it is damaged"""
    a = d / 'a.zip'
    with zipfile.ZipFile(a, 'w') as z:
        z.writestr('doc.txt', b'new contents ' * 1000)
        z.writestr('good.txt', b'good')
    b = bytearray(a.read_bytes())
    b[60] ^= 0xff
    a.write_bytes(b)
    out = d / 'out'
    out.mkdir()
    (out / 'doc.txt').write_text('mine')
    (out / 'good.txt').write_text('old')
    os.chmod(out / 'good.txt', 0o444)
    run('x', a, f'-o:{out}', '-aoa', ok=1)
    assert files(out) == {'doc.txt': b'mine', 'good.txt': b'good'}, files(out)


@test
def add_locked(d):
    """a file that cannot be read leaves the one the archive has"""
    f = d / 'doc.txt'
    f.write_text('v1')
    run('c', d / 'a.zip', f)
    f.write_text('v2')
    unlock = lock(f)
    try:
        run('a', d / 'a.zip', f, ok=1)
    finally:
        unlock()
    with zipfile.ZipFile(d / 'a.zip') as z:
        assert z.read('doc.txt') == b'v1'
    run('a', d / 'a.zip', f)
    with zipfile.ZipFile(d / 'a.zip') as z:
        assert z.namelist() == ['doc.txt'] and z.read('doc.txt') == b'v2'


@test
def split_again(d):
    """parts of the larger one that was there do not become part of the new one"""
    s = d / 's'
    s.mkdir()
    for size, ending in ((500_000, 5), (120_000, 2)):
        (s / 'r.bin').write_bytes(os.urandom(size))
        for kind in 'zip', '7z':
            run('c', d / f'a.{kind}', s, f'-fmt:{kind}', '-v:100k')
        assert len(list(d.glob('a.7z.*'))) == ending, list(d.iterdir())
        for name in 'a.zip', 'a.7z.001':
            run('t', d / name)
            shutil.rmtree(d / 'out', ignore_errors=True)
            run('x', d / name, f'-o:{d / "out"}')
            assert files(d / 'out')['s/r.bin'] == (s / 'r.bin').read_bytes(), name
    assert not list(d.glob('*.tmp*')), list(d.iterdir())


@test
def foreign_part(d):
    """a.z01 of something else beside a.zip, and a split one that fails leaves what is there"""
    f = d / 'f.txt'
    f.write_text('x')
    run('c', d / 'a.zip', f)
    (d / 'a.z01').write_text('someone else')
    run('t', d / 'a.zip')
    run('c', d / 'a.zip', f)
    assert (d / 'a.z01').read_text() == 'someone else'
    (d / 'b.7z.001').write_text('before')
    run('c', d / 'b.7z', d / 'missing', '-fmt:7z', '-v:100k', ok=None)
    assert (d / 'b.7z.001').read_text() == 'before'


@test
def rename_onto(d):
    for n in 'one', 'two':
        (d / f'{n}.txt').write_text(n)
    run('c', d / 'a.zip', d / 'one.txt', d / 'two.txt')
    run('rn', d / 'a.zip', 'one.txt', 'two.txt', ok=1)
    assert names(d / 'a.zip') == ['one.txt', 'two.txt']


@test
def unreadable_folder(d):
    """said, not left out in silence"""
    s = d / 's'
    (s / 'closed').mkdir(parents=True)
    (s / 'a.txt').write_text('a')
    who = os.environ['USERNAME']
    subprocess.run(['icacls', str(s / 'closed'), '/deny', f'{who}:(RD)'], capture_output=True, check=True)
    try:
        run('c', d / 'a.zip', s, ok=1)
    finally:
        subprocess.run(['icacls', str(s / 'closed'), '/remove:d', who], capture_output=True, check=True)
    assert 's/a.txt' in names(d / 'a.zip')


@test
def same_contents(d):
    """a file with the same contents stays as it is; -same:keep turns that off"""
    s = d / 's'
    s.mkdir()
    for n in 'a.txt', 'b.txt', 'c.txt':
        (s / n).write_text('new ' + n)
    for kind in 'zip', '7z', 'tar':
        a = d / f'a.{kind}'
        run('c', a, s, '-storeroot:no', f'-fmt:{kind}')
        o = d / f'out-{kind}'
        o.mkdir()
        (o / 'a.txt').write_text('new a.txt')
        (o / 'b.txt').write_text('old b.txt')
        os.utime(o / 'a.txt', (1e9, 1e9))
        run('x', a, f'-o:{o}', '-aou')
        assert files(o) == {'a.txt': b'new a.txt', 'b.txt': b'old b.txt', 'b (2).txt': b'new b.txt',
                            'c.txt': b'new c.txt'}, (kind, files(o))
        run('x', a, f'-o:{o}', '-aoa')
        assert (o / 'a.txt').stat().st_mtime == 1e9 and (o / 'b.txt').read_text() == 'new b.txt', kind
        run('x', a, f'-o:{o}', '-aou', '-same:keep')
        assert (o / 'a (2).txt').exists() and (o / 'c (2).txt').exists(), kind


@test
def newer_only(d):
    a = d / 'a.zip'
    times = {'older.txt': -3600, 'close.txt': 1, 'newer.txt': 3600}
    s = d / 's'
    o = d / 'out'
    s.mkdir()
    o.mkdir()
    for n, ahead in times.items():
        (s / n).write_text('archive')
        os.utime(s / n, (1.7e9 + ahead, 1.7e9 + ahead))
        (o / n).write_text('disk')
        os.utime(o / n, (1.7e9, 1.7e9))
    run('c', a, s, '-storeroot:no')
    run('x', a, f'-o:{o}', '-aon')
    assert files(o) == {'older.txt': b'disk', 'close.txt': b'disk', 'newer.txt': b'archive'}, files(o)


@test
def one_name_twice(d):
    """items whose names differ in case only: both are kept, whatever is done with files on the disk"""
    a = d / 'a.zip'
    with zipfile.ZipFile(a, 'w') as z:
        z.writestr('A.txt', 'upper')
        z.writestr('a.txt', 'lower')
    for how in '-aoa', '-aos', '-aou', '-aon':
        run('x', a, f'-o:{d / how}', how)
        assert sorted(files(d / how).values()) == [b'lower', b'upper'], (how, files(d / how))


@test
def in_use(d):
    """nobody to ask: the file in use stays, the others are extracted"""
    a = d / 'a.zip'
    with zipfile.ZipFile(a, 'w') as z:
        for n in '123':
            z.writestr(n, 'new' + n)
    o = d / 'out'
    o.mkdir()
    (o / '2').write_text('old')
    unlock = lock(o / '2')
    try:
        run('x', a, f'-o:{o}', '-aoa', ok=1)
    finally:
        unlock()
    assert files(o) == {'1': b'new1', '2': b'old', '3': b'new3'}, files(o)


@test
def udf(d):
    """images as Windows writes them, in every revision it knows; with an ISO 9660 list beside it the UDF one counts"""
    s = source(d)
    (s / '빈 파일').write_bytes(b'')
    (s / '큰 파일.bin').write_bytes(random.randbytes(3 << 20))
    for i in range(200):
        (s / '하위' / f'파일 {i}.txt').write_bytes(b'%d' % i)
    udf_images.imapi(s, d, 'a102:4:102', 'a201:4:201', 'a250:4:250', 'both:7:102', 'joliet:3:0')
    for name in ('a102', 'a201', 'a250', 'both', 'joliet'):
        listed = run('l', d / f'{name}.iso')
        assert '큰 파일.bin' in listed and not [l for l in listed.splitlines() if l.endswith(' .')], (name, listed[:300])
        run('t', d / f'{name}.iso')
        run('x', d / f'{name}.iso', f'-o:{d / name}')
        assert files(d / name) == files(s), name
    run('x', d / 'a250.iso', '하위', f'-o:{d / "part"}')
    assert len(files(d / 'part')) == 201


@test
def udf_by_hand(d):
    """what Windows does not write; and a damaged entry, a cut image, one written in packets"""
    want = udf_images.by_hand(d / 'a.iso')
    run('x', d / 'a.iso', f'-o:{d / "out"}', ok=1)
    assert files(d / 'out') == want, sorted(files(d / 'out'))
    whole = (d / 'a.iso').read_bytes()
    (d / 'cut.iso').write_bytes(whole[:(udf_images.PART + 9) * 2048])
    run('x', d / 'cut.iso', f'-o:{d / "cut"}', ok=1)
    assert files(d / 'cut')['embedded.txt'] == b'hello' and '한글 이름.txt' not in files(d / 'cut')
    for seed in range(12):
        chance = random.Random(seed)
        harmed = bytearray(whole)
        for _ in range(40):
            harmed[chance.choice([32, 33, 256] + list(range(300, 318))) * 2048 + chance.randrange(500)] = chance.randrange(256)
        (d / 'harmed.iso').write_bytes(harmed)
        run('x', d / 'harmed.iso', f'-o:{d / "harmed"}', ok=None)
    udf_images.by_hand(d / 'packets.iso', spared=True)
    run('l', d / 'packets.iso', ok=1)


@test
def tar_top(d):
    """`tar c .` lists the folder itself; it is no item, and those behind it stay the right ones"""
    s = source(d)
    with tarfile.open(d / 'a.tar', 'w') as t:
        t.add(s, '.')
    assert './' in tarfile.open(d / 'a.tar').getnames() or '.' in tarfile.open(d / 'a.tar').getnames()
    assert len(run('l', d / 'a.tar').strip().splitlines()) == 4
    run('x', d / 'a.tar', '하위/둘.txt', f'-o:{d / "part"}')
    assert files(d / 'part') == {'하위/둘.txt': b'two' * 5000}
    run('x', d / 'a.tar', f'-o:{d / "out"}')
    assert files(d / 'out') == files(s)


@test
def password_many(d):
    """the keys are made side by side: each file still has its own"""
    s = d / 'many'
    s.mkdir()
    for i in range(500):
        (s / f'{i}.txt').write_bytes(b'%d ' % i * (i % 7 * 300))
    (s / 'large.bin').write_bytes(random.randbytes(1000) * 5000)
    run('c', d / 'a.zip', s, '-p:abc', '-storeroot:no')
    with zipfile.ZipFile(d / 'a.zip') as z:
        assert all(i.flag_bits & 1 for i in z.infolist() if i.file_size)
        salts = set()
        for i in z.infolist():
            if i.file_size:
                z.fp.seek(i.header_offset + 26)
                n, e = int.from_bytes(z.fp.read(2), 'little'), int.from_bytes(z.fp.read(2), 'little')
                z.fp.seek(n + e, 1)
                salts.add(z.fp.read(16))
        assert len(salts) == sum(bool(i.file_size) for i in z.infolist())
    run('t', d / 'a.zip', '-p:xyz', ok=1)
    run('x', d / 'a.zip', '-p:abc', f'-o:{d / "out"}')
    assert files(d / 'out') == files(s)


LOCKED = ROOT / 'tests' / 'data' / 'locked'
OURS = '비밀 pw'


def locked_like(d, prefix):
    """every sample made with OURS: what it holds, and nothing with another password or none"""
    expected = json.loads((LOCKED / 'expected.json').read_text(encoding='utf-8'))
    chosen = [n for n in expected if n.startswith(prefix)]
    assert chosen
    for name in chosen:
        out = d / name
        run('x', LOCKED / name, f'-p:{OURS}', f'-o:{out}')
        assert {k: hashlib.sha256(v).hexdigest() for k, v in files(out).items()} == expected[name], name
        run('t', LOCKED / name, f'-p:{OURS}')
        run('t', LOCKED / name, ok=1)
        run('x', LOCKED / name, '-p:wrong', f'-o:{d / "wrong"}', ok=1)
        assert not any(files(d / 'wrong').values()), name


@test
def locked_seven_solid(d):
    locked_like(d, 'solid')


@test
def locked_seven_names(d):
    locked_like(d, 'names')
    run('l', LOCKED / 'names.7z', ok=1)
    assert '한글.txt' in run('l', LOCKED / 'names.7z', f'-p:{OURS}')
    assert '한글.txt' in run('l', LOCKED / 'solid.7z')


@test
def locked_seven_stored(d):
    locked_like(d, 'stored')


@test
def locked_seven_single(d):
    locked_like(d, 'single')


@test
def locked_seven_split(d):
    locked_like(d, 'split')


@test
def locked_seven_unsupported(d):
    """BZip2 is unpacked here; a filter that is not known: told so, whatever the password"""
    run('x', LOCKED / 'bzip2.7z', f'-p:{OURS}', f'-o:{d / "out"}')
    assert any(files(d / 'out').values())
    run('t', LOCKED / 'bzip2.7z', '-p:wrong', ok=1)
    s = source(d)
    if other(SEVEN, 'a', d / 'a.7z', s, '-m0=PPC', '-m1=BZip2', '-ppw'):
        run('x', d / 'a.7z', '-p:pw', f'-o:{d / "none"}', ok=1)
        assert not any(files(d / 'none').values())


# how 7-Zip can pack: as one, each alone, other methods, filters, an open list, encrypted with and without the names
SEVEN_WAYS = [['-ms=on'], ['-ms=off'], ['-ms=30k', '-mtc=on', '-mta=on'], ['-m0=PPMd'], ['-m0=Copy', '-mhc=off'],
              ['-mf=BCJ2'], ['-m0=Delta:4', '-m1=BZip2'], ['-mtm=off', '-mtr=off'], ['-psecret'],
              ['-psecret', '-mhe=on', '-ms=20k']]


def seven_list(a):
    """what 7-Zip says of each file, without what packing it again changes"""
    text = subprocess.run([str(SEVEN), 'l', '-slt', '-sccUTF-8', '-psecret', str(a)], capture_output=True).stdout.decode('utf-8', 'replace')
    found = {}
    for part in text.replace('\r', '').split('----------\n')[1].split('\n\n'):
        entry = dict(line.split(' = ', 1) for line in part.splitlines() if ' = ' in line)
        if entry:
            found[entry['Path'].replace('\\', '/')] = {k: entry.get(k) for k in ('Size', 'Modified', 'Created', 'Accessed', 'CRC', 'Encrypted')}
    return found


@test
def seven_modified(d):
    if not SEVEN.exists():
        return
    r = random.Random(1)
    src = d / 'src'
    content = {'a.txt': b'word ' * 5000, 'b/b.txt': b'other ' * 4000, 'b/c.bin': r.randbytes(9000), 'zero.txt': b'',
               'prog.exe': b'MZ' + b''.join(b'\xe8' + r.randrange(1 << 20).to_bytes(4, 'little') + b'abc' for _ in range(3000))}
    for name, data in content.items():
        (src / name).parent.mkdir(parents=True, exist_ok=True)
        (src / name).write_bytes(data)
        os.utime(src / name, (1.6e9 + len(data), 1.6e9 + len(data)))
    (d / 'new.txt').write_bytes(b'new')
    (d / 'a.txt').write_bytes(b'changed')
    for i, way in enumerate(SEVEN_WAYS):
        a = d / f'{i}.7z'
        subprocess.run([str(SEVEN), 'a', *way, str(a), '.'], cwd=src, check=True, capture_output=True)
        password = ['-p:secret'] if '-psecret' in way else []
        before = seven_list(a)
        run('d', a, 'b/b.txt', *password)
        run('rn', a, 'b', '폴더', *password)
        run('a', a, d / 'new.txt', d / 'a.txt', *password)
        run('md', a, '빈 폴더', '폴더/안', *password)
        after = seven_list(a)
        for old, new in (('prog.exe', 'prog.exe'), ('zero.txt', 'zero.txt'), ('b/c.bin', '폴더/c.bin')):
            assert after[new] == before[old], (way, before[old], after[new])
        assert set(after) == {'a.txt', 'new.txt', 'prog.exe', 'zero.txt', '폴더', '폴더/c.bin', '빈 폴더', '폴더/안'}, (way, set(after))
        want = {'a.txt': b'changed', 'new.txt': b'new', 'prog.exe': content['prog.exe'], 'zero.txt': b'', '폴더/c.bin': content['b/c.bin']}
        out = d / f'out{i}'
        subprocess.run([str(SEVEN), 'x', '-psecret', str(a), f'-o{out}', '-y'], check=True, capture_output=True)
        assert files(out) == want, way
        run('x', a, *password, f'-o:{d / f"ours{i}"}')
        assert files(d / f'ours{i}') == want, way
        assert (out / '빈 폴더').is_dir() and (out / '폴더' / '안').is_dir()
        if password:
            assert all(after[k]['Encrypted'] == '+' for k in ('a.txt', 'new.txt', 'prog.exe', '폴더/c.bin')), way
            hidden = subprocess.run([str(SEVEN), 'l', '-pbad', str(a)], capture_output=True).returncode != 0
            assert hidden == ('-mhe=on' in way), way
        assert not list(d.glob('*.tmp')) and not list(d.glob(f'{i}.7z?*'))


@test
def seven_not_modified(d):
    """whatever goes wrong, the archive is as it was"""
    s = d / 's'
    s.mkdir()
    r = random.Random(2)
    for i in range(4):
        (s / f'{i}.bin').write_bytes(r.randbytes(20000))
    run('c', d / 'locked.7z', s, '-p:right', '-storeroot:no')
    run('c', d / 'plain.7z', s, '-storeroot:no')
    run('c', d / 'split.7z', s, '-storeroot:no', '-v:64k')
    data = bytearray((d / 'plain.7z').read_bytes())
    data[32 + 50000] ^= 1  # in 2.bin
    (d / 'bad.7z').write_bytes(data)

    def same(a, *args):
        before = a.read_bytes()
        run(args[0], a, *args[1:], ok=1)
        assert a.read_bytes() == before, args
    same(d / 'locked.7z', 'd', '0.bin', '-p:wrong')
    same(d / 'locked.7z', 'd', '0.bin')
    same(d / 'locked.7z', 'a', d / 'plain.7z', '-p:wrong')
    same(d / 'bad.7z', 'd', '0.bin')
    same(d / 'plain.7z', 'd', 'none.bin')
    same(d / 'plain.7z', 'md', '0.bin')
    same(d / 'plain.7z', 'rn', '0.bin', '1.bin')
    same(next(d.glob('split.7z*1')), 'd', '0.bin')
    # one that is to be replaced cannot be read
    (d / '0.bin').write_bytes(b'x' * 100)
    with open(d / '0.bin', 'r+b') as f:
        msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 100)
        same(d / 'plain.7z', 'a', d / '0.bin')
    # the damaged one can go, and then the rest is whole
    run('d', d / 'bad.7z', '2.bin', ok=None)
    run('rn', d / 'plain.7z', '0.bin', 'x.bin')
    assert len(files(d)) == len({*files(d)}) and not [f for f in d.iterdir() if 'tmp' in f.name.lower()]
    # all gone: an empty archive that can be filled again
    run('d', d / 'plain.7z', 'x.bin', '1.bin', '2.bin', '3.bin')
    run('a', d / 'plain.7z', s / '1.bin')
    run('x', d / 'plain.7z', f'-o:{d / "again"}')
    assert files(d / 'again') == {'1.bin': (s / '1.bin').read_bytes()}


@test
def seven_emptied_stays_locked(d):
    """what goes into an emptied archive with the password is encrypted, its name too"""
    (d / 'a.txt').write_bytes(b'a')
    run('c', d / 'a.7z', d / 'a.txt', '-p:secret')
    run('d', d / 'a.7z', 'a.txt', '-p:secret')
    run('a', d / 'a.7z', d / 'a.txt', '-p:secret')
    assert 'a.txt' in run('l', d / 'a.7z', '-p:secret')
    assert 'a.txt' not in run('l', d / 'a.7z', '-p:wrong', ok=1)


@test
def seven_some_attributes(d):
    """7-Zip writes a list in which only some files have attributes; libarchive reads it wrong"""
    if not SEVEN.exists():
        return
    for name, way in (('a.txt', '-mtr=off'), ('b.txt', '-mtr=on')):
        (d / name).write_bytes(name.encode())
        subprocess.run([str(SEVEN), 'a', way, str(d / 't.7z'), str(d / name)], check=True, capture_output=True)
    run('x', d / 't.7z', f'-o:{d / "out"}')
    assert files(d / 'out') == {'a.txt': b'a.txt', 'b.txt': b'b.txt'}


@test
def new_folder(d):
    (d / 'a.txt').write_bytes(b'a')
    run('c', d / 'a.zip', d / 'a.txt')
    run('md', d / 'a.zip', '새 폴더', '글/안쪽/')
    with zipfile.ZipFile(d / 'a.zip') as z:
        assert sorted(z.namelist()) == ['a.txt', '글/안쪽/', '새 폴더/']
        assert abs(time.mktime((*z.getinfo('새 폴더/').date_time, 0, 0, -1)) - time.time()) < 60
    run('md', d / 'a.zip', '새 폴더', ok=1)
    run('md', d / 'a.zip', '글', ok=1)


SOLID = ROOT / 'tests' / 'data' / 'solid'


@test
def solid_rar4(d):
    """files packed as one: LZ, PPMd, filters and stored ones, over several volumes and with a password"""
    expected = json.loads((SOLID / 'expected.json').read_text(encoding='utf-8'))
    for name, want in expected.items():
        password = [f'-p:{OURS}'] if name[0] in 'ln' else []
        out = d / name
        run('x', SOLID / name, *password, f'-o:{out}')
        assert {k: hashlib.sha256(v).hexdigest() for k, v in files(out).items()} == want, name
        # those before it are unpacked and thrown away
        run('x', SOLID / name, 'sound.bin', *password, f'-o:{out}1')
        assert {k: hashlib.sha256(v).hexdigest() for k, v in files(d / f'{name}1').items()} == {'sound.bin': want['sound.bin']}
        assert all(k in run('l', SOLID / name, *password) for k in want)
        if password:
            run('x', SOLID / name, '-p:wrong', f'-o:{out}2', ok=1)
            assert not any(files(d / f'{name}2').values()), name


@test
def solid_rar4_damaged(d):
    """what is before the damage is whole, nothing wrong is left of what is behind it"""
    want = json.loads((SOLID / 'expected.json').read_text(encoding='utf-8'))['solid.rar']
    data = bytearray((SOLID / 'solid.rar').read_bytes())
    place = data.index(b'code.bin') + 500
    data[place:place + 4] = b'\xff\0\xff\0'
    (d / 'a.rar').write_bytes(data)
    run('x', d / 'a.rar', f'-o:{d / "out"}', ok=1)
    got = {k: hashlib.sha256(v).hexdigest() for k, v in files(d / 'out').items()}
    assert all(want[k] == v for k, v in got.items()), sorted(got)
    assert {'text.txt', 'stored.bin', 'more.txt'} <= set(got)
    run('t', d / 'a.rar', ok=1)
    for size in (200, len(data) // 2):
        (d / 'short.rar').write_bytes(bytes((SOLID / 'solid.rar').read_bytes()[:size]))
        run('t', d / 'short.rar', ok=1)
    # a volume is missing
    shutil.copy(SOLID / 'split.part1.rar', d)
    run('x', d / 'split.part1.rar', f'-o:{d / "part"}', ok=1)
    assert all(want[k] == hashlib.sha256(v).hexdigest() for k, v in files(d / 'part').items())


@test
def solid_rar4_made(d):
    r = random.Random(4)
    for seed in range(4):
        base = rar4.text(r, 50000)
        made = {f'{i}.txt': base[r.randrange(40000):][:r.randrange(1, 30000)] + r.randbytes(r.randrange(900)) for i in range(5)}
        parts = rar4.pack([(k, v, 0x30 if k[0] == str(seed) else 0x33) for k, v in made.items()], seed, volume=seed % 2 * 7000)
        for i, part in enumerate(parts):
            (d / f'{seed}.part{i + 1}.rar').write_bytes(part)
        run('x', d / f'{seed}.part1.rar', f'-o:{d / str(seed)}')
        assert files(d / str(seed)) == made


@test
def locked_rar4_split(d):
    locked_like(d, 'r4')


@test
def locked_rar5_split(d):
    locked_like(d, 'r5')


@test
def locked_rar(d):
    """archives of WinRAR itself"""
    text = {f'{n}.txt': f'This is from {n}.txt'.encode() for n in 'abcd'}
    for name in ('rar4_encrypted_filenames', 'rar5_encrypted_filenames', 'rar5_solid_encrypted',
                 'rar5_solid_encrypted_filenames'):
        run('x', LOCKED / f'{name}.rar', '-p:password', f'-o:{d / name}')
        assert files(d / name) == text, name
        run('t', LOCKED / f'{name}.rar', '-p:wrong', ok=1)
        run('l', LOCKED / f'{name}.rar', ok=int('filenames' in name))


@test
def locked_rar_mixed(d):
    """files without a password, and with another one"""
    for name in ('rar4_encrypted', 'rar5_encrypted'):
        run('x', LOCKED / f'{name}.rar', '-p:password', f'-o:{d / name}', ok=1)
        got = files(d / name)
        for n in 'abc':
            assert got[f'{n}.txt'] == f'This is from {n}.txt'.encode(), (name, n)
        assert 'd.txt' not in got, name
        run('x', LOCKED / f'{name}.rar', 'a.txt', f'-o:{d / (name + "_a")}')
        assert list(files(d / (name + '_a'))) == ['a.txt'], name


@test
def locked_rar_solid4(d):
    """made by WinRAR"""
    run('x', LOCKED / 'rar4_solid_encrypted.rar', '-p:password', f'-o:{d / "out"}')
    got = files(d / 'out')
    assert got and all(v == f'This is from {k}'.encode() for k, v in got.items())


IMAGES = ROOT / 'tests' / 'data' / 'images'


def image(d, name):
    """the bigger ones are packed"""
    (d / name).write_bytes(lzma.decompress((IMAGES / (name + '.xz')).read_bytes()))
    return d / name


# what vhd and wim samples were made of
IMAGE_FILES = {'MainForm.pas': 'a203a07a87fb05ee8b5d82dd953aaf14', '글.txt': 'b1946ac92492d2347c6235b4d2611184',
    '폴더/lumizipmenu.dll': '45c47cb3d21056144e76b33888f90528', '폴더/같은.txt': 'b1946ac92492d2347c6235b4d2611184',
    'empty': 'd41d8cd98f00b204e9800998ecf8427e'}


def sums(folder):
    return {k: hashlib.md5(v).hexdigest() for k, v in files(folder).items()}


@test
def wim(d):
    """Windows images in every way of packing; lzms is a solid one (.esd)"""
    for kind in ('none', 'xpress', 'lzx', 'lzms'):
        a = d / f'{kind}.wim'
        shutil.copy(IMAGES / a.name, a)
        run('t', a)
        run('x', a, f'-o:{d / kind}')
        assert sums(d / kind) == IMAGE_FILES, kind
        run('x', a, '폴더/같은.txt', f'-o:{d / (kind + "1")}')
        assert list(files(d / (kind + '1'))) == ['폴더/같은.txt']
        # a byte in what is packed: the checksum or the unpacker sees it
        data = bytearray(a.read_bytes())
        data[len(data) // 3] ^= 0x55
        (d / 'bad.wim').write_bytes(data)
        run('t', d / 'bad.wim', ok=1)


@test
def vhd_partitions(d):
    """NTFS with packed files of both kinds, FAT32, exFAT and FAT in one disk"""
    # links are not unpacked, and it says so
    run('x', image(d, 'mbr.vhd'), f'-o:{d / "o"}', ok=1)
    got = sums(d / 'o')
    parts = ('1 ntfs', '2 FAT32', '3 exfat', '4 FAT')
    assert {k.split('/')[0] for k in got} == set(parts), {k.split('/')[0] for k in got}
    for part in parts:
        for k, v in IMAGE_FILES.items():
            assert got[f'{part}/{k}'] == v, (part, k)
    # compact /exe
    assert got['1 ntfs/폴더/xpress.dll'] == IMAGE_FILES['폴더/lumizipmenu.dll']
    assert (d / 'o' / '1 ntfs' / 'sparse.bin').read_bytes() == bytes(3000000) + b'A'
    assert (d / 'o' / '1 ntfs' / '많은 파일' / 'file with a long name 400.txt').read_bytes() == b'number 400\r\n'
    assert len(got) == 407 + 15


@test
def vhdx_ntfs(d):
    """one partition: its files are at the top"""
    a = image(d, 'gpt.vhdx')
    run('x', a, *IMAGE_FILES, f'-o:{d / "o"}')
    assert sums(d / 'o') == IMAGE_FILES


@test
def dmg_hfs(d):
    """every way DMG and macOS pack; hard links, links, and folders that need more than one node"""
    text = (ROOT / 'src' / 'MainForm.pas').read_bytes()[:90000]
    mix = text + random.Random(1).randbytes(40000) + bytes(100000) + text[::-1]
    want = {'읽어보기.txt': b'hello\n', '폴더/본문.pas': text, '폴더/아래/섞임.bin': mix, '빈 파일': b'', 'link/real.txt': b'real' * 2000}
    want.update({f'many/file {i:03}.txt': b'%d' % i for i in range(300)})
    packed = {f'packed/{k}.bin': (k, text[:1500] if k in (3, 7, 11) else mix) for k in (3, 4, 7, 8, 11, 12)}
    disk = disk_images.hfs({**want, **packed}, links=[('link/second.txt', 'link/real.txt')], symlinks=[('link/sym', 'real.txt')])
    want.update({k: v for k, (_, v) in packed.items()})
    want['link/second.txt'] = want['link/real.txt']
    samples = {f'{how}.dmg': disk_images.dmg(disk, how) for how in disk_images.DMG}
    samples['a.img'], samples['a.vhd'] = disk, disk_images.vhd(disk)
    for name, data in samples.items():
        (d / name).write_bytes(data)
        run('x', d / name, f'-o:{d / (name + ".out")}', ok=1)
        got = files(d / (name + '.out'))
        assert got == want, (name, [k for k in want if got.get(k) != want[k]][:5])
    assert abs((d / 'a.img.out' / '읽어보기.txt').stat().st_mtime - 1706659200) < 2
    # an unknown one is a file
    (d / 'apfs.dmg').write_bytes(disk_images.dmg(bytes(32) + b'NXSB' + bytes(65536 - 36), 'zlib'))
    run('x', d / 'apfs.dmg', f'-o:{d / "apfs"}', ok=None)
    assert files(d / 'apfs') == {'APFS.img': bytes(32) + b'NXSB' + bytes(65536 - 36)}


def make_cab(d, name, members, *settings):
    """by Windows' makecab. members: {name in the cabinet: data}"""
    s = d / 'cab-src'
    s.mkdir(exist_ok=True)
    lines = ['.OPTION EXPLICIT', f'.Set CabinetNameTemplate={name}', f'.Set DiskDirectoryTemplate="{d}"', '.Set Cabinet=on',
        '.Set Compress=on', '.Set CompressionType=LZX', '.Set CompressionMemory=21', '.Set RptFileName=nul', '.Set InfFileName=nul',
        *settings]
    for i, (k, v) in enumerate(members.items()):
        (s / f'{i}').write_bytes(v)
        lines.append(f'"{s / str(i)}" "{k}"')
    (d / 'a.ddf').write_text('\n'.join(lines), 'mbcs')
    subprocess.run(['makecab', '/F', d / 'a.ddf'], check=True, capture_output=True, cwd=d)
    return d / name


@test
def cabinets(d):
    text = (ROOT / 'src' / 'MainForm.pas').read_bytes()
    noise = random.Random(2)
    want = {'글.txt': b'one' * 100, '폴더\\본문.pas': text, 'big.bin': noise.randbytes(300000), 'tail.txt': b'end'}
    a = make_cab(d, 'one.cab', want)
    run('t', a)
    run('x', a, f'-o:{d / "o"}')
    want = {k.replace('\\', '/'): v for k, v in want.items()}
    assert files(d / 'o') == want
    run('x', a, 'tail.txt', f'-o:{d / "p"}')
    assert files(d / 'p') == {'tail.txt': b'end'}
    # a file that goes on in the next cabinet
    make_cab(d, 'set*.cab', {k.replace('/', '\\'): v for k, v in want.items()}, '.Set MaxDiskSize=204800')
    run('x', d / 'set1.cab', 'big.bin', f'-o:{d / "s"}')
    assert files(d / 's') == {'big.bin': want['big.bin']}
    (d / 'set2.cab').unlink()
    run('x', d / 'set1.cab', 'big.bin', f'-o:{d / "s2"}', ok=1)


def make_msi(path, cab, rows, inside=True):
    """rows: (key, file name, size, folder)"""
    msi = ctypes.WinDLL('msi')
    db, view, rec = ctypes.c_uint(), ctypes.c_uint(), ctypes.c_uint()
    assert msi.MsiOpenDatabaseW(str(path), ctypes.c_wchar_p(3), ctypes.byref(db)) == 0

    def do(sql, record=0):
        assert msi.MsiDatabaseOpenViewW(db, sql, ctypes.byref(view)) == 0, sql
        assert msi.MsiViewExecute(view, record) == 0, sql
        msi.MsiCloseHandle(view)
    do('CREATE TABLE `Directory` (`Directory` CHAR(72) NOT NULL, `Directory_Parent` CHAR(72), `DefaultDir` CHAR(255) NOT NULL LOCALIZABLE PRIMARY KEY `Directory`)')
    do('CREATE TABLE `Component` (`Component` CHAR(72) NOT NULL, `Directory_` CHAR(72) NOT NULL PRIMARY KEY `Component`)')
    do('CREATE TABLE `File` (`File` CHAR(72) NOT NULL, `Component_` CHAR(72) NOT NULL, `FileName` CHAR(255) NOT NULL LOCALIZABLE, '
        '`FileSize` LONG NOT NULL, `Attributes` SHORT, `Sequence` SHORT NOT NULL PRIMARY KEY `File`)')
    do('CREATE TABLE `Media` (`DiskId` SHORT NOT NULL, `LastSequence` SHORT NOT NULL, `Cabinet` CHAR(255) PRIMARY KEY `DiskId`)')
    for row in (('TARGETDIR', '', 'SourceDir'), ('ProgramFiles64Folder', 'TARGETDIR', '.'), ('APP', 'ProgramFiles64Folder', 'APP~1|My App'),
        ('SUB', 'APP', 'sub:elsewhere'), ('SAME', 'SUB', '.')):
        do("INSERT INTO `Directory` (`Directory`, `Directory_Parent`, `DefaultDir`) VALUES ('%s', '%s', '%s')" % row)
    for i, (key, name, size, folder) in enumerate(rows, 1):
        do(f"INSERT INTO `Component` (`Component`, `Directory_`) VALUES ('c{i}', '{folder}')")
        do(f"INSERT INTO `File` (`File`, `Component_`, `FileName`, `FileSize`, `Attributes`, `Sequence`) VALUES ('{key}', 'c{i}', '{name}', {size}, 0, {i})")
    do(f"INSERT INTO `Media` (`DiskId`, `LastSequence`, `Cabinet`) VALUES (1, {len(rows)}, '{'#' if inside else ''}{cab.name}')")
    if inside:
        rec = msi.MsiCreateRecord(1)
        assert msi.MsiRecordSetStreamW(rec, 1, str(cab)) == 0
        do(f"INSERT INTO `_Streams` (`Name`, `Data`) VALUES ('{cab.name}', ?)", rec)
        msi.MsiCloseHandle(rec)
    assert msi.MsiDatabaseCommit(db) == 0
    msi.MsiCloseHandle(db)


@test
def msi_names(d):
    """the folders and names it installs, not those in its cabinet"""
    text = (ROOT / 'src' / 'MainForm.pas').read_bytes()
    cab = make_cab(d, 'files.cab', {'f1': text, 'f2': b'two', 'f3': b'three', 'f4': b'four'})
    rows = [('f1', 'MAIN~1.PAS|Main Form.pas', len(text), 'APP'), ('f2', 'a.txt', 3, 'SUB'), ('f3', 'b.txt', 5, 'SAME'), ('f4', 'b.txt', 4, 'SUB')]
    want = {'ProgramFiles64/My App/Main Form.pas': text, 'ProgramFiles64/My App/sub/a.txt': b'two', 'ProgramFiles64/My App/sub/b.txt': b'three',
        'ProgramFiles64/My App/sub/f4 b.txt': b'four'}
    for inside in (True, False):
        a = d / f'{inside}.msi'
        make_msi(a, cab, rows, inside)
        run('x', a, f'-o:{d / str(inside)}')
        assert files(d / str(inside)) == want, list(files(d / str(inside)))
    cab.unlink()
    run('x', d / 'False.msi', f'-o:{d / "gone"}', ok=1)


@test
def damaged_images(d):
    """nothing crashes or goes on for ever, whatever is in the file"""
    noise = random.Random(5)
    small = disk_images.hfs({f'{i}.txt': b'x' * i for i in range(40)} | {'p.bin': (8, b'abc' * 40000)})
    samples = {'a.img': small, 'a.vhd': disk_images.vhd(small)} | {f'{k}.dmg': disk_images.dmg(small, k) for k in ('lzfse', 'lzma')}
    samples |= {f'{k}.wim': (IMAGES / f'{k}.wim').read_bytes() for k in ('xpress', 'lzx', 'lzms')}

    def one(job):
        i, name, data = job
        a = d / str(i) / name
        a.parent.mkdir()
        a.write_bytes(data)
        r = subprocess.run([str(EXE), 't', str(a), '-y'], capture_output=True, timeout=40)
        assert r.returncode in (0, 1), (i, name, r.returncode)
    jobs = []
    for name, data in samples.items():
        for turn in range(8):
            bad = bytearray(data)
            if turn == 0:
                bad = bad[:len(bad) * 2 // 3]
            else:
                # the head, the end or anywhere: there the structures are
                for _ in range(turn * 2):
                    place = noise.choice((noise.randrange(min(4096, len(bad))), len(bad) - 1 - noise.randrange(min(4096, len(bad))), noise.randrange(len(bad))))
                    bad[place] = noise.choice((0, 255, noise.randrange(256)))
            jobs.append((len(jobs), name, bytes(bad)))
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        list(pool.map(one, jobs))


@test
def many_chosen(d):
    """a thousand chosen files among many: once through the list, not once for each"""
    with zipfile.ZipFile(d / 'a.zip', 'w') as z:
        for i in range(60000):
            z.writestr(f'd{i // 100:03}/f{i % 100:02}.txt', b'')
    chosen = [f'D{i // 100:03}/f{i % 100:02}.txt' for i in range(0, 60000, 60)]
    start = time.time()
    run('x', d / 'a.zip', *chosen, 'd599', f'-o:{d / "o"}')
    assert time.time() - start < 8, time.time() - start
    assert len(files(d / 'o')) == 1000 + 100 - sum(c.startswith('D599') for c in chosen)


@test
def recovery_file(d):
    """made as the specification says, and every kind of damage within its limits undone"""
    rnd = random.Random(11)
    s = d / '자료'
    s.mkdir()
    (s / 'a.bin').write_bytes(rnd.randbytes(1_500_001))
    a = d / '한글 이름.zip'
    run('c', a, s, '-rr:10')
    whole = a.read_bytes()
    r = d / '한글 이름.zip.par2'
    slices, spare = par2.check(r.read_bytes(), {a.name: whole})
    assert spare == -(-slices // 10)

    def repaired(damaged, ok=0, parity=None):
        b = d / 'b.zip'
        b.write_bytes(damaged)
        (d / 'b.zip.par2').write_bytes(parity or r.read_bytes())
        (d / 'c.zip').unlink(missing_ok=True)
        run('rp', b, d / 'c.zip', ok=ok)
        assert not list(d.glob('*.tmp'))
        return (d / 'c.zip').read_bytes() if (d / 'c.zip').exists() else None

    assert repaired(whole) is None
    n = len(whole)
    hole = bytearray(whole)
    hole[500_000:500_000 + 4096 * (spare - 1)] = bytes(4096 * (spare - 1))
    assert repaired(hole) == whole
    spots = bytearray(whole)
    for i in rnd.sample(range(slices), spare):
        spots[min(i * 4096 + rnd.randrange(4096), n - 1)] ^= 0x55
    assert repaired(spots) == whole
    assert repaired(whole[:n - 100_000]) == whole
    assert repaired(whole[100_000:]) == whole
    assert repaired(whole[:700_001] + whole[700_100:]) == whole
    assert repaired(whole[:700_001] + b'more' * 9 + whole[700_001:]) == whole
    assert repaired(whole + b'tail') == whole
    assert repaired(b'junk' + whole) == whole
    # the recovery file is damaged too: in its description at the start, and in one of its slices
    parity = bytearray(r.read_bytes())
    parity[100:3000] = bytes(2900)
    parity[len(parity) // 2] ^= 1
    few = bytearray(whole)
    few[300_000:300_000 + 4096 * (spare // 2)] = bytes(4096 * (spare // 2))
    assert repaired(few, parity=bytes(parity)) == whole
    # too much of it: the ZIP's own way is tried, which finds nothing in one broken file
    hole[500_000:500_000 + 4096 * (spare + 2)] = bytes(4096 * (spare + 2))
    repaired(hole, ok=1)
    for junk in (b'PAR2\0PKT' * 50, rnd.randbytes(5000), bytes(r.read_bytes()[:900])):
        (d / 'x.7z').write_bytes(hole)
        (d / 'x.7z.par2').write_bytes(junk)
        run('rp', d / 'x.7z', d / 'y.7z', ok=1)
        assert not (d / 'y.7z').exists()


@test
def recovery_parts(d):
    """split archives: one for all parts, also when a part is gone"""
    rnd = random.Random(12)
    (d / 'a.bin').write_bytes(rnd.randbytes(1_000_000))
    for kind in ('7z', 'zip'):
        run('c', d / f'a.{kind}', d / 'a.bin', '-v:200k', '-rr:30')
        parts = {p.name: p.read_bytes() for p in d.iterdir() if p.name.startswith(('a.7z.0', 'a.z')) and p.suffix != '.par2'}
        assert len(parts) == 5, sorted(parts)
        assert par2.check((d / f'a.{kind}.par2').read_bytes(), parts)[1] > 50
        lost = sorted(parts)[1]
        (d / lost).unlink()
        run('rp', d / f'a.{kind}.par2', d / f'back.{kind}')
        assert files(d / 'back') == parts
        shutil.rmtree(d / 'back')
        for name in parts:
            (d / name).unlink(missing_ok=True)


@test
def recovery_follows(d):
    """a changed archive gets a new one, as large as the last; every format can have one"""
    s = source(d)
    a = d / 'a.zip'
    run('c', a, s)
    run('rc', a, '-rr:50')
    slices, spare = par2.check((d / 'a.zip.par2').read_bytes(), {'a.zip': a.read_bytes()})
    (d / 'new.bin').write_bytes(random.Random(1).randbytes(400_000))
    run('a', a, d / 'new.bin')
    slices, spare = par2.check((d / 'a.zip.par2').read_bytes(), {'a.zip': a.read_bytes()})
    assert slices > 90 and spare >= slices // 2
    (d / 'new.bin').write_bytes(b'other')
    run('u', a, d / 'new.bin')
    par2.check((d / 'a.zip.par2').read_bytes(), {'a.zip': a.read_bytes()})
    run('c', a, d / 'new.bin')
    par2.check((d / 'a.zip.par2').read_bytes(), {'a.zip': a.read_bytes()})
    for kind in ('7z', 'tar', 'tgz', 'iso', 'exe'):
        run('c', d / f'k.{kind}', s, '-rr:5')
        par2.check((d / f'k.{kind}.par2').read_bytes(), {f'k.{kind}': (d / f'k.{kind}').read_bytes()})
    run('c', d / 'n.zip', s, '-rr:0', ok=1)
    run('c', d / 'n.zip', s)
    assert not (d / 'n.zip.par2').exists()


@test
def duplicates(d):
    """only real ones: not files that differ in the middle, are empty, or are the same file under two names"""
    rnd = random.Random(13)
    big = rnd.randbytes(300_000)
    near = bytearray(big)
    near[150_000] ^= 1
    s = d / '사진'
    (s / 'a' / '깊은').mkdir(parents=True)
    (s / 'b').mkdir()
    for name, data in {'a/1.jpg': big, 'b/1 복사.jpg': big, 'a/깊은/x.dat': big, 'b/near.jpg': bytes(near),
                       'a/s.txt': b'small', 'b/s.txt': b'small', 'b/t.txt': b'smalk', 'a/e1': b'', 'b/e2': b'',
                       'b/link target.bin': rnd.randbytes(70_000)}.items():
        (s / name).write_bytes(data)
    os.link(s / 'b' / 'link target.bin', s / 'a' / 'link.bin')
    _winapi.CreateJunction(str(s / 'b'), str(s / 'a' / 'junction'))

    def found(*args, ok=0):
        groups = run('dup', *args, ok=ok).replace('\r\n', '\n').split('\n\n')
        return [sorted(Path(line[15:]).relative_to(s).as_posix() for line in g.splitlines()) for g in groups if g.strip()]

    both = [['a/1.jpg', 'a/깊은/x.dat', 'b/1 복사.jpg'], ['a/s.txt', 'b/s.txt']]
    assert found(s) == both, found(s)
    # a folder that is given twice, or is in another one
    assert found(s, s / 'b', str(s) + '\\') == both
    assert found(s / 'a', s / 'b') == both
    assert found(s, '-min:1k') == both[:1]
    assert found(s / 'b') == []
    assert found(d / 'none', ok=1) == []
    os.unlink(s / 'a' / 'junction')
    long = s / ('길' * 100) / ('이' * 100) / ('름' * 60)
    os.makedirs('\\\\?\\' + str(long))
    Path('\\\\?\\' + str(long / 'far.jpg')).write_bytes(big)
    assert len(found(s)[0]) == 4
    shutil.rmtree('\\\\?\\' + str(s / ('길' * 100)))


@test
def secrets(d):
    """keys, tokens, passwords and numbers that are real ones; not what only looks like them, and not what is left out"""
    s = d / '보낼 것'
    (s / 'src' / '.git').mkdir(parents=True)
    key = '-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk\n-----END OPENSSH PRIVATE KEY-----\n'
    token = 'ghp_' + 'a1B2' * 9
    texts = {
        'src/deploy.sh': f'#!/bin/sh\n\nexport GH={token}\naws configure set aws_access_key_id AKIAIOSFODNN7EXAMPLE\n',
        'src/config.py': 'DEBUG = True\ndb_password = "s3cr3t-w0rd!"\nAPI_KEY: \'zx81-ql-c64-amiga\'\n',
        'src/key.pem': key,
        'src/고객.csv': '이름,주민번호,카드\n홍길동,900101-1234568,4539-1488-0343-6467\n김철수,900101-1234568,4539 1488 0343 6467\n',
        'src/.env': 'PORT=8080\n',
        'src/id_ed25519': key,
        'src/.git/config': f'[remote]\n\turl = https://x:{token}@github.com/a/b\n',
        # what only looks like it
        'src/.env.example': 'DB_PASSWORD=\n',
        'src/cert.pem': '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n',
        'src/form.py': 'password = "password1234"\npassword_label = "암호를 입력하세요"\ntoken = os.environ["GH_TOKEN_1"]\n'
                       'secret = "${VAULT_SECRET_1}"\nkey = "ghp_short"\nid = AKIAIOSFODNN7EXAMPLEX\n',
        'src/numbers.txt': '901301-1234568\n900101-1234567\n4539-1488-0343-6468\n1234567890123456\n20261225-1234567\n',
    }
    for name, text in texts.items():
        (s / name).write_bytes(text.encode('utf-8'))
    (s / 'src' / 'wide.txt').write_bytes(f'token: {token}\n'.encode('utf-16'))
    (s / 'src' / 'data.bin').write_bytes(b'\0\1\2' + token.encode() + b'\0')
    (s / 'src' / 'store.pfx').write_bytes(b'\x30\x82')

    def found(*args, ok=1):
        lines = [line.split('\t') for line in run('scan', *args, ok=ok, env=options(d, {'Language': 'ko'})).splitlines()]
        return sorted((Path(path).relative_to(s).as_posix(), int(line), what) for line, what, path in lines)

    everything = [
        ('src/.env', 0, '환경 변수 파일(.env)'),
        ('src/.git/config', 2, 'GitHub 토큰'),
        ('src/config.py', 2, '코드에 적힌 암호'),
        ('src/deploy.sh', 3, 'GitHub 토큰'),
        ('src/deploy.sh', 4, 'AWS 액세스 키'),
        ('src/id_ed25519', 0, 'SSH 개인 키'),
        ('src/id_ed25519', 1, '개인 키'),
        ('src/key.pem', 1, '개인 키'),
        ('src/store.pfx', 0, '인증서와 개인 키'),
        ('src/wide.txt', 1, 'GitHub 토큰'),
        ('src/고객.csv', 2, '주민등록번호'),
        ('src/고객.csv', 2, '카드 번호'),
    ]
    assert found(s) == everything, found(s)
    assert found(s, '-nogit') == [f for f in everything if '.git/' not in f[0]]
    assert found(s, '-ex:*.sh;.env;id_*', '-nogit') == [f for f in everything if f[0].rsplit('/', 1)[1] in
                                                       ('config.py', 'key.pem', 'store.pfx', 'wide.txt', '고객.csv')]
    assert found(s / 'src' / 'form.py', s / 'src' / 'numbers.txt', s / 'src' / 'cert.pem', ok=0) == []
    assert 'GitHub token' in run('scan', s / 'src' / 'deploy.sh', ok=1, env=options(d, {'Language': 'en'}))
    assert found(d / 'none', ok=1) == []


@test
def dropped_formats(d):
    """old formats are refused cleanly; packages that are built on two of them still open"""
    box = io.BytesIO()
    with tarfile.open(fileobj=box, mode='w') as t:
        info = tarfile.TarInfo('usr/a.txt')
        info.size = 5
        t.addfile(info, io.BytesIO(b'hello'))
    tar = box.getvalue()
    body = b'WARC-Type: resource\r\nWARC-Target-URI: http://a/b.txt\r\nWARC-Date: 2020-01-01T00:00:00Z\r\nContent-Length: 2\r\n'
    for name, data in {'a.tlz': lzma.compress(tar, lzma.FORMAT_ALONE), 'b.lzma': lzma.compress(b'x' * 99, lzma.FORMAT_ALONE),
                       'c.warc': b'WARC/1.0\r\n' + body + b'\r\nhi\r\n\r\n',
                       'd.lzh': b'\x20\0-lh0-\x02\0\0\0\x02\0\0\0\0\0\0\0\x20\0\x05a.txt\0\0hi\0'}.items():
        (d / name).write_bytes(data)
        run('x', d / name, f'-o:{d / "none"}', ok=1)
        assert not (d / 'none').exists() or not files(d / 'none'), name

    def member(name, data):
        return f'{name:<16}{0:<12}{0:<6}{0:<6}{"100644":<8}{len(data):<10}`\n'.encode() + data + b'\n' * (len(data) % 2)

    (d / 'p.deb').write_bytes(b'!<arch>\n' + member('debian-binary', b'2.0\n') + member('data.tar.gz', gzip.compress(tar)))
    run('x', d / 'p.deb', f'-o:{d / "deb"}')
    assert files(d / 'deb')['data.tar.gz'] == gzip.compress(tar) or len(files(d / 'deb')) == 2
    # the lead, an empty signature and header, and a cpio
    pad = lambda b: b + bytes(-len(b) % 4)
    entry = lambda name, data, mode: pad(b'070701' + b''.join(b'%08x' % v for v in (1, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(name) + 1, 0)) + name + b'\0') + pad(data)
    cpio = entry(b'./usr/a.txt', b'hello', 0o100644) + entry(b'TRAILER!!!', b'', 0)
    header = b'\x8e\xad\xe8\1' + bytes(4) + bytes(8)
    (d / 'p.rpm').write_bytes(b'\xed\xab\xee\xdb\3\0' + bytes(90) + header + header + gzip.compress(cpio))
    run('x', d / 'p.rpm', f'-o:{d / "rpm"}')
    assert list(files(d / 'rpm').values()) == [b'hello'], files(d / 'rpm')


@test
def locked_region_zip(d):
    """the same for a ZIP, at every size it reads in another way; -del and -u keep what could not be read"""
    s = d / '자료'
    s.mkdir()
    sizes = {'small.bin': 5000, 'middle.bin': 900_000, 'two.bin': 1_900_000}
    for name, size in sizes.items():
        (s / name).write_bytes(random.randbytes(size))
    (s / 'good.txt').write_bytes(b'good')
    run('c', d / 'old.zip', s)
    before = files(s)
    (s / 'middle.bin').write_bytes(random.randbytes(900_001))
    opened = [open(s / name, 'r+b') for name in sizes]
    try:
        for f, size in zip(opened, sizes.values()):
            f.seek(size // 2)
            msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 1000)
        for more in ([], ['-fmt:zstdzip'], ['-p:pw'], ['-del']):
            run('c', d / 'a.zip', s, *more, ok=1)
            if not more or more == ['-del']:
                assert [n for n in names(d / 'a.zip') if not n.endswith('/')] == ['자료/good.txt'], more
        run('u', d / 'old.zip', s, ok=1)
        with zipfile.ZipFile(d / 'old.zip') as z:
            assert z.read('자료/middle.bin') == before['middle.bin']
    finally:
        for f in opened:
            f.close()
    assert set(sizes) <= set(files(s))


@test
def password_small_files(d):
    """every file gets the password that was given, however many are packed side by side"""
    s = d / 's'
    s.mkdir()
    for i in range(300):
        (s / f'{i}.bin').write_bytes(random.randbytes(3000))
    for kind in ('zip', 'zstdzip'):
        run('c', d / f'{kind}.zip', s, f'-fmt:{kind}', '-p:비밀 pw')
        run('t', d / f'{kind}.zip', '-p:비밀 pw')
    if SEVEN.exists():
        other(SEVEN, 't', '-p비밀 pw', d / 'zip.zip')


@test
def sync_mail_names(d):
    """programs under their mail names are not taken for deleted ones"""
    s = d / 's'
    s.mkdir()
    for name in ('a.exe', 'b.js', 'c.txt'):
        (s / name).write_bytes(name.encode())
    a = d / 'a.zip'
    run('u', a, s, '-mail', '-sync')
    want = names(a)
    assert 's/a.ex_' in want
    for _ in range(2):
        run('u', a, s, '-mail', '-sync')
        assert names(a) == want, names(a)
    (s / 'a.exe').unlink()
    run('u', a, s, '-mail', '-sync')
    assert names(a) == [n for n in want if n != 's/a.ex_'], names(a)


@test
def update_taken_apart(d):
    """names from macOS (NFD) in the archive, put together on the disk, and the other way round"""
    nfd = lambda t: unicodedata.normalize('NFD', t)
    for inside, outside in ((nfd, str), (str, nfd)):
        a = d / 'a.zip'
        s = d / 'x' / outside('자료')
        s.mkdir(parents=True)
        with zipfile.ZipFile(a, 'w') as z:
            z.writestr(inside('자료/하나.txt'), b'old')
            z.writestr(inside('자료/둘.txt'), b'two')
        (s / outside('하나.txt')).write_bytes(b'newer')
        (s / outside('둘.txt')).write_bytes(b'two')
        run('u', a, s, '-sync')
        with zipfile.ZipFile(a) as z:
            got = {unicodedata.normalize('NFC', i.filename): z.read(i) for i in z.infolist() if not i.is_dir()}
            assert len([i for i in z.infolist() if not i.is_dir()]) == 2, z.namelist()
        assert got == {'자료/하나.txt': b'newer', '자료/둘.txt': b'two'}, got
        shutil.rmtree(d / 'x')


@test
def unix_modes_stay(d):
    """a change keeps what Unix wrote of the other items: modes, and what is a link"""
    a = d / 'a.zip'
    modes = {'run.sh': 0o100755, 'link': 0o120777, 'secret': 0o100600}
    with zipfile.ZipFile(a, 'w') as z:
        for name, mode in modes.items():
            i = zipfile.ZipInfo(name)
            i.create_system, i.external_attr = 3, mode << 16
            z.writestr(i, b'run.sh')
    (d / 'new.txt').write_text('x')
    run('a', a, d / 'new.txt')
    run('d', a, 'new.txt')
    with zipfile.ZipFile(a) as z:
        assert {i.filename: i.external_attr >> 16 for i in z.infolist()} == modes
        assert all(i.create_system == 3 for i in z.infolist())


@test
def damaged_directory(d):
    """a directory that is damaged after more than 65,535 items is not taken for a whole one"""
    a = d / 'a.zip'
    with zipfile.ZipFile(a, 'w') as z:
        for i in range(70_000):
            z.writestr(f'{i}', b'')
    b = bytearray(a.read_bytes())
    start = b.find(b'PK\1\2')
    at = start
    for _ in range(5_000):
        at = b.find(b'PK\1\2', at + 1)
    b[at] ^= 0xff
    a.write_bytes(b)
    run('d', a, '1', ok=1)
    assert a.read_bytes() == bytes(b)


def seven(header, body=b''):
    """a .7z with this header, its checksums right"""
    crc = zlib.crc32
    start = struct.pack('<QQI', len(body), len(header), crc(header))
    return b"7z\xbc\xaf'\x1c\0\4" + struct.pack('<I', crc(start)) + start + body + header


@test
def crafted_seven_zip(d):
    """headers that are wrong though their checksums are right: an error, no crash and no endless loop"""
    # a packed header whose contents are itself
    loop = bytes([0x17, 6, 0, 1, 9, 0, 0, 7, 0x0b, 1, 0, 1, 1, 0, 0x0c, 0, 0, 0])
    size = len(loop)
    loop = loop.replace(b'\t\0', bytes([9, size])).replace(b'\x0c\0', bytes([0x0c, size]))
    (d / 'loop.7z').write_bytes(seven(loop))
    run('t', d / 'loop.7z', ok=1)

    s = source(d)
    noise = random.Random(8)
    samples = []
    for i, more in enumerate(([], ['-p:pw'])):
        run('c', d / f'{i}.7z', s, *more)
        samples.append(((d / f'{i}.7z').read_bytes(), more))

    def one(job):
        n, data, more = job
        f = d / f'c{n}.7z'
        f.write_bytes(data)
        r = subprocess.run([str(EXE), 't', str(f), *more, '-y'], capture_output=True, timeout=40)
        assert r.returncode in (0, 1, 2), (n, r.returncode)
    jobs = []
    for data, more in samples:
        place, length = struct.unpack_from('<QQ', data, 12)
        body, header = data[32:32 + place], data[32 + place:32 + place + length]
        for turn in range(60):
            bad = bytearray(header)
            for _ in range(1 + turn % 3):
                bad[noise.randrange(len(bad))] = noise.choice((0, 1, 2, 0x7f, 0x80, 0xff, noise.randrange(256)))
            jobs.append((len(jobs), seven(bytes(bad), body), more))
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        list(pool.map(one, jobs))


@test
def recovery_unreadable(d):
    """a place the disk does not give is repaired like a wrong one"""
    a = d / 'a.zip'
    (d / 'a.bin').write_bytes(random.Random(3).randbytes(1_000_000))
    run('c', a, d / 'a.bin', '-rr:10')
    whole = a.read_bytes()
    with open(a, 'rb') as f:
        f.seek(500_000)
        msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 5000)
        run('rp', a, d / 'b.zip')
    assert (d / 'b.zip').read_bytes() == whole


@test
def recovery_crafted(d):
    """one file listed very many times"""
    def packet(kind, body):
        rest = b's' * 16 + kind + body
        return b'PAR2\0PKT' + struct.pack('<Q', 32 + len(rest)) + hashlib.md5(rest).digest() + rest
    size = 40_000
    entry = b'i' * 16
    bad = packet(b'PAR 2.0\0Main\0\0\0\0', struct.pack('<QI', 4, 65536) + entry * 65536)
    bad += packet(b'PAR 2.0\0FileDesc', entry + bytes(32) + struct.pack('<Q', size * 4) + b'a.zip\0\0\0')
    bad += packet(b'PAR 2.0\0IFSC\0\0\0\0', entry + bytes(20) * size)
    (d / 'a.zip').write_bytes(b'x' * 1000)
    (d / 'a.zip.par2').write_bytes(bad)
    start = time.time()
    run('rp', d / 'a.zip.par2', d / 'b.zip', ok=1)
    assert time.time() - start < 10


@test
def split_replaced_whole(d):
    """when one part cannot be replaced, all the old ones stay"""
    f = d / 'a.bin'
    f.write_bytes(random.randbytes(900_000))
    for kind, held in (('7z', 'a.7z.003'), ('zip', 'a.z03')):
        run('c', d / f'a.{kind}', f, '-v:200k')
        parts = lambda: {p.name: p.read_bytes() for p in d.iterdir() if p.name != 'a.bin'}
        old = parts()
        unlock = lock(d / held)
        f.write_bytes(random.randbytes(950_000))
        try:
            run('c', d / f'a.{kind}', f, '-v:200k', ok=1)
        finally:
            unlock()
        assert parts() == old, sorted(parts())
        run('c', d / f'a.{kind}', f, '-v:200k')
        assert len(parts()) == len(old) and parts() != old
        for name in parts():
            (d / name).unlink()


@test
def cabinet_damaged_folder(d):
    """a damaged piece of a cabinet does not hide what is packed apart from it"""
    noise = random.Random(4)
    members = {f'{i}.bin': noise.randbytes(100_000) for i in range(4)}
    a = make_cab(d, 'a.cab', members, '.Set FolderSizeThreshold=1', '.Set FolderFileCountThreshold=1')
    b = bytearray(a.read_bytes())
    at = b.find(members['1.bin'][5000:5020])
    assert at > 0
    b[at:at + 20] = bytes(20)
    a.write_bytes(b)
    run('x', a, f'-o:{d / "o"}', ok=1)
    assert files(d / 'o') == {k: v for k, v in members.items() if k != '1.bin'}, sorted(files(d / 'o'))


@test
def same_names(d):
    """one name very many times: each gets a number, and it takes no longer for the last"""
    with warnings.catch_warnings():
        warnings.simplefilter('ignore')
        with zipfile.ZipFile(d / 'a.zip', 'w') as z:
            for i in range(6000):
                z.writestr('a.txt', str(i))
    start = time.time()
    run('x', d / 'a.zip', f'-o:{d / "o"}')
    assert time.time() - start < 20, time.time() - start
    assert sorted(int(v) for v in files(d / 'o').values()) == list(range(6000))


@test
def settings_together(d):
    """programs that save at the same time keep what the others saved"""
    env = {**os.environ, 'LUMI_APP_ROOT': str(d / 'root')}
    for i in range(12):
        (d / f'{i}').mkdir()
        (d / f'{i}' / 'a.txt').write_text(str(i))
    with concurrent.futures.ThreadPoolExecutor(12) as pool:
        list(pool.map(lambda i: run('s', d / f'{i}', f'-o:{d / "to"}', env=env), range(12)))
    saved = next((d / 'root').rglob('settings.json')).read_text('utf-8')
    assert all(f'{i}.zip' in saved for i in range(12)), saved


@test
def fat_in_circles(d):
    """a FAT volume with a folder that contains itself and a file whose clusters go round: the rest comes out"""
    def entry(name, attributes, cluster, size=0):
        return name.ljust(11).encode() + bytes([attributes]) + bytes(14) + struct.pack('<HI', cluster, size)
    boot = bytearray(512)
    boot[:3] = b'\xeb\x3c\x90'
    struct.pack_into('<HBHBHHBH', boot, 11, 512, 1, 1, 1, 512, 5000, 0xF8, 20)
    boot[510:] = b'\x55\xaa'
    table = struct.pack('<6H', 0xFFF8, 0xFFFF, 0xFFFF, 0xFFFF, 5, 4).ljust(20 * 512, b'\0')
    root = entry('B       TXT', 32, 4, 9_000_000) + entry('D', 16, 3) + entry('A       TXT', 32, 2, 5)
    folder = entry('E', 16, 3) + entry('F', 16, 3) + entry('C       TXT', 32, 2, 5)
    disk = bytes(boot) + table + root.ljust(512 * 32, b'\0') + b'hello'.ljust(512, b'\0') + folder.ljust(512, b'\0')
    (d / 'a.img').write_bytes(disk.ljust(5000 * 512, b'\0'))
    start = time.time()
    run('x', d / 'a.img', f'-o:{d / "o"}', ok=1)
    assert time.time() - start < 5
    assert files(d / 'o') == {'A.TXT': b'hello', 'D/C.TXT': b'hello'}, files(d / 'o')


def on_disk(path):
    """bytes a file takes: less than its size when parts of it were given back"""
    high = ctypes.c_uint32()
    ctypes.windll.kernel32.GetCompressedFileSizeW.restype = ctypes.c_uint32
    return ctypes.windll.kernel32.GetCompressedFileSizeW(str(path), ctypes.byref(high)) + (high.value << 32)


def taken(archive):
    """positions of the items that the archive's list says are out"""
    try:
        with open(f'{archive}:lumizip.taken', encoding='utf-8') as f:
            return {int(line.split('\t')[0]) for line in f.read().split('\n')[1:] if line}
    except FileNotFoundError:
        return set()


def nothing_lost(archive, folder, wanted):
    """every file is whole in the archive or on the disk; what the list does not name is in the archive"""
    if not archive.exists():
        assert files(folder) == wanted
        return set()
    out = taken(archive)
    with zipfile.ZipFile(archive) as z:
        assert len(z.infolist()) == len(wanted)
        for i, item in enumerate(z.infolist()):
            data = (folder / item.filename).read_bytes() if i in out else z.read(item)
            assert data == wanted[item.filename], (item.filename, i in out)
    return out


def bulky(archive, large=36, small=700):
    """groups of large files and of small ones, stored and packed, with folders and empty files"""
    rnd = random.Random(5)
    wanted = {f'large/{i}.bin': rnd.randbytes(rnd.randrange(2 << 20, 7 << 20)) for i in range(large)}
    wanted |= {f'small/{i % 9}/{i}.txt': b'%d,' % i * rnd.randrange(0, 3000) for i in range(small)}
    wanted['넓은 파일.txt'] = b'wide ' * 3_000_000
    with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED, compresslevel=1) as z:
        for name, data in sorted(wanted.items(), key=lambda x: hashlib.md5(x[0].encode()).digest()):
            z.writestr(name, data, zipfile.ZIP_STORED if name.startswith('large') else zipfile.ZIP_DEFLATED)
    return wanted


@test
def reclaim(d):
    """-free: the archive goes while it is extracted. Also with AES, whose items have no CRC of their own"""
    wanted = bulky(d / 'a.zip', 6, 900)
    run('x', d / 'a.zip', f'-o:{d / "o"}', '-free')
    assert files(d / 'o') == wanted and not (d / 'a.zip').exists()
    (d / 'mine' / 'x').mkdir(parents=True)
    (d / 'mine' / 'one.bin').write_bytes(bytes(range(256)) * 9000)
    (d / 'mine' / 'x' / 'two.txt').write_bytes(b'two' * 100)
    (d / 'mine' / 'empty').write_bytes(b'')
    for name, more in (('plain', []), ('aes', ['-p:pw'])):
        run('c', d / f'{name}.zip', d / 'mine', '-storeroot:no', *more)
        run('x', d / f'{name}.zip', f'-o:{d / name}', '-free', *more)
        assert files(d / name) == files(d / 'mine') and not (d / f'{name}.zip').exists(), name
    if SEVEN.exists():
        for lock in ('AES256', 'ZipCrypto'):
            subprocess.run([SEVEN, 'a', d / f'{lock}.zip', d / 'mine' / '*', '-ppw', f'-mem={lock}'], check=True, capture_output=True)
            run('x', d / f'{lock}.zip', f'-o:{d / lock}', '-free', '-p:wrong', ok=1)
            assert (d / f'{lock}.zip').exists() and not taken(d / f'{lock}.zip')
            run('x', d / f'{lock}.zip', f'-o:{d / lock}', '-free', '-p:pw')
            assert files(d / lock) == files(d / 'mine') and not (d / f'{lock}.zip').exists(), lock


@test
def reclaim_killed(d):
    """killed at any moment nothing is lost, and the next time goes on where it was"""
    wanted = bulky(d / 'whole.zip')
    size = (d / 'whole.zip').stat().st_size
    shutil.copy(d / 'whole.zip', d / 'a.zip')
    start = time.time()
    run('x', d / 'a.zip', f'-o:{d / "full"}', '-free')
    whole = time.time() - start
    assert files(d / 'full') == wanted
    parts = []
    rnd = random.Random()
    for turn in range(6):
        archive, o = d / 'a.zip', d / f'o{turn}'
        shutil.copy(d / 'whole.zip', archive)
        for again in range(3):
            p = subprocess.Popen([str(EXE), 'x', str(archive), f'-o:{o}', '-free', '-y'])
            try:
                p.wait(whole * rnd.uniform(0.15, 1.0))
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
            out = nothing_lost(archive, o, wanted)
            if archive.exists() and out:
                parts.append(len(out))
                assert on_disk(archive) < size, 'no space came back'
            if not archive.exists():
                break
        if archive.exists():
            if turn % 3 == 0:
                """not with -free: the rest comes out, the archive stays as it is"""
                run('t', archive)
                run('x', archive, f'-o:{o}')
                assert archive.exists()
            else:
                run('x', archive, f'-o:{o}', '-free')
                assert not archive.exists()
        """a file that was being written when it was killed may lie beside the others"""
        now = files(o)
        assert all(now.get(k) == v for k, v in wanted.items())
        shutil.rmtree(o)
        archive.unlink(missing_ok=True)
    print('   killed with so many items out:', parts, f'of {len(wanted)}, {whole:.1f} s')
    assert parts, 'never killed in the middle'


@test
def reclaim_refused(d):
    """what must not or cannot go stays as it is, to the byte"""
    rnd = random.Random(3)
    def make(name, count=3):
        with zipfile.ZipFile(d / name, 'w') as z:
            for i in range(count):
                z.writestr(f'{i}.bin', rnd.randbytes(200_000))
        return d / name
    def refused(archive, *more, env=None):
        before = archive.read_bytes()
        run('x', archive, f'-o:{d / "o"}', '-free', *more, ok=1, env=env)
        assert archive.read_bytes() == before and not taken(archive) and on_disk(archive) >= len(before), archive
    """no room for even one group and the reserve"""
    refused(make('short.zip'), env=dict(os.environ, LUMIZIP_TEST_FREE='100000000'))
    damaged = make('damaged.zip')
    data = bytearray(damaged.read_bytes())
    data[len(data) - 100_000] ^= 1
    damaged.write_bytes(data)
    refused(damaged)
    refused(make('part.zip'), '1.bin')
    linked = make('linked.zip')
    os.link(linked, d / 'other name.zip')
    refused(linked)
    locked = make('locked.zip')
    os.chmod(locked, 0o400)
    refused(locked)
    os.chmod(locked, 0o600)
    used = make('used.zip')
    with open(used, 'rb'):
        refused(used)
    front = make('front.zip')
    front.write_bytes(b'MZ' + bytes(998) + front.read_bytes())
    refused(front)
    """two entries of the directory for one place in the file"""
    twice = make('twice.zip', 2)
    data = bytearray(twice.read_bytes())
    second = data.rindex(b'PK\x01\x02')
    struct.pack_into('<I', data, second + 42, 0)
    twice.write_bytes(data)
    refused(twice)
    with tarfile.open(d / 'a.tar', 'w') as t:
        t.add(front, 'x')
    refused(d / 'a.tar')
    if os.path.splitdrive(d)[0].upper() != 'C:':
        other = Path(os.environ['TEMP']) / 'lumizip-reclaim-test'
        a = make('volume.zip')
        before = a.read_bytes()
        try:
            run('x', a, f'-o:{other}', '-free', ok=1)
            assert a.read_bytes() == before and not files(other)
        finally:
            shutil.rmtree(other, ignore_errors=True)


@test
def reclaim_empty(d):
    """stopped when all was out and only the empty archive was left: the next time deletes it, others do not"""
    archive = d / 'a.zip'
    with zipfile.ZipFile(archive, 'w') as z:
        for i in range(3):
            z.writestr(f'{i}.txt', b'%d' % i * 99)
    with zipfile.ZipFile(archive) as z:
        lines = [f'{i}\t{x.header_offset}\t{x.CRC}\t{d / "o" / x.filename}' for i, x in enumerate(z.infolist())]
    with open(f'{archive}:lumizip.taken', 'w', encoding='utf-8', newline='') as f:
        f.write('\n'.join(['lumiZip taken 1'] + lines) + '\n')
    run('x', archive, f'-o:{d / "o"}')
    run('t', archive)
    assert archive.exists()
    run('x', archive, f'-o:{d / "o"}', '-free')
    assert not archive.exists()
    """a list of another archive, and one that was not written to its end, say nothing"""
    for text in ('\n'.join(lines[:1]) + '\n', 'lumiZip taken 1\n' + lines[0], 'lumiZip taken 1\n0\t0\t1\tx\n'):
        with zipfile.ZipFile(archive, 'w') as z:
            z.writestr('0.txt', b'0' * 99)
        with open(f'{archive}:lumizip.taken', 'w', encoding='utf-8', newline='') as f:
            f.write(text)
        shutil.rmtree(d / 'o', ignore_errors=True)
        run('x', archive, f'-o:{d / "o"}', '-free')
        assert files(d / 'o') == {'0.txt': b'0' * 99} and not archive.exists(), text


@test
def reclaim_names(d):
    """an item named as the archive, two of one name, and a file that is there and is not to be replaced"""
    archive = d / 'a.zip'
    with zipfile.ZipFile(archive, 'w') as z, warnings.catch_warnings():
        warnings.simplefilter('ignore')
        for name, text in (('a.zip', b'inner'), ('b.txt', b'first'), ('b.txt', b'second'), ('kept.txt', b'new'), ('c.txt', b'c')):
            z.writestr(name, text)
    (d / 'kept.txt').write_bytes(b'old')
    (d / 'c.txt').write_bytes(b'c')
    run('x', archive, f'-o:{d}', '-free', '-aos')
    """kept.txt was skipped: it is still in the archive, and so is the archive"""
    assert taken(archive) == {0, 1, 2, 4}, taken(archive)
    with zipfile.ZipFile(archive) as z:
        assert z.read('kept.txt') == b'new'
    now = files(d)
    assert now['kept.txt'] == b'old' and now['c.txt'] == b'c' and now['a (2).zip'] == b'inner'
    assert {now['b.txt'], now['b (2).txt']} == {b'first', b'second'}
    before = archive.read_bytes()
    (d / 'more.txt').write_bytes(b'more')
    run('a', archive, d / 'more.txt', ok=1)
    assert archive.read_bytes() == before
    run('x', archive, f'-o:{d}', '-free', '-aoa')
    assert not archive.exists() and (d / 'kept.txt').read_bytes() == b'new' and (d / 'b.txt').read_bytes() == now['b.txt']


@test
def packed_tar_once(d):
    """everything out of a packed tar: its list is read on the way, and it comes out as when the list is read first"""
    want = {'자료/하나.txt': b'one' * 1000, '자료/하위/둘.bin': random.Random(7).randbytes(300000), '자료/빈.txt': b'', 'top.txt': b'top'}

    def pack(name, mode, **how):
        with tarfile.open(d / name, mode, **how) as t:
            for path, data in want.items():
                info = tarfile.TarInfo(path)
                info.size = len(data)
                info.mtime = 1700000000
                t.addfile(info, io.BytesIO(data))
        return d / name

    archives = [pack('pax.tgz', 'w:gz', format=tarfile.PAX_FORMAT), pack('pax.txz', 'w:xz', format=tarfile.PAX_FORMAT),
                pack('pax.tar.bz2', 'w:bz2', format=tarfile.PAX_FORMAT),
                # names in this computer's page, as old programs wrote them
                pack('old.tgz', 'w:gz', format=tarfile.USTAR_FORMAT, encoding='cp949')]
    (d / 'pax.tzst').write_bytes(zstd.compress(tarfile_bytes := (lzma.decompress((d / 'pax.txz').read_bytes()))))
    archives.append(d / 'pax.tzst')
    for a in archives:
        # -o alone and the folder named after the archive do not need the list; the folder chosen by what is inside does
        for i, how in enumerate(([], ['-target:name'], ['-target:auto'])):
            o = d / f'{a.name}-{i}'
            run('x', a, f'-o:{o}', *how)
            got = files(o)
            inside = {k.split('/', 1)[1] if i else k: v for k, v in got.items()}
            assert inside == want, f'{a.name} {how}: {sorted(set(inside) ^ set(want))}'
            assert int((next(o.rglob('하나.txt'))).stat().st_mtime) == 1700000000
        # what is there is asked about, or skipped, as before
        o = d / f'{a.name}-0'
        (o / 'top.txt').write_bytes(b'mine')
        run('x', a, f'-o:{o}', '-aos')
        assert (o / 'top.txt').read_bytes() == b'mine'
        run('x', a, '자료/하위', f'-o:{d / (a.name + "-part")}')
        assert list(files(d / (a.name + '-part'))) == ['자료/하위/둘.bin']

    # a single packed file, and one that only has the name of one
    (d / 'single.txt.gz').write_bytes(gzip.compress(b'alone' * 5000))
    run('x', d / 'single.txt.gz', f'-o:{d / "single"}')
    assert files(d / 'single') == {'single.txt': b'alone' * 5000}
    (d / 'none.tgz').write_bytes(b'\x1f\x8b' + b'nothing of the kind' * 20)
    run('x', d / 'none.tgz', f'-o:{d / "none"}', ok=1)
    assert not (d / 'none').exists()

    # cut off: what was whole is out, and it says so
    whole = (d / 'pax.tgz').read_bytes()
    (d / 'cut.tgz').write_bytes(whole[:len(whole) * 2 // 3])
    run('x', d / 'cut.tgz', f'-o:{d / "cut"}', ok=1)
    assert files(d / 'cut')['자료/하나.txt'] == want['자료/하나.txt']

    # no room is known to be enough: the list is read first, and the same comes out
    run('x', d / 'pax.tgz', f'-o:{d / "tight"}', env=dict(os.environ, LUMIZIP_TEST_FREE=str(2000000)))
    assert files(d / 'tight') == want


@test
def library_missing(d):
    """without its libraries, or with ones Windows does not load, ZIP goes on and the others say why"""
    s = d / '자료'
    s.mkdir()
    (s / '하나.txt').write_bytes(b'one' * 1000)
    (d / 'app').mkdir()
    exe = d / 'app' / 'LumiZip.exe'
    shutil.copy(EXE, exe)
    for library in (None, b'not a library'):
        if library:
            for name in 'lumiarc.dll', 'lumicompress.dll':
                (d / 'app' / name).write_bytes(library)
        for name, code in ('a.zip', 0), ('a.7z', 1):
            r = subprocess.run([str(exe), 'c', '-y', str(d / name), str(s)], capture_output=True, timeout=60)
            assert r.returncode == code, (name, r.returncode, r.stderr)
        said = r.stderr.decode('utf-8', 'replace')
        assert 'lumiarc.dll' in said and 'build.ps1' not in said, said
        assert len(said.strip().split(': ', 1)[-1]) > 5, said
        (d / 'a.zip').unlink()


def one(t):
    d = WORK / t.__name__
    if d.exists():
        shutil.rmtree(d, onexc=lambda f, p, e: (os.chmod(p, 0o600), f(p)))
    d.mkdir(parents=True)
    try:
        t(d)
        return t.__name__, ''
    except Exception as e:
        return t.__name__, f'{type(e).__name__}: {e}'


if __name__ == '__main__':
    wanted = [t for t in TESTS if not sys.argv[1:] or t.__name__ in sys.argv[1:]]
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        results = list(pool.map(one, wanted))
    for name, problem in results:
        print('FAIL' if problem else 'ok  ', name, problem)
    bad = sum(bool(p) for _, p in results)
    print(f'{len(results) - bad}/{len(results)} passed')
    sys.exit(bool(bad))

"""The program's own command line (bin/LumiZip.exe), silent (-y): what a script or Explorer's menu starts."""
import _winapi, concurrent.futures, ctypes, datetime, gzip, hashlib, io, json, lzma, msvcrt, os, random, shutil, subprocess, sys, tarfile, time, unicodedata, zipfile
from compression import zstd
from pathlib import Path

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
    assert ok is None or r.returncode == ok, f'exit {r.returncode}, expected {ok}: {args}'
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
    assert sizes[0] > sizes[1] > sizes[2] >= sizes[3], sizes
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
    # the made program does without lumiarc.dll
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
    """a packing the library does not know: told so, whatever the password"""
    run('x', LOCKED / 'bzip2.7z', f'-p:{OURS}', f'-o:{d / "out"}', ok=1)
    assert not any(files(d / 'out').values())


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
    """not supported: it fails and leaves no wrong file"""
    run('x', LOCKED / 'rar4_solid_encrypted.rar', '-p:password', f'-o:{d / "out"}', ok=1)
    assert all(v == f'This is from {k}'.encode() for k, v in files(d / 'out').items())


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

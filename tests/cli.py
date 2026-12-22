"""The program's own command line (bin/LumiZip.exe), silent (-y): what a script or Explorer's menu starts."""
import concurrent.futures, os, shutil, subprocess, sys, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXE = ROOT / 'bin' / 'LumiZip.exe'
WORK = ROOT / 'out' / 'test' / 'cli'
sys.stdout.reconfigure(encoding='utf-8')
TESTS = []


def test(f):
    TESTS.append(f)
    return f


def run(*args, ok=0, exe=EXE):
    r = subprocess.run([str(exe), *map(str, args), '-y'], capture_output=True, timeout=40)
    assert r.returncode == ok, f'exit {r.returncode}, expected {ok}: {args}'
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


def one(t):
    d = WORK / t.__name__
    shutil.rmtree(d, ignore_errors=True)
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

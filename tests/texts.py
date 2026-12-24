"""the texts of the program that are to be in src/lang/*.txt: {Korean: where it is}"""
import re
from pathlib import Path

SOURCE = Path(__file__).resolve().parent.parent / 'src'
KOREAN = re.compile('[가-힣]')
TOKEN = re.compile(r"\{[^}]*\}|//[^\n]*|(?:'(?:[^'\n]|'')*'|#13#10)+")


def texts():
    found = {}
    for path in sorted(SOURCE.rglob('*.pas')):
        for match in TOKEN.finditer(path.read_text(encoding='utf-8-sig')):
            text = match[0]
            if text[0] == "'" and KOREAN.search(text):
                text = ''.join('\\n' if piece[0] == '#' else piece[1:-1].replace("''", "'")
                               for piece in re.findall(r"'(?:[^'\n]|'')*'|#13#10", re.sub("''", "\1", text)))
                found.setdefault(text.replace('\1', "'"), path.name)
    for path in sorted(SOURCE.glob('*.form')):
        source = path.read_text(encoding='utf-8-sig')
        for text in re.findall(r'"""(.*?)"""', source, re.S):
            for line in text.split('\n'):
                if KOREAN.search(line):
                    found.setdefault(line.strip(), path.name)
        for text in re.findall(r'"([^"\n]*)"', re.sub(r'""".*?"""', '', source, flags=re.S)):
            if KOREAN.search(text):
                found.setdefault(text, path.name)
    return found


def translations(language):
    lines = (SOURCE / 'lang' / f'{language}.txt').read_text(encoding='utf-8').split('\n')
    return dict(line.split('\t') for line in lines if '\t' in line)


if __name__ == '__main__':
    import sys
    sys.stdout.reconfigure(encoding='utf-8')
    try:
        done = translations('en')
    except FileNotFoundError:
        done = {}
    for text in texts():
        if text not in done:
            print(text)
    print('not used:', [text for text in done if text not in texts()], file=sys.stderr)

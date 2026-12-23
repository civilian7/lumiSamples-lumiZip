<#
.SYNOPSIS
Makes bin\help.html of docs\manual.md: one file, with its pictures, and puts the licenses beside it. publish.ps1 runs it (publish.json: prepare).
#>
#Requires -Version 7
param([string]$OutFile = (Join-Path $PSScriptRoot '..\bin\help.html'))
$ErrorActionPreference = 'Stop'
$pages = 'https://github.com/civilian7/lumiStudio-samples/blob/main/lumiZip/docs/'

$html = (ConvertFrom-Markdown -LiteralPath (Join-Path $PSScriptRoot 'manual.md')).Html
# the names GitHub gives to headings: the manual's own links use them
$used = @{}
$html = [regex]::Replace($html, '<h([1-6])[^>]*>(.*?)</h\1>', {
    param($match)
    $text = [Net.WebUtility]::HtmlDecode(($match.Groups[2].Value -replace '<[^>]+>'))
    $id = ($text.Trim().ToLowerInvariant() -replace '[^\w\- ]') -replace ' ', '-'
    if ($used.ContainsKey($id)) { $used[$id]++; $id = "$id-$($used[$id])" } else { $used[$id] = 0 }
    '<h{0} id="{1}">{2}</h{0}>' -f $match.Groups[1].Value, $id, $match.Groups[2].Value
})
$html = [regex]::Replace($html, 'src="(images/[^"]+\.png)"', {
    param($match)
    $bytes = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $match.Groups[1].Value))
    # drawings, not pictures of the program: their text is to be no larger than the page's
    $kind = $match.Groups[1].Value -match '/(what-is-zip|mouse|extract-result|win11-menu|smartscreen|split-parts)\.' ? 'class="drawing" ' : ''
    '{0}src="data:image/png;base64,{1}"' -f $kind, [Convert]::ToBase64String($bytes)
})
$html = [regex]::Replace($html, 'href="(?!https?:|#)([^"]+)"', { param($match) 'href="{0}{1}"' -f $pages, $match.Groups[1].Value })
$html = $html -replace 'href="#([^"]+)"', { 'href="#{0}"' -f [Uri]::UnescapeDataString($_.Groups[1].Value) }

$ids = [regex]::Matches($html, ' id="([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
$lost = [regex]::Matches($html, 'href="#([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -notin $ids }
if ($lost) { throw "manual.md has links to headings that are not there: $($lost -join ', ')" }

# the numbers on the pictures, in their colour
# ```console: comments and prompts in colours of their own
$html = [regex]::Replace($html, '(?s)<pre><code class="language-console">(.*?)</code></pre>', {
    param($found)
    $text = $found.Groups[1].Value -replace '(?m)^(#[^\r\n]*)', '<span class="say">$1</span>' -replace '(?m)^&gt; ', '<span class="prompt">&gt; </span>'
    '<pre class="console"><code>' + $text + '</code></pre>'
})
$html = $html -replace '([\u2460-\u2473])', '<span class="mark">$1</span>'

# the start of the manual: what one wants to do, and the parts
$first = [regex]'<table>'
$html = $first.Replace($html, '<table class="tasks">', 1)
$first = [regex]'<ul>(?=\s*<li>\s*(<p>)?<strong>1부)'
if (-not $first.IsMatch($html)) { throw 'manual.md: the list of its parts is not there' }
$html = $first.Replace($html, '<ul class="parts">', 1)

# the contents beside the page: parts, what is in them, and under the one that is read its own headings
$entries = [regex]::Matches($html, '<h([1-3]) id="([^"]+)">(.*?)</h\1>') | Select-Object -Skip 1
$contents = -join ($entries | ForEach-Object {
    '<a class="level{0}" href="#{1}">{2}</a>' -f $_.Groups[1].Value, $_.Groups[2].Value, ($_.Groups[3].Value -replace '<[^>]+>')
})

$style = @'
:root { color-scheme: light dark; --text: #202020; --quiet: #5c6370; --back: #ffffff; --soft: #f4f5f7; --line: #dcdfe4; --link: #0060c0;
  --note: #eef5fd; --note-line: #3b8ede; --mark: #fff0a8; --red: #c92a2b; --key: #fcfcfd; --key-line: #c3c8cf }
@media (prefers-color-scheme: dark) {
  :root { --text: #e6e6e6; --quiet: #a8adb7; --back: #1e1e1e; --soft: #2a2a2a; --line: #444444; --link: #4fc1ff;
    --note: #22303f; --note-line: #4fa3e8; --mark: #6b5a00; --red: #ff7b7b; --key: #33373d; --key-line: #5a616b }
}
* { box-sizing: border-box }
html { scroll-padding-top: 20px }
body { margin: 0; color: var(--text); background: var(--back); font: 15px/1.7 "Segoe UI", "Malgun Gothic", sans-serif;
  word-break: keep-all; overflow-wrap: anywhere }
main { max-width: 840px; margin-left: 260px; padding: 32px 40px 120px }
nav { position: fixed; inset: 0 auto 0 0; width: 260px; padding: 16px 10px 32px; overflow-y: auto; background: var(--soft);
  border-right: 1px solid var(--line); font-size: 14px; line-height: 1.4 }
/* its room stays: nothing moves when it shows */
nav { scrollbar-width: thin; scrollbar-color: transparent transparent } nav:hover { scrollbar-color: var(--quiet) transparent }
nav label { display: block; margin: 0 8px 6px; font-weight: 600 }
nav input { width: calc(100% - 16px); margin: 0 8px 12px; padding: 6px 10px; border: 1px solid var(--quiet); border-radius: 6px;
  color: var(--text); background: var(--back); font: inherit }
nav a { display: block; padding: 4px 8px; border-radius: 6px; color: var(--text); text-decoration: none }
nav a:hover { background: var(--line) }
nav a.here { background: var(--note); color: var(--link); font-weight: 600 }
nav .level1 { margin-top: 14px; font-weight: 700 }
nav .level2 { padding-left: 18px }
nav .level3 { display: none; padding-left: 32px; font-size: 13px }
nav .level3.open { display: block }
nav small { display: block; color: var(--quiet); font-size: 12px }
#found p { margin: 8px; color: var(--quiet) }
#menu { display: none }
h1 { margin: 56px 0 0; font-size: 26px; line-height: 1.35 } main > h1:first-child { margin-top: 0 }
h2 { margin-top: 44px; padding-bottom: 6px; border-bottom: 2px solid var(--line); font-size: 21px; line-height: 1.4 }
h3 { margin-top: 30px; font-size: 17px }
a { color: var(--link) }
a:focus-visible, input:focus-visible, summary:focus-visible, button:focus-visible { outline: 3px solid var(--note-line); outline-offset: 1px }
li { margin: 5px 0 }
img { display: block; max-width: 100%; margin: 14px 0; border: 1px solid var(--line); border-radius: 8px }
.mark { color: var(--red); font-size: 1.3em; font-weight: 700; line-height: 1; vertical-align: -0.08em } td:has(.mark) { white-space: nowrap } td .mark { margin-right: 4px }
img.drawing { width: 580px }
table.tasks { display: table; width: 100% } .tasks th { display: none } .tasks td { border-width: 1px 0 } .tasks td:last-child { width: 40% }
.tasks a, .parts a { text-decoration: none } .tasks a:hover, .parts a:hover { text-decoration: underline }
.tasks td:last-child a::after { content: " →" }
.parts { margin: 28px 0 0; padding: 0; list-style: none } .parts > li { margin: 0 0 16px }
.parts ul { margin: 4px 0 0; padding-left: 30px; list-style-type: "-  " } .parts ul li { margin: 2px 0 }
blockquote { margin: 20px 0; padding: 4px 20px; border-left: 5px solid var(--note-line); border-radius: 0 8px 8px 0; background: var(--note) }
summary { padding: 10px 0; cursor: pointer; font-weight: 600 }
table { border-collapse: collapse; margin: 16px 0; display: block; overflow-x: auto; font-size: 14px }
th { white-space: nowrap; background: var(--soft) } th, td { padding: 6px 12px; border: 1px solid var(--line); text-align: left }
code { padding: 2px 6px; border-radius: 4px; background: var(--soft); font: 13px Consolas, "Malgun Gothic", monospace }
kbd { display: inline-block; margin: 0 1px; min-width: 12px; padding: 1px 7px 2px; border: 1px solid var(--key-line); border-bottom-width: 3px; border-radius: 5px; background: var(--key); font: 12px/1.5 "Segoe UI", "Malgun Gothic", sans-serif; text-align: center; white-space: nowrap }
pre { padding: 12px 16px; border-radius: 6px; background: var(--soft); overflow-x: auto } pre code { padding: 0 }
pre.console { background: #1e1e1e; color: #e6e6e6 } pre.console code { background: none; color: inherit } .say { color: #7fbf7f } .prompt { color: #8a8a8a; user-select: none }
.hit { animation: hit 2.5s ease-out } @keyframes hit { from { background: var(--mark) } }
@media (max-width: 960px) {
  html { scroll-padding-top: 72px }
  main { margin: 0 auto; padding: 72px 20px 80px }
  #menu { display: block; position: fixed; z-index: 2; top: 10px; left: 12px; padding: 8px 16px; border: 1px solid var(--quiet); border-radius: 6px;
    color: var(--text); background: var(--back); font: inherit }
  nav { z-index: 1; visibility: hidden; width: min(340px, 100%); padding-top: 72px } nav.shown { visibility: visible }
}
@media print { nav, #menu { display: none } main { max-width: none; margin: 0; padding: 0 } h2, h3 { break-after: avoid } img, blockquote { break-inside: avoid } }
'@
$script = @'
const nav = document.querySelector('nav'), list = document.getElementById('contents'), found = document.getElementById('found');
const search = document.getElementById('search'), menu = document.getElementById('menu');
const heads = [...document.querySelectorAll('main h1, main h2, main h3')], links = [...list.children];
const byId = new Map(links.map(link => [decodeURIComponent(link.hash.slice(1)), link]));

/* what a heading stands for: all up to the next one */
const parts = heads.map(head => {
  let text = '';
  for (let next = head.nextElementSibling; next && !/^H[123]$/.test(next.tagName); next = next.nextElementSibling)
    text += ' ' + next.textContent;
  return { head, title: head.textContent, text: text.replace(/\s+/g, ' ') };
}).slice(1);

function show(open) { nav.classList.toggle('shown', open); menu.setAttribute('aria-expanded', open); }

/* words need not be next to each other; a title counts more than the text */
function find() {
  const words = search.value.toLowerCase().split(/\s+/).filter(Boolean);
  list.hidden = words.length > 0;
  found.replaceChildren();
  if (!words.length) return;
  const hits = parts.map(part => {
    const title = part.title.toLowerCase(), all = title + ' ' + part.text.toLowerCase();
    return { part, rank: words.every(word => all.includes(word)) ? 1 + words.filter(word => title.includes(word)).length : 0 };
  }).filter(hit => hit.rank).sort((a, b) => b.rank - a.rank);
  for (const { part } of hits) {
    const link = document.createElement('a'), at = part.text.toLowerCase().indexOf(words[0]);
    link.href = '#' + part.head.id;
    link.textContent = part.title;
    if (at >= 0) {
      const some = document.createElement('small');
      some.textContent = '…' + part.text.slice(Math.max(0, at - 12), at + 34).trim() + '…';
      link.append(some);
    }
    found.append(link);
  }
  if (!hits.length) {
    const none = document.createElement('p');
    none.textContent = '찾는 내용이 없습니다.';
    found.append(none);
  }
}

function follow() {
  let now = -1;
  heads.forEach((head, at) => { if (head.getBoundingClientRect().top < 120) now = at; });
  let top = now;
  while (top > 0 && heads[top].tagName === 'H3') top--;
  heads.forEach((head, at) => {
    const link = byId.get(head.id);
    if (!link) return;
    if (at === now && !link.classList.contains('here')) link.scrollIntoView({ block: 'nearest' });
    link.classList.toggle('here', at === now);
    if (head.tagName === 'H3') {
      let owner = at;
      while (heads[owner].tagName === 'H3') owner--;
      link.classList.toggle('open', owner === top);
    }
  });
}

search.addEventListener('input', find);
search.addEventListener('keydown', event => {
  if (event.key === 'Escape') { search.value = ''; find(); }
  if (event.key === 'Enter') found.querySelector('a')?.click();
});
menu.addEventListener('click', () => show(!nav.classList.contains('shown')));
document.addEventListener('click', event => {
  const link = event.target.closest('a[href^="#"]');
  if (!link) return;
  show(false);
  const head = document.getElementById(decodeURIComponent(link.hash.slice(1)));
  head.classList.remove('hit');
  void head.offsetWidth;
  head.classList.add('hit');
});
document.addEventListener('scroll', () => requestAnimationFrame(follow), { passive: true });
follow();
'@
$page = "<!DOCTYPE html>`n<html lang=`"ko`">`n<head>`n<meta charset=`"utf-8`">`n" +
    "<meta name=`"viewport`" content=`"width=device-width, initial-scale=1`">`n<title>lumiZip 사용 설명서</title>`n" +
    "<style>`n$style`n</style>`n</head>`n<body>`n" +
    "<button id=`"menu`" type=`"button`" aria-expanded=`"false`">목차와 찾기</button>`n" +
    "<nav aria-label=`"목차`"><label for=`"search`">찾기</label><input id=`"search`" type=`"search`" autocomplete=`"off`" placeholder=`"예: 암호, 메일`">" +
    "<div id=`"found`" aria-live=`"polite`"></div><div id=`"contents`">$contents</div></nav>`n" +
    "<main>`n$html</main>`n<script>`n$script`n</script>`n</body>`n</html>`n"
New-Item -ItemType Directory (Split-Path $OutFile) -Force | Out-Null
[IO.File]::WriteAllText($OutFile, $page.Replace("`r`n", "`n"))
Copy-Item (Join-Path $PSScriptRoot 'licenses.txt') (Split-Path $OutFile)

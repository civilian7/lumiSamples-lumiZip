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
$html = [regex]::Replace($html, '<h([1-6])[^>]*>(.*?)</h\1>', {
    param($match)
    $text = [Net.WebUtility]::HtmlDecode(($match.Groups[2].Value -replace '<[^>]+>'))
    $id = ($text.Trim().ToLowerInvariant() -replace '[^\w\- ]') -replace ' ', '-'
    '<h{0} id="{1}">{2}</h{0}>' -f $match.Groups[1].Value, $id, $match.Groups[2].Value
})
$html = [regex]::Replace($html, 'src="(images/[^"]+\.png)"', {
    param($match)
    $bytes = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $match.Groups[1].Value))
    'src="data:image/png;base64,{0}"' -f [Convert]::ToBase64String($bytes)
})
$html = [regex]::Replace($html, 'href="(?!https?:|#)([^"]+)"', { param($match) 'href="{0}{1}"' -f $pages, $match.Groups[1].Value })
$html = $html -replace 'href="#([^"]+)"', { 'href="#{0}"' -f [Uri]::UnescapeDataString($_.Groups[1].Value) }

$ids = [regex]::Matches($html, ' id="([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
$lost = [regex]::Matches($html, 'href="#([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -notin $ids }
if ($lost) { throw "manual.md has links to headings that are not there: $($lost -join ', ')" }

$style = @'
:root { color-scheme: light dark; --text: #202020; --back: #ffffff; --soft: #f4f5f7; --line: #dcdfe4; --link: #0066cc }
@media (prefers-color-scheme: dark) {
  :root { --text: #e6e6e6; --back: #1e1e1e; --soft: #2a2a2a; --line: #444444; --link: #4fc1ff }
}
body { max-width: 860px; margin: 0 auto; padding: 32px 24px 80px; color: var(--text); background: var(--back);
  font: 16px/1.7 "Segoe UI", "Malgun Gothic", sans-serif; word-break: keep-all; overflow-wrap: anywhere }
h1 { font-size: 30px } h2 { margin-top: 48px; padding-bottom: 6px; border-bottom: 1px solid var(--line); font-size: 23px }
a { color: var(--link) }
img { max-width: 100%; border: 1px solid var(--line); border-radius: 6px }
table { border-collapse: collapse; margin: 16px 0; display: block; overflow-x: auto }
th { white-space: nowrap } th, td { padding: 6px 12px; border: 1px solid var(--line); text-align: left } th { background: var(--soft) }
code { padding: 2px 5px; border-radius: 4px; background: var(--soft); font: 14px Consolas, "Malgun Gothic", monospace }
pre { padding: 12px 16px; border-radius: 6px; background: var(--soft); overflow-x: auto } pre code { padding: 0 }
'@
$page = "<!DOCTYPE html>`n<html lang=`"ko`">`n<head>`n<meta charset=`"utf-8`">`n" +
    "<meta name=`"viewport`" content=`"width=device-width, initial-scale=1`">`n<title>lumiZip 사용 설명서</title>`n" +
    "<style>`n$style`n</style>`n</head>`n<body>`n$html</body>`n</html>`n"
New-Item -ItemType Directory (Split-Path $OutFile) -Force | Out-Null
[IO.File]::WriteAllText($OutFile, $page.Replace("`r`n", "`n"))
Copy-Item (Join-Path $PSScriptRoot 'licenses.txt') (Split-Path $OutFile)

# Builds lumiarc.dll and lumizipmenu.dll (x64 Release) into the sample's out\native and copies them to bin, beside the
# program, with lumi's own lumicompress.dll, which the program packs with.
# Needs Visual Studio with "Desktop development with C++" (its bundled CMake is used).
param([string]$Lumi = (Join-Path $PSScriptRoot '..\..\lumi'))
$ErrorActionPreference = 'Stop'
$Sample = Split-Path $PSScriptRoot
. (Join-Path $Lumi 'third_party\src\VisualStudio.ps1')
$vs = Find-VisualStudio
$out = Join-Path $Sample 'out\native'
& $vs.CMake -S $PSScriptRoot -B $out -G $vs.Generator -A x64 "-DLUMI_COMPRESS=$($Lumi -replace '\\', '/')/third_party/src/compress"
if ($LASTEXITCODE) { throw "configure failed ($LASTEXITCODE)" }
& $vs.CMake --build $out --config Release --target lumiarc lumizipmenu -- /nologo /verbosity:minimal /m
if ($LASTEXITCODE) { throw "build failed ($LASTEXITCODE)" }
'lumiarc.dll', 'lumizipmenu.dll' | ForEach-Object { Assert-StaticRuntime $vs (Join-Path $out "Release\$_") }
$bin = Join-Path $Sample 'bin'
New-Item -ItemType Directory -Force $bin | Out-Null
Copy-Item (Join-Path $out 'Release\lumiarc.dll'), (Join-Path $out 'Release\lumizipmenu.dll'), (Join-Path $Lumi 'bin\lumicompress.dll') $bin -Force
Get-Item (Join-Path $bin 'lumiarc.dll'), (Join-Path $bin 'lumizipmenu.dll'), (Join-Path $bin 'lumicompress.dll') | Select-Object FullName, Length

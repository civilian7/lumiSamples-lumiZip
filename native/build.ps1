# Builds lumiarc.dll (x64 Release) into the sample's out\native and copies it to bin, beside the program.
# Needs Visual Studio with "Desktop development with C++" (its bundled CMake is used).
$ErrorActionPreference = 'Stop'
$Sample = Split-Path $PSScriptRoot
. (Join-Path $Sample '..\..\lumi\third_party\src\VisualStudio.ps1')
$vs = Find-VisualStudio
$out = Join-Path $Sample 'out\native'
& $vs.CMake -S $PSScriptRoot -B $out -G $vs.Generator -A x64
if ($LASTEXITCODE) { throw "configure failed ($LASTEXITCODE)" }
& $vs.CMake --build $out --config Release --target lumiarc -- /nologo /verbosity:minimal /m
if ($LASTEXITCODE) { throw "build failed ($LASTEXITCODE)" }
$bin = Join-Path $Sample 'bin'
New-Item -ItemType Directory -Force $bin | Out-Null
Copy-Item (Join-Path $out 'Release\lumiarc.dll') $bin -Force
Get-Item (Join-Path $bin 'lumiarc.dll') | Select-Object FullName, Length

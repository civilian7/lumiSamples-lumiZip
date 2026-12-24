<#
.SYNOPSIS
Makes the package for the Microsoft Store: out\release\LumiZip-<version>.msix.
.DESCRIPTION
The package is not signed: the Store signs it, and Windows does not install it from the file. -Register runs the program
from the package's folder instead, as if it were installed (needs Windows' developer mode); -Unregister takes it out again,
with its settings. identity.json has the names Partner Center gives to the reserved application (Product identity).
.EXAMPLE
pwsh store\build.ps1 -Register
#>
#Requires -Version 7
param([switch]$Register, [switch]$Unregister, [string]$Lumi = (Join-Path $PSScriptRoot '..\..\..\lumi\bin\lumi.exe'))
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
function Invoke-Native([string]$What, [scriptblock]$Command) {
    $output = & $Command 2>&1 | Out-String
    if ($LASTEXITCODE) { throw "$What failed:`n$output" }
}

$project = Split-Path $PSScriptRoot
$identity = Get-Content (Join-Path $PSScriptRoot 'identity.json') -Raw | ConvertFrom-Json
if ($Unregister) {
    Get-AppxPackage -Name $identity.name | Remove-AppxPackage
    return
}
$sdk = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\makeappx.exe" |
    Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $sdk) { throw 'the Windows SDK is needed (makeappx.exe)' }
$makepri = Join-Path $sdk.DirectoryName 'makepri.exe'

$version = (Get-Content (Join-Path $project 'LumiZip.lumiproj') -Raw | ConvertFrom-Json).versionInfo.version
if ($version -notmatch '^(\d+)\.(\d+)\.(\d+)$') { throw "versionInfo.version is to be like 1.2.0, not '$version'" }
# the Store takes no version that starts with 0, and keeps the fourth number for itself
if ($Matches[1] -eq '0') { throw "the Store takes no version that starts with 0: $version" }
$packageVersion = "$version.0"

Invoke-Native 'building the application' { & $Lumi build $project }
$publish = Get-Content (Join-Path $project 'launcher\publish.json') -Raw | ConvertFrom-Json
Invoke-Native $publish.prepare { pwsh -NoProfile -File (Join-Path $project $publish.prepare) }

$out = Join-Path $project 'out\store'
$stage = Join-Path $out 'package'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force (Join-Path $stage 'Assets') | Out-Null
foreach ($file in $publish.files) { Copy-Item (Join-Path $project "bin\$file") $stage -Recurse }

$infoFile = Join-Path $out 'info.json'
Start-Process (Join-Path $project 'bin\LumiZip.exe') "--package-info=`"$infoFile`"" -Wait
$info = Get-Content $infoFile -Raw | ConvertFrom-Json
# of the menu's library, which cannot ask the program
Set-Content (Join-Path $stage 'lumizipmenu.txt') $info.menu -Encoding utf8NoBOM -NoNewline

$manifest = Get-Content (Join-Path $PSScriptRoot 'AppxManifest.xml') -Raw
$values = @{
    version = $packageVersion
    fileTypes = ($info.files | ForEach-Object { "              <uap:FileType>$_</uap:FileType>" }) -join "`n"
}
foreach ($name in 'name', 'publisher', 'publisherDisplayName') { $values[$name] = [Security.SecurityElement]::Escape($identity.$name) }
foreach ($name in $values.Keys) { $manifest = $manifest.Replace("{$name}", $values[$name]) }
Set-Content (Join-Path $stage 'AppxManifest.xml') $manifest -Encoding utf8NoBOM

# what Windows shows of the package, in each language
Copy-Item (Join-Path $PSScriptRoot 'Strings') $stage -Recurse

# the icon on a canvas, at a share of its height
Add-Type -AssemblyName System.Drawing
$iconFile = Join-Path $project 'src\LumiZip.ico'
function Save-Picture([string]$Name, [int]$Width, [int]$Height, [double]$Share) {
    $size = [int][Math]::Round($Height * $Share)
    $icon = [Drawing.Icon]::new($iconFile, 256, 256)
    $source = $icon.ToBitmap()
    $picture = [Drawing.Bitmap]::new($Width, $Height, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [Drawing.Graphics]::FromImage($picture)
    try {
        $graphics.InterpolationMode = 'HighQualityBicubic'
        $graphics.PixelOffsetMode = 'HighQuality'
        $graphics.DrawImage($source, [Drawing.Rectangle]::new(($Width - $size) / 2, ($Height - $size) / 2, $size, $size))
        $picture.Save((Join-Path $stage "Assets\$Name.png"), [Drawing.Imaging.ImageFormat]::Png)
    }
    finally { $graphics.Dispose(); $picture.Dispose(); $source.Dispose(); $icon.Dispose() }
}
foreach ($scale in 100, 200) {
    $factor = $scale / 100
    Save-Picture "StoreLogo.scale-$scale" (50 * $factor) (50 * $factor) 1
    Save-Picture "Square44x44Logo.scale-$scale" (44 * $factor) (44 * $factor) 1
    Save-Picture "Square150x150Logo.scale-$scale" (150 * $factor) (150 * $factor) 0.6
    Save-Picture "Wide310x150Logo.scale-$scale" (310 * $factor) (150 * $factor) 0.6
}
# without a plate behind them: the taskbar, the menu, files
foreach ($size in 16, 20, 24, 32, 48, 64, 256) {
    foreach ($form in '', '_altform-unplated', '_altform-lightunplated') {
        Save-Picture "Square44x44Logo.targetsize-$size$form" $size $size 1
    }
}
$config = Join-Path $out 'priconfig.xml'
Invoke-Native 'makepri' { & $makepri createconfig /cf $config /dq ko-KR /pv 10.0.0 /o }
# one package: resources split off for other scales or languages would not be looked at
$settings = [xml](Get-Content $config -Raw)
$split = $settings.SelectSingleNode('/resources/packaging')
if ($split) { $split.ParentNode.RemoveChild($split) | Out-Null }
$settings.Save($config)
Invoke-Native 'makepri' { & $makepri new /pr $stage /cf $config /mn (Join-Path $stage 'AppxManifest.xml') /of (Join-Path $stage 'resources.pri') /o }

$release = Join-Path $project 'out\release'
New-Item -ItemType Directory -Force $release | Out-Null
$package = Join-Path $release "LumiZip-$version.msix"
# it is in resources.pri now
Remove-Item (Join-Path $stage 'Strings') -Recurse
Invoke-Native 'makeappx' { & $sdk pack /d $stage /p $package /o }
Write-Host ('{0}  {1:n1} MB, package version {2}' -f $package, ((Get-Item $package).Length / 1MB), $packageVersion)
if (-not $identity.fromPartnerCenter) {
    Write-Warning 'store\identity.json has names for tests: the Store takes only those Partner Center gives'
}
if ($Register) {
    Get-AppxPackage -Name $identity.name | Remove-AppxPackage
    Add-AppxPackage -Register (Join-Path $stage 'AppxManifest.xml')
    Write-Host "registered: $((Get-AppxPackage -Name $identity.name).PackageFullName)"
}

param(
    [Parameter(Mandatory)][string]$Tag,
    [string]$VcpkgRoot
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-Location (Join-Path $PSScriptRoot '../..')
$output = New-Item -ItemType Directory -Force 'build/release'
$temp = Get-Item -LiteralPath ([IO.Path]::GetTempPath())
$work = New-Item -ItemType Directory (Join-Path $temp.FullName "qdraw-$([guid]::NewGuid())")

try {
    $version = [regex]::Match((Get-Content -Raw package.blood), 'toolchain:\s*"([0-9.]+)"').Groups[1].Value
    if (!$version) { throw 'No Blood toolchain version in package.blood' }
    $blood = "$env:LOCALAPPDATA/Programs/Blood/bin/blood.exe"
    if (!(Test-Path -LiteralPath $blood) -or (& $blood --version) -notmatch "^blood $([regex]::Escape($version))\b") {
        $installer = Join-Path $work.FullName 'install-blood.ps1'
        Invoke-WebRequest "https://raw.githubusercontent.com/anomalyco/blood/v$version/tools/install/install.ps1" -OutFile $installer
        & $installer -Version $version -NoPathUpdate
    }

    $vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    & "$vs/Common7/Tools/Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
    $env:PATH = "$env:ProgramFiles/LLVM/bin;$env:PATH"

    if (!$VcpkgRoot) {
        $VcpkgRoot = Join-Path $work.FullName 'vcpkg'
        git init $VcpkgRoot
        git -C $VcpkgRoot fetch --depth 1 https://github.com/microsoft/vcpkg.git d7d5eee2611cd25a114e65ac4d148738f206be81
        git -C $VcpkgRoot checkout --detach FETCH_HEAD
        & "$VcpkgRoot/bootstrap-vcpkg.bat" -disableMetrics
    }
    $env:VCPKG_ROOT = $VcpkgRoot
    & "$VcpkgRoot/vcpkg.exe" install sdl3:x64-windows cairo:x64-windows --classic
    $deps = Join-Path $VcpkgRoot 'installed/x64-windows'
    $env:LIB = "$deps/lib;$env:LIB"
    $env:PATH = "$deps/bin;$env:PATH"
    $env:BLOOD_TEST_VM = '1'
    & $blood pkg fetch
    & $blood check
    & $blood test

    $name = "qDraw-$($Tag.TrimStart('v'))-windows-x64"
    $stage = New-Item -ItemType Directory (Join-Path $work.FullName $name)
    $exe = Join-Path $stage.FullName 'qdraw.exe'
    & $blood build -o $exe
    # Keep Blood's CRT entry point while preventing Explorer from opening a console.
    editbin /SUBSYSTEM:WINDOWS $exe
    if (!((llvm-readobj --file-headers $exe) -match 'Subsystem: IMAGE_SUBSYSTEM_WINDOWS_GUI')) {
        throw 'qdraw.exe is missing the GUI subsystem flag'
    }

    $crt = (Get-ChildItem "$env:VCToolsRedistDir/x64" -Directory -Filter 'Microsoft.VC*.CRT' |
        Sort-Object Name -Descending | Select-Object -First 1).FullName
    $pending = [System.Collections.Generic.Queue[string]]::new()
    $copied = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $pending.Enqueue($exe)
    while ($pending.Count -gt 0) {
        $imports = llvm-readobj --coff-imports ($pending.Dequeue())
        foreach ($line in $imports) {
            if ($line -notmatch '^\s*Name:\s+(\S+\.dll)\s*$') { continue }
            $dll = $Matches[1]
            if (!$copied.Add($dll)) { continue }
            $source = Join-Path "$deps/bin" $dll
            if (!(Test-Path -LiteralPath $source)) {
                if ($dll -notmatch '^(vcruntime|msvcp|concrt)\d') { continue }
                if (!$crt) { throw "Visual C++ redistributable directory not found for $dll" }
                $source = Join-Path $crt $dll
            }
            Copy-Item -LiteralPath $source -Destination $stage.FullName
            $pending.Enqueue($source)
        }
    }

    Copy-Item -LiteralPath LICENSE -Destination $stage.FullName
    $licenses = New-Item -ItemType Directory (Join-Path $stage.FullName 'licenses')
    foreach ($port in @('brotli','bzip2','cairo','expat','fontconfig','freetype','libpng','pixman','sdl3','zlib')) {
        Copy-Item -LiteralPath "$deps/share/$port/copyright" -Destination "$licenses/$port.txt"
    }
    Compress-Archive -LiteralPath $stage.FullName -DestinationPath (Join-Path $output.FullName "$name.zip") -Force
} finally {
    if ($work.Parent.FullName -eq $temp.FullName) {
        Remove-Item -LiteralPath $work.FullName -Recurse -Force
    }
}

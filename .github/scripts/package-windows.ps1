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
    $exe = Join-Path $stage.FullName 'board.exe'
    & $blood build -o $exe
    # Keep Blood's CRT entry point while preventing Explorer from opening a console.
    editbin /SUBSYSTEM:WINDOWS $exe
    if (!((llvm-readobj --file-headers $exe) -match 'Subsystem: IMAGE_SUBSYSTEM_WINDOWS_GUI')) {
        throw 'board.exe is missing the GUI subsystem flag'
    }

    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PeIcon {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr BeginUpdateResource(string fileName, bool deleteExisting);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool UpdateResource(IntPtr hUpdate, IntPtr type, IntPtr name, ushort lang, byte[] data, uint size);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool EndUpdateResource(IntPtr hUpdate, bool discard);
}
'@
    $ico = [IO.File]::ReadAllBytes((Join-Path $PWD 'assets/qdraw.ico'))
    $count = [BitConverter]::ToUInt16($ico, 4)
    $handle = [PeIcon]::BeginUpdateResource($exe, $false)
    if ($handle -eq [IntPtr]::Zero) { throw 'Could not open qdraw.exe to add the icon' }
    $group = New-Object System.Collections.Generic.List[byte]
    $group.AddRange([byte[]](0, 0, 1, 0))
    $group.AddRange([BitConverter]::GetBytes([uint16]$count))
    for ($i = 0; $i -lt $count; $i++) {
        $entry = 6 + 16 * $i
        $size = [BitConverter]::ToUInt32($ico, $entry + 8)
        $offset = [BitConverter]::ToUInt32($ico, $entry + 12)
        $image = New-Object byte[] $size
        [Array]::Copy($ico, $offset, $image, 0, $size)
        $id = [uint16]($i + 1)
        if (![PeIcon]::UpdateResource($handle, [IntPtr]3, [IntPtr]$id, 0, $image, $size)) { throw "Could not write icon image $id" }
        $group.AddRange([byte[]]$ico[$entry..($entry + 11)])
        $group.AddRange([BitConverter]::GetBytes($id))
    }
    $groupBytes = $group.ToArray()
    if (![PeIcon]::UpdateResource($handle, [IntPtr]14, [IntPtr]1, 0, $groupBytes, [uint32]$groupBytes.Length)) { throw 'Could not write the icon group' }
    if (![PeIcon]::EndUpdateResource($handle, $false)) { throw 'Could not finish adding the icon to qdraw.exe' }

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

    if ($Tag -cnotmatch '^v[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.-]+)?$') { throw 'Invalid release tag' }
    Set-Content "$work/tag.h" "#define QDRAW_TAG `"$Tag`"" -Encoding ASCII
    Set-Content "$work/icon.rc" '1 ICON "assets/qdraw.ico"' -Encoding ASCII
    rc.exe /nologo "/fo$work/icon.res" "$work/icon.rc"
    cl.exe /nologo /O1 /MD /D_CRT_SECURE_NO_WARNINGS "/FI$work/tag.h" "/Fo$work/launcher.obj" `
        "/Fe$stage/qdraw.exe" updater/windows.c "$work/icon.res" wininet.lib crypt32.lib user32.lib /link /SUBSYSTEM:WINDOWS
    python -m venv "$work/online-env"
    $python = Join-Path $work.FullName 'online-env/Scripts/python.exe'
    & $python -m pip install -r online/requirements.txt 'pyinstaller>=6.15,<7'
    & $python online/build_helper.py --dest "$stage/online"
    & "$stage/online/qdraw-online/qdraw-online.exe" --help
    Copy-Item -LiteralPath LICENSE -Destination $stage.FullName
    $licenses = New-Item -ItemType Directory (Join-Path $stage.FullName 'licenses')
    foreach ($port in @('brotli','bzip2','cairo','expat','fontconfig','freetype','libpng','pixman','sdl3','zlib')) {
        Copy-Item -LiteralPath "$deps/share/$port/copyright" -Destination "$licenses/$port.txt"
    }
    $setup = Join-Path $output.FullName 'qDraw-Setup.exe'
    & "${env:ProgramFiles(x86)}/NSIS/makensis.exe" /V2 "/DOUTPUT=$setup" "/DPAYLOAD=$stage" `
        "/DVERSION=$($Tag.Substring(1))" updater/windows.nsi
    if ((Get-Item $setup).Length -ge 48MB) { throw 'Installer exceeds updater download limit' }
    $digest = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content "$output/windows.txt" "$Tag $digest" -Encoding ASCII

} finally {
    if ($work.Parent.FullName -eq $temp.FullName) {
        Remove-Item -LiteralPath $work.FullName -Recurse -Force
    }
}

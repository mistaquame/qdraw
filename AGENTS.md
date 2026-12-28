This is a Blood package (`package.blood` + `.blood` files).
Run `blood guide` for syntax/laws, `blood guide std` for typed stdlib signatures, and `blood guide list` for all topics.
Run `blood check` and `blood test` after edits (both auto-sync disk).

## Rebuild and launch on Windows x64

Use the native Blood 0.0.25 toolchain. Open the **x64 Native Tools Command Prompt** for Visual Studio Build Tools, start PowerShell from it, and change to the directory containing `package.blood`. Save any open drawings and close qDraw before rebuilding so the linker can replace `qdraw.exe`.

With vcpkg installed and `VCPKG_ROOT` set, run the dependency install once, then build and launch from the same shell.

```powershell
& "$env:VCPKG_ROOT\vcpkg.exe" install sdl3:x64-windows cairo:x64-windows
$deps = Join-Path $env:VCPKG_ROOT 'installed\x64-windows'
$env:LIB = "$deps\lib;$env:LIB"
$env:PATH = "$deps\bin;$env:PATH"
blood pkg fetch
blood build -o .\qdraw.exe
if ($LASTEXITCODE -eq 0) { Start-Process -FilePath .\qdraw.exe }
```

On this checkout, the build also works with the existing DLLs beside `qdraw.exe` and the matching import libraries in `build\local-windows-imports`. If that directory already contains `SDL3.lib` and `cairo.lib`, use the following in the same x64 developer shell.

```powershell
$imports = Join-Path (Get-Location) 'build\local-windows-imports'
$env:LIB = "$imports;$env:LIB"
blood build -o .\qdraw.exe
if ($LASTEXITCODE -eq 0) { Start-Process -FilePath .\qdraw.exe }
```

If the linker cannot find `kernel32.lib` or `ucrt.lib`, check that the shell has the Windows SDK and MSVC library paths from the x64 Native Tools prompt.

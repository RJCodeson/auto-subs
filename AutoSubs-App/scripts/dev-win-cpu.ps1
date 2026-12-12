$ErrorActionPreference = "Stop"

# Use the installed Visual Studio 2022 generator and a short target path.
$env:CMAKE_GENERATOR = "Visual Studio 17 2022"
$env:CMAKE_GENERATOR_PLATFORM = "x64"
$env:CARGO_TARGET_DIR = Join-Path $env:LOCALAPPDATA "AutoSubs\cargo-target"

$tauri = Join-Path $PSScriptRoot "..\node_modules\.bin\tauri.cmd"
& $tauri dev -- --no-default-features
exit $LASTEXITCODE

<#
SMASH-IT-OUT fork of RustDesk: build the Android APK and the Windows EXE.

BuildBot on Blackbox runs this on every push to master (recipe "rustdesk", low priority):
    powershell -ExecutionPolicy Bypass -File smash\build.ps1 -OutDir out
Output: out\rustdesk-V1.<n>.apk (phone, arm64) and out\rustdesk-V1.<n>.exe (PC, portable;
it offers to install itself). <n> = git rev-list --count HEAD.

How:
- Android (and the Flutter-Rust bridge both builds need) are built on Linux, in Docker:
  smash\linux\Dockerfile + smash\linux\build-android.sh. Toolchains live in the Docker
  volume "rustdesk-tools"; the APK signing key lives on Blackbox's disk in
  <Tools>\keys (made once, never to be lost: every APK must be signed with it).
- Windows is built natively, the way upstream's CI does it (flutter-build.yml):
  Rust 1.75, LLVM 15.0.6, Flutter 3.24.5 with RustDesk's own engine, vcpkg
  x64-windows-static, then build.py --portable --flutter --hwcodec --vram.
  Visual Studio 2022 (or Build Tools) with the C++ workload must be installed.

Toolchains are kept in -Tools (default %LOCALAPPDATA%\BuildBotTools\rustdesk), outside
the checkout, so `git clean` never removes them. The first build takes hours (vcpkg).
#>
param(
    [string]$OutDir = "out",
    [ValidateSet("all", "android", "windows")][string]$Only = "all",
    [string]$Tools = $(if ($env:RUSTDESK_TOOLS) { $env:RUSTDESK_TOOLS } else { Join-Path $env:LOCALAPPDATA "BuildBotTools\rustdesk" })
)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # Invoke-WebRequest is 10x slower with the progress bar

$Repo = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not [IO.Path]::IsPathRooted($OutDir)) { $OutDir = Join-Path $Repo $OutDir }
New-Item -ItemType Directory -Force -Path $OutDir, $Tools, (Join-Path $Tools "keys") | Out-Null
$Count = (git -C $Repo rev-list --count HEAD).Trim()
$Version = "V1.$Count"
# Baked into the app (option_env!) for its update check (src/smash_update.rs) and
# self-install (libs/portable/src/smash_install.rs). BuildBot also sets
# APP_UPDATE_TOKEN and APP_UPDATE_REPO; they reach cargo by inheritance and the
# container by name only (-e NAME), so the token never appears in a command line.
$env:SMASH_BUILD_NUMBER = $Count

# The same versions as upstream's CI (.github/workflows/flutter-build.yml).
$RustVersion = "1.75"
$LlvmVersion = "15.0.6"
$FlutterVersion = "3.24.5"
$EngineSha256 = "ec8cabf36ee4ff24c8d98de25b00e70781eb03876265aee84d0fe554a110036e"
$VcpkgCommit = ((Select-String -Path (Join-Path $Repo ".github\workflows\flutter-build.yml") -Pattern 'VCPKG_COMMIT_ID: "([0-9a-f]+)"' | Select-Object -First 1).Matches[0].Groups[1].Value)

function Log($msg) { Write-Host ("[{0}] {1}" -f (Get-Date -Format HH:mm:ss), $msg) }
function Run($exe, [string[]]$argv, [string]$cwd = $Repo) {
    Push-Location $cwd
    try {
        & $exe @argv
        if ($LASTEXITCODE -ne 0) { throw "$exe $($argv -join ' ') failed (exit $LASTEXITCODE)" }
    } finally { Pop-Location }
}
function Download($url, $file, $sha256 = "") {
    Log "download $url"
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $file
    if ($sha256 -and (Get-FileHash $file -Algorithm SHA256).Hash -ne $sha256.ToUpper()) { throw "${file}: SHA-256 mismatch" }
}

# Line endings: Git for Windows checks text files out with CRLF, and the shell scripts,
# patches and pubspec.lock the Linux build uses must keep LF. Check out with LF once.
function Use-LfCheckout {
    if ((git -C $Repo config core.autocrlf) -ne "false") {
        Log "checkout: switching the workspace to LF line endings"
        git -C $Repo config core.autocrlf false
        git -C $Repo config core.eol lf
        git -C $Repo rm -q -r --cached .
        git -C $Repo reset -q --hard
    }
    Run git @("submodule", "update", "--init", "--recursive")
}

function Build-Linux([string]$what) {
    $docker = Get-Command docker -ErrorAction SilentlyContinue
    if (-not $docker) { throw "Docker is not installed or not on PATH (BuildBot's dockerhost starts Docker Desktop)" }
    Run docker @("build", "-q", "-t", "smash-rustdesk-linux", (Join-Path $Repo "smash\linux"))
    $keys = Join-Path $Tools "keys"
    Log "docker: $what"
    Run docker @("run", "--rm",
        "-v", "${Repo}:/src", "-v", "rustdesk-tools:/tools", "-v", "${keys}:/keys",
        "-e", "TOOLS=/tools", "-e", "KEYSTORE_DIR=/keys", "-e", "CARGO_TARGET_DIR=/tools/target", "-e", "ONLY=$what",
        "-e", "SMASH_BUILD_NUMBER", "-e", "APP_UPDATE_TOKEN", "-e", "APP_UPDATE_REPO",
        "smash-rustdesk-linux", "bash", "/src/smash/linux/build-android.sh", "/src/out-linux", $Version)
}

function Ensure-Rust {
    # CARGO_HOME sits on a SHORT path: cargo checks out git dependencies' submodules with its built-in git
    # (libgit2), which stops at Windows' 260-character limit. wezterm's harfbuzz submodule has a 205-character
    # file path under cargo\git\checkouts, too long below BuildBotTools (1 Jan 2027, "path too long"). Upstream's CI
    # builds from C:\Users\runneradmin\.cargo. RUSTDESK_CARGO_HOME overrides it.
    $env:CARGO_HOME = if ($env:RUSTDESK_CARGO_HOME) { $env:RUSTDESK_CARGO_HOME } else { "$env:SystemDrive\rdcargo" }
    $env:RUSTUP_HOME = Join-Path $Tools "rustup"
    $env:PATH = "$env:CARGO_HOME\bin;$env:PATH"
    # Fetches go through the git command line with core.longpaths too, for this process only (never the PC's own
    # git config).
    $env:CARGO_NET_GIT_FETCH_WITH_CLI = "true"
    $env:GIT_CONFIG_COUNT = "1"; $env:GIT_CONFIG_KEY_0 = "core.longpaths"; $env:GIT_CONFIG_VALUE_0 = "true"
    if (-not (Test-Path "$env:CARGO_HOME\bin\rustup.exe")) {
        $init = Join-Path $Tools "rustup-init.exe"
        Download "https://static.rust-lang.org/rustup/dist/x86_64-pc-windows-msvc/rustup-init.exe" $init
        Run $init @("-y", "--no-modify-path", "--default-toolchain", "none", "--profile", "minimal")
        Remove-Item $init
    }
    Run rustup @("toolchain", "install", $RustVersion, "--profile", "minimal", "-c", "rustfmt")
    Run rustup @("default", $RustVersion)
}

function Ensure-Llvm {
    $dir = Join-Path $Tools "llvm-$LlvmVersion"
    if (-not (Test-Path "$dir\bin\libclang.dll")) {
        $exe = Join-Path $Tools "llvm.exe"
        Download "https://github.com/llvm/llvm-project/releases/download/llvmorg-$LlvmVersion/LLVM-$LlvmVersion-win64.exe" $exe
        # NSIS installer: /S silent, /D=<dir> must come last and unquoted. No admin needed for a user folder.
        $p = Start-Process -FilePath $exe -ArgumentList "/S", "/D=$dir" -Wait -PassThru
        Remove-Item $exe
        if (-not (Test-Path "$dir\bin\libclang.dll")) { throw "LLVM install failed (exit $($p.ExitCode))" }
    }
    $env:LIBCLANG_PATH = "$dir\bin"
    $env:PATH = "$dir\bin;$env:PATH"
}

function Ensure-Flutter {
    $dir = Join-Path $Tools "flutter-$FlutterVersion"
    if (-not (Test-Path "$dir\bin\flutter.bat")) {
        $zip = Join-Path $Tools "flutter.zip"
        Download "https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_$FlutterVersion-stable.zip" $zip
        $tmp = Join-Path $Tools "flutter-unzip"
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
        Expand-Archive $zip -DestinationPath $tmp
        Move-Item (Join-Path $tmp "flutter") $dir
        Remove-Item -Recurse -Force $tmp, $zip
        git config --global --add safe.directory ($dir -replace '\\', '/')
        Run git @("apply", (Join-Path $Repo ".github\patches\flutter_3.24.4_dropdown_menu_enableFilter.diff")) $dir
    }
    $env:PATH = "$dir\bin;$env:PATH"
    # Flutter 3.24 tells CMake "Visual Studio 16 2019" for every Visual Studio that is not 2022, so a PC with only
    # Visual Studio 2026 (version 18, as Blackbox has) fails with "could not find any instance of Visual Studio"
    # (1 Jan 2027). Flutter's own master maps 18 to "Visual Studio 18 2026": add that line, then delete the tool's
    # snapshot so flutter rebuilds it. Runs once; a fresh checkout gets it again.
    $vsDart = Join-Path $dir "packages\flutter_tools\lib\src\windows\visual_studio.dart"
    $src = [IO.File]::ReadAllText($vsDart)
    if (-not $src.Contains("Visual Studio 18 2026")) {
        $src = $src.Replace("      17 => 'Visual Studio 17 2022',", "      18 => 'Visual Studio 18 2026',`n      17 => 'Visual Studio 17 2022',")
        if (-not $src.Contains("Visual Studio 18 2026")) { throw "could not add Visual Studio 2026 to $vsDart" }
        [IO.File]::WriteAllText($vsDart, $src)
        Remove-Item -Force (Join-Path $dir "bin\cache\flutter_tools.snapshot"), (Join-Path $dir "bin\cache\flutter_tools.stamp") -ErrorAction SilentlyContinue
        Log "flutter: taught Flutter $FlutterVersion the Visual Studio 2026 CMake generator"
    }
    $stamp = Join-Path $dir "rustdesk-engine.stamp"
    if ((Get-Content $stamp -ErrorAction SilentlyContinue) -ne $EngineSha256) {
        Run flutter @("config", "--no-analytics")
        Run flutter @("precache", "--windows")
        # RustDesk ships its own Windows engine build (flutter/flutter#155685).
        $zip = Join-Path $Tools "windows-x64-release.zip"
        Download "https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip" $zip $EngineSha256
        $tmp = Join-Path $Tools "engine-unzip"
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
        Expand-Archive $zip -DestinationPath $tmp
        Copy-Item -Force -Recurse "$tmp\*" "$dir\bin\cache\artifacts\engine\windows-x64-release\"
        Remove-Item -Recurse -Force $tmp, $zip
        Set-Content $stamp $EngineSha256
    }
}

function Ensure-Vcpkg {
    $env:VCPKG_ROOT = Join-Path $Tools "vcpkg"
    if (-not (Test-Path "$env:VCPKG_ROOT\.git")) { Run git @("clone", "-q", "https://github.com/microsoft/vcpkg", $env:VCPKG_ROOT) $Tools }
    if ((git -C $env:VCPKG_ROOT rev-parse HEAD) -ne $VcpkgCommit) {
        Run git @("fetch", "-q", "origin") $env:VCPKG_ROOT
        Run git @("checkout", "-q", $VcpkgCommit) $env:VCPKG_ROOT
        Remove-Item -Force "$env:VCPKG_ROOT\vcpkg.exe" -ErrorAction SilentlyContinue
    }
    if (-not (Test-Path "$env:VCPKG_ROOT\vcpkg.exe")) { Run "$env:VCPKG_ROOT\bootstrap-vcpkg.bat" @("-disableMetrics") $env:VCPKG_ROOT }
    Log "vcpkg: x64-windows-static libraries (the first build takes a long time)"
    $env:VCPKG_DEFAULT_HOST_TRIPLET = "x64-windows-static"
    Run "$env:VCPKG_ROOT\vcpkg.exe" @("install", "--triplet", "x64-windows-static", "--x-install-root=$env:VCPKG_ROOT\installed")
}

function Use-VisualStudio {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $vswhere)) { throw "Visual Studio 2022 (or its Build Tools) with C++ is not installed" }
    $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $vs) { throw "Visual Studio is installed without the C++ tools (Desktop development with C++)" }
    $ver = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationVersion
    $script:VsMajor = [int](($ver -split '\.')[0])
    Log "Visual Studio: $vs"
}

function Use-PythonShims {
    # build.py calls `python3` and `pip3`, which a Windows Python does not always provide.
    $py = if ($env:BUILDBOT_PYTHON) { $env:BUILDBOT_PYTHON } else { (Get-Command python -ErrorAction Stop).Source }
    $shim = Join-Path $Tools "shims"
    New-Item -ItemType Directory -Force -Path $shim | Out-Null
    Set-Content (Join-Path $shim "python3.cmd") "@`"$py`" %*" -Encoding ASCII
    Set-Content (Join-Path $shim "pip3.cmd") "@`"$py`" -m pip %*" -Encoding ASCII
    $env:PATH = "$shim;$env:PATH"
}

function Build-Windows {
    Use-VisualStudio
    Ensure-Rust; Ensure-Llvm; Ensure-Flutter; Ensure-Vcpkg; Use-PythonShims
    if (-not (Test-Path (Join-Path $Repo "flutter\lib\generated_bridge.dart"))) { Build-Linux "bridge" }
    Run flutter @("pub", "get", "--enforce-lockfile") (Join-Path $Repo "flutter")
    Get-ChildItem $Repo -Filter "rustdesk-*-install.exe" | Remove-Item -Force
    # A CMake build folder remembers its generator and refuses another one. Builds before PR #13 left
    # "Visual Studio 16 2019" in flutter\build\windows (1 Jan 2027), and `git clean` keeps that ignored folder.
    # Drop a cache that names a generator other than the one Flutter uses now.
    $want = if ($script:VsMajor -ge 18) { "Visual Studio 18 2026" } else { "Visual Studio 17 2022" }
    Get-ChildItem (Join-Path $Repo "flutter\build\windows") -Recurse -Filter "CMakeCache.txt" -ErrorAction SilentlyContinue |
        Where-Object { -not (Select-String -Path $_.FullName -SimpleMatch "CMAKE_GENERATOR:INTERNAL=$want" -Quiet) } |
        ForEach-Object {
            Log "windows: removing the CMake cache in $($_.DirectoryName) (made for another Visual Studio)"
            Remove-Item -Force $_.FullName
            Remove-Item -Recurse -Force (Join-Path $_.DirectoryName "CMakeFiles") -ErrorAction SilentlyContinue
        }
    Log "windows: build.py --portable --flutter --hwcodec --vram"
    Run python3 @("build.py", "--portable", "--flutter", "--hwcodec", "--vram")
    $exe = Get-ChildItem $Repo -Filter "rustdesk-*-install.exe" | Select-Object -First 1
    if (-not $exe) { throw "build.py made no rustdesk-*-install.exe" }
    Copy-Item -Force $exe.FullName (Join-Path $OutDir "rustdesk-$Version.exe")
    Log "EXE: $OutDir\rustdesk-$Version.exe"
}

Use-LfCheckout
if ($Only -in @("all", "android")) {
    Build-Linux "all"
    Copy-Item -Force (Join-Path $Repo "out-linux\rustdesk-$Version.apk") (Join-Path $OutDir "rustdesk-$Version.apk")
    Log "APK: $OutDir\rustdesk-$Version.apk"
}
if ($Only -in @("all", "windows")) { Build-Windows }
Log "done: $Version"

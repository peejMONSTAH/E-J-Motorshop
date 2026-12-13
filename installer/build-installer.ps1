$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$releaseRoot = Join-Path $projectRoot 'build/windows/x64/runner/Release'
$requiredFiles = @('motorshop.exe', 'flutter_windows.dll', 'sqlite3.dll', 'pdfium.dll', 'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/assets/branding/ej-moto-clinic-logo.png')
foreach ($relativeFile in $requiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $releaseRoot $relativeFile) -PathType Leaf)) {
        throw "Release file is missing: $relativeFile. Build the Windows release first."
    }
}
$compiler = Join-Path $env:LOCALAPPDATA 'Programs/Inno Setup 6/ISCC.exe'
if (-not (Test-Path -LiteralPath $compiler)) {
    $compilerCommand = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($null -eq $compilerCommand) { throw 'Install Inno Setup 6 before building this installer.' }
    $compiler = $compilerCommand.Source
}
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio C++ redistributables were not found.' }
$visualStudio = & $vswhere -latest -products '*' -property installationPath
$redistRoot = Join-Path $visualStudio 'VC/Redist/MSVC'
$runtime = Get-ChildItem -LiteralPath $redistRoot -Directory |
    Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending |
    ForEach-Object { Join-Path $_.FullName 'vc_redist.x64.exe' } |
    Where-Object { Test-Path -LiteralPath $_ } |
    Select-Object -First 1
if (-not $runtime) { throw 'The Microsoft x64 Visual C++ redistributable is missing.' }
$signature = Get-AuthenticodeSignature -LiteralPath $runtime
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Microsoft Corporation') {
    throw 'The Microsoft runtime signature could not be verified.'
}
$prerequisiteRoot = Join-Path $projectRoot 'build/installer/prerequisites'
New-Item -ItemType Directory -Path $prerequisiteRoot -Force | Out-Null
Copy-Item -LiteralPath $runtime -Destination (Join-Path $prerequisiteRoot 'vc_redist.x64.exe') -Force
& $compiler (Join-Path $PSScriptRoot 'motorshop.iss')
if ($LASTEXITCODE -ne 0) { throw "Installer compiler failed with exit code $LASTEXITCODE" }
$outputRoot = Join-Path (Split-Path $projectRoot -Parent) 'outputs/ej-moto-clinic-installer'
$installer = Join-Path $outputRoot 'EJ-Moto-Clinic-Setup-1.0.0-x64.exe'
Get-Item -LiteralPath $installer | Select-Object FullName, Length, LastWriteTime

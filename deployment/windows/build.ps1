param(
    [string]$Postgres = '.local/postgresql/pgsql',
    [string]$Dependencies = 'backend/venv/Lib/site-packages',
    [string]$Output = 'output/windows-installer'
)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '../..')
$outputDir = New-Item -ItemType Directory -Force $Output
$stage = New-Item -ItemType Directory (Join-Path $outputDir.FullName ([guid]::NewGuid().ToString()))
$root = $stage.FullName

function Copy-Tree($source, $destination, [string[]]$exclude = @()) {
    $options = @('/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/XD', '__pycache__') + $exclude
    & robocopy (Resolve-Path $source).Path $destination @options
    if ($LASTEXITCODE -ge 8) { throw "Failed to copy $source" }
}

$python = & python -c 'import sys; print(sys.base_prefix)'
Copy-Tree (Join-Path $python 'Lib') "$root/python/Lib" @('site-packages', 'test', 'ensurepip')
Copy-Tree (Join-Path $python 'DLLs') "$root/python/DLLs"
Copy-Item -Path "$python/python.exe","$python/*.dll","$python/LICENSE.txt" -Destination "$root/python"
Copy-Tree $Dependencies "$root/python/Lib/site-packages"
foreach ($folder in @('bin', 'lib', 'share')) {
    Copy-Tree (Join-Path $Postgres $folder) "$root/postgres/$folder"
}
foreach ($file in (& git ls-files backend/app backend/alembic_postgresql backend/alembic.ini ':(glob)backend/*.py')) {
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        $target = Join-Path $root $file
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath $file -Destination $target
    }
}
Copy-Tree 'frontend/dist' "$root/web"
New-Item -ItemType Directory "$root/launcher" | Out-Null
Copy-Item "$PSScriptRoot/start.py","$PSScriptRoot/serve.py" "$root/launcher"
Copy-Item "$PSScriptRoot/BusinessSuite.cmd" $root

$payload = Join-Path $outputDir.FullName 'payload.zip'
& python "$PSScriptRoot/archive.py" $payload $root
if ($LASTEXITCODE) { throw 'Payload compression failed' }
$installer = Join-Path $outputDir.FullName 'BusinessSuite-Setup.exe'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
& $compiler /nologo /target:winexe /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll "/resource:$payload,payload.zip" "/out:$installer" "$PSScriptRoot/Installer.cs"
if ($LASTEXITCODE) { throw 'Installer compilation failed' }
Write-Output $installer

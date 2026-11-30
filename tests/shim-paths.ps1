# Exercise the production proxy with the drive paths emitted by Cursor on Windows.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$tempDir = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$root = Join-Path $tempDir ('unica-shim-paths-' + [guid]::NewGuid().ToString('N'))
$names = 'UNICA_RUNTIME_CACHE_DIR', 'UNICA_PROVIDER_STATE_DIR', 'CLAUDE_PROJECT_DIR'
$saved = @{}
foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
try {
    New-Item -ItemType Directory -Path $root | Out-Null
    $shim = Join-Path $root 'shim.exe'
    $csc = Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
    & $csc /nologo /target:exe /reference:System.Web.Extensions.dll "/out:$shim" (Join-Path $repo 'templates/cursor-shim.cs')
    if ($LASTEXITCODE) { throw 'Failed to compile the Cursor shim' }
    $probe = Join-Path $root 'probe.ps1'
    [IO.File]::WriteAllText($probe, '@($env:UNICA_RUNTIME_CACHE_DIR, $env:UNICA_PROVIDER_STATE_DIR, $env:CLAUDE_PROJECT_DIR) | ConvertTo-Json -Compress')
    $env:UNICA_RUNTIME_CACHE_DIR = '/c:/test/cache'
    $env:UNICA_PROVIDER_STATE_DIR = '\d:\test\state'
    $env:CLAUDE_PROJECT_DIR = '\\server\share\project'
    $json = '' | & $shim powershell.exe -NoProfile -ExecutionPolicy Bypass -File $probe
    if ($LASTEXITCODE) { throw "Child process failed: $LASTEXITCODE" }
    $paths = $json | ConvertFrom-Json
    if ($paths[0] -ne 'c:/test/cache' -or $paths[1] -ne 'd:\test\state' -or $paths[2] -ne '\\server\share\project') {
        throw "Unexpected Windows paths received by the child: $json"
    }
    Write-Host 'Cursor shim child paths: ok'
}
finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($root)) -eq $tempDir -and (Test-Path -LiteralPath $root)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}

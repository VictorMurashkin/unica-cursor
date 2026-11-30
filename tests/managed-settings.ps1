# Offline checks for settings shared with the user and other Cursor integrations.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$root = Join-Path $temp ('unica-settings-test-' + [guid]::NewGuid().ToString('N'))
$savedProfile = $env:USERPROFILE
$failures = New-Object 'System.Collections.Generic.List[string]'
function Check([bool]$Condition, [string]$Message) {
    if (-not $Condition) { $failures.Add($Message) }
}

try {
    New-Item -ItemType Directory -Path $root | Out-Null
    $env:USERPROFILE = $root
    . (Join-Path $repo 'unica-cursor.ps1') status -Path $root

    $foreignHook = 'powershell -File C:/team/hooks/unica-workspace.ps1'
    Write-JsonFile $HooksJson @{ version = 1; hooks = @{ workspaceOpen = @(@{ command = $foreignHook }) } }
    Check (-not (Test-HookRegistered)) 'status mistook another hook for the adapter'
    Register-Hook
    Register-Hook
    $commands = @((Read-JsonFile $HooksJson).hooks.workspaceOpen.command)
    Check ($commands.Count -eq 2 -and $commands -contains $foreignHook -and $commands -contains $script:HookCommand) 'registration lost a hook or duplicated the adapter'
    Unregister-Hook
    Check ((Read-JsonFile $HooksJson).hooks.workspaceOpen.command -eq $foreignHook) 'unregistration lost the other hook'

    $Path = Join-Path $root 'project'
    $mcp = Get-ProjectMcpFile $Path
    $marker = Get-MarkerFile $Path
    $foreignServer = '{"mcpServers":{"unica":{"command":"C:/team/bin/unica-bootstrap.exe"},"other":{"command":"other"}}}'
    Write-TextFile $mcp $foreignServer
    Save-Active 'fixture' ''
    $stateFile = Join-Path $InstallsDir 'fixture/.unica-cursor-state.json'
    Write-JsonFile $stateFile @{ mcpMode = 'project' }
    $NoWorkspaceConfig = $true
    $NoRule = $true
    $conflict = $null
    try { Invoke-Enable } catch { $conflict = $_.Exception.Message }
    Check ($conflict -like '*-Force*') 'enable did not report the server conflict'
    Check (-not (Test-Path -LiteralPath $marker)) 'failed enable left an activation marker'
    Check ((Read-TextFile $mcp) -ceq $foreignServer) 'enable overwrote the foreign server'
    Write-TextFile $mcp $foreignServer
    Invoke-Disable
    Check ((Read-TextFile $mcp) -ceq $foreignServer) 'disable changed the foreign server'

    $Force = $true
    Invoke-Enable
    $Force = $false
    Invoke-Enable
    Check ((Read-TextFile "$mcp.bak") -ceq $foreignServer) 'repeated enable lost the backup of the replaced server'
    Invoke-Disable
    $servers = (Read-JsonFile $mcp).mcpServers
    Check (-not $servers.unica -and $servers.other.command -eq 'other') 'disable did not remove only the managed server'
    foreach ($relativeExe in 'cursor\unica-cursor-shim.exe', 'bootstrap\bin\win-x64\unica-bootstrap.exe') {
        foreach ($currentDir in $CurrentLink, '${userHome}\.cursor\unica\current') {
            Check (Test-OurServerEntry @{ command = "$currentDir\$relativeExe" }) "unrecognized managed command $currentDir\$relativeExe"
        }
    }

    $rule = Get-RuleFile $Path
    $header = "---`r`ndescription: Team rule`r`nalwaysApply: false`r`n---`r`n"
    foreach ($original in $header, ($header + "`r`n    first`r`n`r`n`r`n    second  ")) {
        Write-TextFile $rule $original
        $null = Set-ProjectRule $Path
        $null = Set-ProjectRule $Path
        $null = Remove-ProjectRule $Path
        Check ((Test-Path -LiteralPath $rule) -and (Read-TextFile $rule) -ceq $original) 'rule round trip lost custom metadata or formatting'
    }
    Remove-Item -LiteralPath $rule -Force -ErrorAction SilentlyContinue
    $null = Set-ProjectRule $Path
    $null = Remove-ProjectRule $Path
    Check (-not (Test-Path -LiteralPath $rule)) 'disable left the unmodified adapter rule'
    if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }
    Write-Host 'managed settings tests passed'
}
finally {
    $env:USERPROFILE = $savedProfile
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($root)) -eq $temp -and (Test-Path -LiteralPath $root)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}

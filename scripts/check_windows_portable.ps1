#requires -Version 5.1
# SPDX-License-Identifier: GPL-3.0-or-later
[CmdletBinding()]
param([string]$ArchiveDirectory = 'dist', [switch]$RequireImporter)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Test-EcadMcpCli {
    param([Parameter(Mandatory = $true)][string]$Path)
    $start = [Diagnostics.ProcessStartInfo]::new($Path, 'mcp')
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.WorkingDirectory = Split-Path -Parent $Path
    $start.EnvironmentVariables.Remove('OPEN_ECAD_PAIR_CODE')
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $cli = [Diagnostics.Process]::Start($start)
    try {
        $output = $cli.StandardOutput.ReadToEndAsync()
        $cli.StandardInput.WriteLine('{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}')
        $cli.StandardInput.Close()
        if (-not $cli.WaitForExit(20000)) {
            $cli.Kill()
            throw 'MCP CLI timed out.'
        }
        if ($cli.ExitCode -ne 0) { throw "MCP CLI exited with code $($cli.ExitCode)." }
        $reply = $output.Result | ConvertFrom-Json
        $tools = @($reply.result.tools | ForEach-Object { $_.name })
        if ($reply.jsonrpc -ne '2.0' -or $reply.id -ne 1 -or
            'editor_status' -notin $tools -or 'propose_actions' -notin $tools -or 'proposal_status' -notin $tools) {
            throw 'The packaged MCP CLI did not advertise the live editor tools.'
        }
        Write-Host "Portable MCP stdio passed: $($tools.Count) tools."
    } finally { $cli.Dispose() }
}

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'This startup check requires Windows.'
}
$archives = @(Get-ChildItem -LiteralPath $ArchiveDirectory -Filter '*.zip' -File)
if ($archives.Count -ne 1) { throw 'Expected exactly one portable ZIP.' }
$archive = $archives[0]
$expectedHash = ((Get-Content -LiteralPath ($archive.FullName + '.sha256') -Raw).Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $archive.FullName -Algorithm SHA256).Hash -ne $expectedHash) {
    throw 'Portable ZIP checksum does not match.'
}
$smokeRoot = Join-Path ([IO.Path]::GetTempPath()) ('open-ecad-smoke-' + [guid]::NewGuid().ToString('N'))
$process = $null
$previousLocalAppData = $env:LOCALAPPDATA
$previousAppData = $env:APPDATA
try {
    New-Item -ItemType Directory -Path $smokeRoot | Out-Null
    Expand-Archive -LiteralPath $archive.FullName -DestinationPath $smokeRoot
    $executables = @(Get-ChildItem -LiteralPath $smokeRoot -Recurse -File -Filter '*.exe')
    Write-Host "Portable ZIP executables: $($executables.Name -join ', ')"
    $editors = @($executables | Where-Object { $_.Name -eq 'open_ecad.exe' })
    if ($editors.Count -ne 1) { throw 'Expected exactly one Open ECAD editor.' }
    $exe = $editors[0]
    foreach ($program in $executables) {
        if ($program.DirectoryName -ne $exe.DirectoryName -or
            $program.Name -notin @('open_ecad.exe', 'open_ecad_cli.exe', 'oecad-import.exe')) {
            throw "Unexpected executable in portable ZIP: $($program.Name)"
        }
    }
    $cliPath = Join-Path $exe.DirectoryName 'open_ecad_cli.exe'
    if (-not (Test-Path -LiteralPath $cliPath -PathType Leaf)) { throw 'MCP CLI missing from portable ZIP.' }
    Test-EcadMcpCli -Path $cliPath
    if ($RequireImporter) {
        $importer = Join-Path $exe.DirectoryName 'oecad-import.exe'
        if (-not (Test-Path -LiteralPath (Join-Path $exe.DirectoryName 'licenses/oecad-import-LICENSE.txt') -PathType Leaf)) {
            throw 'EDZ converter licenses missing from portable ZIP.'
        }
        $json = Join-Path $smokeRoot 'import.json'
        $probe = Start-Process -FilePath $importer -RedirectStandardOutput $json -PassThru -Wait
        $response = Get-Content -LiteralPath $json -Raw | ConvertFrom-Json
        if ($probe.ExitCode -ne 2 -or $response.version -ne 1 -or $response.code -ne 'usage') {
            throw 'EDZ converter startup check failed.'
        }
    }
    $env:LOCALAPPDATA = Join-Path $smokeRoot 'profile-local'
    $env:APPDATA = Join-Path $smokeRoot 'profile-roaming'
    New-Item -ItemType Directory -Path $env:LOCALAPPDATA, $env:APPDATA | Out-Null
    $process = Start-Process -FilePath $exe.FullName -WorkingDirectory $exe.DirectoryName -PassThru
    $deadline = [DateTime]::UtcNow.AddSeconds(45)
    do {
        Start-Sleep -Milliseconds 500
        $process.Refresh()
        if ($process.HasExited) { throw "Open ECAD exited during startup: $($process.ExitCode)." }
        if ($process.MainWindowHandle -ne [IntPtr]::Zero -and $process.MainWindowTitle -eq 'Open ECAD') { break }
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($process.MainWindowHandle -eq [IntPtr]::Zero -or $process.MainWindowTitle -ne 'Open ECAD') {
        throw 'Open ECAD did not show its main window within 45 seconds.'
    }
    Start-Sleep -Seconds 5
    $process.Refresh()
    if ($process.HasExited -or -not $process.Responding) { throw 'Open ECAD failed the startup responsiveness check.' }
    Write-Host "Portable startup passed: $($process.MainWindowTitle), extracted from $($archive.Name)."
} finally {
    if ($null -ne $process) {
        if (-not $process.HasExited) {
            Stop-Process -Id $process.Id -Force
            [void]$process.WaitForExit(10000)
        }
        $process.Dispose()
    }
    $env:LOCALAPPDATA = $previousLocalAppData
    $env:APPDATA = $previousAppData
    if (Test-Path -LiteralPath $smokeRoot) { Remove-Item -LiteralPath $smokeRoot -Recurse -Force }
}

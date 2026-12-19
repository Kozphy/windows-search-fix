# Repair-WindowsSearch.ps1
# Diagnose and repair Windows 11 Search panel: opens + typing works but no results.
# Safe by default. Indexer rebuild requires -RebuildIndex.

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('Diagnose', 'Repair', 'RepairSoft', 'RebuildIndex', 'All')]
    [string]$Action = 'Repair',
    [switch]$ForceRebuildIndex
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$scriptRoot = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptRoot)) {
    $scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
}
if ([string]::IsNullOrWhiteSpace($scriptRoot)) {
    $scriptRoot = (Get-Location).Path
}
# Allow script living in scripts\ subfolder
$root = $scriptRoot
if ((Split-Path -Leaf $root) -eq 'scripts') {
    $root = Split-Path -Parent $root
}
$logDir = Join-Path $root 'logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$logFile = Join-Path $logDir "search_repair_$stamp.log"
$resultJson = Join-Path $logDir "search_repair_$stamp.json"

$result = [ordered]@{
    timestamp           = (Get-Date).ToString('o')
    action              = $Action
    wsearch_running     = $null
    searchhost_running  = $null
    systemindex_ok      = $null
    systemindex_hits    = 0
    notepad_found       = $null
    bingsearch_ok       = $null
    webview2_ok         = $null
    bing_reachable      = $null
    likely_layer        = 'unknown'
    before              = $null
    after               = $null
    failed_checks       = @()
    actions_taken       = New-Object System.Collections.Generic.List[string]
    success             = $false
    message             = ''
    log_file            = $logFile
    json_file           = $resultJson
}

function Write-Log([string]$Message, [string]$Level = 'INFO') {
    $line = '[{0}] [{1}] {2}' -f (Get-Date).ToString('o'), $Level, $Message
    Add-Content -Path $logFile -Value $line -Encoding UTF8
    Write-Host $line
}

function Test-SystemIndex {
    param(
        [string]$Query = 'SELECT TOP 5 System.ItemNameDisplay FROM SYSTEMINDEX'
    )
    $out = [ordered]@{ Ok = $false; Hits = 0; Error = $null; Samples = @() }
    try {
        $conn = New-Object -ComObject ADODB.Connection
        $conn.Open("Provider=Search.CollatorDSO;Extended Properties='Application=Windows'")
        $rs = New-Object -ComObject ADODB.Recordset
        $rs.Open($Query, $conn)
        while (-not $rs.EOF -and $out.Samples.Count -lt 5) {
            $out.Samples += [string]$rs.Fields.Item(0).Value
            $out.Hits++
            $rs.MoveNext()
        }
        $rs.Close()
        $conn.Close()
        $out.Ok = ($out.Hits -gt 0)
    }
    catch {
        $out.Error = $_.Exception.Message
        $out.Ok = $false
    }
    return $out
}

function Test-NotepadIndexed {
    $queries = @(
        "SELECT TOP 5 System.ItemNameDisplay FROM SYSTEMINDEX WHERE System.FileName LIKE 'notepad%'",
        "SELECT TOP 5 System.ItemNameDisplay FROM SYSTEMINDEX WHERE System.ItemNameDisplay LIKE 'Notepad%'"
    )
    foreach ($q in $queries) {
        $hit = Test-SystemIndex -Query $q
        if ($hit.Ok) { return $hit }
    }
    return [ordered]@{ Ok = $false; Hits = 0; Error = $null; Samples = @() }
}

function Get-Snapshot {
    return [ordered]@{
        wsearch_running    = $result.wsearch_running
        searchhost_running = $result.searchhost_running
        systemindex_ok     = $result.systemindex_ok
        systemindex_hits   = $result.systemindex_hits
        notepad_found      = $result.notepad_found
        bingsearch_ok      = $result.bingsearch_ok
        webview2_ok        = $result.webview2_ok
        bing_reachable     = $result.bing_reachable
        likely_layer       = $result.likely_layer
    }
}

function Get-Diagnosis {
    Write-Log 'Running diagnosis'

    $svc = Get-Service WSearch -ErrorAction SilentlyContinue
    $result.wsearch_running = ($svc -and $svc.Status -eq 'Running')
    Write-Log ("WSearch: status={0} start={1}" -f $(if ($svc) { $svc.Status } else { 'missing' }), $(if ($svc) { $svc.StartType } else { 'n/a' }))

    $sh = Get-Process SearchHost -ErrorAction SilentlyContinue
    $result.searchhost_running = [bool]$sh
    Write-Log ("SearchHost running: {0}" -f $result.searchhost_running)

    $idx = Test-SystemIndex
    $result.systemindex_ok = [bool]$idx.Ok
    $result.systemindex_hits = [int]$idx.Hits
    Write-Log ("SYSTEMINDEX ok={0} hits={1}" -f $idx.Ok, $idx.Hits)
    if ($idx.Error) { Write-Log ("SYSTEMINDEX error: {0}" -f $idx.Error) 'WARN' }
    foreach ($s in $idx.Samples) { Write-Log ("  sample: {0}" -f $s) }

    $notepad = Test-NotepadIndexed
    $result.notepad_found = [bool]$notepad.Ok
    Write-Log ("Notepad indexed: {0} hits={1}" -f $notepad.Ok, $notepad.Hits)

    $bing = Get-AppxPackage -Name 'Microsoft.BingSearch' -ErrorAction SilentlyContinue
    $result.bingsearch_ok = ($bing -and $bing.Status -eq 'Ok')
    Write-Log ("BingSearch: present={0} version={1} status={2}" -f [bool]$bing, $(if ($bing) { $bing.Version } else { '-' }), $(if ($bing) { $bing.Status } else { '-' }))

    $wv = $null
    $wvKeys = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    )
    foreach ($wvKey in $wvKeys) {
        if (Test-Path $wvKey) {
            $candidate = (Get-ItemProperty $wvKey -ErrorAction SilentlyContinue).pv
            if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                $wv = $candidate
                break
            }
        }
    }
    $result.webview2_ok = -not [string]::IsNullOrWhiteSpace($wv)
    Write-Log ("WebView2 runtime: {0}" -f $(if ($wv) { $wv } else { 'not found' }))

    try {
        $r = Invoke-WebRequest -Uri 'https://www.bing.com' -Method Head -TimeoutSec 8 -UseBasicParsing
        $result.bing_reachable = ($r.StatusCode -ge 200 -and $r.StatusCode -lt 400)
        Write-Log ("bing.com HTTP {0}" -f $r.StatusCode)
    }
    catch {
        $result.bing_reachable = $false
        Write-Log ("bing.com unreachable: {0}" -f $_.Exception.Message) 'WARN'
    }

    # Classify
    if (-not $result.wsearch_running) {
        $result.likely_layer = 'WSearch service stopped'
    }
    elseif (-not $result.systemindex_ok) {
        $result.likely_layer = 'Indexer / SYSTEMINDEX broken or empty'
    }
    elseif ($result.systemindex_ok -and (-not $result.bingsearch_ok -or -not $result.webview2_ok)) {
        $result.likely_layer = 'Search UI / Bing WebView package or runtime'
    }
    elseif ($result.systemindex_ok) {
        $result.likely_layer = 'Search UI / Bing WebView layer (indexer healthy; panel can show empty results)'
    }
    Write-Log ("Likely layer: {0}" -f $result.likely_layer)
    return $result
}

function Wait-SearchHost {
    param([int]$Seconds = 8)
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        if (Get-Process SearchHost -ErrorAction SilentlyContinue) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return [bool](Get-Process SearchHost -ErrorAction SilentlyContinue)
}

function Get-FailedChecks {
    $failed = New-Object System.Collections.Generic.List[string]
    if (-not $result.wsearch_running) { $failed.Add('WSearch service is not running') }
    if (-not $result.searchhost_running) { $failed.Add('SearchHost is not running') }
    if (-not $result.systemindex_ok) { $failed.Add('SYSTEMINDEX returned no hits') }
    if (-not $result.bingsearch_ok) { $failed.Add('BingSearch package is missing or unhealthy') }
    if (-not $result.webview2_ok) { $failed.Add('WebView2 runtime was not found') }
    return @($failed)
}

function Complete-PostCheck {
    param(
        [string]$PassMessage,
        [string]$FailHint
    )
    Write-Log 'Running post-repair check'
    $null = Wait-SearchHost
    $null = Get-Diagnosis
    $result.after = Get-Snapshot
    $failed = Get-FailedChecks
    $result.failed_checks = $failed
    if ($failed.Count -eq 0) {
        $result.success = $true
        $result.message = $PassMessage
        Write-Log 'Post-check passed'
    }
    else {
        $result.success = $false
        $result.message = ('Post-check failed: {0}. {1}' -f ($failed -join '; '), $FailHint)
        Write-Log $result.message 'ERROR'
    }
}

function Restart-SearchStack {
    Write-Log 'Restarting WSearch + SearchHost'
    if ($PSCmdlet.ShouldProcess('WSearch', 'Restart-Service')) {
        try {
            Restart-Service WSearch -Force -ErrorAction Stop
            $result.actions_taken.Add('restart_WSearch')
        }
        catch {
            Write-Log ("Restart-Service WSearch failed: {0}" -f $_.Exception.Message) 'WARN'
            try {
                Stop-Service WSearch -Force -ErrorAction SilentlyContinue
                Start-Service WSearch -ErrorAction Stop
                $result.actions_taken.Add('stop_start_WSearch')
            }
            catch {
                Write-Log ("Could not start WSearch: {0}" -f $_.Exception.Message) 'ERROR'
            }
        }
    }
    Get-Process SearchHost -ErrorAction SilentlyContinue | ForEach-Object {
        if ($PSCmdlet.ShouldProcess("SearchHost PID $($_.Id)", 'Stop-Process')) {
            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
            $result.actions_taken.Add("kill_SearchHost_$($_.Id)")
        }
    }
    Start-Sleep -Seconds 2
}

function Clear-SearchCaches {
    Write-Log 'Clearing Search/Bing UI caches'
    Get-Process SearchHost -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1

    $roots = @(
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.BingSearch_8wekyb3d8bbwe\LocalState'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.BingSearch_8wekyb3d8bbwe\LocalCache'),
        (Join-Path $env:LOCALAPPDATA 'Packages\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\LocalCache'),
        (Join-Path $env:LOCALAPPDATA 'Packages\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\TempState')
    )
    foreach ($dir in $roots) {
        if (-not (Test-Path $dir)) { continue }
        Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Name -match 'EBWebView|Cache|Code Cache|GPUCache|Service Worker|WebStorage|Session Storage|TileCache|SettingsCache|SearchUnifiedTileModelCache') {
                if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove-Item')) {
                    try {
                        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop
                        Write-Log ("Removed {0}" -f $_.FullName)
                        $result.actions_taken.Add("cache_removed:$($_.Name)")
                    }
                    catch {
                        Write-Log ("Skip {0}: {1}" -f $_.Name, $_.Exception.Message) 'WARN'
                    }
                }
            }
        }
        $eb = Join-Path $dir 'EBWebView'
        if (Test-Path $eb) {
            if ($PSCmdlet.ShouldProcess($eb, 'Remove-Item')) {
                try {
                    Remove-Item -LiteralPath $eb -Recurse -Force -ErrorAction Stop
                    Write-Log 'Removed EBWebView'
                    $result.actions_taken.Add('cache_removed:EBWebView')
                }
                catch {
                    Write-Log ("EBWebView remove failed: {0}" -f $_.Exception.Message) 'WARN'
                }
            }
        }
    }
}

function Register-SearchPackages {
    Write-Log 'Re-registering BingSearch + Client.CBS'
    $names = @('Microsoft.BingSearch', 'MicrosoftWindows.Client.CBS')
    foreach ($name in $names) {
        $pkg = Get-AppxPackage -Name $name -ErrorAction SilentlyContinue
        if (-not $pkg) {
            Write-Log ("Package not installed: {0}" -f $name) 'WARN'
            continue
        }
        $manifest = Join-Path $pkg.InstallLocation 'AppxManifest.xml'
        if (-not (Test-Path $manifest)) {
            Write-Log ("Manifest missing for {0}" -f $name) 'WARN'
            continue
        }
        if ($PSCmdlet.ShouldProcess($manifest, 'Add-AppxPackage -Register')) {
            try {
                Add-AppxPackage -DisableDevelopmentMode -Register $manifest -ErrorAction Stop
                Write-Log ("Re-registered {0}" -f $name)
                $result.actions_taken.Add("reregister:$name")
            }
            catch {
                Write-Log ("Re-register failed {0}: {1}" -f $name, $_.Exception.Message) 'ERROR'
            }
        }
    }
}

function Start-SearchHostAgain {
    $exe = Join-Path $env:WINDIR 'SystemApps\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\SearchHost.exe'
    if (Test-Path $exe) {
        if ($PSCmdlet.ShouldProcess($exe, 'Start-Process SearchHost')) {
            Start-Process -FilePath $exe -ArgumentList '-ServerName:CortanaUI.AppXstmwaab17q5s3y22tp6apqz7a45vwv65.mca' -ErrorAction SilentlyContinue
            $result.actions_taken.Add('start_SearchHost')
            Write-Log 'Started SearchHost'
        }
    }
    else {
        Write-Log 'SearchHost.exe path not found; open Search from taskbar to relaunch' 'WARN'
    }
}

function Invoke-RebuildIndex {
    Write-Log 'Rebuilding Windows Search index (can take a long time)'
    if (-not $ForceRebuildIndex) {
        Write-Log 'Refusing RebuildIndex without -ForceRebuildIndex' 'ERROR'
        return $false
    }
    # Policy: set GatherWindowsSearchIndexing and restart; classic approach via SearchManager COM is often unavailable.
    # Use built-in: Control Panel indexing options equivalent - delete and recreate via service + known folder.
    $data = 'C:\ProgramData\Microsoft\Search\Data\Applications\Windows'
    if ($PSCmdlet.ShouldProcess('WSearch index', 'Rebuild')) {
        try {
            Stop-Service WSearch -Force -ErrorAction Stop
            $result.actions_taken.Add('stop_WSearch_for_rebuild')
        }
        catch {
            Write-Log ("Stop WSearch failed: {0}" -f $_.Exception.Message) 'ERROR'
            return $false
        }
        Start-Sleep -Seconds 2
        Get-Process SearchIndexer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

        # Mark rebuild via registry (Windows honors this on next start)
        $gm = 'HKLM:\SOFTWARE\Microsoft\Windows Search\Gathering Manager'
        if (Test-Path $gm) {
            try {
                New-ItemProperty -Path $gm -Name 'RebuildIndex' -PropertyType DWord -Value 1 -Force -ErrorAction SilentlyContinue | Out-Null
                $result.actions_taken.Add('registry_RebuildIndex=1')
            }
            catch {
                Write-Log ("Could not set RebuildIndex value: {0}" -f $_.Exception.Message) 'WARN'
            }
        }

        # Soft wipe of Windows Gather database if accessible
        if (Test-Path $data) {
            Get-ChildItem $data -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match 'Gather|Projects|\.edb|\.db' } |
                ForEach-Object {
                    try {
                        # Rename aside instead of hard delete when possible
                        $bak = "$($_.FullName).bak_$stamp"
                        if ($_.PSIsContainer) {
                            Rename-Item -LiteralPath $_.FullName -NewName (Split-Path $bak -Leaf) -ErrorAction Stop
                        }
                        else {
                            Rename-Item -LiteralPath $_.FullName -NewName (Split-Path $bak -Leaf) -ErrorAction Stop
                        }
                        Write-Log ("Renamed aside: {0}" -f $_.Name)
                        $result.actions_taken.Add("index_aside:$($_.Name)")
                    }
                    catch {
                        Write-Log ("Could not move {0}: {1}" -f $_.Name, $_.Exception.Message) 'WARN'
                    }
                }
        }
        else {
            Write-Log "Index data path not accessible (may need elevation): $data" 'WARN'
        }

        try {
            Start-Service WSearch -ErrorAction Stop
            $result.actions_taken.Add('start_WSearch_after_rebuild')
            Write-Log 'WSearch restarted; indexing will rebuild in background'
            return $true
        }
        catch {
            Write-Log ("Start WSearch failed: {0}" -f $_.Exception.Message) 'ERROR'
            return $false
        }
    }
    return $false
}

function Invoke-SoftRepair {
    Restart-SearchStack
    Clear-SearchCaches
    Register-SearchPackages
    Start-SearchHostAgain
    Start-Sleep -Seconds 2
}

# ---- main ----
Write-Log ("=== Windows Search Repair Action={0} ===" -f $Action)
$null = Get-Diagnosis
$result.before = Get-Snapshot

$failHint = 'Next: press Win and type notepad. If results are still empty, run RebuildIndex with -ForceRebuildIndex (Administrator if access is denied).'

switch ($Action) {
    'Diagnose' {
        $result.after = $result.before
        $result.failed_checks = @(Get-FailedChecks)
        $result.success = $true
        $result.message = 'Diagnosis only. Review likely_layer and failed_checks, then run Repair if needed.'
    }
    'RepairSoft' {
        Invoke-SoftRepair
        Complete-PostCheck -PassMessage 'Soft repair passed post-check. Press Win and type notepad to confirm the panel.' -FailHint $failHint
    }
    'Repair' {
        Invoke-SoftRepair
        Complete-PostCheck -PassMessage 'Repair passed post-check (service, SearchHost, index, BingSearch, WebView2). Press Win and type notepad to confirm the panel.' -FailHint $failHint
    }
    'RebuildIndex' {
        $ok = Invoke-RebuildIndex
        Start-SearchHostAgain
        $null = Wait-SearchHost
        $null = Get-Diagnosis
        $result.after = Get-Snapshot
        $result.failed_checks = @(Get-FailedChecks)
        $result.success = $ok
        $result.message = $(if ($ok) { 'Index rebuild initiated. Results improve over minutes/hours. Press Win and type notepad later to confirm.' } else { 'Index rebuild failed or refused (need -ForceRebuildIndex, possibly Admin).' })
    }
    'All' {
        Invoke-SoftRepair
        if ($ForceRebuildIndex) {
            $rebuildOk = Invoke-RebuildIndex
            Start-SearchHostAgain
            $null = Wait-SearchHost
            $null = Get-Diagnosis
            $result.after = Get-Snapshot
            $result.failed_checks = @(Get-FailedChecks)
            $result.success = [bool]$rebuildOk
            $result.message = $(if ($rebuildOk) { 'Soft repair done and index rebuild initiated. Results improve over minutes/hours.' } else { 'Soft repair ran, but index rebuild failed or was refused.' })
        }
        else {
            Complete-PostCheck -PassMessage 'Full soft repair passed post-check. Press Win and type notepad to confirm the panel.' -FailHint $failHint
        }
    }
}

$json = $result | ConvertTo-Json -Depth 8
[System.IO.File]::WriteAllText($resultJson, $json)
Write-Log ("JSON: {0}" -f $resultJson)
Write-Log ("Done success={0} msg={1}" -f $result.success, $result.message)

Write-Host ''
Write-Host '==== SUMMARY ===='
Write-Host ("Likely layer : {0}" -f $result.likely_layer)
Write-Host ("WSearch      : {0}" -f $result.wsearch_running)
Write-Host ("SYSTEMINDEX  : {0} (hits={1})" -f $result.systemindex_ok, $result.systemindex_hits)
Write-Host ("Notepad      : {0}" -f $result.notepad_found)
Write-Host ("SearchHost   : {0}" -f $result.searchhost_running)
Write-Host ("BingSearch   : {0}" -f $result.bingsearch_ok)
Write-Host ("WebView2     : {0}" -f $result.webview2_ok)
Write-Host ("Success      : {0}" -f $result.success)
Write-Host ("Message      : {0}" -f $result.message)
if ($result.failed_checks -and $result.failed_checks.Count -gt 0) {
    Write-Host ("Failed checks: {0}" -f ($result.failed_checks -join '; '))
}
Write-Host ("Log          : {0}" -f $logFile)
Write-Host ("JSON         : {0}" -f $resultJson)
Write-Host ''
Write-Host 'Verify: press Win, type notepad. If still empty, run:'
Write-Host '  powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Repair-WindowsSearch.ps1 -Action RebuildIndex -ForceRebuildIndex'

if ($result.success) { exit 0 } else { exit 1 }

<#
.SYNOPSIS
    CheckMK Local Check - RAM Usage Monitor
    Erfasst RAM-Verbrauch aggregiert pro User und Prozessname.

.DESCRIPTION
    Dieses Script wird vom CheckMK-Agent als Local Check ausgefuehrt.
    Es aggregiert den RAM-Verbrauch pro Benutzer und Prozessname und:
    1. Gibt einen CheckMK-kompatiblen Output aus (fuer Monitoring-Status)
    2. Schreibt einen JSON-Snapshot auf einen Netzwerk-Share (fuer Analyse)

.NOTES
    Deployment: Kopieren nach C:\ProgramData\CheckMK-RAMMonitor\
    Dann Symlink oder Kopie in den CheckMK local-Ordner erstellen.
    Konfiguration via appsettings.json im gleichen Verzeichnis.
#>

#region Configuration
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$configPath = Join-Path $scriptDir "RAMMonitor.appsettings.json"

# Defaults
$config = @{
    outputPath        = ""
    localFallbackPath = "C:\ProgramData\CheckMK-RAMMonitor\fallback"
    minRamMB          = 1024
    minTopEntries     = 5
}

# Config laden falls vorhanden
if (Test-Path $configPath) {
    try {
        $jsonConfig = Get-Content $configPath -Raw | ConvertFrom-Json
        if ($jsonConfig.outputPath)        { $config.outputPath = $jsonConfig.outputPath }
        if ($jsonConfig.localFallbackPath) { $config.localFallbackPath = $jsonConfig.localFallbackPath }
        if ($jsonConfig.minRamMB)          { $config.minRamMB = $jsonConfig.minRamMB }
        if ($jsonConfig.minTopEntries)     { $config.minTopEntries = $jsonConfig.minTopEntries }
    } catch {
        # Config-Fehler - weiter mit Defaults, aber spaeter Warnung ausgeben
    }
}
#endregion

#region Data Collection
$timestamp = Get-Date
$hostname = $env:COMPUTERNAME

# Alle Prozesse mit Owner ermitteln via WMI (benoetigt Admin/SYSTEM)
$processData = @()
try {
    $wmiProcesses = Get-CimInstance Win32_Process -ErrorAction Stop
    
    foreach ($proc in $wmiProcesses) {
        $owner = $null
        try {
            $ownerInfo = Invoke-CimMethod -InputObject $proc -MethodName GetOwner -ErrorAction SilentlyContinue
            if ($ownerInfo -and $ownerInfo.User) {
                $owner = if ($ownerInfo.Domain) { "$($ownerInfo.Domain)\$($ownerInfo.User)" } else { $ownerInfo.User }
            }
        } catch { }
        
        $processData += [PSCustomObject]@{
            ProcessName   = $proc.Name
            Owner         = $owner
            WorkingSetMB  = [math]::Round($proc.WorkingSetSize / 1MB, 1)
        }
    }
} catch {
    # Fallback auf Get-Process (ohne Owner-Info)
    Get-Process | ForEach-Object {
        $processData += [PSCustomObject]@{
            ProcessName   = $_.ProcessName
            Owner         = "UNKNOWN"
            WorkingSetMB  = [math]::Round($_.WorkingSet64 / 1MB, 1)
        }
    }
}

# Aggregation: Gruppieren nach Owner + ProcessName
$aggregated = $processData | 
    Where-Object { $_.Owner } |  # Nur Prozesse mit bekanntem Owner
    Group-Object { "$($_.Owner)|$($_.ProcessName)" } |
    ForEach-Object {
        $parts = $_.Name -split '\|', 2
        [PSCustomObject]@{
            User         = $parts[0]
            ProcessName  = $parts[1]
            Instances    = $_.Count
            TotalRamMB   = [math]::Round(($_.Group | Measure-Object -Property WorkingSetMB -Sum).Sum, 1)
        }
    } |
    Sort-Object TotalRamMB -Descending

# Filtern: > minRamMB ODER Top N
$filtered = @()
$aboveThreshold = $aggregated | Where-Object { $_.TotalRamMB -ge $config.minRamMB }
$filtered += $aboveThreshold

# Sicherstellen dass mindestens minTopEntries vorhanden sind
if ($filtered.Count -lt $config.minTopEntries) {
    $remaining = $aggregated | Where-Object { $_.TotalRamMB -lt $config.minRamMB } | 
        Select-Object -First ($config.minTopEntries - $filtered.Count)
    $filtered += $remaining
}

# System-Gesamtspeicher
$os = Get-CimInstance Win32_OperatingSystem
$totalRamMB = [math]::Round($os.TotalVisibleMemorySize / 1KB, 0)
$freeRamMB = [math]::Round($os.FreePhysicalMemory / 1KB, 0)
$usedRamMB = $totalRamMB - $freeRamMB
$usedPercent = [math]::Round(($usedRamMB / $totalRamMB) * 100, 1)
#endregion

#region JSON Output
$snapshot = [PSCustomObject]@{
    timestamp    = $timestamp.ToString("o")
    host         = $hostname
    systemRam    = [PSCustomObject]@{
        totalMB     = $totalRamMB
        usedMB      = $usedRamMB
        freeMB      = $freeRamMB
        usedPercent = $usedPercent
    }
    processes    = @($filtered)
}

$jsonOutput = $snapshot | ConvertTo-Json -Depth 4 -Compress

# Ziel-Pfad bestimmen
$targetPath = $config.outputPath
$writeSuccess = $false

if ($targetPath -and (Test-Path (Split-Path $targetPath -Parent) -ErrorAction SilentlyContinue)) {
    # Host-Unterverzeichnis erstellen
    $hostDir = Join-Path $targetPath $hostname
    if (-not (Test-Path $hostDir)) {
        New-Item -ItemType Directory -Path $hostDir -Force -ErrorAction SilentlyContinue | Out-Null
    }
    
    $fileName = $timestamp.ToString("yyyy-MM-dd_HH-mm-ss") + ".json"
    $filePath = Join-Path $hostDir $fileName
    
    try {
        $jsonOutput | Out-File -FilePath $filePath -Encoding UTF8 -Force
        $writeSuccess = $true
    } catch { }
}

# Fallback auf lokalen Pfad
if (-not $writeSuccess -and $config.localFallbackPath) {
    $fallbackDir = Join-Path $config.localFallbackPath $hostname
    if (-not (Test-Path $fallbackDir)) {
        New-Item -ItemType Directory -Path $fallbackDir -Force -ErrorAction SilentlyContinue | Out-Null
    }
    
    $fileName = $timestamp.ToString("yyyy-MM-dd_HH-mm-ss") + ".json"
    $filePath = Join-Path $fallbackDir $fileName
    
    try {
        $jsonOutput | Out-File -FilePath $filePath -Encoding UTF8 -Force
        $writeSuccess = $true
    } catch { }
}
#endregion

#region CheckMK Output
# Format: <status> "<service_name>" <metrics> <output_text>
# Status: 0=OK, 1=WARN, 2=CRIT, P=dynamic

$processCount = $filtered.Count
$topConsumer = if ($filtered.Count -gt 0) { $filtered[0] } else { $null }
$topInfo = if ($topConsumer) { "$($topConsumer.User)/$($topConsumer.ProcessName): $($topConsumer.TotalRamMB)MB" } else { "n/a" }

$status = "0"
$statusText = "OK"
if (-not $writeSuccess) {
    $status = "1"
    $statusText = "WARN - JSON write failed"
}

$metrics = "ram_used_percent=$usedPercent;80;95|process_count=$processCount|top_ram_mb=$($topConsumer.TotalRamMB)"
$output = "$statusText - RAM: $usedPercent% used, $processCount consumers tracked. Top: $topInfo"

Write-Output "$status ""RAM_Usage_Monitor"" $metrics $output"
#endregion


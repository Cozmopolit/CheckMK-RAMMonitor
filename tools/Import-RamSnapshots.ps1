<#
.SYNOPSIS
    Importiert RAM-Monitor JSON-Snapshots in SQL Server
.DESCRIPTION
    Liest alle JSON-Dateien aus dem aktuellen Verzeichnis (rekursiv) und 
    importiert sie idempotent in die Datenbank. Erfolgreich importierte 
    Dateien werden gelöscht.
.PARAMETER Server
    SQL Server Name (z.B. "sqlserver.domain.local" oder ".\SQLEXPRESS")
.PARAMETER Database
    Datenbank-Name
.EXAMPLE
    .\Import-RamSnapshots.ps1 -Server "sqlserver" -Database "RamMonitor"
#>
param(
    [Parameter(Mandatory=$true)][string]$Server,
    [Parameter(Mandatory=$true)][string]$Database
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

#region Database Check
$masterConn = "Server=$Server;Database=master;Integrated Security=True"
$dbExists = $false

try {
    $conn = New-Object System.Data.SqlClient.SqlConnection($masterConn)
    $conn.Open()
    $cmd = $conn.CreateCommand()
    $cmd.CommandText = "SELECT 1 FROM sys.databases WHERE name = '$Database'"
    $result = $cmd.ExecuteScalar()
    $dbExists = ($null -ne $result)
    $conn.Close()
} catch {
    Write-Error "Verbindung zu SQL Server '$Server' fehlgeschlagen: $_"
    exit 1
}

if (-not $dbExists) {
    $answer = Read-Host "Datenbank '$Database' existiert nicht. Erstellen? [J/N]"
    if ($answer -eq "J" -or $answer -eq "j") {
        $initScript = Join-Path $scriptDir "Initialize-RamDatabase.ps1"
        if (-not (Test-Path $initScript)) {
            Write-Error "Initialize-RamDatabase.ps1 nicht gefunden in $scriptDir"
            exit 1
        }
        & $initScript -Server $Server -Database $Database
    } else {
        Write-Host "Abbruch."
        exit 0
    }
}
#endregion

#region Find JSON Files
$jsonFiles = Get-ChildItem -Path $scriptDir -Filter "*.json" -Recurse -File
$totalFiles = $jsonFiles.Count

if ($totalFiles -eq 0) {
    Write-Host "Keine JSON-Dateien gefunden."
    exit 0
}

Write-Host "$totalFiles JSON-Dateien gefunden."
#endregion

#region Import
$dbConn = "Server=$Server;Database=$Database;Integrated Security=True"
$conn = New-Object System.Data.SqlClient.SqlConnection($dbConn)
$conn.Open()

$imported = 0
$errors = 0

foreach ($file in $jsonFiles) {
    try {
        # JSON lesen und validieren
        $jsonContent = Get-Content $file.FullName -Raw -Encoding UTF8
        $null = $jsonContent | ConvertFrom-Json  # Parse-Test
        
        # Stored Procedure aufrufen
        $cmd = $conn.CreateCommand()
        $cmd.CommandText = "EXEC dbo.ImportRamSnapshot @JsonData"
        $cmd.Parameters.Add((New-Object System.Data.SqlClient.SqlParameter("@JsonData", $jsonContent))) | Out-Null
        $cmd.ExecuteNonQuery() | Out-Null
        
        # Erfolgreich: Datei löschen
        Remove-Item $file.FullName -Force
        $imported++
        
    } catch {
        Write-Error "Fehler bei $($file.FullName): $_"
        $errors++
    }
}

$conn.Close()
#endregion

#region Summary
if ($errors -eq 0) {
    Write-Host "$imported Dateien importiert." -ForegroundColor Green
} else {
    Write-Host "$imported importiert, $errors Fehler." -ForegroundColor Yellow
}
#endregion


<#
.SYNOPSIS
    Initialisiert die RAM-Monitor Datenbank (Tabellen + Stored Procedure)
.DESCRIPTION
    Wird von Import-RamSnapshots.ps1 aufgerufen wenn die DB noch nicht existiert.
    Kann auch manuell ausgeführt werden.
.PARAMETER Server
    SQL Server Name
.PARAMETER Database
    Datenbank-Name (wird erstellt falls nicht vorhanden)
#>
param(
    [Parameter(Mandatory=$true)][string]$Server,
    [Parameter(Mandatory=$true)][string]$Database
)

$ErrorActionPreference = "Stop"

function Invoke-Sql {
    param($ConnectionString, $Query)
    $conn = New-Object System.Data.SqlClient.SqlConnection($ConnectionString)
    $conn.Open()
    try {
        $cmd = $conn.CreateCommand()
        $cmd.CommandText = $Query
        $cmd.CommandTimeout = 60
        $cmd.ExecuteNonQuery() | Out-Null
    } finally {
        $conn.Close()
    }
}

# 1. Datenbank erstellen (auf master verbinden)
$masterConn = "Server=$Server;Database=master;Integrated Security=True"
Write-Host "Pruefe Datenbank '$Database'..."

$checkDbQuery = "IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = '$Database') CREATE DATABASE [$Database]"
Invoke-Sql -ConnectionString $masterConn -Query $checkDbQuery
Write-Host "Datenbank '$Database' existiert."

# 2. Tabellen erstellen
$dbConn = "Server=$Server;Database=$Database;Integrated Security=True"

$createTables = @"
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'RamSnapshots')
BEGIN
    CREATE TABLE dbo.RamSnapshots (
        Id INT IDENTITY(1,1) PRIMARY KEY,
        Host NVARCHAR(255) NOT NULL,
        SnapshotTime DATETIME2 NOT NULL,
        TotalRamMB DECIMAL(10,1) NOT NULL,
        UsedRamMB DECIMAL(10,1) NOT NULL,
        FreeRamMB DECIMAL(10,1) NOT NULL,
        UsedPercent DECIMAL(5,1) NOT NULL,
        ImportedAt DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
        CONSTRAINT UQ_RamSnapshots_Host_Time UNIQUE (Host, SnapshotTime)
    );
    CREATE INDEX IX_RamSnapshots_Host ON dbo.RamSnapshots(Host);
    CREATE INDEX IX_RamSnapshots_Time ON dbo.RamSnapshots(SnapshotTime);
END

IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'RamProcesses')
BEGIN
    CREATE TABLE dbo.RamProcesses (
        Id INT IDENTITY(1,1) PRIMARY KEY,
        SnapshotId INT NOT NULL,
        UserName NVARCHAR(255) NOT NULL,
        ProcessName NVARCHAR(255) NOT NULL,
        Instances INT NOT NULL,
        TotalRamMB DECIMAL(10,1) NOT NULL,
        CONSTRAINT FK_RamProcesses_Snapshot FOREIGN KEY (SnapshotId) REFERENCES dbo.RamSnapshots(Id) ON DELETE CASCADE
    );
    CREATE INDEX IX_RamProcesses_Snapshot ON dbo.RamProcesses(SnapshotId);
    CREATE INDEX IX_RamProcesses_User ON dbo.RamProcesses(UserName);
END
"@

Write-Host "Erstelle Tabellen..."
Invoke-Sql -ConnectionString $dbConn -Query $createTables

# 3. Stored Procedure erstellen
$createProc = @"
CREATE OR ALTER PROCEDURE dbo.ImportRamSnapshot
    @JsonData NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    
    DECLARE @Host NVARCHAR(255), @SnapshotTime DATETIME2;
    DECLARE @TotalRamMB DECIMAL(10,1), @UsedRamMB DECIMAL(10,1), @FreeRamMB DECIMAL(10,1), @UsedPercent DECIMAL(5,1);
    DECLARE @SnapshotId INT;
    
    -- JSON Header parsen
    SELECT 
        @Host = JSON_VALUE(@JsonData, '$.host'),
        @SnapshotTime = JSON_VALUE(@JsonData, '$.timestamp'),
        @TotalRamMB = JSON_VALUE(@JsonData, '$.systemRam.totalMB'),
        @UsedRamMB = JSON_VALUE(@JsonData, '$.systemRam.usedMB'),
        @FreeRamMB = JSON_VALUE(@JsonData, '$.systemRam.freeMB'),
        @UsedPercent = JSON_VALUE(@JsonData, '$.systemRam.usedPercent');
    
    -- UPSERT Snapshot
    MERGE dbo.RamSnapshots AS target
    USING (VALUES (@Host, @SnapshotTime, @TotalRamMB, @UsedRamMB, @FreeRamMB, @UsedPercent)) 
        AS source (Host, SnapshotTime, TotalRamMB, UsedRamMB, FreeRamMB, UsedPercent)
    ON target.Host = source.Host AND target.SnapshotTime = source.SnapshotTime
    WHEN MATCHED THEN 
        UPDATE SET TotalRamMB = source.TotalRamMB, UsedRamMB = source.UsedRamMB,
                   FreeRamMB = source.FreeRamMB, UsedPercent = source.UsedPercent,
                   ImportedAt = SYSUTCDATETIME()
    WHEN NOT MATCHED THEN 
        INSERT (Host, SnapshotTime, TotalRamMB, UsedRamMB, FreeRamMB, UsedPercent)
        VALUES (source.Host, source.SnapshotTime, source.TotalRamMB, source.UsedRamMB, 
                source.FreeRamMB, source.UsedPercent);
    
    -- Snapshot-ID holen
    SELECT @SnapshotId = Id FROM dbo.RamSnapshots WHERE Host = @Host AND SnapshotTime = @SnapshotTime;
    
    -- Alte Prozesse löschen (Re-Import)
    DELETE FROM dbo.RamProcesses WHERE SnapshotId = @SnapshotId;
    
    -- Prozesse einfügen
    INSERT INTO dbo.RamProcesses (SnapshotId, UserName, ProcessName, Instances, TotalRamMB)
    SELECT @SnapshotId, UserName, ProcessName, Instances, TotalRamMB
    FROM OPENJSON(@JsonData, '$.processes')
    WITH (
        UserName NVARCHAR(255) '$.User',
        ProcessName NVARCHAR(255) '$.ProcessName',
        Instances INT '$.Instances',
        TotalRamMB DECIMAL(10,1) '$.TotalRamMB'
    );
END
"@

Write-Host "Erstelle Stored Procedure..."
Invoke-Sql -ConnectionString $dbConn -Query $createProc

Write-Host "Initialisierung abgeschlossen." -ForegroundColor Green


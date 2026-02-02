# Import-Tool

Importiert JSON-Snapshots vom Netzwerk-Share in SQL Server.

## Dateien

```
tools/
├── Import-RamSnapshots.ps1       # Hauptscript
└── Initialize-RamDatabase.ps1    # DB-Bootstrap (wird automatisch aufgerufen)
```

## Deployment

Beide Scripts auf den Netzwerk-Share kopieren (neben die Host-Verzeichnisse):

```
\\fileserver\monitoring$\ram-usage\
├── Import-RamSnapshots.ps1
├── Initialize-RamDatabase.ps1
├── VDI-HOST-01\
│   └── *.json
├── VDI-HOST-02\
│   └── *.json
└── ...
```

## Aufruf

```powershell
.\Import-RamSnapshots.ps1 -Server "sqlserver.domain.local" -Database "RamMonitor"
```

| Parameter | Beschreibung |
|-----------|--------------|
| `-Server` | SQL Server Name oder Instance |
| `-Database` | Ziel-Datenbank (wird bei Bedarf erstellt) |

## Ablauf

1. Prüft ob Datenbank existiert
2. Falls nicht: Fragt nach → erstellt DB, Tabellen, Stored Procedure
3. Findet alle `*.json` rekursiv im Script-Verzeichnis
4. Pro Datei: Parse → Import via SProc → Löschen
5. Bei Parse-Fehler: Fehlermeldung, weiter mit nächster Datei
6. Am Ende: Zusammenfassung

## Datenbank-Schema

### RamSnapshots

| Spalte | Typ | Beschreibung |
|--------|-----|--------------|
| Id | INT | Primary Key |
| Host | NVARCHAR(255) | Hostname |
| SnapshotTime | DATETIME2 | Zeitpunkt der Erfassung |
| TotalRamMB | DECIMAL(10,1) | Gesamter RAM |
| UsedRamMB | DECIMAL(10,1) | Belegter RAM |
| FreeRamMB | DECIMAL(10,1) | Freier RAM |
| UsedPercent | DECIMAL(5,1) | Auslastung % |
| ImportedAt | DATETIME2 | Import-Zeitpunkt |

Unique Key: `Host + SnapshotTime`

### RamProcesses

| Spalte | Typ | Beschreibung |
|--------|-----|--------------|
| Id | INT | Primary Key |
| SnapshotId | INT | FK → RamSnapshots |
| UserName | NVARCHAR(255) | Domain\User |
| ProcessName | NVARCHAR(255) | Executable |
| Instances | INT | Anzahl Prozesse |
| TotalRamMB | DECIMAL(10,1) | Summierter RAM |

## Idempotenz

Re-Import derselben Datei führt zu UPDATE (nicht INSERT). 
Identifikation über `Host + SnapshotTime`.

## Automatisierung

Scheduled Task auf dem File-Server (oder einem Server mit Share-Zugriff):

```
Programm: powershell.exe
Argumente: -ExecutionPolicy Bypass -File "\\fileserver\monitoring$\ram-usage\Import-RamSnapshots.ps1" -Server "sqlserver" -Database "RamMonitor"
Zeitplan: Alle 15 Minuten (oder nach Bedarf)
```

## Authentifizierung

Windows Integrated Authentication. Der ausführende Account benötigt:
- Lesezugriff auf den Share
- `db_owner` auf der Ziel-Datenbank (oder `dbcreator` auf Server-Ebene für Erstanlage)


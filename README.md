# CheckMK RAM Monitor für VDI-Umgebungen

Überwacht den RAM-Verbrauch auf VDI-Hosts und erfasst, welche Benutzer mit welchen Anwendungen wie viel Speicher verbrauchen.

## Problem

VDI-Umgebungen mit 20+ Benutzern pro Host können instabil werden, wenn einzelne Anwendungen zu viel RAM verbrauchen. Dieses Tool hilft dabei, die Verursacher zu identifizieren.

## Lösung

Ein CheckMK Local Check, der:
- RAM-Verbrauch **aggregiert pro Benutzer und Prozessname** erfasst
- Alle Kombinationen mit >1GB RAM (konfigurierbar) protokolliert
- JSON-Snapshots auf einen Netzwerk-Share schreibt (für spätere Analyse)
- CheckMK-kompatiblen Output liefert (für Monitoring-Integration)

## Schnellstart

Siehe [docs/deployment.md](docs/deployment.md) für die vollständige Deployment-Anleitung.

## Verzeichnisstruktur

```
deploy/                 # Deployment-Paket für VDI-Hosts
  ├── RAMMonitor.ps1
  └── RAMMonitor.appsettings.example.json

docs/                   # Dokumentation
  └── deployment.md

tools/                  # SQL Server Import-Tool

legacy-PoC/             # Frühere Prototypen (Referenz)
```

## Output-Format

Das Script schreibt JSON-Dateien mit folgendem Format:

```json
{
  "timestamp": "2026-02-02T14:35:00+01:00",
  "host": "VDI-HOST-07",
  "systemRam": {
    "totalMB": 65536,
    "usedMB": 58000,
    "freeMB": 7536,
    "usedPercent": 88.5
  },
  "processes": [
    {
      "User": "DOMAIN\\mueller.hans",
      "ProcessName": "chrome.exe",
      "Instances": 47,
      "TotalRamMB": 3280.4
    }
  ]
}
```

## Lizenz

Intern / Proprietär


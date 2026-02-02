# Output-Format

## JSON-Snapshot

Pro Ausführung wird eine Datei geschrieben:

```
\\share\ram-usage\{HOSTNAME}\{yyyy-MM-dd_HH-mm-ss}.json
```

## Schema

```json
{
  "timestamp": "2026-02-02T14:35:00.1234567+01:00",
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
    },
    {
      "User": "DOMAIN\\schmidt.petra",
      "ProcessName": "Teams.exe",
      "Instances": 12,
      "TotalRamMB": 2150.0
    }
  ]
}
```

## Felder

### Root

| Feld | Typ | Beschreibung |
|------|-----|--------------|
| `timestamp` | string (ISO 8601) | Zeitpunkt der Erfassung |
| `host` | string | Hostname der VDI-VM |
| `systemRam` | object | Gesamtspeicher-Info |
| `processes` | array | Aggregierte Prozessliste |

### systemRam

| Feld | Typ | Beschreibung |
|------|-----|--------------|
| `totalMB` | float | Gesamter physischer RAM in MB |
| `usedMB` | float | Belegter RAM in MB |
| `freeMB` | float | Freier RAM in MB |
| `usedPercent` | float | Auslastung in Prozent |

### processes[]

| Feld | Typ | Beschreibung |
|------|-----|--------------|
| `User` | string | Domain\Username des Prozess-Owners |
| `ProcessName` | string | Name der Executable (z.B. `chrome.exe`) |
| `Instances` | int | Anzahl Prozess-Instanzen dieses Users mit diesem Namen |
| `TotalRamMB` | float | Summierter RAM-Verbrauch aller Instanzen in MB |

## Filterlogik

Die `processes`-Liste enthält:
- Alle User/Prozess-Kombinationen mit `TotalRamMB >= minRamMB` (Default: 1024)
- Mindestens `minTopEntries` Einträge (Default: 5), auch wenn unter Schwellwert
- Sortiert nach `TotalRamMB` absteigend

## CheckMK-Output

Zusätzlich zum JSON gibt das Script eine Zeile für CheckMK aus:

```
0 "RAM_Usage_Monitor" ram_used_percent=75.3;80;95|process_count=8|top_ram_mb=2450 OK - RAM: 75.3% used, 8 consumers tracked. Top: DOMAIN\user/chrome.exe: 2450MB
```

### Metriken

| Metrik | Beschreibung |
|--------|--------------|
| `ram_used_percent` | System-RAM-Auslastung (WARN: 80%, CRIT: 95%) |
| `process_count` | Anzahl erfasster User/Prozess-Kombinationen |
| `top_ram_mb` | RAM-Verbrauch des größten Consumers in MB |


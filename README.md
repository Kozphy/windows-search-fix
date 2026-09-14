# Windows Search Fix

One-click tool for: **Search panel opens, you can type, but no results**.

## Quick use (no prompts to AI)

Double-click:

```text
C:\Users\dbdf0\Kozphy\windows-search-fix\Run-Fix.cmd
```

Or GUI:

```powershell
cd C:\Users\dbdf0\Kozphy\windows-search-fix
python .\search_fix_gui.py
```

Or CLI:

```powershell
cd C:\Users\dbdf0\Kozphy\windows-search-fix
powershell -ExecutionPolicy Bypass -File .\scripts\Repair-WindowsSearch.ps1 -Action Repair
```

Then press **Win** and type `notepad`.

## Actions

| Action | What it does |
|--------|----------------|
| `Diagnose` | Check WSearch, SearchHost, SYSTEMINDEX, BingSearch, WebView2, Bing reachability |
| `Repair` (default) | Restart Search, clear Bing/UI caches, re-register BingSearch + Client.CBS |
| `RebuildIndex` | Optional heavier rebuild (`-ForceRebuildIndex`) if Repair is not enough |

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\Repair-WindowsSearch.ps1 -Action RebuildIndex -ForceRebuildIndex
```

## Logs

- `logs\search_repair_*.log`
- `logs\search_repair_*.json`

## Notes

- Soft repair does **not** reinstall Windows or wipe your files.
- Index rebuild can take a while; results fill in gradually.
- If `RebuildIndex` fails with access denied, run PowerShell **as Administrator**.

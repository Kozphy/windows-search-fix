# Windows Search Fix

Diagnose and repair the Windows Search panel when it **opens, accepts typing, and shows no results**.

This is the MVP: clone or download, run Diagnose or Repair, then verify with a real post-check.

## Who it is for

- Windows 11 users with a broken Search panel
- Anyone helping them (friend, freelance IT) who needs a repeatable diagnose + repair

## What it changes

| Action | What it does | Needs Administrator |
|--------|----------------|---------------------|
| **Diagnose** | Checks WSearch, SearchHost, SYSTEMINDEX, BingSearch, WebView2, Bing reachability, and a `notepad` index query | No |
| **Repair** (default) | Restarts Search, clears Bing/UI caches, re-registers BingSearch + Client.CBS, then re-checks the stack | Usually no; service restart may fail without elevation |
| **RebuildIndex** | Heavier index rebuild if Repair is not enough | Often yes |

Soft repair does **not** reinstall Windows or wipe personal files. It restarts Search components and clears Search/Bing UI caches.

Index rebuild can take a while. Results fill in gradually. Use it only if Repair did not restore results.

## Get the tool

Clone:

```powershell
git clone https://github.com/Kozphy/windows-search-fix.git
cd windows-search-fix
```

Or download a release zip:

https://github.com/Kozphy/windows-search-fix/releases

Then open the extracted folder.

## Quick use

Double-click `Run-Fix.cmd` for the default Repair.

GUI (Python 3.10+, standard library only):

```powershell
python .\search_fix_gui.py
```

CLI:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Repair-WindowsSearch.ps1 -Action Diagnose
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Repair-WindowsSearch.ps1 -Action Repair
```

Rebuild only if Repair did not restore results:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Repair-WindowsSearch.ps1 -Action RebuildIndex -ForceRebuildIndex
```

If RebuildIndex fails with access denied, run PowerShell **as Administrator**.

## Verify

After Repair:

1. Press **Win**
2. Type `notepad`
3. Confirm a result appears

Repair is marked successful only when the post-check passes:

- Windows Search service (`WSearch`) is running
- `SearchHost` is running
- `SYSTEMINDEX` returns hits
- BingSearch package is present and healthy
- WebView2 runtime is present

If any of those fail, the script exits with code `1` and prints the next step.

## Reports

Each run writes:

- `logs\search_repair_*.log`
- `logs\search_repair_*.json`

The JSON report includes `before`, `after`, `success`, and `actions_taken`.

## Safety

- Diagnose is read-only.
- Repair restarts Search, clears Search/Bing UI caches, and re-registers Search packages for the current user.
- RebuildIndex is opt-in (`-ForceRebuildIndex`) and may need Administrator rights.

## License

MIT. See [LICENSE](LICENSE).

#!/usr/bin/env python3
"""Windows Search Fix — GUI for diagnose / soft repair / index rebuild."""

from __future__ import annotations

import json
import subprocess
import sys
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent
PS1 = ROOT / "scripts" / "Repair-WindowsSearch.ps1"


def run_ps(action: str, force_rebuild: bool = False) -> str:
    cmd = [
        "powershell",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(PS1),
        "-Action",
        action,
    ]
    if force_rebuild:
        cmd.append("-ForceRebuildIndex")
    proc = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        cwd=str(ROOT),
    )
    out = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")
    return out.strip() or f"(exit {proc.returncode}, no output)"


def latest_json() -> str:
    log_dir = ROOT / "logs"
    files = sorted(log_dir.glob("search_repair_*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
    if not files:
        return "No report yet. Click Diagnose or Repair."
    data = json.loads(files[0].read_text(encoding="utf-8"))
    lines = [
        f"File: {files[0].name}",
        f"Likely layer: {data.get('likely_layer')}",
        f"WSearch running: {data.get('wsearch_running')}",
        f"SYSTEMINDEX ok: {data.get('systemindex_ok')} (hits={data.get('systemindex_hits')})",
        f"SearchHost: {data.get('searchhost_running')}",
        f"BingSearch ok: {data.get('bingsearch_ok')}",
        f"WebView2 ok: {data.get('webview2_ok')}",
        f"Success: {data.get('success')}",
        f"Message: {data.get('message')}",
        "",
        "Actions:",
    ]
    for a in data.get("actions_taken") or []:
        lines.append(f"  - {a}")
    return "\n".join(lines)


def main() -> int:
    try:
        import tkinter as tk
        from tkinter import messagebox, scrolledtext
    except ImportError:
        print(run_ps("Diagnose"))
        return 1

    root = tk.Tk()
    root.title("Windows Search Fix")
    root.geometry("740x560")
    root.minsize(580, 420)

    bg, panel, accent, text, muted = "#152028", "#1e2f3a", "#3d9b8f", "#e8eef4", "#9fb0c3"
    root.configure(bg=bg)

    tk.Label(
        root,
        text="Windows Search Fix",
        font=("Segoe UI Semibold", 16),
        fg=text,
        bg=bg,
    ).pack(anchor="w", padx=16, pady=(16, 4))

    tk.Label(
        root,
        text="Fixes Search panel that opens and accepts typing but shows no results.\n"
        "Default Repair restarts Search, clears Bing/UI caches, re-registers packages.",
        font=("Segoe UI", 10),
        fg=muted,
        bg=bg,
        justify="left",
    ).pack(anchor="w", padx=16, pady=(0, 10))

    btn_row = tk.Frame(root, bg=bg)
    btn_row.pack(fill="x", padx=16)

    output = scrolledtext.ScrolledText(
        root,
        wrap="word",
        font=("Cascadia Mono", 10),
        bg=panel,
        fg=text,
        insertbackground=text,
        relief="flat",
        padx=10,
        pady=10,
    )
    output.pack(fill="both", expand=True, padx=16, pady=12)

    status = tk.Label(root, text="Ready", fg=muted, bg=bg, anchor="w")
    status.pack(fill="x", padx=16, pady=(0, 12))

    def set_busy(msg: str) -> None:
        status.config(text=msg)
        for c in btn_row.winfo_children():
            c.configure(state="disabled")

    def set_ready(msg: str = "Ready") -> None:
        status.config(text=msg)
        for c in btn_row.winfo_children():
            c.configure(state="normal")

    def append(s: str) -> None:
        output.insert("end", s + "\n\n")
        output.see("end")

    def run_async(action: str, label: str, force: bool = False) -> None:
        def worker() -> None:
            try:
                result = run_ps(action, force_rebuild=force)
                root.after(0, lambda: append(f"=== {label} ===\n{result}"))
                root.after(0, lambda: append(latest_json()))
                root.after(0, lambda: set_ready(f"Finished: {label}"))
            except Exception as exc:  # noqa: BLE001
                root.after(0, lambda: messagebox.showerror("Error", str(exc)))
                root.after(0, lambda: set_ready("Error"))

        set_busy(f"Running {label}…")
        threading.Thread(target=worker, daemon=True).start()

    def make_btn(caption: str, action: str, force: bool = False, confirm: str | None = None) -> None:
        def on_click() -> None:
            if confirm and not messagebox.askyesno("Confirm", confirm):
                return
            run_async(action, caption, force=force)

        b = tk.Button(
            btn_row,
            text=caption,
            command=on_click,
            bg=accent,
            fg="#06201c",
            activebackground="#4eb5a8",
            relief="flat",
            padx=12,
            pady=6,
            font=("Segoe UI", 10, "bold"),
        )
        b.pack(side="left", padx=(0, 8))

    make_btn("Diagnose", "Diagnose")
    make_btn("Repair", "Repair")
    make_btn(
        "Rebuild Index",
        "RebuildIndex",
        force=True,
        confirm=(
            "Rebuild the Windows Search index?\n\n"
            "This can take a long time and needs permission to touch indexer files.\n"
            "Use only if Repair did not restore results."
        ),
    )

    append(latest_json())
    append("Tip: after Repair, press Win and type notepad.")
    root.mainloop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

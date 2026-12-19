#!/usr/bin/env python3
"""Windows Search Fix — GUI for diagnose / soft repair / index rebuild."""

from __future__ import annotations

import json
import subprocess
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent
PS1 = ROOT / "scripts" / "Repair-WindowsSearch.ps1"
LOG_DIR = ROOT / "logs"


def run_ps(action: str, force_rebuild: bool = False) -> tuple[str, int]:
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
    return (out.strip() or f"(exit {proc.returncode}, no output)"), proc.returncode


def latest_report() -> dict | None:
    if not LOG_DIR.exists():
        return None
    files = sorted(LOG_DIR.glob("search_repair_*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
    if not files:
        return None
    return json.loads(files[0].read_text(encoding="utf-8-sig"))


def format_snapshot(title: str, snap: dict | None) -> list[str]:
    if not snap:
        return [f"{title}: (none)"]
    return [
        f"{title}:",
        f"  WSearch running: {snap.get('wsearch_running')}",
        f"  SearchHost: {snap.get('searchhost_running')}",
        f"  SYSTEMINDEX ok: {snap.get('systemindex_ok')} (hits={snap.get('systemindex_hits')})",
        f"  Notepad indexed: {snap.get('notepad_found')}",
        f"  BingSearch ok: {snap.get('bingsearch_ok')}",
        f"  WebView2 ok: {snap.get('webview2_ok')}",
        f"  Likely layer: {snap.get('likely_layer')}",
    ]


def format_report(data: dict | None) -> str:
    if not data:
        return "No report yet. Click Diagnose or Repair."
    passed = bool(data.get("success"))
    verdict = "PASS" if passed else "FAIL"
    lines = [
        f"Result: {verdict}",
        f"Action: {data.get('action')}",
        f"JSON: {data.get('json_file') or '(see logs folder)'}",
        f"Log: {data.get('log_file') or '(see logs folder)'}",
        f"Message: {data.get('message')}",
        "",
    ]
    lines.extend(format_snapshot("Before", data.get("before")))
    lines.append("")
    lines.extend(format_snapshot("After", data.get("after")))
    failed = data.get("failed_checks") or []
    if failed:
        lines.append("")
        lines.append("Failed checks:")
        for item in failed:
            lines.append(f"  - {item}")
    lines.append("")
    lines.append("Actions:")
    actions = data.get("actions_taken") or []
    if actions:
        for action in actions:
            lines.append(f"  - {action}")
    else:
        lines.append("  (none)")
    return "\n".join(lines)


def latest_json() -> str:
    try:
        return format_report(latest_report())
    except (OSError, json.JSONDecodeError) as exc:
        return f"Could not read latest report: {exc}"


def main() -> int:
    try:
        import tkinter as tk
        from tkinter import messagebox, scrolledtext
    except ImportError:
        output, code = run_ps("Diagnose")
        print(output)
        return code

    root = tk.Tk()
    root.title("Windows Search Fix")
    root.geometry("760x600")
    root.minsize(580, 420)

    bg, panel, accent, text, muted = "#152028", "#1e2f3a", "#3d9b8f", "#e8eef4", "#9fb0c3"
    fail = "#e07a7a"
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
        "Repair restarts Search, clears Bing/UI caches, re-registers packages, then re-checks.",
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
        status.config(text=msg, fg=muted)
        for child in btn_row.winfo_children():
            child.configure(state="disabled")

    def set_ready(msg: str = "Ready", ok: bool | None = None) -> None:
        color = muted if ok is None else (accent if ok else fail)
        status.config(text=msg, fg=color)
        for child in btn_row.winfo_children():
            child.configure(state="normal")

    def append(s: str) -> None:
        output.insert("end", s + "\n\n")
        output.see("end")

    def finish(label: str, action: str, stdout: str, code: int) -> None:
        append(f"=== {label} ===\n{stdout}")
        report = None
        try:
            report = latest_report()
        except (OSError, json.JSONDecodeError) as exc:
            append(f"Could not read latest report: {exc}")
        else:
            append(format_report(report))

        passed = bool(report.get("success")) if report else code == 0
        if action == "Diagnose":
            set_ready("Finished: Diagnose", ok=True)
            return

        if passed:
            set_ready(f"PASS: {label}", ok=True)
            if action in {"Repair", "RepairSoft", "All"}:
                messagebox.showinfo(
                    "Verify Search",
                    "Post-check passed.\n\nPress Win and type notepad to confirm results appear.",
                )
        else:
            set_ready(f"FAIL: {label}", ok=False)
            hint = (report or {}).get("message") or "Repair did not pass the post-check."
            messagebox.showwarning("Repair did not pass", hint)

    def run_async(action: str, label: str, force: bool = False) -> None:
        def worker() -> None:
            try:
                stdout, code = run_ps(action, force_rebuild=force)
                root.after(0, lambda: finish(label, action, stdout, code))
            except Exception as exc:  # noqa: BLE001
                root.after(0, lambda: messagebox.showerror("Error", str(exc)))
                root.after(0, lambda: set_ready("Error", ok=False))

        set_busy(f"Running {label}…")
        threading.Thread(target=worker, daemon=True).start()

    def make_btn(caption: str, action: str, force: bool = False, confirm: str | None = None) -> None:
        def on_click() -> None:
            if confirm and not messagebox.askyesno("Confirm", confirm):
                return
            run_async(action, caption, force=force)

        button = tk.Button(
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
        button.pack(side="left", padx=(0, 8))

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

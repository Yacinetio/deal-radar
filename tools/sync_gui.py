"""One-window helper: Sync now (upload + install prices) and Host server here (key + server).  Run: python tools/sync_gui.py"""
import os
import queue
import subprocess
import sys
import threading
import tkinter as tk
from tkinter import scrolledtext

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import uploader  # noqa: E402

SERVER_PY = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "server", "server.py")
NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)


class App:
    def __init__(self, root):
        self.root = root
        self.server_proc = None
        self.messages = queue.Queue()
        root.title("Deal Radar Sync")
        cfg = uploader.load_config()
        self.server = tk.StringVar(value=cfg.get("server", "http://127.0.0.1:8080"))
        self.key = tk.StringVar(value=cfg.get("key", ""))
        for row, (label, var, show) in enumerate((("Server", self.server, ""), ("Key", self.key, "*"))):
            tk.Label(root, text=label).grid(row=row, column=0, sticky="e", padx=4, pady=2)
            tk.Entry(root, textvariable=var, width=52, show=show).grid(row=row, column=1, columnspan=2, padx=4, pady=2)
        self.sync_btn = tk.Button(root, text="Sync now (upload + install prices)", command=self.sync, width=34, height=2)
        self.sync_btn.grid(row=2, column=1, pady=6)
        self.host_btn = tk.Button(root, text="Host server here", command=self.host, width=18, height=2)
        self.host_btn.grid(row=2, column=2, pady=6)
        self.out = scrolledtext.ScrolledText(root, width=70, height=12, state="disabled")
        self.out.grid(row=3, column=0, columnspan=3, padx=4, pady=4)
        root.protocol("WM_DELETE_WINDOW", self.close)
        self.pump()
        self.log("Scan stores in game, /reloadui, then press Sync now. After syncing, /reloadui in game again.")

    def log(self, text):
        self.messages.put(text)

    def pump(self):
        # Worker threads only queue messages; the Tk widgets are touched here on the main thread.
        while not self.messages.empty():
            item = self.messages.get()
            if callable(item):
                item()
                continue
            self.out.configure(state="normal")
            self.out.insert("end", item + "\n")
            self.out.see("end")
            self.out.configure(state="disabled")
        self.root.after(100, self.pump)

    def sync(self):
        server, key = self.server.get().strip(), self.key.get().strip()
        if not server or not key:
            self.log("Enter the server address and your key first (or press Host server here).")
            return
        self.sync_btn.configure(state="disabled")

        def work():
            try:
                uploader.save_config(server, key)
                uploader.sync(server, key, log=self.log)
                self.log("Done.")
            except SystemExit as err:
                self.log(f"Failed: {err}")
            except Exception as err:  # keep the window alive on any error
                self.log(f"Failed: {err}")
            self.messages.put(lambda: self.sync_btn.configure(state="normal"))

        threading.Thread(target=work, daemon=True).start()

    def host(self):
        if self.server_proc:
            self.log("Server already running.")
            return
        try:
            key = self.key.get().strip()
            if not key:
                res = subprocess.run([sys.executable, SERVER_PY, "addkey", "me"], capture_output=True, text=True,
                                     creationflags=NO_WINDOW, check=True)
                key = res.stdout.split(": ", 1)[1].strip()
                self.key.set(key)
            self.server_proc = subprocess.Popen([sys.executable, SERVER_PY, "serve", "--host", "0.0.0.0"],
                                                creationflags=NO_WINDOW)
        except Exception as err:
            self.log(f"Could not start the server: {err}")
            return
        self.server.set("http://127.0.0.1:8080")
        uploader.save_config(self.server.get(), key)
        self.host_btn.configure(state="disabled", text="Server running")
        self.log("Server running at http://127.0.0.1:8080 (friends use http://YOUR-IP:8080). Keep this window open.")
        self.log("Create keys for friends: python server\\server.py addkey NAME")

    def close(self):
        if self.server_proc:
            self.server_proc.terminate()
        self.root.destroy()


if __name__ == "__main__":
    window = tk.Tk()
    App(window)
    window.mainloop()

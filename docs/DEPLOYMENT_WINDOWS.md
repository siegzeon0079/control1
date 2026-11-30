# Windows 10/11 Teacher Console Deployment Guide

## 1. Prerequisites
- Windows 10 or Windows 11 on the same LAN subnet (Private or Domain network profile) as the student Macs.
- Python 3.10+ installed with `pip` on `PATH` (for running from source or building the `.exe`).

## 2. Python Environment Setup

Open PowerShell in `teacher-console\`:

```powershell
cd c:\Users\David\control1\teacher-console
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
```

## 3. Windows Defender Firewall Rules (`netsh`)

Run PowerShell **as Administrator** and either execute `.\configure_firewall.ps1` or run these exact `netsh` commands:

```powershell
netsh advfirewall firewall add rule name="ClassroomConsole TCP 8000 (Inbound)" dir=in action=allow protocol=TCP localport=8000 profile=private,domain
netsh advfirewall firewall add rule name="ClassroomConsole mDNS UDP 5353 (Inbound)" dir=in action=allow protocol=UDP localport=5353 profile=private,domain
netsh advfirewall firewall add rule name="ClassroomConsole mDNS UDP 5353 (Outbound)" dir=out action=allow protocol=UDP remoteport=5353 profile=private,domain
```

> [!IMPORTANT]
> Ensure the Windows network adapter connected to the classroom LAN is set to **Private** (or **Domain**), not **Public**, otherwise Windows Defender Firewall will block incoming student connections and mDNS discovery.

## 4. Running the Teacher Console

```powershell
python server.py --room "Lab-101" --port 8000
```

- On first launch, if `teacher_config.json` does not exist and `--psk` / `CLASSROOM_PSK` is not provided, `server.py` generates a random Pre-Shared Key and prints it in the terminal.
- Open `http://localhost:8000` in Chrome/Edge and paste the PSK to unlock the dashboard.
- Copy the exact same PSK into `/Library/Application Support/ClassroomAgent/config.json` on each student Mac.

### Useful Flags
- `--psk <secret>`: Override the Pre-Shared Key.
- `--advertise-ip <LAN_IP>`: Pin a specific NIC IPv4 address for mDNS if the Windows PC has WSL, Hyper-V, or VPN virtual adapters.
- `--no-mdns`: Disable `zeroconf` broadcasting (students will use `fallback_host` from `config.json`).
- `--allow-remote-teacher`: Allow opening the teacher dashboard from non-localhost browsers (disabled by default for security).

## 5. Building a Standalone Windows `.exe` (PyInstaller)

With the virtual environment active (and `pyinstaller` installed):

```powershell
.\build_windows_exe.ps1
```

Or run PyInstaller directly:

```powershell
pyinstaller --noconfirm --clean --onefile --name ClassroomConsole `
  --add-data "index.html;." `
  --collect-submodules zeroconf `
  --hidden-import uvicorn.logging `
  --hidden-import uvicorn.loops.auto `
  --hidden-import uvicorn.protocols.http.auto `
  --hidden-import uvicorn.protocols.websockets.auto `
  --hidden-import uvicorn.lifespan.on `
  server.py
```

The standalone executable is written to `teacher-console\dist\ClassroomConsole.exe`. Copy `ClassroomConsole.exe` (and optionally `teacher_config.json`) to any Windows 10/11 teacher PC and run it after applying the firewall rules above.

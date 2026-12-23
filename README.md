# ReleasePulse

[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207.x-5391FE?logo=powershell&logoColor=white)](https://github.com/2civics/Release-Pulse)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-0078D6?logo=windows&logoColor=white)](https://github.com/2civics/Release-Pulse)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/ReleasePulse?label=PSGallery&color=22C55E)](https://www.powershellgallery.com/packages/ReleasePulse/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

Track GitHub Releases and PowerShell Gallery download counts in one clean Windows 10/11 WPF dashboard. **ReleasePulse** pulls live asset and package stats, logs CSV history to chart download growth over time, and supports Auto, Dark, and Light Fluent themes. Runs natively on Windows PowerShell 5.1 and PowerShell 7.x with zero external dependencies.

---

<img width="1226" height="833" alt="Screenshot 2026-11-28 061040" src="https://github.com/user-attachments/assets/330b81ec-16cd-4ccb-97fb-4ccb24e48826" />

---

## Key Features

* **Unified Telemetry Dashboard:** Aggregates release asset downloads across your GitHub repositories and cumulative package downloads from the PowerShell Gallery with real-time search, source filtering (`All Sources`, `GitHub`, `PSGallery`), and KPI summary cards.
* **Asset & Version Breakdown Inspector:** Select any row to inspect individual GitHub release tags, attached asset file sizes, and publish dates, or view per-version download counts for every PowerShell Gallery release.
* **Interactive Historical Trend Chart:** Plots cumulative downloads and net gains (`+Delta`) over `7D`, `30D`, `90D`, or `All` recorded history with a snap-to-point hover crosshair tooltip.
* **Right-Click Drill-Down:** Right-click any repository or package on the dashboard (or click **View Trend** in the inspector bar) to jump straight to its historical growth curve.
* **Portable Config & CSV History:** Stores settings and snapshot logs in `%LOCALAPPDATA%\ReleasePulse` with automatic `+N` delta tracking between runs, one-click CSV export, and built-in history cleanup and deduplication tools.
* **Adaptive Windows 10/11 Fluent UI:** Supports **Auto** (live Windows theme synchronization), **Dark**, and **Light** modes with native DWM dark title bars.
* **Zero-Dependency PS 5.1 & 7.x Architecture:** Built purely with built-in .NET WPF assemblies, non-blocking background runspace workers, and automatic STA relaunch with the console window hidden.

---

## Requirements

* **Operating System:** Windows 10 or Windows 11
* **PowerShell:** Windows PowerShell 5.1 (`powershell.exe`) or PowerShell 7.x (`pwsh.exe`)
* **External Dependencies:** None

---

## Installation

### Option 1: Install from PowerShell Gallery (Recommended)

```powershell
Install-Script -Name ReleasePulse -Scope CurrentUser
```

Once installed, launch it from any PowerShell prompt:

```powershell
ReleasePulse.ps1
```

### Option 2: Download from GitHub

1. Clone or download the repository from [github.com/2civics/Release-Pulse](https://github.com/2civics/Release-Pulse):
   ```powershell
   git clone [https://github.com/2civics/Release-Pulse.git](https://github.com/2civics/Release-Pulse.git)
   cd Release-Pulse
   ```
2. Run the script:
   ```powershell
   .\ReleasePulse.ps1
   ```

## Installation (Windows Installer & Executable)

Download the latest Windows installer (`*-Setup-*.exe`) from the **[Latest Release](https://github.com/2civics/Release-Pulse/releases/latest)** page.

- **Native `.exe` launcher:** Installs a standard Windows executable with Start Menu (and optional Desktop) shortcuts—no manual script execution required.
- **Automatic PowerShell 7.x setup:** Requires **PowerShell 7.x**. If it isn't installed on your PC, the installer will prompt to download and install it for you automatically (via `winget` or the official PowerShell GitHub release).
- **Open-source transparency:** The installer also places the original `.ps1` source script (along with `LICENSE` and `README.md`) inside the installation directory (`%LOCALAPPDATA%\Programs\<AppName>`), so you can inspect, audit, or run the script directly anytime.


---

## Quick Start & Configuration

On first launch, **ReleasePulse** creates `%LOCALAPPDATA%\ReleasePulse\ReleasePulse.config.json` and opens the **Settings** dialog automatically:

1. Enter your **GitHub Username** and/or **PowerShell Gallery Username** (either field can be left blank if you only use one platform).
2. *(Optional)* Paste a read-only **GitHub Personal Access Token** to raise the GitHub API rate limit from 60 to 5,000 requests/hour.
3. Click **Save & Refresh**.

### Command-Line Parameters

| Parameter | Values | Default | Description |
| :--- | :--- | :--- | :--- |
| `-Theme` | `Auto`, `Dark`, `Light` | `Auto` | Sets the initial UI theme and saves the choice to config. |
| `-ConfigPath` | File path | `%LOCALAPPDATA%\ReleasePulse\ReleasePulse.config.json` | Uses a custom JSON configuration file path. |
| `-HideConsole` | Switch | Enabled on launch | Hides the attached PowerShell console window. |
| `-ShowConsole` | Switch | Off | Keeps the console window visible for debugging. |

---

## Creating a Desktop Shortcut

### Recommended: PowerShell Desktop Shortcut Creator

For a fast, visual way to create a clean Desktop shortcut with a custom icon and hidden console window, use **[PowerShell Desktop Shortcut Creator](https://github.com/2civics/PowerShell-Desktop-Shortcut-Creator)**:

1. Download or install **[PowerShell-Desktop-Shortcut-Creator](https://github.com/2civics/PowerShell-Desktop-Shortcut-Creator)**.
2. Select `ReleasePulse.ps1` as your target script, choose an icon (for example from `%SystemRoot%\System32\imageres.dll`), and create your shortcut on the Desktop.

### Manual PowerShell Method

Run the snippet below in PowerShell to create a Desktop shortcut that launches **ReleasePulse** directly with no console window flash:

```powershell
# Locate ReleasePulse.ps1 (works for Install-Script or current directory)
$scriptCmd = Get-Command -Name 'ReleasePulse.ps1' -ErrorAction SilentlyContinue
$scriptPath = if ($scriptCmd) { $scriptCmd.Source } else { (Resolve-Path '.\ReleasePulse.ps1').Path }

# Use pwsh.exe if PowerShell 7+ is installed, otherwise fall back to Windows PowerShell 5.1
$pwshCmd = Get-Command -Name 'pwsh.exe' -ErrorAction SilentlyContinue
$hostExe = if ($pwshCmd) { $pwshCmd.Source } else { "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" }

$desktopPath = [Environment]::GetFolderPath('Desktop')
$shortcutPath = Join-Path -Path $desktopPath -ChildPath 'ReleasePulse.lnk'

$wsh = New-Object -ComObject WScript.Shell
$shortcut = $wsh.CreateShortcut($shortcutPath)
$shortcut.TargetPath = $hostExe
$shortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$scriptPath`" -HideConsole"
$shortcut.WorkingDirectory = Split-Path -Parent -Path $scriptPath
$shortcut.IconLocation = "$env:SystemRoot\System32\imageres.dll,15"
$shortcut.Description = 'ReleasePulse - GitHub & PSGallery Download Tracker'
$shortcut.Save()
```

---

## Tips & Tricks

* **Use a Fine-Grained GitHub Token (Zero Permissions Needed):** If you refresh frequently or have many repositories, generate a **Fine-grained personal access token** on GitHub (`Settings -> Developer settings -> Personal access tokens -> Fine-grained tokens`) with **Public Repositories (read-only)** selected and **all permissions left at No access**. This raises your quota from 60 to 5,000 requests/hour without exposing private data.
* **Delta Column vs. Trend Chart:** The **Delta** column on the main grid shows download gains since your *immediately preceding* refresh (`Current - Previous`), so it displays `--` if no new downloads occurred since the last sync. Use the **Trend Chart** tab (or right-click any row -> **View Trend Chart**) to inspect cumulative growth across days, weeks, or all time.
* **Keep History Lean Without Losing Milestones:** Open **Settings -> History Maintenance** and select **Deduplicate unchanged snapshots** to remove redundant flat rows from `ReleasePulse.history.csv` while preserving the exact timestamps where download counts or versions changed.
* **Debug Mode:** Launch `.\ReleasePulse.ps1 -ShowConsole` from a terminal if you want to keep the PowerShell host window open while inspecting network or proxy behavior.

---

## Troubleshooting

* **"Running scripts is disabled on this system" (`PSSecurityException`):**
  Allow locally created and gallery-signed scripts for your user account:
  ```powershell
  Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
  ```
* **GitHub repository shows `0` downloads even though people downloaded the code:**
  GitHub's REST API (`download_count`) only tracks files explicitly uploaded and attached as **Release Assets** (such as `.zip`, `.exe`, `.msi`, or `.ps1` files attached to a GitHub Release). Automatic `Source code (zip)` archives, `git clone` traffic, and raw file views do not have download counters in GitHub's API.
* **GitHub API rate limit exceeded (`403 rate limit exceeded`):**
  Unauthenticated requests are limited to 60 per hour per IP address. Wait for the hourly reset or add a read-only Fine-Grained Personal Access Token in **Settings**.
* **PowerShell Gallery fails to connect in Windows PowerShell 5.1:**
  **ReleasePulse** automatically enables `TLS 1.2` at startup. If your network uses a corporate proxy or firewall, verify that `https://www.powershellgallery.com` and `https://api.github.com` are reachable in your browser.

---

## Release Notes

### v1.0.2

- **Code signing:** Now signed with Microsoft Azure Artifact Signing (Authenticode).
- **No functional changes:** Same code and behavior as the previous version—this patch bump is strictly to ship the signed release.

### v1.0.0

Initial release of **ReleasePulse**, a Windows 10/11 Fluent UI download tracker and trend visualizer for GitHub Releases and PowerShell Gallery packages.

**Highlights**
* **Unified Telemetry Dashboard:** Aggregates release asset downloads across GitHub repositories and package downloads from PowerShell Gallery with live search, source filtering, KPI summary cards, and optional GitHub Personal Access Token support (5,000 requests/hour).
* **Asset & Version Inspector:** Click any repository or package to inspect individual release tags, attached asset file sizes, publish dates, and per-version PSGallery download counts, with quick Copy URL and Open in Browser actions.
* **Interactive Historical Trend Chart:** Plots cumulative downloads and net gains across 7D, 30D, 90D, or All time with hover crosshair inspection, plus a right-click context menu to jump straight from any dashboard row to its growth curve.
* **Portable Config & CSV History:** Stores settings and snapshot logs in `%LOCALAPPDATA%\ReleasePulse` with automatic `+N` delta tracking, one-click CSV export, and built-in history cleanup and deduplication tools.
* **Adaptive Windows 10/11 Fluent UI:** Supports **Auto** (live system theme sync), **Dark**, and **Light** modes with native DWM dark title bars.
* **PS 5.1 & 7.x Compatible:** Runs with zero external dependencies, non-blocking background API workers, and automatic STA relaunch in your active PowerShell host (`powershell.exe` or `pwsh.exe`).

---

## License

Licensed under the [MIT License](LICENSE) — Copyright (c) 2026 Danny Wareham (`waresoft` / `2civics`).

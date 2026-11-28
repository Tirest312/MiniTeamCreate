<div align="center">
  <img src="logo.png" alt="MiniTeamCreate Logo" width="128" />
  <h1>MiniTeamCreate</h1>
  <p><a href="README.md">Русский</a> | <strong>English</strong></p>
  <p>A local alternative to Roblox Team Create for collaborative <strong>Roblox Studio</strong> development over LAN or <strong>Radmin VPN</strong> without publishing your place to the Roblox cloud.</p>
  <p>
    <a href="https://github.com/Tirest312/MiniTeamCreate/releases">
      <img src="https://img.shields.io/badge/Releases-Download-3b82f6?style=for-the-badge&logo=github" alt="Download Release" />
    </a>
  </p>
</div>

Consists of two standalone files with zero external dependencies (plus `start.bat` for one-click launch on Windows):
- `server.js` — lightweight Node.js HTTP server (built-in modules only).
- `MiniTeamCreate.lua` — Roblox Studio plugin.
- `start.bat` — quick double-click server launcher for Windows.

---

## Features

- **Real-time scene sync:** `Workspace`, `ReplicatedStorage`, `ReplicatedFirst`, `ServerScriptService`, `ServerStorage`, `StarterGui`, `StarterPack`, `Lighting`, `SoundService`, `Teams`, `MaterialService`, `TextChatService`, and `StarterPlayer` (including scripts and `StarterCharacter`).
- **120+ supported classes:** parts, `MeshPart` (with caching and parallel preloading), models, scripts (`RunContext`), full UI (including modern `FontFace`), effects, sounds, physics constraints, `Tool`, `Terrain` (voxels and water properties), attributes, and `CollectionService` tags.
- **Safe map conflict protection:** if the server already holds a scene, the plugin will not overwrite your open project — it lets you upload your map, download the server scene, or cancel.
- **Collaboration tools:** 3D friend avatar heads in the viewport, selection outlines, teleport and camera spectate mode, and script editing locks.
- **Team Test (Play F5):** displays friends' avatars and animations while testing together in Play mode.
- **Built-in utilities:** team chat, shared to-do list, change history, and manual/automatic backups with one-click restore.

---

## Requirements

- **Roblox Studio** — for all participants.
- **[Node.js (v18+ LTS)](https://nodejs.org/)** — required **only for the host**.
- **Shared network** — local Wi-Fi/LAN or **[Radmin VPN](https://www.radmin-vpn.com/)** / Hamachi / WireGuard.

---

## Step-by-Step Installation & Setup

### Step 1. Download the project
1. Open the **Releases** section on the right side of this page → **MiniTeamCreate v1.0**.
2. Under **Assets**, download `Source code (zip)`.
3. **Extract the archive** into a regular folder (for example, `C:\MiniTeamCreate`). Do not run files directly from inside the ZIP archive.

---

### Step 2. Install the plugin in Roblox Studio (ALL participants)

**Option 1 — via Roblox Studio (easiest):**
1. Open any place in Roblox Studio.
2. Go to the **Plugins** tab and click **Plugins Folder**.
3. Copy `MiniTeamCreate.lua` into the folder that opens.
4. **Completely close and restart Roblox Studio.**

**Option 2 — open the folder manually (Windows):**
1. Press `Win + R`.
2. Paste the path below and press `Enter`:
   ```text
   %LOCALAPPDATA%\Roblox\Plugins
   ```
3. Copy `MiniTeamCreate.lua` into that folder and restart Roblox Studio.

> **Verification:** After restarting Studio, the **MiniTeamCreate** button will appear in the **Plugins** tab.

---

### Step 3. Start the server (HOST only)

Install **[Node.js (LTS)](https://nodejs.org/)** first, then start the server using any of the methods below:

#### Option A — Double-click `start.bat` (Windows, easiest)
Open the extracted folder and **double-click `start.bat`** (it must stay in the same folder as `server.js`).

#### Option B — Manually via Command Prompt
1. Open the folder containing `server.js`.
2. Click the empty area of the Explorer address bar, type `cmd`, and press `Enter` (or right-click `server.js` → **Copy as path**, open `cmd`, and run `node ` + space + pasted path).
3. Run:
   ```bash
   node server.js
   ```

> **Verification:** The console will show `MiniTeamCreate v1.0 запущен на порту 34872`.  
> **Important:** Keep the console window open while working. If Windows Firewall asks for permission, click **Allow access** so your friends can connect.  
> Scene state is saved automatically to `scene_state.json`, and backups are stored in `backups/`.

---

### Step 4. Connect to the same network (Radmin VPN)
1. **Host:** Open Radmin VPN → **Network** → **Create Network** (set a name and password).
2. **Friends:** Open Radmin VPN → **Network** → **Join Network** using the same credentials.
3. Friends copy the host's IP address shown next to their name in Radmin VPN (usually `26.x.x.x`).

---

### Step 5. Connect inside Roblox Studio
1. Open the **MiniTeamCreate** plugin from the **Plugins** tab.
2. Enter the **Server URL**:
   - **Host:** `http://127.0.0.1:34872`
   - **Friends:** `http://HOST_IP:34872` (e.g. `http://26.142.55.10:34872`)
3. Enter your nickname and click **Подключиться** (Connect):
   - If you have an existing map open — choose **Моя карта на сервер** (upload your map to the server).
   - If you opened an empty Baseplate to join a friend — choose **Скачать с сервера** (download from the server).

---

## Troubleshooting

- **`Node.js is not installed!` / `'node' is not recognized`** — Install Node.js LTS, then reopen `start.bat` / `cmd` (or reboot Windows).
- **Port `34872` is already in use (`EADDRINUSE`)** — The server is already running in another console window or background process. Close the previous window (or end `node.exe` in Task Manager) and run `start.bat` again.
- **Friend cannot connect (timeout / connection error):**
  1. Confirm the host's server window (`start.bat` / `cmd`) is still open.
  2. Check the URL format: must start with `http://` (not `https://`), no spaces, ending with `:34872`.
  3. Ensure Windows Firewall allows `Node.js` (or allow inbound TCP traffic on port `34872`).
- **MiniTeamCreate button is missing in Studio** — Verify that the file in the `Plugins` folder is named `MiniTeamCreate.lua` (not `.zip` or `.lua.txt`) and fully restart Studio.

---

## Limitations & Security

- **CSG Parts (`UnionOperation`, `NegateOperation`, `IntersectOperation`):** Roblox Studio restricts plugins from creating third-party CSG unions via script, so these objects are skipped (skipped classes are logged to the **Output** window on upload).
- **Network Security:** The server has no authentication and is intended strictly for trusted LAN or VPN networks. **Do not expose port `34872` directly to the public internet.**

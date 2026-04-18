MineClub Operator Backup & Fetch
================================

Overview
--------
MineClub Operator Backup & Fetch is a Windows PowerShell WinForms app to back up and restore Minecraft worlds between lab PCs and a central SMB share.

- **Backup server share**: `\\192.168.88.200\MineClubBackups`
- **Local saves folder**: `%APPDATA%\.minecraft\saves`
- Worlds are mirrored with Robocopy, and a versioned ZIP is created per backup.
- Children are inferred from server folder names; display uses spaces, server uses underscores.

Requirements
------------
- Windows with PowerShell 5+
- Network connectivity to `\\192.168.88.200\MineClubBackups`
- Permissions to read/write the share

Installation
------------
### Option A: Using `installer.bat` (recommended)
1. Copy `installer.bat` and `MCBackupUtility.ps1` to a USB stick.
2. Run `installer.bat` from the USB. It will:
   - Create an install folder (prefers `C:\MineClub`, falls back to user/profile-safe paths if needed)
   - Copy the script
   - Create a Desktop shortcut “MineClub Backup & Fetch”
   - Create a USB-side debug launcher (“MineClub Backup & Fetch (Debug).cmd”) that logs console output
   - Log detailed steps to `logs\installer_YYYY-MM-DD_HH-mm-ss.log` on the USB

If the app doesn’t launch, run the USB debug launcher and check the generated log for parse/quoting errors.

### Option B: Manual install
1. Create `C:\MineClub\`
2. Copy `MCBackupUtility.ps1` into `C:\MineClub\`
3. Create a Desktop shortcut pointing to:
   ```bat
   powershell.exe -ExecutionPolicy Bypass -NoProfile -STA -File "C:\MineClub\MCBackupUtility.ps1"
   ```

Server and Local Paths
----------------------
- Server root: `\\192.168.88.200\MineClubBackups`
- Each child has a folder on the server, e.g., `Sam_Smith`
- Inside each child folder:
  - `latest\` holds the current mirrored worlds (one subfolder per world)
  - `versions\` holds ZIP archives created during backups
- Local worlds: `%APPDATA%\.minecraft\saves\<WorldName>`

Child Names & Folder Conventions
--------------------------------
- Display names are canonicalized: Title Case, single spaces, only letters/digits/spaces/dashes, max 50 chars
- Server folders replace spaces with underscores via `Get-Child-Folder-Name` (e.g., `"Sam Smith" → "Sam_Smith"`)
- When reading children, the app scans server folders and shows friendly display names with spaces

UI Overview
-----------
The app has two tabs: **Backup** and **Fetch**. The window is resizable; controls are anchored.

### Backup tab
- Left sidebar:
  - Refresh worlds
  - Add Child… (modal, always on top)
  - Delete local worlds after backup (multi-line)
  - Select All
  - Open Saves Folder
  - Back Up Selected
- Grid columns:
  - `#` (row number)
  - `Select` (checkbox)
  - `World` (text, wraps, dynamic width with sensible max)
  - `Assign to child` (combobox; allows typing a new name)
- Also includes a top-right “Back Up Selected” button

### Fetch tab
- Left sidebar:
  - Child dropdown (`cmbChild`)
  - Refresh
  - Fetch Selected
  - Overwrite if world already exists locally (multi-line)
  - Clear local saves BEFORE fetching
  - Open Saves Folder
  - Open Child’s Server Folder
  - Select All
- Grid columns:
  - `#` (row number)
  - `Select` (checkbox)
  - `World`
  - `Status` = one of “Not present locally”, “Exists locally”, “Will overwrite”, “Fetched”, “Skipped (exists locally)”, or “Error - see log”

Backup Flow (what happens)
--------------------------
1. You select local worlds and assign each to a child
2. The app preflights server availability
3. For each selected world:
   - Mirrors to `\\...\<Child>\latest\<World>` with Robocopy `/MIR /COPY:DAT /XF Thumbs.db desktop.ini`
   - Treats Robocopy exit code `>= 8` as error
   - Sleeps 1s, then creates a ZIP in `versions\` with `Compress-Archive` (wrapped in try/catch)
4. Optional: deletes local worlds after backup (if checked)

Fetch Flow (what happens)
-------------------------
1. You pick a child and click Refresh
   - The app lists server worlds under `latest\` (or the child root if `latest\` is missing)
2. You select worlds to fetch
3. Press “Fetch Selected”
   - Preflights server and ensures local saves folder exists
   - Optional: clears all local saves first (if checked)
   - For each selected world:
     - If world exists locally and Overwrite is OFF → mark “Skipped (exists locally)”
     - Else, Robocopy `/E /COPY:DAT` from server world to local saves
     - Exit code `>= 8` is an error; status updates to “Error - see log”
   - Grid and status label update on completion

Logs
----
- App runtime logs: `C:\MineClub\Logs\OperatorBackup_YYYY-MM-DD.log`
- Per-world Robocopy logs:
  - Backup: `C:\MineClub\Logs\robocopy_backup_<World>_<timestamp>.log`
  - Fetch: `C:\MineClub\Logs\robocopy_fetch_<World>_<timestamp>.log`
- On errors the status bar shows: “Completed with errors - see log at <path>”

Robocopy Exit Codes (summary)
-----------------------------
- `0–7` = success/informational
- `>= 8` = errors (the app treats these as failures and continues to next world)

Troubleshooting
---------------
- **No children listed / server unreachable**: ensure `\\192.168.88.200\MineClubBackups` is online and accessible
- **No worlds listed for a child**: ensure their server folder exists with subfolders in `latest\` (or directly under the child root)
- **Error 2 (file not found) when fetching**: verify the exact path exists on the server:
  - `\\...\<Child_Folder>\latest\<WorldName>\` (preferred), or
  - `\\...\<Child_Folder>\<WorldName>\` (fallback if `latest\` is absent)
- **Overwrite behavior**: turn ON “Overwrite if world already exists locally” to replace local copies
- **Credentials prompts**: set persistent SMB creds once per PC:
  ```bat
  cmdkey /add:192.168.88.200 /user:MINECLUB-SRV\YourAdminUser /pass:YourPassword
  ```

Tips
----
- The “Assign to child” combobox allows typing a new child; the app creates the server folder structure on demand
- Use the left sidebar “Select All” to quickly select/deselect worlds on both tabs
- “Open Saves Folder” and “Open Child’s Server Folder” help verify paths quickly

Uninstall / Update
------------------
- Delete `C:\MineClub\` (or whichever install directory was used)
- Remove the Desktop shortcut
- To update, replace the script and rerun the installer or recreate the shortcut

License
-------
Internal MineClub tooling. No external distribution.



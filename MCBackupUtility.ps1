# MCBackupUtility.ps1 (formerly MineClub-Operator-Backup.ps1)
# Multi-select Minecraft worlds and assign each to a child's folder. Create new child on the fly if needed.

$ErrorActionPreference = 'Stop'
try { Add-Type -AssemblyName System.Windows.Forms } catch { try { "$($_.Exception.Message)" | Out-Host } catch {}; throw }
try { Add-Type -AssemblyName System.Drawing } catch  { try { "$($_.Exception.Message)" | Out-Host } catch {}; throw }
try { Add-Type -AssemblyName Microsoft.VisualBasic } catch { try { "$($_.Exception.Message)" | Out-Host } catch {}; throw }

# ---------------- Config / Settings ----------------
# Settings-backed values (populated via Apply-Settings)
$ServerShareRoot = $null
$ServerUser      = $null
$ServerPass      = $null
$LocalSavesPath  = Join-Path $env:APPDATA ".minecraft\saves"

# Config file path: %LOCALAPPDATA%\MineClub\config.json
$ConfigPath = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "MineClub\config.json" } else { "C:\\ProgramData\\MineClub\\config.json" }

# Resolve a writable WorkDir dynamically
function Resolve-WorkDir {
  $candidates = @()
  if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA "MineClub") }
  if ($env:USERPROFILE)   { $candidates += (Join-Path $env:USERPROFILE   "MineClub") }
  $candidates += "C:\\ProgramData\\MineClub"
  $candidates += "C:\\MineClub"
  try {
    $scriptDef = $MyInvocation.MyCommand.Definition
    if ($scriptDef) {
      $scriptDir = Split-Path -Parent $scriptDef
      if ($scriptDir) { $candidates += (Join-Path $scriptDir "MineClub") }
    }
  } catch {}
  foreach ($p in $candidates) {
    try { New-Item -ItemType Directory -Force -Path $p | Out-Null; return $p } catch {}
  }
  throw "No writable WorkDir found. Tried: $($candidates -join '; ')"
}

$WorkDir = Resolve-WorkDir
$LogDir  = Join-Path $WorkDir "Logs"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$LogFile = Join-Path $LogDir ("OperatorBackup_{0:yyyy-MM-dd}.log" -f (Get-Date))
try {
  $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
  "[$stamp] START MineClub Operator Backup (WorkDir=$WorkDir; Saves=$LocalSavesPath)" | Add-Content -Path $LogFile -Encoding UTF8
} catch {}
New-Item -ItemType Directory -Force -Path $LocalSavesPath | Out-Null

# -------------- Helpers -----------------
function Write-Log {
  param([string]$Message)
  $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
  "[$stamp] $Message" | Tee-Object -FilePath $LogFile -Append | Out-Null
}

function Get-DefaultSettings {
  # Returns a hashtable with default settings
  return @{
    ServerShareRoot = "\\\\192.168.88.200\\MineClubBackups"
    ServerUser      = "MINECLUB-SRV\\admin"
    ServerPass      = ""
    AppPasswordHash = ""
  }
}

function Get-Settings {
  try {
    $defaults = Get-DefaultSettings
    $dir = Split-Path -Parent $ConfigPath
    if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    if (Test-Path $ConfigPath) {
      $raw = Get-Content -LiteralPath $ConfigPath -Raw -ErrorAction Stop
      if (-not [string]::IsNullOrWhiteSpace($raw)) {
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
        $set = @{}
        $set.ServerShareRoot = if ($obj.ServerShareRoot) { [string]$obj.ServerShareRoot } else { $defaults.ServerShareRoot }
        $set.ServerUser      = if ($obj.ServerUser)      { [string]$obj.ServerUser }      else { $defaults.ServerUser }
        $set.ServerPass      = if ($obj.ServerPass)      { [string]$obj.ServerPass }      else { $defaults.ServerPass }
        $set.AppPasswordHash = if ($obj.AppPasswordHash) { [string]$obj.AppPasswordHash } else { $defaults.AppPasswordHash }
        return $set
      }
    }
    return $defaults
  }
  catch {
    Write-Log "ERROR reading settings: $($_.Exception.Message)"
    return (Get-DefaultSettings)
  }
}

function Save-Settings {
  param([hashtable]$Settings)
  try {
    if (-not $Settings) { throw "No settings provided" }
    $dir = Split-Path -Parent $ConfigPath
    if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    ($Settings | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
    Write-Log "Settings saved to $ConfigPath"
  }
  catch {
    Write-Log "ERROR saving settings: $($_.Exception.Message)"
    throw
  }
}

function Apply-Settings {
  param([hashtable]$Settings)
  if (-not $Settings) { $Settings = Get-Settings }
  $script:ServerShareRoot = [string]$Settings.ServerShareRoot
  $script:ServerUser      = [string]$Settings.ServerUser
  $script:ServerPass      = [string]$Settings.ServerPass
  $script:AppPasswordHash = [string]$Settings.AppPasswordHash
}

function Get-FreeDriveLetter {
  $used = (Get-PSDrive -PSProvider FileSystem).Name
  foreach ($c in 'Z','Y','X','W','V','U','T','S','R') {
    if ($used -notcontains $c) { return $c }
  }
  return $null
}

function Ensure-ShareConnected([string]$UncPath,[string]$PromptUser="") {
  if (Test-Path $UncPath) { return $UncPath }
  $cred = New-Object System.Management.Automation.PSCredential($ServerUser, (ConvertTo-SecureString $ServerPass -AsPlainText -Force))
  $letter = Get-FreeDriveLetter
  if (-not $letter) { throw "No free drive letters available." }
  New-PSDrive -Name $letter -PSProvider FileSystem -Root $UncPath -Credential $cred -ErrorAction Stop | Out-Null
  return "$letter`:\"
}

# Load settings now that helpers are defined
Apply-Settings (Get-Settings)

# -------- Password helpers --------
function Compute-PasswordHash([string]$Plain) {
  if ($null -eq $Plain) { $Plain = "" }
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Plain)
    $hash = $sha.ComputeHash($bytes)
    return (([System.BitConverter]::ToString($hash)) -replace '-', '').ToLower()
  } finally { $sha.Dispose() }
}

function Prompt-AppPassword([string]$Title, [string]$Message) {
  $dlg = New-Object System.Windows.Forms.Form
  $dlg.Text = $Title
  $dlg.StartPosition = 'CenterScreen'
  $dlg.FormBorderStyle = 'FixedDialog'
  $dlg.MinimizeBox = $false
  $dlg.MaximizeBox = $false
  $dlg.ShowInTaskbar = $false
  $dlg.Size = New-Object System.Drawing.Size(420, 160)

  $lbl = New-Object System.Windows.Forms.Label
  $lbl.Text = $Message
  $lbl.AutoSize = $true
  $lbl.Location = New-Object System.Drawing.Point(12, 12)

  $txt = New-Object System.Windows.Forms.TextBox
  $txt.Location = New-Object System.Drawing.Point(15, 40)
  $txt.Size = New-Object System.Drawing.Size(380, 24)
  $txt.UseSystemPasswordChar = $true

  $ok = New-Object System.Windows.Forms.Button
  $ok.Text = 'OK'
  $ok.Location = New-Object System.Drawing.Point(224, 80)
  $ok.Size = New-Object System.Drawing.Size(80, 28)
  $ok.Add_Click({ $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK })

  $cancel = New-Object System.Windows.Forms.Button
  $cancel.Text = 'Cancel'
  $cancel.Location = New-Object System.Drawing.Point(315, 80)
  $cancel.Size = New-Object System.Drawing.Size(80, 28)
  $cancel.Add_Click({ $dlg.DialogResult = [System.Windows.Forms.DialogResult]::Cancel })

  $dlg.AcceptButton = $ok
  $dlg.CancelButton = $cancel
  $dlg.Controls.AddRange(@($lbl,$txt,$ok,$cancel))

  [void]$dlg.ShowDialog()
  if ($dlg.DialogResult -eq 'OK') { return $txt.Text }
  return ''
}

function Require-AppPassword {
  if ([string]::IsNullOrEmpty($AppPasswordHash)) { return }
  $maxTries = 3
  for ($i=0; $i -lt $maxTries; $i++) {
    $entered = Prompt-AppPassword -Title "Enter Password" -Message "Enter application password:"
    if ([string]::IsNullOrEmpty($entered)) { continue }
    if ((Compute-PasswordHash $entered) -eq $AppPasswordHash) { return }
    [System.Windows.Forms.MessageBox]::Show("Incorrect password.","MineClub")
  }
  throw "Invalid password."
}

# Gate on app password if configured (after settings loaded and helpers defined)
try { Require-AppPassword } catch { [System.Windows.Forms.MessageBox]::Show("$($_.Exception.Message)","MineClub"); return }

function Open-InExplorer([string]$path) {
  try {
    if (Test-Path $path) {
      Start-Process explorer.exe $path
    } else {
      [System.Windows.Forms.MessageBox]::Show("Path not found:`n$path","MineClub")
    }
  } catch {
    [System.Windows.Forms.MessageBox]::Show("Failed to open:`n$path`n$($_.Exception.Message)","MineClub")
  }
}

function Prompt-ChildName([System.Windows.Forms.Form]$Owner, [string]$Title, [string]$Message) {
  $dlg = New-Object System.Windows.Forms.Form
  $dlg.Text = $Title
  $dlg.StartPosition = 'CenterParent'
  $dlg.FormBorderStyle = 'FixedDialog'
  $dlg.MinimizeBox = $false
  $dlg.MaximizeBox = $false
  $dlg.ShowInTaskbar = $false
  $dlg.Size = New-Object System.Drawing.Size(420, 160)

  $lbl = New-Object System.Windows.Forms.Label
  $lbl.Text = $Message
  $lbl.AutoSize = $true
  $lbl.Location = New-Object System.Drawing.Point(12, 12)

  $txt = New-Object System.Windows.Forms.TextBox
  $txt.Location = New-Object System.Drawing.Point(15, 40)
  $txt.Size = New-Object System.Drawing.Size(380, 24)

  $ok = New-Object System.Windows.Forms.Button
  $ok.Text = 'OK'
  $ok.Location = New-Object System.Drawing.Point(224, 80)
  $ok.Size = New-Object System.Drawing.Size(80, 28)
  $ok.Add_Click({ $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK })

  $cancel = New-Object System.Windows.Forms.Button
  $cancel.Text = 'Cancel'
  $cancel.Location = New-Object System.Drawing.Point(315, 80)
  $cancel.Size = New-Object System.Drawing.Size(80, 28)
  $cancel.Add_Click({ $dlg.DialogResult = [System.Windows.Forms.DialogResult]::Cancel })

  $dlg.AcceptButton = $ok
  $dlg.CancelButton = $cancel
  $dlg.Controls.AddRange(@($lbl,$txt,$ok,$cancel))

  [void]$dlg.ShowDialog($Owner)
  if ($dlg.DialogResult -eq 'OK') { return $txt.Text }
  return ''
}

function Read-Children {
  try {
    if (!(Test-Path $ServerShareRoot)) {
      Write-Log "Server path not accessible: $ServerShareRoot"
      return @()
    }
    if (-not $script:DisplayToFolderCache) { $script:DisplayToFolderCache = @{} }
    $folders = Get-ChildItem -Path $ServerShareRoot -Directory | Select-Object -ExpandProperty Name
    $children = @()
    foreach ($folder in $folders) {
      $displayName = Canonicalise-ChildName $folder
      if ($displayName) { $children += $displayName }
      try { $script:DisplayToFolderCache[$displayName] = $folder } catch {}
    }
    return $children | Sort-Object -Unique
  }
  catch {
    Write-Log "ERROR reading children from server: $($_.Exception.Message)"
    return @()
  }
}

# Resolve display name ("Sam Smith") to actual server folder (e.g., "Sam_Smith" or "Sam's_Worlds")
function Resolve-ChildFolder([string]$displayName) {
  if (-not $displayName) { return $null }
  if (-not $script:DisplayToFolderCache) { [void](Read-Children) }
  if ($script:DisplayToFolderCache.ContainsKey($displayName)) { return $script:DisplayToFolderCache[$displayName] }
  try {
    $candidates = Get-ChildItem -Path $ServerShareRoot -Directory | Select-Object -ExpandProperty Name
    foreach ($f in $candidates) {
      if ((Canonicalise-ChildName $f) -eq (Canonicalise-ChildName $displayName)) {
        $script:DisplayToFolderCache[$displayName] = $f
        return $f
      }
    }
  } catch {}
  # Fallback: simple space->underscore
  return (Get-Child-Folder-Name $displayName)
}

function Canonicalise-ChildName([string]$raw) {
  if (-not $raw) { return "" }
  $cleaned = ($raw -replace "_", " ")
  $cleaned = $cleaned -replace "[^A-Za-z0-9 _-]", ""
  $cleaned = $cleaned -replace "\s+", " "
  $cleaned = $cleaned.Trim()
  $title = (Get-Culture).TextInfo.ToTitleCase($cleaned.ToLower())
  if ($title.Length -gt 50) { $title = $title.Substring(0,50).Trim() }
  return $title
}

function Get-Child-Folder-Name([string]$CanonicalName) {
  return ($CanonicalName -replace ' ', '_')
}

function Ensure-Child-Folders([string]$ChildName) {
  $folderName = Resolve-ChildFolder $ChildName
  $childRoot = Join-Path $ServerShareRoot $folderName
  New-Item -ItemType Directory -Force -Path $childRoot | Out-Null
  New-Item -ItemType Directory -Force -Path (Join-Path $childRoot "latest") | Out-Null
  New-Item -ItemType Directory -Force -Path (Join-Path $childRoot "versions") | Out-Null
  return $childRoot
}

function Add-Child-IfNeeded([string]$ChildName) {
  $kids = Read-Children
  if ($kids -notcontains $ChildName) {
    $resp = [System.Windows.Forms.MessageBox]::Show("Child '$ChildName' not found. Create now?","Add Child", 'YesNo','Question')
    if ($resp -eq 'No') { throw "Child '$ChildName' not created." }
    Ensure-Child-Folders $ChildName | Out-Null
    Write-Log "Created child '$ChildName' and folder structure."
  } else {
    Ensure-Child-Folders $ChildName | Out-Null
  }
}

function Get-WorldList {
  if (!(Test-Path $LocalSavesPath)) { return @() }
  Get-ChildItem -LiteralPath $LocalSavesPath -Directory | Select-Object -ExpandProperty Name
}

# ----------- Fetch Helpers -----------
function Get-ChildWorlds([string]$childDisplayName) {
  try {
    if (-not $childDisplayName) { return @() }
    $folderName = Resolve-ChildFolder $childDisplayName
    $childRoot = Join-Path $ServerShareRoot $folderName
    $latest = Join-Path $childRoot "latest"
    $base = $(if (Test-Path $latest) { $latest } else { $childRoot })
    if (!(Test-Path $base)) { return @() }
    return Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
  }
  catch {
    Write-Log "ERROR reading worlds for '$childDisplayName': $($_.Exception.Message)"
    return @()
  }
}

function Refresh-FetchGrid {
  $gridFetch.Rows.Clear()
  $child = [string]$cmbChild.SelectedItem
  if (-not $child) { return }
  $worlds = Get-ChildWorlds $child
  if ($worlds.Count -eq 0) { [void]$gridFetch.Rows.Add(@(0,$false,"<no server worlds>","")); return }
  $rowNum = 1
  foreach ($w in $worlds) {
    $localWorld = Join-Path $LocalSavesPath $w
    $exists = Test-Path $localWorld
    $statusText = if (-not $exists) { "Not present locally" } else { if ($chkOverwrite.Checked) { "Will overwrite" } else { "Exists locally" } }
    [void]$gridFetch.Rows.Add(@($rowNum,$false,$w,$statusText))
    $rowNum++
  }
  $chkSelectAllFetch.Checked = $false
}

function Backup-World {
  param(
    [string]$WorldName,
    [string]$ChildName,
    [switch]$DeleteLocalAfter
  )
  $srcWorld = Join-Path $LocalSavesPath $WorldName
  if (!(Test-Path $srcWorld)) { throw "Local world '$WorldName' not found." }

  Add-Child-IfNeeded $ChildName
  $folderName = Resolve-ChildFolder $ChildName
  $childRoot = Join-Path $ServerShareRoot $folderName
  $dstLatest = Join-Path $childRoot "latest\$WorldName"
  $versions  = Join-Path $childRoot "versions"
  $stamp     = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
  $zipPath   = Join-Path $versions ("{0}_{1}.zip" -f $WorldName, $stamp)

  Write-Log "Backing up '$WorldName' -> '$ChildName'"
  $roboLog = Join-Path $LogDir ("robocopy_backup_{0}_{1}.log" -f $WorldName, $stamp)
  $null = & robocopy $srcWorld $dstLatest /MIR /COPY:DAT /R:1 /W:2 /NFL /NDL /NP /XF Thumbs.db desktop.ini /LOG:$roboLog /TEE
  $rc = $LASTEXITCODE
  if ($rc -ge 8) { throw "Robocopy failed (RC $rc). See $roboLog" }
  Write-Log "Robocopy OK (RC $rc) to $dstLatest"

  if (Test-Path $zipPath) { Remove-Item $zipPath -Force -ErrorAction SilentlyContinue }
  try {
    Start-Sleep -Seconds 1
    Compress-Archive -Path (Join-Path $srcWorld "*") -DestinationPath $zipPath -Force
    Write-Log "Versioned archive: $zipPath"
  }
  catch {
    Write-Log "Zip failed for '$WorldName': $($_.Exception.Message)"
  }

  if ($DeleteLocalAfter) {
    Remove-Item -LiteralPath $srcWorld -Recurse -Force
    Write-Log "Deleted local world '$WorldName'"
  }
}

# -------------- Build UI ----------------
try {
  $form = New-Object System.Windows.Forms.Form
  $form.Text = "MineClub Operator Backup"
  $form.StartPosition = "CenterScreen"
  $form.Size = New-Object System.Drawing.Size(760, 560)
  $form.TopMost = $false
$form.MinimumSize = New-Object System.Drawing.Size(900, 600)
  $form.FormBorderStyle = 'Sizable'
  $form.ControlBox = $true
  $form.MaximizeBox = $true
  $form.MinimizeBox = $true

# Tabs
$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Location = New-Object System.Drawing.Point(8, 8)
$tabs.Size = New-Object System.Drawing.Size(736, 480)
$tabs.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right -bor [System.Windows.Forms.AnchorStyles]::Bottom)

$tabBackup = New-Object System.Windows.Forms.TabPage
$tabBackup.Text = "Backup"
$tabBackup.AutoScroll = $true

$tabFetch = New-Object System.Windows.Forms.TabPage
$tabFetch.Text = "Fetch"
$tabFetch.AutoScroll = $true

# Settings tab
$tabSettings = New-Object System.Windows.Forms.TabPage
$tabSettings.Text = "Settings"
$tabSettings.AutoScroll = $true

$tabs.TabPages.AddRange(@($tabBackup, $tabFetch, $tabSettings))

$lblInfo = New-Object System.Windows.Forms.Label
$lblInfo.Text = "Tick worlds, assign a child (type or pick). Add new children as needed."
$lblInfo.AutoSize = $true
$lblInfo.Location = New-Object System.Drawing.Point(16, 12)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Object System.Drawing.Point(16, 40)
$grid.Size = New-Object System.Drawing.Size(720, 380)
$grid.AllowUserToAddRows = $false
$grid.RowHeadersVisible = $false
$grid.SelectionMode = 'FullRowSelect'
$grid.AutoSizeColumnsMode = 'None'
$grid.AutoSizeRowsMode = 'AllCells'
$grid.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right -bor [System.Windows.Forms.AnchorStyles]::Bottom)

# Columns
$colIdx = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colIdx.HeaderText = "#"; $colIdx.ReadOnly = $true; $colIdx.Width = 40; $colIdx.AutoSizeMode = 'AllCells'
$grid.Columns.Add($colIdx) | Out-Null

$colSel = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colSel.HeaderText = "Select"; $colSel.Width = 60; $colSel.AutoSizeMode = 'AllCells'
$grid.Columns.Add($colSel) | Out-Null

$colWorld = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colWorld.HeaderText = "World"; $colWorld.ReadOnly = $true
$colWorld.DefaultCellStyle.WrapMode = 'True'
$colWorld.AutoSizeMode = 'None'
$colWorld.Width = 300
$grid.Columns.Add($colWorld) | Out-Null

$colChild = New-Object System.Windows.Forms.DataGridViewComboBoxColumn
$colChild.HeaderText = "Assign to child"
$colChild.FlatStyle = 'Popup'
$colChild.AutoSizeMode = 'AllCells'
$grid.Columns.Add($colChild) | Out-Null

# Allow typing new names in the combo cell
$grid.add_EditingControlShowing({
  param($sender,$e)
  if ($e.Control -is [System.Windows.Forms.DataGridViewComboBoxEditingControl]) {
    $e.Control.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDown  # allow typing
  }
})

$leftPanelBackup = New-Object System.Windows.Forms.Panel
$leftPanelBackup.Location = New-Object System.Drawing.Point(16, 40)
$leftPanelBackup.Size = New-Object System.Drawing.Size(180, 380)
$leftPanelBackup.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Bottom)
$leftPanelBackup.AutoScroll = $true

$grid.Location = New-Object System.Drawing.Point(208, 40)
$grid.Size = New-Object System.Drawing.Size(540, 380)

$btnRefresh = New-Object System.Windows.Forms.Button
$btnRefresh.Text = "Refresh worlds"
$btnRefresh.Location = New-Object System.Drawing.Point(10, 8)
$btnRefresh.Size = New-Object System.Drawing.Size(160, 30)

$btnAddChild = New-Object System.Windows.Forms.Button
$btnAddChild.Text = "Add Backup name..."
$btnAddChild.Location = New-Object System.Drawing.Point(10, 186)
$btnAddChild.Size = New-Object System.Drawing.Size(160, 30)

$chkDelete = New-Object System.Windows.Forms.CheckBox
$chkDelete.Text = "Delete local worlds after backup"
$chkDelete.AutoSize = $false
$chkDelete.Location = New-Object System.Drawing.Point(10, 84)
$chkDelete.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
$chkDelete.Size = New-Object System.Drawing.Size(180, 32)

$btnBackup = New-Object System.Windows.Forms.Button
$btnBackup.Text = "Back Up Selected"
$btnBackup.Location = New-Object System.Drawing.Point(10, 44)
$btnBackup.Size = New-Object System.Drawing.Size(160, 34)
$btnBackup.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)

# Delete selected worlds locally (no backup)
$btnDeleteLocal = New-Object System.Windows.Forms.Button
$btnDeleteLocal.Text = "Delete Selected Locally"
$btnDeleteLocal.Location = New-Object System.Drawing.Point(10, 220)
$btnDeleteLocal.Size = New-Object System.Drawing.Size(160, 34)
$btnDeleteLocal.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)

# --- Backup tab QoL controls ---
$chkSelectAllBackup = New-Object System.Windows.Forms.CheckBox
$chkSelectAllBackup.Text = "Select All"
$chkSelectAllBackup.AutoSize = $true
$chkSelectAllBackup.Location = New-Object System.Drawing.Point(10, 115)

$btnOpenLocalSaves = New-Object System.Windows.Forms.Button
$btnOpenLocalSaves.Text = "Open Saves Folder"
$btnOpenLocalSaves.Location = New-Object System.Drawing.Point(10, 150)
$btnOpenLocalSaves.Size = New-Object System.Drawing.Size(160, 30)

# Events for Backup tab QoL (wire AFTER controls exist)
$chkSelectAllBackup.Add_CheckedChanged({
  foreach ($row in $grid.Rows) { $row.Cells[1].Value = $chkSelectAllBackup.Checked }
})

$btnOpenLocalSaves.Add_Click({
  Open-InExplorer $LocalSavesPath
})

# Delete Selected Locally handler
$btnDeleteLocal.Add_Click({
  try {
    $selectedWorlds = @()
    foreach ($row in $grid.Rows) {
      $sel   = [bool]$row.Cells[1].Value
      $world = [string]$row.Cells[2].Value
      if ($sel -and $world -and $world -ne "<no worlds found>") { $selectedWorlds += $world }
    }
    if ($selectedWorlds.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show("No worlds selected.","MineClub"); return }

    $msg  = "Delete the following worlds from this PC?`n`n" + ($selectedWorlds -join "`n")
    $resp = [System.Windows.Forms.MessageBox]::Show($msg, "Confirm Delete", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($resp -ne [System.Windows.Forms.DialogResult]::Yes) { return }

    foreach ($w in $selectedWorlds) {
      $path = Join-Path $LocalSavesPath $w
      if (Test-Path $path) {
        try {
          Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
          Write-Log "Deleted local world '$w'"
        } catch {
          Write-Log "ERROR deleting local world '$w': $($_.Exception.Message)"
        }
      }
    }

    Load-Worlds
    [System.Windows.Forms.MessageBox]::Show("Deletion complete.","MineClub")
  }
  catch {
    [System.Windows.Forms.MessageBox]::Show("Delete failed: $($_.Exception.Message)","MineClub")
  }
})

$status = New-Object System.Windows.Forms.Label
$status.Text = "Ready - Server: $ServerShareRoot"
$status.AutoSize = $true
$status.Location = New-Object System.Drawing.Point(16, 496)
$status.Anchor = ([System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Left)

$leftPanelBackup.Controls.AddRange(@($btnRefresh,$btnAddChild,$chkDelete,$chkSelectAllBackup,$btnOpenLocalSaves,$btnBackup,$btnDeleteLocal))
$tabBackup.Controls.AddRange(@($lblInfo,$leftPanelBackup,$grid,$btnBackupTop))
$form.Controls.AddRange(@($tabs,$status))

# ---------------- Fetch Tab UI ----------------
$cmbChild = New-Object System.Windows.Forms.ComboBox
$cmbChild.DropDownStyle = 'DropDownList'
$cmbChild.Location = New-Object System.Drawing.Point(16, 12)
$cmbChild.Size = New-Object System.Drawing.Size(300, 28)

$btnFetchRefresh = New-Object System.Windows.Forms.Button
$btnFetchRefresh.Text = "Refresh"
$btnFetchRefresh.Location = New-Object System.Drawing.Point(326, 10)
$btnFetchRefresh.Size = New-Object System.Drawing.Size(100, 30)

$gridFetch = New-Object System.Windows.Forms.DataGridView
$gridFetch.Location = New-Object System.Drawing.Point(208, 40)
$gridFetch.Size = New-Object System.Drawing.Size(540, 320)
$gridFetch.AllowUserToAddRows = $false
$gridFetch.RowHeadersVisible = $false
$gridFetch.SelectionMode = 'FullRowSelect'
$gridFetch.AutoSizeColumnsMode = 'None'
$gridFetch.AutoSizeRowsMode = 'AllCells'
$gridFetch.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right -bor [System.Windows.Forms.AnchorStyles]::Bottom)

$colFetchIdx = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colFetchIdx.HeaderText = "#"; $colFetchIdx.ReadOnly = $true; $colFetchIdx.Width = 40; $colFetchIdx.AutoSizeMode = 'AllCells'
[void]$gridFetch.Columns.Add($colFetchIdx)

$colFetchSel = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colFetchSel.HeaderText = "Select"; $colFetchSel.Width = 60; $colFetchSel.AutoSizeMode = 'AllCells'
[void]$gridFetch.Columns.Add($colFetchSel)

$colFetchWorld = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colFetchWorld.HeaderText = "World"; $colFetchWorld.ReadOnly = $true
$colFetchWorld.DefaultCellStyle.WrapMode = 'True'
$colFetchWorld.AutoSizeMode = 'None'
$colFetchWorld.Width = 300
[void]$gridFetch.Columns.Add($colFetchWorld)

$colFetchStatus = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colFetchStatus.HeaderText = "Status"; $colFetchStatus.ReadOnly = $true
[void]$gridFetch.Columns.Add($colFetchStatus)

$chkClearBeforeFetch = New-Object System.Windows.Forms.CheckBox
$chkClearBeforeFetch.Text = "Clear local saves BEFORE fetching"
$chkClearBeforeFetch.AutoSize = $true
$chkClearBeforeFetch.Location = New-Object System.Drawing.Point(16, 388)
$chkClearBeforeFetch.Checked = $false
$chkClearBeforeFetch.Anchor = ([System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Left)

$chkOverwrite = New-Object System.Windows.Forms.CheckBox
$chkOverwrite.Text = "Overwrite if world already exists locally"
$chkOverwrite.AutoSize = $true
$chkOverwrite.Location = New-Object System.Drawing.Point(260, 388)
$chkOverwrite.Checked = $true
$chkOverwrite.Anchor = ([System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Left)

$btnFetchSelected = New-Object System.Windows.Forms.Button
$btnFetchSelected.Text = "Fetch Selected"
$btnFetchSelected.Location = New-Object System.Drawing.Point(520, 382)
$btnFetchSelected.Size = New-Object System.Drawing.Size(196, 34)
$btnFetchSelected.Anchor = ([System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Right)

# --- Fetch tab QoL controls ---
$chkSelectAllFetch = New-Object System.Windows.Forms.CheckBox
$chkSelectAllFetch.Text = "Select All"
$chkSelectAllFetch.AutoSize = $true
$chkSelectAllFetch.Location = New-Object System.Drawing.Point(430, 420)

$btnOpenLocalSavesFetch = New-Object System.Windows.Forms.Button
$btnOpenLocalSavesFetch.Text = "Open Minecraft Saves"
$btnOpenLocalSavesFetch.Location = New-Object System.Drawing.Point(16, 454)
$btnOpenLocalSavesFetch.Size = New-Object System.Drawing.Size(140, 30)

$btnOpenChildFolder = New-Object System.Windows.Forms.Button
$btnOpenChildFolder.Text = "Open Server Folder"
$btnOpenChildFolder.Location = New-Object System.Drawing.Point(160, 454)
$btnOpenChildFolder.Size = New-Object System.Drawing.Size(220, 30)

$leftPanelFetch = New-Object System.Windows.Forms.Panel
$leftPanelFetch.Location = New-Object System.Drawing.Point(16, 40)
$leftPanelFetch.Size = New-Object System.Drawing.Size(180, 380)
$leftPanelFetch.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Bottom)
$leftPanelFetch.AutoScroll = $true

# Progress bar for Fetch
$progressFetch = New-Object System.Windows.Forms.ProgressBar
$progressFetch.Location = New-Object System.Drawing.Point(10, 306)
$progressFetch.Size = New-Object System.Drawing.Size(160, 12)
$progressFetch.Style = 'Blocks'
$progressFetch.Visible = $false
$progressFetch.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)

$cmbChild.Location = New-Object System.Drawing.Point(10, 8)
$cmbChild.Size = New-Object System.Drawing.Size(160, 28)
$btnFetchRefresh.Location = New-Object System.Drawing.Point(10, 44)
$btnFetchRefresh.Size = New-Object System.Drawing.Size(160, 30)
$btnFetchSelected.Location = New-Object System.Drawing.Point(10, 84)
$btnFetchSelected.Size = New-Object System.Drawing.Size(160, 34)
$btnFetchSelected.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
$chkOverwrite.Location = New-Object System.Drawing.Point(10, 126)
$chkOverwrite.AutoSize = $false
$chkOverwrite.Size = New-Object System.Drawing.Size(160, 36)
$chkOverwrite.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
$chkClearBeforeFetch.Location = New-Object System.Drawing.Point(10, 166)
$chkClearBeforeFetch.AutoSize = $false
$chkClearBeforeFetch.Size = New-Object System.Drawing.Size(160, 36)
$chkClearBeforeFetch.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
$btnOpenLocalSavesFetch.Location = New-Object System.Drawing.Point(10, 212)
$btnOpenLocalSavesFetch.Size = New-Object System.Drawing.Size(160, 30)
$btnOpenLocalSavesFetch.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
$btnOpenChildFolder.Location = New-Object System.Drawing.Point(10, 248)
$btnOpenChildFolder.Size = New-Object System.Drawing.Size(160, 30)
$btnOpenChildFolder.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)
$chkSelectAllFetch.Location = New-Object System.Drawing.Point(10, 284)
$chkSelectAllFetch.Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left)

$leftPanelFetch.Controls.AddRange(@($cmbChild,$btnFetchRefresh,$btnFetchSelected,$chkClearBeforeFetch,$chkOverwrite,$btnOpenLocalSavesFetch,$btnOpenChildFolder,$chkSelectAllFetch,$progressFetch))

$tabFetch.Controls.Clear()
$tabFetch.Controls.AddRange(@($leftPanelFetch,$gridFetch))

# ---------------- Settings Tab UI ----------------
$lblSrv = New-Object System.Windows.Forms.Label
$lblSrv.Text = "Server Share Root"
$lblSrv.AutoSize = $true
$lblSrv.Location = New-Object System.Drawing.Point(16, 16)

$txtSrv = New-Object System.Windows.Forms.TextBox
$txtSrv.Location = New-Object System.Drawing.Point(16, 36)
$txtSrv.Size = New-Object System.Drawing.Size(400, 24)

$lblUser = New-Object System.Windows.Forms.Label
$lblUser.Text = "Server Username"
$lblUser.AutoSize = $true
$lblUser.Location = New-Object System.Drawing.Point(16, 70)

$txtUser = New-Object System.Windows.Forms.TextBox
$txtUser.Location = New-Object System.Drawing.Point(16, 90)
$txtUser.Size = New-Object System.Drawing.Size(400, 24)

$lblPass = New-Object System.Windows.Forms.Label
$lblPass.Text = "Server Password"
$lblPass.AutoSize = $true
$lblPass.Location = New-Object System.Drawing.Point(16, 124)

$txtPass = New-Object System.Windows.Forms.TextBox
$txtPass.Location = New-Object System.Drawing.Point(16, 144)
$txtPass.Size = New-Object System.Drawing.Size(400, 24)
$txtPass.UseSystemPasswordChar = $true

$lblAppPass = New-Object System.Windows.Forms.Label
$lblAppPass.Text = "App Login Password (leave blank to keep)"
$lblAppPass.AutoSize = $true
$lblAppPass.Location = New-Object System.Drawing.Point(16, 178)

$txtAppPass = New-Object System.Windows.Forms.TextBox
$txtAppPass.Location = New-Object System.Drawing.Point(16, 198)
$txtAppPass.Size = New-Object System.Drawing.Size(400, 24)
$txtAppPass.UseSystemPasswordChar = $true

$chkClearAppPass = New-Object System.Windows.Forms.CheckBox
$chkClearAppPass.Text = "Clear App Password"
$chkClearAppPass.AutoSize = $true
$chkClearAppPass.Location = New-Object System.Drawing.Point(16, 228)

$btnTestServer = New-Object System.Windows.Forms.Button
$btnTestServer.Text = "Test Server"
$btnTestServer.Location = New-Object System.Drawing.Point(16, 260)
$btnTestServer.Size = New-Object System.Drawing.Size(120, 30)

$btnSaveSettings = New-Object System.Windows.Forms.Button
$btnSaveSettings.Text = "Save Settings"
$btnSaveSettings.Location = New-Object System.Drawing.Point(142, 260)
$btnSaveSettings.Size = New-Object System.Drawing.Size(120, 30)

$btnReloadSettings = New-Object System.Windows.Forms.Button
$btnReloadSettings.Text = "Reload Settings"
$btnReloadSettings.Location = New-Object System.Drawing.Point(268, 260)
$btnReloadSettings.Size = New-Object System.Drawing.Size(120, 30)

# Initialize fields from current settings
$txtSrv.Text  = $ServerShareRoot
$txtUser.Text = $ServerUser
$txtPass.Text = $ServerPass

$tabSettings.Controls.AddRange(@($lblSrv,$txtSrv,$lblUser,$txtUser,$lblPass,$txtPass,$lblAppPass,$txtAppPass,$chkClearAppPass,$btnTestServer,$btnSaveSettings,$btnReloadSettings))

# Settings handlers
$btnReloadSettings.Add_Click({
  try {
    $s = Get-Settings
    Apply-Settings $s
    $txtSrv.Text  = $ServerShareRoot
    $txtUser.Text = $ServerUser
    $txtPass.Text = $ServerPass
    [System.Windows.Forms.MessageBox]::Show("Settings reloaded.","MineClub")
  } catch {
    [System.Windows.Forms.MessageBox]::Show("Failed to reload settings: $($_.Exception.Message)","MineClub")
  }
})

$btnSaveSettings.Add_Click({
  try {
    $s = @{
      ServerShareRoot = [string]$txtSrv.Text
      ServerUser      = [string]$txtUser.Text
      ServerPass      = [string]$txtPass.Text
      AppPasswordHash = [string]$AppPasswordHash
    }
    if (-not [string]::IsNullOrEmpty($txtAppPass.Text)) {
      $s.AppPasswordHash = Compute-PasswordHash ([string]$txtAppPass.Text)
    } elseif ($chkClearAppPass.Checked) {
      $s.AppPasswordHash = ""
    }
    Save-Settings $s
    Apply-Settings $s
    $status.Text = "Settings saved. Ready - Server: $ServerShareRoot"
    [System.Windows.Forms.MessageBox]::Show("Settings saved.","MineClub")
  } catch {
    [System.Windows.Forms.MessageBox]::Show("Failed to save settings: $($_.Exception.Message)","MineClub")
  }
})

$btnTestServer.Add_Click({
  try {
    # Use current entries (not yet saved) to test
    $testRoot = [string]$txtSrv.Text
    $testUser = [string]$txtUser.Text
    $testPass = [string]$txtPass.Text
    $prevUser = $ServerUser; $prevPass = $ServerPass; $prevRoot = $ServerShareRoot
    $ServerShareRoot = $testRoot; $ServerUser = $testUser; $ServerPass = $testPass
    $mapped = Ensure-ShareConnected $ServerShareRoot
    if (Test-Path $mapped) {
      [System.Windows.Forms.MessageBox]::Show("Connection OK: $mapped","MineClub")
    } else {
      [System.Windows.Forms.MessageBox]::Show("Connection failed.","MineClub")
    }
    $ServerShareRoot = $prevRoot; $ServerUser = $prevUser; $ServerPass = $prevPass
  } catch {
    [System.Windows.Forms.MessageBox]::Show("Test failed: $($_.Exception.Message)","MineClub")
  }
})

function Load-Children-IntoGrid {
  try {
    $kids = Read-Children
    if ($null -eq $colChild) { return }
    try { $colChild.Items.Clear() } catch {}
    foreach ($k in $kids) { try { [void]$colChild.Items.Add($k) } catch {} }
  } catch {
    try { Write-Log "ERROR Load-Children-IntoGrid: $($_.Exception.Message)" } catch {}
  }
}

function Load-Worlds {
  $grid.Rows.Clear()
  $worlds = Get-WorldList
  if ($worlds.Count -eq 0) { [void]$grid.Rows.Add(@(0,$false,"<no worlds found>",$null)); return }
  $rowNum = 1
  foreach ($w in $worlds) {
    [void]$grid.Rows.Add(@($rowNum,$false,$w,$null))
    $rowNum++
  }
}

$btnRefresh.Add_Click({
  try {
    Load-Children-IntoGrid
    Load-Worlds
    $status.Text = "World list refreshed."
    $chkSelectAllBackup.Checked = $false
  } catch {
    [System.Windows.Forms.MessageBox]::Show("Refresh failed: $($_.Exception.Message)","MineClub")
  }
})

$btnAddChild.Add_Click({
  $raw = Prompt-ChildName -Owner $form -Title "Add Child" -Message "New child's display name (letters/numbers/spaces/dashes):"
  if (-not $raw) { return }
  $name = Canonicalise-ChildName $raw
  if (-not $name) { [System.Windows.Forms.MessageBox]::Show("Invalid name.","Add Child"); return }
  $kids = Read-Children
  if ($kids -contains $name) {
    [System.Windows.Forms.MessageBox]::Show("'$name' already exists.","Add Child")
  } else {
    Ensure-Child-Folders $name | Out-Null
    Load-Children-IntoGrid
    [System.Windows.Forms.MessageBox]::Show("Added '$name'.","Add Child")
    Write-Log "User added child '$name'"
  }
})

$btnBackup.Add_Click({
  try {
    if (-not (Test-Path $ServerShareRoot)) {
      [System.Windows.Forms.MessageBox]::Show("Backup server not reachable at $ServerShareRoot","MineClub")
      return
    }
    $selected = @()
    foreach ($row in $grid.Rows) {
      $sel   = [bool]$row.Cells[1].Value
      $world = [string]$row.Cells[2].Value
      $childRaw = [string]$row.Cells[3].FormattedValue  # includes typed values
      if ($sel -and $world -and $world -ne "<no worlds found>") {
        $child = Canonicalise-ChildName $childRaw
        if (-not $child) { throw "World '$world' has no valid child name." }
        $selected += [PSCustomObject]@{ World=$world; Child=$child }
      }
    }
    if ($selected.Count -eq 0) { throw "No worlds selected." }

    $status.Text = "Backing up..."
    foreach ($item in $selected) {
      Backup-World -WorldName $item.World -ChildName $item.Child -DeleteLocalAfter:$chkDelete.Checked
    }
    $status.Text = "Backup complete."
    [System.Windows.Forms.MessageBox]::Show("Backup completed for selected worlds.","MineClub")
    if ($chkDelete.Checked) { Load-Worlds }
  }
  catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    [System.Windows.Forms.MessageBox]::Show("Backup failed: $($_.Exception.Message)","MineClub")
    $status.Text = "Backup failed."
  }
})

# -------------- Fetch events --------------
$btnFetchRefresh.Add_Click({
  try {
    if ($null -eq $cmbChild) { throw "Fetch UI not initialized" }
    $previous = [string]$cmbChild.SelectedItem
    $kids = Read-Children
    try { $cmbChild.BeginUpdate() } catch {}
    $cmbChild.Items.Clear()
    $kids | ForEach-Object { [void]$cmbChild.Items.Add($_) }
    if ($previous -and ($kids -contains $previous)) {
      $cmbChild.SelectedItem = $previous
    } elseif ($cmbChild.Items.Count -gt 0 -and -not $cmbChild.SelectedItem) {
      $cmbChild.SelectedIndex = 0
    }
    try { $cmbChild.EndUpdate() } catch {}
    Refresh-FetchGrid
    $status.Text = "Fetch list refreshed."
  }
  catch {
    [System.Windows.Forms.MessageBox]::Show("Failed to refresh children/worlds: $($_.Exception.Message)","MineClub")
  }
})

$cmbChild.add_SelectedIndexChanged({ Refresh-FetchGrid })

$tabs.add_SelectedIndexChanged({
  if ($tabs.SelectedTab -eq $tabFetch) {
    if ($btnFetchRefresh) { $btnFetchRefresh.PerformClick() }
  }
})

$btnFetchSelected.Add_Click({
  try {
    if (-not (Test-Path $ServerShareRoot)) {
      [System.Windows.Forms.MessageBox]::Show("Backup server not reachable at $ServerShareRoot","MineClub")
      return
    }
    New-Item -ItemType Directory -Force -Path $LocalSavesPath | Out-Null
    $child = [string]$cmbChild.SelectedItem
    if (-not $child) { [System.Windows.Forms.MessageBox]::Show("Select a child first.","MineClub"); return }

    $selected = @()
    foreach ($row in $gridFetch.Rows) {
      $sel   = [bool]$row.Cells[1].Value
      $world = [string]$row.Cells[2].Value
      if ($sel -and $world -and $world -ne "<no server worlds>") { $selected += $world }
    }
    if ($selected.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show("No worlds selected.","MineClub"); return }

    # Progress
    $progressFetch.Visible = $true
    $progressFetch.Minimum = 0
    $progressFetch.Maximum = $selected.Count
    $progressFetch.Value   = 0
    $status.Text = "Fetching..."
    [System.Windows.Forms.Application]::DoEvents()

    if ($chkClearBeforeFetch.Checked) {
      Get-ChildItem -LiteralPath $LocalSavesPath -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
      }
      Write-Log "Cleared local saves before fetch."
    }

    $folderName = Resolve-ChildFolder $child
    $childRoot = Join-Path $ServerShareRoot $folderName
    $latest = Join-Path $childRoot "latest"
    $base = $(if (Test-Path $latest) { $latest } else { $childRoot })

    $hadErrors = $false
    foreach ($worldName in $selected) {
      try {
        $src = Join-Path $base $worldName
        $dst = Join-Path $LocalSavesPath $worldName
        if ((Test-Path $dst) -and (-not $chkOverwrite.Checked)) {
          Write-Log "Skipped fetch for '$worldName' (exists locally, overwrite off)"
          foreach ($row in $gridFetch.Rows) { if ([string]$row.Cells[2].Value -eq $worldName) { $row.Cells[3].Value = "Skipped (exists locally)" } }
          continue
        }
        $roboLog = Join-Path $LogDir ("robocopy_fetch_{0}_{1}.log" -f $worldName, (Get-Date -Format "yyyy-MM-dd_HH-mm-ss"))
        $null = & robocopy $src $dst /E /COPY:DAT /R:1 /W:2 /NFL /NDL /NP /LOG:$roboLog /TEE
        $rc = $LASTEXITCODE
        if ($rc -ge 8) {
          $hadErrors = $true
          Write-Log "Fetch robocopy failed for '$worldName' (RC $rc). See $roboLog"
          foreach ($row in $gridFetch.Rows) { if ([string]$row.Cells[2].Value -eq $worldName) { $row.Cells[3].Value = "Error - see log" } }
          continue
        }
        Write-Log "Fetched '$worldName' (RC $rc)"
        foreach ($row in $gridFetch.Rows) { if ([string]$row.Cells[2].Value -eq $worldName) { $row.Cells[3].Value = "Fetched" } }
      }
      catch {
        $hadErrors = $true
        Write-Log "ERROR fetching world '$worldName': $($_.Exception.Message)"
        foreach ($row in $gridFetch.Rows) { if ([string]$row.Cells[2].Value -eq $worldName) { $row.Cells[3].Value = "Error - see log" } }
      }
      $progressFetch.Value++
      [System.Windows.Forms.Application]::DoEvents()
    }

    Refresh-FetchGrid
    $status.Text = if ($hadErrors) { "Completed with errors - see log at $LogFile" } else { "Fetch complete" }
    $progressFetch.Visible = $false
  }
  catch {
    [System.Windows.Forms.MessageBox]::Show("Fetch failed: $($_.Exception.Message)","MineClub")
    $status.Text = "Fetch failed."
    $progressFetch.Visible = $false
  }
})

# Events for Fetch tab QoL
$chkSelectAllFetch.Add_CheckedChanged({
  foreach ($row in $gridFetch.Rows) { $row.Cells[1].Value = $chkSelectAllFetch.Checked }
})

$btnOpenLocalSavesFetch.Add_Click({
  Open-InExplorer $LocalSavesPath
})

$btnOpenChildFolder.Add_Click({
  $child = [string]$cmbChild.SelectedItem
  if (-not $child) {
    # No child selected: open the server root folder
    Open-InExplorer $ServerShareRoot
    return
  }
  $folderName = Resolve-ChildFolder $child
  $childRoot  = Join-Path $ServerShareRoot $folderName
  Open-InExplorer $childRoot
})
  # Initial load
  Load-Children-IntoGrid
  Load-Worlds
  [void]$form.ShowDialog()
}
catch {
  try { Write-Log "FATAL: $($_.Exception.Message)" } catch {}
  [System.Windows.Forms.MessageBox]::Show("Startup failed: $($_.Exception.Message)\nSee log at $LogFile","MineClub")
}

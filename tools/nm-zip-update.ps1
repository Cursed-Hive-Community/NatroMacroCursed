<#
  nm-zip-update.ps1 - Install or update this fork of Natro Macro without git.

  For somebody who has never installed anything: it downloads the fork from
  GitHub as an archive, with what Windows already has, and replaces the
  macro's files in place. The settings folder is never touched, nor any file
  the user added. Asked for on 8 December: Git Sync needs Git installed and
  six commands typed once, which is too much for the friends the fork is
  given to.

  First install, one line in PowerShell (a window asks for the Natro folder).
  This file has no byte order mark and no character outside ASCII, so that
  text downloaded and turned into a script block parses as it is:

      & ([scriptblock]::Create((irm https://raw.githubusercontent.com/Cursed-Hive-Community/NatroMacroCursed/feature/rays-extensions/tools/nm-zip-update.ps1)))

  From then on the macro offers each new version when it starts, and runs
  this script itself. By hand:

      powershell -ExecutionPolicy Bypass -File tools\nm-zip-update.ps1
      ... -Check          only say whether there is a newer version
      ... -Restart        start the macro again afterwards
      ... -OnConflict Cancel|Overwrite   answer the conflict question in advance
      ... -Sha <commit>   install that commit rather than the newest
      ... -Yes            never wait for a key, for a run nobody watches

  What a conflict is: a file the user changed on this PC that the update
  changes too. Each install keeps a hash of every file it wrote, in
  .nm-install.json, so "changed on this PC" is known file by file. The user
  is shown the list and chooses: cancel the whole update, or overwrite -
  the files overwritten are copied to update-backup\<date> first (the user's
  rule). A file the user changed that the update does not touch is left as
  it is.

  Exit codes: 0 done or up to date, 10 (-Check) a newer version exists, 2 the
  user cancelled, 1 something failed.

  Targets Windows PowerShell 5.1, which ships with Windows 10.
#>
param(
  [string] $Target = '',
  [switch] $Check,
  [switch] $Restart,
  [ValidateSet('Ask', 'Cancel', 'Overwrite')] [string] $OnConflict = 'Ask',
  [string] $Sha = '',
  [switch] $Yes,
  [string] $Repo = 'Cursed-Hive-Community/NatroMacroCursed',
  [string] $Branch = 'feature/rays-extensions'
)

# GitHub refuses anything older than TLS 1.2, which Windows PowerShell 5.1
# does not offer by default.
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'
$ManifestName = '.nm-install.json'

# The shared helpers: beside this script, or - run from the one line above,
# where there is no "beside" - from the same place on GitHub.
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'nm-common.ps1'))) {
  . (Join-Path $PSScriptRoot 'nm-common.ps1')
} else {
  # without the byte order mark the file starts with, which a script block
  # made from text refuses
  . ([scriptblock]::Create((Invoke-RestMethod "https://raw.githubusercontent.com/$Repo/$Branch/tools/nm-common.ps1").TrimStart([char]0xFEFF)))
}

if ($Yes) { Set-NmQuiet $true }

function Write-NmZipLog {
  # Every run leaves a line, in the folder the user is asked to send when
  # something goes wrong.
  param([string] $Folder, [string] $Text)
  $settings = Join-Path $Folder 'settings'
  if (-not (Test-Path $settings)) { return }
  try {
    Add-Content -LiteralPath (Join-Path $settings 'update_log.txt') `
      -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $Text) -Encoding UTF8
  } catch { }
}

function Select-NmZipFolder {
  # The one-line install has no folder of its own: ask for the macro's.
  Add-Type -AssemblyName System.Windows.Forms
  $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
  $dialog.Description = 'Choose your Natro Macro folder - the one with START.bat in it.'
  $dialog.ShowNewFolderButton = $false
  if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return '' }
  return $dialog.SelectedPath
}

function Show-NmZipQuestion {
  param([string] $Text, [string] $Title)
  Add-Type -AssemblyName System.Windows.Forms
  return [System.Windows.Forms.MessageBox]::Show($Text, $Title,
    [System.Windows.Forms.MessageBoxButtons]::YesNo,
    [System.Windows.Forms.MessageBoxIcon]::Question)
}

function Get-NmZipManifest {
  param([string] $Folder)
  $path = Join-Path $Folder $ManifestName
  if (-not (Test-Path -LiteralPath $path)) { return $null }
  try { return (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json) } catch { return $null }
}

function Get-NmZipHashes {
  # relative path -> SHA-256, for every file under $Root.
  param([string] $Root)
  $out = @{}
  $prefix = $Root.TrimEnd('\') + '\'
  Get-ChildItem -LiteralPath $Root -Recurse -File -Force | ForEach-Object {
    $out[$_.FullName.Substring($prefix.Length)] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
  }
  return $out
}

function Get-NmZipLocalHash {
  param([string] $Folder, [string] $Relative)
  $path = Join-Path $Folder $Relative
  if (-not (Test-Path -LiteralPath $path)) { return '' }
  return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}

function Get-NmZipChanges {
  # The titles of the commits between two versions, newest first, for the
  # user to see what they are being offered.
  param([string] $From, [string] $To)
  if (-not $From) { return @() }
  try {
    $cmp = Invoke-RestMethod "https://api.github.com/repos/$Repo/compare/$From...$To"
    return @($cmp.commits | ForEach-Object { ($_.commit.message -split "`n")[0] }) | Select-Object -Last 25
  } catch { return @() }
}

# --- where ------------------------------------------------------------------

if (-not $Target) {
  if ($PSScriptRoot -and (Test-NmMacroFolder (Split-Path $PSScriptRoot -Parent))) {
    $Target = Split-Path $PSScriptRoot -Parent
  } else {
    $Target = Select-NmZipFolder
    if (-not $Target) { Write-NmFail 'No folder chosen.'; exit 2 }
  }
}
$Target = (Resolve-Path -LiteralPath $Target).Path
if (-not (Test-NmMacroFolder $Target)) {
  Write-NmFail "$Target is not a Natro Macro folder: there is no submacros\natro_macro.ahk in it."
  Wait-NmKey
  exit 1
}

# A folder git updates is git's: two updaters writing the same files would
# each take the other's changes for the user's.
if ((Test-Path (Join-Path $Target '.git')) -and -not $Check) {
  Write-NmFail 'This folder is updated with git - use Git Sync in the macro, or nm-update.bat.'
  Wait-NmKey
  exit 1
}

# --- which version ----------------------------------------------------------

$manifest = Get-NmZipManifest $Target
$installed = if ($manifest) { $manifest.sha } else { '' }
try {
  $latest = if ($Sha) { $Sha } else { (Invoke-RestMethod "https://api.github.com/repos/$Repo/commits/$Branch").sha }
} catch {
  Write-NmFail "Could not reach GitHub: $($_.Exception.Message)"
  exit 1
}

if ($Check) {
  # one line per fact, read by the macro: installed, latest, then the titles
  Write-Output "installed $installed"
  Write-Output "latest $latest"
  if ($installed -eq $latest) { exit 0 }
  Get-NmZipChanges $installed $latest | ForEach-Object { Write-Output "change $_" }
  exit 10
}

if ($installed -eq $latest) {
  Write-NmInfo "Already up to date ($($latest.Substring(0, 7)))."
  Wait-NmKey
  exit 0
}

Write-NmStep "Updating $Target"
if ($installed) { Write-NmInfo "from $($installed.Substring(0, 7)) to $($latest.Substring(0, 7))" }
else { Write-NmInfo "to $($latest.Substring(0, 7)) - first install with this tool: every file of the macro is written, settings are kept" }

# --- download ----------------------------------------------------------------

$work = Join-Path $env:TEMP ('nm-zip-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
  Write-NmStep 'Downloading'
  $zip = Join-Path $work 'fork.zip'
  Invoke-WebRequest "https://codeload.github.com/$Repo/zip/$latest" -OutFile $zip -UseBasicParsing
  Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $work 'x')
  $root = @(Get-ChildItem -LiteralPath (Join-Path $work 'x') -Directory)[0].FullName
  $new = Get-NmZipHashes $root

  # --- what changes, and what conflicts ------------------------------------

  $old = @{}
  if ($manifest) { $manifest.files.PSObject.Properties | ForEach-Object { $old[$_.Name] = $_.Value } }
  $conflicts = @()
  foreach ($rel in @($old.Keys)) {
    $local = Get-NmZipLocalHash $Target $rel
    $changedHere = $local -and ($local -ne $old[$rel])
    $changedThere = (-not $new.ContainsKey($rel)) -or ($new[$rel] -ne $old[$rel])
    if ($changedHere -and $changedThere) { $conflicts += $rel }
  }

  if ($conflicts.Count -gt 0) {
    $answer = $OnConflict
    if ($answer -eq 'Ask') {
      $list = ($conflicts | Select-Object -First 15 | ForEach-Object { "  $_" }) -join "`n"
      if ($conflicts.Count -gt 15) { $list += "`n  ... and $($conflicts.Count - 15) more" }
      $reply = Show-NmZipQuestion ("These files were changed on this PC, and the update changes them too:`n`n$list" +
        "`n`nYes: overwrite them with the new version. Your versions are copied to update-backup first." +
        "`nNo: cancel the whole update. Nothing is changed.") 'Natro Macro update - conflict'
      $answer = if ($reply -eq [System.Windows.Forms.DialogResult]::Yes) { 'Overwrite' } else { 'Cancel' }
    }
    if ($answer -eq 'Cancel') {
      Write-NmWarn "Cancelled: $($conflicts.Count) file(s) changed on this PC conflict with the update."
      Write-NmZipLog $Target "cancelled the update to $latest - conflicts: $($conflicts -join ', ')"
      Wait-NmKey
      exit 2
    }
  }

  # --- apply -----------------------------------------------------------------

  # The macro of this folder only: Windows keeps its AutoHotkey.exe locked
  # while it runs, and another folder's macro is none of this update's business.
  Write-NmStep 'Closing the macro of this folder'
  Stop-NmMacroProcess $Target

  if ($conflicts.Count -gt 0) {
    $backup = Join-Path $Target ('update-backup\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    foreach ($rel in $conflicts) {
      $src = Join-Path $Target $rel
      if (Test-Path -LiteralPath $src) {
        $dst = Join-Path $backup $rel
        New-Item -ItemType Directory -Path (Split-Path $dst -Parent) -Force | Out-Null
        Copy-Item -LiteralPath $src -Destination $dst -Force
      }
    }
    Write-NmInfo "Your versions of $($conflicts.Count) file(s) are in $backup"
  }

  Write-NmStep 'Writing the new files'
  $written = 0; $failed = @()
  foreach ($rel in $new.Keys) {
    # a file the user changed that this update does not change is theirs
    if ($old.ContainsKey($rel) -and ($new[$rel] -eq $old[$rel])) { continue }
    if ((Get-NmZipLocalHash $Target $rel) -eq $new[$rel]) { continue }
    $dst = Join-Path $Target $rel
    try {
      New-Item -ItemType Directory -Path (Split-Path $dst -Parent) -Force | Out-Null
      Copy-Item -LiteralPath (Join-Path $root $rel) -Destination $dst -Force -ErrorAction Stop
      $written++
    } catch { $failed += $rel }
  }
  # files the fork no longer has, unless the user had changed them and kept them
  $removed = 0
  foreach ($rel in @($old.Keys)) {
    if ($new.ContainsKey($rel)) { continue }
    $local = Get-NmZipLocalHash $Target $rel
    if ($local -and (($local -eq $old[$rel]) -or ($conflicts -contains $rel))) {
      Remove-Item -LiteralPath (Join-Path $Target $rel) -Force -ErrorAction SilentlyContinue
      $removed++
    }
  }
  if ($failed.Count -gt 0) {
    # the record is not moved on: the next run writes these again
    Write-NmFail "$($failed.Count) file(s) could not be written: $($failed -join ', ')"
    Write-NmZipLog $Target "update to $latest incomplete - not written: $($failed -join ', ')"
    Wait-NmKey
    exit 1
  }

  # The record of what this install wrote: what it found for a file it left
  # alone keeps the user's change recognisable as theirs next time.
  $files = [ordered]@{}
  foreach ($rel in ($new.Keys | Sort-Object)) {
    $files[$rel] = if ($old.ContainsKey($rel) -and ($new[$rel] -eq $old[$rel])) { $old[$rel] } else { $new[$rel] }
  }
  $record = [ordered]@{ repo = $Repo; branch = $Branch; sha = $latest; at = (Get-Date -Format 's'); files = $files }
  ($record | ConvertTo-Json -Depth 3) | Set-Content -LiteralPath (Join-Path $Target $ManifestName) -Encoding UTF8

  Write-NmInfo "$written file(s) written, $removed removed. Now on $($latest.Substring(0, 7))."
  Write-NmZipLog $Target ("updated to $latest - $written written, $removed removed" +
    $(if ($conflicts.Count) { ", overwritten: $($conflicts -join ', ')" } else { '' }))
}
finally {
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

if ($Restart) { Start-NmMacro $Target }
Wait-NmKey
exit 0

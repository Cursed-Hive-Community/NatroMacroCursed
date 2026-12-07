<#
  nm-zip-update-test.ps1 - Drive nm-zip-update.ps1 end to end, on a throwaway
  folder, against the real GitHub.

      powershell -ExecutionPolicy Bypass -File tools\nm-zip-update-test.ps1 -Old <sha> -New <sha>

  Old and New are two commits of the fork on GitHub, where New changes
  submacros\extensions\notices.ahk and leaves patterns\Lines.ahk alone. It
  installs Old into a folder under %TEMP% holding only a settings file,
  changes both files and adds one of its own, then updates to New three
  ways: cancelling on the conflict, overwriting it, and once more with
  nothing to do. Every expectation prints PASS or FAIL; the exit code is the
  number of failures.
#>
param(
  [Parameter(Mandatory)] [string] $Old,
  [Parameter(Mandatory)] [string] $New
)

$updater = Join-Path $PSScriptRoot 'nm-zip-update.ps1'
$T = Join-Path $env:TEMP 'nm-zip-test\macro'
$fails = 0

function Expect([bool] $ok, [string] $what) {
  if ($ok) { Write-Output "PASS  $what" } else { Write-Output "FAIL  $what"; $script:fails++ }
}
function Run-Update([string[]] $more) {
  $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $updater -Target $T -Yes @more 2>&1 | Out-String
  return @{ code = $LASTEXITCODE; out = $out }
}
function Sha([string] $rel) { (Get-FileHash -LiteralPath (Join-Path $T $rel) -Algorithm SHA256).Hash }
function Manifest { Get-Content -LiteralPath (Join-Path $T '.nm-install.json') -Raw | ConvertFrom-Json }

Remove-Item -LiteralPath (Split-Path $T -Parent) -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $T 'submacros'), (Join-Path $T 'settings') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $T 'submacros\natro_macro.ahk') -Value '; a stock folder'
Set-Content -LiteralPath (Join-Path $T 'settings\nm_config.ini') -Value 'keep=me'

# 1. the first install
$r = Run-Update @('-Sha', $Old)
Expect ($r.code -eq 0) "first install of $($Old.Substring(0,7)) succeeds (exit $($r.code))"
Expect ((Manifest).sha -eq $Old) 'the record names the installed commit'
Expect ((Get-Content (Join-Path $T 'settings\nm_config.ini')) -eq 'keep=me') 'settings untouched by the install'
Expect ((Get-Content (Join-Path $T 'submacros\natro_macro.ahk') -TotalCount 3 | Out-String) -notmatch 'a stock folder') 'the macro itself was written'

# 2. the user's own changes, and a file of their own
Add-Content -LiteralPath (Join-Path $T 'submacros\extensions\notices.ahk') -Value ';changed on this PC'
Add-Content -LiteralPath (Join-Path $T 'patterns\Lines.ahk') -Value ';changed on this PC too'
Set-Content -LiteralPath (Join-Path $T 'patterns\Mine.ahk') -Value ';my own pattern'
$mineLines = Sha 'patterns\Lines.ahk'
$mineNotices = Sha 'submacros\extensions\notices.ahk'

# 3. the check
$r = Run-Update @('-Check')
Expect ($r.code -eq 10) "the check sees a newer version (exit $($r.code))"
Expect ($r.out -match 'change ') 'and lists what changes'

# 4. a conflict, cancelled
$r = Run-Update @('-Sha', $New, '-OnConflict', 'Cancel')
Expect ($r.code -eq 2) "a conflict cancelled exits 2 (exit $($r.code))"
Expect ((Sha 'submacros\extensions\notices.ahk') -eq $mineNotices) 'and leaves the conflicting file as it was'
Expect ((Manifest).sha -eq $Old) 'and the record where it was'

# 5. a conflict, overwritten
$r = Run-Update @('-Sha', $New, '-OnConflict', 'Overwrite')
Expect ($r.code -eq 0) "a conflict overwritten updates (exit $($r.code))"
Expect ((Manifest).sha -eq $New) 'the record names the new commit'
Expect ((Sha 'submacros\extensions\notices.ahk') -ne $mineNotices) 'the conflicting file is the new version'
$backup = Get-ChildItem -LiteralPath (Join-Path $T 'update-backup') -Recurse -File -Filter 'notices.ahk' -ErrorAction SilentlyContinue | Select-Object -First 1
Expect ($backup -and ((Get-FileHash $backup.FullName -Algorithm SHA256).Hash -eq $mineNotices)) 'and the user version is in update-backup'
Expect ((Sha 'patterns\Lines.ahk') -eq $mineLines) 'a file changed here that the update does not touch is kept'
Expect (Test-Path (Join-Path $T 'patterns\Mine.ahk')) 'a file of the user own is kept'
Expect ((Get-Content (Join-Path $T 'settings\nm_config.ini')) -eq 'keep=me') 'settings untouched by the update'

# 6. nothing to do
$r = Run-Update @('-Sha', $New)
Expect (($r.code -eq 0) -and ($r.out -match 'up to date')) "the same version again is up to date (exit $($r.code))"

Write-Output "$fails failed"
exit $fails

;Update - offering a newer version of the fork, and installing it, without git
;
;Asked for on 8 December: Git Sync needs Git installed and a few commands
;typed once, which the friends the fork is given to cannot be asked to do.
;tools\nm-zip-update.ps1 downloads the fork from GitHub as an archive and
;writes it over this folder, keeping settings and anything the user added,
;and asking before it overwrites a file the user changed (see there).
;
;The user's rules: the macro looks for a newer version when it starts, and
;asks, with what changes; and the Git Sync button becomes Update. A folder git
;updates keeps Git Sync: two updaters writing the same files would each take
;the other's changes for the user's.

ext_updateByZip() {
	return !DirExist(A_WorkingDir "\.git") && FileExist(A_WorkingDir "\tools\nm-zip-update.ps1")
}

;At start-up, once the window is up. Not while the macro is already running:
;the question waits for the next start rather than landing over a session.
ext_updateAtStart() {
	if ext_updateByZip()
		ext_updateCheck(0)
}
;From the Update button: the same, said either way.
ext_updateButton(*) {
	ext_updateCheck(1)
}

;Ask GitHub, in a hidden PowerShell so the window does not freeze, and answer
;once it has: asked is 1 from the button, 0 at start-up, -1 from the timer
;that waits for the answer.
ext_updateCheck(asked := 0) {
	global MacroState
	static pid := 0, by := 0, since := 0
	local text := "", installed := "", latest := "", changes := "", line, n := 0

	if (asked != -1) {
		if (pid && ProcessExist(pid))
			return 0
		by := asked, since := A_TickCount
		try FileDelete A_WorkingDir "\settings\update_check.txt"
		Run A_ComSpec ' /c powershell -NoProfile -ExecutionPolicy Bypass -File "' A_WorkingDir '\tools\nm-zip-update.ps1" -Check -Yes > "'
			. A_WorkingDir '\settings\update_check.txt" 2>&1', A_WorkingDir, "Hide", &pid
		SetTimer ext_updateCheckPoll, 1000
		return 1
	}
	if (ProcessExist(pid) && (A_TickCount - since < 90000))
		return 0
	SetTimer ext_updateCheckPoll, 0
	try text := FileRead(A_WorkingDir "\settings\update_check.txt")
	Loop Parse text, "`n", "`r" {
		line := A_LoopField
		if (SubStr(line, 1, 10) = "installed ")
			installed := Trim(SubStr(line, 11))
		else if (SubStr(line, 1, 7) = "latest ")
			latest := Trim(SubStr(line, 8))
		else if ((SubStr(line, 1, 7) = "change ") && (++n <= 12))
			changes .= "- " SubStr(line, 8) "`n"
	}
	if (latest = "") {
		if by
			MsgBox "Could not reach GitHub to look for a newer version. Check the connection and try again.", "Update", 0x40030
		return 0
	}
	if (installed = latest) {
		if by
			MsgBox "This macro is up to date.", "Update", 0x40040
		return 0
	}
	if (!by && (MacroState != 0))
		return 0
	if (MsgBox("A newer version of the macro is available." ((changes != "") ? "`n`nWhat changes:`n" changes : "")
		. "`nUpdate now? The macro closes, updates and starts again. Your settings are kept, and you are asked"
		. " before any file you changed yourself is overwritten.", "Update", 0x40024) != "Yes")
		return 0
	Run 'powershell -NoProfile -ExecutionPolicy Bypass -File "' A_WorkingDir '\tools\nm-zip-update.ps1" -Restart', A_WorkingDir
	ExitApp
}
ext_updateCheckPoll() {
	ext_updateCheck(-1)
}

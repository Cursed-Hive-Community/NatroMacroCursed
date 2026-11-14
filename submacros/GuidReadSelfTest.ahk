#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon
#Warn All, Off

;Is a guid's star reader on when it should be?
;
;	.\submacros\AutoHotkey64.exe /script .\submacros\GuidReadSelfTest.ahk
;
;This runs the real background.ahk, as natro_macro starts it, and stands in
;for natro_macro: it takes the name background.ahk looks for and listens for
;what the reader says. There is no Roblox here, so a reader that is on says
;"nowindow" every five seconds, and one that is off says nothing - which is
;all that is asked.
;
;It exists because the reader was never on. The fleet told background.ahk
;that the account was a guid only when the role changed, and the role is
;known before background.ahk is started, so the message went nowhere. The
;star was not read, the fleet took the guid for not ready, sent it to the
;reserve and left it there. Nothing ran background.ahk in any test.
;
;Not to be run beside a real macro: both would answer to the same name.

OnError guidtest_Error

guidtest_lines := [], guidtest_failed := 0, guidtest_heard := [], guidtest_pid := 0
guidtest_diag := A_ScriptDir "\..\settings\guidread_diag.txt"

DetectHiddenWindows 1
WinSetTitle "natro_macro stand-in", A_ScriptHwnd
OnMessage(0x004A, guidtest_OnCopyData, 255)

;1 - not a guid: the reader stays off
guidtest_Run(0)
guidtest_Check("not a guid: the reader says nothing", !guidtest_Wait(12))
;2 - the role changes while the macro runs: natro_macro says so
try PostMessage 0x5554, 8, 1, , "background.ahk ahk_class AutoHotkey"
guidtest_Check("made a guid while running: the reader speaks", guidtest_Wait(20))
;3 - a guid from the start, which is every start after the first
guidtest_Run(1)
guidtest_Check("a guid when the macro starts: the reader speaks", guidtest_Wait(20))
guidtest_Check("with no Roblox window it says so: " (guidtest_heard.Length ? guidtest_heard[1] : "")
	, guidtest_heard.Length && (guidtest_heard[1] = "nowindow"))
guidtest_Finish()

;background.ahk as nm_Start runs it: thirteen arguments, then whether this
;account is a guid.
guidtest_Run(guid) {
	global guidtest_pid, guidtest_heard
	local pid := 0

	guidtest_Stop()
	guidtest_heard := []
	Run '"' A_AhkPath '" /script "' A_ScriptDir '\background.ahk" "0" "0" "0" "0" "0" "0" "" "" "0" "0" "0" "0" "0" "' guid '"'
		, , "Hide", &pid
	guidtest_pid := pid
}
guidtest_Stop() {
	global guidtest_pid

	if guidtest_pid
		try ProcessClose(guidtest_pid)
	guidtest_pid := 0
	Sleep 300
}
;Did the reader say anything within secs?
guidtest_Wait(secs) {
	global guidtest_heard
	local deadline := A_TickCount + secs * 1000

	while (A_TickCount < deadline) {
		if guidtest_heard.Length
			return 1
		Sleep 200
	}
	return 0
}
;What background.ahk sends natro_macro: wParam 3 is the star's charge.
guidtest_OnCopyData(wParam, lParam, *) {
	global guidtest_heard

	if (wParam = 3)
		guidtest_heard.Push(StrGet(NumGet(lParam, 2 * A_PtrSize, "Ptr")))
	return 1
}
guidtest_Check(what, ok) {
	global guidtest_lines, guidtest_failed

	if !ok
		guidtest_failed++
	guidtest_lines.Push((ok ? "PASS  " : "FAIL  ") what)
}
guidtest_Finish() {
	global guidtest_lines, guidtest_failed, guidtest_diag
	local text := "", v, a

	guidtest_Stop()
	for v in guidtest_lines
		text .= v "`r`n"
	try FileDelete guidtest_diag
	try FileAppend "Guid star reader on AutoHotkey " A_AhkVersion "`r`n`r`n" text "`r`n" guidtest_failed " failed`r`n"
		, guidtest_diag, "UTF-8"
	for a in A_Args
		if (a = "/quiet") {
			FileAppend (guidtest_failed ? "FAIL" : "PASS") "`n", "*"
			ExitApp guidtest_failed ? 1 : 0
		}
	MsgBox (guidtest_failed ? guidtest_failed " checks failed." : "Every check passed.")
		. "`n`nsettings\guidread_diag.txt", "Guid read self-test"
	ExitApp guidtest_failed ? 1 : 0
}
guidtest_Error(e, *) {
	global guidtest_diag

	try FileAppend "ERROR: " e.Message " - " e.What " (line " e.Line ")`r`n", guidtest_diag, "UTF-8"
	try guidtest_Stop()
	for a in A_Args
		if (a = "/quiet")
			FileAppend "FAIL`n", "*"
	ExitApp 1
	return 1
}

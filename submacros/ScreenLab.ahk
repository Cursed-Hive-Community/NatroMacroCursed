#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon
;Roblox.ahk reads globals that only the macro sets
#Warn All, Off

;Screen Lab, opened from the macro's Advanced tab or by itself:
;
;	.\submacros\AutoHotkey64.exe /script .\submacros\ScreenLab.ahk
;
;Everything is in extensions\screenlab.ahk. The macro closes every script of
;its own when it starts and stops, and leaves this one (ext_keepsOpen): it
;ends when its window is closed.
#Include "%A_ScriptDir%\..\lib"
#Include "Gdip_All.ahk"
#Include "Gdip_ImageSearch.ahk"
#Include "Roblox.ahk"
#Include "JSON.ahk"
#Include "%A_ScriptDir%\extensions\screenlab.ahk"
SetWorkingDir A_ScriptDir "\.."
global Lab := ""
OnError(LabError)
pToken := Gdip_Startup()
OnExit(LabExit)
lab_Open(A_WorkingDir "\settings\screenlab")

LabExit(*) {
	lab_SaveNow()
}

;Said in the window and kept in errors.txt: a tool for finding faults does not
;hide its own.
LabError(e, *) {
	global Lab
	try FileAppend FormatTime(, "yyyy-MM-dd HH:mm:ss") " " e.Message " " e.Extra " - " e.What " (" e.File ":" e.Line ")`r`n"
		, A_WorkingDir "\settings\screenlab\errors.txt", "UTF-8"
	try {
		lab_Say("Error: " e.Message " (line " e.Line "), kept in settings\screenlab\errors.txt", 1)
		return 1
	}
	return 0
}

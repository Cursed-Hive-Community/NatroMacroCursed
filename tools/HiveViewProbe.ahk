#Requires AutoHotkey v2.0
#SingleInstance Force

;What the camera sees from the hive, all the way round - for fixing "Hive not
;recognised by camera" (AUDIT.md, B4).
;
;	submacros\AutoHotkey64.exe tools\HiveViewProbe.ahk
;
;Run by the user, from the macro's folder, with the macro stopped and the
;character standing at its hive. The camera is turned one step at a time,
;eight steps for a full turn, once at the zoom it has and once zoomed out.
;Each view is saved as tools\hive_probe\<pass>_<step>.png, and the colour of
;the squares the macro could look at goes to tools\hive_probe\report.txt with
;the verdict Natro's own test gives each. Nothing else is touched; the zoom is
;left zoomed out, which the macro's next reset copes with.
;
;Why: Natro decides which way the camera faces from the average colour of
;one square low in the middle of the screen. On the user's install that
;square holds the avatar and the floor when the camera faces the hive, and
;the hive's orange frame when it faces away - nearly the opposite of what the
;test expects. A better rule needs the real views to be checked against.

#Include "%A_ScriptDir%\..\lib"
#Include "Gdip_All.ahk"
#Include "Gdip_ImageSearch.ahk"
#Include "Roblox.ahk"

RotRight := "sc034", ZoomOut := "sc018"
out := A_ScriptDir "\hive_probe"

if (MsgBox("Before pressing OK:`n`n- stop the macro`n- reset your character so it stands at its hive"
	. "`n`nThen keep your hands off the mouse and keyboard for about thirty seconds."
	, "Hive view probe", 0x41) != "OK")
	ExitApp

hp_token := Gdip_Startup()
DirCreate out
try FileDelete out "\report.txt"
ActivateRoblox()
Sleep 500
GetRobloxClientPos()
if (windowWidth <= 0) {
	MsgBox "Roblox is not open.", "Hive view probe", 0x10
	ExitApp
}
hp_Say("window " windowWidth "x" windowHeight ", " FormatTime(, "yyyy-MM-dd HH:mm:ss"))
hp_Say("squares: bottom = the one Natro looks at; upper = above the avatar; left, right = the edges")
hp_Pass("asis")
Send "{" ZoomOut " 15}"
Sleep 1500
hp_Pass("zoomedout")
Gdip_Shutdown(hp_token)
MsgBox "Done. Send the folder`n`n" out "`n`nThe camera is zoomed out; the macro's next reset will set it as usual."
	, "Hive view probe", 0x40
ExitApp

;Eight steps of the camera, a picture and the colours at each. The eighth
;step brings it back where it started.
hp_Pass(name) {
	global RotRight, windowX, windowY, windowWidth, windowHeight, out
	local step, pBM, line, sq, box, hsv

	SetKeyDelay 100, 50
	Loop 8 {
		step := A_Index - 1
		Sleep 900
		GetRobloxClientPos()
		pBM := Gdip_BitmapFromScreen(windowX "|" windowY "|" windowWidth "|" windowHeight)
		Gdip_SaveBitmapToFile(pBM, out "\" name "_" step ".png")
		line := name " step " step ":"
		for sq, box in hp_Squares() {
			hsv := hp_HSV(pBM, box*)
			line .= "  " sq " h" Round(hsv.h) " s" Round(hsv.s) " v" Round(hsv.v)
				. (hp_IsHoneycomb(hsv) ? " (honeycomb)" : "")
		}
		Gdip_DisposeImage(pBM)
		hp_Say(line)
		Send "{" RotRight "}"
	}
}
;x, y, w, h of each square inside the window, a quarter of its height across.
hp_Squares() {
	global windowWidth, windowHeight
	local q := windowHeight // 4

	return Map("bottom", [(windowWidth - q) // 2, windowHeight * 5 // 8, q, q]
		, "upper", [(windowWidth - q) // 2, windowHeight // 8, q, q]
		, "left", [windowWidth // 16, windowHeight * 3 // 8, q, q]
		, "right", [windowWidth - windowWidth // 16 - q, windowHeight * 3 // 8, q, q])
}
hp_HSV(pBM, x, y, w, h) {
	local r := 0, g := 0, b := 0, n := 0, c, mx, mn, hue := 0

	Loop h // 4 {
		yy := y + (A_Index - 1) * 4
		Loop w // 4 {
			c := Gdip_GetPixel(pBM, x + (A_Index - 1) * 4, yy)
			r += (c >> 16) & 255, g += (c >> 8) & 255, b += c & 255, n++
		}
	}
	r /= n, g /= n, b /= n
	mx := Max(r, g, b), mn := Min(r, g, b)
	if (mx != mn)
		hue := (mx = r) ? 60 * Mod((g - b) / (mx - mn) + 6, 6)
			: (mx = g) ? 60 * ((b - r) / (mx - mn) + 2)
			: 60 * ((r - g) / (mx - mn) + 4)
	return {h: hue, s: mx ? (mx - mn) / mx * 100 : 0, v: mx / 255 * 100}
}
;Natro's test, as isHoneycomb in natro_macro.ahk has it.
hp_IsHoneycomb(c) {
	return (c.h >= 20) && (c.h <= 55) && (c.s >= 50) && (c.v >= 20) && (c.v <= 85)
}
hp_Say(text) {
	global out
	FileAppend text "`r`n", out "\report.txt", "UTF-8"
}

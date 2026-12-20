#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon
#Warn All, Off
;over SSH nobody can close an error dialog
OnError(SelfTestError)

;The Screen Lab: its arithmetic, its folder, and its window's own handlers.
;
;	.\submacros\AutoHotkey64.exe /script .\submacros\ScreenLabSelfTest.ahk
;
;The window is built hidden, on settings\screenlab_selftest, emptied first:
;never on the user's captures. The pictures are the Pro Shop's in
;tools\notice-shots. What it draws is kept there as view.png for a person to
;look at, and the controls' rectangles are checked against each other, as no
;window can be photographed over SSH. What this cannot show: a capture of a
;real Roblox window, the keys, and a hand on the mouse.
#Include "%A_ScriptDir%\..\lib"
#Include "Gdip_All.ahk"
#Include "Gdip_ImageSearch.ahk"
#Include "Roblox.ahk"
#Include "JSON.ahk"
#Include "%A_ScriptDir%\extensions\screenlab.ahk"
SetWorkingDir A_ScriptDir "\.."
global Lab := "", lines := [], failed := 0
pToken := Gdip_Startup()
shots := A_WorkingDir "\tools\notice-shots", folder := A_WorkingDir "\settings\screenlab_selftest"

Same(r, x, y, w, h) {
	return (IsObject(r) && (r.x = x) && (r.y = y) && (r.w = w) && (r.h = h))
}

;---- geometry ----
Check(Same(lab_RectFrom(10.2, 20.9, 14.7, 22.1, 100, 100), 10, 20, 5, 3), "a drag takes both its end pixels")
Check(Same(lab_RectFrom(14.7, 22.1, 10.2, 20.9, 100, 100), 10, 20, 5, 3), "and the same backwards")
Check(Same(lab_RectFrom(-30, -5, 500, 500, 100, 80), 0, 0, 100, 80), "a drag past the edges stops at them")
Check(Same(lab_RectClamp({x: 90, y: 70, w: 50, h: 50}, 100, 80), 90, 70, 10, 10), "a rectangle half outside is cut")
Check(!lab_RectClamp({x: 100, y: 0, w: 5, h: 5}, 100, 80), "one outside is none")
v := lab_ViewZoom({x: 100, y: 50, z: 1}, 200, 100, 4)
Check((v.x + 200 / v.z = 300) && (v.y + 100 / v.z = 150), "zooming keeps the pixel under the mouse")
Check(lab_ViewZoom(v, 0, 0, 1000).z = 32, "the zoom stops at 32")
v := lab_ViewFit(1920, 1080, 960, 600)
Check((v.z = 0.5) && (v.x = 0) && (v.y = -60), "a capture is fitted and centred")

;---- right or not ----
Say(text, absent := 0) {
	return Map("text", text, "absent", absent)
}
Check(lab_Match("Text", Say("Paper Planter"), "Paper Planier").ok, "a letter off in a long name is right")
Check(!lab_Match("Text", Say("Yes"), "Yep").ok, "a letter off in a short one is not")
Check(!lab_Match("Text", Say("Paper x12"), "Paper x13").ok, "a figure off is not, whatever the letters")
Check(lab_Match("Number", Say("25,000"), "25 000").ok && !lab_Match("Number", Say("25,000"), "25,008").ok, "a number is exact or wrong")
Check(!lab_Match("Number", Say("12"), "").ok, "nothing read is not a number")
Check(lab_Match("Text", Say("", 1), " ").ok && !lab_Match("Text", Say("", 1), "honey").ok, "nothing there: only nothing is right")

;---- the folder ----
try DirDelete folder, 1
DirCreate folder
hard := 'a "quoted" \ back`tslash, é ü, {x:[1]}, 100%'
data := lab_DataNew()
data["regions"]["Prix " hard] := Map("x", 1, "y", 2, "w", 3, "h", 4, "kind", "Number", "note", hard, "winW", 1920, "winH", 1080)
data["shots"]["a.png"] := Map("w", 1920, "h", 1080, "offsetY", "", "source", "key", "labels", Map("Prix " hard, Say("007")))
data["shots"]["b.png"] := Map("w", 1920, "h", 1080, "offsetY", 4, "source", "burst", "labels", Map())
Check(lab_DataSave(folder, data) = "", "lab.json is written")
back := lab_DataLoad(folder, &problem)
Check((problem = "") && (back["regions"]["Prix " hard]["note"] == hard), "and read back, quotes, accents and all")
Check(back["shots"]["a.png"]["labels"]["Prix " hard]["text"] == "007", "a label of figures keeps its zeros")
Check((back["shots"]["b.png"]["labels"] is Map) && (back["shots"]["b.png"]["labels"].Count = 0), "a capture with no label")
Check((back["options"]["every"] = 500) && (back["options"]["keyShot"] = "F7"), "and the options")
FileDelete folder "\lab.json"
FileAppend SubStr('{"regions": {"half": {}}}', 1, 18), folder "\lab.json"
back := lab_DataLoad(folder, &problem)
kept := 0
loop files folder "\lab-unreadable-*.json"
	kept++
Check((problem != "") && kept && !FileExist(folder "\lab.json") && !back["regions"].Count, "one cut short is put aside, not written over")

;---- the window ----
lab_Open(folder, 0)
Check(InStr(Lab.ui["Say"].Text, "lab.json") = 0 && (Lab.shot = ""), "it opens on an empty folder")
first := lab_Import(shots "\proshop_craft_green.png")
Check((first != "") && (Lab.shot = first) && Lab.pShot, "a picture is added and shown")
pSource := Gdip_CreateBitmapFromFile(shots "\proshop_craft_green.png"), off := 0
Check((Lab.sw = Gdip_GetImageWidth(pSource)) && (Lab.sh = Gdip_GetImageHeight(pSource)), "at its size")
loop 400 {
	x := Mod(A_Index * 37, Lab.sw), y := Mod(A_Index * 53, Lab.sh)
	off += (Gdip_GetPixel(Lab.pShot, x, y) != Gdip_GetPixel(pSource, x, y))
}
Gdip_DisposeImage(pSource)
Check(!off, "and pixel for pixel (" off " of 400 differ)")

;mx, my of the middle of an image pixel, as the mouse would have it
Drag(mode, x1, y1, x2, y2) {
	local z := Lab.view
	lab_DragStart(mode, (x1 + 0.5 - z.x) * z.z, (y1 + 0.5 - z.y) * z.z)
	lab_DragTo((x1 + x2) / 2 * z.z - z.x * z.z, (y2 + 0.5 - z.y) * z.z)
	lab_DragEnd((x2 + 0.5 - z.x) * z.z, (y2 + 0.5 - z.y) * z.z)
}
ui := Lab.ui
Drag("new", 130, 45, 329, 84)
Check(Same(Lab.cur, 130, 45, 200, 40) && (ui["W"].Value = 200), "a drag marks the pixels it covers")
lab_RegionSave()
Check(!Lab.data["regions"].Count, "no name, not saved")
ui["Name"].Value := "Craft button", ui["Says"].Value := "Craft Item"
lab_RegionSave()
Check(Lab.data["regions"].Has("Craft button") && (Lab.data["shots"][first]["labels"]["Craft button"]["text"] = "Craft Item"), "a region is saved with what it says")
lab_ReadOne()
Check(ui["Reads"].GetCount() = 10 || (nm_OCR_Language() = ""), "it is read ten ways")
got := ""
loop ui["Reads"].GetCount()
	got .= " [" ui["Reads"].GetText(A_Index, 1) ": " ui["Reads"].GetText(A_Index, 3) "]"
lines.Push("      read:" got)
Check(InStr(ui["Colours"].Text, "1b772b"), "the button's green is found (" ui["Colours"].Text ")")

;the second capture, with the first one's region, and a name to change
second := lab_Import(shots "\proshop_craft_red.png")
Check((Lab.sel = "Craft button") && (ui["Says"].Value = ""), "another capture starts without a label")
ui["Absent"].Value := 1, lab_LabelChanged()
Check(Lab.data["shots"][second]["labels"]["Craft button"]["absent"] = 1, "nothing there is a label")
ui["Name"].Value := "Craft", lab_RegionSave()
Check(!Lab.data["regions"].Has("Craft button") && Lab.data["shots"][first]["labels"].Has("Craft") && Lab.data["shots"][second]["labels"].Has("Craft"), "a new name takes the labels along")
lab_ReadAll()
Check((ui["Reads"].GetCount() = 10) && InStr(ui["Reads"].GetText(1, 2), " of 2") || (nm_OCR_Language() = ""), "both labelled captures are read (" ui["Say"].Text ")")
Check(!Lab.busy && (ui["BtnAll"].Text != "Stop"), "and the button is given back")

;the mouse: a click selects, a drag with the right button moves
Drag("new", 300, 100, 320, 110)
Check((Lab.sel = "") && (ui["Name"].Value = ""), "a new drag leaves the saved region alone")
v := Lab.view
lab_DragStart("new", (200 - v.x) * v.z, (60 - v.y) * v.z), lab_DragEnd((200 - v.x) * v.z, (60 - v.y) * v.z)
Check(Lab.sel = "Craft", "a click selects the region under it")
Drag("again", 140, 50, 300, 80)
Check((Lab.sel = "Craft") && Same(Lab.cur, 140, 50, 161, 31) && (Lab.data["regions"]["Craft"]["w"] = 200), "marked again, it waits for Save")
was := Lab.view
lab_DragStart("move", 100, 100), lab_DragTo(150, 80), lab_DragEnd(150, 80)
Check((Abs(Lab.view.x - was.x + 50 / was.z) < 0.001) && (Abs(Lab.view.y - was.y - 20 / was.z) < 0.001), "the right button moves the picture")

;what it draws, for a person, at a zoom where each pixel shows
Lab.view := {x: 120, y: 20, z: 3}, lab_Draw(), lab_Under(160, 60)
hBM := DllCall("SendMessage", "Ptr", ui["View"].Hwnd, "UInt", 0x173, "Ptr", 0, "Ptr", 0, "Ptr")
pView := Gdip_CreateBitmapFromHBITMAP(hBM)
Gdip_SaveBitmapToFile(pView, folder "\view.png")
Check(Gdip_GetImageWidth(pView) = Lab.vw, "the picture fills its control")
Gdip_DisposeImage(pView)
Check(InStr(ui["Under"].Text, "x 160   y 60") = 1, "the pixel under the mouse is told")

;the window's objects are freed: 200 drawings may not leave a handle each
before := DllCall("GetGuiResources", "Ptr", DllCall("GetCurrentProcess", "Ptr"), "UInt", 0)
loop 200
	lab_Draw(), lab_Under(160, 60)
after := DllCall("GetGuiResources", "Ptr", DllCall("GetCurrentProcess", "Ptr"), "UInt", 0)
Check(after - before < 20, "drawing leaves no handles behind (" before " then " after ")")

;no Roblox here, or the real one: only the first may be tried
if !GetRobloxHWND() {
	lab_Capture("key")
	Check(InStr(ui["Say"].Text, "No Roblox"), "no Roblox, no capture, and it says so")
	lab_BurstToggle("key")
	Check(!Lab.burst, "nor a burst")
}
ui["Every"].Value := 5, ui["Most"].Value := 999, lab_BurstChanged()
Check((Lab.data["options"]["every"] = 250) && (Lab.data["options"]["most"] = 200), "a burst is kept within its limits")
Lab.data["options"]["keyShot"] := IniRead("settings\nm_config.ini", "Settings", "StopHotkey", "F3")
Check((lab_KeysSet() != "") && !Lab.keys.Has(Lab.data["options"]["keyShot"]), "the macro's Stop key is refused")
Lab.data["options"]["keyShot"] := "F8"
Check((lab_KeysSet() != "") && (Lab.keys.Count = 1), "one key for both is refused")

;read back as another session would find it, then taken apart
Lab.data["options"]["keyShot"] := "F7", lab_SaveNow()
back := lab_DataLoad(folder, &problem)
Check((problem = "") && (back["shots"].Count = 2) && (back["regions"]["Craft"]["kind"] = "Text"), "all of it is in lab.json")
size := Lab.bytes, Lab.bytes := 1073741824
Check(lab_Import(shots "\nothing.png") = "", "at 1 GB it takes no more")
Lab.bytes := size
lab_RegionSelect("Craft"), lab_RegionDrop("Craft")
Check(!Lab.data["regions"].Count && !Lab.data["shots"][first]["labels"].Count, "a region goes with its labels")

;no control over another, none past the window's edge
clash := ""
ui.GetClientPos(, , &cw, &ch)
rects := []
for ctrl in ui {
	ctrl.GetPos(&x, &y, &w, &h)
	if ((x + w > cw) || (y + h > ch))
		clash .= " " (ctrl.Name || ctrl.Text) " past the edge;"
	if ((ctrl.Type = "GroupBox"))
		continue
	if (ctrl.Type = "DDL")
		h := 21
	for r in rects
		if ((x < r.x + r.w) && (r.x < x + w) && (y < r.y + r.h) && (r.y < y + h))
			clash .= " " (ctrl.Name || ctrl.Text) " over " r.name ";"
	rects.Push({x: x, y: y, w: w, h: h, name: ctrl.Name || ctrl.Text})
}
Check(clash = "", "the window's " rects.Length " controls stand apart in " cw "x" ch clash)
Report()

Check(ok, what) {
	global lines, failed
	if !ok
		failed++
	lines.Push((ok ? "PASS  " : "FAIL  ") what)
}

Report() {
	global lines, failed
	local text := "", line
	for line in lines
		text .= line "`r`n"
	text := "Screen Lab on AutoHotkey " A_AhkVersion "`r`n`r`n" text "`r`n" failed " failed`r`n"
	try FileDelete A_WorkingDir "\settings\screenlab_diag.txt"
	try FileAppend text, A_WorkingDir "\settings\screenlab_diag.txt", "UTF-8"
	for a in A_Args
		if (a = "/quiet") {
			FileAppend (failed ? "FAIL" : "PASS") "`n", "*"
			ExitApp failed ? 1 : 0
		}
	MsgBox (failed ? failed " checks failed." : "Every check passed.") "`n`nsettings\screenlab_diag.txt", "Screen Lab self-test"
	ExitApp failed ? 1 : 0
}

SelfTestError(e, *) {
	global lines
	local text := "", line
	for line in lines
		text .= line "`r`n"
	try FileDelete A_ScriptDir "\..\settings\screenlab_diag.txt"
	try FileAppend text "ERROR: " e.Message " " e.Extra " - " e.What " (" e.File ":" e.Line ")`r`n" e.Stack, A_ScriptDir "\..\settings\screenlab_diag.txt", "UTF-8"
	for a in A_Args
		if (a = "/quiet")
			FileAppend "FAIL`n", "*"
	ExitApp 1
}

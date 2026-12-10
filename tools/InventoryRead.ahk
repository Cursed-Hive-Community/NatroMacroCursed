;InventoryRead.ahk - reads the whole item menu and writes it to
;settings\inventory.tsv: name, count as drawn, amount, cap. Given an item's
;name, e.g. InventoryRead.ahk Coconut, it looks for that one only, as the
;macro does for a single count, and says what it found.
;
;Bee Swarm must be open; the macro must be stopped. It opens the item menu,
;scrolls it from top to bottom and closes it: nothing else is clicked or
;pressed. Run it by dragging this file onto submacros\AutoHotkey64.exe, or
;from a terminal: submacros\AutoHotkey64.exe tools\InventoryRead.ahk
;A count that is not read is written "?" (see extensions\inventory.ahk).
#Requires AutoHotkey v2.0
#SingleInstance Force
#Warn All, Off
#Include "%A_ScriptDir%\..\lib"
#Include "Gdip_All.ahk"
#Include "Gdip_ImageSearch.ahk"
#Include "Roblox.ahk"
#Include "nm_OpenMenu.ahk"
#Include "nm_InventorySearch.ahk"
#Include "%A_ScriptDir%\..\submacros\extensions\hotbar.ahk"
#Include "%A_ScriptDir%\..\submacros\extensions\inventory.ahk"

CoordMode "Mouse", "Screen"
CoordMode "Pixel", "Screen"
pToken := Gdip_Startup()
OnExit((*) => Gdip_Shutdown(pToken))
(bitmaps := Map()).CaseSense := 0
(shrine := Map()).CaseSense := 0
#Include "%A_ScriptDir%\..\nm_image_assets\general\bitmaps.ahk"

quiet := 0, one := ""
for a in A_Args
	if (a = "/quiet")
		quiet := 1
	else
		one := a
out := A_ScriptDir "\..\settings\inventory.tsv"
t0 := A_TickCount
if (one != "") {
	card := ext_invFind(one)
	InventoryReadEnd(IsObject(card) ? card.name ": " ((card.text = "") ? "no count" : card.text) " (" Round((A_TickCount - t0) / 1000, 1) " s)"
		: one " not found (" Round((A_TickCount - t0) / 1000, 1) " s)")
}
items := ext_invScan(&order, &views)
if !IsObject(items)
	InventoryReadEnd("The item menu could not be read whole: is Bee Swarm open, and nobody using the window?")
text := "name`tcount`tamount`tcap`r`n", unread := 0
for k in order {
	r := items[k]
	text .= r.name "`t" r.text "`t" r.n "`t" r.cap "`r`n", unread += (r.text = "?")
}
try FileDelete out
FileAppend text, out, "UTF-8"
InventoryReadEnd(order.Length " items in " views " views, " Round((A_TickCount - t0) / 1000) " s, " unread " counts not read.`n`n" out)

InventoryReadEnd(msg) {
	global quiet
	;with no console to write to, as from a scheduled task, a bare write raises a dialog
	if quiet {
		try FileAppend msg "`n", "*"
	} else
		MsgBox msg, "Inventory read"
	ExitApp
}

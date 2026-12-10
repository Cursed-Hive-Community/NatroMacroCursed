#Include "%A_LineFile%\..\nm_OCR.ahk"

; Searches the item menu for an item by reading item names with OCR (nm_OCR.ahk), so it keeps working
; when Roblox changes its font. Same parameters and return value as the old bitmap version.
nm_InventorySearch(item, direction:="down", prescroll:=0, prescrolldir:="", scrolltoend:=1, max:=70){ ;~ item: string of item; direction: down or up; prescroll: number of scrolls before direction switch; prescrolldir: direction to prescroll, set blank for same as direction; scrolltoend: set 0 to omit scrolling to top/bottom after prescrolls; max: number of scrolls in total
	nm_OpenMenu("itemmenu")

	if !(hwnd := GetRobloxHWND())
		return 0 ; no roblox
	ActivateRoblox()
	offsetY := GetYOffset(hwnd)

	; wait for the item menu to draw (replaces the old bitmaps["item"] / red vignette check)
	if !nm_InventoryWaitReady(hwnd, offsetY)
		return 0

	; search inventory
	found := 0, y := 0, seen := []
	Loop max
	{
		ActivateRoblox()
		if ((y := nm_InventoryLocate(item, hwnd, offsetY, &lines)) != "") {
			found := 1
			break ; item found
		}
		seen.Push(lines)
		GetRobloxClientPos(hwnd)

		switch A_Index
		{
			case (prescroll+1): ; scroll entire inventory on (prescroll+1)th search
			if (scrolltoend = 1)
			{
				Loop 100
				{
					SendEvent "{Click " windowX+30 " " windowY+offsetY+200 " 0}"
					SendInput "{Wheel" ((direction = "down") ? "Up" : "Down") "}"
					Sleep 50
				}
			}
			default: ; scroll once
			SendEvent "{Click " windowX+30 " " windowY+offsetY+200 " 0}"
			SendInput "{Wheel" ((A_Index <= prescroll) ? (prescrolldir ? ((prescrolldir = "Down") ? "Down" : "Up") : ((direction = "down") ? "Down" : "Up")) : ((direction = "down") ? "Down" : "Up")) "}"
			Sleep 50
		}
		Sleep 500 ; wait for scroll to finish
	}
	if !found
		nm_InventoryMissLog(item, seen)
	return (found ? [30, y+190] : 0) ; return list of coordinates for dragging
}

; Screenshot of the inventory column (306 px wide, from 150 px below the GUI offset to the bottom of the window)
nm_InventoryCapture(hwnd, offsetY) {
	GetRobloxClientPos(hwnd)
	nm_InventoryMouseAway()
	return Gdip_BitmapFromScreen(windowX "|" windowY+offsetY+150 "|306|" Max(40, windowHeight-offsetY-150))
}

; Returns the y of the item's name relative to the inventory capture (windowY+offsetY+150), or "" if not visible
nm_InventoryLocate(item, hwnd, offsetY, &lines := 0) {
	pBMScreen := nm_InventoryCapture(hwnd, offsetY)
	y := nm_OCRFindItem(pBMScreen, item, , &lines)
	Gdip_DisposeImage(pBMScreen)
	return y
}

; Waits until item names are readable in the inventory column. Returns 1 when ready, 0 on timeout.
nm_InventoryWaitReady(hwnd, offsetY, tries:=20) {
	Loop tries
	{
		pBMScreen := nm_InventoryCapture(hwnd, offsetY)
		ready := nm_OCRHasText(pBMScreen)
		Gdip_DisposeImage(pBMScreen)
		if ready
			return 1
		Sleep 100
	}
	return 0
}

; In the item menu, the item under the mouse shows its description instead of its name, so OCR can't find it
; by name. Moves the mouse just right of the item list (same height) if it's over the list.
nm_InventoryMouseAway() {
	GetRobloxClientPos()
	CoordMode "Mouse", "Screen"
	MouseGetPos &mx, &my
	if (mx >= windowX - 5) && (mx < windowX + 330) {
		MouseMove windowX + 350, my, 0
		Sleep 120
	}
}

; A search that found nothing writes what it read to settings\inventory_miss.txt: every view whose names
; changed, and the name nearest to the item. "Missing" alone cannot tell an item that was not there from
; one that OCR read wrong or the scroll skipped. The file is cut back to its last 128 KB past 256 KB.
nm_InventoryMissLog(item, seen) {
	path := nm_OCR_RootDir() "\settings\inventory_miss.txt"
	text := "", prev := "", best := "", bestD := 99, n := 0
	for lines in seen {
		names := ""
		; braces, or the else would belong to the for: AutoHotkey runs a loop's else when it never iterated
		if IsObject(lines) {
			for row in lines {
				names .= (names = "" ? "" : " | ") row.name
				for target in nm_OCR_ItemNames(item)
					if ((d := nm_OCR_MatchDistance(target, row.name)) < bestD)
						bestD := d, best := row.name
			}
		} else
			names := "(not read)"
		if (names != prev)
			text .= "  view " A_Index ": " names "`n", n++
		prev := names
	}
	head := FormatTime(, "yyyy-MM-dd HH:mm:ss") " " item " not found in " seen.Length " views (" n " different)"
		. "; nearest name: " (best = "" ? "none" : best " at " bestD ", " nm_OCR_Allowed(StrLen(nm_OCR_Norm(item))) " allowed") "`n"
	try {
		if (FileExist(path) && (FileGetSize(path) > 262144)) {
			old := FileRead(path, "UTF-8")
			FileDelete path
			FileAppend SubStr(old, -131072), path, "UTF-8"
		}
		FileAppend head text, path, "UTF-8"
	}
}

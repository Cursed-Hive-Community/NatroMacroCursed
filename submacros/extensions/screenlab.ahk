;Screen Lab - look at captures of the game, mark regions, try OCR on them
;
;Asked for on 20 December: the user looks at the game's screen themselves,
;marks the regions that matter and says what each should read, so that a
;detection is written from real captures rather than from one screenshot. Two
;templates cut from a single capture had failed on the next opening of the
;Pro Shop three days before.
;
;It runs as its own process (submacros\ScreenLab.ahk), opened from the
;Advanced tab: reading and saving a capture takes longer than the macro can
;stand still for, and captures are wanted while it plays.
;
;What it leaves in settings\screenlab, for whoever writes the detection:
;
;	captures\*.png  the whole Roblox client area, untouched, named by the time
;	lab.json        regions: name > x, y, w, h (pixels from the top left of the
;	                  client area), kind, note, winW, winH (the window it was
;	                  marked on)
;	                shots: file > w, h, offsetY (Natro's GUI offset as last
;	                  found at that size, "" when unknown), source, and labels:
;	                  region > text (what it says there), absent (1: nothing
;	                  of the kind is on screen)
;	                options: the keys and the burst
;
;A region belongs to every capture; what it reads belongs to one capture. A
;region with no label on a capture says nothing about it.
;
;The functions down to lab_Open use no window, and ScreenLabSelfTest checks
;them; it also drives the window's own handlers on a folder of its own.

;---- geometry ----

;The pixels between two points of the image, both included, kept inside w, h.
lab_RectFrom(ax, ay, bx, by, w, h) {
	local x1 := Max(0, Min(w - 1, Floor(Min(ax, bx)))), y1 := Max(0, Min(h - 1, Floor(Min(ay, by))))
	local x2 := Max(0, Min(w - 1, Floor(Max(ax, bx)))), y2 := Max(0, Min(h - 1, Floor(Max(ay, by))))
	return {x: x1, y: y1, w: x2 - x1 + 1, h: y2 - y1 + 1}
}

;The part of r inside w, h, or 0 when there is none.
lab_RectClamp(r, w, h) {
	local x1 := Max(0, r.x), y1 := Max(0, r.y), x2 := Min(w, r.x + r.w), y2 := Min(h, r.y + r.h)
	return ((x2 > x1) && (y2 > y1)) ? {x: x1, y: y1, w: x2 - x1, h: y2 - y1} : 0
}

;A view is {x, y, z}: the image point at its top left corner, and the zoom.
;Zooming keeps the image point under mx, my where it is.
lab_ViewZoom(view, mx, my, zoom) {
	zoom := Max(0.1, Min(32, zoom))
	return {x: view.x + mx / view.z - mx / zoom, y: view.y + my / view.z - my / zoom, z: zoom}
}

;The whole image, centred.
lab_ViewFit(w, h, vw, vh) {
	local z := Max(0.1, Min(32, vw / w, vh / h))
	return {x: (w - vw / z) / 2, y: (h - vh / z) / 2, z: z}
}

;---- reading ----

;Every way Natro gives an image to Windows OCR: enlarged 1 to 5 times, plain
;and inverted. An array of {scale, invert, text}, or 0 without an OCR language.
lab_Read(pBM, r) {
	local pC, reads := [], invert, scale, result, line, word, text
	if (nm_OCR_Language() = "")
		return 0
	pC := Gdip_CloneBitmapArea(pBM, r.x, r.y, r.w, r.h)
	for invert in [0, 1]
		for scale in [1, 2, 3, 4, 5] {
			text := ""
			if (result := nm_OCR_FromBitmap(pC, scale, invert))
				for line in result.Lines {
					text .= (A_Index = 1) ? "" : " / "
					for word in line.Words
						text .= ((A_Index = 1) ? "" : " ") word.Text
				}
			reads.Push({scale: scale, invert: invert, text: text})
		}
	Gdip_DisposeImage(pC)
	return reads
}

;Does a reading say what the label says? {ok, say}. Letters are compared as
;the macro compares them: lowercase, no spaces, a mistake or two allowed by
;length (nm_OCR_Allowed), the name anywhere in the text. Figures must be exact:
;a count one digit off is wrong, not close.
lab_Match(kind, label, got) {
	local want := label["text"], a, b, d, digits := RegExReplace(got, "\D")
	if label["absent"]
		return (Trim(got) = "") ? {ok: 1, say: "nothing, right"} : {ok: 0, say: "reads something"}
	if (kind = "Number")
		return ((digits != "") && (digits == RegExReplace(want, "\D"))) ? {ok: 1, say: "exact"} : {ok: 0, say: "no"}
	a := nm_OCR_Norm(want), b := nm_OCR_Norm(got)
	if (a = "")
		return (StrReplace(want, " ") = StrReplace(got, " ")) ? {ok: 1, say: "exact"} : {ok: 0, say: "no"}
	d := nm_OCR_PhraseDistance(a, b)
	if (d > nm_OCR_Allowed(StrLen(a)))
		return {ok: 0, say: "no"}
	if (RegExMatch(want, "\d") && !InStr(digits, RegExReplace(want, "\D")))
		return {ok: 0, say: "letters only"}
	return {ok: 1, say: d ? d " letter" (d = 1 ? "" : "s") " off" : "right"}
}

;The colours most found in r, as {colour: "1b772b", share: 0.62}. A button or
;a bar is flat and stands out; a photograph of the world does not. Above
;40,000 pixels only some are looked at.
lab_Colours(pBM, r, most := 4) {
	local counts := Map(), total := 0, step := Max(1, Ceil(Sqrt(r.w * r.h / 40000))), y := 0, x, c, n, out := []
	local stride, scan0, bits, best, bestN
	if Gdip_LockBits(pBM, r.x, r.y, r.w, r.h, &stride, &scan0, &bits, 1)
		return out
	while (y < r.h) {
		x := 0
		while (x < r.w) {
			c := NumGet(scan0 + y * stride + x * 4, "UInt") & 0xFFFFFF
			counts[c] := counts.Has(c) ? counts[c] + 1 : 1
			total++, x += step
		}
		y += step
	}
	Gdip_UnlockBits(pBM, &bits)
	loop Min(most, counts.Count) {
		best := 0, bestN := 0
		for c, n in counts
			if (n > bestN)
				best := c, bestN := n
		out.Push({colour: Format("{:06x}", best), share: bestN / total})
		counts.Delete(best)
	}
	return out
}

;---- the folder ----

lab_DataNew() {
	return Map("version", 1, "regions", Map(), "shots", Map()
		, "options", Map("keyShot", "F7", "keyBurst", "F8", "every", 500, "most", 20))
}

;lab.json of dir. One that cannot be read is put aside under another name,
;never written over, and said so in problem.
lab_DataLoad(dir, &problem := "") {
	local file := dir "\lab.json", data := lab_DataNew(), read, k, v, aside
	problem := ""
	if !FileExist(file)
		return data
	try {
		read := JSON.parse(FileRead(file, "UTF-8"))
		for k in ["regions", "shots", "options"]
			if !(read.Has(k) && (read[k] is Map))
				throw Error("no " k)
		for k, v in data["options"]
			if !read["options"].Has(k)
				read["options"][k] := v
		return read
	} catch as e {
		aside := "lab-unreadable-" FormatTime(, "yyyyMMdd-HHmmss") ".json"
		problem := "lab.json could not be read (" e.Message "), kept as " aside
		try FileMove file, dir "\" aside
		catch
			problem := "lab.json could not be read, nor put aside"
		return data
	}
}

;Written beside and then moved over, so a write cut short leaves the old one.
;Returns "" or what went wrong.
lab_DataSave(dir, data) {
	local tmp := dir "\lab.json.tmp", f
	try {
		f := FileOpen(tmp, "w", "UTF-8-RAW"), f.Write(JSON.stringify(data)), f.Close()
		FileMove tmp, dir "\lab.json", 1
	} catch as e
		return e.Message
	return ""
}

;A capture as a bitmap that does not hold its file: GDI+ keeps a file open as
;long as the bitmap made from it, which could then not be deleted.
lab_ShotLoad(file) {
	local pFile := Gdip_CreateBitmapFromFile(file), w, h, pBM, G
	if (!pFile || ((w := Gdip_GetImageWidth(pFile)) < 1))
		return 0
	h := Gdip_GetImageHeight(pFile), pBM := Gdip_CreateBitmap(w, h), G := Gdip_GraphicsFromImage(pBM)
	Gdip_SetInterpolationMode(G, 5), Gdip_SetPixelOffsetMode(G, 4)
	Gdip_DrawImage(G, pFile, 0, 0, w, h, 0, 0, w, h)
	Gdip_DeleteGraphics(G), Gdip_DisposeImage(pFile)
	return pBM
}

;---- the window ----

;Opens the lab on dir. State that the handlers share is in Lab:
;	data, dir, bytes   the folder, and how much its captures take
;	shot, pShot, sw, sh  the capture shown
;	view, vw, vh       see lab_ViewZoom; the size of the picture control
;	sel                the saved region being edited, "" for a new one
;	cur                the rectangle in the fields, or 0
;	drag, burst        what the mouse, and a burst, are in the middle of
lab_Open(dir, show := 1) {
	global Lab
	local problem, name, w, h, pBM, wrong
	DirCreate dir "\captures"
	Lab := {dir: dir, data: lab_DataLoad(dir, &problem), bytes: 0, shot: "", pShot: 0, sw: 0, sh: 0
		, view: {x: 0, y: 0, z: 1}, vw: 10, vh: 10, sel: "", cur: 0, drag: 0, burst: 0
		, busy: 0, stop: 0, filling: 0, keys: Map(), ui: 0}
	loop files dir "\captures\*.png" {
		Lab.bytes += A_LoopFileSize
		;a picture dropped in the folder by hand is taken in too
		if (!Lab.data["shots"].Has(A_LoopFileName) && (pBM := Gdip_CreateBitmapFromFile(A_LoopFileFullPath))) {
			w := Gdip_GetImageWidth(pBM), h := Gdip_GetImageHeight(pBM), Gdip_DisposeImage(pBM)
			if (w > 0)
				lab_ShotNote(A_LoopFileName, w, h, "found in the folder")
		}
	}
	lab_Build(show)
	lab_ShotList()
	lab_RegionList()
	wrong := lab_KeysSet()
	if (name := lab_ShotLast())
		lab_ShotShow(name)
	if ((problem != "") || (wrong != ""))
		lab_Say(problem (((problem != "") && (wrong != "")) ? "`n" : "") wrong, 1)
	else if !name
		lab_Say("Open Bee Swarm, then press Capture. Drag on the picture to mark a region.")
}

lab_Build(show) {
	global Lab
	local ui, kind, i, row
	ui := Lab.ui := Gui("+Resize +MinSize1060x800 -DPIScale", "Screen Lab")
	ui.SetFont("s8", "Tahoma")
	ui.OnEvent("Close", (*) => ExitApp())
	ui.OnEvent("Size", lab_Resized)

	ui.Add("GroupBox", "x8 y4 w420 h222", "Captures")
	ui.Add("Button", "x18 y22 w125 h24 vBtnShot", "Capture").OnEvent("Click", (*) => lab_Capture("button"))
	ui.Add("Button", "x151 y22 w125 h24 vBtnBurst", "Start burst").OnEvent("Click", (*) => lab_BurstToggle("button"))
	ui.Add("Button", "x284 y22 w134 h24", "Add a picture...").OnEvent("Click", lab_ImportAsk)
	ui.Add("Text", "x18 y56 w70", "Capture key:")
	ui.Add("Hotkey", "x88 y52 w70 h20 vKeyShot", Lab.data["options"]["keyShot"]).OnEvent("Change", lab_KeysChanged)
	ui.Add("Text", "x170 y56 w58", "Burst key:")
	ui.Add("Hotkey", "x228 y52 w70 h20 vKeyBurst", Lab.data["options"]["keyBurst"]).OnEvent("Change", lab_KeysChanged)
	ui.Add("Text", "x18 y80 w94", "Burst: one every")
	ui.Add("Edit", "x112 y76 w46 h20 Number Limit5 vEvery", Lab.data["options"]["every"]).OnEvent("LoseFocus", lab_BurstChanged)
	ui.Add("Text", "x163 y80 w60", "ms, at most")
	ui.Add("Edit", "x228 y76 w40 h20 Number Limit3 vMost", Lab.data["options"]["most"]).OnEvent("LoseFocus", lab_BurstChanged)
	ui.Add("ListView", "x18 y102 w400 h90 -Multi +LV0x10000 vShots", ["Capture", "Window", "Labels", "From"]).OnEvent("ItemSelect", lab_ShotPicked)
	ui["Shots"].ModifyCol(1, 170), ui["Shots"].ModifyCol(2, 70), ui["Shots"].ModifyCol(3, 48), ui["Shots"].ModifyCol(4, 90)
	ui.Add("Button", "x18 y196 w80 h22", "Delete").OnEvent("Click", lab_ShotDelete)
	ui.Add("Button", "x104 y196 w90 h22", "Open folder").OnEvent("Click", (*) => Run('explorer.exe "' Lab.dir '"'))
	ui.Add("Text", "x204 y200 w214 vFolder")

	ui.Add("GroupBox", "x8 y230 w420 h266", "Regions")
	ui.Add("ListView", "x18 y248 w400 h90 -Multi +LV0x10000 vRegions", ["Name", "Kind", "x", "y", "w", "h", "Here"]).OnEvent("ItemSelect", lab_RegionPicked)
	for i, row in [110, 60, 40, 40, 40, 40, 64]
		ui["Regions"].ModifyCol(i, row)
	ui.Add("Text", "x18 y348 w40", "Name:")
	ui.Add("Edit", "x60 y344 w180 h20 Limit60 vName")
	ui.Add("Text", "x252 y348 w30", "Kind:")
	ui.Add("DropDownList", "x284 y344 w134 vKind Choose1", ["Text", "Number", "Colour or bar", "Picture"])
	for i, kind in ["X", "Y", "W", "H"] {
		ui.Add("Text", "x" (18 + (i - 1) * 102) " y374 w14", StrLower(kind) ":")
		ui.Add("Edit", "x" (34 + (i - 1) * 102) " y370 w60 h20 Number Limit5 v" kind).OnEvent("Change", lab_FieldsChanged)
	}
	ui.Add("Text", "x18 y400 w40", "Note:")
	ui.Add("Edit", "x60 y396 w358 h20 Limit300 vNote")
	ui.Add("Text", "x18 y420 w400 h14 cGray", "On the capture shown, what should be read there:")
	ui.Add("Edit", "x18 y436 w290 h20 Limit300 vSays").OnEvent("Change", lab_LabelChanged)
	ui.Add("CheckBox", "x318 y438 w100 h16 vAbsent", "Nothing there").OnEvent("Click", lab_LabelChanged)
	ui.Add("Button", "x18 y464 w130 h24 vBtnSave", "Save region").OnEvent("Click", lab_RegionSave)
	ui.Add("Button", "x154 y464 w130 h24", "New region").OnEvent("Click", (*) => lab_RegionNew())
	ui.Add("Button", "x290 y464 w128 h24", "Delete region").OnEvent("Click", lab_RegionDelete)

	ui.Add("GroupBox", "x8 y500 w420 h292", "What Natro's OCR reads")
	ui.Add("Button", "x18 y518 w190 h24 vBtnRead", "Read this capture").OnEvent("Click", lab_ReadOne)
	ui.Add("Button", "x216 y518 w202 h24 vBtnAll", "Read every labelled capture").OnEvent("Click", lab_ReadAll)
	ui.Add("ListView", "x18 y548 w400 h206 -Multi +LV0x10000 vReads", ["Image", "Right?", "Text"])
	ui["Reads"].ModifyCol(1, 80), ui["Reads"].ModifyCol(2, 88), ui["Reads"].ModifyCol(3, 210)
	ui.Add("Text", "x18 y758 w400 h30 vColours", "Colours: mark a region and read it")

	;0xE is SS_BITMAP: both are drawn here, at their size in pixels
	ui.Add("Picture", "x436 y8 w600 h600 0xE vView")
	ui.Add("Picture", "x436 y620 w110 h110 0xE vLens")
	ui.Add("Text", "x556 y620 w500 h62 vUnder", "Wheel: zoom.  Right button: move.  Left button: mark a new region.`nShift and left button: mark the selected region again.  A click: select a region.")
	ui.Add("Text", "x556 y686 w500 h44 vSay")

	OnMessage(0x0200, lab_MouseMove), OnMessage(0x0201, lab_MouseDown), OnMessage(0x0202, lab_MouseUp)
	OnMessage(0x0204, lab_MouseDown), OnMessage(0x0205, lab_MouseUp), OnMessage(0x020A, lab_MouseWheel)
	ui.Show((show ? "" : "Hide ") "w" Min(1600, A_ScreenWidth - 60) " h800")
}

lab_Resized(ui, minMax, w, h) {
	global Lab
	if (minMax = -1)
		return
	Lab.vw := Max(100, w - 444), Lab.vh := Max(100, h - 134)
	ui["View"].Move(436, 8, Lab.vw, Lab.vh)
	ui["Lens"].Move(436, h - 118)
	ui["Under"].Move(556, h - 118, Max(100, w - 564))
	ui["Say"].Move(556, h - 50, Max(100, w - 564))
	if Lab.pShot
		Lab.view := lab_ViewFit(Lab.sw, Lab.sh, Lab.vw, Lab.vh)
	lab_Draw()
}

;The line under the picture. bad: something was not done.
lab_Say(text, bad := 0) {
	global Lab
	Lab.ui["Say"].Opt(bad ? "cRed" : "cDefault")
	Lab.ui["Say"].Text := text
}

;---- saving ----

;Labels are saved as they are typed, half a second after the last key.
lab_SaveSoon() {
	SetTimer(lab_SaveNow, -500)
}

lab_SaveNow(*) {
	global Lab
	local wrong
	SetTimer(lab_SaveNow, 0)
	if !IsObject(Lab)
		return
	if ((wrong := lab_DataSave(Lab.dir, Lab.data)) != "")
		lab_Say("NOT SAVED: " wrong, 1)
}

;---- captures ----

lab_ShotNote(name, w, h, source) {
	global Lab
	Lab.data["shots"][name] := Map("w", w, "h", h, "offsetY", nm_OCR_SavedOffset(w, h), "source", source, "labels", Map())
}

lab_ShotFile(name) {
	global Lab
	return Lab.dir "\captures\" name
}

lab_ShotLast() {
	global Lab
	local last := "", name
	for name in Lab.data["shots"]
		if FileExist(lab_ShotFile(name))
			last := name
	return last
}

;Saves pBM as a new capture and returns its name, or "" with a reason said.
;The captures stop at 1 GB, some 400 of a whole 1920x1080 window.
lab_ShotAdd(pBM, source) {
	global Lab
	local name := FormatTime(, "yyyyMMdd-HHmmss") "-" Format("{:03}", A_MSec), wrong
	if (Lab.bytes >= 1073741824) {
		lab_Say("The captures take 1 GB: delete some first.", 1)
		return ""
	}
	while FileExist(lab_ShotFile(name ".png"))
		name .= "b"
	name .= ".png"
	if ((wrong := Gdip_SaveBitmapToFile(pBM, lab_ShotFile(name))) || !FileExist(lab_ShotFile(name))) {
		lab_Say("The capture could not be saved (" wrong ").", 1)
		return ""
	}
	Lab.bytes += FileGetSize(lab_ShotFile(name))
	lab_ShotNote(name, Gdip_GetImageWidth(pBM), Gdip_GetImageHeight(pBM), source)
	return name
}

;The Roblox window as the macro would see it: the same call, off the screen
;itself. 0 when there is no window to take.
lab_Grab() {
	global windowX, windowY, windowWidth, windowHeight
	local hwnd := GetRobloxHWND()
	if (!hwnd || !GetRobloxClientPos(hwnd) || (windowWidth < 100) || (windowHeight < 100))
		return 0
	return Gdip_BitmapFromScreen(windowX "|" windowY "|" windowWidth "|" windowHeight)
}

;With Roblox in front, as it is while the macro plays, nothing is touched. If
;not, it is brought to the front first, or the capture would be of whatever
;covers it. Returns 0 when there is no Roblox.
lab_RobloxFront() {
	local hwnd := GetRobloxHWND()
	if !hwnd
		return 0
	if !WinActive("ahk_id " hwnd) {
		try {
			WinActivate "ahk_id " hwnd
			WinWaitActive "ahk_id " hwnd, , 1
		}
		Sleep 300
	}
	return 1
}

;A beep says it is done, as the window is usually behind the game: high for a
;capture, low for none. Nothing is drawn over the game, which would end up in
;the macro's own captures.
lab_Capture(source) {
	global Lab
	local pBM, name := ""
	if (Lab.burst || Lab.busy)
		return
	if (!lab_RobloxFront() || !(pBM := lab_Grab())) {
		lab_Say("No Roblox window to capture.", 1)
		SoundBeep 300, 120
		return
	}
	name := lab_ShotAdd(pBM, source)
	Gdip_DisposeImage(pBM)
	SoundBeep (name = "") ? 300 : 1200, 60
	if (name != "") {
		lab_SaveNow(), lab_ShotList(), lab_ShotShow(name)
		lab_Say("Captured " name)
	}
	if (source = "button")
		WinActivate "ahk_id " Lab.ui.Hwnd
}

;A burst ends at its number, on the second press, or at the first capture that
;fails. Each capture's name carries its own time: one that takes longer to save
;than the interval makes the next one late, not lost.
lab_BurstToggle(source) {
	global Lab
	if Lab.burst
		return lab_BurstEnd("Burst stopped")
	if Lab.busy
		return
	lab_BurstChanged()
	if !lab_RobloxFront() {
		lab_Say("No Roblox window to capture.", 1)
		SoundBeep 300, 120
		return
	}
	Lab.burst := {left: Lab.data["options"]["most"], taken: 0, last: "", source: source}
	Lab.ui["BtnBurst"].Text := "Stop burst"
	SoundBeep 1200, 60
	SetTimer(lab_BurstTick, Lab.data["options"]["every"])
	lab_BurstTick()
}

lab_BurstTick() {
	global Lab
	local pBM, name
	if !Lab.burst
		return
	if !(pBM := lab_Grab())
		return lab_BurstEnd("The Roblox window is gone")
	name := lab_ShotAdd(pBM, "burst")
	Gdip_DisposeImage(pBM)
	if (name = "")
		return lab_BurstEnd(Lab.ui["Say"].Text)
	if !Lab.burst
		return
	Lab.burst.taken++, Lab.burst.last := name
	if (--Lab.burst.left <= 0)
		lab_BurstEnd("Burst done")
}

lab_BurstEnd(why) {
	global Lab
	local ended := Lab.burst
	SetTimer(lab_BurstTick, 0)
	Lab.burst := 0
	Lab.ui["BtnBurst"].Text := "Start burst"
	lab_SaveNow(), lab_ShotList()
	if (ended.last != "")
		lab_ShotShow(ended.last)
	lab_Say(why ": " ended.taken " capture" (ended.taken = 1 ? "" : "s"), !ended.taken)
	SoundBeep ended.taken ? 1200 : 300, 60
	SoundBeep ended.taken ? 1200 : 300, 60
	if (ended.source = "button")
		WinActivate "ahk_id " Lab.ui.Hwnd
}

lab_BurstChanged(*) {
	global Lab
	local ui := Lab.ui, opt := Lab.data["options"], every := ui["Every"].Value, most := ui["Most"].Value
	opt["every"] := Max(250, Min(60000, (every = "") ? 500 : Integer(every)))
	opt["most"] := Max(1, Min(200, (most = "") ? 20 : Integer(most)))
	ui["Every"].Value := opt["every"], ui["Most"].Value := opt["most"]
	lab_SaveSoon()
}

lab_ImportAsk(*) {
	local file := FileSelect(1, A_WorkingDir "\settings", "Add a picture of the game", "Pictures (*.png; *.bmp; *.jpg)")
	if (file != "")
		lab_Import(file)
}

lab_Import(file) {
	local pBM := lab_ShotLoad(file), name
	if !pBM {
		lab_Say("That file is not a picture.", 1)
		return ""
	}
	SplitPath file, &name
	name := lab_ShotAdd(pBM, name)
	Gdip_DisposeImage(pBM)
	if (name != "") {
		lab_SaveNow(), lab_ShotList(), lab_ShotShow(name)
		lab_Say("Added " file)
	}
	return name
}

;To the recycle bin, with its labels gone from lab.json.
lab_ShotDelete(*) {
	global Lab
	local name := Lab.shot, size
	if ((name = "") || Lab.busy || Lab.burst)
		return
	try {
		size := FileGetSize(lab_ShotFile(name))
		FileRecycle lab_ShotFile(name)
		Lab.bytes -= size
	} catch as e
		return lab_Say(name " could not be deleted: " e.Message, 1)
	Lab.data["shots"].Delete(name)
	Gdip_DisposeImage(Lab.pShot), Lab.pShot := 0, Lab.shot := ""
	lab_SaveNow(), lab_ShotList()
	if (name := lab_ShotLast())
		lab_ShotShow(name)
	else
		lab_LabelShow(), lab_RegionList(), lab_Draw()
}

lab_ShotList() {
	global Lab
	local lv := Lab.ui["Shots"], name, shot, rows := [], i, count := 0
	for name, shot in Lab.data["shots"]
		if FileExist(lab_ShotFile(name))
			rows.Push([name, shot["w"] "x" shot["h"], shot["labels"].Count || "", shot["source"]])
	Lab.filling := 1
	lv.Opt("-Redraw"), lv.Delete()
	;the newest on top
	loop (i := rows.Length)
		lv.Add((rows[i][1] = Lab.shot) ? "Select" : "", rows[i--]*)
	lv.Opt("+Redraw")
	Lab.filling := 0
	Lab.ui["Folder"].Text := rows.Length " captures, " Round(Lab.bytes / 1048576) " MB"
}

lab_ShotPicked(lv, row, selected) {
	global Lab
	local name
	if (Lab.filling || !selected || Lab.busy)
		return
	if ((name := lv.GetText(row, 1)) != Lab.shot)
		lab_ShotShow(name)
}

;Shows a capture. The zoom is kept between two of the same size, so that a
;region can be followed through a burst.
lab_ShotShow(name) {
	global Lab
	local pBM := lab_ShotLoad(lab_ShotFile(name)), w, h, lv := Lab.ui["Shots"]
	if !pBM
		return lab_Say(name " could not be opened.", 1)
	if Lab.pShot
		Gdip_DisposeImage(Lab.pShot)
	w := Gdip_GetImageWidth(pBM), h := Gdip_GetImageHeight(pBM)
	if ((w != Lab.sw) || (h != Lab.sh))
		Lab.view := lab_ViewFit(w, h, Lab.vw, Lab.vh)
	Lab.pShot := pBM, Lab.shot := name, Lab.sw := w, Lab.sh := h
	Lab.filling := 1
	loop lv.GetCount()
		if (lv.GetText(A_Index, 1) = name)
			lv.Modify(A_Index, "Select Vis")
	Lab.filling := 0
	lab_RegionList(), lab_LabelShow(), lab_ReadsClear(), lab_Draw()
}

;---- regions ----

lab_RegionList() {
	global Lab
	local lv := Lab.ui["Regions"], name, r, label
	Lab.filling := 1
	lv.Opt("-Redraw"), lv.Delete()
	for name, r in Lab.data["regions"] {
		label := lab_LabelOf(name)
		lv.Add((name = Lab.sel) ? "Select Vis" : "", name, r["kind"], r["x"], r["y"], r["w"], r["h"]
			, !label ? "" : label["absent"] ? "(nothing)" : label["text"])
	}
	lv.Opt("+Redraw")
	Lab.filling := 0
}

;The label of a region on a capture, or 0.
lab_LabelOf(region, name := "") {
	global Lab
	local labels
	if (name = "")
		name := Lab.shot
	if !Lab.data["shots"].Has(name)
		return 0
	labels := Lab.data["shots"][name]["labels"]
	return labels.Has(region) ? labels[region] : 0
}

lab_RegionPicked(lv, row, selected) {
	global Lab
	local name
	if (Lab.filling || !selected || Lab.busy)
		return
	;the list is filled again as labels are typed, and its own selecting of the
	;row arrives here after: taken for a click, it would reset the fields
	if ((name := lv.GetText(row, 1)) != Lab.sel)
		lab_RegionSelect(name)
}

lab_RegionSelect(name) {
	global Lab
	local ui := Lab.ui, r := Lab.data["regions"][name]
	Lab.sel := name, Lab.cur := {x: r["x"], y: r["y"], w: r["w"], h: r["h"]}
	Lab.filling := 1
	ui["Name"].Value := name, ui["Note"].Value := r["note"]
	try ui["Kind"].Choose(r["kind"])
	Lab.filling := 0
	lab_FieldsShow(), lab_RegionList(), lab_LabelShow(), lab_ReadsClear(), lab_Draw()
	if ((r["winW"] != Lab.sw) || (r["winH"] != Lab.sh))
		lab_Say("This region was marked on a " r["winW"] "x" r["winH"] " window, this capture is " Lab.sw "x" Lab.sh ".", 1)
}

;Empties the fields, for a region not saved yet. r is its rectangle, if known.
lab_RegionNew(r := 0) {
	global Lab
	local ui := Lab.ui
	Lab.sel := "", Lab.cur := r
	Lab.filling := 1
	ui["Name"].Value := "", ui["Note"].Value := ""
	Lab.filling := 0
	lab_FieldsShow(), lab_RegionList(), lab_LabelShow(), lab_ReadsClear(), lab_Draw()
}

lab_FieldsShow() {
	global Lab
	local ui := Lab.ui, r := Lab.cur
	Lab.filling := 1
	ui["X"].Value := r ? r.x : "", ui["Y"].Value := r ? r.y : ""
	ui["W"].Value := r ? r.w : "", ui["H"].Value := r ? r.h : ""
	Lab.filling := 0
}

lab_FieldsChanged(*) {
	global Lab
	local ui := Lab.ui, k
	if Lab.filling
		return
	for k in ["X", "Y", "W", "H"]
		if (ui[k].Value = "")
			return
	Lab.cur := {x: Integer(ui["X"].Value), y: Integer(ui["Y"].Value), w: Integer(ui["W"].Value), h: Integer(ui["H"].Value)}
	lab_Draw()
}

;Saves the fields, under a new name too: the labels follow.
lab_RegionSave(*) {
	global Lab
	local ui := Lab.ui, regions := Lab.data["regions"], name := Trim(ui["Name"].Value), r, shot, labels, k
	if (!Lab.pShot || !Lab.cur)
		return lab_Say("Drag on a capture first, to mark the region.", 1)
	if (name = "") {
		ui["Name"].Focus()
		return lab_Say("Give the region a name.", 1)
	}
	if ((name != Lab.sel) && regions.Has(name))
		return lab_Say("There is already a region named " name ".", 1)
	if !(r := lab_RectClamp(Lab.cur, Lab.sw, Lab.sh))
		return lab_Say("That rectangle is outside the capture.", 1)
	if ((Lab.sel != "") && (name != Lab.sel)) {
		regions.Delete(Lab.sel)
		for k, shot in Lab.data["shots"]
			if (labels := shot["labels"]).Has(Lab.sel)
				labels[name] := labels[Lab.sel], labels.Delete(Lab.sel)
	}
	regions[name] := Map("x", r.x, "y", r.y, "w", r.w, "h", r.h, "kind", ui["Kind"].Text
		, "note", ui["Note"].Value, "winW", Lab.sw, "winH", Lab.sh)
	Lab.sel := name, Lab.cur := r
	lab_LabelKeep(), lab_SaveNow()
	lab_FieldsShow(), lab_RegionList(), lab_ShotList(), lab_Draw()
	lab_Say("Saved " name)
}

;Its labels go with it, so it asks.
lab_RegionDelete(*) {
	global Lab
	local name := Lab.sel, shot, n := 0, k
	if ((name = "") || Lab.busy)
		return
	for k, shot in Lab.data["shots"]
		n += shot["labels"].Has(name)
	if (n && (MsgBox("Delete " name " and what it reads on " n " capture" (n = 1 ? "" : "s") "?", "Screen Lab", 0x40124 " Owner" Lab.ui.Hwnd) != "Yes"))
		return
	lab_RegionDrop(name)
}

lab_RegionDrop(name) {
	global Lab
	local shot, k
	Lab.data["regions"].Delete(name)
	for k, shot in Lab.data["shots"]
		if shot["labels"].Has(name)
			shot["labels"].Delete(name)
	lab_SaveNow(), lab_ShotList(), lab_RegionNew()
}

;---- what a region says on the capture shown ----

lab_LabelShow() {
	global Lab
	local ui := Lab.ui, label := (Lab.sel = "") ? 0 : lab_LabelOf(Lab.sel)
	Lab.filling := 1
	ui["Says"].Value := label ? label["text"] : ""
	ui["Absent"].Value := label ? label["absent"] : 0
	ui["Says"].Enabled := !ui["Absent"].Value
	Lab.filling := 0
}

;Of a region not saved yet the label waits in the fields for Save region.
lab_LabelChanged(*) {
	global Lab
	local lv, i
	if Lab.filling
		return
	Lab.ui["Says"].Enabled := !Lab.ui["Absent"].Value
	if ((Lab.sel = "") || (Lab.shot = ""))
		return
	lab_LabelKeep(), lab_SaveSoon()
	lab_RegionList()
	lv := Lab.ui["Shots"]
	loop lv.GetCount()
		if (lv.GetText(A_Index, 1) = Lab.shot)
			lv.Modify(A_Index, "Col3", Lab.data["shots"][Lab.shot]["labels"].Count || "")
}

;Neither text nor a tick is no label at all.
lab_LabelKeep() {
	global Lab
	local ui := Lab.ui, labels := Lab.data["shots"][Lab.shot]["labels"], text := Trim(ui["Says"].Value), absent := ui["Absent"].Value
	if ((text != "") || absent)
		labels[Lab.sel] := Map("text", absent ? "" : text, "absent", absent)
	else if labels.Has(Lab.sel)
		labels.Delete(Lab.sel)
}

;---- trying OCR ----

lab_ReadsClear() {
	global Lab
	Lab.ui["Reads"].Delete()
	Lab.ui["Colours"].Text := ""
}

lab_ReadName(read) {
	return "x" read.scale (read.invert ? " inverted" : "")
}

lab_ReadOne(*) {
	global Lab
	local ui := Lab.ui, r, reads, read, label, m, c, text := ""
	if (Lab.busy || Lab.burst)
		return
	if (!Lab.pShot || !Lab.cur || !(r := lab_RectClamp(Lab.cur, Lab.sw, Lab.sh)))
		return lab_Say("Drag on a capture first, to mark the region.", 1)
	lab_ReadsClear()
	for c in lab_Colours(Lab.pShot, r)
		text .= (A_Index = 1 ? "Colours:  " : "   ") c.colour " " Round(c.share * 100) "%"
	ui["Colours"].Text := text
	if !(reads := lab_Read(Lab.pShot, r))
		return lab_Say("Windows has no OCR language: add English in its language settings.", 1)
	;the fields rather than the saved label, so a region can be tried unsaved
	label := Map("text", Trim(ui["Says"].Value), "absent", ui["Absent"].Value)
	for read in reads {
		m := ((label["text"] != "") || label["absent"]) ? lab_Match(ui["Kind"].Text, label, read.text) : {say: ""}
		ui["Reads"].Add("", lab_ReadName(read), m.say, (read.text = "") ? "(nothing)" : read.text)
	}
	lab_Say("Read " r.w "x" r.h " pixels, ten ways.")
}

;The selected region on every capture that has a label for it: a way of reading
;that is right on one capture proves nothing about the next. Right? is then how
;many were right, and Text the first one that was not.
lab_ReadAll(*) {
	global Lab
	local ui := Lab.ui, region, r, name, shot, label, todo := [], other := 0, right := [], wrong := [], done := 0, pBM, reads := 1, i, read
	if Lab.busy {
		Lab.stop := 1
		return
	}
	if Lab.burst
		return
	if (Lab.sel = "")
		return lab_Say("Select a saved region first.", 1)
	region := Lab.data["regions"][Lab.sel], r := {x: region["x"], y: region["y"], w: region["w"], h: region["h"]}
	for name, shot in Lab.data["shots"]
		if ((label := lab_LabelOf(Lab.sel, name)) && FileExist(lab_ShotFile(name))) {
			if ((shot["w"] = region["winW"]) && (shot["h"] = region["winH"]))
				todo.Push([name, label])
			else
				other++
		}
	if !todo.Length
		return lab_Say("No capture says what " Lab.sel " should read" (other ? " at this window size." : "."), 1)
	Lab.busy := 1, Lab.stop := 0, ui["BtnAll"].Text := "Stop"
	lab_ReadsClear()
	loop 10
		right.Push(0), wrong.Push("")
	try {
		for shot in todo {
			if Lab.stop
				break
			lab_Say("Reading " A_Index " of " todo.Length "...")
			Sleep -1
			if !(pBM := lab_ShotLoad(lab_ShotFile(shot[1])))
				continue
			reads := lab_Read(pBM, r)
			Gdip_DisposeImage(pBM)
			if !reads
				break
			done++
			for i, read in reads {
				if lab_Match(region["kind"], shot[2], read.text).ok
					right[i]++
				else if (wrong[i] = "")
					wrong[i] := SubStr(shot[1], 1, -4) ": " ((read.text = "") ? "(nothing)" : read.text)
			}
		}
	} finally
		Lab.busy := 0, ui["BtnAll"].Text := "Read every labelled capture"
	if !done
		return lab_Say(reads ? "None could be opened." : "Windows has no OCR language: add English in its language settings.", 1)
	loop 10
		ui["Reads"].Add("", lab_ReadName({scale: Mod(A_Index - 1, 5) + 1, invert: A_Index > 5}), right[A_Index] " of " done, wrong[A_Index])
	lab_Say((Lab.stop ? "Stopped after " : "Read ") done " capture" (done = 1 ? "" : "s")
		. (other ? ", left out " other " of another window size" : "") ".")
}

;---- drawing ----

lab_Draw() {
	global Lab
	local pC, G, v := Lab.view, x0, y0, x1, y1, name, r
	pC := Gdip_CreateBitmap(Lab.vw, Lab.vh), G := Gdip_GraphicsFromImage(pC)
	Gdip_GraphicsClear(G, 0xff2b2e33)
	if Lab.pShot {
		;only the pixels in sight, whole ones, so that each is drawn square
		x0 := Max(0, Floor(v.x)), y0 := Max(0, Floor(v.y))
		x1 := Min(Lab.sw, Ceil(v.x + Lab.vw / v.z)), y1 := Min(Lab.sh, Ceil(v.y + Lab.vh / v.z))
		if ((x1 > x0) && (y1 > y0)) {
			Gdip_SetInterpolationMode(G, (v.z >= 1) ? 5 : 3), Gdip_SetPixelOffsetMode(G, 4)
			Gdip_DrawImage(G, Lab.pShot, (x0 - v.x) * v.z, (y0 - v.y) * v.z, (x1 - x0) * v.z, (y1 - y0) * v.z, x0, y0, x1 - x0, y1 - y0)
			Gdip_SetPixelOffsetMode(G, 3)
		}
		for name, r in Lab.data["regions"]
			if (name != Lab.sel)
				lab_DrawRegion(G, {x: r["x"], y: r["y"], w: r["w"], h: r["h"]}, name, 0xff35b6ff)
		if Lab.cur
			lab_DrawRegion(G, Lab.cur, (Lab.sel = "") ? "new" : Lab.sel, 0xffffb020)
	}
	Gdip_DeleteGraphics(G)
	lab_SetPicture(Lab.ui["View"].Hwnd, pC)
	Gdip_DisposeImage(pC)
}

;The line runs just outside the region: every pixel inside stays in sight. The
;dark one around it is for a ground of the line's own colour: orange was not to
;be seen on the Pro Shop's.
lab_DrawRegion(G, r, name, colour) {
	global Lab
	local v := Lab.view, x := (r.x - v.x) * v.z, y := (r.y - v.y) * v.z, pen, ty := Floor((y >= 18) ? y - 18 : y + r.h * v.z + 3)
	pen := Gdip_CreatePen(0xff101010, 1)
	Gdip_DrawRectangle(G, pen, Floor(x) - 2, Floor(y) - 2, Ceil(r.w * v.z) + 3, Ceil(r.h * v.z) + 3)
	Gdip_DeletePen(pen), pen := Gdip_CreatePen(colour, 1)
	Gdip_DrawRectangle(G, pen, Floor(x) - 1, Floor(y) - 1, Ceil(r.w * v.z) + 1, Ceil(r.h * v.z) + 1)
	Gdip_DeletePen(pen)
	Gdip_TextToGraphics(G, name, "x" (Floor(x) + 1) " y" (ty + 1) " s12 cff101010", "Tahoma")
	Gdip_TextToGraphics(G, name, "x" Floor(x) " y" ty " s12 c" Format("{:08x}", colour), "Tahoma")
}

;A picture control given a bitmap with an alpha channel keeps a copy of its
;own, and the one given is then left to whoever made it.
lab_SetPicture(hwnd, pBM) {
	local hBM := Gdip_CreateHBITMAPFromBitmap(pBM), old
	old := DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x172, "Ptr", 0, "Ptr", hBM, "Ptr")
	if old
		DllCall("DeleteObject", "Ptr", old)
	if (DllCall("SendMessage", "Ptr", hwnd, "UInt", 0x173, "Ptr", 0, "Ptr", 0, "Ptr") != hBM)
		DllCall("DeleteObject", "Ptr", hBM)
}

;The 11 by 11 pixels around one, ten times as large, and where it is: from the
;top left, and from the middle and the bottom, which is how Natro places most
;of what it looks for.
lab_Under(ix, iy) {
	global Lab
	local pL, G, pen
	if (!Lab.pShot || (ix < 0) || (iy < 0) || (ix >= Lab.sw) || (iy >= Lab.sh))
		return
	pL := Gdip_CreateBitmap(110, 110), G := Gdip_GraphicsFromImage(pL)
	Gdip_GraphicsClear(G, 0xff2b2e33)
	Gdip_SetInterpolationMode(G, 5), Gdip_SetPixelOffsetMode(G, 4)
	Gdip_DrawImage(G, Lab.pShot, 0, 0, 110, 110, ix - 5, iy - 5, 11, 11)
	Gdip_SetPixelOffsetMode(G, 3)
	pen := Gdip_CreatePen(0xff101010, 1), Gdip_DrawRectangle(G, pen, 48, 48, 13, 13), Gdip_DeletePen(pen)
	pen := Gdip_CreatePen(0xffffffff, 1), Gdip_DrawRectangle(G, pen, 49, 49, 11, 11), Gdip_DeletePen(pen)
	Gdip_DeleteGraphics(G)
	lab_SetPicture(Lab.ui["Lens"].Hwnd, pL)
	Gdip_DisposeImage(pL)
	Lab.ui["Under"].Text := "x " ix "   y " iy "     colour " Format("{:06x}", Gdip_GetPixel(Lab.pShot, ix, iy) & 0xFFFFFF)
		. "`nfrom the middle " (ix - Lab.sw // 2) ", " (iy - Lab.sh // 2) "     from the bottom " (Lab.sh - iy)
		. "`nzoom " Round(Lab.view.z * 100) "%" (Lab.cur ? "     region " Lab.cur.w " x " Lab.cur.h : "")
}

;---- the mouse ----

;The mouse in the picture, or 0 outside it.
lab_MouseAt(&mx, &my) {
	global Lab
	local pt := Buffer(8, 0)
	DllCall("GetCursorPos", "Ptr", pt), DllCall("ScreenToClient", "Ptr", Lab.ui["View"].Hwnd, "Ptr", pt)
	mx := NumGet(pt, 0, "Int"), my := NumGet(pt, 4, "Int")
	return ((mx >= 0) && (my >= 0) && (mx < Lab.vw) && (my < Lab.vh))
}

lab_MouseDown(wParam, lParam, msg, hwnd) {
	global Lab
	local mx, my
	if (!IsObject(Lab) || !Lab.pShot || Lab.busy || (hwnd != Lab.ui.Hwnd) || !lab_MouseAt(&mx, &my))
		return
	DllCall("SetCapture", "Ptr", Lab.ui.Hwnd)
	;the focus leaves the fields, so the wheel does not turn the kind instead
	DllCall("SetFocus", "Ptr", Lab.ui.Hwnd)
	lab_DragStart((msg = 0x0204) ? "move" : (wParam & 4) ? "again" : "new", mx, my)
	return 0
}

lab_MouseMove(wParam, lParam, msg, hwnd) {
	global Lab
	local mx, my, inside
	if (!IsObject(Lab) || !Lab.pShot)
		return
	inside := lab_MouseAt(&mx, &my)
	if Lab.drag
		lab_DragTo(mx, my)
	if inside
		lab_Under(Floor(Lab.view.x + mx / Lab.view.z), Floor(Lab.view.y + my / Lab.view.z))
}

lab_MouseUp(wParam, lParam, msg, hwnd) {
	global Lab
	local mx, my
	if (!IsObject(Lab) || !Lab.drag)
		return
	DllCall("ReleaseCapture")
	lab_MouseAt(&mx, &my), lab_DragEnd(mx, my)
	return 0
}

lab_MouseWheel(wParam, lParam, msg, hwnd) {
	global Lab
	local mx, my, turns := ((wParam >> 16) & 0xFFFF)
	if (!IsObject(Lab) || !Lab.pShot || Lab.drag || !lab_MouseAt(&mx, &my))
		return
	turns := ((turns > 0x7FFF) ? turns - 0x10000 : turns) / 120
	Lab.view := lab_ViewZoom(Lab.view, mx, my, Lab.view.z * 1.25 ** turns)
	lab_Draw(), lab_Under(Floor(Lab.view.x + mx / Lab.view.z), Floor(Lab.view.y + my / Lab.view.z))
	return 0
}

;A drag: "new" marks a region, "again" marks the selected one anew, "move"
;moves the picture.
lab_DragStart(mode, mx, my) {
	global Lab
	local v := Lab.view
	if ((mode = "again") && (Lab.sel = ""))
		mode := "new"
	Lab.drag := {mode: mode, mx: mx, my: my, vx: v.x, vy: v.y, ix: v.x + mx / v.z, iy: v.y + my / v.z, moved: 0}
}

lab_DragTo(mx, my) {
	global Lab
	local d := Lab.drag, v := Lab.view
	;under 4 pixels of the screen it is a click whose hand shook
	if (!d.moved && (Abs(mx - d.mx) < 4) && (Abs(my - d.my) < 4))
		return
	if (d.mode = "move") {
		d.moved := 1, Lab.view := {x: d.vx - (mx - d.mx) / v.z, y: d.vy - (my - d.my) / v.z, z: v.z}
		return lab_Draw()
	}
	if (!d.moved && (d.mode = "new"))
		lab_RegionNew()
	d.moved := 1, Lab.cur := lab_RectFrom(d.ix, d.iy, v.x + mx / v.z, v.y + my / v.z, Lab.sw, Lab.sh)
	lab_FieldsShow(), lab_Draw()
}

lab_DragEnd(mx, my) {
	global Lab
	local d := Lab.drag, hit
	lab_DragTo(mx, my)
	Lab.drag := 0
	if (d.mode = "move")
		return
	if !d.moved {
		if ((hit := lab_RegionAt(d.ix, d.iy)) != "")
			lab_RegionSelect(hit)
		return
	}
	if (d.mode = "again")
		return lab_Say("Save region keeps the new rectangle.")
	lab_Say("Name it, say what it should read, then Save region.")
	Lab.ui["Name"].Focus()
}

;The smallest region under a point of the image, or "".
lab_RegionAt(ix, iy) {
	global Lab
	local name, r, hit := "", size := 0
	for name, r in Lab.data["regions"]
		if ((ix >= r["x"]) && (iy >= r["y"]) && (ix < r["x"] + r["w"]) && (iy < r["y"] + r["h"])
			&& ((hit = "") || (r["w"] * r["h"] < size)))
			hit := name, size := r["w"] * r["h"]
	return hit
}

;---- the keys ----

;A key of the macro's is refused: two scripts on one key, and Stop could reach
;this one instead of the macro. Read again each time, as they can be changed.
lab_KeyTaken(key) {
	local name, v
	for name, v in Map("StartHotkey", "F1", "PauseHotkey", "F2", "StopHotkey", "F3", "AutoClickerHotkey", "F4", "TimersHotkey", "F5", "DebugHotkey", "F6")
		if (key = IniRead("settings\nm_config.ini", "Settings", name, v))
			return 1
	return 0
}

lab_KeysChanged(*) {
	global Lab
	local opt := Lab.data["options"]
	opt["keyShot"] := Lab.ui["KeyShot"].Value, opt["keyBurst"] := Lab.ui["KeyBurst"].Value
	lab_KeysSet(), lab_SaveSoon()
}

lab_KeysSet() {
	global Lab
	local opt := Lab.data["options"], key, act, wrong := ""
	for key in Lab.keys
		try Hotkey key, "Off"
	Lab.keys := Map()
	for act in ["keyShot", "keyBurst"] {
		key := opt[act]
		;a modifier alone is a key half typed
		if ((key = "") || RegExMatch(key, "^[\^!+#]+$"))
			continue
		if lab_KeyTaken(key) {
			wrong := key " is one of the macro's keys: choose another."
			continue
		}
		if Lab.keys.Has(key) {
			wrong := "Both keys are " key ": choose another."
			continue
		}
		try {
			Hotkey key, (act = "keyShot") ? lab_KeyShot : lab_KeyBurst, "On"
			Lab.keys[key] := act
		} catch as e
			wrong := key " cannot be used: " e.Message
	}
	lab_Say(wrong, wrong != "")
	return wrong
}

lab_KeyShot(*) {
	lab_Capture("key")
}

lab_KeyBurst(*) {
	lab_BurstToggle("key")
}

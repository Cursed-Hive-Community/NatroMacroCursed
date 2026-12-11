;Inventory - every item the item menu lists, and how many there are
;
;Asked for on 10 December: read the whole item menu rather than look for one
;item at a time, so that goals and the Blender can know what is held, and so
;that a search that misses can say why.
;
;Measured on the user's test PC, a 1920x1080 window, on 10 December: the
;list is the column 306 px wide that starts 150 px below the GUI offset, as
;nm_InventorySearch has it. Each item is a card 80 px tall, one every 90 px:
;its icon on a pale grey (d4ddda) square 96 px wide on the left, its name in a
;band 32 px tall on the right, its description under that. The 10 px between
;two cards let the world show through, so two captures of the same place are
;never quite equal. One wheel notch moves the list 100 px.
;
;The count sits at the bottom right of the icon square, near-white inside a
;dark outline: "x58", or for an item with a cap, "500/500". It is drawn
;smaller the longer it gets, from 25 px tall down to 6 px for nine figures.
;Permanent items have none. Windows OCR, even given the figures alone black
;on white, read 39 of the 114 counts (the test PC's OCR is German), so they
;are read by shape as on the hotbar (hotbar.ahk): the white the outline
;closes off, one piece per character, each scaled to a 5 by 8 grid and
;compared with grids cut from the test PC's whole inventory, 128 cards, every
;count labelled by eye. Leaving each item's own grids out in turn, 398 of 424
;characters were read and none wrong; the rest were refused, so their count
;is not read.
;Under about 9 px the figures break apart and are refused too.

;The tops of the cards seen whole in pBM, a capture of the list column.
ext_invCards(pBM) {
	local h := Gdip_GetImageHeight(pBM), tops := [], y := 0, y0, p
	while (y < h) {
		if ext_invIsCardGrey(Gdip_GetPixel(pBM, 3, y)) {
			y0 := y
			while ((y < h) && ext_invIsCardGrey(Gdip_GetPixel(pBM, 3, y)))
				y++
			;a card cut by either edge is shorter than 80
			if ((y - y0 >= 76) && (y - y0 <= 84))
				tops.Push(y0)
		}
		y++
	}
	return tops
}

ext_invIsCardGrey(argb) {
	return (Abs(((argb >> 16) & 0xFF) - 0xD4) <= 8) && (Abs(((argb >> 8) & 0xFF) - 0xDD) <= 8) && (Abs((argb & 0xFF) - 0xDA) <= 8)
}

;The name on the card whose top is at top, as OCR reads it.
ext_invName(pBM, top) {
	local pC := Gdip_CloneBitmapArea(pBM, 96, top, Gdip_GetImageWidth(pBM) - 96, 32), r, line, w, text := ""
	r := nm_OCR_FromBitmap(pC, 2)
	Gdip_DisposeImage(pC)
	if r
		for line in r.Lines
			for w in line.Words
				text .= (text = "" ? "" : " ") w.Text
	return text
}

;The count on the card whose top is at top: {n, cap, text}. n is "" when the
;count is not read (text "?") or there is none (text ""); cap is "" for an
;item without one.
ext_invCount(pBM, top) {
	local pC := Gdip_CloneBitmapArea(pBM, 0, top + 36, 96, 44), img
	img := ext_hotbarPixels(pC)
	Gdip_DisposeImage(pC)
	return ext_invCountRead(img)
}

ext_invCountRead(img) {
	local lab := [], glyphs := ext_invGlyphs(img, &lab), text := "", ch, c, i, gaps := [], g1 := 0, g2 := 0, at := 0, m
	if !glyphs.Length
		return {n: "", cap: "", text: ""}
	for c in glyphs {
		if ((ch := ext_invGlyph(lab, img.w, c)) = "")
			return {n: "", cap: "", text: "?"}
		text .= ch
	}
	;a small "/" breaks into specks that are dropped: it is then the widest gap
	if !RegExMatch(text, "[x/]") {
		loop glyphs.Length - 1 {
			i := A_Index, m := glyphs[i + 1].x0 - glyphs[i].x1
			if (m > g1)
				g2 := g1, g1 := m, at := i
			else if (m > g2)
				g2 := m
		}
		if (at && (g1 >= 2 * Max(g2, 1)))
			text := SubStr(text, 1, at) "/" SubStr(text, at + 1)
	}
	if RegExMatch(text, "^x(\d+)$", &m)
		return {n: Integer(m[1]), cap: "", text: text}
	if RegExMatch(text, "^(\d+)/(\d+)$", &m)
		return {n: Integer(m[1]), cap: Integer(m[2]), text: text}
	return {n: "", cap: "", text: "?"}
}

;The characters of the count, left to right: [{id, x0, x1, y0, y1}], with lab
;giving each pixel's piece. img is the 96 by 44 corner of the icon square.
ext_invGlyphs(img, &lab) {
	local W := img.w, H := img.h, white := [], bg := [], stack := [], comps := [], keep := [], out := []
	local x, y, k, p, c, a := 0, id := 0, ht, left, gap
	lab := []
	loop W * H {
		p := img.px[A_Index]
		white.Push((Min((p >> 16) & 0xFF, (p >> 8) & 0xFF, p & 0xFF) >= 225) ? 1 : 0), bg.Push(0), lab.Push(0)
	}
	;white reached from the edge without crossing an outline is not text
	loop W
		stack.Push(A_Index - 1, 0, A_Index - 1, H - 1)
	loop H
		stack.Push(0, A_Index - 1, W - 1, A_Index - 1)
	while stack.Length {
		y := stack.Pop(), x := stack.Pop()
		if ((x < 0) || (y < 0) || (x >= W) || (y >= H) || !white[k := y*W + x + 1] || bg[k])
			continue
		bg[k] := 1
		stack.Push(x + 1, y, x - 1, y, x, y + 1, x, y - 1)
	}
	loop W * H {
		if (!white[A_Index] || bg[A_Index] || lab[A_Index])
			continue
		c := {id: ++id, x0: W, x1: -1, y0: H, y1: -1, n: 0}
		stack.Push(Mod(A_Index - 1, W), (A_Index - 1) // W)
		while stack.Length {
			y := stack.Pop(), x := stack.Pop()
			if ((x < 0) || (y < 0) || (x >= W) || (y >= H))
				continue
			k := y*W + x + 1
			if (!white[k] || bg[k] || lab[k])
				continue
			lab[k] := id, c.n++, c.x0 := Min(c.x0, x), c.x1 := Max(c.x1, x), c.y0 := Min(c.y0, y), c.y1 := Max(c.y1, y)
			stack.Push(x+1, y, x-1, y, x, y+1, x, y-1, x+1, y+1, x-1, y-1, x+1, y-1, x-1, y+1)
		}
		if ((c.n >= 3) && (c.y1 - c.y0 >= 3))
			comps.Push(c)
	}
	;the count is right-aligned, so its last figure is the rightmost piece; the
	;icon's own specks of white are smaller, or stand off its line
	for c in comps
		if (!a || (c.x1 > a.x1))
			a := c
	if !a
		return out
	ht := a.y1 - a.y0 + 1
	for c in comps
		if ((Min(c.y1, a.y1) - Max(c.y0, a.y0) + 1 >= 0.5 * Min(c.y1 - c.y0 + 1, ht)) && (c.y1 - c.y0 + 1 >= 0.5 * ht) && (Abs(c.y1 - a.y1) <= Max(2, 0.35 * ht)))
			keep.Push(c)
	;from the right while the characters follow on; a small "/" leaves a gap
	loop keep.Length - 1 {
		k := A_Index
		loop keep.Length - k
			if (keep[A_Index].x0 < keep[A_Index + 1].x0)
				c := keep[A_Index], keep[A_Index] := keep[A_Index + 1], keep[A_Index + 1] := c
	}
	left := keep[1].x0, gap := Max(4, ht), out.Push(keep[1])
	loop keep.Length - 1 {
		c := keep[A_Index + 1]
		if (left - c.x1 > gap)
			break
		left := Min(left, c.x0), out.InsertAt(1, c)
	}
	return out
}

;The character a piece is, or "" when it is not clearly one: its grid must be
;within 3 cells of the nearest and 3 cells clearer of any other character.
ext_invGlyph(lab, W, c) {
	static grids := [
		  ["/", "0000100010001100011000100010001100011000"]
		, ["/", "0001100010000100010001100010001000010000"]
		, ["/", "0001100011000100011001100011000100011000"]
		, ["/", "0001100011000110001111100111001110011100"]
		, ["0", "0011001011110011100111001110010101101110"]
		, ["0", "0011001111110011100111001110010101101110"]
		, ["0", "0011001111110011100111001110010111000110"]
		, ["0", "0011001111110011100111001110011100100110"]
		, ["0", "0011011111110011000110001110011111101110"]
		, ["0", "0110011011100111000110001100011101101110"]
		, ["0", "0111001111110111100111001110110111101110"]
		, ["0", "0111001111110111101111011110110111101110"]
		, ["0", "0111011011110011100111001110011100101110"]
		, ["0", "0111011111110011100111001110010111101110"]
		, ["1", "0010001100001000010000100001000011011111"]
		, ["1", "0010011100001000010000100001000010011111"]
		, ["1", "0011001110001100011000110001100011011111"]
		, ["1", "0011011110001100011000110001100111011111"]
		, ["1", "0111001110001100011000110001100011011111"]
		, ["1", "0111001110001100011000110001101111111111"]
		, ["1", "0111011110001100011000110001100011011111"]
		, ["1", "1111011110001100011000110001101111111111"]
		, ["1", "1111011110011100111001110011100111011111"]
		, ["2", "0110000011000110001100010001000110011111"]
		, ["2", "0110010010000110001000010001001110011111"]
		, ["2", "0110011111000110001100010001000110011111"]
		, ["2", "0111000010000110001100010001000110011111"]
		, ["2", "0111001010000110001100010001100110011111"]
		, ["2", "0111011011000010001100110001100110011111"]
		, ["2", "1111011110000110001100110001100110011111"]
		, ["2", "1111011111000110001100010001001111111111"]
		, ["3", "0111000010000110011000110000111001101110"]
		, ["3", "0111001011000010011000111000011000111110"]
		, ["3", "0111001011000110011000110000011101101110"]
		, ["3", "0111001111000110011000010000011001111110"]
		, ["3", "1111011011000110011000111000011000111110"]
		, ["3", "1111011111000110001000110000111111111110"]
		, ["3", "1111011111000110001000111000111111111110"]
		, ["3", "1111011111000110001100111000111111111110"]
		, ["4", "0001000110011100101011010111110001100010"]
		, ["4", "0011000110010100101011010111110001100010"]
		, ["4", "0011000110010100101011111111110001000010"]
		, ["4", "0011100111000111101110011111111111100011"]
		, ["4", "0011100111001110101111011111111111100011"]
		, ["4", "0011100111010110101110011111110001100011"]
		, ["4", "0011100111011110101111011111110001100011"]
		, ["5", "0111101000010000111000011000011101101110"]
		, ["5", "0111101100010000111000011000011001101110"]
		, ["5", "0111101110010000111000011000111101111110"]
		, ["5", "0111101110010000111000011000111111111110"]
		, ["5", "0111101110110001111000011000011001111110"]
		, ["5", "1111111000110001111000001000011000111110"]
		, ["5", "1111111000110001111100001000010001100111"]
		, ["5", "1111111111110001111000011000111001111110"]
		, ["6", "0011001000100001111011011100011101101110"]
		, ["6", "0011001110110001100011011110110111101110"]
		, ["6", "0011001110110001111011011110010100101110"]
		, ["6", "0011011000110001100011011110011101101110"]
		, ["6", "0011101111110001100011111110010111101110"]
		, ["6", "0011111001110001111011001110011100100110"]
		, ["6", "0011111001110001111011001110011100101110"]
		, ["6", "0111111111100001000011001100011111101111"]
		, ["7", "1111100011000100011000100001000110001100"]
		, ["7", "1111100011000100011000110001100011001100"]
		, ["7", "1111100011000100011000110001100111001100"]
		, ["7", "1111111111000100001000100001000110001100"]
		, ["7", "1111111111000100011000100011000110001100"]
		, ["7", "1111111111000100011000110001000110001100"]
		, ["7", "1111111111000110011000110001000010000100"]
		, ["8", "0100011000010000111011011100011100111110"]
		, ["8", "0110011011100110111001110100111101101110"]
		, ["8", "0111001011010110111001111110111101101110"]
		, ["8", "0111001011010110111010011100111101101110"]
		, ["8", "0111011001110010111011111100011100101110"]
		, ["8", "0111011011110010101001111100011101111110"]
		, ["8", "0111011011110010111001111100011100101111"]
		, ["8", "0111011011110010111011111110011100101110"]
		, ["8", "0111011011110110111011110100111001111110"]
		, ["8", "0111110001110010111111011100011101111111"]
		, ["9", "0010011011100011100100101000111111111110"]
		, ["9", "0011011011110011101101101000010101001110"]
		, ["9", "0110011110100111001101111000111111011100"]
		, ["9", "0111001111110111101101111000110111001100"]
		, ["9", "0111011011110011111100001000010000111110"]
		, ["9", "0111011011110011111100001000010001111110"]
		, ["9", "0111011111110011100101111000010111101110"]
		, ["x", "1000111001011110111000110010100101110001"]
		, ["x", "1100101011011100011000110011101101111001"]
		, ["x", "1101101011011100111001110011100101011011"]
		, ["x", "1101101011011100111001110011100101111011"]
		, ["x", "1101111010011100111001110011101101011011"]
	]
	local grid := "", gx, gy, xa, xb, ya, yb, hits, cells, x, near := Map(), j, dist, d1 := 99, d2 := 99, ch := "", k, d
	loop 8 {
		gy := A_Index - 1
		loop 5 {
			gx := A_Index - 1
			xa := Floor(c.x0 + (c.x1 + 1 - c.x0) * gx / 5), xb := Max(xa + 1, Floor(c.x0 + (c.x1 + 1 - c.x0) * (gx + 1) / 5 + 0.5))
			ya := Floor(c.y0 + (c.y1 + 1 - c.y0) * gy / 8), yb := Max(ya + 1, Floor(c.y0 + (c.y1 + 1 - c.y0) * (gy + 1) / 8 + 0.5))
			hits := 0, cells := 0
			loop xb - xa {
				x := xa + A_Index - 1
				loop yb - ya
					cells++, hits += (lab[(ya + A_Index - 1)*W + x + 1] = c.id)
			}
			grid .= (hits*2 >= cells) ? "1" : "0"
		}
	}
	for j in grids {
		dist := 0
		loop 40
			dist += (SubStr(grid, A_Index, 1) != SubStr(j[2], A_Index, 1))
		if (!near.Has(j[1]) || (dist < near[j[1]]))
			near[j[1]] := dist
	}
	for k, d in near {
		if (d < d1)
			d2 := d1, d1 := d, ch := k
		else if (d < d2)
			d2 := d
	}
	return ((d1 <= 3) && (d2 - d1 >= 3)) ? ch : ""
}

;Every whole card of a capture of the list: [{top, name, n, cap, text}].
ext_invReadView(pBM) {
	local rows := [], top, c
	for top in ext_invCards(pBM) {
		c := ext_invCount(pBM, top)
		rows.Push({top: top, name: ext_invName(pBM, top), n: c.n, cap: c.cap, text: c.text})
	}
	return rows
}

;The whole item menu, read from top to bottom: a Map from each name, as
;nm_OCR_Norm gives it, to {top, name, n, cap, text}; order lists the keys as
;the menu does. 0 when the menu could not be read whole. views is how many
;captures it took.
ext_invScan(&order := 0, &views := 0) {
	local shots := 0, items
	order := [], views := 0
	if !ext_invCapture(&shots)
		return 0
	views := shots.Length
	items := ext_invReadShots(shots, &order)
	ext_invIndex(order)
	return items
}

;The list captured from top to bottom, six notches (600 px) a step: a card
;is 80 px and the list shows about 800, so every card is whole in one of
;them. Nothing is read while the menu is open, so it stays open for a few
;seconds: the user saw many seconds between steps when each view was read
;before the next scroll (10 December, 85 to 218 s a menu on the test PC).
;
;The end is a step that leaves the cards as they were: their tops, and the
;pixels of their name bands, which unlike the rest never move (the gaps
;between cards show the world). A list that stops moving part way looks the
;same - a read on the test PC stopped after 56 of 107 items while someone
;used the window - so at the end the list is moved back one notch, and if it
;does not move then either, the read is given up. shots receives the
;bitmaps, for the caller to read and dispose of (ext_invReadShots). Returns
;1, or 0 with nothing left to dispose of.
ext_invCapture(&shots) {
	local hwnd, offsetY, pBM, key, prev := "", ended := 0, ok
	shots := []
	if !(hwnd := GetRobloxHWND())
		return 0
	ActivateRoblox()
	offsetY := GetYOffset(hwnd)
	nm_OpenMenu("itemmenu")
	if !nm_InventoryWaitReady(hwnd, offsetY) {
		nm_OpenMenu()
		return 0
	}
	ext_invScroll(hwnd, offsetY, -100)
	loop 40 {
		pBM := ext_invShot(hwnd, offsetY)
		key := ext_invViewKey(pBM)
		if (key = prev) {
			Gdip_DisposeImage(pBM)
			ended := 1
			break
		}
		shots.Push(pBM), prev := key
		ext_invScroll(hwnd, offsetY, 6)
	}
	ok := ended
	if (ended && (shots.Length > 1)) {
		ext_invScroll(hwnd, offsetY, -1)
		pBM := ext_invShot(hwnd, offsetY)
		ok := (ext_invViewKey(pBM) != prev)
		Gdip_DisposeImage(pBM)
	}
	nm_OpenMenu()
	if !ok {
		for pBM in shots
			Gdip_DisposeImage(pBM)
		shots := []
	}
	return ok
}

;Reads and disposes of the captures of ext_invCapture: a Map from each name
;to its card, order listing the names as the menu does.
ext_invReadShots(shots, &order := 0) {
	local items := Map(), pBM, r, k
	order := []
	for pBM in shots {
		for r in ext_invReadView(pBM)
			if (((k := nm_OCR_Norm(r.name)) != "") && !items.Has(k))
				items[k] := r, order.Push(k)
		Gdip_DisposeImage(pBM)
	}
	return items
}

;How many of some items the menu shows, without reading the rest: a Map
;from each item to its card as ext_invReadView gives it; an item not in the
;menu is left out. 0 when the menu could not be opened. items is a name as
;nm_InventorySearch takes it, e.g. "Coconut", or an array of them: one
;opening of the menu serves them all, as the goals want two or more counts.
;
;When every item's place is known (a whole read or an earlier look leaves
;it), the list is opened a notch above the first of them - a card is 90 px
;and a notch 100, so it lands in the top half of the view even with an item
;more before it - and read downward. What is still missing then is looked
;for from the top. Names are read a card at a time, counts only for the
;cards wanted, and the look stops as soon as nothing is missing.
ext_invFind(items) {
	local hwnd, offsetY, want := Map(), found := Map(), item, idx, first := 0, start, offset, pBM, key, prev
	if !IsObject(items)
		items := [items]
	for item in items {
		want[nm_OCR_Norm(item)] := item
		idx := ext_invIndex(, item)
		first := ((first = -1) || !idx) ? -1 : (first ? Min(first, idx) : idx)
	}
	if !(hwnd := GetRobloxHWND())
		return 0
	ActivateRoblox()
	offsetY := GetYOffset(hwnd)
	nm_OpenMenu("itemmenu")
	if !nm_InventoryWaitReady(hwnd, offsetY) {
		nm_OpenMenu()
		return 0
	}
	ext_invScroll(hwnd, offsetY, -100)
	start := (first > 0) ? Max(0, first * 90 // 100 - 1) : 0
	loop 2 {
		if start
			ext_invScroll(hwnd, offsetY, start)
		offset := start * 100, prev := ""
		loop 40 {
			pBM := ext_invShot(hwnd, offsetY)
			key := ext_invViewKey(pBM)
			if (key != prev)
				ext_invFindIn(pBM, want, found, offset)
			Gdip_DisposeImage(pBM)
			if (!want.Count || (key = prev))
				break
			prev := key, offset += 600
			ext_invScroll(hwnd, offsetY, 6)
		}
		if (!want.Count || !start)
			break
		ext_invScroll(hwnd, offsetY, -100), start := 0
	}
	nm_OpenMenu()
	return found
}

;The cards of a capture, scrolled down by offset px, whose names are among
;want (a Map from nm_OCR_Norm's key to the item): each found goes from want
;into found, its count read, and its place in the list is kept.
ext_invFindIn(pBM, want, found, offset) {
	local top, name, k, item, target, c, hit
	for top in ext_invCards(pBM) {
		if !want.Count
			return
		name := ext_invName(pBM, top), hit := ""
		for k, item in want
			for target in nm_OCR_ItemNames(item)
				if (nm_OCR_MatchDistance(target, nm_OCR_Norm(name)) <= nm_OCR_Allowed(StrLen(target)))
					hit := k
		if (hit = "")
			continue
		c := ext_invCount(pBM, top)
		found[hit] := {top: top, name: name, n: c.n, cap: c.cap, text: c.text}
		ext_invIndex(, want[hit], (offset + top - 53) // 90 + 1)
		want.Delete(hit)
	}
}

;Where each item was last seen in the list, 1 for the first card (whose top
;is 53 px down when the list is at its top). order, from a whole read, sets
;them all; item and at set one; item alone asks, 0 for not known.
ext_invIndex(order := 0, item := "", at := 0) {
	static seen := Map()
	local k
	if IsObject(order) {
		seen := Map()
		for k in order
			seen[k] := A_Index
	}
	if (item = "")
		return 0
	k := nm_OCR_Norm(item)
	if at
		seen[k] := at
	return seen.Has(k) ? seen[k] : 0
}

;The list column, 306 px wide from 150 px below the GUI offset, as
;nm_InventorySearch has it.
ext_invShot(hwnd, offsetY) {
	global windowX, windowY, windowWidth, windowHeight
	GetRobloxClientPos(hwnd)
	return Gdip_BitmapFromScreen(windowX "|" windowY+offsetY+150 "|306|" Max(40, windowHeight-offsetY-150))
}

;notches down the list, or up when negative. The pointer has to be over the
;list for the wheel to move it, and away from it afterwards, or the card
;under it shows its description where its name should be. 300 ms is left
;for the list to settle: the captures of 10 December, taken 600 ms after,
;were all exactly a multiple of 100 px down.
ext_invScroll(hwnd, offsetY, notches) {
	global windowX, windowY, windowWidth, windowHeight
	GetRobloxClientPos(hwnd)
	SendEvent "{Click " windowX+30 " " windowY+offsetY+200 " 0}"
	;50 ms a notch, as the searches have always done, moved the list exactly;
	;the run to the top only has to get there
	loop Abs(notches) {
		SendInput (notches > 0) ? "{WheelDown}" : "{WheelUp}"
		Sleep (Abs(notches) > 10) ? 20 : 50
	}
	MouseMove windowX+350, windowY+offsetY+200, 0
	Sleep 300
}

;What a capture shows, to tell when the list has stopped: each whole card's
;top, and a checksum of its name band, row by row so that none of the icon
;beside it, which can sparkle, gets in.
ext_invViewKey(pBM) {
	local key := "", top, stride := 0, scan := 0, data := 0, w := Gdip_GetImageWidth(pBM), crc
	for top in ext_invCards(pBM) {
		Gdip_LockBits(pBM, 96, top, w - 96, 32, &stride, &scan, &data, 1)
		crc := 0
		loop 32
			crc := DllCall("ntdll\RtlComputeCrc32", "UInt", crc, "Ptr", scan + (A_Index - 1) * stride, "UInt", (w - 96) * 4, "UInt")
		Gdip_UnlockBits(pBM, &data)
		key .= top ":" crc "|"
	}
	return key
}

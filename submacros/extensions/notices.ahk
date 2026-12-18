;Notices - the game's text the macro reads, after Roblox's new font
;
;Placing a planter is confirmed by the message the game shows: "already in
;the ..." when one is there, "3 Planters" when no more can go out, "standing"
;when the player is not in a field. Natro found them as pictures of those
;words, and the new font broke all three: a paper planter was placed, the
;game said so, and the macro, not seeing it, threw it again for ever.
;
;The pictures are tried first - cheap, and right if the old font ever comes
;back - then the lower right quarter is read once with Windows OCR for all
;three messages.

;Which notice is showing: "3planters", "already", "standing", or "".
ext_planterNotice() {
	global windowX, windowY, windowWidth, windowHeight
	local pBM, kind

	if (nm_imgSearch("3Planters.png", 30, "lowright")[1] = 0)
		return "3planters"
	if (nm_imgSearch("planteralready.png", 30, "lowright")[1] = 0)
		return "already"
	if (nm_imgSearch("standing.png", 30, "lowright")[1] = 0)
		return "standing"
	GetRobloxClientPos()
	if (windowWidth <= 0)
		return ""
	;the right quarter of the lower half, where the notices stack
	pBM := Gdip_BitmapFromScreen(windowX + windowWidth * 3 // 4 "|" windowY + windowHeight // 2
		. "|" windowWidth - windowWidth * 3 // 4 "|" windowHeight - windowHeight // 2)
	kind := ext_planterNoticeIn(pBM)
	Gdip_DisposeImage(pBM)
	return kind
}
;The same, read from a bitmap with OCR: white on red, so read once as it is
;and, if nothing is found, once with the colours inverted.
ext_planterNoticeIn(pBM) {
	local invert, result, lines, line, word, text, kind

	for invert in [0, 1] {
		if !(result := nm_OCR_FromBitmap(pBM, 2, invert))
			return ""
		lines := []
		for line in result.Lines {
			text := ""
			for word in line.Words
				text .= word.Text
			lines.Push(nm_OCR_Norm(text))
		}
		if ((kind := ext_planterNoticeKind(lines)) != "")
			return kind
	}
	return ""
}
;Which notice a set of OCR lines holds, each line lower case letters only.
;
;"3 Planters" loses its digit to the normalising, so "planters" is asked for
;exactly: with a letter of slack, "planteris" in "Paper Planter is already in
;the ..." would pass for it, and a placed planter would be taken for a full
;set - the macro then lowers its planter count. Asked first, as the pictures
;were. "already in the" may be two letters off, "standing" one.
ext_planterNoticeKind(lines) {
	local n

	for n in lines
		if InStr(n, "planters")
			return "3planters"
	for n in lines
		if (nm_OCR_PhraseDistance("alreadyinthe", n) <= 2)
			return "already"
	for n in lines
		if (nm_OCR_PhraseDistance("standing", n) <= 1)
			return "standing"
	return ""
}

;The Blender's window, read the same way. Natro told its states apart by
;pictures of the word "End" on the green and on the red button and of
;"Cancel"; the new font broke all three. A batch that was done went unclaimed,
;the macro went on to look for the next item in a window still showing the
;old craft, and gave up with the window open, in front of everything the macro
;looked for afterwards.
;
;Returns {button, cancel, open}: button is "done" (the green End Crafting, a
;batch to claim), "busy" (the red one, still crafting) or ""; cancel, whether
;the amount picker's Cancel is up; open, whether the window is there at all.
ext_blenderRead(pBM) {
	local invert, result, lines, line, word, text, seen, r, argb

	for invert in [0, 1] {
		if !(result := nm_OCR_FromBitmap(pBM, 2, invert))
			return {button: "", cancel: 0, open: 0}
		lines := []
		for line in result.Lines {
			text := ""
			for word in line.Words
				text .= word.Text
			r := nm_OCR_WordsRect(line.Words)
			lines.Push({text: nm_OCR_Norm(text), x: r.x, y: r.y, w: r.w, h: r.h})
		}
		seen := ext_blenderReadLines(lines)
		if seen.open
			break
	}
	if IsObject(seen.endAt) {
		;the button is told by its colour, just left of its words: the bar above
		;it is the same green, so a fixed point could land on either
		r := seen.endAt
		argb := Gdip_GetPixel(pBM, Max(0, r.x - 6), r.y + r.h // 2)
		seen.button := ext_blenderButtonColour(argb)
	}
	return seen
}
;What a set of OCR lines says about the window, each {text, x, y, w, h} with
;the text lower case letters only. "endcrafting" may be two letters off,
;"cancel" one; "blender", in the title, says the window is up.
ext_blenderReadLines(lines) {
	local seen := {button: "", cancel: 0, open: 0, endAt: 0}, n

	for n in lines {
		if (!IsObject(seen.endAt) && (nm_OCR_PhraseDistance("endcrafting", n.text) <= 2))
			seen.endAt := n, seen.open := 1
		if (nm_OCR_PhraseDistance("cancel", n.text) <= 1)
			seen.cancel := 1, seen.open := 1
		if (nm_OCR_PhraseDistance("blender", n.text) <= 1)
			seen.open := 1
	}
	return seen
}
;Green (claim) or red (busy), from one ARGB pixel; "" for anything else.
ext_blenderButtonColour(argb) {
	local r := (argb >> 16) & 0xFF, g := (argb >> 8) & 0xFF, b := argb & 0xFF

	if ((g > r + 60) && (g > b + 60))
		return "done"
	if ((r > g + 60) && (r > b + 60))
		return "busy"
	return ""
}

;The colour Natro's hive camera check looks for, from the average of a square
;low in the middle of the screen (nm_SetHiveCameraDirection). It finds the
;camera looking out of the hive: behind the character, the camera is pushed
;into the hive and sees its orange inside, and the macro then turns half
;round to face the hive. Facing the hive, that square holds the avatar and
;the floor, never orange.
;
;Brightness up to 92, where Natro has 85. On the user's install the inside
;of the hive read v 87 to 91 in 967 of 1093 misses in four weeks, at the hue
;and saturation it has when it is accepted (h 39 to 41, s 98): the right
;view, refused by its lighting. Each miss left the camera to a guess, which
;was half a turn out (the user saw it), and the next walk went the wrong
;way. A probe of the eight views round the user's hive found the orange in
;that one view and in no other (tools\HiveViewProbe.ahk, NoticeSelfTest).
ext_hiveOrange(h, s, v) {
	return (h >= 20) && (h <= 55) && (s >= 50) && (v >= 20) && (v <= 92)
}

;The amulet choice a boss leaves on screen: Keep Old on a red button, Replace
;on a green one beside it. Natro found it by a picture of the words "Keep Old",
;and the new font broke it. On one install a Stump Snail was killed on 11
;November and nothing saw it die: the macro fought on to its time limit, then
;went back to the stump every half hour for five days, twice a visit.
;
;The buttons are flat colours, as exact as the health bar's, so they are
;looked for first. That is cheap enough for the snail fight, which asks twenty
;times a second. Only a red block with a green one to its right on the same
;row is then read, for the word Replace, so no other red and green on screen
;passes for it.
;
;pBM is what nm_AmuletPrompt captures; keep and replace are set to a point
;near the top left of each button, as "x,y" in pBM.
ext_amuletPromptIn(pBM, &keep := "", &replace := "") {
	static pRed := 0, pGreen := 0
	local G, k, r, kx, ky

	if !pRed {
		pRed := Gdip_CreateBitmap(16, 4), G := Gdip_GraphicsFromImage(pRed)
		Gdip_GraphicsClear(G, 0xffc9271c), Gdip_DeleteGraphics(G)
		pGreen := Gdip_CreateBitmap(16, 4), G := Gdip_GraphicsFromImage(pGreen)
		Gdip_GraphicsClear(G, 0xff1b772b), Gdip_DeleteGraphics(G)
	}
	if (Gdip_ImageSearch(pBM, pRed, &k, , , , , 8) != 1)
		return 0
	kx := Integer(StrSplit(k, ",")[1]), ky := Integer(StrSplit(k, ",")[2])
	if (Gdip_ImageSearch(pBM, pGreen, &r, kx + 16, Max(0, ky - 10)
		, Min(Gdip_GetImageWidth(pBM), kx + 400), Min(Gdip_GetImageHeight(pBM), ky + 60), 8) != 1)
		return 0
	if !nm_OCRFindWord(pBM, "Replace")
		return 0
	keep := k, replace := r
	return 1
}
;Is the Pro Shop showing the Paper Planter? Its name heads the panel on the
;right. Natro's way, a picture of the name (proshop_paperplanter.png), is
;tried first, but the name is smoothed text that lands a fraction of a pixel
;apart from one opening to the next: on 17 December the l of Planter came out
;2 px wide instead of 3 and the rest one pixel over, the item right on screen
;(the user's word), and the trip gave up. 4 of the Red's last 8 trips, 12
;November to 17 December, ended that way. The right quarter of the top half
;is then read with OCR.
ext_proShopPaper() {
	global windowX, windowY, windowWidth, windowHeight
	local pBM, found

	if (nm_imgSearch("proshop_paperplanter.png", 30, "highright")[1] = 0)
		return 1
	GetRobloxClientPos()
	if (windowWidth <= 0)
		return 0
	pBM := Gdip_BitmapFromScreen(windowX + windowWidth * 3 // 4 "|" windowY
		. "|" windowWidth - windowWidth * 3 // 4 "|" windowHeight // 2)
	found := ext_proShopPaperIn(pBM)
	Gdip_DisposeImage(pBM)
	return found
}
;The same, from a bitmap: a line that is the name, two letters of slack, and
;a line that is its price, figures and the word Honey ("25,000 Honey"). The
;name alone is not enough: a planter in the ground is labelled "Paper Planter
;(100.0%)", and OCR read that label as "Paper Planier" and nothing more
;(amulet.png). The description speaks of planters too.
ext_proShopPaperIn(pBM) {
	local invert, result, line, word, text, name, price

	for invert in [0, 1] {
		if !(result := nm_OCR_FromBitmap(pBM, 2, invert))
			return 0
		name := 0, price := 0
		for line in result.Lines {
			text := ""
			for word in line.Words
				text .= word.Text
			if (nm_OCR_Distance("paperplanter", nm_OCR_Norm(text)) <= 2)
				name := 1
			else if (RegExMatch(text, "\d") && (nm_OCR_Distance("honey", nm_OCR_Norm(text)) <= 1))
				price := 1
		}
		if (name && price)
			return 1
	}
	return 0
}
;The Pro Shop's button, by its colour: 1b772b while it can still craft,
;c9271c once the stock is full. Natro's way, pictures of the button
;(proshop_craft.png, proshop_full.png), took its words along, and the words
;land a fraction of a pixel apart from one opening to the next, as the name
;above does: at 10:49 on 17 December 387 of the picture's 6,270 pixels were
;off, the green button in plain sight, and the trip "crafted nothing". The
;colours are flat, so a 12 px square of either is looked for in the row of
;the left arrow (ax, ay, its top left in pBM, matched exactly), out to 330 px
;past it. Returns "craft" or "full" with x, y the square's top left - 7 px
;right of the button's edge and on its top row - or "".
ext_proShopButton(pBM, ax, ay, &x := 0, &y := 0) {
	static needles := 0
	local G, kind, colour, pos, w := Gdip_GetImageWidth(pBM), h := Gdip_GetImageHeight(pBM)

	if !needles {
		needles := Map()
		for kind, colour in Map("craft", 0xff1b772b, "full", 0xffc9271c) {
			needles[kind] := Gdip_CreateBitmap(12, 12), G := Gdip_GraphicsFromImage(needles[kind])
			Gdip_GraphicsClear(G, colour), Gdip_DeleteGraphics(G)
		}
	}
	for kind in ["craft", "full"]
		if (Gdip_ImageSearch(pBM, needles[kind], &pos, ax + 30, Max(0, ay - 20), Min(w, ax + 330), Min(h, ay + 72), 8) = 1) {
			x := Integer(StrSplit(pos, ",")[1]), y := Integer(StrSplit(pos, ",")[2])
			return kind
		}
	return ""
}
;The amulet's name in that window - "King Beetle Amulet" - or "" when it
;cannot be read. It is what an answer from Discord is held to: an answer
;given for one amulet must never click another. The window's own header,
;"Claim amulet lost during disconnection?", also ends near the word, and is
;not a name.
ext_amuletNameIn(pBM) {
	local invert, result, line, word, text, n

	for invert in [0, 1] {
		if !(result := nm_OCR_FromBitmap(pBM, 2, invert))
			return ""
		for line in result.Lines {
			text := ""
			for word in line.Words
				text .= ((text = "") ? "" : " ") word.Text
			n := nm_OCR_Norm(text)
			if ((StrLen(n) > 6) && (SubStr(n, -6) = "amulet") && !InStr(n, "claim"))
				return Trim(RegExReplace(text, "[^\w ]"))
		}
	}
	return ""
}

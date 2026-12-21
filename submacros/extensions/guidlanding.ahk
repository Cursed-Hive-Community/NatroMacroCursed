;Guid landing - where a guiding star fell, read from the game's notice
;
;When a guiding star fires, the game shows "Guiding Star on the Bamboo Field"
;among the notices in the lower right, with an orange star at each end. It
;stays whole for about four seconds, then fades in three. The fleet needs the
;field: a guid whose star fell on a field the main farms stays in the main for
;the star's ten minutes, any other goes back to charge.
;
;Natro found the notice as pictures of its words, from 2023. On 20 December, on
;a guid's own PC at 2560x1440, the star fired eight times and the macro saw
;none: the words are about 7% larger than the pictures and drawn a little
;differently. At Natro's tolerance of 50, the small star leaves 20 of its 196
;pixels out and the words over a thousand, at every scale tried.
;
;So the notice is read with Windows OCR, which cares about neither the size nor
;the font. Reading a quarter of the screen every second would cost too much,
;so the star at the start of the line is found first by its colour, orange on
;the notice's blue, and only the strip of that line is read.

;The field the notice names, as nm_guidingStarDetect calls it ("Bamboo",
;"BlueFlower"...), or "".
ext_guidLanding() {
	global windowX, windowY, windowWidth, windowHeight
	local pBM, field

	if (windowWidth <= 0)
		return ""
	;the right quarter of the lower half, where the notices stack - the same
	;place as the planter notices (ext_planterNotice)
	pBM := Gdip_BitmapFromScreen(windowX + windowWidth * 3 // 4 "|" windowY + windowHeight // 2
		. "|" windowWidth - windowWidth * 3 // 4 "|" windowHeight - windowHeight // 2)
	field := ext_guidLandingIn(pBM)
	Gdip_DisposeImage(pBM)
	return field
}
;The same, from a bitmap of that quarter. A line is about a fortieth of the
;window high: 18 pixels at 1440, the quarter being half of it.
;
;The star is FFAC33 on 2257A8 while the notice is whole, but it fades from the
;third second: on 20 December, a second apart, the star read 255 172 51, 252
;170 53, 243 167 57, 229 160 64, 201 155 75. Looked for at 40 around F0A537
;it is found in the first four - at 12 around its own colour, in two, which a
;loop of a second or more can miss. Gold tokens pass at 40 as well, so the
;search starts from the bottom, where the notices stack, and every row is
;looked at once. At most three lines are read.
ext_guidLandingIn(pBM) {
	static pStar := 0
	local w, h, line, list := "", tried := [], rows := Map(), y0, x, y, t, p, pStrip, result, lines, l, word, text, field

	if !pStar
		pStar := Gdip_CreateBitmap(1, 1), Gdip_SetPixel(pStar, 0, 0, 0xFFF0A537)
	Gdip_GetImageDimensions(pBM, &w, &h)
	line := Max(10, h // 20)
	if (Gdip_ImageSearch(pBM, pStar, &list, 0, 0, w, h, 40, , 2, 2000) <= 0)
		return ""
	Loop Parse list, "`n" {
		p := StrSplit(A_LoopField, ",")
		if (p.Length < 2)
			continue
		x := Integer(p[1]), y := Integer(p[2])
		if rows.Has(y)
			continue
		rows[y] := 1
		for t in tried
			if (Abs(t - y) < line)
				continue 2
		if !ext_guidLandingOnBar(pBM, x, y)
			continue
		tried.Push(y)
		y0 := Max(0, y - line)
		pStrip := Gdip_CloneBitmapArea(pBM, Max(0, x - line), y0, w - Max(0, x - line), Min(h, y + line) - y0)
		result := nm_OCR_FromBitmap(pStrip, 2)
		Gdip_DisposeImage(pStrip)
		if !result
			return ""
		lines := []
		for l in result.Lines {
			text := ""
			for word in l.Words
				text .= word.Text
			lines.Push(nm_OCR_Norm(text))
		}
		if ((field := ext_guidLandingField(lines)) != "")
			return field
		if (tried.Length >= 3)
			break
	}
	return ""
}
;Is the orange at x, y the star of a notice: the notice's blue on the same
;row, within 8 pixels to its left - 2 at 1440, the star's own edge. Blue by
;its hue, as it fades too: 34 87 168 whole, 60 80 150 three seconds on. An
;orange in the world - a token, a flower - seldom has such a blue beside it,
;and one that has is only read for nothing.
ext_guidLandingOnBar(pBM, x, y) {
	local i, c, r, g, b

	loop 8 {
		if ((i := x - A_Index) < 0)
			break
		c := Gdip_GetPixel(pBM, i, y), r := (c >> 16) & 0xFF, g := (c >> 8) & 0xFF, b := c & 0xFF
		if ((b - r > 70) && (b - g > 30))
			return 1
	}
	return 0
}
;The field named by a set of OCR lines, each lower case letters only, or "".
;A line is looked at only if "guidingstaronthe" is in it within two letters -
;OCR read "Guidin Star" once in three. The field must then be there with it
;within two letters, and nearer than any other field: "pinetree" and
;"pineapple" share four letters. Another passive's notice, "Scorching Star on
;the ...", is four letters off. The same field on two lines is one field.
ext_guidLandingField(lines) {
	static fields := ["PineTree", "Stump", "Bamboo", "BlueFlower", "MountainTop", "Cactus", "Coconut", "Pineapple"
		, "Spider", "Pumpkin", "Dandelion", "Sunflower", "Clover", "Pepper", "Rose", "Strawberry", "Mushroom"]
	local n, f, d, near := Map(), best := "", d1 := 99, d2 := 99

	for n in lines {
		if (nm_OCR_PhraseDistance("guidingstaronthe", n) > 2)
			continue
		for f in fields {
			d := nm_OCR_PhraseDistance("guidingstaronthe" StrLower(f), n)
			near[f] := near.Has(f) ? Min(near[f], d) : d
		}
	}
	for f, d in near
		if (d < d1)
			d2 := d1, d1 := d, best := f
		else if (d < d2)
			d2 := d
	return ((d1 <= 2) && (d2 > d1)) ? best : ""
}

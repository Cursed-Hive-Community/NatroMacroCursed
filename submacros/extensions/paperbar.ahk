;Paper planter - how far grown its label says it is
;
;The shared nm_PlanterDetection is left exactly as it was, because it works for
;every planter sitting on the ground. The coconut paper planter hangs overhead
;in shade, so it gets its own reading: the same idea - measure the light part
;of the bar against the whole - with its own swatches, its own tolerance for
;the shading, and a four pixel needle rather than eight, since the planter's
;own label cuts across the middle of the bar.
;
;Kept apart from natro_macro.ahk so it reads a bitmap rather than the screen,
;and NoticeSelfTest can hold it to the captures in tools\paperbar-shots.

;How far grown the label in pBM says the planter is, as a fraction; 1 for a
;finished planter, 0 when no label is seen. w and h are the window's size.
ext_paperBarRead(pBM, w, h) {
	static pBMLight := 0, pBMDark := 0, pBMFull := 0
	local pG, PStart, PLightEnd, PDarkEnd, x, y, cx2, dx2, p := 0
	if !pBMLight {
		pBMLight := Gdip_CreateBitmap(1, 4)
		pG := Gdip_GraphicsFromImage(pBMLight), Gdip_GraphicsClear(pG, 0xff86d570), Gdip_DeleteGraphics(pG)
		pBMDark := Gdip_CreateBitmap(1, 4)
		pG := Gdip_GraphicsFromImage(pBMDark), Gdip_GraphicsClear(pG, 0xff567848), Gdip_DeleteGraphics(pG)
		pBMFull := Gdip_CreateBitmap(1, 4)
		pG := Gdip_GraphicsFromImage(pBMFull), Gdip_GraphicsClear(pG, 0xff1fe744), Gdip_DeleteGraphics(pG)
	}
	;Only the top half is searched. The label hangs above the planter, while the
	;hotbar and its icons sit along the bottom - and one of those icons is close
	;enough to the finished green to be mistaken for it.
	;20 covers the shading measured on this planter, and is nowhere near the 86
	;that separates the filled part of the bar from the empty one
	if (Gdip_ImageSearch(pBM, pBMLight, &PStart, 0, 0, w, h//2, 20, , 5) = 1) {
		x := SubStr(PStart, 1, InStr(PStart, ",")-1), y := SubStr(PStart, InStr(PStart, ",")+1)
		;and the ends are looked for within the label's own width of the start, so
		;scenery further along the same rows cannot stretch the bar
		if ((Gdip_ImageSearch(pBM, pBMLight, &PLightEnd, x, y, x+400, y+4, 20, , 8) = 1)
			&& (Gdip_ImageSearch(pBM, pBMDark, &PDarkEnd, x, y, x+400, y+4, 20, , 8) = 1)) {
			cx2 := SubStr(PLightEnd, 1, InStr(PLightEnd, ",")-1)+1
			dx2 := SubStr(PDarkEnd, 1, InStr(PDarkEnd, ",")-1)+1
			if (dx2 > x)
				p := (cx2-x)/(dx2-x)
		}
	}
	;A finished planter is not a two tone bar at all: the whole label turns a
	;vivid green, 1fe744, which is a hundred away from the growing colours in
	;red alone. There is no remainder left to measure against, so it is
	;recognised for what it is rather than divided - but only when no two tone
	;bar is in sight. That green is not the label's alone: a Bloom's level bar
	;at the top of the screen and a Windy Bee's health bar are the same colour,
	;and looked for first they made 13 reads of 8 and 9 December a finished
	;planter that was 39 to 93% grown (the Discord captures of those reads).
	if (!p && (Gdip_ImageSearch(pBM, pBMFull, &PStart, 0, 0, w, h//2, 20, , 5) = 1))
		p := 1
	return p
}

;Has the character drifted off the spot where its bees reach the planter?
;
;Asked for on 10 December: the character, jumping under the planter for an
;hour or two, sometimes slides into the corner or off the low wall, still
;sees the planter, and no longer sips. Nothing said so: on the Red install
;that morning it sipped for nothing from 9:36 to past 10:48. Its pace gives
;it away. Between two reads five minutes apart, a sipped planter grew at a
;pace worth 1.4 to 2.4 hours a planter (486 such gaps, 7 to 10 December);
;drifted, 2.9 to 4.4 hours, or not at all.
;
;So a gap slower than 1.4 times the usual pace is slow, and two slow gaps in
;a row (ten minutes) say the character has drifted. The usual pace is the
;median of the last twelve gaps that were not slow, or 2 hours, the sipped
;grow time of 9 and 10 December, until there are three. Over that log it
;fires on the three drifts of 10 December and once besides, on 9 December
;at 17:54, where two reads in a row were wrong (0.62 then 0.78 five minutes
;later): a walk back to the planter for nothing, about 70 s.
;
;state is {last: 0, slow: 0, hist: []}, kept by the caller, last and slow
;cleared when a new stretch of sipping starts. t is in seconds, p the bar.
;Returns the pace of the last gap, in hours a planter, when it is the second
;slow one in a row, else 0. A planter at 99% or more is left out: it is
;about to be harvested, and a finished read says nothing about pace.
ext_sipDrift(state, t, p) {
	local grow
	if ((p <= 0) || (p >= 0.99)) {
		state.last := 0
		return 0
	}
	if (IsObject(state.last) && (t - state.last[1] >= 200) && (t - state.last[1] <= 700)) {
		grow := (p > state.last[2]) ? (t - state.last[1]) / 3600 / (p - state.last[2]) : 99
		if (grow > 1.4 * ext_sipDriftUsual(state.hist)) {
			if (++state.slow >= 2) {
				state.slow := 0, state.last := 0
				return grow
			}
		} else {
			state.slow := 0, state.hist.Push(grow)
			if (state.hist.Length > 12)
				state.hist.RemoveAt(1)
		}
	}
	state.last := [t, p]
	return 0
}

ext_sipDriftUsual(hist) {
	local s := [], v, i, n, tmp
	if (hist.Length < 3)
		return 2
	for v in hist
		s.Push(v)
	loop s.Length - 1 {
		i := A_Index
		loop s.Length - i
			if (s[A_Index] > s[A_Index + 1])
				tmp := s[A_Index], s[A_Index] := s[A_Index + 1], s[A_Index + 1] := tmp
	}
	n := s.Length
	return Mod(n, 2) ? s[(n + 1) // 2] : (s[n // 2] + s[n // 2 + 1]) / 2
}

;Pollen coming in: the same drift, seen within a minute rather than ten.
;
;The user's rule, 10 December: while the character sips, its bees gather in
;the field above, so pollen comes in, and only then. The top bar says so:
;"(+18,545/sec)" after the pollen. Of 52 captures from the user's installs,
;7 to 10 December, 30 showed 14,881 to 83,615 a second, two 1,404 and 2,431,
;five 39 to 145 and 15 none; the character that had drifted into the corner
;on the 10th showed +43 at 9:36 and nothing at 9:41 and 9:46. The pollen
;itself says nothing: the hive converts it as it comes, and
;"0/40,359,375 (+39,961/sec)" is a character sipping.
;
;What the pollen box says is coming in, a second. pBM is the box cut from the
;top bar, 245 by 44 from 55 px right of the window's middle and 4 px above
;offsetY. 0 when the box shows no rate, "" when the box is not seen (dimmed
;behind a window) or the OCR could not run.
;
;Windows OCR reads the rate and never the pollen before it, all 37 rates of
;those captures exactly once the box's edges are cut away, so a box with no
;rate reads as nothing: the grey field tells that apart from no box at all.
;Inverted it read fewer, turned black on white nearly none (scale 3 here,
;2 and 4 tried on the others).
ext_pollenRate(pBM) {
	local pF, r, line, text := ""
	if !ext_pollenBox(pBM)
		return ""
	pF := Gdip_CloneBitmapArea(pBM, 3, 6, 222, 30)
	r := nm_OCR_FromBitmap(pF, 3)
	Gdip_DisposeImage(pF)
	if !r
		return ""
	for line in r.Lines
		text .= line.Text " "
	return ext_pollenParse(text)
}

;The number before "/sec", whatever the OCR language made of its comma; the
;pollen's own "/" is followed by a digit. "(" is often read "1", ")" "J".
ext_pollenParse(text) {
	local m
	return RegExMatch(text, "(\d[\d.,']*)\s*/\s*[sS5]", &m) ? Integer(RegExReplace(m[1], "\D")) : 0
}

;Is the box's grey field there? Half or more of it in the 52 captures, text
;and fill aside, and none in the one behind the dimmed screen of a window.
ext_pollenBox(pBM) {
	local x, y, c, r, g, b, n := 0, grey := 0
	loop 14 {
		y := 6 + 2 * A_Index
		loop 107 {
			x := 6 + 2 * A_Index, n++
			c := Gdip_GetPixel(pBM, x, y)
			r := (c >> 16) & 0xFF, g := (c >> 8) & 0xFF, b := c & 0xFF
			if ((Min(r, g, b) >= 75) && (Max(r, g, b) <= 135) && (Max(r, g, b) - Min(r, g, b) <= 30))
				grey++
		}
	}
	return grey >= 0.4 * n
}

;Has no pollen come in for a minute? state is {good: 0, reads: 0, ever: 0},
;kept by the caller, good set to the start and reads cleared when a
;new stretch of sipping starts. t is in seconds, rate what ext_pollenRate
;gave, full whether the bag is 95% full or more. Returns the seconds since
;pollen last came in, once that is a minute over at least six reads, else 0.
;
;Any rate at all is pollen coming in. A floor was tried, a thousand a second,
;and dropped on the user's word: an account with fewer or weaker bees may
;never reach it. So a character drifted where a little still comes in (+43
;at 9:36) is seen once that stops, as it had five minutes later. A minute
;covers the seconds Space is let go for a read or an errand, and a walk back
;costs about 70 s. A full bag
;cannot take pollen, so it says nothing either way. Until a rate has once
;been read in this session the reader has not shown it works on this screen,
;and its silence is not taken for a drift: the pace (ext_sipDrift) still is.
ext_sipPollen(state, t, rate, full := 0) {
	local gone
	if (rate = "")
		return 0
	if (rate || full) {
		if rate
			state.ever := 1
		state.good := t, state.reads := 0
		return 0
	}
	state.reads++
	if (!state.ever || (state.reads < 6) || (t - state.good < 60))
		return 0
	gone := t - state.good, state.good := t, state.reads := 0
	return gone
}

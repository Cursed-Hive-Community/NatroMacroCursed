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

;The rule of ba_coconutPaperEarly (natro_macro.ahk), apart so NoticeSelfTest
;can hold it to its cases. state is {at, cycle, prev}. "try" makes the planter
;due now, at most once in 20 minutes; "no" gives back the time a try of the
;same cycle replaced, and holds the next try off for 20 minutes. Returns the
;new due time, or 0 to leave it.
ext_paperEarly(state, op, cycle, due, now) {
	local back
	if (op = "try") {
		if (now - state.at < 1200)
			return 0
		state.at := now, state.cycle := cycle, state.prev := due
		return now
	}
	if (op != "no")
		return 0
	back := (state.prev && (state.cycle = cycle)) ? state.prev : 0
	state.at := now, state.prev := 0
	return back
}

;A part grown read, kept or not (ba_coconutPaperTrust): a planter never goes
;back, so one more than 5 points below the highest read of the cycle is some
;other bar, and 0 is returned for it. state is {cycle, best}; the highest
;starts again with each cycle, and with each start of the macro, which is
;what lets a planter put in by another install be read at all. A finished
;read is passed through and not kept: it is the one most often something
;else's.
ext_paperTrust(state, p, cycle) {
	if (state.cycle != cycle)
		state.cycle := cycle, state.best := 0
	if ((p <= 0) || (p >= 1))
		return p
	if (p < state.best - 0.05)
		return 0
	state.best := Max(state.best, p)
	return p
}

;When ba_coconutPaperRestock goes to the Pro Shop: every so many planters
;placed, the user's setting, and at once after a throw that failed, the stock
;being the likeliest reason. Never twice within 30 minutes, so a trip that
;keeps failing, or a throw that fails for another reason, costs about 40 s
;each half hour rather than the macro's whole time.
ext_paperRestockDue(placed, every, failed, last, now) {
	if (now - last < 1800)
		return 0
	return (failed || (placed >= every))
}

;Seconds a planter p grown has been in the ground, when since (this install's
;count) cannot be right: more than twice the grow time it should take and still
;not grown. That grow time is the last one predicted, or 3 hours, the slowest
;seen (13 December, sipping off). Returns 0 when since stands.
ext_paperAnchor(p, since, pred) {
	local ref := (IsNumber(pred) && (pred > 0)) ? pred : 3
	if ((p <= 0) || (p >= 1) || (since <= 2 * ref * 3600))
		return 0
	return Round(p * ref * 3600)
}

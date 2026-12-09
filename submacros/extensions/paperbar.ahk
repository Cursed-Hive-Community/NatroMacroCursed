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

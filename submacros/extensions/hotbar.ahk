;Hotbar - which slot holds an item, and how many of it there are
;
;Asked for on 9 December: the coconut count read off the hotbar, so that the
;token link trip after a paper planter harvest can end as soon as its coconuts
;arrive. The user's rules: an item is found by its picture rather than by a
;slot setting, and the pictures in nm_image_assets\items are meant to serve
;the inventory too, later (an icon there is about 75 px, against 50 here).
;
;An item is found by correlating its picture with each slot, colour channel by
;colour channel, over the picture's own pixels only: that holds whether the
;slot is drawn bright or greyed, and whatever is behind it.
;
;Windows OCR read 2 of 48 of these counts, so the figures are read here by
;shape: white text inside a dark outline, each figure cut out, scaled to a 5 by
;8 grid and compared with the grids cut from 600 of the user's screenshots
;(Discord, 6 to 9 December), every count labelled by eye or by its run. A
;figure lands on different pixels by where it stands in the count, so a grid
;set cut from counts 0 to 59 alone missed the first 6 of 66 by 3 cells and the
;trip of 9 December gave up on coconuts that had come. A figure more than 3
;cells from its best grid, or less than 3 cells clearer of the next figure, is
;not taken: the count is then not read, rather than misread. Holding back every
;screenshot of the count being read, 2839 of 2891 counts read and none wrong;
;at 2 cells instead of 3, the 9 December counts lost 32 of 822.
;
;Measured on a 1920x1080 window: the hotbar lies in the 100 px from 120 px
;above the bottom, centred, its seven slots 75 px apart. Other sizes are
;untested.

;The hotbar strip, 560 by 100, as a bitmap for the caller to dispose of.
ext_hotbarShot() {
	global windowX, windowY, windowWidth, windowHeight
	GetRobloxClientPos()
	return Gdip_BitmapFromScreen(windowX+windowWidth//2-280 "|" windowY+windowHeight-120 "|560|100")
}

;How many of item the hotbar shows, or "" when it is not there or not read.
;slot says where it was found, 0 for nowhere.
ext_hotbarItemCount(item, &slot := 0) {
	local pBM := ext_hotbarShot(), n := ""
	slot := ext_hotbarFind(pBM, item)
	if slot
		n := ext_hotbarCount(pBM, slot)
	Gdip_DisposeImage(pBM)
	return n
}

;The slot of the strip holding item, 1 to 7, or 0. score is the best match, 1
;being the picture itself. The bar is 0.85: on the user's screenshots the
;coconut's slot scored 0.999 at the median, and no other slot above 0.71.
ext_hotbarFind(pBM, item, &score := 0) {
	local ref := ext_hotbarIcon(item), img, best := 0, top := -2, s, dx, dy, slot
	score := 0
	if !IsObject(ref)
		return 0
	img := ext_hotbarPixels(pBM)
	loop 7 {
		slot := A_Index
		for dx in [-1, 0, 1]
			for dy in [-1, 0, 1]
				if ((s := ext_hotbarMatch(img, ref, 30 + 75*(slot-1) + dx, 28 + dy)) > top)
					top := s, best := slot
	}
	score := top
	return (top >= 0.85) ? best : 0
}

;The mean, over red, green and blue, of the correlation between the picture
;and the strip with the picture's corner at ox, oy.
ext_hotbarMatch(img, ref, ox, oy) {
	local total := 0, ch, shift, v, sumV, sumVV, cross, varV, n := ref.kx.Length
	loop 3 {
		ch := A_Index, shift := 24 - 8*ch, sumV := 0, sumVV := 0, cross := 0
		loop n {
			v := (img.px[(oy + ref.ky[A_Index]) * img.w + ox + ref.kx[A_Index] + 1] >> shift) & 0xFF
			sumV += v, sumVV += v*v, cross += v * ref.dev[ch][A_Index]
		}
		varV := sumVV - sumV*sumV/n
		if ((varV > 0) && (ref.norm[ch] > 0))
			total += cross / (Sqrt(varV) * ref.norm[ch])
	}
	return total / 3
}

;An item's picture, read once: where its own pixels are - coloured, unlike the
;white of a slot - and, per channel, how far each is from the mean.
ext_hotbarIcon(item) {
	static cache := Map()
	local path, pBM, img, kx := [], ky := [], vals := [[], [], []], dev := [[], [], []], nrm := []
	local x, y, p, r, g, b, hi, lo, ch, mean, sq, v
	if cache.Has(item)
		return cache[item]
	path := A_LineFile "\..\..\..\nm_image_assets\items\" item ".png"
	if !FileExist(path)
		return cache[item] := 0
	pBM := Gdip_CreateBitmapFromFile(path)
	img := ext_hotbarPixels(pBM)
	Gdip_DisposeImage(pBM)
	loop img.h {
		y := A_Index - 1
		loop img.w {
			x := A_Index - 1, p := img.px[y*img.w + x + 1]
			r := (p >> 16) & 0xFF, g := (p >> 8) & 0xFF, b := p & 0xFF
			hi := Max(r, g, b), lo := Min(r, g, b)
			if ((hi - lo > 40) && (hi < 230))
				kx.Push(x), ky.Push(y), vals[1].Push(r), vals[2].Push(g), vals[3].Push(b)
		}
	}
	if (kx.Length < 50)
		return cache[item] := 0
	loop 3 {
		ch := A_Index, mean := 0, sq := 0
		for v in vals[ch]
			mean += v
		mean /= vals[ch].Length
		for v in vals[ch]
			dev[ch].Push(v - mean), sq += (v - mean)**2
		nrm.Push(Sqrt(sq))
	}
	return cache[item] := {kx: kx, ky: ky, dev: dev, norm: nrm}
}

;The count printed on a slot of the strip, or "" when it cannot be read.
ext_hotbarCount(pBM, slot) {
	static grids := [
		  ["0", "0011001111110011100111001110010111100110"]
		, ["0", "0111001111110011100111001110010111101110"]
		, ["0", "0111011110110011100111001110011111001110"]
		, ["0", "0111011111110111101111011110111111101110"]
		, ["1", "0111001110000100001000010000101111111111"]
		, ["1", "0111001110001100011000110001101111111111"]
		, ["1", "0111101111001110011100111001111111111111"]
		, ["1", "1111011110001100011000110001101111111111"]
		, ["2", "0111001111000110001100010001101111111111"]
		, ["2", "0111001111000110001100011001101111111111"]
		, ["2", "1111011111000110001100010001001111011110"]
		, ["2", "1111011111000110001100010001001111111111"]
		, ["2", "1111011111000110001100010001101111011110"]
		, ["2", "1111011111000110001100110001001111111111"]
		, ["2", "1111111111000110001100111001101111111111"]
		, ["3", "0111001111000110001100111000111111111111"]
		, ["3", "0111101111000110001100011000111111111111"]
		, ["3", "1111011111000110011000110000111111111110"]
		, ["3", "1111011111000110011000111000111111111110"]
		, ["3", "1111011111000110011100111000111111111110"]
		, ["4", "0001100111011110111111011111111111100011"]
		, ["4", "0011000110011101111011111111110011000110"]
		, ["4", "0011100111011110101111111111110001100011"]
		, ["4", "0011100111011111101111111111110001100010"]
		, ["5", "0111101110010000111000011000111111111110"]
		, ["5", "0111101110011001111000011000111111111110"]
		, ["5", "0111101111010000111100001000011111111110"]
		, ["5", "0111101111011000111000011000111111111110"]
		, ["5", "0111101111011000111100011000111111111110"]
		, ["6", "0011101111110001101011111110010111100110"]
		, ["6", "0011101111110001101011111110010111101110"]
		, ["6", "0011101111110001101011111110110111101111"]
		, ["6", "0111101111110001101011111110110111101111"]
		, ["7", "1111111111000100011000100011000110001100"]
		, ["7", "1111111111000100011000110001100011000110"]
		, ["7", "1111111111000110001000110001000110001100"]
		, ["7", "1111111111000110001000110001100110001100"]
		, ["7", "1111111111001100011000110001100110001100"]
		, ["8", "0101110001110011111101111100011000111001"]
		, ["8", "0111001111010110111101111110111111101111"]
		, ["8", "0111001111011110111101111110010111101111"]
		, ["8", "0111001111110110111111111110111111101110"]
		, ["8", "0111001111110110111111111110111111101111"]
		, ["8", "0111011111110110111001111110011111101110"]
		, ["8", "0111011111110110111011111110111111111110"]
		, ["8", "0111101001010010111101111110001100001000"]
		, ["8", "0111101011010110011000011110011101101110"]
		, ["8", "0111101111011110111101111110011111101110"]
		, ["9", "0010001111110111101111111011110001101110"]
		, ["9", "0010011111110111101111111011110001101110"]
		, ["9", "0011001111110011100100111001011111111110"]
		, ["9", "0111001111110011100101101000010111101110"]
		, ["9", "0111010011100111111101111000110111001100"]
		, ["9", "0111011111110011100101111000010111001110"]
		, ["9", "0111011111110111101101111000111111111110"]
		, ["9", "0111011111110111101101111001011111111110"]
		, ["9", "0111011111110111101101111001111111111110"]
		, ["9", "0111011111110111101111111000111111011100"]
	]
	local img := ext_hotbarPixels(pBM), bx := 38 + 75*(slot-1), by := 60, W := 46, H := 18
	local white := [], bg := [], lab := [], stack := [], comps := [], digits := ""
	local x, y, k, p, hi, lo, id := 0, c, i, j, grid, gx, gy, xa, xb, ya, yb, hits, cells, dist, near, d1, d2, ch, d
	;white text: light and grey, with no colour to it
	loop H {
		y := A_Index - 1
		loop W {
			p := img.px[(by + y) * img.w + bx + A_Index - 1 + 1]
			hi := Max((p >> 16) & 0xFF, (p >> 8) & 0xFF, p & 0xFF), lo := Min((p >> 16) & 0xFF, (p >> 8) & 0xFF, p & 0xFF)
			white.Push(((lo >= 175) && (hi - lo < 45)) ? 1 : 0), bg.Push(0), lab.Push(0)
		}
	}
	;the slot's own white, reached from the edge without crossing an outline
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
	;what is left is the figures: one piece each, eight ways connected
	loop H * W {
		if (!white[A_Index] || bg[A_Index] || lab[A_Index])
			continue
		c := {id: ++id, x0: W, x1: -1, y0: H, y1: -1}
		stack.Push(Mod(A_Index - 1, W), (A_Index - 1) // W)
		while stack.Length {
			y := stack.Pop(), x := stack.Pop()
			if ((x < 0) || (y < 0) || (x >= W) || (y >= H))
				continue
			k := y*W + x + 1
			if (!white[k] || bg[k] || lab[k])
				continue
			lab[k] := id, c.x0 := Min(c.x0, x), c.x1 := Max(c.x1, x), c.y0 := Min(c.y0, y), c.y1 := Max(c.y1, y)
			stack.Push(x+1, y, x-1, y, x, y+1, x, y-1, x+1, y+1, x-1, y-1, x+1, y-1, x-1, y+1)
		}
		;the "x" and specks are shorter than a figure
		if (c.y1 - c.y0 >= 9)
			comps.Push(c)
	}
	;left to right
	loop comps.Length - 1 {
		i := A_Index
		loop comps.Length - i
			if (comps[A_Index].x0 > comps[A_Index + 1].x0)
				c := comps[A_Index], comps[A_Index] := comps[A_Index + 1], comps[A_Index + 1] := c
	}
	for c in comps {
		grid := ""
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
		;the nearest grid of each figure, then the best figure and the runner-up
		near := Map()
		for j in grids {
			dist := 0
			loop 40
				dist += (SubStr(grid, A_Index, 1) != SubStr(j[2], A_Index, 1))
			if (!near.Has(j[1]) || (dist < near[j[1]]))
				near[j[1]] := dist
		}
		d1 := 99, d2 := 99, ch := ""
		for k, d in near {
			if (d < d1)
				d2 := d1, d1 := d, ch := k
			else if (d < d2)
				d2 := d
		}
		if ((d1 > 3) || (d2 - d1 < 3))
			return ""
		digits .= ch
	}
	return (digits = "") ? "" : Integer(digits)
}

;The pixels of a bitmap, ARGB, row by row: px[y*w + x + 1].
ext_hotbarPixels(pBM) {
	local w := Gdip_GetImageWidth(pBM), h := Gdip_GetImageHeight(pBM), stride := 0, scan := 0, data := 0, px := [], row
	Gdip_LockBits(pBM, 0, 0, w, h, &stride, &scan, &data, 1)
	px.Capacity := w * h
	loop h {
		row := scan + (A_Index - 1) * stride
		loop w
			px.Push(NumGet(row, (A_Index - 1) * 4, "UInt"))
	}
	Gdip_UnlockBits(pBM, &data)
	return {w: w, h: h, px: px}
}

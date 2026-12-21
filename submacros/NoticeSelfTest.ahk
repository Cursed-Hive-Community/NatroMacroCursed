#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon
;Warnings off, as in the other self-tests: Roblox.ahk reads globals this file
;never sets, and the load-time warning is a dialog that nobody can close in
;the VM's SSH session - the test hung on it, before its first line ran.
#Warn All, Off

;A runtime error fails the test rather than hanging it: over SSH there is no
;desktop for AutoHotkey's error dialog.
OnError(SelfTestError)

;The planter notices, read with Windows OCR since Roblox's new font.
;
;	.\submacros\AutoHotkey64.exe /script .\submacros\NoticeSelfTest.ahk
;
;tools\notice-shots holds the lower right quarter of a user's screen with the
;"Paper Planter is already in the Coconut Field" notice stacked up - the macro
;did not see it and threw the planter again and again - and the lower left
;quarter of the same screen, with no notice. The sorting of what OCR read is
;checked by itself too, the trap first: "planteris" is one letter from
;"planters", and a placed planter must not pass for a full set.
;
;The guiding star's landing notice: guiding_bamboo.png and _late are the
;lower right quarter of a guid's screen at 2560x1440 on 20 December, one and
;three seconds after the star fired; guiding_none.png the second before. The
;_1920 one is the same screen shrunk to 1920x1080 - made up, to show the size
;does not matter; the game's own drawing at that size is not captured.
;
;The Blender's window too: blender_done.png is what nm_Blender captures of a
;finished batch, from the user's screen, left open by the macro.
;blender_busy.png is the same with the button painted red - made up, as no
;capture of a running craft exists yet. blender_none.png is the top of the
;same screen, the honey bar and a hint, no window.

#Include "%A_ScriptDir%\..\lib"
#Include "Gdip_All.ahk"
#Include "Gdip_ImageSearch.ahk"
#Include "Roblox.ahk"
#Include "%A_ScriptDir%\extensions\notices.ahk"
#Include "%A_ScriptDir%\extensions\guidlanding.ahk"
#Include "%A_ScriptDir%\extensions\hotbar.ahk"
#Include "%A_ScriptDir%\extensions\paperbar.ahk"
#Include "%A_ScriptDir%\extensions\inventory.ahk"
#Include "nm_OpenMenu.ahk"
#Include "nm_InventorySearch.ahk"

;ext_planterNotice tries Natro's pictures first; not reached here
nm_imgSearch(*) {
	return [1]
}

lines := [], failed := 0
pToken := Gdip_Startup()
shots := A_ScriptDir "\..\tools\notice-shots"

Kind(arr, want, what) {
	Check(ext_planterNoticeKind(arr) = want, what " (got " ext_planterNoticeKind(arr) ")")
}
Kind(["paperplanterisalreadyinthecoconutfield"], "already", "a placed planter's notice")
Kind(["paperplanterisalreadyinthecoconutfield"], "already", "and it is not taken for 3 planters")
Kind(["paperplanterisalreadvinthecoconutfield"], "already", "a letter misread")
Kind(["youcanonlyhaveplantersout"], "3planters", "3 planters, its digit gone")
Kind(["youmustbestandinginafield"], "standing", "not in a field")
Kind(["honey", "pollen"], "", "no notice")

Landed(lines, want, what) {
	local got := ext_guidLandingField(lines)
	Check(got = want, what " (got '" got "')")
}
Landed(["357honeyfromstrawberryfield", "guidingstaronthebamboofield"], "Bamboo", "landing: the notice among others")
Landed(["guidinstaronthebamboofield"], "Bamboo", "landing: a letter lost, as OCR read it")
Landed(["vguidinstaronthebamboofield"], "Bamboo", "landing: and with junk before it")
Landed(["guidingstaronthepinetreeforest"], "PineTree", "landing: Pine Tree is not Pineapple")
Landed(["guidingstaronthepineapplepatch"], "Pineapple", "landing: nor Pineapple Pine Tree")
Landed(["guidingstaronthebamboofield", "guidingstaronthebamboofield"], "Bamboo", "landing: the same field twice is one")
Landed(["scorchingstaronthebamboofield"], "", "landing: another star's notice is not it")
Landed(["357honeyfromstrawberryfield"], "", "landing: a field named in another notice is not it")

OcrLines(texts*) {
	local out := [], t
	for t in texts
		out.Push({text: t, x: 0, y: 0, w: 10, h: 10})
	return out
}
seen := ext_blenderReadLines(OcrLines("blender", "endcrafting"))
Check(seen.open && IsObject(seen.endAt) && !seen.cancel, "the Blender window with End Crafting")
seen := ext_blenderReadLines(OcrLines("blender", "cancei"))
Check(seen.open && seen.cancel && !IsObject(seen.endAt), "the amount picker's Cancel, a letter misread")
seen := ext_blenderReadLines(OcrLines("tomakehoneycollectpollen", "fromflowerfields"))
Check(!seen.open && !seen.cancel && !IsObject(seen.endAt), "no window")
Check(ext_blenderButtonColour(0xFF1ACC24) = "done", "the green button")
Check(ext_blenderButtonColour(0xFFC9271C) = "busy", "the red button")
Check(ext_blenderButtonColour(0xFF2868CC) = "", "the blue window behind it")

if (nm_OCR_Language() = "") {
	Check(0, "Windows OCR is not available on this machine")
} else {
	for name, want in Map("already", "already", "nothing", "") {
		pBM := Gdip_CreateBitmapFromFile(shots "\" name ".png")
		got := ext_planterNoticeIn(pBM)
		Gdip_DisposeImage(pBM)
		Check(got = want, name ".png read as '" got "', wanted '" want "'")
	}
	for name, want in Map("guiding_bamboo", "Bamboo", "guiding_bamboo_late", "Bamboo", "guiding_bamboo_1920", "Bamboo"
		, "guiding_none", "", "already", "", "nothing", "") {
		pBM := Gdip_CreateBitmapFromFile(shots "\" name ".png")
		t0 := A_TickCount, got := ext_guidLandingIn(pBM), ms := A_TickCount - t0
		Gdip_DisposeImage(pBM)
		Check(got = want, name ".png: the landing read as '" got "', wanted '" want "' (" ms " ms)")
	}
	for name, want in Map("blender_done", "done 1", "blender_busy", "busy 1", "blender_none", " 0") {
		pBM := Gdip_CreateBitmapFromFile(shots "\" name ".png")
		seen := ext_blenderRead(pBM)
		Gdip_DisposeImage(pBM)
		got := seen.button " " seen.open
		Check(got = want, name ".png read as '" got "', wanted '" want "'")
	}
	;The Pro Shop on the Paper Planter: the right quarter of the top half the
	;macro reads, from the Red's captures of 17 December, 9:59 and 10:30 (the
	;picture of the name missed both) and of 25 August. The other shots have no shop: the
	;Blender's is a blue window full of words, and amulet.png has a Paper
	;Planter in the ground, labelled "Paper Planter (100.0%)".
	for name, want in Map("proshop_paper", 1, "proshop_paper_1030", 1, "proshop_paper_aug", 1, "nothing", 0, "blender_done", 0, "amulet", 0) {
		pBM := Gdip_CreateBitmapFromFile(shots "\" name ".png")
		got := ext_proShopPaperIn(pBM)
		Gdip_DisposeImage(pBM)
		Check(got = want, name ".png: the Paper Planter's name read " (got ? "" : "not ") "seen, wanted " (want ? "seen" : "none"))
	}
	;The Pro Shop's button by its colour, beside the left arrow: the Red's
	;capture of 10:49 on 17 December, where the picture of the button missed
	;it, and the same with proshop_full.png pasted over it - made up, as no
	;capture of a full stock is kept. The button's edge is at 64, 47.
	for name, want in Map("proshop_craft_green", "craft 138 47", "proshop_craft_red", "full 151 50") {
		pBM := Gdip_CreateBitmapFromFile(shots "\" name ".png")
		bx := by := 0
		got := ext_proShopButton(pBM, 71, 41, &bx, &by)
		got := (got = "") ? "" : got " " bx " " by
		Gdip_DisposeImage(pBM)
		Check(got = want, name ".png: the button read as '" got "', wanted '" want "'")
	}
	pBM := Gdip_CreateBitmapFromFile(shots "\nothing.png")
	Check(ext_proShopButton(pBM, 20, 20) = "", "nothing.png: no shop button")
	Gdip_DisposeImage(pBM)
	;amulet.png is the strip nm_AmuletPrompt captures, from a user's screen with
	;a Diamond Shell Amulet left to choose. Keep Old spans 118-278 by 598-645,
	;Replace 298-458 on the same rows: a click 10 px in from the point found
	;must land on the button. The others have no amulet choice - blender_busy
	;has a red button of the same colour, and nothing beside it.
	pBM := Gdip_CreateBitmapFromFile(shots "\amulet.png")
	keep := replace := ""
	found := ext_amuletPromptIn(pBM, &keep, &replace)
	Gdip_DisposeImage(pBM)
	Check(found && OnButton(keep, 118, 278) && OnButton(replace, 298, 458)
		, "amulet.png: the choice is seen, Keep Old at " keep ", Replace at " replace)
	;The hive camera's colour test, on the square it samples, cut from real
	;views: eight round the user's hive at the zoom the macro uses and seven
	;zoomed out (HiveViewProbe), two of the camera looking out of the hive on
	;days it failed, and two facing a hive - one plain, one with a skin. Only
	;a camera looking out sees the orange.
	for name, want in Map("asis_0", 1, "outward_mouth", 1, "outward_inside", 1
		, "asis_1", 0, "asis_2", 0, "asis_3", 0, "asis_4", 0, "asis_5", 0, "asis_6", 0, "asis_7", 0
		, "zoomedout_1", 0, "zoomedout_2", 0, "zoomedout_3", 0, "zoomedout_4", 0, "zoomedout_5", 0
		, "zoomedout_6", 0, "zoomedout_7", 0, "facing_red", 0, "facing_skin", 0) {
		pBM := Gdip_CreateBitmapFromFile(A_ScriptDir "\..\tools\hive-shots\" name ".png")
		hsv := ARGBToHSV(AverageColorFromImage(pBM))
		Gdip_DisposeImage(pBM)
		got := ext_hiveOrange(hsv.h, hsv.s, hsv.v) ? 1 : 0
		Check(got = want, "hive camera: " name " read as " (got ? "the hive's inside" : "not")
			. " (h" Round(hsv.h) " s" Round(hsv.s) " v" Round(hsv.v) ")")
	}
	;the name an answer from Discord is held to. amulet_lost.png is the same
	;user's screen on 7 December, with the choice Roblox offers after a
	;disconnection: its header ends near "amulet" too, and is not a name
	pBM := Gdip_CreateBitmapFromFile(shots "\amulet.png")
	got := ext_amuletNameIn(pBM)
	Gdip_DisposeImage(pBM)
	Check(nm_OCR_Norm(got) = "diamondshellamulet", "amulet.png: its name is read as '" got "'")
	pBM := Gdip_CreateBitmapFromFile(shots "\amulet_lost.png")
	found := ext_amuletPromptIn(pBM, &keep, &replace)
	got := ext_amuletNameIn(pBM)
	Gdip_DisposeImage(pBM)
	Check(found && (nm_OCR_Norm(got) = "kingbeetleamulet")
		, "amulet_lost.png: the choice after a disconnection is seen, named '" got "'")
	for name in ["nothing", "already", "blender_busy", "blender_done", "blender_none"] {
		pBM := Gdip_CreateBitmapFromFile(shots "\" name ".png")
		found := ext_amuletPromptIn(pBM)
		Gdip_DisposeImage(pBM)
		Check(!found, name ".png: no amulet choice")
	}
}

;Is "x,y" plus ten pixels inside the button that spans x1 to x2, rows 598-645?
OnButton(pos, x1, x2) {
	local p := StrSplit(pos, ",")
	if (p.Length != 2)
		return 0
	return (p[1] + 10 >= x1) && (p[1] + 10 <= x2) && (p[2] + 10 >= 598) && (p[2] + 10 <= 645)
}

;The hotbar (extensions\hotbar.ahk), on the strip ext_hotbarShot captures, cut
;from the user's Discord screenshots of 7 to 9 December. Each line: the slot
;the coconut is found in, its count, the Paper planters of slot 7, then slots 2
;and 5. "grey" is the hotbar drawn faded, as it was for hours. 62, 66 and 67
;put a figure where the first grids never saw it: 66 is the count the trip of
;9 December could not read. Slot 5 of coconut_0_grey and coconut_30 is 887,
;which a grid filed under 8 read as 888. moving.png was taken for a smeared
;frame; it reads plainly, and these are its figures. blurred.png is the hotbar
;under a menu's blur and black.png Roblox reconnecting: nothing read off
;either, rather than a wrong number. paper_0_grey is the Red out of Paper
;Planters on 17 December: slot 7 drawn see-through over a dark backdrop, its
;x0 too faint to read - why the Pro Shop trip is not sent by the hotbar.
for name, want in Map("paper_0_grey", "6 32  173 979", "coconut_30", "6 30 23 1855 887", "coconut_0_grey", "6 0 22 1855 887"
	, "coconut_10_grey", "6 10 13 1855 890", "coconut_9_grey", "6 9 12 1855 890", "coconut_18_grey", "6 18 9 1855 891"
	, "coconut_38", "6 38 8 1855 891", "coconut_48", "6 48 99 1855 891", "coconut_49", "6 49 99 1855 891"
	, "coconut_59", "6 59 98 1855 891", "coconut_27", "6 27 96 1855 896", "coconut_35", "6 35 95 1855 896"
	, "coconut_44", "6 44 94 1855 896", "coconut_62", "6 62 92 1855 896", "coconut_66", "6 66 86 299 902"
	, "coconut_67", "6 67 86 299 902", "moving", "6 18 9 1855 891", "blurred", "", "black", "") {
	pBM := Gdip_CreateBitmapFromFile(A_ScriptDir "\..\tools\hotbar-shots\" name ".png")
	score := 0
	slot := ext_hotbarFind(pBM, "coconut", &score)
	got := slot ? (slot " " ext_hotbarCount(pBM, slot) " " ext_hotbarCount(pBM, 7) " " ext_hotbarCount(pBM, 2) " " ext_hotbarCount(pBM, 5)) : ""
	;"nothing read": no coconut found, or one found with no count on it
	blank := !slot || (ext_hotbarCount(pBM, slot) = "")
	Gdip_DisposeImage(pBM)
	Check((want = "") ? blank : (got = want)
		, name ".png: coconut slot, count, planters, slots 2 and 5 '" got "', wanted '" want "' (match " Round(score, 3) ")")
}
Check(!IsObject(ext_hotbarIcon("no such item")), "an item with no picture is never found")
;The Tropical Drink's picture, cut from slot 5 of coconut_30, for the goals
;(extensions\goals.ahk): found in slot 5 of every strip that shows the
;hotbar, faded or not, and nowhere on the blurred one or the black one.
for name in ["paper_0_grey", "coconut_30", "coconut_0_grey", "coconut_10_grey", "coconut_9_grey", "coconut_18_grey", "coconut_38", "coconut_48"
	, "coconut_49", "coconut_59", "coconut_27", "coconut_35", "coconut_44", "coconut_62", "coconut_66", "coconut_67", "moving", "blurred", "black"] {
	pBM := Gdip_CreateBitmapFromFile(A_ScriptDir "\..\tools\hotbar-shots\" name ".png")
	score := 0
	slot := ext_hotbarFind(pBM, "TropicalDrink", &score)
	Gdip_DisposeImage(pBM)
	want := ((name = "blurred") || (name = "black")) ? 0 : 5
	Check(slot = want, name ".png: Tropical Drink in slot " slot ", wanted " want " (match " Round(score, 3) ")")
}

;The paper planter's label (extensions\paperbar.ahk), on the top half of the
;user's Discord captures of 8 and 9 December - the half that is searched. The
;finished ones were harvested the moment after. grown_82_bloom is the frame
;that read 100% at 12:31 on 9 December, a Bloom's level bar taken for a
;finished label: the planter was 83% grown. grown_42_windy_bee has a Windy
;Bee's health bar in the corner, grown_38_bloom another Bloom. harvested is the
;frame after a harvest, with nothing to read.
for name, want in Map("finished_near", "1", "finished_far", "1", "grown_82_bloom", "0.82"
	, "grown_42_windy_bee", "0.42", "grown_38_bloom", "0.37", "harvested", "0") {
	pBM := Gdip_CreateBitmapFromFile(A_ScriptDir "\..\tools\paperbar-shots\" name ".png")
	got := ext_paperBarRead(pBM, 1920, 1080)
	Gdip_DisposeImage(pBM)
	Check(Abs(got - want) <= 0.02, name ".png: label read as " Round(got, 3) ", wanted " want)
}

;Drift off the sipping spot (extensions\paperbar.ahk), on the reads the Red
;install logged while sipping. The night of 9 to 10 December and the morning
;of the 10th sipped well; at 9:36 that morning the character arrived in the
;corner, and at 10:23 slid there after a good start.
SipDriftRun(state, reads) {
	local r, g, at := 0
	state.last := 0, state.slow := 0
	for r in reads
		if ((g := ext_sipDrift(state, r[1], r[2])) && !at)
			at := A_Index
	return at
}
PaperJoin(parts*) {
	local v, out := ""
	for v in parts
		out .= Round(v, 4) ","
	return out
}
drift := {last: 0, slow: 0, hist: []}
Check(!SipDriftRun(drift, [[1796859122, 0.0100], [1796859424, 0.0653], [1796859725, 0.1105], [1796860026, 0.1684], [1796860327, 0.2051], [1796860628, 0.2487], [1796860929, 0.2984], [1796861230, 0.3421], [1796861531, 0.3862], [1796861832, 0.4439], [1796862133, 0.4919], [1796862434, 0.5489], [1796862735, 0.6034], [1796863036, 0.6522], [1796863337, 0.7039], [1796863638, 0.7534], [1796863940, 0.8014], [1796864241, 0.8540], [1796864542, 0.9015], [1796864843, 0.9457], [1796865144, 0.9921]])
	, "sipping drift: a good night's planter, never")
Check(!SipDriftRun(drift, [[1796884447, 0.0050], [1796884748, 0.0450], [1796885049, 0.0909], [1796885350, 0.1421], [1796885651, 0.1846], [1796885952, 0.2216], [1796886253, 0.2708], [1796886555, 0.3194], [1796886856, 0.3704], [1796887157, 0.4096], [1796887459, 0.4516]])
	, "sipping drift: a good morning, never")
Check(SipDriftRun(drift, [[1796891788, 0.0100], [1796892090, 0.0342], [1796892390, 0.0531], [1796892691, 0.0818], [1796892992, 0.1038]]) = 3
	, "sipping drift: arrived in the corner at 9:36, seen at the third read, 10 min on")
Check(SipDriftRun(drift, [[1796894278, 0.2000], [1796894580, 0.2589], [1796894880, 0.2804], [1796895181, 0.3019]]) = 4
	, "sipping drift: slid off after a good start, seen at the fourth read")
Check(!SipDriftRun({last: 0, slow: 0, hist: []}, [[0, 0.30], [300, 0.31], [600, 0.995], [900, 0.996]])
	, "sipping drift: one slow gap, then a planter about to be harvested, never")
Check(SipDriftRun({last: 0, slow: 0, hist: []}, [[0, 0.30], [300, 0.30], [600, 0.30]]) = 3
	, "sipping drift: a planter that stops growing, with no usual pace yet")
Check((Abs(ext_sipDriftUsual([1.5, 1.9, 1.6, 1.7]) - 1.65) < 1e-9) && (ext_sipDriftUsual([1.5]) = 2), "sipping drift: the usual pace")
;a finished read long before the planter is due: pressed once a cycle
pe := {at: 0, cycle: 0, prev: 0}
Check((ext_paperEarly(pe, "try", 7, 9000, 5000) = 5000) && !ext_paperEarly(pe, "try", 7, 5000, 5600), "grown early: checked, not again within 20 minutes")
Check(ext_paperEarly(pe, "try", 7, 9000, 6200) = 6200, "grown early: checked again after 20 minutes, the same cycle")
Check((ext_paperEarly(pe, "no", 7, 6200, 6300) = 9000) && !ext_paperEarly(pe, "no", 7, 9000, 6400), "grown early: a No gives the time back, once")
Check(!ext_paperEarly(pe, "try", 7, 9000, 7000) && (ext_paperEarly(pe, "try", 7, 9000, 7700) = 7700), "grown early: no check for 20 minutes after a No")
pe := {at: 0, cycle: 0, prev: 0}
ext_paperEarly(pe, "try", 10, 7000, 5000)
Check(!ext_paperEarly(pe, "no", 11, 9000, 5100), "grown early: a No of a later cycle gives back nothing stale")
;the Red's cycle 1307, 16 December: reads below the best are some other bar
pt := {cycle: 0, best: 0}, kept := []
for v in [0.0199, 0.0885, 0.1308, 0.1731, 0.1949, 0.2613, 0.0345, 0.3398, 0.3535, 0.4286, 0.0952, 0.2222, 0.1724, 1, 0.6464, 0.7196, 0.9579, 0.0222, 0.1, 1, 0.2308, 1, 0.1071, 0]
	kept.Push(ext_paperTrust(pt, v, 1307))
Check(PaperJoin(kept*) = PaperJoin(0.0199, 0.0885, 0.1308, 0.1731, 0.1949, 0.2613, 0, 0.3398, 0.3535, 0.4286, 0, 0, 0, 1, 0.6464, 0.7196, 0.9579, 0, 0, 1, 0, 1, 0, 0)
	, "planter reads: the four false ones of 16 December and the drops before them are not taken")
Check((ext_paperTrust(pt, 0.40, 1307) = 0) && (ext_paperTrust(pt, 0.92, 1307) = 0.92) && (ext_paperTrust(pt, 0.02, 1308) = 0.02), "planter reads: within 5 points is kept, a new cycle starts again")
;planted by another install: the Red's read of 13 December, 20:21
Check(ext_paperAnchor(0.5326, 249983, "") = 5752, "planted elsewhere: 69 h in the ground at 53% is timed from the bar")
Check(ext_paperAnchor(0.5, 20000, 2.5) = 4500, "planted elsewhere: past twice the predicted time")
Check(!ext_paperAnchor(0.5, 3600, 2) && !ext_paperAnchor(0.9, 17000, 3) && !ext_paperAnchor(1, 249983, "") && !ext_paperAnchor(0, 249983, ""), "planted elsewhere: a planter on time, a finished one or none stands")
;the Pro Shop: at once after a failed throw, else by the count placed, never
;twice within 30 minutes
Check(ext_paperRestockDue(3, 60, 1, 0, 100000) && ext_paperRestockDue(60, 60, 0, 0, 100000) && !ext_paperRestockDue(58, 60, 0, 0, 100000), "restock: a failed throw or the count reached sends the macro")
Check(!ext_paperRestockDue(60, 60, 1, 99000, 100000) && ext_paperRestockDue(60, 60, 1, 98200, 100000), "restock: not again within 30 minutes of a trip")

;The item menu (extensions\inventory.ahk): the whole list of the test PC's
;account on 10 December, 16 captures six notches apart, as ext_invScan takes
;them. expected.tsv has every whole card, its name and its count as read by
;eye. A count may go unread ("?"), never be wrong; the four unread here are
;the smallest, 6 to 8 px tall, Jelly Beans' aside.
expect := Map(), wrong := 0, unread := 0
loop read A_ScriptDir "\..\tools\inventory-shots\expected.tsv" {
	f := StrSplit(A_LoopReadLine, "`t")
	if ((A_Index = 1) || (f.Length < 4))
		continue
	if !expect.Has(f[1])
		expect[f[1]] := []
	expect[f[1]].Push({top: Integer(f[2]), name: f[3], count: f[4]})
}
for view, want in expect {
	pBM := Gdip_CreateBitmapFromFile(A_ScriptDir "\..\tools\inventory-shots\view_" Format("{:02}", view) ".png")
	rows := ext_invReadView(pBM)
	Gdip_DisposeImage(pBM)
	same := (rows.Length = want.Length), names := ""
	for r in rows {
		w := (A_Index <= want.Length) ? want[A_Index] : {top: -1, name: "", count: ""}
		if ((r.top != w.top) || (r.name != w.name))
			same := 0, names .= " " r.top ":" r.name
		if (r.text = "?")
			unread++
		else if (r.text != w.count)
			wrong++
	}
	Check(same, "view_" Format("{:02}", view) ".png: " rows.Length " cards, named as expected" names)
}
Check(!wrong, "inventory counts: " wrong " read wrong")
Check(unread <= 4, "inventory counts: " unread " not read, at most 4 expected")

;the end of the list is told by the name bands alone: a view is itself, the
;next view is not, and the last two captures of the list are alike
pA := Gdip_CreateBitmapFromFile(A_ScriptDir "\..\tools\inventory-shots\view_15.png")
pB := Gdip_CreateBitmapFromFile(A_ScriptDir "\..\tools\inventory-shots\view_16.png")
pC := Gdip_CloneBitmapArea(pB, 0, 0, Gdip_GetImageWidth(pB), Gdip_GetImageHeight(pB))
Check((ext_invViewKey(pB) = ext_invViewKey(pC)) && (ext_invViewKey(pA) != ext_invViewKey(pB)) && (ext_invViewKey(pB) != ""), "inventory end: a view's name bands are its own")
;a sparkle on an icon leaves the name bands as they were
pG := Gdip_GraphicsFromImage(pC), pBr := Gdip_BrushCreateSolid(0xFFFFFFFF)
Gdip_FillRectangle(pG, pBr, 40, 100, 20, 20)
Gdip_DeleteBrush(pBr), Gdip_DeleteGraphics(pG)
Check(ext_invViewKey(pB) = ext_invViewKey(pC), "inventory end: a sparkle on an icon changes nothing")
for pX in [pA, pB, pC]
	Gdip_DisposeImage(pX)
;where each item stands in the list, from a whole read, and from a look
ext_invIndex(["cog", "ticket", "sprinklerbuilder", "gumdrops", "coconut"])
Check((ext_invIndex(, "Coconut") = 5) && (ext_invIndex(, "TropicalDrink") = 0), "inventory places: from a whole read")
pBM := Gdip_CreateBitmapFromFile(A_ScriptDir "\..\tools\inventory-shots\view_03.png")
want := Map("tropicaldrink", "TropicalDrink", "oil", "Oil", "coconut", "Coconut"), found := Map()
ext_invFindIn(pBM, want, found, 1200)
Gdip_DisposeImage(pBM)
Check(found.Has("tropicaldrink") && (found["tropicaldrink"].text = "x1092") && (ext_invIndex(, "TropicalDrink") = 20)
	&& found.Has("oil") && (found["oil"].text = "x870") && !found.Has("coconut") && want.Has("coconut") && (want.Count = 1)
	, "inventory look: Tropical Drink x1092 placed 20th and Oil x870 in view 3, Coconut still wanted")

;A search that finds nothing says what it read, and how near it came
missLog := A_ScriptDir "\..\settings\inventory_miss.txt"
try FileDelete missLog
nm_InventoryMissLog("PetalPlanter", [[{name: "tackyplanter"}, {name: "pesticideplanter"}], [{name: "tackyplanter"}, {name: "pesticideplanter"}], 0])
missText := FileExist(missLog) ? FileRead(missLog, "UTF-8") : ""
Check(InStr(missText, "PetalPlanter not found in 3 views (2 different); nearest name: tackyplanter at ")
	&& InStr(missText, "view 1: tackyplanter | pesticideplanter") && InStr(missText, "view 3: (not read)") && !InStr(missText, "view 2:")
	, "a failed search writes the names it read")
try FileDelete missLog

Report()
return

Check(ok, what) {
	global lines, failed
	if !ok
		failed++
	lines.Push((ok ? "PASS  " : "FAIL  ") what)
}

Report() {
	global lines, failed
	local text := "", v
	for v in lines
		text .= v "`r`n"
	text := "Planter notices on AutoHotkey " A_AhkVersion "`r`n`r`n" text "`r`n" failed " failed`r`n"
	try FileDelete A_ScriptDir "\..\settings\notice_diag.txt"
	try FileAppend text, A_ScriptDir "\..\settings\notice_diag.txt", "UTF-8"
	for a in A_Args
		if (a = "/quiet") {
			FileAppend (failed ? "FAIL" : "PASS") "`n", "*"
			ExitApp failed ? 1 : 0
		}
	MsgBox (failed ? failed " checks failed." : "Every check passed.") "`n`nsettings\notice_diag.txt", "Notice self-test"
	ExitApp failed ? 1 : 0
}

SelfTestError(e, *) {
	try FileAppend "ERROR: " e.Message " - " e.What " (line " e.Line ")`r`n", A_ScriptDir "\..\settings\notice_diag.txt", "UTF-8"
	for a in A_Args
		if (a = "/quiet")
			FileAppend "FAIL`n", "*"
	ExitApp 1
}

;Guid read - the guiding star's charge, for the fleet
;
;Runs in background.ahk, on a guid only - natro_macro switches it on through
;GuidRead when the fleet says this account is one. Every five seconds it reads
;the passive row (extensions\passives.ahk) and tells natro_macro, which tells
;the coordinator: the charge decides when a guid stops farming in the reserve
;and asks for a seat in the main.
;
;Only the lower part of the window is captured: the row sits above the
;hotbar, and the ring search costs by the pixel. The remembered place of the
;star is relative to that capture, which moves with the window, so it holds
;as long as the window keeps its size.
;
;A read is passed on only when the one before bears it out (ext_guidAgrees). A
;wrong charge is worse than a late one: it would stop a guid early, or let its
;star go off in the reserve. The macro waits for the next read either way.
;Until 20 December the two had to be equal, and five seconds apart they seldom
;are: a cooldown counts down, so none was ever passed on and the fleet went on
;taking a star that had gone off for a charged one, and a charge was passed on
;only when no token had come in between.
;
;What it could not read is said too, and why: "unseen" for no star in the row,
;"unread charge" or "unread cooldown" for a star whose digits were refused,
;"unread error" for a reader that threw, "nowindow" for no Roblox window. They
;used to be dropped here, and a guid whose star was never read looked exactly
;like one whose reader was off: the fleet took it for not ready, sent it to
;the reserve and left it there, and nothing anywhere said why. natro_macro
;counts none of them as a charge; it writes them in the fleet's log.
;
;After a minute of nothing but misses the strip that was searched is kept, as
;settings\guid_read_missed_N.png - three files used in turn, one every ten
;minutes at most - because the picture is the only thing that says why.
ext_guidRead() {
	global GuidRead, windowX, windowY, windowWidth, windowHeight
	static last := 0, mem := {}, prev := "", seen := 0, missed := 0, shotAt := 0, shotN := 0
	local y0, pBM, st, text, was

	if (!GuidRead || (nowUnix() - last < 5))
		return 0
	last := nowUnix()
	if (windowWidth <= 0)
		return ext_guidTell("nowindow")
	y0 := windowY + (windowHeight * 55) // 100
	pBM := Gdip_BitmapFromScreen(windowX "|" y0 "|" windowWidth "|" (windowY + windowHeight - y0))
	try st := ext_passiveGuidingStar(pBM, ext_passiveAssets(), mem)
	if !IsSet(st)
		text := "unread error"
	else if (st.state = "unseen")
		text := "unseen"
	else if (st.value = "")
		text := "unread " st.state
	else
		text := st.state " " st.value
	missed := (SubStr(text, 1, 2) = "un") ? missed + 1 : 0
	if ((missed >= 12) && (nowUnix() - shotAt >= 600)) {
		shotAt := nowUnix(), shotN := Mod(shotN, 3) + 1
		try Gdip_SaveBitmapToFile(pBM, A_WorkingDir "\settings\guid_read_missed_" shotN ".png")
	}
	Gdip_DisposeImage(pBM)
	if missed {
		was := prev, prev := text
		return (text = was) ? ext_guidTell(text) : 0
	}
	prev := text, was := seen, seen := {state: st.state, value: st.value, at: last}
	return ext_guidAgrees(was, seen) ? ext_guidTell(text) : 0
}
;Does the read before, was, bear out this one? Each is {state, value, at}, the
;last read that gave a value, or 0. A charge only goes up, a cooldown goes down
;with the clock, within 3 seconds. Reads that gave nothing may lie between the
;two, up to 30 seconds. 20 tokens in five seconds is a guess, well over what a
;hive should bring in: it is there to stop a hundreds digit read wrong.
ext_guidAgrees(was, now) {
	local secs
	if (!IsObject(was) || (was.state != now.state) || ((secs := now.at - was.at) > 30))
		return 0
	if (now.state = "cooldown")
		return (Abs(was.value - secs - now.value) <= 3)
	return (now.value >= was.value) && (now.value - was.value <= 20 * Max(1, Ceil(secs / 5)))
}
ext_guidTell(text) {
	if WinExist("natro_macro ahk_class AutoHotkey")
		Send_WM_COPYDATA(text, "natro_macro ahk_class AutoHotkey", 3)
	return 1
}

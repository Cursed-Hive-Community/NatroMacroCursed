;Amulet - an amulet choice left open, decided from Discord
;
;A boss's amulet choice (Keep Old, Replace) is clicked by the macro only when
;the amulet's setting says Keep Old. On Do Nothing it stays on screen for
;the player, and so does the one Roblox offers after a disconnection ("Claim
;amulet lost during disconnection?"), whatever the setting. Natro's ?keep and
;?replace answered it from Discord, from anybody when no command whitelist
;was set, and could not see the choice at all since Roblox's new font.
;
;The user's rules (7 December):
;
;- only the users or role the command whitelist names may choose - with none
;  set, nobody may (Status.ahk);
;- a choice left open is said on Discord with one ping, and that message is
;  kept at the bottom of the channel until the choice goes (lib\Discord.ahk);
;- the answer is carried out at once, whatever the macro is doing - a trip
;  is cut short rather than waited for, since a boss under way could put a
;  second amulet on screen;
;- and an answer only ever applies to the amulet it was given for: if the
;  window now shows another one, nothing is clicked and the new one is said.

;What is on screen: "" when no choice is open, otherwise the amulet's name,
;or "an amulet" when the name could not be read.
ext_amuletOnScreen() {
	global bitmaps
	local pBM, name := ""

	GetRobloxClientPos()
	if (windowWidth = 0)
		return ""
	pBM := Gdip_BitmapFromScreen(windowX + windowWidth//2 - 250 "|" windowY "|500|" windowHeight)
	if ((Gdip_ImageSearch(pBM, bitmaps["keep"], , , , , , 2, , 2) = 1) || ext_amuletPromptIn(pBM))
		name := ext_amuletNameIn(pBM)
		, name := (name != "") ? name : "an amulet"
	Gdip_DisposeImage(pBM)
	return name
}

;The amulet last said on Discord, "" for none. Given a value, keeps it.
ext_amuletSaid(set := -1) {
	static said := ""

	if (set != -1)
		said := set
	return said
}
ext_amuletAnnounce(name) {
	ext_amuletSaid(name)
	;the message kept at the bottom, and one ordinary line beside it, which
	;carries the screenshot when amulet screenshots are on
	nm_setStatus("Amulet", "open: " name)
	nm_setStatus("Detected", "an amulet choice is open - " name)
}
ext_amuletGone() {
	if (ext_amuletSaid() = "")
		return 0
	ext_amuletSaid("")
	nm_setStatus("Amulet", "closed")
	return 1
}

;From Status.ahk, through 0x5558: wParam 1 keep, 2 replace. Answered within
;the two seconds Status waits: 3, it is being done now; 4, the window shows
;another amulet than the one that was said; 0, no choice on screen; 2, no
;Roblox window. The clicking itself runs straight after, on a timer, so the
;answer is not held up by it.
ext_amuletAsked(wParam, lParam, *) {
	local seen, said

	if ((wParam != 1) && (wParam != 2))
		return 0
	GetRobloxClientPos()
	if (windowWidth = 0)
		return 2
	if ((seen := ext_amuletOnScreen()) = "")
		return 0
	said := ext_amuletSaid()
	if ((said != "") && (nm_OCR_Norm(seen) != nm_OCR_Norm(said))) {
		ext_amuletAnnounce(seen)
		return 4
	}
	ext_amuletWanted(wParam)
	SetTimer ext_amuletDoNow, -1
	return 3
}
ext_amuletWanted(set := -1) {
	static wanted := 0

	if (set >= 0)
		wanted := set
	return wanted
}
;The click. Whatever was holding the mouse lets go of it first - a gathering
;trip holds the button down from start to end - and the trip under way is
;told to end, so it starts again with the button pressed afresh.
ext_amuletDoNow() {
	local want := ext_amuletWanted()

	if !want
		return
	ext_amuletWanted(0)
	if GetKeyState("LButton")
		Click "Up"
	if (CurrentAction = "Gather")
		ext_amuletCutTrip(1)
	if (nm_AmuletPrompt(want, "Discord") = 1)
		nm_setStatus((want = 1) ? "Kept" : "Replaced", "the amulet, as asked on Discord")
	else
		nm_setStatus("Failed", "amulet choice from Discord - it was no longer on screen")
	ext_amuletGone()
}
;Set when an answer was carried out in the middle of a trip; the gather loop
;reads it and ends the trip.
ext_amuletCutTrip(set := -1) {
	static cut := 0
	local was := cut

	if (set != -1)
		cut := set
	return was
}

;Called from nm_Start before every task, at most once a minute: a choice that
;appears is said, one that has gone is taken off the channel.
ext_amuletBetweenTasks() {
	static lookedAt := 0
	local seen

	if (nowUnix() - lookedAt < 60)
		return 0
	lookedAt := nowUnix()
	seen := ext_amuletOnScreen()
	if (seen = "")
		return ext_amuletGone()
	if (nm_OCR_Norm(seen) != nm_OCR_Norm(ext_amuletSaid()))
		ext_amuletAnnounce(seen)
	return 0
}

#Requires AutoHotkey v2.0
#SingleInstance Off
#Warn All, Off

;The fleet bench - a fleet you can drive by hand
;
;	.\submacros\AutoHotkey64.exe /script .\submacros\FleetBench.ahk
;
;Testing the fleet by hand meant setting up every account on every machine
;before anything could be tried, which is why almost none of it was ever tried.
;This stands in for all of them but one: it connects as however many pretend
;macros you like, says whatever you tell it to say, and shows every frame that
;crosses the wire in either direction. One of these and one real macro with the
;game running is enough to watch a feature actually work.
;
;It proves less than a real fleet and it says so - there is no Roblox here, no
;second machine, and nothing walks anywhere. What it does is put the
;architecture under pressure from something other than its own self-test, and
;show what the protocol is doing while it happens.
;
;It never touches the real configuration. Its own port, its own roster file,
;its own coordinator. A bench that could corrupt the fleet it is meant to test
;would be worse than no bench, so this one cannot reach it: to use it, point a
;macro at the bench's port in the Fleet advanced window.

SetWorkingDir A_ScriptDir "\.."

#Include "%A_ScriptDir%\..\lib"
#Include "Socket.ahk"
#Include "FleetProtocol.ahk"
#Include "FleetSeal.ahk"
#Include "FleetRoster.ahk"
#Include "FleetServers.ahk"
#Include "nowUnix.ahk"

;Every function here carries the bench_ prefix, which is the house convention
;and also what stops the collision this file was born with: a builder called
;BenchGUI and the window it builds called BenchGui are one identifier to
;AutoHotkey, and the assignment destroys the function. The prefix is what saves
;the Fleet code from the same thing.

;A fault goes to a file and into the bench's own log, and AutoHotkey's own
;dialog is suppressed.
;
;Returning 0 here lets that dialog appear, which is right on a desktop and
;fatal anywhere else: it cannot be drawn in a service session, so the process
;sits there for ever with nothing written. That is exactly what happened the
;first time this file was driven headlessly. The file is the record either way,
;and the log line is what somebody sitting at the window reads.
;
;A continuation line has to open with an operator, or AutoHotkey reads it as a
;statement of its own - which is what the leading dot below is for.
OnError(bench_onError)
;Whoever starts a process ends it, on every path out and not only the close
;button. A /quiet run ends with ExitApp from the script runner and an error
;ends with ExitApp from the handler above - neither goes anywhere near the
;window - and a coordinator left holding the port is the next run's failure,
;with nothing to connect the two. One was already found alive from an earlier
;run doing exactly that.
OnExit(bench_onExit)
bench_onExit(*) {
	bench_endCoord()
	;0 lets the exit go ahead, which is the whole point of being here
	return 0
}

bench_onError(err, mode) {
	local text := "ERROR: " err.Message " (line " err.Line ") " err.Extra

	try FileAppend text "`r`n" err.Stack "`r`n"
		, "settings\fleet_bench_error.txt", "UTF-8"
	try bench_say(text)
	;Carrying on is right when somebody is watching the log and can decide what
	;to do about it. It is wrong in an automated run, where it leaves a process
	;alive for ever holding the port - which is then the next run's failure,
	;with nothing to connect the two. That has already happened here once.
	if bench_quiet() {
		try FileAppend "FAIL`n", "*"
		ExitApp 2
	}
	return 1
}

;Where the bench listens, in order of preference.
;
;The fleet's own port first, because that is where an unmodified macro looks:
;it knocks on 47600 and listens for beacons on 47601, so a bench anywhere else
;cannot be found without changing a setting on the macro and remembering to
;change it back. Nothing to configure is the whole point of binding.
;
;Its own port second. A machine already running a real fleet cannot give up
;47600 - the coordinator holds it exclusively - and a bench that refused to
;start there would be useless exactly where it is most wanted. So it falls
;back, says which port it got, and the fake macros carry on working; only a
;real macro cannot find it, and the log says why.
;
;Deciding by trying, not by guessing: the same exclusive bind the real
;coordinator uses, so "free" means free for a coordinator rather than merely
;nothing-connected.
BENCH_PORTS := [47600, 47700]
;which one it actually got, and whether somebody named it by hand
bench_port := 47600
bench_portForced := 0
BENCH_SECRET := "bench"
;The identity of the bench's fleet. A macro bound to it keeps this fleet's
;configuration under settings\fleet\benchfleet\, so nothing the bench does
;can reach the files of the real fleet that macro also belongs to - which is
;what made a real macro safe to invite in the first place.
;
;Fixed rather than minted, because it has to be recognisable: a folder called
;benchfleet is one anybody can delete without wondering what it was.
BENCH_FLEET_ID := "benchfleet"
BENCH_ROSTER := A_WorkingDir "\settings\fleet_bench_roster.ini"
BENCH_LOGFILE := A_WorkingDir "\settings\fleet_bench.txt"
;the log in the window is capped: it is read by scrolling, and a hundred
;thousand lines is not read at all. The file keeps everything.
BENCH_LOG_LINES := 400

;The fields a macro can be told it is farming. Hardcoded rather than read from
;FieldDefault, which lives inside the macro and is not ours to reach from here.
BENCH_FIELDS := ["sunflower", "dandelion", "mushroom", "blue flower", "clover"
	, "strawberry", "spider", "bamboo", "pineapple", "stump", "cactus"
	, "pumpkin", "pine tree", "rose", "mountain top", "pepper", "coconut"]

;row -> what this pretend macro is and what its socket is doing
;row -> what the bench knows about that seat.
;
;A seat has up to two sockets, and conflating them was a real fault: a fake
;seat connecting to the bench's own coordinator was reclassified as a real
;macro by its own HELLO, and became undrivable. So the two directions are
;named separately.
;
;  socket  the bench speaking AS that macro. Only a fake seat has one.
;  back    the bench speaking TO that macro, as the coordinator. Both kinds
;          have one while the bench is listening.
;
;A fake seat talking to the bench's own listener therefore has both, which is
;exactly right: it is a macro and the bench is its coordinator, and the bench
;is both ends of that conversation.
bench_seats := Map()
;socket -> row, for the reverse lookup a frame needs
bench_bySocket := Map()
;the newest lines last, as a window reads
bench_log := []
;Every coordinator this bench has started. A list rather than one pid, because
;two coordinators at once is a thing to stage on purpose - the split brain,
;which one machine cannot otherwise reproduce and which nothing has ever
;tested. Whoever starts a process ends it, and that holds for the second one.
bench_coordPids := []
;Which row the bench's coordination answers for: the row its heartbeat names,
;and the row a real Fleet.ahk it starts takes orders from. One, until you say
;otherwise - "coordinator 3 real" is how any seat in the bench becomes the one
;coordinating.
bench_coordRow := 1
;the script being run, where it is up to, when it may resume, and the tally
bench_script := [], bench_pc := 0, bench_resumeAt := 0
bench_pass := 0, bench_fail := 0

;Who is coordinating this fleet. Three answers, and the bench picks:
;
;	"none"   nothing is; the fakes will sit there failing to connect
;	"real"   a real Fleet.ahk the bench started, on the bench's port
;	"bench"  the bench itself, listening
;
;It is a choice and not a mode, because the rest does not change with it. The
;bench always has its fake macros, real macros can always join the same port,
;and the two sit in one fleet together - which is the only arrangement that
;puts both halves under pressure at once. A real coordinator plus fakes tests
;what the coordinator does with a crowd; the bench coordinating plus a real
;macro tests what that macro does when it is told something wrong; both at the
;same time tests the crowd and the lie together.
bench_coord := "none"
bench_listener := 0
;what the heartbeat claims, so a macro can be told a term higher or lower than
;the one it already obeys
bench_term := 1
;The beacon, so a real macro finds this bench the way it finds any fleet:
;by hearing it, not by being told an address. Without one, joining the bench
;meant typing a port and an address into the macro - which is exactly the
;thing binding exists to avoid, and which nobody would have discovered on
;their own.
bench_beacon := 0
;Until when the bench accepts macros it has never seen. Shut by default: an
;open door is how a real macro ends up in the bench fleet, and that should be
;a thing somebody asked for.
bench_bindUntil := 0
;--- what is broken on purpose ----------------------------------------------
;
;Everything the fleet gets right rests on things going wrong on the wire: a
;stale copy must never win, a term must settle a split, a refusal is final or
;it is not. None of that is exercised when the network works, and the bench is
;the only place that can make it stop working on purpose.
;
;All off, because a tool that quietly loses frames is not a tool. The state
;line says so loudly while any of them is on - an hour spent chasing a fault
;you asked for yourself is the obvious way for this to cost more than it
;gives.
bench_faultDrop := 0
bench_faultCut := 0
bench_faultReorder := 0
bench_faultDelay := 0
;socket -> one frame held back to go out after the next one. One per socket,
;and never for longer than two seconds, so nothing can be swallowed.
bench_held := Map()
;Every command this session, and when the last one was, so the gaps between
;them can be written down as waits. Capped: five hundred lines is further back
;than any repro needs and the oldest go first.
bench_record := []
bench_recordAt := 0

;Bound to an ephemeral port, like the coordinator's, so it never competes
;with the listening port. Opened once: a socket is cheap and a bench that
;could not be found is the whole problem being fixed here.
bench_beacon := sock_UdpListen(0, (*) => 0)
if !bench_beacon
	bench_say("no UDP socket - a real macro will have to be given this"
		. " address by hand")
SetTimer bench_sendBeacon, 2000

bench_window()
;Driven without a mouse, when something hands it a file of commands.
;
;That is how the bench itself gets checked by the same harness as everything
;else - and it is also how a scenario worth keeping gets kept: in a file you
;wrote, not in a dropdown of tests somebody else wrote for you.
bench_args()
return

;--- the window --------------------------------------------------------------

bench_window() {
	global BenchGui, bench_port, BENCH_FIELDS
	;UseTab belongs to the tab control and not to the window, which /Validate
	;cannot tell you - a wrong method name is a runtime lookup, so only running
	;it finds one
	local tabs

	BenchGui := Gui("+Resize", "Fleet bench - port " bench_port)
	BenchGui.OnEvent("Close", bench_close)
	BenchGui.SetFont("s8 cDefault Norm", "Tahoma")

	;w380 and not w420: the state line runs to sixty-odd characters and the
	;label beside it starts at 400, so the wider version overlapped it by
	;thirty-two pixels. Measured, after the first attempt did.
	BenchGui.Add("Text", "x16 y12 w380 vBenchState", "")
	;Not "mode": the bench always has its fake macros and real ones can always
	;join. The only choice is who coordinates them.
	BenchGui.Add("Text", "x400 y12 w78", "Coordinated by:")
	BenchGui.Add("DropDownList", "x482 y8 w128 vBenchCoordBy Choose1"
		, ["nobody", "a real Fleet.ahk", "this bench"]).OnEvent("Change", bench_coordChanged)

	;How a real macro gets in, on a row of its own.
	;
	;The same gesture as the fleet's own Accept new macros, because it is the
	;same door - and until it was a button, letting a real macro into the bench
	;meant knowing to type "accept" into a console. The line beside it says what
	;the door is doing, because an open door is the one state of this tool that
	;can reach a macro you care about.
	BenchGui.Add("Button", "x16 y32 w150 h24 vBenchAccept", "Accept new macros")
		.OnEvent("Click", bench_acceptClick)
	BenchGui.SetFont("c808080")
	BenchGui.Add("Text", "x174 y38 w436 vBenchDoor", "")
	BenchGui.SetFont("cDefault")

	BenchGui.SetFont("s8 cDefault Bold", "Tahoma")
	BenchGui.Add("GroupBox", "x8 y68 w602 h206", "Pretend macros")
	BenchGui.SetFont("s8 cDefault Norm", "Tahoma")
	;Kind first after the row, because it is what decides whether a command can
	;act on that seat at all: a fake one you drive, a real one you only send to.
	BenchGui.Add("ListView", "x16 y86 w420 h178 -Multi vBenchSeats"
		, ["Row", "Kind", "Name", "Role", "State", "Said", "Told"])
	BenchGui.Add("Button", "x444 y86 w160 h24", "Add a macro")
		.OnEvent("Click", bench_addSeat)
	BenchGui.Add("Button", "x444 y114 w160 h24", "Remove this one")
		.OnEvent("Click", bench_removeSeat)
	BenchGui.Add("Button", "x444 y150 w160 h24", "Connect this one")
		.OnEvent("Click", bench_connectOne)
	BenchGui.Add("Button", "x444 y178 w160 h24", "Disconnect this one")
		.OnEvent("Click", bench_disconnectOne)
	BenchGui.Add("Button", "x444 y214 w160 h24", "Connect them all")
		.OnEvent("Click", bench_connectAll)
	BenchGui.Add("Button", "x444 y242 w160 h24", "Disconnect them all")
		.OnEvent("Click", bench_disconnectAll)

	;Two ways to drive it. By hand is for finding out what happens; a script is
	;for finding out again, and for being handed a list of tests to run.
	tabs := BenchGui.Add("Tab3", "x8 y280 w602 h164 vBenchTabs", ["By hand", "Script"])

	tabs.UseTab(1)
	BenchGui.Add("Text", "x20 y314 w70", "Farming:")
	BenchGui.Add("DropDownList", "x94 y310 w150 vBenchField Choose1", BENCH_FIELDS)
	BenchGui.Add("Button", "x252 y309 w120 h22", "Say the field")
		.OnEvent("Click", bench_sayField)
	BenchGui.SetFont("c808080")
	;measured rather than assumed: at this width the line wraps to two, so it
	;reaches y334 and the row below starts at y338. The first attempt at this
	;panel overlapped an edit box by two pixels.
	BenchGui.Add("Text", "x380 y308 w216"
		, "A main saying this is what sends every fuzzy and tad after it.")
	BenchGui.SetFont("cDefault")

	BenchGui.Add("Text", "x20 y342 w70", "In server:")
	BenchGui.Add("Edit", "x94 y338 w150 h18 vBenchServer", "main")
	BenchGui.Add("Button", "x252 y337 w120 h22", "Say the server")
		.OnEvent("Click", bench_sayServer)
	BenchGui.Add("Text", "x380 y342 w48", "Config:")
	BenchGui.Add("Edit", "x430 y338 w44 h18 Number vBenchCv", "0")
	BenchGui.Add("Text", "x480 y342 w18", "by")
	BenchGui.Add("Edit", "x500 y338 w34 h18 Number vBenchCby", "0")
	BenchGui.Add("Button", "x540 y337 w56 h22", "Beat")
		.OnEvent("Click", bench_sayBeat)

	BenchGui.Add("Text", "x20 y370 w70", "Raw frame:")
	BenchGui.Add("Edit", "x94 y366 w384 h18 vBenchRaw", "")
	BenchGui.Add("Button", "x484 y365 w112 h22", "Send it")
		.OnEvent("Click", bench_sendRaw)
	BenchGui.Add("Button", "x484 y394 w112 h22", "Leave the fleet")
		.OnEvent("Click", bench_sayLeave)
	BenchGui.Add("Button", "x252 y394 w220 h22 vBenchCoord", "Start a coordinator")
		.OnEvent("Click", bench_coordToggle)
	BenchGui.SetFont("c808080")
	BenchGui.Add("Text", "x20 y396 w224"
		, "Anything the protocol can carry, so`nnothing here needs updating.")
	BenchGui.SetFont("cDefault")

	tabs.UseTab(2)
	BenchGui.SetFont("s8", "Consolas")
	BenchGui.Add("Edit", "x20 y306 w432 h128 +Multi -Wrap +VScroll vBenchScript"
		, bench_reference())
	BenchGui.SetFont("s8 cDefault Norm", "Tahoma")
	BenchGui.Add("Button", "x462 y306 w134 h24", "Run")
		.OnEvent("Click", bench_runScript)
	BenchGui.Add("Button", "x462 y334 w134 h24", "Stop")
		.OnEvent("Click", bench_stopScript)
	BenchGui.Add("Button", "x462 y368 w134 h24", "Commands")
		.OnEvent("Click", bench_commands)
	BenchGui.Add("Button", "x462 y396 w134 h24", "Empty the box")
		.OnEvent("Click", bench_clearScript)
	tabs.UseTab()

	BenchGui.SetFont("s8", "Consolas")
	BenchGui.Add("Edit", "x8 y452 w602 h154 ReadOnly -Wrap +VScroll vBenchLog", "")
	BenchGui.SetFont("s8 cDefault Norm", "Tahoma")
	BenchGui.Add("Button", "x8 y614 w100 h26", "Clear the log")
		.OnEvent("Click", bench_clearLog)
	;the free middle of the bottom row, beside the other two things that are
	;about the session rather than about one macro
	BenchGui.Add("Button", "x118 y614 w260 h26", "Save what just happened")
		.OnEvent("Click", bench_saveRecording)
	BenchGui.Add("Button", "x510 y614 w100 h26", "Close").OnEvent("Click", bench_close)

	bench_loadRoster()
	bench_drawSeats()
bench_say("bench ready on port " bench_port ", secret `"" BENCH_SECRET "`"")
bench_say("to let a real macro in: accept - and set its Fleet port to "
	. bench_port ", or run: port 47600")
	bench_say("point a macro at this port in Fleet settings, Advanced")
	SetTimer bench_tick, 1000
	SetTimer bench_beat, 10000
	SetTimer bench_step, 100
	BenchGui.Show("w618 h650")
}

;A file of commands as the first argument is loaded into the box and run.
;/quiet makes the run answer on standard output and exit when it finishes,
;which is the shape the other self-tests already answer in.
bench_args() {
	global BenchGui
	local path := "", text := "", a

	for _, a in A_Args
		if (SubStr(a, 1, 1) != "/")
			path := a
	if ((path = "") || !FileExist(path))
		return 0
	try text := FileRead(path, "UTF-8")
	if (text = "")
		return 0
	BenchGui["BenchScript"].Value := text
	bench_say("running " path)
	;A run driven from outside has to end by itself, pass or hang. Killing the
	;ssh connection that started it does not kill it - that has already left a
	;process on the test machine which then interfered with a later run.
	if bench_quiet()
		SetTimer bench_giveUp, -90000
	bench_runScript()
	return 1
}

;The script never finished. Said out loud and then gone, because a bench left
;holding a port is the next run's failure and nobody would connect the two.
bench_giveUp() {
	global bench_pc

	if !bench_pc
		return 0
	bench_say("--- gave up: still on line " bench_pc " after 90 seconds ---")
	FileAppend "FAIL`n", "*"
	ExitApp 1
}

bench_quiet() {
	local a

	for _, a in A_Args
		if (a = "/quiet")
			return 1
	return 0
}

bench_close(*) {
	global BenchGui

	SetTimer bench_tick, 0
	SetTimer bench_beat, 0
	SetTimer bench_step, 0
	bench_disconnectAll()
	bench_endCoord()
	if (IsSet(BenchGui) && IsObject(BenchGui))
		BenchGui.Destroy(), BenchGui := ""
	ExitApp 0
}

;Once a second: the state line, and the seat list if anything moved.
bench_tick() {
	global BenchGui, bench_port, bench_coord, bench_listener, bench_term
	local faults

	if !(IsSet(BenchGui) && IsObject(BenchGui))
		return
	faults := bench_faultWord()
	try BenchGui["BenchState"].Text := (faults != "")
		;first and in capitals, because an hour spent chasing a fault you asked
		;for yourself is how this feature costs more than it gives
		? "FAULTS ON: " faults " - port " bench_port " - " bench_coordWord()
		: "Port " bench_port " - "
			. bench_coordWord() " - " bench_fakeCount() " fake, "
			. bench_realCount() " real, " bench_connectedCount() " connected"
	try BenchGui["BenchCoord"].Text := bench_coordsRunning()
		? "Stop the coordinator"
		: "Start a coordinator"
	bench_doorLine()
	bench_drawSeats()
}

;One seat, built in one place.
;
;Three places used to write this object out by hand, and when a second socket
;was added to it two of them were not updated - so a seat loaded from the
;roster file had no "back" property and the first frame aimed at it brought the
;bench down. One constructor is the fix for the fault and for its cause.
bench_newSeat(row, name, role, kind := "fake", socket := 0, back := 0) {
	return { row: row, name: name, role: StrLower(role), kind: kind
		, socket: socket, back: back, said: "", told: "", heard: [] }
}

bench_connectedCount() {
	global bench_seats
	local r, seat, n := 0

	for r, seat in bench_seats
		if bench_wired(seat)
			n++
	return n
}
bench_fakeCount() {
	global bench_seats
	local r, seat, n := 0

	for r, seat in bench_seats
		if (seat.kind = "fake")
			n++
	return n
}
bench_realCount() {
	global bench_seats
	local r, seat, n := 0

	for r, seat in bench_seats
		if (seat.kind = "real")
			n++
	return n
}

;Who is coordinating, in words, and honest about the gap between what was asked
;for and what is actually running.
bench_coordWord() {
	global bench_coord, bench_listener, bench_term, bench_coordRow
	local n

	if (bench_coord = "bench")
		return bench_listener
			? "this bench is coordinating for row " bench_coordRow
				. ", term " bench_term
			: "this bench should be coordinating but is not listening"
	if (bench_coord = "real") {
		;the count, not one pid: two at once is a state you can ask for and the
		;one worth seeing on the line that says what is going on
		n := bench_coordsRunning()
		if !n
			return "a real Fleet.ahk was asked for and is not running"
		return (n > 1)
			? n " real coordinators are running at once - a split brain"
			: "a real Fleet.ahk is coordinating for row " bench_coordRow
	}
	return "nobody is coordinating"
}

;--- the pretend macros ------------------------------------------------------

;The bench writes its own roster, which is also how a macro under test gets a
;row to claim: add a seat here, and the coordinator admits that row.
bench_loadRoster() {
	global bench_seats, BENCH_ROSTER
	local rows, r, e

	rows := roster_Load(BENCH_ROSTER)
	if !rows.Count {
		;row one is the main, because a fleet with no main has nothing to
		;follow, and following is the first thing anybody wants to watch
		rows[1] := { row: 1, name: "bench main", role: "main", user: ""
			, machine: A_ComputerName }
		rows[2] := { row: 2, name: "bench fuzzy", role: "fuzzy", user: ""
			, machine: A_ComputerName }
		roster_Save(BENCH_ROSTER, rows, 1, 1)
	}
	for r, e in rows
		if !bench_seats.Has(r)
			bench_seats[r] := bench_newSeat(r, e.name, e.role)
	return 1
}

bench_drawSeats() {
	global BenchGui, bench_seats
	local keys := [], r, seat, pick

	if !(IsSet(BenchGui) && IsObject(BenchGui))
		return
	;the selection has to survive a redraw, or every tick would lose it and
	;none of the buttons would ever act on what you picked
	pick := bench_selectedRow()
	for r, _ in bench_seats
		keys.Push(r)
	roster_Sort(keys)
	BenchGui["BenchSeats"].Delete()
	for _, r in keys {
		seat := bench_seats[r]
		BenchGui["BenchSeats"].Add(, r, seat.kind, seat.name, seat.role
			, bench_wired(seat) ? "connected" : "-", seat.said
			, seat.told != "" ? seat.told : "-")
	}
	for _, r in keys
		if (r = pick)
			BenchGui["BenchSeats"].Modify(A_Index, "Select Focus")
	Loop 7
		BenchGui["BenchSeats"].ModifyCol(A_Index, "AutoHdr")
	return 1
}

bench_selectedRow() {
	global BenchGui, bench_seats
	local at := 0, keys := [], r

	try at := BenchGui["BenchSeats"].GetNext()
	if !at
		return 0
	for r, _ in bench_seats
		keys.Push(r)
	roster_Sort(keys)
	return (at <= keys.Length) ? keys[at] : 0
}

bench_addSeat(*) {
	global bench_seats, BENCH_ROSTER
	local rows, row, name, role

	name := bench_ask("Name for the new pretend macro", "bench " (bench_seats.Count + 1))
    if (name = "")
		return
	role := bench_ask("Role - main, fuzzy, tad, guid or atk", "fuzzy")
	if (role = "")
		return
	rows := roster_Load(BENCH_ROSTER)
	row := 1
	for r, _ in rows
		if (r >= row)
			row := r + 1
	rows[row] := { row: row, name: name, role: StrLower(role), user: ""
		, machine: A_ComputerName }
	;the next version, because the coordinator compares them - the bench has to
	;speak the protocol properly or it is testing something else
	roster_Save(BENCH_ROSTER, rows, bench_rosterVersion() + 1, 1)
	bench_seats[row] := bench_newSeat(row, name, role)
	bench_say("added row " row " (" name ", " role ")")
	bench_drawSeats()
}

bench_removeSeat(*) {
	global bench_seats, BENCH_ROSTER
	local row := bench_selectedRow(), rows

	if !row
		return
	bench_disconnectRow(row)
	rows := roster_Load(BENCH_ROSTER)
	rows.Delete(row)
	roster_Save(BENCH_ROSTER, rows, bench_rosterVersion() + 1, 1)
	bench_seats.Delete(row)
	bench_say("removed row " row)
	bench_drawSeats()
}

bench_rosterVersion() {
	global BENCH_ROSTER

	return fleet_ConfigVersion(BENCH_ROSTER).version
}

;A one-line prompt. InputBox rather than a window of its own: this is asked
;twice in the life of a bench session.
bench_ask(prompt, preset) {
	local answer := InputBox(prompt, "Fleet bench", "w320 h130", preset)

	return (answer.Result = "OK") ? Trim(answer.Value) : ""
}

;These four say the command they mean rather than doing the thing, so a click
;lands in the recording exactly as if it had been typed.
bench_connectOne(*) {
	local row := bench_selectedRow()

	if row
		bench_do("connect " row)
}
bench_disconnectOne(*) {
	local row := bench_selectedRow()

	if row
		bench_do("disconnect " row)
}
bench_connectAll(*) {
	bench_do("connect all")
}
bench_disconnectAll(*) {
	bench_do("disconnect all")
}
;and the work itself, which the commands reach
bench_connectEvery() {
	global bench_seats
	local r

	for r, _ in bench_seats
		bench_connectRow(r)
}
bench_disconnectEvery() {
	global bench_seats
	local r

	for r, _ in bench_seats
		bench_disconnectRow(r)
}

bench_connectRow(row) {
	global bench_seats, bench_port
	local seat

	if (!row || !bench_seats.Has(row))
		return 0
	seat := bench_seats[row]
	if seat.socket
		return 0
	;with the handshake a real macro makes - see FleetSeal.ahk
	seat.socket := fleet_Dial("127.0.0.1", bench_port, bench_onSocket)
	if !seat.socket {
		bench_say("row " row " could not open a socket")
		return 0
	}
	bench_bySocket[seat.socket] := row
	bench_say("row " row " connecting")
	bench_drawSeats()
	return 1
}

bench_disconnectRow(row) {
	global bench_seats, bench_bySocket
	local seat

	if (!row || !bench_seats.Has(row))
		return 0
	seat := bench_seats[row]
	if !seat.socket
		return 0
	bench_bySocket.Delete(seat.socket)
	sock_Close(seat.socket)
	seat.socket := 0
	bench_say("row " row " disconnected")
	bench_drawSeats()
	return 1
}

;--- the wire ----------------------------------------------------------------

bench_onSocket(s, event, data) {
	global bench_bySocket, bench_seats
	local row := bench_bySocket.Has(s) ? bench_bySocket[s] : 0

	if (event = "connect") {
		if (data != "") {
			bench_say("row " row " could not connect: error " data)
			bench_disconnectRow(row)
			return
		}
		bench_send(row, fleet_Frame("HELLO", Map("row", row
			, "secret", BENCH_SECRET, "machine", A_ComputerName)))
		return
	}
	if (event = "close") {
		bench_say("row " row " was closed by the other end")
		if (row && bench_seats.Has(row)) {
			bench_bySocket.Delete(s)
			bench_seats[row].socket := 0
		}
		bench_drawSeats()
		return
	}
	if (event != "line")
		return
	bench_logFrame(row, "<-", data)
	bench_answer(row, data)
}

;What a pretend macro does with what it is told.
;
;The rule is that it reacts the way a real macro reacts on the protocol, and
;decides nothing on its own. Both halves matter. Without the first, the test is
;not faithful - a seat that never answers a ping is timed as unreachable, and
;one that ignores a BYE goes on looking connected after it has been thrown out.
;Without the second you could no longer tell what you caused from what the
;bench did, which is the whole value of driving it by hand.
;
;So: answer a ping, obey a refusal, remember an order. Never report a field,
;never leave, never stand for coordinator - those are yours to press.
bench_answer(row, line) {
	global bench_seats
	local frame := fleet_Parse(line), seat

	if !frame
		return 0
	if !bench_seats.Has(row)
		return 0
	seat := bench_seats[row]
	bench_heard(row, frame)
	switch frame.verb {
		case "PING":
			return bench_send(row, fleet_Frame("ACK", Map("id", fleet_Field(frame, "id"))))
		case "GOTO":
			;the thing you are watching for when the real macro is the main, so
			;it goes in the seat list rather than only scrolling past in the log
			seat.told := fleet_Field(frame, "field")
			bench_drawSeats()
		case "BYE":
			bench_say("row " row " was refused: " fleet_Field(frame, "why")
				. (fleet_Field(frame, "final", "") != "" 
					? " (final=" fleet_Field(frame, "final") ")" : ""))
			bench_disconnectRow(row)
	}
	return 1
}

;A real macro beats every ten seconds, and a bench seat that does not is only
;alive by accident - the coordinator's own ping happens to refresh it. Left
;that way, a seat would be written off as quiet the moment pinging stopped,
;and nothing about that would be the fault being tested.
bench_beat() {
	global bench_seats, bench_term, bench_listener, bench_coordRow
	local r, seat

	;A fake macro's beat says it is alive. The bench's own, when it is the
	;coordinator, says who is in charge and on which term - the frame a macro's
	;whole failover decision turns on.
	;
	;Both go out, to different sockets: a fake seat gets the macro's beat, a
	;real one gets the coordinator's. Which is the point of the two kinds living
	;in one list.
	for r, seat in bench_seats {
		;as the macro: a fake seat saying it is alive
		if seat.socket
			bench_out(seat.socket, r, fleet_Frame("HEARTBEAT"))
		;as the coordinator: who is in charge and on which term, which is the
		;frame a macro's whole failover decision turns on. It goes to every seat
		;the bench is coordinating, fake ones included - a fake seat connected to
		;the bench is a macro whose coordinator this is.
		if (bench_listener && seat.back)
			bench_out(seat.back, r, fleet_Frame("HEARTBEAT"
				, Map("term", bench_term, "row", bench_coordRow
				, "mandate", bench_coordRow, "at", nowUnix())))
	}
	return 1
}

;Speak AS that macro: out of the socket the bench opened pretending to be it.
bench_send(row, line) {
	global bench_seats

	if (!row || !bench_seats.Has(row) || !bench_seats[row].socket)
		return 0
	return bench_out(bench_seats[row].socket, row, line)
}

;Speak TO that macro, as its coordinator: out of the accepted socket.
;
;A separate function because the same frame means opposite things on the two
;sockets. GOTO sent as a macro is a macro giving its coordinator an order,
;which is nonsense; sent as the coordinator it is the order a resident acts
;on. They used to share one call and the wrong one was being used for every
;coordinator verb aimed at a fake seat.
bench_sendBack(row, line) {
	global bench_seats

	if (!row || !bench_seats.Has(row) || !bench_seats[row].back) {
		bench_say("? row " row " has no connection the coordinator can answer on")
		return 0
	}
	return bench_out(bench_seats[row].back, row, line)
}

;Connected at all, either way round.
bench_wired(seat) {
	return seat.socket || seat.back
}

;--- the one way out --------------------------------------------------------
;
;Every frame the bench sends leaves through here. It had eight separate calls to
;sock_SendLine, which was fine until something had to apply to all of them -
;and breaking frames on purpose has to apply to all of them or it proves
;nothing about the ones it misses.

;A frame going out, with whatever faults are switched on.
;
;Order matters: a dropped frame is never garbled, a garbled one is never held.
;Each fault is logged with what it did to which frame, because an unexplained
;missing frame while you are debugging something else is worse than the bug you
;came for.
bench_out(s, row, line) {
	global bench_faultDrop, bench_faultCut, bench_faultReorder, bench_faultDelay
	global bench_held
	local cut

	if !s
		return 0
	if bench_dice(bench_faultDrop) {
		bench_logFrame(row, "x>", "DROPPED " line)
		;the caller is told it went: that is the whole point of losing a frame
		return 1
	}
	if bench_dice(bench_faultCut) {
		;Cut in half and still ended properly: sock_SendLine adds the newline
		;itself and there is no way to ask it not to.
		;
		;Which means the half that arrives is often a VALID frame carrying a
		;truncated value - GOTO field=Mountain%20Top becomes GOTO field=M, a
		;perfectly good order to a field that does not exist. That is the hazard
		;worth seeing, and it is not the one I expected to see: the parser is
		;right to accept it, and nothing downstream checks that a field name is
		;a field name.
		cut := SubStr(line, 1, Max(1, StrLen(line) // 2))
		bench_logFrame(row, "~>", "CUT IN HALF " cut)
		return bench_outNow(s, row, cut, 0)
	}
	if (bench_dice(bench_faultReorder) && !bench_held.Has(s)) {
		bench_held[s] := { row: row, line: line }
		bench_logFrame(row, "o>", "HELD BACK, to follow the next one: " line)
		;never held for ever: if nothing else is sent to this socket the frame
		;still goes, two seconds late
		SetTimer bench_flushHeld, -2000
		return 1
	}
	if bench_faultDelay {
		bench_logFrame(row, "->", "HELD " bench_faultDelay "ms " line)
		;straight to the send, not back through here: a frame that rolled the
		;dice once must not roll them again and come back dropped
		SetTimer () => bench_outNow(s, row, line, 1), -Min(bench_faultDelay, 10000)
		return 1
	}
	return bench_outNow(s, row, line, 1)
}

;The send itself, with no dice. flush says whether a frame held back for the
;reorder should follow this one out, which is what makes the two arrive the
;wrong way round.
bench_outNow(s, row, line, flush) {
	global bench_held
	local out, held

	if !s
		return 0
	bench_logFrame(row, "->", line)
	out := sock_SendLine(s, line)
	if (flush && bench_held.Has(s)) {
		held := bench_held[s]
		bench_held.Delete(s)
		bench_logFrame(held.row, "->", "OUT OF ORDER " held.line)
		sock_SendLine(s, held.line)
	}
	return out
}

;Whatever is still being held, sent. A frame kept back waiting for a second one
;that never came would otherwise be a frame the bench swallowed.
bench_flushHeld() {
	global bench_held
	local s, held

	for s, held in bench_held.Clone() {
		bench_held.Delete(s)
		bench_logFrame(held.row, "->", "OUT OF ORDER, nothing followed it: " held.line)
		try sock_SendLine(s, held.line)
	}
}

;A percentage, rolled. Nought never fires and a hundred always does, which is
;what makes a test of this writable at all: "drop 100" is a certainty.
bench_dice(pct) {
	if (pct <= 0)
		return 0
	if (pct >= 100)
		return 1
	return (Random(1, 100) <= pct)
}

;What is switched on, in words, or "" when nothing is.
bench_faultWord() {
	global bench_faultDrop, bench_faultCut, bench_faultReorder, bench_faultDelay
	local out := ""

	if bench_faultDrop
		out .= (out = "" ? "" : ", ") "dropping " bench_faultDrop "%"
	if bench_faultCut
		out .= (out = "" ? "" : ", ") "cutting " bench_faultCut "%"
	if bench_faultReorder
		out .= (out = "" ? "" : ", ") "reordering " bench_faultReorder "%"
	if bench_faultDelay
		out .= (out = "" ? "" : ", ") "holding every frame " bench_faultDelay "ms"
	return out
}

;drop|cut|reorder <per cent>, delay <ms>, faults off, faults
;
;One setting for both directions. A frame the bench sends as a macro and one it
;sends as the coordinator are equally worth losing, and naming the direction
;would double the commands before anybody had asked for it.
bench_doFault(verb, rest) {
	global bench_faultDrop, bench_faultCut, bench_faultReorder, bench_faultDelay
	local n := fleet_Num(rest), word

	if (verb = "faults") {
		if (StrLower(rest) = "off") {
			bench_faultDrop := 0, bench_faultCut := 0
			bench_faultReorder := 0, bench_faultDelay := 0
			bench_flushHeld()
			bench_say("faults off - the wire is honest again")
			return 1
		}
		word := bench_faultWord()
		bench_say((word = "") ? "no faults - the wire is honest" : "faults: " word)
		return 1
	}
	if (verb = "delay") {
		bench_faultDelay := Max(0, Min(n, 10000))
		bench_say("holding every frame " bench_faultDelay "ms"
			. ((n > 10000) ? " - ten seconds is the most, a queue has to drain" : ""))
		return 1
	}
	n := Max(0, Min(n, 100))
	if (verb = "drop")
		bench_faultDrop := n
	else if (verb = "cut")
		bench_faultCut := n
	else
		bench_faultReorder := n
	bench_say(verb " " n "% of frames, both directions")
	return 1
}

;--- saying things -----------------------------------------------------------

;The buttons, each saying the command it means. Routed rather than acting,
;so a click can be recorded and replayed - and so the console and the window
;cannot drift into doing different things.
bench_sayField(*) {
	global BenchGui
	local row := bench_selectedRow()

	if !bench_ready(row)
		return
	bench_do("field " row " " BenchGui["BenchField"].Text)
}

bench_sayServer(*) {
	global BenchGui
	local row := bench_selectedRow(), server

	if !bench_ready(row)
		return
	server := Trim(BenchGui["BenchServer"].Value)
	if (server = "")
		return
	bench_do("server " row " " server)
}

;A heartbeat carrying whichever configuration version you say this macro holds,
;which is how the stale-copy case is staged without unplugging anything.
bench_sayBeat(*) {
	global BenchGui
	local row := bench_selectedRow()

	if !bench_ready(row)
		return
	bench_do("beat " row " " BenchGui["BenchCv"].Value
		. " " BenchGui["BenchCby"].Value)
}

bench_sayLeave(*) {
	local row := bench_selectedRow()

	if !bench_ready(row)
		return
	bench_do("leave " row)
}

bench_sendRaw(*) {
	global BenchGui
	local row := bench_selectedRow(), raw := Trim(BenchGui["BenchRaw"].Value)

	if (!bench_ready(row) || (raw = ""))
		return
	bench_do("send " row " " raw)
}

bench_ready(row) {
	return bench_drivable(row)
}

;--- the coordinator --------------------------------------------------------

;The real one, on the bench's port and reading the bench's roster. Not a
;pretend coordinator: the point is to test against the process that will
;actually be running.
bench_coordToggle(*) {
	global bench_coordRow

	if bench_coordsRunning() {
		bench_do("coordinator stop")
		return
	}
	bench_do("coordinator " bench_coordRow " real")
}

;The port a coordinator this bench starts should take.
;
;Found by binding and letting go, because a real Fleet.ahk that cannot have
;the port gives up quietly after five seconds of retrying and the bench would
;be left saying a coordinator was asked for and is not running, with no reason
;beside it. A port named by hand is honoured whatever is on it - somebody who
;typed a number wants that number, and the coordinator's own log will say so.
bench_pickPort() {
	global BENCH_PORTS, bench_port, bench_portForced
	local p, s

	if bench_portForced
		return bench_port
	for _, p in BENCH_PORTS {
		if (s := sock_Listen(p, (*) => 0, 1)) {
			sock_Close(s)
			bench_port := p
			return p
		}
	}
	bench_say("every port is taken - starting a coordinator on " bench_port
		. " anyway, and it will say so itself")
	return bench_port
}

;How many coordinators this bench started are still alive. Asked by the state
;line and by the button, so "is one running" is decided once.
bench_coordsRunning() {
	global bench_coordPids
	local pid, n := 0

	for _, pid in bench_coordPids
		if (pid && ProcessExist(pid))
			n++
	return n
}

;Start a real coordinator, on behalf of a row.
;
;row is both the row it reports as running it and the row it takes orders
;from, so the bench's seat of that number can open its door and hand the job
;on - which is how any seat in the bench gets to be the one coordinating.
;
;keep leaves whatever was already running. Two coordinators at once is the
;split brain: on one machine the second is refused the port, which is itself
;worth watching, and the term is what is supposed to settle it between two
;machines. Nothing has ever tested either.
bench_startCoord(row := 0, keep := 0) {
	global bench_coordPids, bench_coordRow, bench_port, bench_term
	global BENCH_SECRET, BENCH_ROSTER, BENCH_FLEET_ID
	local pid := 0

	if row
		bench_coordRow := row
	if !keep
		bench_endCoord()
	try
		Run '"' A_AhkPath '" /script "' A_ScriptDir '\Fleet.ahk" ' bench_pickPort()
			. ' "' BENCH_SECRET '" ' bench_term ' ' bench_coordRow
			. ' "' BENCH_ROSTER '" "' BENCH_FLEET_ID '" ' bench_coordRow
			;and what to call itself in a join window, so a real macro about to
			;bind is told this is the bench and not its own fleet
			. ' "the Natro Macro test bench"'
			, , "Hide", &pid
	catch as e {
		bench_say("could not start a coordinator: " e.Message)
		return 0
	}
	bench_coordPids.Push(pid)
	bench_say("coordinator started, pid " pid ", term " bench_term
		. ", on behalf of row " bench_coordRow
		. (keep ? " - BESIDE the last one, which is a split brain" : "")
		. " - its log is beside the bench roster")
	return 1
}

;Every one of them, because keep means there can be more than one and a
;coordinator left holding the port is the next run's failure.
bench_endCoord() {
	global bench_coordPids
	local pid, n := 0

	for _, pid in bench_coordPids {
		if (pid && ProcessExist(pid)) {
			try ProcessClose(pid)
			bench_say("coordinator " pid " stopped")
			n++
		}
	}
	bench_coordPids := []
	return n
}

;--- being the coordinator --------------------------------------------------
;
;Being the coordinator is the only way to put a real macro's own share of the
;work under any pressure. Everything it does for itself - keeping a replica of
;the configuration, refusing to write a worse one over a better, handing a
;better one up, noticing the coordinator has gone and standing for the job -
;happens in reaction to frames it is sent, and nothing else can send it a wrong
;one. The self-test cannot: it speaks the protocol by hand rather than driving
;a macro.
;
;A real macro that connects becomes a seat of kind "real" beside the fakes, so
;the same table, the same log and the same expect cover both.

;The word a script used, as one of the three the choice allows.
bench_coordWord2(rest) {
	local w := StrLower(Trim(rest))

	if ((w = "bench") || (w = "this bench") || (w = "me"))
		return "bench"
	if ((w = "real") || (w = "fleet.ahk") || (w = "fleet"))
		return "real"
	return "none"
}

bench_coordChanged(*) {
	global BenchGui

	;Through the command, so changing the dropdown is recorded like everything
	;else.
	;
	;It cannot loop, and not because of anything AutoHotkey promises about
	;whether setting a Value fires Change - measured, it does when something
	;outside sets it. It cannot loop because bench_setCoord returns at once when
	;the answer has not changed, which is a guarantee in this file rather than
	;in the language.
	bench_do("coordinatedby "
		. ["none", "real", "bench"][BenchGui["BenchCoordBy"].Value])
}

;Only one thing can hold the port, so choosing takes the other down. The fake
;macros are left alone deliberately: they reconnect to whoever is listening,
;which is what a macro does when a coordinator changes hands, and watching them
;do it is half of what this is for.
bench_setCoord(which) {
	global bench_coord, BenchGui, bench_port

	if (bench_coord = which)
		return 0
	bench_coord := which
	try BenchGui["BenchCoordBy"].Value := (which = "bench") ? 3
		: ((which = "real") ? 2 : 1)
	if (which != "bench")
		bench_stopListening()
	if (which != "real")
		bench_endCoord()
	if (which = "bench")
		bench_listen()
	else if (which = "real")
		bench_startCoord()
	else
		bench_say("nobody is coordinating - the fakes will fail to connect")
	bench_drawSeats()
	return 1
}

;Exclusive, like the real coordinator's own listen. If a real one already has
;the port, this says so rather than quietly listening alongside it and
;splitting whatever connects.
bench_listen() {
	global bench_listener, bench_port, bench_coord, bench_portForced, BENCH_PORTS
	local try_, p

	bench_coord := "bench"
	try BenchGui["BenchCoordBy"].Value := 3
	if bench_listener
		return 0
	;a port named by hand is the only one tried: somebody who typed a number
	;wants that number, and silently landing on another would be worse than
	;failing
	try_ := bench_portForced ? [bench_port] : BENCH_PORTS
	for _, p in try_ {
		if (bench_listener := sock_Listen(p, bench_onServer, 1)) {
			bench_port := p
			break
		}
		bench_say("could not listen on " p
			. ((p = 47600) ? " - the real fleet's port, so something else has it"
				: " - something else has it")
			. (sock_lastError != "" ? " (" sock_lastError ")" : ""))
	}
	if !bench_listener
		return 0
	bench_say("listening on " bench_port " as the coordinator"
		. ((bench_port = 47600)
			? " - the fleet's own port, so a real macro finds this bench with"
				" nothing changed on it"
			: " - a real macro will not find this unless its Fleet port is set to "
				. bench_port))
	;Said every time, because it is the one way this tool can do harm. A real
	;macro pointed here writes the bench's configuration into its own files -
	;the mark on it stops that configuration ever beating a real one, but the
	;macro will still be carrying it until the real fleet overwrites it.
	bench_say("a real macro that joins will replicate THIS configuration;"
		. " it is marked as the bench's, so it can never win against a real one")
	return 1
}

;--- being found, and letting a real macro in --------------------------------
;
;A real macro finds a fleet by hearing its beacon and walks in through the
;binding door. Until this, the bench had neither: joining it meant typing a
;port and an address into the macro's advanced settings, which is precisely the
;thing binding exists to avoid and which nobody would have found on their own.
;So the bench beacons like a coordinator and binds like one.

;Shout where this bench is. The label is the point of difference and it is not
;decoration: it is what the join window repeats back to whoever is about to
;press the button. On your own machine a bench fleet is otherwise
;indistinguishable from the real one - same host name, same kind of account
;count, same open door - and joining it takes that macro out of its fleet until
;it is set up again.
bench_sendBeacon() {
	global bench_beacon, bench_port, bench_term, bench_seats, bench_bindUntil
	global bench_listener, BENCH_SECRET, BENCH_FLEET_ID
	local open

	;only while the bench is the one coordinating. A Fleet.ahk it started does
	;its own beaconing, and two beacons for one fleet are two answers to one
	;question.
	if (!bench_beacon || !bench_listener)
		return 0
	open := (nowUnix() < bench_bindUntil) ? 1 : 0
	return sock_UdpSend(bench_beacon, "255.255.255.255", bench_port + 1
		, fleet_Frame("FLEET", Map("port", bench_port, "term", bench_term
			, "row", 1, "fid", BENCH_FLEET_ID, "open", open
			, "mac", fleet_BeaconMac(fleet_Key(BENCH_SECRET, BENCH_FLEET_ID)
				, BENCH_FLEET_ID, bench_port, bench_term, 1, open)
			, "host", A_ComputerName, "size", bench_seats.Count
			, "label", "the Natro Macro test bench")))
}

;accept [secs] - open the door, or shut it with 0.
;
;Routed by who is coordinating: the bench opens its own door, and a real
;Fleet.ahk is asked through the protocol by the seat that holds its mandate,
;which is the same path a macro's own Accept button takes.
bench_accept(rest) {
	global bench_bindUntil, bench_coord, bench_seats, bench_listener, bench_coordRow
	local secs := fleet_Num(rest)

	if (rest = "")
		secs := 120
	if (bench_coord = "real") {
		if (!bench_seats.Has(bench_coordRow)
			|| !bench_seats[bench_coordRow].socket) {
			bench_say("? the real coordinator takes orders from row "
				. bench_coordRow " - run: seat " bench_coordRow
				. " main mandate, then connect " bench_coordRow)
			return 0
		}
		bench_send(bench_coordRow, fleet_Frame("OPEN", Map("secs", secs)))
		;mirrored locally so the button can count down. It is what was asked for
		;rather than what the coordinator did - it clamps to between ten seconds
		;and five minutes - and its own log is the authority either way.
		bench_bindUntil := (secs > 0) ? (nowUnix() + Min(Max(secs, 10), 300)) : 0
		bench_say("asked the real coordinator to accept macros for " secs "s")
		return 1
	}
	if !bench_listener {
		bench_say("? nothing is coordinating here - run: listen")
		return 0
	}
	if (secs <= 0) {
		bench_bindUntil := 0
		bench_say("the door is shut")
		return 1
	}
	bench_bindUntil := nowUnix() + secs
	bench_say("accepting new macros for " secs "s - a real macro will now see"
		. " this bench in its own Set up this macro window")
	return 1
}

;A macro asking to be let in. The one frame that arrives without a secret,
;because handing the secret over is what binding is for.
;
;The row goes into the bench's own roster so the seat survives the macro
;reconnecting, and the bench's fleet identity goes back with the secret - that
;is what keeps this fleet's configuration in a folder of its own on that
;macro's disk, well away from the real fleet it also belongs to.
bench_onBind(s, frame) {
	global bench_seats, bench_bySocket, bench_bindUntil, bench_term
	global BENCH_SECRET, BENCH_FLEET_ID, BENCH_ROSTER
	local row, rows

	;any connection that proved the secret, seated or not: a fake seat asking is
	;how the bench's own self-check plays a newcomer
	if !fleet_SessionProven(s) {
		bench_say("refused a bind from a connection that has not proved the secret")
		bench_outNow(s, 0, fleet_Frame("BYE", Map("why", "type the code shown on the fleet's PC", "final", 0)), 0)
		return 0
	}
	if (nowUnix() > bench_bindUntil) {
		bench_say("refused a bind - the door is shut, run: accept")
		;not through the faults: this one is followed by nothing at all and the
		;macro is about to be dropped, so delaying it tests only the bench
		bench_outNow(s, 0, fleet_Frame("BYE"
			, Map("why", "the test bench is not accepting macros")), 0)
		return 0
	}
	rows := roster_Load(BENCH_ROSTER)
	row := bench_freeRow(rows, fleet_Field(frame, "user")
		, fleet_Field(frame, "machine"), fleet_Field(frame, "name"))
	rows[row] := { row: row, name: fleet_Field(frame, "name", "row " row)
		, role: fleet_Field(frame, "role", "guid")
		, user: fleet_Field(frame, "user", "")
		, machine: fleet_Field(frame, "machine", "") }
	roster_Save(BENCH_ROSTER, rows, bench_rosterVersion() + 1, 1, 1)
	bench_seats[row] := bench_newSeat(row, rows[row].name, rows[row].role
		, "real", 0, s)
	bench_seats[row].said := "just bound"
	bench_bySocket[s] := row
	bench_say("bound " rows[row].name " as row " row " of fleet " BENCH_FLEET_ID)
	;through the faults like everything else: a binding handover that goes
	;missing is a real thing to watch a macro cope with
	bench_out(s, row, fleet_Frame("BOUND", Map("row", row, "fid", BENCH_FLEET_ID)))
	bench_drawSeats()
	return 1
}

;The row this account already has, or the next free one. Same rule the real
;coordinator uses: one account is one row, so a macro set up twice lands back
;on its own seat instead of leaving a ghost behind.
bench_freeRow(rows, user, machine, name) {
	local r, e, best := 0

	if (user != "")
		for r, e in rows
			if (e.user = user)
				return r
	if ((machine != "") && (name != ""))
		for r, e in rows
			if ((e.machine = machine) && (e.name = name))
				return r
	for r, _ in rows
		if (r > best)
			best := r
	return best + 1
}

;port <n> - where the bench listens.
;
;Everything stops first. A listener and a beacon on the old port would keep
;answering macros that are no longer being told about, which is the one state
;harder to debug than nothing working at all.
;The button. Two minutes, and pressing it again shuts the door early - the
;same two gestures the fleet's own Accept new macros has, because it is the
;same door and somebody who has used one should not have to learn the other.
bench_acceptClick(*) {
	global bench_bindUntil

	bench_do((nowUnix() < bench_bindUntil) ? "accept 0" : "accept 120")
	bench_doorLine()
}

;What the door is doing, in the window. An open door is the one state of this
;tool that can reach a macro you care about, so it says so while it is open
;and counts down rather than leaving you to wonder.
bench_doorLine() {
	global BenchGui, bench_bindUntil, bench_coord, bench_port
	local left := bench_bindUntil - nowUnix()

	if !(IsSet(BenchGui) && IsObject(BenchGui))
		return
	try BenchGui["BenchAccept"].Text := (left > 0)
		? "Stop accepting (" Floor(left / 60) ":" Format("{:02}", Mod(left, 60)) ")"
		: "Accept new macros"
	;the second line opens with a dot. Two string literals side by side are one
	;string, but only inside brackets or after an operator - here the ternary had
	;already closed its own, so the bare line read as a new statement and the "?"
	;was left without its ":". nm-check.py cannot see this; /Validate can.
	try BenchGui["BenchDoor"].Text := (left > 0)
		? "Open. A real macro will now see this bench in its own Set up this"
			. " macro window, named as the test bench."
		: ((bench_coord = "none")
			? "Shut, and nothing is coordinating - choose who does, first."
			: "Shut. Open it to let a real macro join this bench on port "
				. bench_port ".")
}

bench_doPort(rest) {
	global bench_port, bench_coord, bench_portForced
	local want := fleet_Num(rest), was := bench_coord

	if ((want < 1024) || (want > 65535)) {
		bench_say("? port <1024-65535>, and 47600 is the real fleet's")
		return 0
	}
	bench_setCoord("none")
	bench_endCoord()
	bench_port := want, bench_portForced := 1
	bench_say("port is now " bench_port
		. ((want = 47600) ? " - the real fleet's, so a macro needs no changes"
			" and a real coordinator cannot run on this machine at the same time"
			: " - set the same port in the macro's Fleet advanced settings"))
	bench_state()
	if (was != "none")
		bench_say("nothing is coordinating any more - run: " ((was = "bench")
			? "listen" : "coordinatedby real"))
	return 1
}

bench_stopListening() {
	global bench_listener, bench_seats
	local r, seat

	if !bench_listener
		return 0
	;the accepted side only. A fake seat's own socket is this process pretending
	;to be a macro, and it closes itself when the listener goes.
	for r, seat in bench_seats
		if seat.back
			sock_Close(seat.back), seat.back := 0
	sock_Close(bench_listener)
	bench_listener := 0
	bench_say("stopped listening - a macro watching this should take over")
	bench_drawSeats()
	return 1
}

;A real macro arriving. Its row is whatever it claims, which is the point: the
;bench admits anybody, because refusing is a thing to test on purpose rather
;than a thing to do by default.
bench_onServer(s, event, data) {
	global bench_seats, bench_bySocket, bench_term
	local row := bench_bySocket.Has(s) ? bench_bySocket[s] : 0, frame

	if (event = "accept") {
		;asked to prove the bench's secret, as a real coordinator asks
		fleet_Serve(s, BENCH_FLEET_ID)
		bench_say("a macro connected, waiting for its HELLO")
		return
	}
	if (event = "close") {
		if (row && bench_seats.Has(row)) {
			bench_seats[row].back := 0
			bench_say("row " row " went away")
		}
		;a macro can go before its HELLO ever arrived, and a Map throws on
		;deleting a key it does not have
		if bench_bySocket.Has(s)
			bench_bySocket.Delete(s)
		bench_drawSeats()
		return
	}
	if (event != "line")
		return
	bench_logFrame(row, "<-", data)
	if !(frame := fleet_Parse(data))
		return
	if (frame.verb = "HELLO") {
		bench_onHello(s, frame)
		return
	}
	;the one frame that arrives before a macro has a row at all
	if (frame.verb = "BIND") {
		bench_onBind(s, frame)
		return
	}
	if (!row || !bench_seats.Has(row))
		return
	bench_heard(row, frame)
	;the two a macro reports about itself, shown where they can be seen rather
	;than only scrolling past
	if (frame.verb = "FIELD")
		bench_seats[row].said := "farming " fleet_Field(frame, "name")
	else if (frame.verb = "HEARTBEAT")
		bench_seats[row].said := "config v" fleet_Field(frame, "cv", "?")
			. " by " fleet_Field(frame, "cby", "?")
	else if (frame.verb = "SETROW")
		bench_seats[row].said := "handing up v" fleet_Field(frame, "v", "?")
	bench_drawSeats()
}

bench_onHello(s, frame) {
	global bench_seats, bench_bySocket, bench_term, BENCH_SECRET, BENCH_FLEET_ID
	local row := fleet_Num(fleet_Field(frame, "row"))

	;A macro of another fleet, which is what one looks like when it knocks on
	;this machine's loopback and the bench happens to be holding the port. The
	;bench admits anybody on the secret - refusing is a thing to test on purpose
	;rather than a thing to do by default - but admitting this one would have it
	;replicate the bench's configuration into its REAL fleet's folder, which is
	;the one thing this tool must never do. Turned away, and not finally: it has
	;done nothing wrong and its own fleet is somewhere else.
	if !fleet_SameFleet(fleet_Field(frame, "fid"), BENCH_FLEET_ID) {
		bench_say("row " row " belongs to fleet " fleet_Field(frame, "fid")
			. ", not to this bench - turned away so it keeps looking for its own."
			. " Press Accept new macros to let it join the bench instead.")
		;not through the faults: the socket closes on the next line, so a frame
		;held back here would never leave at all
		bench_outNow(s, row, fleet_Frame("BYE"
			, Map("why", "another fleet - this one is " BENCH_FLEET_ID
			, "final", 0)), 0)
		sock_Close(s)
		return 0
	}
	;The bench used to let in a macro with the wrong secret, saying so. It cannot
	;now: a macro that has not proved the secret cannot be sealed, and a real
	;macro would not believe a coordinator that let it in without the proof.
	if !fleet_Proven(s, frame, fleet_Key(BENCH_SECRET, BENCH_FLEET_ID)) {
		bench_say("row " row " could not prove the bench's secret `"" BENCH_SECRET "`" - turned away")
		bench_outNow(s, row, fleet_Frame("BYE", Map("why", "bad secret", "final", 1)), 0)
		sock_CloseAfterSend(s)
		return 0
	}
	fleet_Welcome(s, frame, fleet_Key(BENCH_SECRET, BENCH_FLEET_ID))
	;row nought has proved the code and will send BIND
	if !row {
		bench_say("a macro proved the secret and asks to join - run: accept")
		return 1
	}
	;A seat the bench already owns keeps its kind. This is the fault that made
	;the whole point of one fleet with both kinds in it not work: a fake seat
	;connecting to the bench's own coordinator arrived here, was rewritten as a
	;real macro by its own HELLO, and could no longer be driven.
	if (bench_seats.Has(row) && (bench_seats[row].kind = "fake")) {
		bench_seats[row].back := s
		bench_bySocket[s] := row
		bench_say("row " row " reached the bench's own coordinator")
	}
	else {
		bench_seats[row] := bench_newSeat(row
			, fleet_Field(frame, "machine", "a macro")
			, fleet_Field(frame, "role", "?"), "real", 0, s)
		bench_bySocket[s] := row
		bench_say("row " row " is here, from "
			. fleet_Field(frame, "machine", "somewhere"))
	}
	;a macro expects to be told who is in charge before anything else
	bench_out(s, row, fleet_Frame("HEARTBEAT"
		, Map("term", bench_term, "row", bench_coordRow
		, "mandate", bench_coordRow, "at", nowUnix())))
	bench_drawSeats()
	return 1
}

;Can this seat be told what to say?
;
;A fake one yes - it is ours. A real one no: the only thing that can make a
;real macro report a field is the macro deciding to, and pretending otherwise
;would be sending a frame in the wrong direction down its own socket. Saying so
;beats a command that appears to work.
bench_drivable(row) {
	global bench_seats

	if (!row || !bench_seats.Has(row)) {
		bench_say("? there is no seat " row)
		return 0
	}
	if (bench_seats[row].kind = "real") {
		bench_say("? row " row " is a real macro - you can send TO it as the"
			. " coordinator (goto, bye, serve), not make it speak")
		return 0
	}
	if !bench_seats[row].socket {
		bench_say("? row " row " is not connected")
		return 0
	}
	return 1
}

;What a seat has heard, kept for expect. One place, because both kinds need it
;and only one of them used to have it.
bench_heard(row, frame) {
	global bench_seats

	if !bench_seats.Has(row)
		return 0
	bench_seats[row].heard.Push(frame)
	while (bench_seats[row].heard.Length > 200)
		bench_seats[row].heard.RemoveAt(1)
	return 1
}

;serve roster <version> <by> - the bench's own roster, as the configuration,
;at whatever version you say. A version below what the macro holds is the whole
;stale-copy case, staged in one line.
bench_serve(parts) {
	global BENCH_ROSTER, bench_seats, bench_listener
	local what := (parts.Length >= 2) ? StrLower(parts[2]) : ""
	local v := (parts.Length >= 3) ? fleet_Num(parts[3]) : 1
	local by := (parts.Length >= 4) ? fleet_Num(parts[4]) : 1
	local rows, r, e, n, line, seat

	if !bench_listener {
		bench_say("? serve needs this bench to be the coordinator - run: listen")
		return
	}
	if (what = "servers") {
		rows := servers_Load(RegExReplace(BENCH_ROSTER, "i)\.ini$", "_servers.ini"))
		n := rows.Count
		for r, e in rows
			bench_asCoord(servers_Frame("SERVER", e, { version: v, by: by, bench: 1 }, n))
		bench_say("served " n " server(s) at v" v " by row " by)
		return
	}
	rows := roster_Load(BENCH_ROSTER)
	n := rows.Count
	;an empty configuration still has to say so, exactly as the real
	;coordinator does, or clearing one would reach nobody
	if !n {
		bench_asCoord(fleet_Frame("ROW", Map("v", v, "by", by, "bench", 1, "n", 0)))
		bench_say("served an empty roster at v" v " by row " by)
		return
	}
	for r, e in rows {
		;bench=1 on every one. A real macro will write this into its own files,
		;and the mark is what stops it ever being handed up and winning against
		;a real fleet - see the note on Bench in FleetRoster.ahk.
		bench_asCoord(fleet_Frame("ROW", Map("v", v, "by", by, "bench", 1, "n", n
			, "row", e.row, "name", e.name, "role", e.role
			, "user", e.user, "machine", e.machine)))
		;and the live half, so the macro's panel has something to draw
		bench_asCoord(fleet_Frame("ROSTER", Map("row", e.row, "name", e.name
			, "role", e.role, "state", "online", "machine", e.machine
			, "user", e.user, "server", "", "field", ""
			, "guiding", "", "until", 0, "charge", 0
			, "rtt", 1, "seen", nowUnix(), "cv", v, "cby", by)))
	}
	bench_say("served " n " row(s) at v" v " by row " by)
}

;A coordinator's frame, to everybody this bench coordinates - real macros and
;its own fakes alike.
;
;It was called bench_toReal and went only to the real seats, on the socket a
;fake seat uses to speak rather than the one it listens on. That is why a fake
;seat could never be sent an order, and the name was the clue: it named half
;the set it should have been reaching.
bench_asCoord(line) {
	global bench_seats
	local r, seat, n := 0

	for r, seat in bench_seats
		if seat.back
			bench_sendBack(r, line), n++
	if !n
		bench_say("nothing is connected to this bench, so that went nowhere")
	return n
}

;--- the script runner ------------------------------------------------------
;
;A handful of commands in the fleet's own idiom, so a test can be written down,
;handed over, and run again. Pressing six buttons in the right order is not a
;test anybody repeats, which is the whole reason this exists.
;
;	# a comment
;	seat 2 fuzzy bench fuzzy    make sure row 2 exists, with this role
;	connect all                 or: connect 2
;	disconnect 2
;	clear all                   forget what the seats have heard
;	send 1 FIELD name=pepper    a frame exactly as it travels on the wire
;	field 1 pepper              the same thing, shorter
;	beat 1 9 1                  a heartbeat saying it holds config v9 by row 1
;	leave 2
;	coordinator start           or stop
;	wait 2000
;	expect 2 GOTO field=pepper  pass or fail, and the run says which
;	reject 4 GOTO               passes when it was NOT heard
;	say anything at all         one line in the log
;
;reject exists so that a script's right answer is always "nothing failed". A
;test whose correct outcome is "two failed" is a trap for whoever runs it
;tired, and half of what is worth checking here is that something did not
;happen - a guid is not sent a field, a stale configuration is not taken.
;
;Stepped by a timer rather than run in a loop. A loop with sleeps would work -
;AutoHotkey pumps messages during one - but the window would be dead while it
;ran, and watching the log fill is half of why anybody drives this by hand.

;What the console understands, as the console's own opening text.
;
;In the box you type into rather than in a folder of scripts somebody else
;wrote: a tool you have to be handed tests for is a tool you cannot think
;with. It can be deleted, and the Commands button brings it back.
bench_reference() {
	return "
(
# Type commands below and press Run. A line starting with # is ignored.
#
# One fleet. The bench always has its fake macros; real macros join the same
# port and sit in it beside them. Only the coordinator is a choice.
#
#   coordinator 3 real             a real Fleet.ahk, on behalf of row 3.
#                                  Production code: it cannot be made to lie.
#   coordinator 3 puppet           the bench itself, as row 3. It CAN lie -
#                                  a version 999, a silence, a bad frame.
#   coordinator 3 real keep        and leave the last one running: two
#                                  coordinators at once, a split brain.
#   coordinator stop               nobody
#   host 2                         ask the coordinator to hand over to row 2,
#                                  as the row that holds the mandate
#
#   coordinatedby bench            the short forms, which use row 1
#   coordinatedby real
#   coordinatedby none
#
# the fake macros - yours to drive
#   seat 2 fuzzy some name          declare one, before a coordinator reads it
#   connect all / connect 2
#   disconnect all / disconnect 2
#   field 2 pepper                  report a field, which is what a main does
#   beat 2 9 1                     a heartbeat claiming config v9 by row 1
#   beat                           the coordinator's own beat, now rather
#                                  than on its ten second timer
#   leave 2
#   send 2 FIELD name=pepper        a frame exactly as it travels
#
# the real macros - theirs to decide, yours to lie to
#   term 4                          what your heartbeat claims
#   serve roster 9 1                your roster at that version and author
#   serve servers 3 1
#   goto all pepper                 or: goto 2 pepper
#   bye 2 1 you are not welcome     final=1, so the macro gives up for good
#   gone 2
#
# letting a real macro in - it finds this bench by beacon, like any fleet
#   accept                       open the door for two minutes (accept 0 shuts it)
#   port 47600                   take the real fleet's port, so a macro
#                                needs no changes at all to join
#
# breaking it on purpose - all off until you say so, and the state line shouts
# while any of them is on
#   drop 20                      throw away one frame in five
#   cut 10                       send one frame in ten cut in half. Often
#                                still a valid frame with a truncated value.
#   reorder 20                   hold one back to arrive after the next
#   delay 500                    hold every frame half a second
#   faults                       say what is on
#   faults off                   stop all of it
#
# and when you have reproduced something
#   Save what just happened       the button at the bottom. Writes every
#                                 command of this session to a file, with the
#                                 real gaps as waits, and puts it in this box.
#                                 Uncomment the expect lines it suggests.
#
# either kind
#   wait 2000                       milliseconds
#   say anything at all             one line in the log
#   clear all / clear 2             forget what a seat has heard
#   expect 2 GOTO field=pepper     pass or fail, and the log says which.
#                                  A space in a value is written %20, the
#                                  way it travels: field=Pine%20Tree
#   reject 2 GOTO                   passes when it was NOT heard
)"
}

bench_commands(*) {
	global BenchGui

	BenchGui["BenchScript"].Value := bench_reference()
}

bench_clearScript(*) {
	global BenchGui

	BenchGui["BenchScript"].Value := ""
}

bench_runScript(*) {
	global BenchGui, bench_script, bench_pc, bench_resumeAt, bench_pass, bench_fail

	bench_script := StrSplit(BenchGui["BenchScript"].Value, "`n", "`r")
	bench_pc := 1, bench_resumeAt := 0, bench_pass := 0, bench_fail := 0
	bench_say("--- running " bench_script.Length " lines ---")
}

bench_stopScript(*) {
	global bench_script, bench_pc

	if bench_pc
		bench_say("--- stopped at line " bench_pc " ---")
	bench_script := [], bench_pc := 0
}

;One line per tick at most, and nothing while a wait is running.
bench_step() {
	global bench_script, bench_pc, bench_resumeAt, bench_pass, bench_fail
	local line

	if (!bench_pc || (bench_pc > bench_script.Length)) {
		if bench_pc {
			bench_say("--- done: " bench_pass " passed, " bench_fail " failed ---")
			bench_pc := 0
			;A run with nothing checked is not a pass. A script whose expects all
			;failed to even parse would otherwise report success, which is the
			;worst answer a test harness can give.
			if bench_quiet() {
				FileAppend (bench_fail || !bench_pass) ? "FAIL" : "PASS", "*"
				FileAppend "`n", "*"
				ExitApp (bench_fail || !bench_pass) ? 1 : 0
			}
		}
		return
	}
	if (A_TickCount < bench_resumeAt)
		return
	line := Trim(bench_script[bench_pc])
	bench_pc++
	if ((line = "") || (SubStr(line, 1, 1) = "#"))
		return
	bench_do(line)
}

bench_do(line) {
	global bench_resumeAt
	local parts := StrSplit(line, " "), verb := StrLower(parts[1]), rest

	;here and nowhere else, because this is the one place every command passes
	;through - the console types them and the buttons build them
	bench_remember(line)

	rest := (StrLen(line) > StrLen(parts[1]))
		? Trim(SubStr(line, StrLen(parts[1]) + 1))
		: ""
	switch verb {
		case "say":
			bench_say(rest)
		case "wait":
			bench_resumeAt := A_TickCount + (fleet_Num(rest) ? fleet_Num(rest) : 1000)
		case "seat":
			bench_doSeat(parts)
		case "connect":
			if (StrLower(rest) = "all")
				bench_connectEvery()
			else
				bench_connectRow(fleet_Num(rest))
		case "disconnect":
			if (StrLower(rest) = "all")
				bench_disconnectEvery()
			else
				bench_disconnectRow(fleet_Num(rest))
		case "clear":
			bench_doClear(rest)
		case "send":
			bench_doRest(parts, rest, "send")
		case "field":
			bench_doRest(parts, rest, "field")
		case "server":
			bench_doRest(parts, rest, "server")
		case "beat":
			bench_doBeat(parts)
		case "leave":
			if bench_drivable(fleet_Num(rest))
				bench_send(fleet_Num(rest), fleet_Frame("LEAVE"))
		case "coordinator":
			bench_doCoordinator(parts, rest)
		case "host":
			bench_doHost(rest)
		case "expect":
			bench_doExpect(parts, rest, 1)
		case "reject":
			bench_doExpect(parts, rest, 0)
		case "coordinatedby":
			bench_setCoord(bench_coordWord2(rest))
		case "listen":
			bench_setCoord("bench")
		case "accept":
			bench_accept(rest)
		case "port":
			bench_doPort(rest)
		case "drop", "cut", "reorder", "delay", "faults":
			bench_doFault(verb, rest)
		case "stop":
			bench_setCoord("none")
		case "term":
			bench_doTerm(rest)
		case "serve":
			bench_serve(parts)
		case "goto":
			bench_doGoto(parts, rest)
		case "bye":
			bench_doBye(parts, rest)
		case "gone":
			bench_asCoord(fleet_Frame("GONE", Map("row", fleet_Num(rest))))
		default:
			bench_say("? unknown command: " line)
	}
}

;coordinator <row> real|puppet [keep]   -   or: coordinator stop
;
;The two kinds are different tools and the word says which you are holding.
;
;real starts an actual Fleet.ahk on behalf of that row. It is the production
;code, it cannot be made to lie, and it is what you want when the thing under
;test is the coordinator - its port lock, its election, its ordering of
;configuration versions.
;
;puppet makes the bench itself answer, under that row's name. It can serve a
;version 999, go silent, send a malformed frame - everything a real
;coordinator refuses to do, which is exactly what a macro's own half has to
;survive. Three faults were found with it.
;
;keep leaves the previous one running. Two coordinators at once is the split
;brain, and no single machine can reproduce it any other way.
bench_doCoordinator(parts, rest) {
	global bench_coordRow, bench_coord, BenchGui
	local row, kind, keep

	if (StrLower(rest) = "stop") {
		bench_setCoord("none")
		bench_endCoord()
		return 1
	}
	row := (parts.Length >= 2) ? fleet_Num(parts[2]) : 0
	kind := (parts.Length >= 3) ? StrLower(parts[3]) : ""
	keep := 0
	Loop parts.Length
		if (StrLower(parts[A_Index]) = "keep")
			keep := 1
	if (!row || ((kind != "real") && (kind != "puppet"))) {
		bench_say("? coordinator <row> real|puppet [keep], or: coordinator stop")
		return 0
	}
	if (kind = "puppet") {
		if keep
			bench_say("keep means nothing for a puppet - the bench is one process"
				. " and can only hold the port once")
		bench_coordRow := row
		bench_setCoord("bench")
		bench_say("the bench is coordinating as row " row " - it can lie,"
			. " which is what it is for")
		return 1
	}
	;a real coordinator and the bench cannot both hold the port, so the bench
	;stands down first - and keep is about the previous Fleet.ahk, not about
	;listening alongside one
	bench_stopListening()
	bench_coord := "real"
	try BenchGui["BenchCoordBy"].Value := 2
	return bench_startCoord(row, keep)
}

;host <row> - "that row takes the coordinator from here".
;
;Sent as the seat that holds the mandate, because that is the only macro a
;coordinator obeys - and sending it as anybody else is worth doing too, which
;is what the row argument to seat is for. This is the real handover path, not
;a bench imitation of one: the bench only asks.
bench_doHost(rest) {
	global bench_coordRow, bench_seats
	local want := fleet_Num(rest)

	if !want {
		bench_say("? host <row>")
		return 0
	}
	if (!bench_seats.Has(bench_coordRow)
		|| !bench_seats[bench_coordRow].socket) {
		bench_say("? only row " bench_coordRow " may hand the coordinator on,"
			. " and it is not connected as a fake seat - run: seat "
			. bench_coordRow " main mandate, then connect " bench_coordRow)
		return 0
	}
	bench_say("asking the coordinator to hand over to row " want)
	return bench_send(bench_coordRow, fleet_Frame("HOST", Map("row", want)))
}

;term <n> - what the heartbeat claims. A term below the one a macro already
;obeys should be ignored by it; one above should make it follow this bench.
bench_doTerm(rest) {
	global bench_term

	bench_term := fleet_Num(rest) ? fleet_Num(rest) : 1
	bench_say("term is now " bench_term " - it rides on the next beat")
}

;goto <row|all> <field>, which is the order a resident acts on. The field name
;takes the rest of the line because half of them have a space in.
bench_doGoto(parts, rest) {
	local who := (parts.Length >= 2) ? parts[2] : "", field

	field := (StrLen(rest) > StrLen(who)) ? Trim(SubStr(rest, StrLen(who) + 1)) : ""
	if (field = "") {
		bench_say("? goto needs a row or all, and a field")
		return
	}
	if (StrLower(who) = "all") {
		bench_asCoord(fleet_Frame("GOTO", Map("field", field)))
		return
	}
	bench_sendBack(fleet_Num(who), fleet_Frame("GOTO", Map("field", field)))
}

;bye <row> <final 0|1> <why...> - the refusal, and whether the macro should
;treat it as something it can come back from. Getting that distinction wrong
;once emptied a whole fleet, so it is worth being able to send both.
bench_doBye(parts, rest) {
	local row := fleet_Num(parts[2]), final, why := "", i

	if !row {
		bench_say("? bye needs a row")
		return
	}
	final := (parts.Length >= 3) ? fleet_Num(parts[3]) : 1
	i := 4
	while (i <= parts.Length)
		why .= (why = "" ? "" : " ") parts[i], i++
	if (why = "")
		why := "the bench says so"
	bench_sendBack(row, fleet_Frame("BYE", Map("why", why, "final", final)))
}

;seat <row> <role> [name...]
bench_doSeat(parts) {
	global bench_seats, BENCH_ROSTER
	local row := fleet_Num(parts[2]), role, name := "", i, rows

	if !row {
		bench_say("? seat needs a row number")
		return
	}
	role := (parts.Length >= 3) ? StrLower(parts[3]) : "fuzzy"
	i := 4
	while (i <= parts.Length)
		name .= (name = "" ? "" : " ") parts[i], i++
	if (name = "")
		name := "bench " row
	rows := roster_Load(BENCH_ROSTER)
	rows[row] := { row: row, name: name, role: role, user: ""
		, machine: A_ComputerName }
	roster_Save(BENCH_ROSTER, rows, bench_rosterVersion() + 1, 1)
	if bench_seats.Has(row)
		bench_seats[row].name := name, bench_seats[row].role := role
	else
		bench_seats[row] := bench_newSeat(row, name, role)
	bench_say("seat " row " is " name " (" role ")")
	bench_drawSeats()
}

bench_doClear(what) {
	global bench_seats
	local r, seat

	for r, seat in bench_seats
		if ((StrLower(what) = "all") || (r = fleet_Num(what)))
			seat.heard := [], seat.told := ""
	bench_drawSeats()
}

;send <row> <frame verbatim>, field <row> <name> and server <row> <name>,
;which all take everything after the row number as one value - a field name
;has spaces in it and so does half the protocol.
bench_doRest(parts, rest, what) {
	global bench_seats
	local row := fleet_Num(parts[2]), tail

	tail := (StrLen(rest) > StrLen(parts[2]))
		? Trim(SubStr(rest, StrLen(parts[2]) + 1))
		: ""
	if ((tail = "") || !bench_drivable(row)) {
		if (tail = "")
			bench_say("? " what " needs a row and something to send")
		return
	}
	if (what = "send") {
		bench_send(row, tail)
		return
	}
	if (what = "server") {
		if bench_seats.Has(row)
			bench_seats[row].said := "in " tail
		bench_send(row, fleet_Frame("STATE", Map("server", tail)))
		bench_drawSeats()
		return
	}
	if bench_seats.Has(row)
		bench_seats[row].said := "farming " tail
	bench_send(row, fleet_Frame("FIELD", Map("name", tail)))
	bench_drawSeats()
}

;beat <row> [version] [by]   -   or just: beat
;
;With a row it is that fake macro saying it is alive and which configuration
;it holds. With no row it is the coordinator's own beat, sent now rather than
;on its ten second timer - that frame carries the term and the mandate, and
;waiting ten seconds to see one is as tiresome in a script as it is by hand.
bench_doBeat(parts) {
	local row := (parts.Length >= 2) ? fleet_Num(parts[2]) : 0

	if !row {
		bench_beat()
		bench_say("sent the coordinator's beat")
		return
	}
	if !bench_drivable(row)
		return
	bench_send(row, fleet_Frame("HEARTBEAT"
		, Map("cv", (parts.Length >= 3) ? fleet_Num(parts[3]) : 0
		, "cby", (parts.Length >= 4) ? fleet_Num(parts[4]) : 0)))
}

;expect <row> <VERB> [field=value ...] - and reject, which wants the opposite.
;
;Against everything that seat has heard since the last clear, so a script reads
;as a sequence rather than as a race. A failure does not stop the run: the
;point of a list of tests is to learn everything that is wrong in one pass.
bench_doExpect(parts, rest, wanted) {
	global bench_seats, bench_pass, bench_fail
	local row := fleet_Num(parts[2]), want, i, frame, k, v, at, ok, desc
	local found := 0

	if (!row || (parts.Length < 3) || !bench_seats.Has(row)) {
		bench_say("FAIL  needs a known row and a verb: " rest)
		bench_fail++
		return
	}
	;A seat that is not connected heard nothing, which would make every reject
	;pass for the wrong reason - and did, the first time this ran. Nothing is
	;proved by a macro that was not there.
	if !bench_wired(bench_seats[row]) {
		bench_say("FAIL  row " row " is not connected, so this proves nothing")
		bench_fail++
		return
	}
	;A value with a space in it, written as a space, is two tokens here - so
	;"expect 2 GOTO field=Pine Tree" asked for field=Pine and passed or failed on
	;that instead. A reject then passed because the expectation could not be
	;expressed rather than because the frame was missing, which is the second
	;time a reject has passed for the wrong reason. Said out loud now: on the
	;wire a space is %20, and that is how to write it here too.
	i := 4
	while (i <= parts.Length) {
		if ((i > 4) && !InStr(parts[i], "=")) {
			bench_say("FAIL  `"" parts[i] "`" is not field=value - a value with a"
				. " space in it is written %20, the way it travels")
			bench_fail++
			return
		}
		i++
	}
	want := StrUpper(parts[3])
	;the row number is already in the message, so the description starts after it
	desc := want
	i := 4
	while (i <= parts.Length)
		desc .= " " parts[i], i++
	for _, frame in bench_seats[row].heard {
		if (frame.verb != want)
			continue
		ok := 1, i := 4
		while (i <= parts.Length) {
			if (at := InStr(parts[i], "=")) {
				k := SubStr(parts[i], 1, at - 1)
				v := fleet_Unescape(SubStr(parts[i], at + 1))
				if (fleet_Field(frame, k) != v)
					ok := 0
			}
			i++
		}
		if ok {
			found := 1
			break
		}
	}
	if (!!found = !!wanted) {
		bench_pass++
		bench_say("PASS  row " row (wanted ? " heard " : " was not sent ") desc)
		return
	}
	bench_fail++
	bench_say("FAIL  row " row (wanted ? " never heard " : " was sent ") desc)
}

;--- what you just did, as commands -----------------------------------------
;
;A bug reproduced once by hand is worth almost nothing: the next person to touch
;the code breaks it again and nobody notices. A bug reproduced by a file the
;harness runs on every change cannot come back. So everything that happens here
;is kept as the command that would make it happen again.
;
;Which is why every button below routes through bench_do rather than acting
;directly. One path for the console and the buttons, so neither can do something
;the other cannot say - and a click is recordable for the same reason it is
;replayable.

;One command, remembered with the gap before it.
;
;Not while a script is running: a replay is not somebody doing something, and
;recording it would append the scenario to itself every time it ran.
bench_remember(line) {
	global bench_record, bench_recordAt, bench_pc
	local gap

	if bench_pc
		return 0
	gap := bench_recordAt ? (A_TickCount - bench_recordAt) : 0
	bench_recordAt := A_TickCount
	;under a tenth of a second is not a pause anybody meant; over five seconds is
	;you reading the log, and a replay should not wait that out
	if (gap >= 100)
		bench_record.Push("wait " Min(gap, 5000))
	bench_record.Push(line)
	while (bench_record.Length > 500)
		bench_record.RemoveAt(1)
	return 1
}

;Write it out, and put it in the box so it can be edited and run at once.
;
;The expect lines are every verb each seat heard, commented out. Generating
;them uncommented would be inventing assertions nobody asked for - a recording
;proves nothing until somebody says what it is supposed to show - but having
;them to uncomment is the difference between a minute and twenty.
bench_saveRecording(*) {
	global bench_record, BenchGui, bench_seats
	local path, text, line, r, seat, verbs, f, name

	if !bench_record.Length {
		bench_say("nothing to save yet - press some buttons, or type some commands"
			. " and run them")
		return 0
	}
	path := A_WorkingDir "\settings\bench_" FormatTime(A_Now, "yyyyMMdd_HHmmss")
		. ".txt"
	text := "# What the bench just did, as commands it can be given again.`r`n"
		. "#`r`n# Recorded " FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
		. ". The waits are the real gaps, capped at`r`n"
		. "# five seconds so a replay does not sit through you reading the log.`r`n"
		. "#`r`n"
		. "# It proves nothing until it asserts something. Every verb each seat"
		. " heard is`r`n"
		. "# at the bottom as a commented expect - uncomment what you meant and"
		. " delete`r`n# the rest. A value with a space in it is written %20.`r`n`r`n"
	for _, line in bench_record
		text .= line "`r`n"
	text .= "`r`n# every verb each seat heard, to choose from`r`n"
	for r, seat in bench_seats {
		verbs := Map()
		for _, f in seat.heard
			verbs[f.verb] := 1
		for name, _ in verbs
			text .= "# expect " r " " name "`r`n"
	}
	try FileDelete path
	try FileAppend text, path, "UTF-8"
	if !FileExist(path) {
		bench_say("could not write " path)
		return 0
	}
	bench_say("saved " bench_record.Length " commands to " path
		. " - it is in the Script box now, and tools/win-test.sh can run it")
	try BenchGui["BenchScript"].Value := text
	return 1
}

;--- the log ----------------------------------------------------------------

;Every frame, both directions, with the row it belongs to. This is half the
;value of the bench: the fleet's own log says what the coordinator decided, and
;this says what was actually on the wire.
bench_logFrame(row, arrow, line) {
	bench_say(Format("{:-4} {} {}", "r" row, arrow, line))
}

bench_say(text) {
	global BenchGui, bench_log, BENCH_LOG_LINES, BENCH_LOGFILE
	local stamp := FormatTime(A_Now, "HH:mm:ss") "  "

	bench_log.Push(stamp text)
	while (bench_log.Length > BENCH_LOG_LINES)
		bench_log.RemoveAt(1)
	try FileAppend stamp text "`r`n", BENCH_LOGFILE, "UTF-8"
	if !(IsSet(BenchGui) && IsObject(BenchGui))
		return
	try {
		BenchGui["BenchLog"].Value := bench_join(bench_log)
		;the newest line is the one worth seeing, and an Edit does not scroll
		;itself - 0x115 with 7 is WM_VSCROLL, SB_BOTTOM
		SendMessage 0x115, 7, 0, BenchGui["BenchLog"]
	}
}

bench_clearLog(*) {
	global bench_log

	bench_log := []
	bench_say("log cleared")
}

bench_join(arr) {
	local out := "", v

	for _, v in arr
		out .= v "`r`n"
	return out
}

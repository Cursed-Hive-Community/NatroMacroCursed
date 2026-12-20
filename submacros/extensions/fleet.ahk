;The macro's side of Natro Fleet.
;
;It joins the fleet, keeps the connection alive, holds a copy of the roster, and
;starts a coordinator when there is none. Everything here is timers and
;callbacks: not one line of it may block, because the macro this lives inside
;spends minutes at a time walking, converting and fighting.
;
;The governing rule from the spec, and the one to break last: losing the
;coordinator must never freeze a macro. Every failure path below ends in "carry
;on farming and try again later", never in waiting.

;Where to look for the coordinator, in the order of what is likeliest and
;cheapest to rule out.
;
;1. This machine. If the coordinator is here that is both the fastest path and
;   the right answer, and a refusal on loopback comes back immediately. It also
;   covers the case that matters most - a neighbour on this machine having just
;   taken over as acting coordinator.
;2. Wherever the last beacon came from. The coordinator broadcasts its address
;   every two seconds, so this stays right even after a router hands out a new
;   lease, which is the whole reason nothing has to be typed in any more.
;3. An address entered by hand, for a network where broadcasts are blocked.
;Which configuration the fleet is on, and whether this macro agrees.
;
;The version is the thing the whole design rests on and it was visible nowhere,
;which left the one failure it exists to prevent impossible to diagnose from
;the screen. Said plainly when they agree, and said loudly when they do not.
ext_fleetConfigLine() {
	global ext_fleetRosterVer, ext_fleetRosterDisk

	if (ext_fleetRosterVer.version <= 0)
		return "no configuration yet"
	if ((ext_fleetRosterVer.version = ext_fleetRosterDisk.version)
		&& (ext_fleetRosterVer.by = ext_fleetRosterDisk.by))
		return "config v" ext_fleetRosterVer.version
	if fleet_ConfigBeats(ext_fleetRosterDisk, ext_fleetRosterVer)
		return "config v" ext_fleetRosterVer.version
			. " - THIS MACRO HOLDS v" ext_fleetRosterDisk.version ", handing it up"
	return "config v" ext_fleetRosterVer.version " by row " ext_fleetRosterVer.by
		. " - this macro holds v" ext_fleetRosterDisk.version
		. " by row " ext_fleetRosterDisk.by

}

;Who is running the fleet, in words, or "" while nobody has said.
;
;The coordinator reports the row that started it on every heartbeat, and that
;row is also the one whose settings folder it is reading out of - a coordinator
;is launched by a macro, in that macro's working directory. So this names the
;account and the machine the fleet's configuration actually lives on, which is
;what somebody needs when they go looking for where to change something.
ext_fleetCoordWho() {
	global ext_fleetCoordRow, ext_fleetPeers, FleetRow
	local p, who, where

	if !ext_fleetCoordRow
		return ""
	if (ext_fleetCoordRow = FleetRow)
		return "this macro"
	if !ext_fleetPeers.Has(ext_fleetCoordRow)
		return "row " ext_fleetCoordRow
	p := ext_fleetPeers[ext_fleetCoordRow]
	who := ext_FleetSeatName(p), where := ext_FleetCell(p, "machine")
	return (where != "") ? who " on " where : who
}

ext_fleetCandidates() {
	global FleetAddress, ext_fleetFoundAt, ext_fleetPrefer, ext_fleetLocalAddr
	local list := [], a

	;a coordinator heard on a higher term than the one this macro was talking
	;to goes first - otherwise loopback would hand it straight back to the
	;replaced one on this machine
	for _, a in [ext_fleetPrefer, ext_fleetLocalAddr, ext_fleetFoundAt, FleetAddress] {
		if ((a = "") || ext_fleetElsewhere(a) || ext_fleetHasAddr(list, a))
			continue
		list.Push(a)
	}
	;never nowhere. Every candidate having just answered "another fleet" is a
	;real state - a bench holding the port on this machine - and a macro that
	;stopped listing any address would never knock again even after it stopped.
	if !list.Length
		list.Push(ext_fleetLocalAddr)
	return list
}

;Is this address already in the list?
;
;Prefixed like everything else of ours: this file is included into 23 000 lines
;of somebody else's AutoHotkey, identifiers there are case insensitive, and a
;generic name is a collision waiting to happen.
ext_fleetHasAddr(arr, needle) {
	local v

	for _, v in arr
		if (v = needle)
			return 1
	return 0
}

;Did this address just tell us it is another fleet?
;
;Passed over for a minute rather than for ever: what is listening on a port
;changes - a bench is closed, a real coordinator takes over - and a macro that
;struck an address off permanently would never find its fleet there again.
;A minute is long enough that the backoff is not spent knocking on a door that
;has already answered, and short enough that nobody waits for it.
ext_fleetElsewhere(addr) {
	global ext_fleetOtherFleet, ext_fleetImpostor

	;something there claimed to be this fleet and could not prove it: ten
	;minutes, so it cannot keep drawing this macro away from the real one
	if ext_fleetImpostor.Has(addr) {
		if ((nowUnix() - ext_fleetImpostor[addr]) < 600)
			return 1
		ext_fleetImpostor.Delete(addr)
	}
	if !ext_fleetOtherFleet.Has(addr)
		return 0
	if ((nowUnix() - ext_fleetOtherFleet[addr]) < 60)
		return 1
	ext_fleetOtherFleet.Delete(addr)
	return 0
}

;Try one candidate. Called with no argument - as a timer does - it starts again
;from the top; called with one, it moves on to the next.
ext_fleetConnect(again := 0) {
	global FleetPort, ext_fleetSock, ext_fleetTrying, ext_fleetTryAt

	if ext_fleetSock
		return 0
	ext_fleetTryAt := again ? (ext_fleetTryAt + 1) : 1
	if (ext_fleetTryAt > ext_fleetCandidates().Length) {
		;nowhere left to look this time round. A beacon will wake us sooner than
		;the backoff would, so this is a floor and not a wait.
		ext_fleetRetryLater()
		return 0
	}
	ext_fleetTrying := ext_fleetCandidates()[ext_fleetTryAt]
	;with the handshake underneath: see FleetSeal.ahk
	ext_fleetSock := fleet_Dial(ext_fleetTrying, FleetPort, ext_fleetOnSocket)
	if !ext_fleetSock
		ext_fleetRetryLater()
	return 1
}

;An order to move the coordinator to another macro.
;
;Everybody acts on it, not only the macro named. FleetHostRow is a local
;preference for who coordinates by default, and a macro that still named
;itself would reclaim the job within five seconds and undo the handover - so
;the preference moves with the order, which also makes the choice survive a
;restart.
;
;Deferred, because what follows starts a process and writes two settings, and
;neither belongs inside a socket dispatch holding Critical.
ext_fleetOnTakeOver(frame) {
	global ext_fleetTakeOverTo, ext_fleetMandate, ext_fleetTerm
	local want := fleet_Num(fleet_Field(frame, "row"))
	local said := fleet_Num(fleet_Field(frame, "term"))

	if !want
		return 0
	ext_fleetMandate := fleet_Num(fleet_Field(frame, "mandate"))
	;so the coordinator that starts next is one term above this one, which is
	;what makes the fleet follow it instead of the process being replaced
	if (said > ext_fleetTerm)
		ext_fleetTerm := said
	ext_fleetKeep()
	ext_fleetTakeOverTo := want
	SetTimer ext_fleetFinishTakeOver, -50
	return 1
}

ext_fleetFinishTakeOver() {
	global ext_fleetTakeOverTo, FleetRow, FleetHostRow
	local want := ext_fleetTakeOverTo, wanted

	ext_fleetTakeOverTo := 0
	if !want
		return 0
	wanted := (want = FleetRow) ? FleetRow : 0
	if (FleetHostRow != wanted)
		ext_FleetSave("FleetHostRow", wanted)
	if (want != FleetRow)
		return 1
	return ext_fleetTakeOver("asked to coordinate")
}

;Listen for the coordinator's beacon. One socket, opened once and kept for the
;life of the macro: it is how a coordinator that has moved gets found again
;without anybody editing anything.
;Leave the coordinator this macro is connected to for one on a higher term.
;Once per ten seconds at most: a beacon goes out every two, and a switch that
;has not finished connecting is not a reason to start another.
ext_fleetSwitch() {
	global ext_fleetSock, ext_fleetPrefer
	static lastAt := 0

	if ((nowUnix() - lastAt) < 10)
		return 0
	lastAt := nowUnix()
	ext_fleetNote("the fleet is now run from " ext_fleetPrefer " - moving to it")
	;The coordinator this macro started is the one being left, so it goes. Left
	;running it kept the port and went on announcing itself, and for as long
	;as it ran this macro could not start another: a host waited five minutes
	;to take its job back, behind its own leftover.
	ext_fleetEndCoord()
	if ext_fleetSock
		sock_Close(ext_fleetSock), ext_fleetSock := 0
	ext_fleetConnect()
	return 1
}

ext_fleetDiscover() {
	global FleetPort, ext_fleetBeaconSock

	if ext_fleetBeaconSock
		return 1
	ext_fleetBeaconSock := sock_UdpListen(FleetPort + 1, ext_fleetOnBeacon)
	return ext_fleetBeaconSock ? 1 : 0
}

;A beacon arrived. It counts only if it is this fleet's and its mac checks
;out with this fleet's key: anybody can broadcast one, and a forged beacon on
;a higher term used to draw every macro of the fleet to whoever sent it
;(AUDIT.md, S1). Another fleet's is ignored, unless its door is open.
ext_fleetOnBeacon(s, event, data, from) {
	global FleetSecret, ext_fleetFoundAt, ext_fleetSock, ext_fleetOpen
	global ext_fleetBestAt, ext_fleetBestSeen
	global ext_fleetTerm, ext_fleetPrefer, ext_fleetTurnedAway, ext_fleetCoordRow
	local frame := fleet_Parse(data), verdict

	if (!frame || (frame.verb != "FLEET"))
		return
	;an open fleet is worth noting even when the fingerprint says it is not
	;ours - that is exactly the one a macro looking to be bound is hunting for
	if (fleet_Field(frame, "open") = "1")
		ext_fleetOpen[from] := frame.fields
	if ((fleet_Field(frame, "fid") != ext_fleetId()) || (FleetSecret = ""))
		return
	if !(fleet_Field(frame, "mac") == fleet_BeaconMac(fleet_Key(FleetSecret, ext_fleetId())
		, fleet_Field(frame, "fid"), fleet_Field(frame, "port"), fleet_Field(frame, "term")
		, fleet_Field(frame, "row"), fleet_Field(frame, "open")))
		return
	;the highest term wins here as it does on the heartbeat - see
	;fleet_BeaconVerdict
	verdict := fleet_BeaconVerdict(fleet_Num(fleet_Field(frame, "term"))
		, ext_fleetTerm, ext_fleetSock ? 1 : 0
		, fleet_Num(fleet_Field(frame, "row")), ext_fleetCoordRow)
	;where the fleet was last heard, on a term at least this macro's own - what
	;a macro that finds itself with a lower one goes by, see HEARTBEAT
	if (fleet_Num(fleet_Field(frame, "term")) >= ext_fleetTerm)
		ext_fleetBestAt := from, ext_fleetBestSeen := nowUnix()
	if (verdict = "ignore")
		return
	ext_fleetFoundAt := from
	if (verdict = "switch") {
		ext_fleetPrefer := from
		SetTimer ext_fleetSwitch, -50
		return
	}
	;a beacon while we are adrift is the best news we are going to get, so act on
	;it rather than sitting out whatever backoff happens to be running. Not
	;after being turned away: the coordinator that said no goes on shouting
	;every two seconds, and a macro whose row had left the roster knocked 8800
	;times in four hours on a real install. That one waits out the backoff.
	if (!ext_fleetSock && !ext_fleetTurnedAway)
		SetTimer ext_fleetConnect, -200
}

;--- binding ----------------------------------------------------------------
;
;Joining a fleet is a two-sided gesture, like pairing a phone: the host opens
;its door for a couple of minutes, and a macro walks in. Nothing is typed on
;both machines and nothing has to match, because the row number and the
;secret are handed over rather than agreed in advance.
;
;The macro stores what it is given and uses it for every reconnection after,
;so binding happens exactly once per machine.

;Ask the coordinator to open its door. Only the host's own macro will be
;obeyed, which is checked at the other end.
ext_fleetOpenDoor(secs := 120) {
	global ext_fleetSock

	if !ext_fleetSock
		return 0
	return sock_SendLine(ext_fleetSock, fleet_Frame("OPEN", Map("secs", secs)))
}

;The open fleets heard from in the last few seconds. A beacon goes out every
;two, so anything older than that has stopped offering.
ext_fleetOpenFleets() {
	global ext_fleetOpen
	local addr, f, out := []

	for addr, f in ext_fleetOpen
		out.Push({ addr: addr
			, port: fleet_Num(f.Has("port") ? f["port"] : 0)
			, fid: f.Has("fid") ? f["fid"] : ""
			, host: f.Has("host") ? f["host"] : addr
			, size: f.Has("size") ? f["size"] : 0
			;what the fleet calls itself, which only a test fleet bothers to do
			, label: f.Has("label") ? f["label"] : "" })
	return out
}

;Knock on an open door with the code shown on the fleet's PC, saying what this
;account is. The code is the fleet's secret: the connection proves it without
;sending it (row nought, see FleetSeal.ahk), and the answer carries the row
;and the fleet's identity. The secret used to come back in clear in that
;answer, to anybody who asked while the door was open.
ext_fleetBind(addr, port, name, role, user, code) {
	global ext_fleetBindSock, ext_fleetBindWith, ext_fleetBindCode

	if ext_fleetBindSock
		sock_Close(ext_fleetBindSock), ext_fleetBindSock := 0
	ext_fleetBindWith := Map("name", name, "role", role, "user", user
		, "machine", A_ComputerName)
	ext_fleetBindCode := code
	ext_fleetBindSock := fleet_Dial(addr, port, ext_fleetOnBindSocket)
	return ext_fleetBindSock ? 1 : 0
}

ext_fleetOnBindSocket(s, event, data) {
	global ext_fleetBindSock, ext_fleetBindWith, ext_fleetBindResult, ext_fleetBindCode
	local frame

	if (event = "connect") {
		if (data != "") {
			ext_fleetBindResult := "Could not reach that fleet."
			return
		}
		;the HELLO becomes a proof of the code on its way out, and the BIND
		;waits for the fleet to prove itself back
		sock_SendLine(s, fleet_Frame("HELLO", Map("row", 0, "secret", ext_fleetBindCode
			, "machine", A_ComputerName)))
		sock_SendLine(s, fleet_Frame("BIND", ext_fleetBindWith))
		return
	}
	if (event = "close") {
		ext_fleetBindSock := 0
		if (ext_fleetBindResult = "")
			ext_fleetBindResult := "The fleet closed the connection."
		return
	}
	if (event != "line")
		return
	if !(frame := fleet_Parse(data))
		return
	if (frame.verb = "BOUND")
		ext_fleetBound(fleet_Num(fleet_Field(frame, "row"))
			, ext_fleetBindCode, fleet_Field(frame, "fid"))
	else if (frame.verb = "BYE")
		ext_fleetBindResult := (fleet_Field(frame, "why") = "wrong code")
			? "That code is not this fleet's. Type the code shown on the fleet's PC,"
				. " under Accept new macros. Three wrong codes close its door."
			: fleet_Field(frame, "why", "refused")
}

;We are in. Keep the row and the secret, and join properly - the binding
;socket has done its one job and is dropped.
ext_fleetBound(row, newSecret, newId := "") {
	global ext_fleetBoundWith

	if (row <= 0)
		return 0
	;On a timer, for the same reason as the replica. This runs inside the socket
	;callback for the binding connection, and what it has to do is write four
	;settings to disk and then close that very socket and restart the fleet -
	;none of which belongs inside a dispatch holding Critical, and none of which
	;wants to happen while the frame that triggered it is still in flight.
	ext_fleetBoundWith := { row: row, secret: newSecret, id: newId }
	SetTimer ext_fleetFinishBind, -50
	return 1
}

ext_fleetFinishBind() {
	global ext_fleetBoundWith, ext_fleetBindSock, ext_fleetBindResult, ext_fleetBindTyped
	local joined

	if !IsObject(ext_fleetBoundWith)
		return 0
	;The fleet's identity first, because it decides which folder every path
	;below resolves to. A coordinator too old to send one belongs to a fleet
	;whose identity is derived from its secret, and keeping ours would file
	;this fleet's configuration in the last fleet's folder - which is the
	;exact fault the folders were introduced to end.
	joined := fleet_IsId(ext_fleetBoundWith.id)
		? ext_fleetBoundWith.id
		: fleet_LegacyId(ext_fleetBoundWith.secret)
	if (joined != ext_fleetId())
		ext_fleetEndFleetCoord()
	if (joined != "")
		ext_FleetSave("FleetId", joined)
	ext_fleetEnsureDir()
	ext_FleetSave("FleetRow", ext_fleetBoundWith.row)
	ext_FleetSave("FleetHome", ext_fleetHomeHere())
	ext_fleetCopyOf := ""
	ext_FleetSave("FleetHostRow", 0)
	if (ext_fleetBoundWith.secret != "")
		ext_FleetSave("FleetSecret", ext_fleetBoundWith.secret)
	ext_FleetSave("FleetCheck", 1)
	;the address typed to get here works, and a network that drops the beacon
	;drops it every time - without it the macro would bind and never find the
	;fleet again
	if (ext_fleetBindTyped != "")
		ext_FleetSave("FleetAddress", ext_fleetBindTyped)
	ext_fleetBindTyped := ""
	ext_fleetBoundWith := ""
	if ext_fleetBindSock
		sock_Close(ext_fleetBindSock), ext_fleetBindSock := 0
	ext_fleetStop()
	ext_fleetStart()
	ext_fleetBindResult := "ok"
	return 1
}

;Start a fleet here instead of joining one. The same work the coordinator
;does for a newcomer, done locally: invent a secret, write ourselves into an
;empty roster, and take row one.
ext_fleetStartFleet(name, role, user) {
	global FleetSecret
	local path, rows

	;The secret and the identity before the path, because the path is inside
	;the folder the identity names. A fleet created without one would write
	;into the flat file every fleet used to share, which is what this leaves
	;behind.
	;
	;Both are minted, and the secret used to be kept if there was one. That was
	;a way round the folders: leave fleet A, create fleet B, and B carried A's
	;secret - two fleets with one secret share a beacon fingerprint, so a macro
	;of either could find the other's coordinator, be let in on a row number
	;that exists in both rosters, and replicate that fleet's configuration into
	;its own folder. Separate folders holding each other's contents.
	;the fleet this macro is leaving keeps no coordinator running here - see
	;ext_fleetEndFleetCoord
	ext_fleetEndFleetCoord()
	ext_FleetSave("FleetSecret", fleet_NewSecret())
	ext_FleetSave("FleetId", fleet_NewId())
	ext_fleetEnsureDir()
	path := ext_fleetRosterFile()
	rows := roster_Load(path)
	rows[1] := { row: 1, name: name, role: role, user: user
		, machine: A_ComputerName }
	;version one, written by row one: a fleet being created has no history to
	;compare against and this is the first thing anybody will compare to
	roster_Save(path, rows, 1, 1)
	ext_FleetSave("FleetRow", 1)
	ext_FleetSave("FleetHome", ext_fleetHomeHere())
	ext_fleetCopyOf := ""
	ext_FleetSave("FleetHostRow", 1)
	ext_FleetSave("FleetCheck", 1)
	ext_fleetStop()
	ext_fleetStart()
	return 1
}

;Everything the socket layer reports about our one connection.
ext_fleetOnSocket(s, event, data) {
	global ext_fleetSock

	if (event = "connect") {
		if (data = "") {
			;the backoff is not reset here: a door that opens is not a seat,
			;and the heartbeat that follows a HELLO taken is what resets it
			ext_fleetHello()
			return
		}
		;refused here, so move down the list rather than giving up on the round
		sock_Close(s), ext_fleetSock := 0
		ext_fleetConnect(1)
	}
	else if (event = "line")
		ext_fleetOnLine(data)
	else if (event = "close") {
		ext_fleetSock := 0
		ext_fleetNote("lost the connection to the coordinator")
		ext_fleetLostCoord()
		ext_fleetRetryLater()
	}
}

;The coordinator's connection has gone, so stop counting its row as alive.
;
;This is the whole of why failover never fired. The broadcast that said the
;coordinator was "online" is the last thing it ever said, and nothing cleared
;it - so every survivor kept electing the dead row as the successor, found that
;it was not itself, and waited. Nobody ever took over, and the fleet sat
;retrying for ever.
;
;We have better evidence than that broadcast: we were talking to it a moment
;ago and now we are not. Recorded against our own copy only, which is all a
;macro can honestly claim.
ext_fleetLostCoord() {
	global ext_fleetPeers, ext_fleetCoordRow

	if (ext_fleetCoordRow && ext_fleetPeers.Has(ext_fleetCoordRow))
		ext_fleetPeers[ext_fleetCoordRow]["state"] := "offline"
	return 1
}

;Announce ourselves. Only the row number and the secret matter: who row 2 is
;belongs to the roster file, not to whatever this macro believes about itself.
ext_fleetHello() {
	global ext_fleetSock, ext_fleetPeers, FleetRow, FleetSecret, ext_fleetMyField
	global ext_fleetServers, ext_fleetServerVer, ext_fleetRoster, ext_fleetRosterVer
	global ext_fleetHandedUp, ext_fleetTrying

	;Forget the old picture before asking for a new one. The coordinator answers
	;a HELLO with the whole roster, and rows are merged by number rather than
	;replaced wholesale - so anything that left while this macro was away would
	;otherwise sit in the table for ever, still wearing the state and the colour
	;it had at the moment the connection dropped.
	ext_fleetPeers.Clear()
	;the servers too, and their generation with them - a coordinator we have not
	;met may be reading a different file, and an empty generation guarantees the
	;first SERVER frame rebuilds rather than merges
	ext_fleetServers.Clear(), ext_fleetServerVer := { version: -1, by: -1 }
	ext_fleetRoster.Clear(), ext_fleetRosterVer := { version: -1, by: -1 }
	ext_fleetHandedUp := ""
	ext_fleetNote("connected to " ext_fleetTrying ", saying hello as row " FleetRow)
	;the fleet this macro belongs to, so a coordinator of another one can say so
	;instead of answering with a wrong secret - which is final, and cost a macro
	;its own fleet for knocking on the wrong door on its own machine.
	;The secret in it never leaves this machine: the connection, made by
	;fleet_Dial, turns this HELLO into a proof of it (FleetSeal.ahk)
	sock_SendLine(ext_fleetSock, fleet_Frame("HELLO", Map("row", FleetRow
		, "secret", FleetSecret, "fid", ext_fleetId()
		, "machine", A_ComputerName, "home", ext_fleetHomeHere())))
	;And the field we last said we were farming, said again straight away. A
	;coordinator we are meeting for the first time - or one a takeover has just
	;started - has no record of it, and its followers are waiting on it. This
	;used to be left to the next gather trip, which on the main is the end of
	;the trip it is on: up to a whole trip with every follower out of place.
	;After the HELLO on the same connection, so it is read once we are seated.
	if (ext_fleetMyField != "")
		sock_SendLine(ext_fleetSock, fleet_Frame("FIELD", Map("name", ext_fleetMyField)))
	ext_fleetSayServer()
}

;A frame from the coordinator.
ext_fleetOnLine(line) {
	global ext_fleetPeers, ext_fleetTerm, ext_fleetCoordRow, ext_fleetCoordSeen
	global ext_fleetEvents, ext_fleetFollowField, ext_fleetSock, ext_fleetRefused
	global ext_fleetServers, ext_fleetServerVer, ext_fleetServerWant
	global ext_fleetRoster, ext_fleetRosterVer, ext_fleetRosterWant
	global ext_fleetMandate, ext_fleetOtherFleet, ext_fleetTrying, FleetRow
	global ext_fleetBackoff, ext_fleetTurnedAway, ext_fleetBestAt, ext_fleetBestSeen
	global ext_fleetImpostor
	global ext_fleetPrefer
	local frame := fleet_Parse(line), row, term

	if !frame
		return
	switch frame.verb {
		case "HEARTBEAT":
			;seated: only a macro whose HELLO was taken is sent one
			ext_fleetBackoff := 0, ext_fleetTurnedAway := 0
			;fleet_Num, here and below: Integer() throws on anything that is not
			;a number, and an error in the macro is a dialog over the game
			term := fleet_Num(fleet_Field(frame, "term"))
			;A lower term is a coordinator that was replaced and has not
			;noticed. Its heartbeat used to be ignored and nothing else: every
			;other frame it sent still counted as a sign of life and its orders
			;were still followed, so a macro that reached one stayed with it for
			;good, connected and out of the fleet (a tad for seven hours, then
			;the main for twenty, on a real install).
			;good, connected and out of the fleet. So: if the fleet has been
			;heard elsewhere in the last ten seconds, this macro goes there. If it
			;has not, this coordinator is all the fleet there is, and its term is
			;taken - refusing it would leave a macro with nobody, on a machine
			;whose port that coordinator holds.
			if (term < ext_fleetTerm) {
				if (ext_fleetBestAt && ((nowUnix() - ext_fleetBestSeen) <= 10)) {
					ext_fleetNote("the coordinator at " ext_fleetTrying " is on term " term
						. " and the fleet is on " ext_fleetTerm ", at " ext_fleetBestAt
						. " - going there")
					ext_fleetPrefer := ext_fleetBestAt
					sock_Close(ext_fleetSock), ext_fleetSock := 0
					SetTimer ext_fleetConnect, -200
					return
				}
				ext_fleetNote("the coordinator at " ext_fleetTrying " is on term " term
					. ", below the " ext_fleetTerm " this macro last heard, and nothing"
					. " higher answers - it is the fleet now")
				ext_fleetTerm := term, ext_fleetKeep()
			}
			if (term > ext_fleetTerm)
				ext_fleetTerm := term, ext_fleetKeep()
			ext_fleetCoordRow := fleet_Num(fleet_Field(frame, "row"))
			;who may give this coordinator orders, which is not who is running
			;it. Kept so that a macro taking over carries the say rather than
			;helping itself to it - see fleet_MayCommand.
			if (ext_fleetMandate != fleet_Num(fleet_Field(frame, "mandate")))
				ext_fleetMandate := fleet_Num(fleet_Field(frame, "mandate")), ext_fleetKeep()
			ext_fleetCoordSeen := nowUnix()
		case "ROSTER":
			if (row := fleet_Num(fleet_Field(frame, "row")))
				ext_fleetPeers[row] := fleet_LocalTimes(frame.fields, nowUnix())
			if (row = FleetRow)
				ext_fleetSetRole(fleet_Field(frame, "role"))
			;the main's field, read off the roster on every beat - what puts a
			;follower right when the GOTO below never reached it
			ext_fleetSetFollow(roster_LeadField(ext_fleetPeers))
			ext_fleetCoordSeen := nowUnix()
		case "EVENT":
			;stamped on arrival rather than from the frame: the difference is
			;milliseconds, and it saves converting unix time to a local clock.
			;Marked as the fleet's, so this macro's file says which lines it was
			;told and which it did.
			ext_fleetNote("fleet: " fleet_Field(frame, "text"))
			ext_fleetCoordSeen := nowUnix()
		case "TAKEOVER":
			ext_fleetOnTakeOver(frame)
		case "FAIL":
			;something this macro asked for was turned down. It reached the
			;problem line rather than being dropped, because the things that get
			;refused here are button presses - and a button that is refused in
			;silence looks exactly like a button that worked.
			ext_fleetProblem("the fleet refused "
				. ext_FleetOr(fleet_Field(frame, "verb"), "that") ": "
				. ext_FleetOr(fleet_Field(frame, "why"), "no reason given"))
			ext_fleetCoordSeen := nowUnix()
		case "PING":
			;answered first and with nothing else done: the coordinator is
			;timing the round trip, so any work here would be measured as
			;distance to this machine
			sock_SendLine(ext_fleetSock, fleet_Frame("ACK", Map("id", fleet_Field(frame, "id"))))
			ext_fleetCoordSeen := nowUnix()
		case "SERVER":
			;One version of the list at a time. A version this macro has not
			;seen means the list changed somehow - an edit, a deletion, a
			;different coordinator - and the only safe answer is to drop what we
			;have and take the frames that follow. What the coordinator is
			;serving is followed in memory whether or not it is the best copy
			;anybody holds, because the panel should show what the fleet is
			;actually running on; whether it reaches the disk is a separate
			;question, answered in ext_fleetReplicate.
			if (!ext_fleetSameVer(ext_fleetServerVer, frame)) {
				ext_fleetServers.Clear()
				ext_fleetServerVer := ext_fleetFrameVer(frame)
				ext_fleetServerWant := fleet_Num(fleet_Field(frame, "n"))
			}
			if (row := fleet_Num(fleet_Field(frame, "slot")))
				ext_fleetServers[row] := frame.fields
			ext_fleetReplicate()
			ext_fleetCoordSeen := nowUnix()
		case "ROW":
			;the roster as configured, which is not the same as the roster as it
			;is behaving - ROSTER above only describes accounts that have
			;connected at least once. Collected exactly like the servers, and
			;for the extra reason that this is what a macro taking over needs.
			if (!ext_fleetSameVer(ext_fleetRosterVer, frame)) {
				ext_fleetRoster.Clear()
				ext_fleetRosterVer := ext_fleetFrameVer(frame)
				ext_fleetRosterWant := fleet_Num(fleet_Field(frame, "n"))
			}
			if (row := fleet_Num(fleet_Field(frame, "row")))
				ext_fleetRoster[row] := frame.fields
			;the configured role, which reaches a macro even before its own
			;ROSTER row does
			if (row && (row = FleetRow))
				ext_fleetSetRole(fleet_Field(frame, "role"))
			ext_fleetReplicate()
			ext_fleetCoordSeen := nowUnix()
		case "GONE":
			;the one frame that removes an account. Everything else is a ROSTER
			;row whose state says what happened, so this is how a macro that
			;left for good stops being drawn.
			row := fleet_Num(fleet_Field(frame, "row"))
			if (row && ext_fleetPeers.Has(row))
				ext_fleetPeers.Delete(row)
			ext_fleetCoordSeen := nowUnix()
		case "MOVE":
			ext_fleetOnMove(frame)
			ext_fleetCoordSeen := nowUnix()
		case "GOTO":
			;the main is farming this field and we are a follower. Stored only:
			;the gather loop sees the change within a quarter of a second and
			;cuts its trip short - see ext_fleetFollowMoved
			ext_fleetSetFollow(fleet_Field(frame, "field"))
			ext_fleetCoordSeen := nowUnix()
		case "BYE":
			;Two kinds of refusal, and treating them alike was a mistake worth
			;not repeating. A wrong secret, or an account deliberately taken out
			;of the fleet, is final: knocking again is refused every time, all
			;night, and the fleet is let go here so the macro carries on farming
			;alone - which is the rule this whole file is written to. An unknown
			;row is not final. A coordinator that has just taken over without a
			;configuration refuses everybody, and giving up on that permanently
			;turns a failure that heals itself within a beat into a fleet nobody
			;can get back into. The coordinator says which it is.
			;
			;The reason is kept for the panel rather than put in the status
			;line: being turned away by the fleet says nothing about what this
			;macro itself is doing.
			ext_fleetNote("the fleet turned this macro away: "
				. fleet_Field(frame, "why", "refused"))
			ext_fleetTurnedAway := 1
			;said where it shows: the macro keeps knocking, and "connecting" was
			;all the panel ever said about a row that had left the roster
			if InStr(fleet_Field(frame, "why"), "unknown row")
				ext_fleetProblem("the fleet has no row " FleetRow " in its roster. If"
					. " that lasts, this account was taken out of the fleet: set"
					. " this macro up again to rejoin.")
			;a copy of a macro that is running: said where it shows, since the
			;macro keeps knocking and nothing else would say why it never gets in
			if InStr(fleet_Field(frame, "why"), "is already connected from")
				ext_fleetProblem(fleet_Field(frame, "why"))
			;another fleet answering on an address we tried. Not this macro's
			;fault and not the fleet's, so the address is passed over for a
			;minute and the next candidate gets a turn - without this the
			;backoff is spent knocking on a door that has already answered.
			if InStr(fleet_Field(frame, "why"), "another fleet") {
				ext_fleetOtherFleet[ext_fleetTrying] := nowUnix()
				ext_fleetProblem("another fleet answered on " ext_fleetTrying
					. " - " fleet_Field(frame, "why")
					. ". Looking elsewhere for ours.")
			}
			;Something answered as this fleet and could not prove it holds the
			;key: whatever it is, it is not the fleet. Passed over for ten
			;minutes, and the next address is tried now.
			if (fleet_Field(frame, "impostor") = "1") {
				ext_fleetImpostor[ext_fleetTrying] := nowUnix()
				ext_fleetProblem("something at " ext_fleetTrying " answered as this fleet"
					. " and could not prove it holds the fleet's secret - ignored for ten minutes")
				ext_fleetTurnedAway := 0
				if ext_fleetSock
					sock_Close(ext_fleetSock), ext_fleetSock := 0
				SetTimer ext_fleetConnect, -200
				return
			}
			if InStr(fleet_Field(frame, "why"), "older than the fleet's coordinator")
				ext_fleetProblem(fleet_Field(frame, "why"))
			;A refusal from a coordinator that has not proved itself is never
			;final: anybody on the network can send one, and a final one makes
			;this macro let go of its fleet. Before the handshake, "bad secret"
			;was enough to make a whole fleet leave. So it is said, and the
			;macro goes on knocking at the backoff's pace.
			if (fleet_Field(frame, "unproven") = "1") {
				if (fleet_Field(frame, "why") = "bad secret")
					ext_fleetProblem("the coordinator at " ext_fleetTrying " does not accept this"
						. " macro's secret. If that lasts, set this macro up again to rejoin.")
				return
			}
			;absent means final, so an older coordinator behaves as it used to
			if (fleet_Field(frame, "final", "1") != "0") {
				ext_fleetRefused := fleet_Field(frame, "why", "refused")
				ext_fleetStop()
			}
	}
}

;--- the server this account is in -------------------------------------------
;
;The guid hop moves accounts between the fleet's servers, and the coordinator
;only seats the ones that say where they are. The macro knows: it is the link
;it last joined, kept in FleetServerNow across restarts, because Roblox can stay
;in a server the fleet sent it to while the macro restarts. Before the first
;reconnect it is the account's own private server.

;The server this account is in now: the link of its last reconnect. In a fleet
;the account's own Private Server link means nothing (the user's rule), so
;before any reconnect it is in none of the fleet's servers, and the
;coordinator places it.
ext_fleetServerNow() {
	global FleetServerNow

	return servers_KindOf(ext_fleetServerRows(), FleetServerNow)
}
;Tell the coordinator, every beat: a state rather than an event, so a
;coordinator that has just taken over learns it within ten seconds. An atk also
;says whether it wants its seat for Mondo, by the extensions' own timer - from
;:59, and only until its Mondo is done - so it is in the main for the kill and
;no longer.
ext_fleetSayServer() {
	global ext_fleetSock, ext_fleetMyRole, LastMondoBuff
	local mondo := 0

	if (ext_fleetMyRole = "atk")
		mondo := ext_mondoDueAt(FormatTime(A_NowUTC, "m") + 0, nowUnix() - LastMondoBuff)
	if ext_fleetSock
		sock_SendLine(ext_fleetSock, fleet_Frame("STATE", Map("server", ext_fleetServerNow(), "mondo", mondo)))
}
;The coordinator sends this account to another server. Natro's own reconnect
;does the move: Roblox is closed, and the next reconnect goes to the link the
;fleet named instead of the private server - see ext_fleetReconnectLink. A one
;second delay, as the remote control's reconnect has, so it is not counted as
;a disconnect.
ext_fleetOnMove(frame) {
	global ext_fleetJoinLink, FleetServerNow, FleetServerAssigned
	local slot := fleet_Num(fleet_Field(frame, "slot")), rows := ext_fleetServerRows()
	local where := fleet_Field(frame, "server"), why := fleet_Field(frame, "why")

	if (!rows.Has(slot) || (servers_LinkParts(rows[slot].link).type = "")) {
		ext_fleetNote("the fleet sent this macro to the " where " server, which has no usable link")
		return 0
	}
	if servers_SameServer(rows[slot].link, FleetServerNow) {
		ext_fleetSayServer()
		return 0
	}
	;rebuilt from its code: the link came over the network and is about to be
	;run and written to disk - see servers_CanonicalLink
	ext_fleetJoinLink := servers_CanonicalLink(rows[slot].link)
	IniWrite (FleetServerAssigned := ext_fleetJoinLink), "settings\nm_config.ini", "Fleet", "FleetServerAssigned"
	ext_fleetNote("the fleet sends this macro to the " where " server - " why)
	nm_setStatus("Fleet", "moving to the " where " server - " why)
	nm_ForceReconnect(1)
	;Out of the old server the moment Roblox is closed, and said so now rather
	;than once the reconnect has finished: the fleet's picture of who sits
	;where should not lag behind by a whole reconnect.
	IniWrite (FleetServerNow := ""), "settings\nm_config.ini", "Fleet", "FleetServerNow"
	ext_fleetSayServer()
	return 1
}
;--- a guid's charge ----------------------------------------------------------

;From background.ahk: "charge 123", "cooldown 257" or "unseen" - see
;ext_guidRead. Told to the coordinator as tokens (fleet_HopTokens): the count,
;or 0 during the cooldown, read or not. A star that cannot be seen - a menu
;over the row, a moment of loading - says nothing, and the last count stands:
;a guid ready to fire in the main is sent back to the reserve the moment its
;charge drops below the threshold.
;
;It is written down all the same, once it has lasted a minute: a star that is
;never read leaves the guid in the reserve for good - to the fleet it is never
;ready - and that is otherwise silent. A read is written when it is the first,
;when the star goes from charging to cooldown or back, and after such a miss.
ext_fleetSayCharge(text) {
	global ext_fleetSock, ext_fleetMyCharge, ext_fleetChargeHeard
	static kind := "", missedSince := 0, told := 0
	local p := StrSplit(text, " "), tokens := fleet_HopTokens(text)

	ext_fleetChargeHeard := nowUnix()
	if (p[1] = "nowindow")
		return 0
	if ((p[1] != "charge") && (p[1] != "cooldown")) {
		if !missedSince
			missedSince := nowUnix()
		if (!told && (nowUnix() - missedSince >= 60)) {
			told := 1
			ext_fleetProblem("this guid's guiding star has not been read for a minute (" text
				. ") - the fleet takes it for not ready. What was looked at is kept in"
				. " settings\guid_read_missed_N.png")
		}
		if (tokens = "")
			return 0
	} else {
		if (told || (p[1] != kind))
			ext_fleetNote("guiding star read: " text)
		kind := p[1], missedSince := 0, told := 0
	}
	ext_fleetMyCharge := tokens
	if ext_fleetSock
		sock_SendLine(ext_fleetSock, fleet_Frame("CHARGE", Map("tokens", ext_fleetMyCharge)))
}
;From background.ahk: the star's landing notice named this field. A star runs
;for ten minutes.
ext_fleetSayGuiding(field) {
	global ext_fleetSock

	ext_fleetNote("this account's guiding star landed on " field)
	if ext_fleetSock
		sock_SendLine(ext_fleetSock, fleet_Frame("GUIDING", Map("field", field, "left", 600)))
}
;A guid whose reader says nothing at all. background.ahk speaks every five
;seconds on a guid, whatever it saw, so two minutes of silence while it runs
;is a reader that is off - which is how a guid's star went unread for as long
;as the macro ran (see GuidRead in background.ahk). It is switched on again
;from here, and said. Called on every beat.
ext_fleetGuidQuiet() {
	global ext_fleetMyRole, ext_fleetChargeHeard
	static since := 0, told := 0
	local running

	DetectHiddenWindows 1
	running := WinExist("background.ahk ahk_class AutoHotkey")
	DetectHiddenWindows 0
	if ((ext_fleetMyRole != "guid") || !running) {
		since := 0, told := 0
		return 0
	}
	if !since
		since := nowUnix()
	if (nowUnix() - Max(since, ext_fleetChargeHeard) < 120) {
		told := 0
		return 0
	}
	PostSubmacroMessage("background", 0x5554, 8, 1)
	if !told
		told := ext_fleetProblem("this account is a guid and nothing has read its guiding"
			. " star for two minutes - the reader was switched on again")
	return 1
}
;Is this guid stopped at its threshold, waiting for a seat in the main? Only
;out of the main - the reserve, or a server that is none of the fleet's, only with the hop on, and only while the fleet is there: a
;macro that has lost the coordinator farms on its own, as every fleet macro
;does.
ext_fleetGuidHeld() {
	global ext_fleetSock, ext_fleetMyRole, ext_fleetMyCharge
	local main

	if (!ext_fleetSock || (ext_fleetMyRole != "guid"))
		return 0
	main := servers_Main(ext_fleetServerRows())
	return main && main.hop && (ext_fleetMyCharge >= main.threshold)
		&& (ext_fleetServerNow() != "main")
}
;For Natro's main loop: wait at the hive instead of doing anything, while the
;guid is held. Nothing at all - the user's choice: any task that goes through a
;field can bring in tokens. DisconnectCheck is called here because nothing else
;is while the loop waits, and a MOVE closes Roblox and relies on it to join the
;main.
ext_fleetGuidWait() {
	static waiting := 0

	if !ext_fleetGuidHeld() {
		waiting := 0
		return 0
	}
	if !waiting {
		waiting := 1
		nm_setStatus("Waiting", "guiding star charged - for a seat in the main server")
		nm_Reset()
	}
	DisconnectCheck()
	Sleep 1000
	return 1
}

;For DisconnectCheck: the link to join in place of the account's own Private
;Server link, or "" to reconnect as Natro always has - which is only ever the
;case outside a fleet. In a fleet the Private Server link plays no part (the
;user's rule):
;
;- the server the coordinator has just named;
;- else the one it last sent this account to, while it is still one of the
;  fleet's - a guid in the main whose Roblox crashes goes back to its seat, and
;  the servers can be changed by hand at any time;
;- else the server the role belongs in: the main for the main, tads and
;  fuzzies, the first reserve for a guid or an atk.
;
;The Private Server setting itself is never written: a fallback that works is
;swapped into it and saved, and the fleet's link must not end up there.
ext_fleetReconnectLink() {
	global ext_fleetJoinLink, FleetCheck, FleetServerAssigned, ext_fleetMyRole
	local rows, home

	if (ext_fleetJoinLink != "")
		return ext_fleetJoinLink
	if !FleetCheck
		return ""
	rows := ext_fleetServerRows()
	if ((FleetServerAssigned != "") && (servers_KindOf(rows, FleetServerAssigned) != ""))
		return servers_CanonicalLink(FleetServerAssigned)
	home := ((ext_fleetMyRole = "guid") || (ext_fleetMyRole = "atk"))
		? servers_FirstReserve(rows) : servers_Main(rows)
	if (!home || (servers_LinkParts(home.link).type = ""))
		home := servers_Main(rows)
	return home ? servers_CanonicalLink(home.link) : ""
}
;For DisconnectCheck, once Roblox is back in a server: which link it joined,
;"" for a public server. Remembered across restarts and told to the fleet.
ext_fleetReconnected(link) {
	global ext_fleetJoinLink, FleetServerNow

	ext_fleetJoinLink := ""
	IniWrite (FleetServerNow := link), "settings\nm_config.ini", "Fleet", "FleetServerNow"
	ext_fleetSayServer()
}

;Keep a copy of the fleet's configuration on this machine.
;
;This is the answer to the hole in a coordinator that reads its configuration
;out of its own settings folder: if that machine is the only one holding the
;files, losing it loses the fleet, and no amount of electing a replacement
;helps - the replacement comes up with nothing and refuses everybody. There is
;no master copy. There is one on every machine, and whichever macro coordinates
;serves its own.
;
;Written only when a generation is whole. The frames of a generation arrive one
;per entry with nothing marking the last, so each says how many there are;
;saving half a roster over a whole one loses accounts, and on the machine that
;coordinates it would be read straight back as a deletion.
;
;And never on the machine that coordinates. Its files are the originals, not
;copies - writing them would move their timestamp, which it reads as an edit,
;which it broadcasts as a new generation, which every macro writes again.
;Arm the write. Called from the socket dispatch, which holds Critical, where
;reading and writing files would stall every timer in the macro behind a disk -
;and this macro is also sending keystrokes to a game. A one-shot timer runs the
;work as its own thread a moment later, outside the dispatch. Re-arming simply
;moves the moment, so a burst of frames still produces one write.
ext_fleetReplicate() {
	SetTimer ext_fleetReplicaFlush, -50
	return 1
}

ext_fleetReplicaFlush() {
	global ext_fleetRoster, ext_fleetRosterVer, ext_fleetRosterWant, ext_fleetRosterDisk
	global ext_fleetServers, ext_fleetServerVer, ext_fleetServerWant, ext_fleetServerDisk
	static wasHost := -1

	;While this macro is the one hosting, its files are written by the
	;coordinator process rather than from here - every bind, every leave - so
	;the versions remembered below go stale without anything noticing. Left
	;that way, the first configuration to arrive after this macro stopped
	;coordinating would be compared against a version from before everything
	;its own coordinator had written, and a stale copy from elsewhere could
	;beat it. Which is the exact failure the version exists to prevent, so it
	;would be a poor place to leave one.
	;
	;Re-read on any change of role, which costs two reads of a few hundred
	;bytes and happens about as often as a coordinator changes hands.
	if (ext_fleetServerHost() != wasHost) {
		wasHost := ext_fleetServerHost()
		ext_fleetRosterDisk := fleet_ConfigVersion(ext_fleetRosterFile())
		ext_fleetServerDisk := fleet_ConfigVersion(ext_fleetServersFile())
	}
	if ext_fleetServerHost()
		return 0
	if ext_fleetReplicaWhole(ext_fleetRoster, ext_fleetRosterVer, ext_fleetRosterWant) {
		if fleet_ConfigBeats(ext_fleetRosterVer, ext_fleetRosterDisk) {
			if roster_Save(ext_fleetRosterFile(), ext_fleetRosterRows()
				, ext_fleetRosterVer.version, ext_fleetRosterVer.by
				, fleet_IsBench(ext_fleetRosterVer))
				ext_fleetRosterDisk := ext_fleetRosterVer
			else
				ext_fleetProblem("could not write the roster replica to "
					. ext_fleetRosterFile()
					. " - this macro cannot stand in as coordinator")
		}
		else {
			ext_fleetSayDivergent("roster", ext_fleetRosterVer, ext_fleetRosterDisk)
			ext_fleetHandUp("roster")
		}
	}
	if ext_fleetReplicaWhole(ext_fleetServers, ext_fleetServerVer, ext_fleetServerWant) {
		if fleet_ConfigBeats(ext_fleetServerVer, ext_fleetServerDisk) {
			if servers_Save(ext_fleetServersFile(), ext_fleetServerRows()
				, ext_fleetServerVer.version, ext_fleetServerVer.by
				, fleet_IsBench(ext_fleetServerVer))
				ext_fleetServerDisk := ext_fleetServerVer
			else
				ext_fleetProblem("could not write the servers replica to "
					. ext_fleetServersFile())
		}
		else {
			ext_fleetSayDivergent("servers", ext_fleetServerVer, ext_fleetServerDisk)
			ext_fleetHandUp("servers")
		}
	}
	return 1
}

;The fleet is running one configuration and this macro holds another, and the
;rule says ours stays.
;
;Only worth a word when the versions are equal and were written by different
;rows - both sides of a split edited separately, which no version can settle
;and which the lowest row wins arbitrarily. Being behind is ordinary and fixes
;itself; being tied means somebody's edit is sitting on this disk and will
;never reach the fleet, and nothing else would ever say so. The coordinator
;keeps the losing copy in a .conflict file; this is the half of that which the
;person looking at this macro can see.
ext_fleetSayDivergent(what, theirs, mine) {
	global ext_fleetSaidDivergent
	local key

	if (theirs.version != mine.version)
		return 0
	if (theirs.by = mine.by)
		return 0
	key := what "/" theirs.version "/" theirs.by
	if (ext_fleetSaidDivergent = key)
		return 0
	ext_fleetSaidDivergent := key
	return ext_fleetProblem("two versions of the " what " at " theirs.version
		. ": the fleet runs row " theirs.by "'s, this macro holds row " mine.by "'s")
}

;Is this version complete enough to act on?
ext_fleetReplicaWhole(store, ver, want) {
	return (ver.version > 0) && want && (store.Count = want)
}

;The coordinator is serving something no better than what is on this disk, so
;offer it what is here.
;
;This is the half that keeps the fleet from freezing on a stale copy. The
;safety rule on its own - never write a worse configuration over a better one -
;stops the damage but leaves the fleet running on whatever the macro that
;happened to take over was holding, with nobody able to correct it. So the
;macro that holds better sends it, and the coordinator takes it if the version
;says it is better. Sent once per version it has seen, not once per frame:
;every row of a configuration arrives separately and all of them would
;otherwise provoke a hand-up of their own.
;
;Nothing is sent when the versions are equal and were written by the same row -
;that is the same configuration, not a disagreement about it.
ext_fleetHandUp(what) {
	global ext_fleetSock, ext_fleetRosterVer, ext_fleetServerVer
	global ext_fleetRosterDisk, ext_fleetServerDisk, ext_fleetHandedUp
	local theirs, mine, rows, row, e, key

	if !ext_fleetSock
		return 0
	if (what = "roster")
		theirs := ext_fleetRosterVer, mine := ext_fleetRosterDisk
	else
		theirs := ext_fleetServerVer, mine := ext_fleetServerDisk
	if ((theirs.version = mine.version) && (theirs.by = mine.by))
		return 0
	if !fleet_ConfigBeats(mine, theirs)
		return 0
	key := fleet_HandUpKey(what, theirs, mine)
	if (ext_fleetHandedUp = key)
		return 0
	ext_fleetHandedUp := key
	if (what = "roster") {
		rows := roster_Load(ext_fleetRosterFile())
		for row, e in rows
			sock_SendLine(ext_fleetSock, fleet_Frame("SETROW"
				, Map("v", mine.version, "by", mine.by
				, "bench", fleet_IsBench(mine), "n", rows.Count
				, "row", e.row, "name", e.name, "role", e.role
				, "user", e.user, "machine", e.machine)))
		return rows.Count
	}
	rows := servers_Load(ext_fleetServersFile())
	for row, e in rows
		sock_SendLine(ext_fleetSock, servers_Frame("SETSERVER", e, mine, rows.Count))
	return rows.Count
}

;The version a frame says its configuration is on.
ext_fleetFrameVer(frame) {
	return { version: fleet_Num(fleet_Field(frame, "v"))
		, by: fleet_Num(fleet_Field(frame, "by"))
		;carried so that a configuration this macro took from the bench cannot
		;later be handed up to a real coordinator and win
		, bench: fleet_Num(fleet_Field(frame, "bench")) }
}
ext_fleetSameVer(ver, frame) {
	return (ver.version = fleet_Num(fleet_Field(frame, "v")))
		&& (ver.by = fleet_Num(fleet_Field(frame, "by")))
}

;The two files the fleet's configuration lives in on this machine. Named here
;rather than wherever a window happens to want them, because the replica is
;written whether or not anybody has a window open - and because the coordinator
;derives the second name from the first in exactly this way.
;Which fleet this macro belongs to: the name of the folder its configuration
;lives in. Not the fingerprint the beacon carries - see fleet_NewId.
;
;A macro holding a secret and no id has not been through ext_fleetMigrate yet,
;so the answer is derived rather than left empty: an empty id resolves to the
;flat file every fleet used to share, and a macro would read one fleet's
;roster while believing it was in another.
ext_fleetId() {
	global FleetId, FleetSecret

	return (FleetId != "") ? FleetId : fleet_LegacyId(FleetSecret)
}
ext_fleetRosterFile() {
	return fleet_RosterPath(A_WorkingDir, ext_fleetId())
}
ext_fleetServersFile() {
	return fleet_ServersPath(A_WorkingDir, ext_fleetId())
}

;Where this fleet's files are, for somebody about to go and look at them. The
;roster rather than the folder: the folder holds two files and this is the one
;anybody opens.
ext_fleetConfigDirLine() {
	return "This fleet's roster: " ext_FleetShort(ext_fleetRosterFile(), 52)
}

;The folder, created if it is not there.
;
;Said out loud when it cannot be, because every replica write and every edit
;goes into it: a folder that cannot be created would otherwise show up as a
;string of write failures with no first cause. A macro with no fleet yet has
;no folder to make, which is not a fault.
ext_fleetEnsureDir() {
	local why := fleet_EnsureDir(A_WorkingDir, ext_fleetId())

	if (why = "")
		return 1
	if (ext_fleetId() != "")
		ext_fleetProblem(why)
	return 0
}

;Move a configuration written before fleets had folders into this fleet's.
;
;Once per macro. The identity is written down rather than recomputed every
;time, so the fingerprint of the secret is used exactly once: the day the
;secret changes - a rebinding does it today - the folder does not move and
;nothing looks lost.
ext_fleetMigrate() {
	global FleetId, FleetSecret
	local why

	if ((FleetId != "") || (FleetSecret = ""))
		return 0
	ext_FleetSave("FleetId", fleet_LegacyId(FleetSecret))
	if ((why := fleet_MigrateConfig(A_WorkingDir, FleetId)) != "")
		ext_fleetProblem("this fleet's configuration could not be moved into a"
			. " folder of its own: " why)
	return 1
}

;The replicas as roster_Save and servers_Save want them: a frame is a Map of
;wire fields, and these files are written from objects.
ext_fleetRosterRows() {
	global ext_fleetRoster
	local row, f, out := Map()

	for row, f in ext_fleetRoster
		out[row] := { row: row
			, name: ext_FleetCell(f, "name")
			, role: ext_FleetCell(f, "role")
			, user: ext_FleetCell(f, "user")
			, machine: ext_FleetCell(f, "machine") }
	return out
}
ext_fleetServerRows() {
	global ext_fleetServers
	local slot, f, out := Map()

	for slot, f in ext_fleetServers
		out[slot] := servers_FromFields(slot, f)
	return out
}

;Tell the coordinator which field we are farming, when it changes. Called from
;the gather loop - the farm path - so a planter harvest or a booster trip,
;each its own function, never reports one, and the residents following this
;never chase the main anywhere but to farm. Sent only on a change, since the
;gather loop runs the same field many times over.
ext_fleetReportField(field) {
	global ext_fleetSock, ext_fleetMyField, fieldOverrideReason

	if (!ext_fleetSock || (field = ""))
		return 0
	;said, because from the followers' side a trip the main keeps to itself
	;looks exactly like an announcement that never arrived
	if !ext_fleetFollowReport() {
		ext_fleetNote("farming " field " for a " StrLower(fieldOverrideReason)
			. " trip - not announced, Advanced says followers skip those")
		return 0
	}
	if (field = ext_fleetMyField)
		return 0
	ext_fleetMyField := field
	ext_FleetSave("FleetLastField", field)
	ext_fleetNote("farming " field " - told the fleet")
	return sock_SendLine(ext_fleetSock, fleet_Frame("FIELD", Map("name", field)))
}

;Is this trip one worth moving the whole hive for?
;
;Natro gathers in four kinds of field, and they are not equally worth
;following. Its own field and the boosted field are: a fuzzy standing in the
;boosted field is the entire point of having one. A quest field is a trip the
;main makes for itself, and a planter field is one it makes for a planter -
;dragging five accounts along for either is movement for its own sake, which
;costs travel time and gains nothing.
;
;Which is a judgement about a particular setup rather than a fact, so it is
;four switches in Advanced. They are read on the main and nowhere else, since
;the main is what announces; on any other macro they do nothing at all.
;
;A suppressed trip leaves the last announcement standing rather than cancelling
;it: the residents stay in the field the main will come back to, which is
;where they would have to walk anyway.
ext_fleetFollowReport() {
	global fieldOverrideReason
	global FleetFollowOwn, FleetFollowBoost, FleetFollowQuest, FleetFollowPlanter

	switch fieldOverrideReason {
		case "Boost":   return FleetFollowBoost
		case "Quest":   return FleetFollowQuest
		case "Planter": return FleetFollowPlanter
	}
	return FleetFollowOwn
}

;The field this macro should gather to stay with the main, or "" when it is
;not following one. GOTO reaches only the roles roster_Follows admits, so a set
;follow field already means "I was told to follow"; the FieldDefault guard just
;refuses a name this build has no pattern for rather than letting the gather
;loop throw on the lookup. The name round-trips unchanged from the main, which
;gathered it, so it is a valid key by construction - the guard is for the day
;that stops being true.
ext_fleetFollowTarget() {
	global ext_fleetFollowField, FieldDefault

	;a role changed in the roster editor takes effect here without a restart -
	;see ext_fleetSetRole. While disconnected the last order stands: a dropped
	;connection is not a change of job, and reverting on every blip would walk
	;the macro back and forth for nothing.
	if ((ext_fleetFollowField = "") || !ext_fleetResident())
		return ""
	if !FieldDefault.Has(ext_fleetFollowField) {
		ext_fleetNote("cannot follow the main into " ext_fleetFollowField
			. ": this macro has no such field - farming its own")
		return ""
	}
	ext_fleetNote("gather trip: following the main into " ext_fleetFollowField)
	return ext_fleetFollowField
}

;Is this macro a follower right now: a fuzzy or a tad, in a fleet it is
;talking to?
;
;Such an account has one job, which is to stand in the main's field as soon
;as it can and for as long as it can. So everything else Natro would do is
;skipped - planters, quests, bugs, collecting, boosts, Mondo, the night - and
;the interrupts that would pull it out of the field do not apply: see
;ext_fleetSkipsTask and nm_GoGather. Only a full bag still sends it home,
;the way its own Natro is set to convert.
;
;A macro with Fleet switched off, or one the fleet turned away for good, is on
;its own again and farms like any Natro. The role is the last one heard, so a
;connection that drops does not turn a follower back into a farmer.
ext_fleetResident() {
	global FleetCheck, FleetRow, ext_fleetRefused, ext_fleetMyRole

	return FleetCheck && (FleetRow > 0) && (ext_fleetRefused = "")
		&& roster_Follows(ext_fleetMyRole)
}

;Should Natro's main loop skip this task? Everything but gathering, on a
;follower. One name, read by nm_Start, so the list of what a follower gives
;up cannot drift between places.
ext_fleetSkipsTask(task) {
	return (task != "GoGather") && ext_fleetResident()
}

;Should the gather in field be cut short, because the main has moved?
;
;Asked by the gather loop four times a second, so it reads memory and nothing
;else. A field this build has no pattern for is never a reason to leave: the
;next trip could not go there either, and the macro would walk back and forth
;to its own field for nothing.
ext_fleetFollowMoved(field) {
	global ext_fleetFollowField, ext_fleetMyRole, FieldDefault

	return ext_fleetResident() && FieldDefault.Has(ext_fleetFollowField)
		&& roster_FollowMoves(ext_fleetMyRole, ext_fleetFollowField, field)
}

;The main's field, from a GOTO or off the roster. Both say the same thing and
;both come here, so it is written down once, and only when it changes - the
;roster repeats it on every beat. An empty field is no news rather than an
;order to stop: a coordinator that has just taken over knows nothing yet, and
;the follower stays in the field the main will come back to.
ext_fleetSetFollow(field) {
	global ext_fleetFollowField

	if ((field = "") || (field == ext_fleetFollowField))
		return 0
	ext_fleetFollowField := field
	ext_fleetNote("the main is farming " field
		. (ext_fleetResident() ? " - following it now" : ""))
	return 1
}

;This account's role, as the fleet last said it. Kept apart from the live
;roster, which is emptied on every reconnect, because what this macro does
;between two connections must not depend on whether it is connected.
ext_fleetSetRole(role) {
	global ext_fleetMyRole
	local was := roster_Follows(ext_fleetMyRole)

	if ((role = "") || (role == ext_fleetMyRole))
		return 0
	ext_fleetMyRole := role
	;background.ahk reads the guiding star's charge on a guid only
	PostSubmacroMessage("background", 0x5554, 8, (role = "guid") ? 1 : 0)
	if (roster_Follows(role) && !was)
		ext_fleetNote("this account is " role ": it follows the main and does"
			. " nothing else - no planters, quests, bugs, collecting or boosts")
	else if (was && !roster_Follows(role))
		ext_fleetNote("this account is now " role ": it farms on its own again")
	return 1
}

;Leaving on purpose, which the fleet cannot tell from a crash on its own - both
;look like a socket closing. Saying so is what turns an offline row into no row
;at all. sock_SendLine flushes as it writes, so the frame is on the wire before
;the caller closes the socket a moment later.
ext_fleetSayLeaving() {
	global ext_fleetSock

	if !ext_fleetSock
		return 0
	return sock_SendLine(ext_fleetSock, fleet_Frame("LEAVE"))
}

;Say we are still here. Cheap, and it is what tells the coordinator apart from a
;macro that has quietly died.
ext_fleetBeat() {
	global ext_fleetSock, ext_fleetRosterDisk, ext_fleetTurnedAway

	;the heartbeat carries which configuration this macro holds, so that one
	;macro sitting on a different version from the rest can be seen rather than
	;deduced. It is the only symptom the stale-copy failure has.
	;A coordinator that has not proved itself ten seconds after the connection
	;opened never will: one older than this macro does not ask, and this macro
	;does not speak first. Said, and the next address is tried.
	if (ext_fleetSock && !fleet_SessionReady(ext_fleetSock) && (fleet_SessionAge(ext_fleetSock) > 10)) {
		ext_fleetProblem("the coordinator at " ext_fleetTrying " did not ask this macro to"
			. " prove itself: it is older than this macro. Update every macro of the fleet.")
		sock_Close(ext_fleetSock), ext_fleetSock := 0
		ext_fleetRetryLater()
		return
	}
	if ext_fleetSock {
		sock_SendLine(ext_fleetSock, fleet_Frame("HEARTBEAT"
			, Map("cv", ext_fleetRosterDisk.version, "cby", ext_fleetRosterDisk.by)))
		ext_fleetSayServer()
	} else if !ext_fleetTurnedAway
		;turned away, it knocks again on the backoff's clock and no other
		ext_fleetConnect()
	ext_fleetGuidQuiet()
}

;Reconnect later rather than in a tight loop. The delay grows to a minute so a
;coordinator that is down for the night does not mean a connection attempt every
;second until morning.
ext_fleetRetryLater() {
	global ext_fleetBackoff

	ext_fleetBackoff := Min(ext_fleetBackoff ? ext_fleetBackoff * 2 : 5, 60)
	SetTimer ext_fleetConnect, -ext_fleetBackoff * 1000
}

;Is there a coordinator, and should it be us?
;
;Two reasons to start one. Either nobody has spoken for the grace period, or we
;are the macro the panel named as host and somebody lower down the pecking order
;is standing in for us. The second is how the host takes its job back.
;
;The successor is simply the lowest live row. Nothing is negotiated: every macro
;holds the same roster, so every macro works out the same answer without sending
;a single message about it.
ext_fleetWatch() {
	global ext_fleetTerm, ext_fleetCoordRow, ext_fleetCoordSeen, ext_fleetSock
	global FleetRow, FleetHostRow, FleetGraceSecs
	local silent := (nowUnix() - ext_fleetCoordSeen), passedOver

	if (silent > FleetGraceSecs) {
		;Escalating, because one machine can carry several macros and losing it
		;takes all of their rows at once - so the obvious successor is often on
		;the machine that just died. One candidate is passed over per grace
		;period, which gives each a whole period to answer before the next is
		;asked, and it terminates: eventually every candidate ahead of us has
		;been passed over and we take the job ourselves.
		;
		;Counted off the silence rather than kept in a variable, because this
		;runs every five seconds and a counter incremented here would escalate
		;nine times a period.
		passedOver := (silent // FleetGraceSecs) - 1
		if (ext_fleetSuccessor(passedOver) = FleetRow)
			ext_fleetTakeOver("no coordinator for " silent "s")
		return
	}
	;the host reclaiming: only once the stand-in has actually been heard from,
	;so a host starting up does not fight a coordinator that is about to answer
	if ((FleetRow = FleetHostRow) && ext_fleetCoordRow && (ext_fleetCoordRow != FleetRow))
		ext_fleetAskBack()
}

;The host asks whoever is running the fleet to hand it back.
;
;It used to start a coordinator of its own beside the stand-in's, on a higher
;term, and leave the fleet to notice. On one PC that cannot work at all: the
;stand-in holds the port, the newcomer gives up after five seconds, and the
;host tried again every few seconds for ever. On two it split the fleet: the
;host and the alts changed places, each with the other's coordinator (the
;user's fleet, twenty hours).
;
;HOST is the order the coordinator already has for this: it tells everybody
;who is taking over and on which term, then stands down, and the row named
;starts the next one - see ext_fleetOnTakeOver. Asked again every twenty
;seconds for as long as it takes; a coordinator that refuses says why, on the
;problem line.
ext_fleetAskBack() {
	global ext_fleetSock, ext_fleetCoordRow, FleetRow
	static lastAt := 0

	if (!ext_fleetSock || ((nowUnix() - lastAt) < 20))
		return 0
	lastAt := nowUnix()
	ext_fleetNote("asking row " ext_fleetCoordRow " for the coordinator back")
	return sock_SendLine(ext_fleetSock, fleet_Frame("HOST", Map("row", FleetRow)))
}

;The term and the mandate, kept across a restart.
;
;Both were learnt from the fleet and forgotten when the macro closed. A host
;restarted came back on term 1 while the rest of the fleet remembered 6, and
;a macro that took over before hearing a coordinator named itself the one
;with the say. Written from a timer: this is called inside the socket
;dispatch, where a disk has no business.
ext_fleetKeep() {
	SetTimer ext_fleetKeepNow, -500
}
ext_fleetKeepNow() {
	global ext_fleetTerm, ext_fleetMandate, FleetTerm, FleetMandate

	if (FleetTerm != ext_fleetTerm)
		ext_FleetSave("FleetTerm", ext_fleetTerm)
	if (ext_fleetMandate && (FleetMandate != ext_fleetMandate))
		ext_FleetSave("FleetMandate", ext_fleetMandate)
}

;Whose turn it is to coordinate. Ours counts even when the roster is empty - a
;macro that has never reached a coordinator is still allowed to become one,
;otherwise the first one started would wait for ever.
;
;skip passes over that many candidates ahead of us, which is how the election
;gets past a successor that was on the same dead machine as the coordinator.
;Every macro holds the same roster and counts the same way, so they all reach
;the same answer without a message being sent about it.
ext_fleetSuccessor(skip := 0) {
	global ext_fleetPeers, FleetRow
	local row, p, ahead := []

	for row, p in ext_fleetPeers {
		if (p.Has("state") && (p["state"] != "online"))
			continue
		if (row < FleetRow)
			ahead.Push(row)
	}
	roster_Sort(ahead)
	return (skip < ahead.Length) ? ahead[skip + 1] : FleetRow
}

;Start a coordinator here, one term above whatever we last saw, and reconnect to
;it. The higher term is what makes the fleet follow us rather than the process
;we are replacing.
ext_fleetTakeOver(why) {
	global ext_fleetTerm, ext_fleetSock, ext_fleetCoordSeen, ext_fleetCoordPid
	global FleetPort, FleetSecret, FleetRow, exe_path32, ext_fleetMandate
	global ext_fleetLocalAddr, ext_fleetPrefer

	;A coordinator we started and which is still running is the coordinator. A
	;second one would be refused the port anyway, and leaving the first behind
	;is how a machine collects a handful of them - two accumulated in the test
	;VM before anybody noticed they were there.
	if (ext_fleetCoordPid && ProcessExist(ext_fleetCoordPid))
		return 0
	nm_setStatus("Starting", "Fleet coordinator`n" why)
	ext_fleetNote("starting a coordinator: " why)
	;one term above the last heard, given to the process and not taken here:
	;this macro's own term moves when that coordinator is heard, like anybody
	;else's. Counted here it stayed counted when the coordinator never came
	;up - the port taken - and left this macro a term ahead of the fleet.
	;
	;The one just started is where this macro goes. An address heard on a
	;higher term was tried before this machine's own and never forgotten, so
	;the macro that had just taken over went back to the coordinator it was
	;replacing.
	ext_fleetPrefer := ""
	;the failure is caught rather than swallowed: a wrong path here means no
	;coordinator ever starts, and the macro would otherwise retry for ever
	;against a launch that silently does nothing
	try
		Run '"' exe_path32 '" /script "' A_WorkingDir '\submacros\Fleet.ahk" '
			. FleetPort ' "' FleetSecret '" ' (ext_fleetTerm + 1) ' ' FleetRow
			;which fleet it is coordinating: the folder to read the roster out of,
			;and the identity to hand to the next macro that binds
			. ' "' ext_fleetRosterFile() '" "' ext_fleetId() '"'
			;and on whose behalf. The say travels with the order rather than
			;staying with the process, so standing in does not take it over; a
			;macro that has never seen a coordinator is creating the fleet and
			;holds its own.
			. ' ' (ext_fleetMandate ? ext_fleetMandate : FleetRow)
			;no label, and the one address to listen on - only ever under test
			. ((ext_fleetLocalAddr != "127.0.0.1") ? ' "" "' ext_fleetLocalAddr '"' : "")
			, , "Hide", &ext_fleetCoordPid
	catch as e {
		ext_fleetCoordPid := 0
		ext_fleetProblem("could not start a coordinator: " e.Message)
	}
	;give it a moment to bind before knocking, and drop the dead connection so
	;the next attempt starts from loopback again
	if ext_fleetSock
		sock_Close(ext_fleetSock), ext_fleetSock := 0
	ext_fleetCoordSeen := nowUnix()
	SetTimer ext_fleetConnect, -2000
	return 1
}

;Stop the coordinator this macro started.
;
;It is a separate process and nothing else would ever end it. The macro that
;launched it can be closed, or crash, and the coordinator carries on holding
;the port and shouting its beacon at the network for as long as the machine is
;up. The coordinator has an idle timeout of its own for the crash case; this is
;the ordinary one.
ext_fleetEndCoord() {
	global ext_fleetCoordPid

	if (ext_fleetCoordPid && ProcessExist(ext_fleetCoordPid))
		try ProcessClose(ext_fleetCoordPid)
	ext_fleetCoordPid := 0
	return 1
}

;Stop every coordinator of the fleet this macro is about to leave, including
;one started before the last restart. Without it a new fleet created on the
;same machine found the port taken by the old one - the takeover kept the old
;process as "the coordinator", since it was still running - and its macros
;were turned away until the old one gave up. The other macros of the fleet
;being left lose their coordinator and elect another, which is what leaving
;the machine that runs it means.
ext_fleetEndFleetCoord() {
	local n

	ext_fleetEndCoord()
	if (n := fleet_StopCoordinators(A_WorkingDir, ext_fleetId()))
		ext_fleetNote("stopped " n " coordinator" ((n > 1) ? "s" : "")
			. " of fleet " ext_fleetId() ", which this macro is leaving")
	return n
}

;Registered with OnExit beside the macro's own handler rather than inside it -
;upstream's exit path is not ours to edit, and OnExit takes more than one.
ext_fleetOnExit(*) {
	ext_fleetEndCoord()
	;the last lines are the ones that say why it stopped
	ext_fleetNoteFlush()
}

;Something went wrong in a way nobody would otherwise hear about.
;
;Almost everything in this subsystem is wrapped in a bare try, which is right
;for a repaint that failed and wrong for anything that matters. A fault goes in
;the fleet's own log where the panel shows it, and the last one is kept so a
;line of the panel can say so without scrolling.
ext_fleetProblem(text) {
	global ext_fleetLastProblem

	ext_fleetLastProblem := ext_fleetNote(text)
	return 1
}

;One line of what this macro saw the fleet do, or did about it: in the panel,
;and in a file of its own.
;
;The panel alone kept eighty lines in memory, so a macro restarted to try
;again - which is what anybody does when it seems not to work - lost exactly
;the lines that would have said why. The coordinator's log could only say what
;was sent, never whether it arrived or what was done with it.
;
;One file per macro folder, beside nm_config.ini rather than in a fleet's
;folder: it is the file somebody is asked to send, and it has to be there
;before this macro has joined anything, since failing to join is one of the
;things it records.
;
;Written from a timer, not here. Most notes are taken inside the socket
;dispatch, which holds Critical, and a disk there stalls every timer in a
;macro that is also sending keystrokes to a game - the reason the replica is
;written the same way. At most two hundred wait: a macro whose timers never
;run has bigger problems than its log, and the queue must not grow for ever.
ext_fleetNote(text) {
	global ext_fleetEvents, ext_fleetNotes
	local line := FormatTime(A_Now, "HH:mm:ss") "  " text

	ext_fleetEvents.InsertAt(1, line)
	while (ext_fleetEvents.Length > 80)
		ext_fleetEvents.Pop()
	if (ext_fleetNotes.Length < 200)
		ext_fleetNotes.Push(text)
	SetTimer ext_fleetNoteFlush, -1
	return line
}

;The queue is swapped for an empty one before it is written, so a note taken
;while this runs lands in the next batch rather than in the one being walked.
ext_fleetNoteFlush() {
	global ext_fleetNotes
	local pending := ext_fleetNotes, text

	ext_fleetNotes := []
	for _, text in pending
		fleet_Append("settings\fleet_macro.log", text)
}

;Bring the whole thing up. Called once, from the macro's start-up.
ext_fleetStart(why := "macro started") {
	global FleetCheck, FleetRow, FleetHostRow, ext_fleetRefused, ext_fleetMyField, FleetLastField
	global ext_fleetRosterDisk, ext_fleetServerDisk
	global FleetRosterPath, FleetServersPath, FleetHome, ext_fleetCopyOf
	global ext_fleetBackoff, ext_fleetTurnedAway, ext_fleetCoordSeen
	global ext_fleetTerm, ext_fleetMandate, FleetTerm, FleetMandate
	local rows

	;a refusal is forgotten the moment somebody sets this macro up again -
	;that is what being set up again means
	ext_fleetRefused := "", ext_fleetBackoff := 0, ext_fleetTurnedAway := 0
	;The grace period starts now. It ran from the last word of whatever
	;coordinator this macro had heard before - from never, on a fresh start -
	;so the first look, five seconds in, found no coordinator for a very long
	;time and started one at once. Seen on a real install: "no coordinator for
	;98s", five seconds after joining a fleet whose coordinator was up.
	ext_fleetCoordSeen := nowUnix()
	;before anything resolves a path: this fleet's configuration may still be
	;sitting in the one pair of files every fleet used to share
	ext_fleetMigrate()
	ext_fleetEnsureDir()
	;the two paths the settings window reads. Set here rather than only when
	;that window opens, so they follow a binding that moved this macro to
	;another fleet while the window was shut.
	FleetRosterPath := ext_fleetRosterFile()
	FleetServersPath := ext_fleetServersFile()
	;what this machine already holds, so the first configuration that arrives
	;can be compared against it rather than trusted on sight
	ext_fleetRosterDisk := fleet_ConfigVersion(ext_fleetRosterFile())
	ext_fleetServerDisk := fleet_ConfigVersion(ext_fleetServersFile())
	;listening costs nothing and an unbound macro needs it most: it is how the
	;join dialog finds a fleet to join in the first place
	ext_fleetDiscover()
	;the first line of every run, with the date the other lines leave out, so a
	;file holding several sessions can be told apart - and so a macro that is
	;not in a fleet at all says that, rather than leaving an empty file
	ext_fleetNote(why " " FormatTime(A_Now, "yyyy-MM-dd")
		. ((FleetRow > 0) ? " - row " FleetRow ", fleet " ext_fleetId() : " - not in a fleet")
		. (FleetCheck ? "" : ", talking to the fleet is switched off"))
	;A macro set up before places were kept takes the one it runs from: there
	;is no telling, the first time, whether this is the original. A copy made
	;before this version is caught by the coordinator instead, while the
	;original is connected - see fleet_OnHello.
	if ((FleetRow > 0) && (FleetHome = ""))
		ext_FleetSave("FleetHome", ext_fleetHomeHere())
	;A copy says nothing to the fleet until somebody says what it is for. Not
	;even when the original is off: a test copy started while the real macro
	;was restarting would take its row, and the tads would follow the copy.
	if fleet_IsCopy(FleetRow, FleetHome, ext_fleetHomeHere()) {
		rows := roster_Load(ext_fleetRosterFile())
		ext_fleetCopyOf := rows.Has(FleetRow) ? rows[FleetRow]
			: { row: FleetRow, name: "row " FleetRow, role: "", user: "", machine: "" }
		ext_fleetCopyOf.home := FleetHome
		ext_fleetNote("this folder is a copy of " ext_fleetCopyOf.name
			. ", set up in " fleet_HomeText(FleetHome) " - not talking to the fleet")
		;asked only of a copy that would talk: with the box unticked it is out of
		;the fleet already, and ticking it comes back here
		if FleetCheck
			SetTimer ext_FleetCopyGUI, -1500
		return 0
	}
	if (!FleetCheck || (FleetRow <= 0))
		return 0
	;The field this macro last announced, said again by the first HELLO. A main
	;restarted used to say nothing until its first gather trip - which comes
	;after Mondo and the planters, and was measured at ten minutes on a real
	;install - so a follower that had restarted too had nowhere to go. It is
	;almost always where the main is about to farm anyway; if not, the main's
	;first trip puts it right.
	ext_fleetMyField := FleetLastField
	;where the fleet had got to when this macro last ran - see ext_fleetKeep
	ext_fleetTerm := Max(ext_fleetTerm, fleet_Num(FleetTerm))
	if !ext_fleetMandate
		ext_fleetMandate := fleet_Num(FleetMandate)
	;the role from this machine's copy of the roster, so a follower behaves as
	;one from its first trip rather than from whenever it reaches the fleet
	rows := roster_Load(ext_fleetRosterFile())
	if rows.Has(FleetRow)
		ext_fleetSetRole(rows[FleetRow].role)
	;The designated host looks before it starts a coordinator. It used to start
	;one at once, and a fleet already being run - by a stand-in, while the host
	;was away - then had two. Four and a half seconds: a coordinator on this
	;machine answers at once, and one elsewhere is heard within two beacons.
	ext_fleetConnect()
	if (FleetRow = FleetHostRow)
		SetTimer ext_fleetHostStart, -4500
	SetTimer ext_fleetBeat, 10000
	SetTimer ext_fleetWatch, 5000
	return 1
}

;The host, a moment after starting: seated with a coordinator, it asks for its
;job in its own time - see ext_fleetAskBack. Nobody answered, and it starts
;the fleet's.
ext_fleetHostStart() {
	global ext_fleetSock, ext_fleetCoordRow, FleetCheck, FleetRow, FleetHostRow

	if (!FleetCheck || (FleetRow != FleetHostRow) || (ext_fleetSock && ext_fleetCoordRow))
		return 0
	return ext_fleetTakeOver("this macro coordinates by default")
}

;Stop talking to the fleet, without killing a coordinator that other macros may
;still be using.
ext_fleetStop() {
	global ext_fleetSock, ext_fleetPeers, ext_fleetServers, ext_fleetServerVer
	global ext_fleetRoster, ext_fleetRosterVer, ext_fleetHandedUp

	;nothing known about the fleet survives not being connected to it
	ext_fleetPeers.Clear()
	ext_fleetServers.Clear(), ext_fleetServerVer := { version: -1, by: -1 }
	ext_fleetRoster.Clear(), ext_fleetRosterVer := { version: -1, by: -1 }
	ext_fleetHandedUp := ""
	SetTimer ext_fleetBeat, 0
	SetTimer ext_fleetWatch, 0
	SetTimer ext_fleetConnect, 0
	SetTimer ext_fleetHostStart, 0
	if ext_fleetSock
		sock_Close(ext_fleetSock), ext_fleetSock := 0
	return 1
}

;How the fleet looks from here, for the panel to draw. Rows in order, because a
;list that reshuffles itself between refreshes is unreadable.
ext_fleetView() {
	global ext_fleetPeers
	local keys := [], row, out := []

	for row, _ in ext_fleetPeers
		keys.Push(row)
	roster_Sort(keys)
	for _, row in keys
		out.Push(ext_fleetPeers[row])
	return out
}

;One line for the panel's header: whether we are connected, to whom, and on
;which term.
ext_fleetSummary() {
	global ext_fleetSock, ext_fleetTerm, ext_fleetCoordRow, ext_fleetCoordSeen
	global FleetCheck, ext_fleetFoundAt, ext_fleetRefused, ext_fleetCopyOf
	local silent, config

	if IsObject(ext_fleetCopyOf)
		return "A copy of " ext_fleetCopyOf.name " - not talking to the fleet"
	if !FleetCheck
		return "Fleet is off"
	;said plainly, because "listening for a coordinator" would be a lie - this
	;macro has stopped looking and somebody has to do something about it
	if (ext_fleetRefused != "")
		return "The fleet refused this macro: " ext_fleetRefused
			. " - set it up again to rejoin"
	if !ext_fleetSock {
		return ext_fleetFoundAt
			? "Found a coordinator at " ext_fleetFoundAt " - connecting"
			: "Listening for a coordinator on the network"
	}
	silent := nowUnix() - ext_fleetCoordSeen
	;named rather than numbered. "row 1" means nothing to somebody wondering
	;which machine to go and look at; the account and the machine mean
	;everything, and the address it was reached on says less than either now
	;that the machine can be named.
	;
	;The term and the configuration version are left out while they say
	;nothing worth acting on: they are how the fleet keeps itself straight,
	;not something a person reads. The version comes back the moment this
	;macro disagrees with the fleet, which is the one time it matters.
	config := ext_fleetConfigLine()
	return "Run by " ext_FleetOr(ext_fleetCoordWho(), "a macro it cannot name yet")
		. (InStr(config, "holds") ? " - " config : "")
		. ((silent > 15) ? " - not heard from for " silent "s" : "")
}

;The Fleet window - what the fleet is doing, and nothing else.
;
;Configuration lives in its own window behind the Settings button. The two are
;used at completely different rates: setting a macro up happens once per
;machine, watching the fleet happens all night. Making the second wade through
;the first was the whole problem with the panel this replaces.
;
;The seats are the point. A private server is six places, and every rule in the
;queue is about who holds one - so the window draws places rather than listing
;rows. The log underneath says why they changed hands, which a picture cannot.

;How many seat cards exist. They are made once and then shown, hidden and
;repainted: rebuilding controls every second flickers and leaks window handles.
FLEET_SEATS_MAIN := 12
;Reserve and offline get a row each rather than sharing one. A macro parked in
;the reserve server and a macro that is not running are opposite situations -
;one is ready, one needs attention - and lining them up together invites
;reading either as the other.
FLEET_SEATS_RESERVE := 6
FLEET_SEATS_OFFLINE := 6
;A card is a bordered backing with three labels inset into it. Three, because
;a Text control carries one font and the account has to be the thing the eye
;lands on; a backing, because the border has to go round the card rather than
;round each of its lines. 94 by 48 on a 98 by 54 pitch.
FLEET_CARD_W := 94
FLEET_CARD_H := 48

ext_FleetGUI(*) {
	global FleetGui, FLEET_SEATS_MAIN, FLEET_SEATS_RESERVE, FLEET_SEATS_OFFLINE
	local i

	if (IsSet(FleetGui) && IsObject(FleetGui)) {
		FleetGui.Show()
		return
	}
	FleetGui := Gui("+AlwaysOnTop +Border", "Fleet")
	FleetGui.OnEvent("Close", ext_FleetGUIClose)
	FleetGui.SetFont("s8 cDefault Norm", "Tahoma")

	FleetGui.Add("Text", "x16 y8 w588 vFleetSummary", ext_fleetSummary())
	;What this account is doing, in a sentence - the question everybody opens
	;this window to answer, which the seats only answer about the others.
	FleetGui.SetFont("s8 cDefault Bold")
	FleetGui.Add("Text", "x16 y24 w588 vFleetMine", ext_fleetMyJob())

	FleetGui.Add("Text", "x16 y46 w300 vFleetMainLabel", "MAIN SERVER")
	FleetGui.Add("Text", "x404 y46 w200 Right vFleetMainCount", "")
	FleetGui.Add("Text", "x16 y174 w300 vFleetReserveLabel", "RESERVE")
	FleetGui.Add("Text", "x404 y174 w200 Right vFleetReserveCount", "")
	FleetGui.Add("Text", "x16 y248 w300 vFleetOfflineLabel", "OFFLINE")
	FleetGui.Add("Text", "x404 y248 w200 Right vFleetOfflineCount", "")
	FleetGui.SetFont("Norm")

	;seat cards, six to a row
	Loop FLEET_SEATS_MAIN {
		i := A_Index - 1
		ext_FleetMakeCard("FleetSeatM" A_Index, 16 + Mod(i, 6) * 98, 64 + (i // 6) * 54)
	}
	Loop FLEET_SEATS_RESERVE {
		i := A_Index - 1
		ext_FleetMakeCard("FleetSeatR" A_Index, 16 + Mod(i, 6) * 98, 192)
	}
	Loop FLEET_SEATS_OFFLINE {
		i := A_Index - 1
		ext_FleetMakeCard("FleetSeatO" A_Index, 16 + Mod(i, 6) * 98, 266)
	}
	;the colours say something, so the window says what
	FleetGui.SetFont("s8 c808080 Norm", "Tahoma")
	FleetGui.Add("Text", "x16 y322 w588"
		, "Click a card for details.   Yellow: a follower not in the main's field.   Pink: not heard from.   Grey: offline.")
	FleetGui.SetFont("s8 cDefault Norm", "Tahoma")

	;newest first, so the line that just appeared is the one on screen and
	;nothing has to be scrolled
	FleetGui.Add("Text", "x16 y340 w588 h1 +0x10")
	FleetGui.SetFont("s8", "Consolas")
	FleetGui.Add("Edit", "x16 y348 w588 h112 ReadOnly -Wrap +VScroll vFleetLog", "")
	FleetGui.SetFont("s8 cDefault Norm", "Tahoma")

	FleetGui.Add("Button", "x16 y468 w100 h26", "Settings").OnEvent("Click", ext_FleetSetupGUI)
	FleetGui.Add("Button", "x504 y468 w100 h26", "Close").OnEvent("Click", ext_FleetGUIClose)

	ext_FleetRefresh()
	SetTimer ext_FleetRefresh, 1000
	FleetGui.Show("w620 h506")
}

ext_FleetGUIClose(*) {
	global FleetGui

	SetTimer ext_FleetRefresh, 0
	;the detail window belongs to a card in this one, so it goes too
	ext_FleetPeerClose()
	if (IsSet(FleetGui) && IsObject(FleetGui))
		FleetGui.Destroy(), FleetGui := ""
}

;Repaint the seats and the log. Called every second, so it only ever changes
;text and colour on controls that already exist.
ext_FleetRefresh() {
	global FleetGui, ext_fleetEvents
	global FLEET_SEATS_MAIN, FLEET_SEATS_RESERVE, FLEET_SEATS_OFFLINE
	local main := [], reserve := [], offline := [], p

	if !(IsSet(FleetGui) && IsObject(FleetGui))
		return
	try FleetGui["FleetSummary"].Text := ext_fleetSummary()
	try FleetGui["FleetMine"].Text := ext_fleetMyJob()

	;State decides first and the server only afterwards: a macro that is not
	;running belongs under OFFLINE whatever server it was last seen in, since
	;what it needs is attention rather than a place in a queue. Nothing reports
	;a server yet, so RESERVE stays empty until the queue does - and an empty
	;section says so rather than borrowing the offline macros to look busy.
	for _, p in ext_fleetView() {
		if (ext_FleetCell(p, "state") != "online")
			offline.Push(p)
		else if (ext_FleetCell(p, "server") = "reserve")
			reserve.Push(p)
		else
			main.Push(p)
	}

	ext_FleetPaintRow("FleetSeatM", FLEET_SEATS_MAIN, main, 1)
	ext_FleetPaintRow("FleetSeatR", FLEET_SEATS_RESERVE, reserve, 0)
	ext_FleetPaintRow("FleetSeatO", FLEET_SEATS_OFFLINE, offline, 0)
	try FleetGui["FleetMainCount"].Text := main.Length " / " ext_fleetCapacity()
	try FleetGui["FleetReserveCount"].Text := reserve.Length ? reserve.Length : "none"
	try FleetGui["FleetOfflineCount"].Text := offline.Length ? offline.Length : "none"

	try FleetGui["FleetLog"].Value := ext_fleetEvents.Length
		? ext_FleetJoin(ext_fleetEvents)
		: "Nothing has happened yet."
}

;Fill the cards of one section, and hide the ones nobody needs. Free places are
;only drawn in the main server: an empty reserve is not a place waiting to be
;filled, it is simply nothing.
ext_FleetPaintRow(prefix, pool, list, showFree) {
	global ext_fleetSeatRow
	local i, p, free := showFree ? ext_fleetCapacity() : 0

	Loop pool {
		i := A_Index
		;more accounts than cards: the last card says how many are not drawn,
		;rather than the section quietly stopping at six
		if ((i = pool) && (list.Length > pool)) {
			ext_FleetSetCard(prefix i, "+" (list.Length - pool + 1) " more", ""
				, "see Settings", "E6E6E6", true)
			ext_fleetSeatRow[prefix i] := 0
		}
		else if (i <= list.Length) {
			p := list[i]
			ext_FleetSetCard(prefix i, ext_FleetSeatName(p), ext_FleetSeatRole(p)
				, ext_FleetSeatFoot(p), ext_FleetSeatColour(p), true)
			ext_fleetSeatRow[prefix i] := ext_FleetNum(p, "row")
		}
		else if (i <= free) {
			ext_FleetSetCard(prefix i, "", "free", "", "E6E6E6", true)
			ext_fleetSeatRow[prefix i] := 0
		}
		else {
			ext_FleetSetCard(prefix i, "", "", "", "E6E6E6", false)
			ext_fleetSeatRow[prefix i] := 0
		}
	}
}

;One card: the account large, then its role, then the machine it runs on. That
;order is the point - the account is what a decision is made about, the machine
;only matters once something has to be fixed.
;
;Four controls, not three. The backing carries the border and the fill; the
;labels are inset two pixels into it so the border reads as a frame round the
;whole card instead of a line under each of its lines.
ext_FleetMakeCard(key, x, y) {
	global FleetGui, FLEET_CARD_W, FLEET_CARD_H
	local suffix, w := FLEET_CARD_W - 4

	FleetGui.Add("Text", "x" x " y" y " w" FLEET_CARD_W " h" FLEET_CARD_H " Border v" key "b", "")
	FleetGui.SetFont("s10 cDefault Bold", "Tahoma")
	FleetGui.Add("Text", "x" (x + 2) " y" (y + 3) " w" w " h18 Center v" key "n", "")
	FleetGui.SetFont("s8 cDefault Norm", "Tahoma")
	FleetGui.Add("Text", "x" (x + 2) " y" (y + 21) " w" w " h13 Center v" key "r", "")
	FleetGui.SetFont("s7 c606060 Norm", "Tahoma")
	FleetGui.Add("Text", "x" (x + 2) " y" (y + 34) " w" w " h11 Center v" key "m", "")
	FleetGui.SetFont("s8 cDefault Norm", "Tahoma")
	for _, suffix in ["b", "n", "r", "m"]
		FleetGui[key suffix].OnEvent("Click", ext_FleetSeatClick)
}

;The four controls of one card, painted as a block so they read as one. The
;backing is painted first and the labels over it, so a card never shows one
;macro's name on another's colour even for a frame.
ext_FleetSetCard(key, name, role, machine, colour, shown) {
	global FleetGui
	local parts := [["b", ""], ["n", name], ["r", role], ["m", machine]], e, ctrl

	for _, e in parts {
		try ctrl := FleetGui[key e[1]]
		catch
			continue
		;the fill is reapplied every time rather than only when it changes:
		;Windows does not repaint a static control's background on its own, and
		;a card that kept the colour of whoever sat there before is the bug this
		;guards against
		ctrl.Opt("Background" colour)
		ctrl.Text := e[2]
		ctrl.Visible := shown
		ctrl.Redraw()
	}
}

;A card was clicked. The control's own name says which seat it is, which saves
;binding a handler per row - the rows move between seats on every refresh, the
;seats do not.
ext_FleetSeatClick(ctrl, *) {
	global ext_fleetSeatRow
	local key := SubStr(ctrl.Name, 1, -1)

	if (ext_fleetSeatRow.Has(key) && ext_fleetSeatRow[key])
		ext_FleetPeerGUI(ext_fleetSeatRow[key])
}

;The title of a card, and of the detail window.
;
;The Roblox username comes first because that is the account - it is what the
;fleet makes decisions about and what a person recognises. The roster's own
;label is the fallback, and since the setup dialog fills that in with the
;computer name, a fleet whose accounts have no username set showed a wall of
;machine names with the machine repeated underneath. The row number is the last
;resort, because an untitled card is unreadable.
ext_FleetSeatName(p) {
	local user := ext_FleetCell(p, "user"), name := ext_FleetCell(p, "name")

	if (user != "")
		return user
	return (name != "") ? name : "row " ext_FleetNum(p, "row")
}

;The third line of a card. The machine, and the roster label beside it when
;that label is saying something the headline is not - with no username set the
;label *is* the headline, and repeating it under itself tells nobody anything.
ext_FleetSeatFoot(p) {
	local machine := ext_FleetCell(p, "machine"), name := ext_FleetCell(p, "name")

	if ((name = "") || (name = machine) || (ext_FleetCell(p, "user") = ""))
		return machine
	return name " - " machine
}

;Colour says state at a glance, which is the whole reason for drawing seats
;rather than listing rows.
ext_FleetSeatColour(p) {
	global ext_fleetPeers

	switch roster_SeatState(p, roster_LeadField(ext_fleetPeers)) {
		case "offline": return "DCDCDC"
		case "silent": return "F5E0D8"
		case "away": return "FFF1B8"
	}
	if (ext_FleetCell(p, "guiding") != "")
		return "FAE8C6"
	return "DCE8F5"
}
;The middle line of a card: the role, and the field for the accounts whose field
;is the point - the main, and the two that follow it. "fuzzy - Bamboo" under a
;main in Pine Tree is what makes a follower that is not following visible.
ext_FleetSeatRole(p) {
	local role := ext_FleetCell(p, "role"), field := ext_FleetCell(p, "field")

	if ((field != "") && ((role = "main") || roster_Follows(role)))
		return role " - " field
	return role
}

;What this account is doing, as one sentence for the top of the panel.
ext_fleetMyJob() {
	global FleetCheck, FleetRow, ext_fleetMyRole, ext_fleetFollowField, ext_fleetMyField
	global FieldDefault, ext_fleetRefused

	if (!FleetCheck || (FleetRow <= 0) || (ext_fleetRefused != ""))
		return "This account is not in a fleet."
	if (ext_fleetMyRole = "")
		return "This account: role not known yet."
	if (ext_fleetMyRole = "main")
		return "This account is the main"
			. ((ext_fleetMyField != "") ? ", and the followers are sent to " ext_fleetMyField "." : ".")
	if roster_Follows(ext_fleetMyRole) {
		if (ext_fleetFollowField = "")
			return "This account (" ext_fleetMyRole ") follows the main - waiting for it to say where it farms."
		if !FieldDefault.Has(ext_fleetFollowField)
			return "This account (" ext_fleetMyRole ") cannot follow the main into " ext_fleetFollowField
				. ": this macro has no pattern for that field."
		return "This account (" ext_fleetMyRole ") follows the main into " ext_fleetFollowField "."
	}
	return "This account (" ext_fleetMyRole ") farms its own field."
}

;Six by default, and whatever the panel says if that ever changes.
ext_fleetCapacity() {
	global FleetCapacity

	return (IsSet(FleetCapacity) && (FleetCapacity > 0)) ? FleetCapacity : 6
}

ext_FleetJoin(arr) {
	local out := "", v

	for _, v in arr
		out .= v "`r`n"
	return out
}

;A roster frame carries whatever the coordinator chose to send, so a field that
;is not there is normal rather than a fault.
ext_FleetCell(fields, name) {
	return fields.Has(name) ? fields[name] : ""
}

;The same, as a number. A frame carries text, and a field an older coordinator
;never sent arrives empty rather than zero - Integer("") would throw.
ext_FleetNum(fields, name) {
	local v := ext_FleetCell(fields, name)

	return (v != "") ? Integer(v) : 0
}

;--- one account, in detail ---------------------------------------------------
;
;A card is three lines because three is what can be read at a glance across
;twelve of them. Everything else about a macro lives here, one click away.
;
;Some of these are deliberately placeholders. The queue that will report boost
;tokens and guiding stars is not written yet, so those lines say they have not
;been reported rather than showing a zero that reads as a measurement. When the
;queue starts sending CHARGE and GUIDING, this panel shows it with no further
;change - the protocol already carries both.

ext_FleetPeerGUI(row) {
	global FleetPeerGui, FleetPeerShown

	FleetPeerShown := row
	if (IsSet(FleetPeerGui) && IsObject(FleetPeerGui)) {
		ext_FleetPeerDraw()
		FleetPeerGui.Show()
		return
	}
	FleetPeerGui := Gui("+AlwaysOnTop +Border", "Fleet - account")
	FleetPeerGui.OnEvent("Close", ext_FleetPeerClose)

	FleetPeerGui.SetFont("s12 cDefault Bold", "Tahoma")
	FleetPeerGui.Add("Text", "x16 y12 w348 vPeerName", "")
	FleetPeerGui.SetFont("s8 cDefault Norm", "Tahoma")
	FleetPeerGui.Add("Text", "x16 y40 w348 vPeerSub", "")
	FleetPeerGui.Add("Text", "x16 y62 w348 h1 +0x10")

	;who and where
	ext_FleetPeerLine("PeerWhere", 74, "Server")
	ext_FleetPeerLine("PeerField", 96, "Field")
	ext_FleetPeerLine("PeerUser", 118, "Roblox user")
	ext_FleetPeerLine("PeerLabel", 140, "Roster label")
	ext_FleetPeerLine("PeerMachine", 162, "Machine")
	;read off the server list rather than off a flag on this account: an
	;account can own more than one server, which is the whole reason the flag
	;was taken off the roster
	ext_FleetPeerLine("PeerOwns", 184, "Owns")
	FleetPeerGui.Add("Text", "x16 y210 w348 h1 +0x10")
	;the queue, once it exists
	ext_FleetPeerLine("PeerTokens", 222, "Boost tokens")
	ext_FleetPeerLine("PeerGuiding", 244, "Guiding star")
	FleetPeerGui.Add("Text", "x16 y270 w348 h1 +0x10")
	;the link itself
	ext_FleetPeerLine("PeerRtt", 282, "Response time")
	ext_FleetPeerLine("PeerSeen", 304, "Last heard from")
	;which configuration this particular macro is holding. Per account rather
	;than once for the fleet, because the failure worth seeing is one macro
	;sitting on a version of its own.
	ext_FleetPeerLine("PeerConfig", 326, "Configuration")

	FleetPeerGui.Add("Button", "x264 y362 w100 h26", "Close").OnEvent("Click", ext_FleetPeerClose)

	ext_FleetPeerDraw()
	SetTimer ext_FleetPeerDraw, 1000
	FleetPeerGui.Show("w380 h400")
}

;Label left, value right. Every line the same shape reads faster than sentences.
ext_FleetPeerLine(name, y, label) {
	global FleetPeerGui

	FleetPeerGui.SetFont("s8 c808080 Norm", "Tahoma")
	FleetPeerGui.Add("Text", "x16 y" y " w110", label)
	FleetPeerGui.SetFont("s8 cDefault Norm", "Tahoma")
	FleetPeerGui.Add("Text", "x132 y" y " w232 v" name, "")
}

ext_FleetPeerClose(*) {
	global FleetPeerGui

	SetTimer ext_FleetPeerDraw, 0
	if (IsSet(FleetPeerGui) && IsObject(FleetPeerGui))
		FleetPeerGui.Destroy(), FleetPeerGui := ""
}

ext_FleetPeerDraw() {
	global FleetPeerGui, FleetPeerShown, ext_fleetPeers
	local p, guiding, left, rtt

	if !(IsSet(FleetPeerGui) && IsObject(FleetPeerGui))
		return
	;the account can leave the fleet while its panel is open, and a panel
	;showing the last thing it said would be a lie
	if !ext_fleetPeers.Has(FleetPeerShown) {
		try FleetPeerGui["PeerName"].Text := "Gone"
		try FleetPeerGui["PeerSub"].Text := "This account is no longer in the fleet."
		return
	}
	p := ext_fleetPeers[FleetPeerShown]
	try FleetPeerGui["PeerName"].Text := ext_FleetSeatName(p)
	try FleetPeerGui["PeerSub"].Text := ext_FleetCell(p, "role")
		. " - " ext_FleetCell(p, "state")

	;no server field until the queue assigns one, so being seated is as much as
	;can honestly be said
	try FleetPeerGui["PeerWhere"].Text := (ext_FleetCell(p, "server") != "")
		? ext_FleetCell(p, "server")
		: ((ext_FleetCell(p, "state") = "online") ? "main server" : "not seated")
	try FleetPeerGui["PeerField"].Text := ext_FleetOr(ext_FleetCell(p, "field"), "not farming")
	try FleetPeerGui["PeerUser"].Text := ext_FleetOr(ext_FleetCell(p, "user")
		, "not set - the cards fall back to the label below")
	try FleetPeerGui["PeerLabel"].Text := ext_FleetOr(ext_FleetCell(p, "name"), "none")
	try FleetPeerGui["PeerMachine"].Text := ext_FleetOr(ext_FleetCell(p, "machine"), "unknown")
	try FleetPeerGui["PeerOwns"].Text := ext_FleetOr(ext_fleetOwnedBy(FleetPeerShown)
		, "no server")

	;250 is a full charge, which is what a guiding star costs
	try FleetPeerGui["PeerTokens"].Text := (ext_FleetNum(p, "charge") > 0)
		? ext_FleetNum(p, "charge") " / 250"
		: "not reported yet"
	guiding := ext_FleetCell(p, "guiding")
	left := ext_FleetNum(p, "until") - nowUnix()
	try FleetPeerGui["PeerGuiding"].Text := (guiding = "")
		? "none"
		: guiding . ((left > 0)
			? " - " Floor(left / 60) ":" Format("{:02}", Mod(left, 60)) " left"
			: " - over")

	rtt := ext_FleetCell(p, "rtt")
	try FleetPeerGui["PeerRtt"].Text := ((rtt != "") && (Integer(rtt) >= 0))
		? Integer(rtt) " ms"
		: "not measured yet"
	try FleetPeerGui["PeerSeen"].Text := ext_FleetAgo(ext_FleetNum(p, "seen"))
	try FleetPeerGui["PeerConfig"].Text := ext_FleetPeerConfig(p)
}

;What configuration one macro says it is holding, against what the fleet runs.
;
;"in step" rather than a version number when they agree, because the number
;only matters when it is the wrong one - and a panel of matching numbers is a
;panel nobody reads.
ext_FleetPeerConfig(p) {
	global ext_fleetRosterVer
	local v := ext_FleetNum(p, "cv"), by := ext_FleetNum(p, "cby")

	if !v
		return "has not said"
	if ((v = ext_fleetRosterVer.version) && (by = ext_fleetRosterVer.by))
		return "v" v ", in step with the fleet"
	return "v" v " by row " by " - THE FLEET RUNS v" ext_fleetRosterVer.version
		. " by row " ext_fleetRosterVer.by
}

ext_FleetOr(value, fallback) {
	return (value != "") ? value : fallback
}

;"4s ago" rather than a clock time: what a reader wants to know is how stale
;this is, not what time it was.
ext_FleetAgo(stamp) {
	local age

	if (stamp <= 0)
		return "never"
	age := nowUnix() - stamp
	if (age < 60)
		return age "s ago"
	if (age < 3600)
		return Floor(age / 60) "m " Mod(age, 60) "s ago"
	return Floor(age / 3600) "h " Mod(Floor(age / 60), 60) "m ago"
}

;--- settings, in a window of their own --------------------------------------

;Three sections, and the first one has no fields at all any more.
;
;It used to ask you to invent row numbers, type them into a table, then go to
;every other machine and pick which row it was and retype the secret. That is
;building the directory before anything can talk. Binding turns it round: the
;two sides find each other, and the table fills itself in as macros arrive.
ext_FleetSetupGUI(*) {
	global FleetSetupGui, FleetRoster, FleetRosterPath, FleetServersPath
	local GuiCtrl

	if (IsSet(FleetSetupGui) && IsObject(FleetSetupGui)) {
		FleetSetupGui.Show()
		return
	}
	FleetRosterPath := ext_fleetRosterFile()
	FleetRoster := roster_Load(FleetRosterPath)
	FleetServersPath := ext_fleetServersFile()

	FleetSetupGui := Gui("+AlwaysOnTop +Border", "Fleet - settings")
	FleetSetupGui.OnEvent("Close", ext_FleetSetupClose)
	FleetSetupGui.SetFont("s8 cDefault Bold", "Tahoma")
	FleetSetupGui.Add("GroupBox", "x8 y4 w584 h68", "1 - this macro")
	FleetSetupGui.Add("GroupBox", "x8 y76 w584 h66", "2 - the servers, shared with the fleet")
	FleetSetupGui.Add("GroupBox", "x8 y146 w584 h150", "3 - the accounts")
	FleetSetupGui.SetFont("Norm")

	FleetSetupGui.Add("Text", "x18 y22 w420 h36 vFleetWho", "")
	FleetSetupGui.Add("Button", "x446 y20 w136 h22 vFleetAct1", "").OnEvent("Click", ext_FleetAct1)
	FleetSetupGui.Add("Button", "x446 y44 w136 h22 vFleetAct2", "").OnEvent("Click", ext_FleetAct2)

	;Two edit boxes used to sit here, one main and one reserve, typed again on
	;every machine. There can be any number of reserves now and each one names
	;the account that owns it, which is a table rather than a pair of fields -
	;so it has a window, and this says what is in it.
	FleetSetupGui.Add("Text", "x18 y94 w460 h40 vFleetServerSummary", "")
	FleetSetupGui.Add("Button", "x486 y96 w96 h22", "Servers").OnEvent("Click", ext_FleetServersGUI)
	FleetSetupGui.Add("Button", "x486 y119 w96 h20", "Guid hop").OnEvent("Click", ext_FleetHopGUI)

	;no row column: the numbers are assigned at binding and nobody needs to see
	;them. They are still in Advanced for the day something has to be matched up
	;against a log.
	;no Owner column either: owning a server is a fact about the server, and it
	;is set beside the server's own link
	FleetSetupGui.Add("ListView", "x16 y164 w340 h122 -Multi vFleetRosterList"
		, ["Name", "Role", "Roblox user"])
	FleetSetupGui["FleetRosterList"].OnEvent("ItemSelect", ext_FleetRosterSelect)
	FleetSetupGui.Add("Text", "x364 y168 w36", "Name:")
	FleetSetupGui.Add("Edit", "x404 y166 w178 h18 vFleetEditName")
	FleetSetupGui.Add("Text", "x364 y194 w36", "Role:")
	FleetSetupGui.Add("DropDownList", "x404 y192 w100 vFleetEditRole", roster_Roles())
	FleetSetupGui.Add("Text", "x364 y220 w36", "User:")
	FleetSetupGui.Add("Edit", "x404 y218 w178 h18 vFleetEditUser")
	FleetSetupGui.SetFont("c808080")
	FleetSetupGui.Add("Text", "x364 y244 w218 vFleetRosterNote", "")
	FleetSetupGui.SetFont("cDefault")
	FleetSetupGui.Add("Button", "x364 y268 w104 h24 vFleetRosterUpdate", "Update")
		.OnEvent("Click", ext_FleetRosterSave)
	FleetSetupGui.Add("Button", "x478 y268 w104 h24 vFleetRosterRemove", "Remove")
		.OnEvent("Click", ext_FleetRosterRemove)

	FleetSetupGui.Add("Button", "x8 y304 w100 h26", "Advanced").OnEvent("Click", ext_FleetAdvanced)
	FleetSetupGui.Add("Button", "x492 y304 w100 h26", "Close").OnEvent("Click", ext_FleetSetupClose)

	ext_FleetRosterDraw()
	ext_FleetWhoDraw()
	ext_FleetServerSummary()
	SetTimer ext_FleetWhoDraw, 1000
	SetTimer ext_FleetRosterWatch, 1000
	FleetSetupGui.Show("w600 h342")
}

ext_FleetSetupClose(*) {
	global FleetSetupGui

	SetTimer ext_FleetWhoDraw, 0
	SetTimer ext_FleetRosterWatch, 0
	if (IsSet(FleetSetupGui) && IsObject(FleetSetupGui))
		FleetSetupGui.Destroy(), FleetSetupGui := ""
}

;The roster file changes underneath this window - a macro leaving takes its own
;row out of it, and on the host that happens while the table is on screen. So
;the table follows the file rather than only being read when the window opens.
;Size and time together catch an edit that happens to keep the length the same.
ext_FleetRosterWatch() {
	global FleetSetupGui, FleetRoster, FleetRosterPath, FleetRosterStamp
	local stamp := FileExist(FleetRosterPath)
		? FileGetTime(FleetRosterPath, "M") "/" FileGetSize(FleetRosterPath)
		: ""

	if !(IsSet(FleetSetupGui) && IsObject(FleetSetupGui))
		return
	if (IsSet(FleetRosterStamp) && (stamp = FleetRosterStamp))
		return
	FleetRosterStamp := stamp
	FleetRoster := roster_Load(FleetRosterPath)
	ext_FleetRosterDraw()
}

;Section one says where this macro stands and offers the one or two things worth
;doing from there. Three states, and each gets different buttons rather than a
;row of buttons that are mostly greyed out.
ext_FleetWhoDraw() {
	global FleetSetupGui, FleetRoster, FleetRow, ext_fleetBindOpenUntil, FleetSecret
	local me, left, who, addr

	if !(IsSet(FleetSetupGui) && IsObject(FleetSetupGui))
		return
	if (FleetRow <= 0) {
		FleetSetupGui["FleetWho"].Text := "This macro is not in a fleet yet."
			. "`nSet it up once and it will rejoin on its own from then on."
		ext_FleetButton("FleetAct1", "Set up this macro")
		ext_FleetButton("FleetAct2", "")
		return
	}
	me := FleetRoster.Has(FleetRow)
		? FleetRoster[FleetRow].name " (" FleetRoster[FleetRow].role ")"
		: "row " FleetRow
	;which fleet, because a macro can be in the real one this minute and the
	;test bench the next, and "whose configuration am I looking at" has to be
	;answerable from the window rather than by opening folders
	me .= "  -  fleet " ext_fleetId()
	;Against who is coordinating, not who was named as host. The two differ
	;after a takeover, and this said "hosts the fleet" on a macro that did not -
	;then offered it a door to open that the coordinator would refuse, because
	;the coordinator only obeys the row that started it.
	if ext_fleetCoordinating() {
		left := ext_fleetBindOpenUntil - nowUnix()
		;The door belongs to the macro the fleet takes orders from, and after a
		;failover that is not the one running the process. So the button is not
		;offered here, and the line says where it is instead - a button that gets
		;refused looks exactly like a button that worked.
		;While the door is open, the code the new macro types - the fleet's
		;secret, which it proves rather than being sent (see FleetSeal.ahk).
		;Shown here only, on the PC that opened the door, and only while it is
		;open.
		FleetSetupGui["FleetWho"].Text := me "`n"
			. (((left > 0) && ext_fleetMayCommand())
				? "Code for the new macro: " FleetSecret "."
				: "This macro is running the fleet.")
			. (ext_fleetMayCommand() ? ""
				: "  New macros are accepted on row " ext_fleetMandate ".")
			;what another PC types when the network will not let it hear us
			. (((addr := ext_fleetMyAddress()) != "") ? "  Address: " addr : "")
		ext_FleetButton("FleetAct1", !ext_fleetMayCommand()
			? ""
			: (left > 0)
				? "Stop accepting (" Floor(left / 60) ":" Format("{:02}", Mod(left, 60)) ")"
				: "Accept new macros")
		ext_FleetButton("FleetAct2", "Leave the fleet")
		return
	}
	FleetSetupGui["FleetWho"].Text := me "`nJoined this fleet."
		. ((who := ext_fleetCoordWho()) != "" ? "  Run by " who "." : "")
	ext_FleetButton("FleetAct1", "Leave the fleet")
	ext_FleetButton("FleetAct2", "")
}

;An empty caption hides the button. A button with nothing to do should not be
;on screen at all.
ext_FleetButton(name, caption) {
	global FleetSetupGui

	FleetSetupGui[name].Text := caption
	FleetSetupGui[name].Visible := (caption != "")
}

ext_FleetAct1(*) {
	global FleetRow, ext_fleetBindOpenUntil

	if (FleetRow <= 0) {
		ext_FleetJoinGUI()
		return
	}
	if ext_fleetCoordinating() {
		;toggle: an open door shuts, a shut one opens for two minutes - the
		;window the coordinator will honour anyway
		if (ext_fleetBindOpenUntil > nowUnix()) {
			ext_fleetOpenDoor(0)
			ext_fleetBindOpenUntil := 0
		} else if ext_fleetOpenDoor(120)
			ext_fleetBindOpenUntil := nowUnix() + 120
		else
			MsgBox "The coordinator is not reachable from here yet. Wait for the fleet to come up and try again.", "Fleet", 0x40030
		ext_FleetWhoDraw()
		return
	}
	ext_FleetLeave()
}

ext_FleetAct2(*) {
	ext_FleetLeave()
}

;Forget the fleet. The roster file is left alone: this macro leaving is not a
;reason to lose everyone else's details, and the coordinator keeps its own copy -
;which is now in a folder of its own, so rejoining this same fleet finds it
;still there and downloads nothing.
;
;The secret and the identity go, because they belong to the fleet and not to
;this macro. Keeping them let a macro create a second fleet carrying the
;first one's secret - see ext_fleetStartFleet for what that cost. Both come
;back from the coordinator the next time this macro binds, so forgetting them
;loses nothing a setup does not restore.
ext_FleetLeave() {
	if (MsgBox("Leave the fleet?`n`nThis macro will stop talking to the others until it is set up again.",
		"Fleet", 0x40024) != "Yes")
		return
	;said before the socket goes, so the fleet takes this row off the roster
	;instead of listing it offline for ever
	ext_fleetSayLeaving()
	ext_fleetStop()
	ext_fleetEndFleetCoord()
	ext_fleetForget()
	ext_FleetWhoDraw()
}
;This macro's part of the fleet, dropped here and nowhere else. Leaving says so
;to the fleet first; a copy must not, since the row it would take off the
;roster is the original's.
ext_fleetForget() {
	ext_FleetSave("FleetCheck", 0)
	ext_FleetSave("FleetRow", 0)
	ext_FleetSave("FleetHostRow", 0)
	ext_FleetSave("FleetSecret", "")
	ext_FleetSave("FleetId", "")
	ext_FleetSave("FleetHome", "")
}

;Where this macro runs from - see fleet_Home.
ext_fleetHomeHere() {
	return fleet_Home(A_ComputerName, A_WorkingDir)
}

;--- a copied folder ----------------------------------------------------------
;
;A folder copied with its settings is the original's account as far as the
;fleet can tell, and a copy left to work that out in silence leaves nobody
;knowing what to do with it. So it says what it is and offers the three things
;a copy is for: a place to change things without disturbing the fleet, a new
;member playing another account, or the same account moved to a new folder.
;Until one is picked it says nothing to the fleet. Closing the window picks
;nothing, and it asks again on the next start.
ext_FleetCopyGUI(*) {
	global FleetCopyGui, ext_fleetCopyOf
	local o

	if !IsObject(ext_fleetCopyOf)
		return
	if (IsSet(FleetCopyGui) && IsObject(FleetCopyGui)) {
		FleetCopyGui.Show()
		return
	}
	o := ext_fleetCopyOf
	FleetCopyGui := Gui("+AlwaysOnTop +Border", "Fleet - a copied folder")
	FleetCopyGui.OnEvent("Close", ext_FleetCopyClose)
	FleetCopyGui.SetFont("s8 cDefault Bold", "Tahoma")
	FleetCopyGui.Add("Text", "x12 y10 w436", "This folder is a copy of " o.name
		. ((o.role != "") ? " (" o.role ")" : ""))
	FleetCopyGui.SetFont("Norm")
	FleetCopyGui.Add("Text", "x12 y30 w436 h56", o.name " was set up in "
		. fleet_HomeText(o.home) ". This is " fleet_HomeText(ext_fleetHomeHere()) "."
		. "`nIt is not talking to the fleet, so the fleet still sees " o.name
		. " as it was. Say what this copy is for:")
	FleetCopyGui.Add("Button", "x12 y92 w200 h26", "Stay out of the fleet").OnEvent("Click", ext_FleetCopyOut)
	FleetCopyGui.Add("Text", "x222 y92 w226 h30 c808080", "To change or test things. Nothing is sent; set it up later to join.")
	FleetCopyGui.Add("Button", "x12 y126 w200 h26", "Join as another account").OnEvent("Click", ext_FleetCopyJoin)
	FleetCopyGui.Add("Text", "x222 y126 w226 h30 c808080", "It will play another Roblox account: pick its role and get a place of its own.")
	FleetCopyGui.Add("Button", "x12 y160 w200 h26", "This replaces the original").OnEvent("Click", ext_FleetCopyMoved)
	FleetCopyGui.Add("Text", "x222 y160 w226 h30 c808080", "The macro moved here. Close the old folder: while it runs, the fleet keeps it.")
	FleetCopyGui.Show("w460 h198")
}
ext_FleetCopyClose(*) {
	global FleetCopyGui

	if (IsSet(FleetCopyGui) && IsObject(FleetCopyGui))
		FleetCopyGui.Destroy(), FleetCopyGui := ""
}
;Forgotten here only. LEAVE would take the original's row off the roster.
ext_FleetCopyOut(*) {
	global ext_fleetCopyOf

	ext_FleetCopyClose()
	ext_fleetNote("this copy of " ext_fleetCopyOf.name " stays out of the fleet")
	ext_fleetCopyOf := ""
	ext_fleetForget()
	ext_FleetWhoDraw()
}
;Forgotten the same way, then the ordinary setup. ext_fleetCopyOf is kept until
;the join succeeds, so the setup can refuse the original's username.
ext_FleetCopyJoin(*) {
	global ext_fleetCopyOf
	local keep := ext_fleetCopyOf

	ext_FleetCopyClose()
	ext_fleetNote("this copy of " keep.name " joins as another account")
	ext_fleetForget()
	ext_fleetCopyOf := keep
	ext_FleetJoinGUI()
}
ext_FleetCopyMoved(*) {
	global ext_fleetCopyOf

	ext_FleetCopyClose()
	ext_fleetNote("this folder replaces " ext_fleetCopyOf.name "'s, set up in "
		. fleet_HomeText(ext_fleetCopyOf.home))
	ext_fleetCopyOf := ""
	ext_FleetSave("FleetHome", ext_fleetHomeHere())
	ext_fleetStart("moved here")
}

;"Talk to the other macros", acting when it is clicked. It used to be read at
;start-up only, so unticking it on a running macro saved the setting and changed
;nothing: the macro went on talking, as the same account, until it was
;restarted - while whoever unticked it believed it had stopped.
ext_FleetCheckClick(ctrl, *) {
	global FleetCheck

	nm_saveConfig(ctrl)
	ext_fleetStop()
	if FleetCheck
		ext_fleetStart("talking to the fleet switched on")
	else
		ext_fleetNote("talking to the fleet switched off")
}

;--- the join dialog ---------------------------------------------------------

;One window for both ways in. It shows what it can hear, and offers whichever
;action makes sense: join the fleet it found, or start one here if there is
;none. Asking "join or host?" before looking would be asking a question the
;program can answer itself.
ext_FleetJoinGUI(*) {
	global FleetJoinGui, ext_fleetBindResult

	if (IsSet(FleetJoinGui) && IsObject(FleetJoinGui)) {
		FleetJoinGui.Show()
		return
	}
	ext_fleetBindResult := ""
	ext_fleetDiscover()

	FleetJoinGui := Gui("+AlwaysOnTop +Border", "Set up this macro")
	FleetJoinGui.OnEvent("Close", ext_FleetJoinClose)
	FleetJoinGui.SetFont("s8 cDefault Bold", "Tahoma")
	FleetJoinGui.Add("GroupBox", "x8 y4 w404 h130", "What is this account?")
	FleetJoinGui.Add("GroupBox", "x8 y140 w404 h168", "Which fleet?")
	FleetJoinGui.SetFont("Norm")

	FleetJoinGui.Add("Text", "x18 y26 w40", "Role:")
	;No role is picked for you. The list used to start on guid, and an alt
	;joined as guid farms its own field and never follows - which is exactly
	;what a friend's first fleet did. Each role says what it does, in words.
	FleetJoinGui.Add("DropDownList", "x64 y24 w338 vJoinRole", ext_fleetRoleChoices())
		.OnEvent("Change", (*) => ext_FleetJoinRefresh())
	FleetJoinGui.Add("Text", "x18 y52 w40", "User:")
	FleetJoinGui.Add("Edit", "x64 y50 w190 h18 vJoinUser")
	FleetJoinGui.Add("Text", "x18 y76 w40", "Name:")
	FleetJoinGui.Add("Edit", "x64 y74 w190 h18 vJoinName", A_ComputerName)
	FleetJoinGui.SetFont("c808080")
	FleetJoinGui.Add("Text", "x18 y98 w386", "User is this account's Roblox username - the fleet window shows it. Name is only a label.")
	FleetJoinGui.SetFont("cDefault")

	FleetJoinGui.Add("Text", "x18 y160 w386 h28 vJoinFound", "Listening for a fleet on your network...")
	;The code the fleet's PC shows while its door is open. It is the fleet's
	;secret: this macro proves it, and the fleet proves it back, before
	;either says anything - so a stranger on the network can neither join
	;nor pass for the fleet.
	FleetJoinGui.Add("Text", "x18 y192 w170", "Code shown on the fleet's PC:")
	FleetJoinGui.Add("Edit", "x190 y190 w130 h18 vJoinCode")
		.OnEvent("Change", (*) => ext_FleetJoinRefresh())
	;Typed only when the fleet cannot be heard: guest Wi-Fi and some routers
	;drop the broadcast a fleet is found by, and with no way round it a first
	;join was simply impossible on those networks.
	FleetJoinGui.Add("Text", "x18 y216 w170", "Not found? Type its address:")
	FleetJoinGui.Add("Edit", "x190 y214 w130 h18 vJoinAddr")
		.OnEvent("Change", (*) => ext_FleetJoinRefresh())
	FleetJoinGui.Add("Button", "x18 y240 w180 h26 vJoinButton Disabled", "Join this fleet").OnEvent("Click", ext_FleetJoinDo)
	FleetJoinGui.Add("Button", "x208 y240 w196 h26 vJoinHost Disabled", "Start a new fleet here").OnEvent("Click", ext_FleetHostDo)
	FleetJoinGui.SetFont("c808080")
	FleetJoinGui.Add("Text", "x18 y272 w386 h32 vJoinHint", "")
	FleetJoinGui.SetFont("cDefault")

	FleetJoinGui.Add("Button", "x312 y316 w100 h26", "Cancel").OnEvent("Click", ext_FleetJoinClose)

	SetTimer ext_FleetJoinRefresh, 500
	ext_FleetJoinRefresh()
	FleetJoinGui.Show("w420 h352")
}

;The roles as the list shows them: the name, then what an account of that role
;does. Kept in the order of roster_Roles, so the position is the role.
ext_fleetRoleChoices() {
	static blurb := Map("main", "the account the others follow"
		, "fuzzy", "follows the main and does nothing else"
		, "tad", "follows the main and does nothing else"
		, "guid", "farms its own field (guiding stars, later)"
		, "atk", "Mondo (later) - farms its own field")
	local out := [], role

	for _, role in roster_Roles()
		out.Push(role " - " (blurb.Has(role) ? blurb[role] : ""))
	return out
}
;The role picked in one of those lists, or "" when none is.
ext_fleetRolePicked(ctrl) {
	return ctrl.Value ? roster_Roles()[ctrl.Value] : ""
}

;This machine's address on the local network, for somebody who has to type it
;on another PC. A link-local or loopback address would be no use to them.
ext_fleetMyAddress() {
	local ip

	for _, ip in SysGetIPAddresses()
		if !((SubStr(ip, 1, 4) = "127.") || (SubStr(ip, 1, 8) = "169.254."))
			return ip
	return ""
}

ext_FleetJoinClose(*) {
	global FleetJoinGui

	SetTimer ext_FleetJoinRefresh, 0
	if (IsSet(FleetJoinGui) && IsObject(FleetJoinGui))
		FleetJoinGui.Destroy(), FleetJoinGui := ""
}

;What we can hear, twice a second. The button turns on by itself when a fleet
;answers, which is the clearest way to say "now you can".
ext_FleetJoinRefresh() {
	global FleetJoinGui, ext_fleetBindResult
	local open, role, typed

	if !(IsSet(FleetJoinGui) && IsObject(FleetJoinGui))
		return
	if (ext_fleetBindResult = "ok") {
		ext_FleetJoinClose()
		MsgBox "Joined. This macro will rejoin on its own from now on.", "Fleet", 0x40040
		ext_FleetWhoDraw()
		return
	}
	if (ext_fleetBindResult != "") {
		MsgBox ext_fleetBindResult, "Fleet", 0x40030
		ext_fleetBindResult := ""
		return
	}
	open := ext_fleetOpenFleets()
	role := ext_fleetRolePicked(FleetJoinGui["JoinRole"])
	typed := Trim(FleetJoinGui["JoinAddr"].Value)
	;a fleet that says what it is gets to say it here. The test bench does,
	;because a bench fleet on this machine otherwise looks exactly like the
	;real one - and joining it takes this macro out of the real one.
	FleetJoinGui["JoinFound"].Text := open.Length
		? "Found " open[1].host " (" open[1].size " accounts), accepting new macros."
			. ((open[1].label != "") ? "`nThis is " open[1].label "." : "")
		: "Listening for a fleet on your network..."
	FleetJoinGui["JoinButton"].Enabled := (role != "") && (open.Length || (typed != ""))
		&& (Trim(FleetJoinGui["JoinCode"].Value) != "")
	FleetJoinGui["JoinHost"].Enabled := (role != "")
	;one line saying what is missing, rather than buttons that are grey for no
	;stated reason
	FleetJoinGui["JoinHint"].Text := (role = "")
		? "Pick a role first."
		: "To join, press Accept new macros on the PC that runs the fleet, and type"
			. " the code its Fleet settings show. They show its address too."
}

ext_FleetJoinDo(*) {
	global FleetJoinGui, FleetPort, ext_fleetBindTyped, ext_fleetCopyOf
	local open := ext_fleetOpenFleets(), role := ext_fleetRolePicked(FleetJoinGui["JoinRole"])
	local typed := Trim(FleetJoinGui["JoinAddr"].Value), addr, port

	if (role = "")
		return
	if fleet_CopyClash(Trim(FleetJoinGui["JoinUser"].Value), Trim(FleetJoinGui["JoinName"].Value)
		, A_ComputerName, ext_fleetCopyOf) {
		MsgBox "That is " ext_fleetCopyOf.name "'s account, the one this folder was copied from."
			. " Joining with it would take " ext_fleetCopyOf.name "'s place in the fleet."
			. "`n`nType the Roblox username of the account this copy will play, and another name.", "Fleet", 0x40030
		return
	}
	;A typed address becomes the reconnect address too, but only once the
	;fleet has let this macro in - see ext_fleetFinishBind. Saved here, a
	;mistyped one was kept and knocked on at every reconnection for good.
	ext_fleetBindTyped := typed
	if (typed != "")
		addr := typed, port := FleetPort
	else if open.Length
		addr := open[1].addr, port := open[1].port
	else
		return
	ext_fleetBind(addr, port
		, Trim(FleetJoinGui["JoinName"].Value), role
		, Trim(FleetJoinGui["JoinUser"].Value), Trim(FleetJoinGui["JoinCode"].Value))
}

ext_FleetHostDo(*) {
	global FleetJoinGui
	local role := ext_fleetRolePicked(FleetJoinGui["JoinRole"])

	if (role = "")
		return
	ext_fleetStartFleet(Trim(FleetJoinGui["JoinName"].Value), role
		, Trim(FleetJoinGui["JoinUser"].Value))
	ext_FleetJoinClose()
	MsgBox "This macro now coordinates the fleet.`n`nTo add another, press Accept new macros here, then set that macro up.", "Fleet", 0x40040
	ext_FleetWhoDraw()
}

;Write one setting the way the rest of the macro does: the global and the ini
;together, so a restart finds what the screen showed.
ext_FleetSave(name, value) {
	global

	%name% := value
	;the global is set either way, so the screen and this session agree; it is
	;the ini that may refuse, and a setting that did not reach disk is a macro
	;that forgets what it was told the next time it starts
	try
		IniWrite value, "settings\nm_config.ini", "Fleet", name
	catch as e
		ext_fleetProblem("could not save " name " to settings\nm_config.ini: "
			. e.Message)
}

;--- the servers -------------------------------------------------------------
;
;One main private server and as many reserves as a setup needs: somewhere to
;park an account that has to leave the main, somewhere to stage a guiding star,
;somewhere to put a macro that is between jobs.
;
;Each one names the account that owns it, because only the owner's /kick clears
;anybody out - so "who can empty this server" is a fact about the server. One
;flag on one roster row could not say that two servers have two different
;owners, which is why that flag is gone from the roster editor.
;
;A window of its own, because it is a table and the setup window already has
;three sections stacked in it.

;Is this the macro whose configuration files the fleet actually uses?
;
;Against the row that is coordinating right now, not the one the panel named as
;host. Those differ after a takeover, and this asked the wrong one: the
;designated host would offer to edit files nobody was reading, while the macro
;actually coordinating refused to edit the files it was reading. Both backwards.
;
;The row the coordinator reports on every heartbeat is the row that started it,
;and a coordinator is started in its starter's own working directory - so that
;row is exactly the one whose settings folder the fleet is living out of.
;
;A macro with no row yet counts too: it has nothing to join, and its file is
;the one it will host with.
ext_fleetServerHost() {
	global FleetRow

	return (FleetRow <= 0) || ext_fleetCoordinating()
}

;May the roster or the servers be changed from this macro's windows?
;
;From any macro in the fleet, on the user's choice: they are all one person's
;accounts and all hold the secret. Off the coordinator, though, an edit is made
;to this machine's replica and handed up - so the replica has to hold the whole
;of the fleet's configuration first. One that had not finished arriving would
;be handed up with its gaps at a higher version, and the coordinator would take
;it and drop every account it was missing.
ext_fleetEditable(what) {
	global ext_fleetSock

	if ext_fleetServerHost()
		return 1
	return ext_fleetSock && ext_fleetReplicaReady(what)
}
;The replica is whole, and is the fleet's own or a newer edit of it.
ext_fleetReplicaReady(what) {
	global ext_fleetRoster, ext_fleetRosterVer, ext_fleetRosterWant, ext_fleetRosterDisk
	global ext_fleetServers, ext_fleetServerVer, ext_fleetServerWant, ext_fleetServerDisk

	if (what = "roster")
		return ext_fleetReplicaWhole(ext_fleetRoster, ext_fleetRosterVer, ext_fleetRosterWant)
			&& !fleet_ConfigBeats(ext_fleetRosterVer, ext_fleetRosterDisk)
	return ext_fleetReplicaWhole(ext_fleetServers, ext_fleetServerVer, ext_fleetServerWant)
		&& !fleet_ConfigBeats(ext_fleetServerVer, ext_fleetServerDisk)
}
;Why the fields are grey, when they are. A field that is grey for no stated
;reason reads as broken.
ext_fleetEditNote(what) {
	global ext_fleetSock

	if ext_fleetEditable(what)
		return ext_fleetServerHost() ? "" : "Changes go to the whole fleet."
	return !ext_fleetSock
		? "Connect to the fleet to change this."
		: "Waiting for the fleet's copy before this can be changed."
}

;May this macro give the coordinator orders?
;
;A different question from whether it is running one. The two were one number
;until the mandate, so a macro that stood in for five minutes inherited the
;binding door - and now the opposite has to be guarded instead: a stand-in
;runs the process and does not hold the say, so it must not be offered a door
;the coordinator will refuse.
;
;The fleet as this macro sees it is the roster for the escape hatch - if the
;mandated account is gone from it, the say has passed to the rows that remain.
ext_fleetMayCommand() {
	global FleetRow, ext_fleetMandate, ext_fleetPeers

	return fleet_MayCommand(ext_fleetMandate, FleetRow, ext_fleetPeers)
}

;Is this macro the one running the coordinator right now?
;
;Not FleetHostRow, which is only the macro the panel named as host and which
;stops being the coordinator the moment somebody stands in for it. Everything
;that asks "may I do the coordinator's job" has to ask this instead, and more
;than one thing had been asking the other.
ext_fleetCoordinating() {
	global FleetRow, ext_fleetCoordRow

	return (FleetRow > 0) && (FleetRow = ext_fleetCoordRow)
}

;The list this window shows.
;
;On the host, the file - which is also what gets edited. Anywhere else, what
;was broadcast, read only: a window where you can type a link that silently
;does nothing is worse than no window.
ext_fleetServerList() {
	global FleetServers, FleetServersPath

	;the file whenever it can be edited, since that is what an edit writes -
	;the broadcast only while it cannot, as the one picture there is
	if (ext_fleetEditable("servers") && (ext_fleetServerHost() || FileExist(FleetServersPath))) {
		FleetServers := servers_Load(FleetServersPath)
		return FleetServers
	}
	FleetServers := ext_fleetServerRows()
	return FleetServers
}

;Bring the old pair of settings across, once.
;
;They were two edit boxes in the settings window, retyped on every machine, and
;somebody may well have pasted real links into them. Losing a link in silence
;is rude. Done on the first open rather than at startup because it writes a
;file, and a macro that is not hosting has no business writing one.
ext_fleetSeedServers() {
	global FleetServersPath, FleetServerMain, FleetServerReserve, FleetRow
	local list

	if (FileExist(FleetServersPath) || !ext_fleetServerHost())
		return 0
	if ((FleetServerMain = "") && (FleetServerReserve = ""))
		return 0
	list := Map()
	list[1] := servers_Blank(1, "main"), list[1].name := "Main", list[1].link := FleetServerMain
	if (FleetServerReserve != "")
		list[2] := servers_Blank(2), list[2].name := "Reserve", list[2].link := FleetServerReserve
	return servers_Save(FleetServersPath, list, 1, FleetRow)
}

ext_FleetServersGUI(*) {
	global FleetServersGui, FleetServerSlot

	if (IsSet(FleetServersGui) && IsObject(FleetServersGui)) {
		FleetServersGui.Show()
		return
	}
	ext_fleetSeedServers()
	FleetServerSlot := 0

	FleetServersGui := Gui("+AlwaysOnTop +Border", "Fleet - servers")
	FleetServersGui.OnEvent("Close", ext_FleetServersClose)
	FleetServersGui.SetFont("s8 c808080 Norm", "Tahoma")
	FleetServersGui.Add("Text", "x16 y12 w588 vFleetServerNote", "")
	FleetServersGui.SetFont("s8 cDefault Norm", "Tahoma")

	FleetServersGui.Add("ListView", "x16 y44 w588 h150 -Multi vFleetServerList"
		, ["Server", "Link", "Owner"])
	FleetServersGui["FleetServerList"].OnEvent("ItemSelect", ext_FleetServerSelect)

	FleetServersGui.Add("Text", "x16 y206 w44", "Name:")
	FleetServersGui.Add("Edit", "x64 y204 w170 h18 vFleetServerName")
	FleetServersGui.Add("Text", "x248 y206 w44", "Owner:")
	FleetServersGui.Add("DropDownList", "x296 y204 w220 vFleetServerOwner"
		, ext_fleetOwnerChoices())
	FleetServersGui.Add("Text", "x16 y232 w44", "Link:")
	FleetServersGui.Add("Edit", "x64 y230 w540 h18 vFleetServerLink")

	FleetServersGui.Add("Button", "x16 y260 w104 h26 vFleetServerUpdate", "Update")
		.OnEvent("Click", ext_FleetServerSave)
	FleetServersGui.Add("Button", "x128 y260 w104 h26 vFleetServerAdd", "Add reserve")
		.OnEvent("Click", ext_FleetServerAdd)
	FleetServersGui.Add("Button", "x240 y260 w104 h26 vFleetServerDel", "Remove")
		.OnEvent("Click", ext_FleetServerRemove)

	FleetServersGui.SetFont("s8 c808080 Norm", "Tahoma")
	FleetServersGui.Add("Text", "x16 y296 w588"
		, "The main server is where the fleet works and cannot be removed. An owner`nmatters because only that account's /kick does anything.")
	FleetServersGui.SetFont("s8 cDefault Norm", "Tahoma")
	FleetServersGui.Add("Button", "x504 y334 w100 h26", "Close").OnEvent("Click", ext_FleetServersClose)

	ext_FleetServerDraw()
	SetTimer ext_FleetServerWatch, 1000
	FleetServersGui.Show("w620 h372")
}

;--- the guid hop ------------------------------------------------------------
;
;The guid hop's settings: whether the coordinator moves guids at all, the
;charge a guid stops farming at in the reserve, the seats in the main, and the
;blue fields - the ones the main farms, where a star is worth staying for. All
;four live on the main server, so they are shared and edited like the servers,
;and the window is read only where the servers are.
ext_FleetHopGUI(*) {
	global FleetHopGui
	local f, i

	if (IsSet(FleetHopGui) && IsObject(FleetHopGui)) {
		FleetHopGui.Show()
		return
	}
	FleetHopGui := Gui("+AlwaysOnTop +Border", "Fleet - guid hop")
	FleetHopGui.OnEvent("Close", ext_FleetHopClose)
	FleetHopGui.SetFont("s8 c808080 Norm", "Tahoma")
	FleetHopGui.Add("Text", "x16 y12 w408 vFleetHopNote", "")
	FleetHopGui.SetFont("s8 cDefault Norm", "Tahoma")
	FleetHopGui.Add("CheckBox", "x16 y36 w408 vFleetHopOn"
		, "Move the guids in and out of the main server")
	FleetHopGui.Add("Text", "x16 y64 w190", "A guid in the reserve stops farming at")
	FleetHopGui.Add("Edit", "x210 y61 w50 h20 Number vFleetHopThreshold")
	FleetHopGui.Add("UpDown", "Range1-249", 200)
	FleetHopGui.Add("Text", "x266 y64 w60", "tokens")
	FleetHopGui.Add("Text", "x16 y90 w190", "Players the main server takes")
	FleetHopGui.Add("Edit", "x210 y87 w50 h20 Number vFleetHopSeats")
	FleetHopGui.Add("UpDown", "Range1-50", 6)
	FleetHopGui.SetFont("s8 cDefault Bold", "Tahoma")
	FleetHopGui.Add("GroupBox", "x8 y116 w424 h126", "Blue fields - the ones the main farms")
	FleetHopGui.SetFont("s8 cDefault Norm", "Tahoma")
	for i, f in fleet_HopFields()
		FleetHopGui.Add("CheckBox", "x" (20 + Mod(i - 1, 3) * 136) " y" (136 + ((i - 1) // 3) * 17)
			. " w130 vFleetHopField" i, f)
	FleetHopGui.SetFont("s8 c808080 Norm", "Tahoma")
	FleetHopGui.Add("Text", "x16 y250 w408 h26", "A star that lands on a blue field keeps its guid in the main"
		. " for its ten minutes. Anywhere else, the guid goes back to charge at once.")
	FleetHopGui.SetFont("s8 cDefault Norm", "Tahoma")
	FleetHopGui.Add("Button", "x16 y284 w100 h26 vFleetHopSave", "Save").OnEvent("Click", ext_FleetHopSave)
	FleetHopGui.Add("Button", "x324 y284 w100 h26", "Close").OnEvent("Click", ext_FleetHopClose)
	ext_FleetHopDraw()
	FleetHopGui.Show("w440 h322")
}
ext_FleetHopClose(*) {
	global FleetHopGui

	if (IsSet(FleetHopGui) && IsObject(FleetHopGui))
		FleetHopGui.Destroy(), FleetHopGui := ""
}
ext_FleetHopDraw() {
	global FleetHopGui
	local main := servers_Main(ext_fleetServerList()), editable := ext_fleetEditable("servers")
	local blue, i, f, name

	if !(IsSet(FleetHopGui) && IsObject(FleetHopGui))
		return
	;a macro that has never heard the server list still shows what the settings
	;would be, read only, rather than an empty window
	if !main
		main := servers_Blank(1, "main"), editable := 0
	FleetHopGui["FleetHopNote"].Text := editable
		? "On the main server, " main.name ", and shared with the fleet."
		: "Connect to the fleet to change this."
	FleetHopGui["FleetHopOn"].Value := main.hop
	FleetHopGui["FleetHopThreshold"].Value := main.threshold
	FleetHopGui["FleetHopSeats"].Value := main.capacity
	blue := fleet_HopBlue(main.blue)
	for i, f in fleet_HopFields()
		FleetHopGui["FleetHopField" i].Value := blue.Has(fleet_HopKey(f))
	for _, name in ["FleetHopOn", "FleetHopThreshold", "FleetHopSeats", "FleetHopSave"]
		FleetHopGui[name].Enabled := editable
	for i, f in fleet_HopFields()
		FleetHopGui["FleetHopField" i].Enabled := editable
}
ext_FleetHopSave(*) {
	global FleetHopGui, FleetServers
	local main, blue := "", i, f

	if !ext_fleetEditable("servers")
		return
	ext_fleetServerList()
	if !(main := servers_Main(FleetServers))
		return
	for i, f in fleet_HopFields()
		if FleetHopGui["FleetHopField" i].Value
			blue .= ((blue = "") ? "" : "|") f
	servers_Set(main, "hop", FleetHopGui["FleetHopOn"].Value)
	servers_Set(main, "threshold", FleetHopGui["FleetHopThreshold"].Value)
	servers_Set(main, "capacity", FleetHopGui["FleetHopSeats"].Value)
	servers_Set(main, "blue", blue)
	if ext_fleetSaveServers()
		ext_FleetServerSummary()
	ext_FleetHopDraw()
}

ext_FleetServersClose(*) {
	global FleetServersGui

	SetTimer ext_FleetServerWatch, 0
	if (IsSet(FleetServersGui) && IsObject(FleetServersGui))
		FleetServersGui.Destroy(), FleetServersGui := ""
}

;The list changes underneath this window - the coordinator rewrites the file
;when it reloads, and on a resident the broadcast is the only source there is.
;Redrawn only when it has actually changed, because a redraw loses whichever
;line was selected.
ext_FleetServerWatch() {
	global FleetServersGui, FleetServersPath, FleetServerStamp, ext_fleetServerVer
	local stamp

	if !(IsSet(FleetServersGui) && IsObject(FleetServersGui))
		return
	;The file, the version the fleet runs, and whether it can be edited - any
	;of the three changes what the window shows. This read a generation that
	;nothing ever assigned, which would have thrown the first time the window
	;was open on a macro that does not coordinate.
	stamp := (FileExist(FleetServersPath)
			? FileGetTime(FleetServersPath, "M") "/" FileGetSize(FleetServersPath)
			: "none")
		. "/" ext_fleetServerVer.version "/" ext_fleetServerVer.by
		. "/" ext_fleetEditable("servers")
	if (stamp = FleetServerStamp)
		return
	FleetServerStamp := stamp
	ext_FleetServerDraw()
}

ext_FleetServerDraw() {
	global FleetServersGui, FleetServers, FleetServerSlot
	local list, keys := [], slot, e, editable := ext_fleetEditable("servers")

	if !(IsSet(FleetServersGui) && IsObject(FleetServersGui))
		return
	list := ext_fleetServerList()
	FleetServersGui["FleetServerList"].Delete()
	for slot, _ in list
		keys.Push(slot)
	roster_Sort(keys)
	for _, slot in keys {
		e := list[slot]
		;the main says so in the table rather than being sorted to the top: the
		;slot order is what the file shows, and two orders would not match
		FleetServersGui["FleetServerList"].Add(
			, e.name ((e.kind = "main") ? "  (main)" : "")
			, ext_FleetOr(e.link, "no link set")
			, ext_fleetOwnerName(e.owner))
	}
	Loop 3
		FleetServersGui["FleetServerList"].ModifyCol(A_Index, "AutoHdr")

	try FleetServersGui["FleetServerNote"].Text := editable
		? "Set here once, on any macro. Every macro in the fleet gets the list."
		: ext_fleetEditNote("servers")
	for _, slot in ["FleetServerName", "FleetServerLink", "FleetServerOwner"
		, "FleetServerUpdate", "FleetServerAdd", "FleetServerDel"]
		try FleetServersGui[slot].Enabled := editable
	;a line that is no longer there must not stay in the edit fields, where
	;Update would write it back
	if !list.Has(FleetServerSlot)
		ext_FleetServerFields("", "", 0)
}

;The three controls that describe one server, filled or emptied together.
ext_FleetServerFields(name, link, owner) {
	global FleetServersGui, FleetServerOwnerRows
	local i, row

	try FleetServersGui["FleetServerName"].Value := name
	try FleetServersGui["FleetServerLink"].Value := link
	for i, row in FleetServerOwnerRows
		if (row = owner) {
			try FleetServersGui["FleetServerOwner"].Value := i
			return
		}
	try FleetServersGui["FleetServerOwner"].Value := 1
}

ext_FleetServerSelect(ctrl, item, selected) {
	global FleetServers, FleetServerSlot, FleetServersGui
	local keys := [], slot, e

	if (!selected || !item)
		return
	for slot, _ in FleetServers
		keys.Push(slot)
	roster_Sort(keys)
	if (item > keys.Length)
		return
	FleetServerSlot := keys[item]
	e := FleetServers[FleetServerSlot]
	;the dropdown is rebuilt here because accounts arrive while this window is
	;open - a server cannot be given to an account the list has never offered
	try FleetServersGui["FleetServerOwner"].Delete()
	try FleetServersGui["FleetServerOwner"].Add(ext_fleetOwnerChoices())
	ext_FleetServerFields(e.name, e.link, e.owner)
}

ext_FleetServerSave(*) {
	global FleetServersGui, FleetServers, FleetServersPath, FleetServerSlot
	global FleetServerOwnerRows
	local pick

	if (!FleetServerSlot || !FleetServers.Has(FleetServerSlot)) {
		MsgBox "Pick a server in the list first.", "Fleet", 0x40030
		return
	}
	FleetServers[FleetServerSlot].name := Trim(FleetServersGui["FleetServerName"].Value)
	FleetServers[FleetServerSlot].link := Trim(FleetServersGui["FleetServerLink"].Value)
	pick := FleetServersGui["FleetServerOwner"].Value
	FleetServers[FleetServerSlot].owner := ((pick >= 1) && (pick <= FleetServerOwnerRows.Length))
		? FleetServerOwnerRows[pick]
		: 0
	if (FleetServers[FleetServerSlot].name = "")
		FleetServers[FleetServerSlot].name := "server " FleetServerSlot
	ext_fleetSaveServers()
	ext_FleetServerDraw()
	ext_FleetServerSummary()
}

ext_FleetServerAdd(*) {
	global FleetServers, FleetServersPath
	local slot

	slot := servers_NextSlot(FleetServers)
	FleetServers[slot] := servers_Blank(slot), FleetServers[slot].name := "Reserve " servers_Reserves(FleetServers) + 1
	ext_fleetSaveServers()
	ext_FleetServerDraw()
	ext_FleetServerSummary()
}

ext_FleetServerRemove(*) {
	global FleetServers, FleetServersPath, FleetServerSlot

	if (!FleetServerSlot || !FleetServers.Has(FleetServerSlot))
		return
	if (FleetServers[FleetServerSlot].kind = "main") {
		MsgBox "The main server cannot be removed - a fleet has to work somewhere."
			. "`n`nPaste a different link into it instead.", "Fleet", 0x40030
		return
	}
	if (MsgBox("Remove " FleetServers[FleetServerSlot].name "?", "Fleet", 0x40024) != "Yes")
		return
	FleetServers.Delete(FleetServerSlot)
	FleetServerSlot := 0
	ext_fleetSaveServers()
	ext_FleetServerDraw()
	ext_FleetServerSummary()
}

;The accounts the owner dropdown offers, and the row each entry means.
;
;"nobody" first, because no owner named is the normal state until somebody says
;so - and a dropdown whose first entry is an account makes that account look
;chosen when nothing has been.
;
;From the roster file where there is one, and from what was broadcast where
;there is not: the file is only populated on the machine that hosts.
ext_fleetOwnerChoices() {
	global FleetRoster, ext_fleetPeers, FleetServerOwnerRows
	local row, e, names := ["nobody"], keys := [], source

	FleetServerOwnerRows := [0]
	source := (IsSet(FleetRoster) && FleetRoster.Count) ? FleetRoster : ext_fleetPeers
	for row, _ in source
		keys.Push(row)
	roster_Sort(keys)
	for _, row in keys {
		names.Push(ext_fleetOwnerName(row))
		FleetServerOwnerRows.Push(row)
	}
	return names
}

;What to call the account that owns a server. In one place, so the table, the
;dropdown and the detail panel never disagree about an account's name.
ext_fleetOwnerName(row) {
	global FleetRoster, ext_fleetPeers

	if !row
		return "nobody"
	if (IsSet(FleetRoster) && FleetRoster.Has(row))
		return (FleetRoster[row].user != "") ? FleetRoster[row].user : FleetRoster[row].name
	if ext_fleetPeers.Has(row)
		return ext_FleetSeatName(ext_fleetPeers[row])
	return "row " row
}

;The servers one account owns, named. An account can own several, which is the
;thing the roster flag was unable to say.
ext_fleetOwnedBy(row) {
	global ext_fleetServers
	local slot, f, out := ""

	for slot, f in ext_fleetServers
		if (row && (ext_FleetNum(f, "owner") = row))
			out .= (out != "" ? ", " : "") ext_FleetOr(ext_FleetCell(f, "name"), "server " slot)
	return out
}

;Section two of the setup window, in two lines: where the main is, and how many
;reserves there are. The link is shown rather than hidden, because a link that
;is wrong is the thing that goes wrong and it has to be recognisable at a
;glance.
ext_FleetServerSummary() {
	global FleetSetupGui
	local list, main, n

	if !(IsSet(FleetSetupGui) && IsObject(FleetSetupGui))
		return
	list := ext_fleetServerList(), main := servers_Main(list), n := servers_Reserves(list)
	try FleetSetupGui["FleetServerSummary"].Text := "Main: "
		. ((main && (main.link != "")) ? ext_FleetShort(main.link, 72) : "no link set")
		. "`n" (n ? n " reserve" ((n > 1) ? "s" : "") : "No reserves")
		. ((main && main.owner) ? "  -  main owned by " ext_fleetOwnerName(main.owner) : "")
}

;A private server link is longer than any space it is given, and the half worth
;recognising is the end - the link code. So the middle goes, never the tail.
ext_FleetShort(text, n) {
	local half

	if (StrLen(text) <= n)
		return text
	half := (n // 2) - 3
	return SubStr(text, 1, half) " ... " SubStr(text, -half)
}

;An edit made here is the next version of the configuration, so it says so.
;
;Without the bump the coordinator would reload the file, find the same version
;on different contents, and tell the fleet nothing had changed - it does catch
;that and bump it itself, but a moment later and under its own name. Doing it
;here keeps the edit attributed to the macro that made it, which is what
;settles a tie between two edits made on both sides of a split.
ext_fleetSaveRoster() {
	global FleetRoster, FleetRosterPath, FleetRow, ext_fleetRosterDisk, ext_fleetRosterVer
	local ver := fleet_ConfigVersion(FleetRosterPath)

	ext_fleetRosterDisk := fleet_EditVersion(ver
		, ext_fleetServerHost() ? ver : ext_fleetRosterVer, FleetRow)
	if roster_Save(FleetRosterPath, FleetRoster
		, ext_fleetRosterDisk.version, ext_fleetRosterDisk.by) {
		;off the coordinator the file is a replica: the change reaches the
		;fleet by being handed up, and comes back to everybody from there
		if !ext_fleetServerHost()
			ext_fleetHandUp("roster")
		return 1
	}
	ext_fleetProblem("could not write " FleetRosterPath " - the change was lost")
	MsgBox "The change could not be written to`n`n" FleetRosterPath
		. "`n`nIt has not been saved. Check the folder is writable.", "Fleet", 0x40010
	return 0
}
ext_fleetSaveServers() {
	global FleetServers, FleetServersPath, FleetRow, ext_fleetServerDisk, ext_fleetServerVer
	local ver := fleet_ConfigVersion(FleetServersPath)

	ext_fleetServerDisk := fleet_EditVersion(ver
		, ext_fleetServerHost() ? ver : ext_fleetServerVer, FleetRow)
	if servers_Save(FleetServersPath, FleetServers
		, ext_fleetServerDisk.version, ext_fleetServerDisk.by) {
		if !ext_fleetServerHost()
			ext_fleetHandUp("servers")
		return 1
	}
	ext_fleetProblem("could not write " FleetServersPath " - the change was lost")
	MsgBox "The change could not be written to`n`n" FleetServersPath
		. "`n`nIt has not been saved. Check the folder is writable.", "Fleet", 0x40010
	return 0
}

;--- the roster editor -------------------------------------------------------

ext_FleetRosterDraw() {
	global FleetSetupGui, FleetRoster, FleetRosterOrder
	local keys := [], row, e, name

	if !(IsSet(FleetSetupGui) && IsObject(FleetSetupGui))
		return
	FleetSetupGui["FleetRosterList"].Delete()
	for row, _ in FleetRoster
		keys.Push(row)
	roster_Sort(keys)
	;the list shows no row numbers, so it keeps its own note of which line is
	;which account
	FleetRosterOrder := keys
	for _, row in keys {
		e := FleetRoster[row]
		FleetSetupGui["FleetRosterList"].Add(, e.name, e.role, e.user)
	}
	Loop 3
		FleetSetupGui["FleetRosterList"].ModifyCol(A_Index, "AutoHdr")

	;Editable on every macro in the fleet - see ext_fleetEditable for the one
	;condition off the coordinator, and the note for why it is grey when not.
	for _, name in ["FleetEditName", "FleetEditRole", "FleetEditUser"
		, "FleetRosterUpdate", "FleetRosterRemove"]
		try FleetSetupGui[name].Enabled := ext_fleetEditable("roster")
	try FleetSetupGui["FleetRosterNote"].Text := ext_fleetEditNote("roster")
}

ext_FleetRosterSelect(ctrl, item, selected) {
	global FleetSetupGui, FleetRoster, FleetRosterOrder, FleetEditRow
	local row

	if (!selected || !item || (item > FleetRosterOrder.Length))
		return
	FleetEditRow := row := FleetRosterOrder[item]
	if !FleetRoster.Has(row)
		return
	FleetSetupGui["FleetEditName"].Value := FleetRoster[row].name
	FleetSetupGui["FleetEditRole"].Text := FleetRoster[row].role
	FleetSetupGui["FleetEditUser"].Value := FleetRoster[row].user
}

;Editing only. Accounts arrive by binding, so there is no Add here - a row this
;list has never seen would be a row no macro answers to.
ext_FleetRosterSave(*) {
	global FleetSetupGui, FleetRoster, FleetRosterPath, FleetEditRow
	local main

	if (!FleetEditRow || !FleetRoster.Has(FleetEditRow)) {
		MsgBox "Pick an account in the list first.", "Fleet", 0x40030
		return
	}
	if ((FleetSetupGui["FleetEditRole"].Text = "main")
		&& (main := roster_MainOtherThan(FleetRoster, FleetEditRow))) {
		MsgBox FleetRoster[main].name " is already the main.`n`nChange "
			. FleetRoster[main].name "'s role first - the fleet has one main.", "Fleet", 0x40030
		return
	}
	FleetRoster[FleetEditRow].name := Trim(FleetSetupGui["FleetEditName"].Value)
	FleetRoster[FleetEditRow].role := FleetSetupGui["FleetEditRole"].Text
	FleetRoster[FleetEditRow].user := Trim(FleetSetupGui["FleetEditUser"].Value)
	if (FleetRoster[FleetEditRow].name = "")
		FleetRoster[FleetEditRow].name := "row " FleetEditRow
	ext_fleetSaveRoster()
	ext_FleetRosterDraw()
}

ext_FleetRosterRemove(*) {
	global FleetRoster, FleetRosterPath, FleetEditRow

	if (!FleetEditRow || !FleetRoster.Has(FleetEditRow))
		return
	if (MsgBox("Remove " FleetRoster[FleetEditRow].name " from the fleet?`n`nThat macro will be refused until it is set up again.",
		"Fleet", 0x40024) != "Yes")
		return
	FleetRoster.Delete(FleetEditRow)
	ext_fleetSaveRoster()
	FleetEditRow := 0
	ext_FleetRosterDraw()
}

;Port, grace and a hand-typed address. Tucked away because a fleet on an
;ordinary network needs none of them, and a window that shows everything at
;once is a window nobody reads.
ext_FleetAdvanced(*) {
	global FleetSetupGui, FleetAdvGui, FleetPort, FleetGraceSecs, FleetAddress
	global FleetFollowOwn, FleetFollowBoost, FleetFollowQuest, FleetFollowPlanter
	local GuiCtrl

	if (IsSet(FleetAdvGui) && IsObject(FleetAdvGui)) {
		;a binding can have moved this macro to another fleet since it was built
		try FleetAdvGui["FleetConfigDir"].Text := ext_fleetConfigDirLine()
		FleetAdvGui.Show()
		return
	}
	FleetAdvGui := Gui("+AlwaysOnTop +Owner" FleetSetupGui.Hwnd, "Fleet - advanced")
	FleetAdvGui.OnEvent("Close", ext_FleetAdvClose)
	FleetAdvGui.SetFont("s8 cDefault Norm", "Tahoma")

	FleetAdvGui.Add("Text", "x12 y14 w96", "Port:")
	(GuiCtrl := FleetAdvGui.Add("Edit", "x112 y12 w70 h18 Number vFleetPort", FleetPort)).Section := "Fleet"
	GuiCtrl.OnEvent("Change", nm_saveConfig)
	FleetAdvGui.SetFont("c808080")
	FleetAdvGui.Add("Text", "x12 y34 w360", "The discovery beacon uses the next port up. Change it on every macro or on none.")
	FleetAdvGui.SetFont("cDefault")

	FleetAdvGui.Add("Text", "x12 y72 w96", "Grace period:")
	(GuiCtrl := FleetAdvGui.Add("Edit", "x112 y70 w70 h18 Number vFleetGraceSecs", FleetGraceSecs)).Section := "Fleet"
	GuiCtrl.OnEvent("Change", nm_saveConfig)
	FleetAdvGui.Add("Text", "x188 y72 w40", "sec")
	FleetAdvGui.SetFont("c808080")
	FleetAdvGui.Add("Text", "x12 y92 w360", "How long the coordinator may stay silent before another macro takes over.")
	FleetAdvGui.SetFont("cDefault")

	FleetAdvGui.Add("Text", "x12 y130 w96", "Address:")
	(GuiCtrl := FleetAdvGui.Add("Edit", "x112 y128 w180 h18 vFleetAddress", FleetAddress)).Section := "Fleet"
	GuiCtrl.OnEvent("Change", nm_saveConfig)
	FleetAdvGui.SetFont("c808080")
	FleetAdvGui.Add("Text", "x12 y150 w360"
		, "Leave this empty. The coordinator is found by beacon, and an address typed`nhere would be wrong the moment the router hands out a new lease. Fill it in`nonly if broadcasts are blocked on your network.")
	FleetAdvGui.SetFont("cDefault")

	;Which trips the followers are dragged along on - see ext_fleetFollowReport.
	;Here rather than in the Fleet tab because it is a decision taken once for
	;a whole setup, and because only one macro in the fleet is affected by it.
	;
	;The title names the two roles instead of saying "residents", which read as
	;every account that is not the main - and guid and atk never follow.
	FleetAdvGui.SetFont("s8 cDefault Bold", "Tahoma")
	FleetAdvGui.Add("GroupBox", "x12 y222 w360 h62"
		, "Fuzzy and tad accounts follow the main into")
	FleetAdvGui.SetFont("s8 cDefault Norm", "Tahoma")
	ext_FleetFollowBox("FleetFollowOwn", 24, 240, "Its own field", FleetFollowOwn)
	ext_FleetFollowBox("FleetFollowBoost", 196, 240, "The boosted field", FleetFollowBoost)
	ext_FleetFollowBox("FleetFollowQuest", 24, 260, "A quest field", FleetFollowQuest)
	ext_FleetFollowBox("FleetFollowPlanter", 196, 260, "A planter field", FleetFollowPlanter)
	FleetAdvGui.SetFont("c808080")
	FleetAdvGui.Add("Text", "x12 y290 w360"
		, "Only fuzzy and tad follow - a guid and an atk have their`nown work at their own times. Set this on the macro that leads.")
	FleetAdvGui.SetFont("cDefault")

	FleetAdvGui.Add("Button", "x292 y326 w80 h24", "Close").OnEvent("Click", ext_FleetAdvClose)

	;Each fleet keeps its configuration in a folder of its own, so a macro that
	;moves between the real fleet and the test bench never writes one over the
	;other. Shown because it is the folder somebody opens when something looks
	;wrong, and nothing else on screen says where it is.
	;
	;A footer rather than a field: it sits under everything because there is no
	;room between the address hint and the group box. That hint is three lines in
	;the source and sixty-five pixels on screen - it wraps - so the gap that
	;looked like twenty-nine pixels was nineteen pixels of overlap.
	FleetAdvGui.SetFont("c808080")
	FleetAdvGui.Add("Text", "x12 y356 w360 vFleetConfigDir"
		, ext_fleetConfigDirLine())
	FleetAdvGui.SetFont("cDefault")
	FleetAdvGui.Show("w384 h382")
}

;One of the four, saved the way every other setting in the macro is.
ext_FleetFollowBox(name, x, y, caption, value) {
	global FleetAdvGui
	local GuiCtrl

	(GuiCtrl := FleetAdvGui.Add("CheckBox", "x" x " y" y " w160 h18 v" name
		" Checked" value, caption)).Section := "Fleet"
	GuiCtrl.OnEvent("Click", nm_saveConfig)
}

;Open the bench, which is its own process. Not included into the macro: it
;listens and connects on a port of its own, and a tool that shares this
;process could reach the real fleet's state by accident.
ext_FleetBench(*) {
	global exe_path32
	local pid := 0

	try
		Run '"' exe_path32 '" /script "' A_WorkingDir '\submacros\FleetBench.ahk"'
			, , , &pid
	catch as e {
		ext_fleetProblem("could not open the test bench: " e.Message)
		MsgBox "The test bench would not start.`n`n" e.Message, "Fleet", 0x40010
		return 0
	}
	return pid
}

ext_FleetAdvClose(*) {
	global FleetAdvGui

	if (IsSet(FleetAdvGui) && IsObject(FleetAdvGui))
		FleetAdvGui.Destroy(), FleetAdvGui := ""
}

;The two live lines on the main window. Dots rather than a count, because the
;shape of ●●●●○○ reads without being counted - and a gap in it is the thing
;worth noticing. The second line carries whatever deadline is nearest, since
;that is the only number that ever demands action.
ext_fleetTabStatus() {
	global MainGui, FleetCheck, ext_fleetSock, ext_fleetTerm, ext_fleetPeers
	local seats := "", online := 0, away := 0, p, capacity := ext_fleetCapacity()

	if !FleetCheck {
		try MainGui["FleetStripSeats"].Text := "Off"
		try MainGui["FleetStripNext"].Text := ""
		return
	}
	if !ext_fleetSock {
		try MainGui["FleetStripSeats"].Text := ext_fleetSummary()
		try MainGui["FleetStripNext"].Text := ""
		return
	}
	for _, p in ext_fleetView() {
		if (ext_FleetCell(p, "state") = "online")
			online++
		else
			away++
	}
	Loop capacity
		seats .= (A_Index <= online) ? Chr(0x25CF) : Chr(0x25CB)
	try MainGui["FleetStripSeats"].Text := seats "  " online " seated"
		. (away ? " - " away " away" : "") " - term " ext_fleetTerm
	try MainGui["FleetStripNext"].Text := ext_fleetNextDeadline()
}

;The nearest thing that will need doing, in words. Nothing on the horizon is
;itself worth saying: silence from a status line reads as a fault.
ext_fleetNextDeadline() {
	global ext_fleetPeers
	local p, left, best := 0, who := ""

	for _, p in ext_fleetView() {
		if (ext_FleetCell(p, "guiding") = "")
			continue
		left := ext_FleetNum(p, "until") - nowUnix()
		if ((left > 0) && (!best || (left < best)))
			best := left, who := ext_FleetCell(p, "name")
	}
	if best
		return "Star " Floor(best / 60) ":" Format("{:02}", Mod(best, 60)) " (" who ")"
	return "No star running"
}

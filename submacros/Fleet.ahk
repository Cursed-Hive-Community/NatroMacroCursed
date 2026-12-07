#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon

;The Fleet coordinator.
;
;It holds the roster and, later, the queues. It runs as its own process rather
;than inside a macro because a macro that is farming is blocked for minutes at a
;time - a walk, a ten minute balloon convert, an attack loop - and a coordinator
;living there would answer only between chores, which is exactly when it is
;least needed.
;
;Launched by whichever macro the panel names as host:
;
;	AutoHotkey64.exe /script submacros\Fleet.ahk <port> <secret> <term> <row>
;		[roster] [id] [mandate] [label]
;
;The term is what keeps two coordinators from fighting. Every takeover starts a
;higher one, it rides on every heartbeat, and a macro obeys only the highest it
;has seen. Without it, a coordinator that was merely slow - not dead - would
;come back and argue with its own replacement, and accounts would bounce between
;servers on contradictory orders.

#Include "%A_ScriptDir%\..\lib"
#Include "Socket.ahk"
#Include "FleetProtocol.ahk"
#Include "FleetSeal.ahk"
#Include "FleetRoster.ahk"
#Include "FleetServers.ahk"
#Include "FleetHop.ahk"
#Include "nowUnix.ahk"

;An error nobody caught is a dialog, and this process has no desktop of its
;own: the dialog lands over the game the macros on this machine are playing.
;Written to the log and told to the fleet instead, and the thread it happened
;in is ended - the next frame is handled as if nothing had been said.
OnError fleet_OnError

;How often the coordinator says it is alive, and how long a silent macro has
;before it is written off. The macro side's own grace period is longer than
;this on purpose: it should take more than one missed beat to trigger a relief.
;
;The names end in _SECS for a reason. AutoHotkey identifiers are case
;insensitive, so a constant named FLEET_BEAT would be the very same name as
;the function fleet_Beat below, and assigning to it overwrites the function.
FLEET_BEAT_SECS := 5
FLEET_QUIET_SECS := 30
;the beacon goes out more often than the heartbeat, because it is what a
;macro starting up waits on before it can do anything at all
FLEET_BEACON_SECS := 2
;How long with nothing connected before this process gives up and goes.
;
;A coordinator is started by a macro and outlives it: the macro can be closed,
;or crash, and this process carries on holding the port and broadcasting to the
;network for as long as the machine is up. The macro ends the one it started,
;which covers the ordinary case - this covers the rest. Five minutes, because a
;macro reconnects within seconds of any interruption worth waiting out, and a
;coordinator nobody has spoken to for five minutes is a coordinator nobody
;wants.
FLEET_IDLE_SECS := 300

port := (A_Args.Length >= 1) ? Integer(A_Args[1]) : 47600
secret := (A_Args.Length >= 2) ? A_Args[2] : ""
term := (A_Args.Length >= 3) ? Integer(A_Args[3]) : 1
;The row that started us. It rides on every heartbeat, so a macro can tell
;whether the fleet is being run by itself or by somebody else - and because a
;coordinator reads its configuration out of its starter's folder, this also
;names the macro whose files the fleet is living out of.
;
;It is not the row that may give this process orders. Those were one number
;until the mandate below, which meant a macro standing in for five minutes
;inherited the say over the fleet.
startedBy := (A_Args.Length >= 4) ? Integer(A_Args[4]) : 0

;The fleet this coordinates, which is the name of the folder each macro keeps
;this fleet's configuration in. Handed to a newcomer during binding, so
;nobody types it and nobody has to be told it twice.
;
;A run given none belongs to a fleet that predates folders per fleet, and its
;identity is derived from its secret - the same answer on every machine in it,
;without a message being sent about it. Note this is not what the beacon
;carries: identifying a fleet on the network and naming its folder on disk are
;two jobs, and keeping them apart is what lets a macro on the old build still
;find a coordinator on this one.
fleetId := (A_Args.Length >= 6) ? A_Args[6] : fleet_LegacyId(secret)
;The key every proof is made with, stretched from the secret once - see
;FleetSeal.ahk. The secret itself is never sent anywhere.
coordKey := fleet_Key(secret, fleetId)
;wrong codes given at the binding door since it last opened - see fleet_OnHello
doorMisses := 0

;The row this coordinator runs on behalf of: the only one it takes orders
;from. See fleet_MayCommand for why that is a different question from who
;started it, and for the escape hatch when the mandated account is gone.
;
;Defaulting to the starter keeps every older launcher and the test bench
;behaving exactly as they did.
mandate := (A_Args.Length >= 7) ? Integer(A_Args[7]) : startedBy

;What this fleet is, for the window where somebody is about to join one. Empty
;for an ordinary fleet and set by the test bench, because a bench fleet on your
;own machine otherwise looks exactly like the real one: same machine name, same
;kind of account count, same open door.
label := (A_Args.Length >= 8) ? A_Args[8] : ""

;The one address to listen on and to send the beacon from. Empty, as every
;launcher leaves it, is every address this machine has. Given by
;FleetElectionTest alone: Windows answers on the whole of 127.0.0.0/8, so a
;coordinator on 127.0.0.1 and another on 127.0.0.2 are two machines as far as
;the macros can tell, port and beacon included - and what went wrong with the
;election only ever went wrong between two machines.
bindAddr := (A_Args.Length >= 9) ? A_Args[9] : ""

;row number -> what we know about that macro. The row is assigned by the panel
;and is the one thing a macro carries locally, so it is the identity here too.
peers := Map()
;socket -> row, for the reverse lookup a disconnect needs
bySocket := Map()

logPath := A_ScriptDir "\..\settings\fleet_log.txt"
;the roster file, overridable so a self-test can bring its own and never
;disturb the real one
rosterPath := (A_Args.Length >= 5) ? A_Args[5]
	: A_ScriptDir "\..\settings\fleet_roster.ini"
;A run given its own roster gets its own log beside it. A self-test reads the
;log back to see what the coordinator did, and it must be reading what this run
;did rather than the real fleet's history - nor scribbling on it. Same reason
;the roster is overridable in the first place.
if (A_Args.Length >= 5)
	logPath := RegExReplace(rosterPath, "i)\.ini$", ".log")
;who each row is meant to be. Kept in one file rather than configured on
;seven machines, and re-read when it changes so editing the panel does not
;mean restarting the coordinator.
roster := roster_Load(rosterPath)
;Which version of each configuration this coordinator serves, and the row that
;wrote it. The file's own timestamp cannot answer that - a replica is written
;when it arrives, so a machine holding a stale copy carries a newer timestamp
;than the machine holding the current one. Without a version, a macro that
;reconnected late and took over would serve its stale copy and every up-to-date
;macro would write it over their good one.
rosterVer := fleet_ConfigVersion(rosterPath)
;where the accounts sit, and who owns each of those places. Beside the roster
;rather than inside it: one flag on one row could not say that two servers have
;two different owners, and the owner is the only account whose /kick works.
serversPath := RegExReplace(rosterPath, "i)\.ini$", "_servers.ini")
servers := servers_Load(serversPath)
serversVer := fleet_ConfigVersion(serversPath)
;a configuration handed up by a macro, collected one frame per entry until the
;version it belongs to is whole - see fleet_OnSetRow
upRow := { version: -1, by: -1, want: 0, rows: Map() }
upServer := { version: -1, by: -1, want: 0, rows: Map() }
;Binding. The door is shut by default and opens for a couple of minutes when
;the host asks, which is the only moment a macro can be let in without
;already knowing the secret. A fleet left open is a fleet anything on the
;network can walk into, so it shuts itself.
bindUntil := 0
rosterStamp := fleet_RosterStamp()
;The server list travels with its own stamp as a generation number, which is
;what lets a deleted server disappear without a frame that means "delete".
;A macro that sees a generation it has not seen before throws its copy away
;and rebuilds from the frames that follow - so the list converges in one beat
;however it changed, and there is no half-applied update to end up in.
serversStamp := fleet_ServersStamp()
;Outstanding pings, by id. How far away a macro is cannot be read off the
;heartbeats - they say a macro is alive, not how long it takes to answer - so
;the round trip is asked for explicitly and timed in ticks. Unix seconds would
;report every hop on a local network as zero.
pingId := 0
pingAt := Map()
;the field the main last reported. Held here rather than in a static inside
;fleet_LeadField, because a resident that joins late - or comes back from a
;crash - has to be told where the hive is standing. Waiting for the main to
;change field means waiting for ever on a macro left on one field.
leadField := ""

;when a macro was last actually connected, for the idle timeout above
lastSeated := nowUnix()
;the guid hop's memory between beats: the moves ordered and not yet seen done,
;and who gave a seat to the atk - see fleet_HopPlan
hopState := { pending: Map(), yielded: Map() }

fleet_Log("coordinator starting, port " port ", term " term ", row " startedBy
	. ((mandate != startedBy) ? ", on behalf of row " mandate : ""))
;The port is the lock, and sock_Listen is asked to hold it exclusively - see
;the note there. Failing to take it means a coordinator is already up and this
;process has nothing to do but get out of the way, which is far better than
;listening alongside it and splitting the fleet in two.
;
;Retried for a few seconds first: a coordinator that was killed a moment ago
;can leave the port held briefly, and a handover that gives up on that is a
;handover that does not happen.
listener := 0
Loop 10 {
	if (listener := sock_Listen(port, fleet_OnSocket, 1, bindAddr))
		break
	Sleep 500
}
if !listener {
	fleet_Log("could not listen on port " port " - another coordinator already has it")
	ExitApp 1
}
fleet_Log("listening")

;The beacon. A macro that had to be told an address would be wrong the moment
;the router hands out a new lease, so instead we shout where we are onto the
;local network and let the macros come to us. Bound to port zero - an
;ephemeral one - so it never competes with the macros for the listening port.
beacon := sock_UdpListen(0, (*) => 0, bindAddr)
if !beacon
	fleet_Log("no UDP socket - macros will have to be given an address by hand")

SetTimer fleet_Beat, FLEET_BEAT_SECS * 1000
SetTimer fleet_Beacon, FLEET_BEACON_SECS * 1000
fleet_Beacon()
return

;Everything the socket layer has to say about every connection.
fleet_OnSocket(s, event, data) {
	if (event = "accept")
		fleet_OnAccept(s)
	else if (event = "line")
		fleet_OnLine(s, data)
	else if (event = "close")
		fleet_OnClose(s)
}

;A new connection is asked to prove it holds the fleet's key before anything
;it says is believed. Anybody on the network can open one, so no more than
;thirty-two may be waiting at a time, and fleet_Beat closes those that have
;not answered in fifteen seconds.
fleet_OnAccept(s) {
	global fleetId

	if (fleet_UnprovenCount() > 32) {
		sock_Close(s)
		return
	}
	fleet_Serve(s, fleetId)
}

;One frame from one macro.
fleet_OnLine(s, line) {
	local frame := fleet_Parse(line)

	if !frame {
		fleet_Log("unparseable frame: " line)
		return
	}
	switch frame.verb {
		case "HELLO":
			fleet_OnHello(s, frame)
		case "HEARTBEAT":
			fleet_OnBeat(s, frame)
		case "OPEN":
			fleet_OnOpen(s, frame)
		case "HOST":
			fleet_OnHost(s, frame)
		case "BIND":
			fleet_OnBind(s, frame)
		case "LEAVE":
			fleet_OnLeave(s)
		case "SETROW":
			fleet_OnSetRow(s, frame)
		case "SETSERVER":
			fleet_OnSetServer(s, frame)
		case "FIELD", "GUIDING", "CHARGE", "MONDO_IN", "STATE":
			fleet_OnReport(s, frame)
		case "ACK", "FAIL":
			fleet_Touch(s)
			fleet_OnAck(s, frame)
		default:
			fleet_Log("unknown verb " frame.verb " from row " fleet_RowOf(s))
	}
}

;A macro announcing itself. Two things are checked, and nowhere else: the
;secret, and that the row it claims actually exists in the roster. A
;connection that never gets past this is in no table and can do nothing.
;
;What the macro says about itself beyond its row number is ignored. Name and
;role come from the roster file, so the fleet cannot end up with two versions
;of who row 2 is depending on which machine was edited last.
fleet_OnHello(s, frame) {
	global peers, bySocket, secret, term, startedBy, mandate, roster, leadField
	global fleetId, coordKey, doorMisses, bindUntil
	local row, name, previous, home

	;final says whether the macro being turned away can do anything about it.
	;A wrong secret it cannot: nothing will change from knocking again. An
	;unknown row it might - a coordinator that has just taken over without a
	;configuration refuses everybody, and a macro that gave up permanently on
	;that would turn a failure which heals itself within a beat into a fleet
	;nobody can get back into.
	;
	;And belonging to another fleet is neither. A macro tries 127.0.0.1 first,
	;whatever fleet is listening there, so on a machine running two of them it
	;knocks on a stranger's door several times a minute. Answered as a wrong
	;secret - which it also is - the refusal was final, and a final refusal makes
	;a macro let go of its own fleet and stop looking. Checked first, because the
	;secret being wrong is a consequence of the fleet being wrong and not a
	;second fault.
	if !fleet_SameFleet(fleet_Field(frame, "fid"), fleetId) {
		fleet_Log("turned away a macro of fleet "
			. fleet_Field(frame, "fid") " - this is " fleetId)
		sock_SendLine(s, fleet_Frame("BYE", Map("why", "another fleet - this one is "
			. fleetId, "final", 0)))
		;not closed at once: see sock_CloseAfterSend for what that cost
		sock_CloseAfterSend(s)
		return
	}
	;A HELLO carrying the secret itself comes from a macro older than this
	;coordinator. It is not let in, even with the right one: taking it would
	;be taking the secret in clear off the network, which is what this
	;version exists to end.
	if (fleet_Field(frame, "proof") = "") {
		fleet_Log("turned away a macro older than this coordinator")
		sock_SendLine(s, fleet_Frame("BYE", Map("why", "this macro is older than the"
			. " fleet's coordinator - update it, and every macro of the fleet", "final", 0)))
		sock_CloseAfterSend(s)
		return
	}
	;fleet_Num for everything a frame says is a number: Integer() throws on
	;anything else, and a frame is whatever the other end chose to send
	row := fleet_Num(fleet_Field(frame, "row"))
	if !fleet_Proven(s, frame, coordKey) {
		;A macro joining proves the code it was given, which is the secret:
		;three wrong ones shut the door, so the code cannot be guessed while it
		;is open
		if (row = 0) {
			fleet_Log("refused a macro joining: wrong code")
			doorMisses++
			if ((doorMisses >= 3) && (bindUntil > nowUnix())) {
				bindUntil := 0
				fleet_Event("stopped accepting new macros: three wrong codes")
			}
			sock_SendLine(s, fleet_Frame("BYE", Map("why", "wrong code", "final", 0)))
		} else {
			fleet_Log("rejected a connection: wrong secret")
			sock_SendLine(s, fleet_Frame("BYE", Map("why", "bad secret", "final", 1)))
		}
		sock_CloseAfterSend(s)
		return
	}
	;Row nought is a macro that knows the code and wants a row: proved, it is
	;sealed and may send BIND, and nothing else it says is acted on - it has no
	;row for fleet_RowOf to find.
	if (row = 0) {
		if (nowUnix() > bindUntil) {
			fleet_Log("refused a macro joining: the door is shut")
			sock_SendLine(s, fleet_Frame("BYE", Map("why", "this fleet is not accepting new macros", "final", 0)))
			sock_CloseAfterSend(s)
			return
		}
		fleet_Welcome(s, frame, coordKey)
		return
	}
	if ((row <= 0) || !roster.Has(row)) {
		fleet_Log("rejected a connection: row " row " is not in the roster")
		sock_SendLine(s, fleet_Frame("BYE", Map("why", "unknown row", "final", 0)))
		sock_CloseAfterSend(s)
		return
	}
	;a macro that restarts reconnects on a new socket while the old one may not
	;have closed yet, so the row takes the newer connection and the old one goes.
	;Not when the newcomer runs somewhere else while the row is still speaking:
	;that is a copy of the macro folder carrying the same identity, and letting
	;it in threw the real one out - which came back and threw the copy out, every
	;few seconds, both reporting their field as the same account. A row gone
	;quiet is taken over as before: its macro may have crashed.
	home := fleet_Field(frame, "home", "")
	if (peers.Has(row) && (previous := peers[row].socket) && (previous != s)) {
		if ((peers[row].state = "online") && !fleet_SameHome(peers[row].home, home)) {
			fleet_Log("refused row " row " from " fleet_HomeText(home)
				. ": it is connected from " fleet_HomeText(peers[row].home))
			sock_SendLine(s, fleet_Frame("BYE", Map("why", roster[row].name
				. " is already connected from " fleet_HomeText(peers[row].home)
				. " - this macro is a copy of it", "final", 0)))
			sock_CloseAfterSend(s)
			return
		}
		bySocket.Delete(previous)
		sock_Close(previous)
	}
	;proved, and sealed from here on
	fleet_Welcome(s, frame, coordKey)
	name := roster[row].name
	peers[row] := { row: row, name: name
		, role: roster[row].role
		, user: roster[row].user
		, machine: fleet_Field(frame, "machine", ""), home: home
		, socket: s, state: "online", lastSeen: nowUnix()
		;charge -1 until a macro reads one: a guid not read yet waits behind every
		;guid that has been; waitSince is when it reached the threshold
		, field: "", server: "", guidingField: "", guidingUntil: 0, charge: -1, waitSince: 0
		;stated: it has said which server it is in at all; mondo: an atk saying
		;it wants its seat for Mondo now
		, stated: 0, mondo: 0
		;-1 rather than 0: nothing has been measured yet, which is not the same
		;as a macro that answered instantly
		, rtt: -1, mondoIn: 0
		;which configuration that macro holds on its own disk. The fleet's whole
		;correctness story is about versions, and without this there is nowhere
		;to look to see that one macro is sitting on a different one.
		, cv: 0, cby: 0 }
	bySocket[s] := row
	fleet_Event("row " row " (" name ") joined")
	;tell the newcomer who is in charge before anything else, so it knows which
	;term to obey, then bring everyone's picture up to date
	sock_SendLine(s, fleet_Frame("HEARTBEAT", Map("term", term, "row", startedBy
		, "mandate", mandate, "at", nowUnix())))
	fleet_Broadcast()
	;neither list is in fleet_Broadcast, which runs on every report a macro
	;makes. They change when somebody edits them, so they go out on a join and
	;on the beat and not five times a minute per macro.
	fleet_BroadcastRoster()
	fleet_BroadcastServers()
	;a resident arriving mid-session is told where the main is standing. Without
	;this it farms its own field until the main next changes, which on a macro
	;left on one field never happens - so a fuzzy that merely restarted would
	;spend the rest of the night out of position.
	fleet_FollowOne(peers[row])
}

;FIELD, GUIDING, CHARGE, MONDO_IN - a macro telling the fleet what it sees.
;Every one of them also counts as a sign of life.
fleet_OnReport(s, frame) {
	global peers
	local row := fleet_RowOf(s), p, moved := 0

	if !row
		return
	fleet_Touch(s)
	p := peers[row]
	switch frame.verb {
		case "FIELD":
			p.field := fleet_Field(frame, "name")
			;the main's field is the one the residents follow. It arrives from
			;nm_GoGather, the farm path - a planter or booster trip is a
			;different function and never reports a field, so a resident never
			;chases the main anywhere but to farm.
			if ((p.role = "main") && (p.field != ""))
				fleet_LeadField(p.field)
		case "GUIDING":
			p.guidingField := fleet_Field(frame, "field")
			;seconds left, turned into this machine's time here - an absolute
			;time from the reporting machine would carry its clock's drift
			p.guidingUntil := (fleet_Field(frame, "left") != "")
				? nowUnix() + fleet_Num(fleet_Field(frame, "left"))
				: fleet_Num(fleet_Field(frame, "until"))
		case "CHARGE":
			p.charge := fleet_Num(fleet_Field(frame, "tokens"))
		case "MONDO_IN":
			p.mondoIn := fleet_Num(fleet_Field(frame, "secs"))
		case "STATE":
			;a server change is acted on now rather than on the next beat - a
			;seat given up is a seat somebody is waiting for
			moved := !p.stated || (p.server != fleet_Field(frame, "server"))
			p.server := fleet_Field(frame, "server"), p.stated := 1
			p.mondo := fleet_Num(fleet_Field(frame, "mondo"))
	}
	fleet_Broadcast()
	if moved
		fleet_Hop()
}

;Any frame from a seated macro is a sign of life, and they all come through
;here.
;
;A row written off for its silence is put back the moment it speaks. Nothing
;did that: "stale" was set on the beat and only a new HELLO cleared it, so a
;macro that had gone quiet for half a minute - a long reconnect, a PC asleep -
;stayed "not heard from" for as long as its connection lasted, was sent no
;field to follow, was never pinged and took no part in the guid hop. It is
;told the main's field on the way back in, since it missed any GOTO sent while
;it was written off.
fleet_Touch(s) {
	global peers
	local row := fleet_RowOf(s), p

	if !row
		return
	p := peers[row], p.lastSeen := nowUnix()
	if (p.state != "stale")
		return
	p.state := "online"
	fleet_Event("row " row " (" p.name ") is heard from again")
	fleet_FollowOne(p)
	fleet_Broadcast()
}

;A heartbeat says which configuration that macro holds, so the panel can show
;one macro sitting on a different version from the rest - which is the only
;symptom the stale-copy failure has.
fleet_OnBeat(s, frame) {
	global peers
	local row := fleet_RowOf(s)

	fleet_Touch(s)
	if !row
		return
	peers[row].cv := fleet_Num(fleet_Field(frame, "cv"))
	peers[row].cby := fleet_Num(fleet_Field(frame, "cby"))
}

;How many macros are connected right now.
;
;Not peers.Count: a row that has gone keeps its place in that table, marked
;offline, because the fleet is more useful knowing a macro is missing. So the
;count that answers "is anybody there" is the one with a socket behind it.
fleet_Seated() {
	global peers
	local p, n := 0

	for _, p in peers
		if p.socket
			n++
	return n
}

fleet_RowOf(s) {
	global bySocket
	return bySocket.Has(s) ? bySocket[s] : 0
}

;A connection went away. The row stays in the roster, marked offline - the fleet
;is more useful knowing a macro is missing than pretending it never existed.
fleet_OnClose(s) {
	global peers, bySocket
	local row := fleet_RowOf(s)

	if !row
		return
	peers[row].state := "offline", peers[row].socket := 0
	bySocket.Delete(s)
	fleet_Event("row " row " (" peers[row].name ") left")
	fleet_Broadcast()
}

;A macro saying it is leaving on purpose. This is the opposite of fleet_OnClose
;above: a connection that drops leaves its row in place marked offline, because
;a macro that crashed is still part of the fleet and will be back, whereas a
;macro that was told to leave is not and its row goes - out of the roster file
;as well, so it does not reappear on the next reload.
fleet_OnLeave(s) {
	global roster, rosterPath, rosterStamp
	local row := fleet_RowOf(s)

	if !row
		return
	if roster.Has(row) {
		roster.Delete(row)
		fleet_BumpRoster()
	}
	;no BYE: it is the macro's own decision and it is not being refused
	fleet_Drop(row, "left the fleet", 0)
	fleet_Broadcast()
	;the roster changed, so the configuration goes out now rather than on the
	;next beat - a macro that reconnected in between would otherwise be handed
	;a version that no longer describes the fleet
	fleet_BroadcastRoster()
}

;Take a row out of the fleet altogether. GONE is the only frame that removes
;anything - every other change is carried by a ROSTER row whose state says what
;happened, which is why an offline macro needs no deletion and this does.
fleet_Drop(row, why, tell := 1) {
	global peers, bySocket
	local p

	if !peers.Has(row)
		return
	p := peers[row]
	if p.socket {
		;final: a row taken out of the roster by hand was meant to go, and
		;reconnecting would only be refused again
		if tell
			sock_SendLine(p.socket, fleet_Frame("BYE", Map("why", why, "final", 1)))
		bySocket.Delete(p.socket)
		sock_CloseAfterSend(p.socket)
	}
	peers.Delete(row)
	fleet_Event(p.name " " why)
	fleet_Send(fleet_Frame("GONE", Map("row", row)))
}

;An ACK that answers a ping is the only measurement of how far away a macro is.
;Any other ACK keeps the old behaviour of simply being noted - and a ping reply
;is deliberately not logged, since one per macro every five seconds would bury
;everything worth reading.
fleet_OnAck(s, frame) {
	global peers, pingAt
	local id := fleet_Num(fleet_Field(frame, "id")), waiting

	if (id && pingAt.Has(id)) {
		waiting := pingAt[id]
		pingAt.Delete(id)
		if peers.Has(waiting.row)
			peers[waiting.row].rtt := A_TickCount - waiting.tick
		return
	}
	fleet_Log("row " fleet_RowOf(s) " " frame.verb " id=" id)
}

;Ask every seated macro how long it takes to answer.
fleet_Ping() {
	global peers, pingId, pingAt
	local p, id, stale := []

	for _, p in peers {
		if ((p.state != "online") || !p.socket)
			continue
		pingAt[++pingId] := { row: p.row, tick: A_TickCount }
		sock_SendLine(p.socket, fleet_Frame("PING", Map("id", pingId)))
	}
	;a ping nobody answered would sit here for the life of the process
	for id, p in pingAt
		if ((A_TickCount - p.tick) > 60000)
			stale.Push(id)
	for _, id in stale
		pingAt.Delete(id)
}

;Say we are alive, and write off anyone who has not.
fleet_Beat() {
	global peers, term, startedBy, mandate, roster, rosterPath, rosterStamp
	global servers, serversPath, serversStamp, rosterVer, serversVer, lastSeated
	static beats := 0
	local p, stamp, fresh, ver, configChanged := 0

	fleet_SweepUnproven()

	;pick up an edited roster without a restart
	if ((stamp := fleet_RosterStamp()) != rosterStamp) {
		fresh := roster_Load(rosterPath)
		ver := fleet_ConfigVersion(rosterPath)
		;An empty roster is a legitimate state - somebody cleared the table -
		;and an unreadable one is not. The version is the only thing that can
		;tell them apart: a roster emptied on purpose was written with the next
		;version, while a file caught mid-write or briefly missing parses to
		;nothing and carries no version at all. Believing the second would
		;strike the whole fleet off and send every macro a BYE.
		if (!fresh.Count && peers.Count && (ver.version <= rosterVer.version))
			fleet_Log("ignored an empty roster reload - the file was unreadable")
		else {
			roster := fresh, rosterStamp := stamp
			;An edit by hand does not move the version, so the fleet would be
			;told the same version with different contents and would keep what
			;it already had. A version the editor bumped itself is adopted;
			;anything else is bumped here and written back, which is what makes
			;an edit from outside this process propagate at all.
			if (ver.version > rosterVer.version)
				rosterVer := ver
			else
				fleet_BumpRoster()
			fleet_Event("roster reloaded, " roster.Count " rows, version "
				. rosterVer.version)
			fleet_ApplyRoster()
			configChanged := 1
		}
	}
	for _, p in peers {
		if ((p.state = "online") && ((nowUnix() - p.lastSeen) > FLEET_QUIET_SECS)) {
			p.state := "stale"
			fleet_Event("row " p.row " (" p.name ") went quiet")
		}
	}
	;the servers, picked up the same way. No guard against an empty read is
	;needed here and none would mean anything: servers_Load answers a missing
	;or unreadable file with one unfilled main rather than with nothing.
	if ((stamp := fleet_ServersStamp()) != serversStamp) {
		servers := servers_Load(serversPath), serversStamp := stamp
		ver := fleet_ConfigVersion(serversPath)
		if (ver.version > serversVer.version)
			serversVer := ver
		else
			fleet_BumpServers()
		fleet_Event("servers reloaded, " servers.Count " of them, version "
			. serversVer.version)
		configChanged := 1
	}
	;nobody connected for long enough that nobody wants us - see FLEET_IDLE_SECS
	if fleet_Seated()
		lastSeated := nowUnix()
	else if ((nowUnix() - lastSeated) > FLEET_IDLE_SECS) {
		fleet_Log("nothing has been connected for " FLEET_IDLE_SECS "s - exiting")
		ExitApp 0
	}
	;the mandate rides along so a macro that ends up taking over carries the say
	;with it rather than claiming it
	fleet_Send(fleet_Frame("HEARTBEAT", Map("term", term, "row", startedBy
		, "mandate", mandate, "at", nowUnix())))
	fleet_Ping()
	fleet_Hop()
	;The configuration goes out when it changes and to every macro that joins.
	;It is repeated as well, once a minute rather than on every beat: a copy
	;that went astray - a replica that could not be written, a frame dropped
	;with a connection - is put right without anybody changing anything, and a
	;minute is as long as that is worth waiting. Every beat sent the whole
	;roster and server list to every macro twelve times a minute for nothing.
	if (!Mod(++beats, 12) || configChanged) {
		fleet_BroadcastRoster()
		fleet_BroadcastServers()
	}
	configChanged := 0
	;broadcast every beat, not only when something changed. The detail panel
	;shows values that go stale on their own - how long ago a macro was last
	;heard from, how long it took to answer - and a roster that only moves on
	;a change would leave them frozen at whatever they were when it last did.
	;It is one short line per row every five seconds.
	fleet_Broadcast()
}

;The roster, as one ROSTER frame per row. Sending each row on its own line means
;the picture converges without anyone having to reassemble a payload, and a row
;that has gone offline is simply a row whose state says so - there is nothing to
;delete and no way to end up with a half-applied update.
fleet_Broadcast() {
	global peers
	local p, f

	for _, p in peers {
		f := Map("row", p.row, "name", p.name, "role", p.role, "state", p.state
			, "machine", p.machine, "user", p.user
		, "server", p.server, "field", p.field
			, "guiding", p.guidingField, "until", p.guidingUntil, "charge", p.charge
			;as durations as well as times: "left" and "age" are what a macro
			;reads, against its own clock - see fleet_LocalTimes. The times stay
			;for a macro on an older build.
			, "left", Max(0, p.guidingUntil - nowUnix())
			;both are for the detail panel: how long this macro takes to answer,
			;and when it last said anything at all
			, "rtt", p.rtt, "seen", p.lastSeen, "age", nowUnix() - p.lastSeen
			;and which configuration that macro is holding, so a divergence has
			;somewhere to show itself
			, "cv", p.cv, "cby", p.cby)
		fleet_Send(fleet_Frame("ROSTER", f))
	}
}

;The roster as configured, one ROW frame per entry.
;
;Different from the ROSTER frames above, which say what a macro is doing right
;now - a row only gets one of those once it has connected at least once. This
;is the configuration: every account the fleet knows, running or not. It has to
;travel for two reasons. A row nobody has ever seen cannot otherwise be shown
;or edited anywhere but on this machine, and a macro cannot keep a replica of a
;configuration it is never sent.
;
;n says how many frames this generation has, so a reader knows when it holds
;all of them. Without it there is no moment at which a replica is safe to
;write, and half a roster written over a whole one loses accounts.
;
;An empty roster sends nothing at all, which is the right thing rather than an
;omission: a coordinator that has come up without a configuration must not be
;able to talk every macro into replacing a good replica with nothing.
fleet_BroadcastRoster() {
	global roster, rosterVer
	local r, e

	;A roster with nothing in it still has to say so, or clearing the table on
	;purpose would reach nobody - one frame carrying the version and a count of
	;none. The guard that used to send nothing here was aimed at a coordinator
	;which had come up with no configuration at all, and that one is caught by
	;its version instead: an empty roster written on purpose carries the next
	;version, while a missing or half-written file parses to none.
	if !roster.Count {
		fleet_Send(fleet_Frame("ROW", Map("v", rosterVer.version, "by", rosterVer.by
			, "bench", fleet_IsBench(rosterVer), "n", 0)))
		return
	}
	for r, e in roster
		fleet_Send(fleet_Frame("ROW", Map("v", rosterVer.version, "by", rosterVer.by
			, "bench", fleet_IsBench(rosterVer), "n", roster.Count
			, "row", e.row, "name", e.name, "role", e.role
			, "user", e.user, "machine", e.machine)))
}

;The servers, one SERVER frame per slot, each carrying the generation the
;list is on. A macro keeps its copy only as long as the generation matches, so
;a server somebody deleted stops being drawn without any frame having to say
;it was deleted - the same trick the roster uses to avoid half-applied updates,
;applied to a list that can shrink.
fleet_BroadcastServers() {
	global servers, serversVer
	local s, e

	for s, e in servers
		fleet_Send(servers_Frame("SERVER", e, serversVer, servers.Count))
}

;To every macro that is still connected.
fleet_Send(line) {
	global peers
	local p

	for _, p in peers
		if (p.socket)
			sock_SendLine(p.socket, line)
}

;Write the roster out as the next version, under our own name.
;
;One place, because a write that forgets to move the version is a write the
;fleet cannot see: every macro compares versions to decide whether what it has
;been sent is worth keeping, and an unchanged version reads as "nothing to do".
fleet_BumpRoster() {
	global roster, rosterPath, rosterStamp, rosterVer, startedBy

	;the mark is carried forward: a coordinator reading a bench's file is still
	;serving a bench's configuration, and nothing it does to it changes that
	rosterVer := { version: rosterVer.version + 1, by: startedBy
		, bench: fleet_IsBench(rosterVer) }
	;A write that failed is not a detail. This file is what a replacement
	;coordinator reads, so a settings folder gone read-only - or a full disk -
	;quietly costs the fleet the one thing that lets it survive losing this
	;machine, and it would have gone unmentioned.
	if !roster_Save(rosterPath, roster, rosterVer.version, rosterVer.by
		, fleet_IsBench(rosterVer))
		fleet_Event("COULD NOT WRITE THE ROSTER to " rosterPath
			. " - the fleet will not survive losing this machine")
	;our own write would otherwise look like an outside edit and cost a
	;pointless reload on the next beat
	rosterStamp := fleet_RosterStamp()
	return 1
}
fleet_BumpServers() {
	global servers, serversPath, serversStamp, serversVer, startedBy

	serversVer := { version: serversVer.version + 1, by: startedBy
		, bench: fleet_IsBench(serversVer) }
	if !servers_Save(serversPath, servers, serversVer.version, serversVer.by
		, fleet_IsBench(serversVer))
		fleet_Event("COULD NOT WRITE THE SERVERS to " serversPath)
	serversStamp := fleet_ServersStamp()
	return 1
}

;A macro handing a configuration up.
;
;It arrives when a macro holds a better one than this coordinator does, and
;that happens for an ordinary reason: a macro that was disconnected while the
;fleet was quiet can be the one that takes over, and it takes over with the
;copy it had. The fleet then has to climb back to the best copy anybody holds
;rather than settle for whichever macro happened to reconnect first.
;
;Collected per version, like everything that arrives one frame per entry, and
;taken only when whole and only when it beats what we have. That comparison is
;the whole of the authorisation: a configuration which is not strictly better
;is not taken, whoever sent it.
fleet_OnSetRow(s, frame) {
	global roster, rosterPath, rosterStamp, rosterVer, upRow
	local ver, want := fleet_Num(fleet_Field(frame, "n")), row

	;only from a macro that got past HELLO. The version comparison decides
	;whether a configuration is worth taking, but it says nothing about who is
	;entitled to offer one, and a connection that never proved it knew the
	;secret is not.
	if !fleet_RowOf(s)
		return 0
	ver := { version: fleet_Num(fleet_Field(frame, "v"))
		, by: fleet_Num(fleet_Field(frame, "by"))
		;a configuration the bench made can never beat a real one, which is the
		;whole of what stops a test tool replacing a fleet's roster
		, bench: fleet_Num(fleet_Field(frame, "bench")) }
	if ((upRow.version != ver.version) || (upRow.by != ver.by))
		upRow := { version: ver.version, by: ver.by, want: want, rows: Map() }
	if (row := fleet_Num(fleet_Field(frame, "row")))
		upRow.rows[row] := { row: row
			, name: fleet_Field(frame, "name")
			, role: fleet_Field(frame, "role")
			, user: fleet_Field(frame, "user")
			, machine: fleet_Field(frame, "machine") }
	if (!upRow.want || (upRow.rows.Count != upRow.want))
		return 0
	if !fleet_ConfigBeats(ver, rosterVer) {
		fleet_KeepConflict(rosterPath, upRow.rows, ver, rosterVer, "roster")
		return 0
	}
	;one main, whoever edited it - see roster_MainOtherThan
	if roster_HasTwoMains(upRow.rows) {
		fleet_Event("refused the roster row " ver.by " handed up: it has two mains")
		return 0
	}
	roster := upRow.rows, rosterVer := ver
	roster_Save(rosterPath, roster, ver.version, ver.by, fleet_IsBench(ver))
	rosterStamp := fleet_RosterStamp()
	fleet_Event("took the roster row " ver.by " handed up, version " ver.version
		. ", " roster.Count " rows")
	fleet_ApplyRoster()
	fleet_BroadcastRoster()
	return 1
}

fleet_OnSetServer(s, frame) {
	global servers, serversPath, serversStamp, serversVer, upServer
	local ver, want := fleet_Num(fleet_Field(frame, "n")), slot

	;a seated macro only - see fleet_OnSetRow
	if !fleet_RowOf(s)
		return 0
	ver := { version: fleet_Num(fleet_Field(frame, "v"))
		, by: fleet_Num(fleet_Field(frame, "by"))
		, bench: fleet_Num(fleet_Field(frame, "bench")) }
	if ((upServer.version != ver.version) || (upServer.by != ver.by))
		upServer := { version: ver.version, by: ver.by, want: want, rows: Map() }
	if (slot := fleet_Num(fleet_Field(frame, "slot")))
		upServer.rows[slot] := servers_FromFields(slot, frame.fields)
	if (!upServer.want || (upServer.rows.Count != upServer.want))
		return 0
	if !fleet_ConfigBeats(ver, serversVer) {
		fleet_KeepConflict(serversPath, upServer.rows, ver, serversVer, "servers")
		return 0
	}
	servers := servers_FixMain(upServer.rows), serversVer := ver
	servers_Save(serversPath, servers, ver.version, ver.by, fleet_IsBench(ver))
	serversStamp := fleet_ServersStamp()
	fleet_Event("took the servers row " ver.by " handed up, version " ver.version)
	fleet_BroadcastServers()
	return 1
}

;A configuration that lost is kept rather than dropped.
;
;Losing on version alone is ordinary and says nothing worth keeping. Losing a
;tie is not: equal versions written by different rows means both sides of a
;network split were edited separately, the rule that settles it is arbitrary,
;and the copy it discards is exactly the one somebody will want to look at. So
;that one is written beside the file it lost to, and said out loud.
fleet_KeepConflict(path, rows, lost, kept, what) {
	if fleet_IsBench(lost) {
		fleet_Log("ignored a " what " handed up by the test bench - a bench "
			. "configuration never beats a real one, whatever its version")
		return 0
	}
	if (lost.version != kept.version) {
		fleet_Log("ignored a " what " handed up at version " lost.version
			. " - ours is " kept.version)
		return 0
	}
	if (what = "roster")
		roster_Save(path ".conflict", rows, lost.version, lost.by)
	else
		servers_Save(path ".conflict", rows, lost.version, lost.by)
	fleet_Event("two versions of the " what " at " lost.version ": kept row "
		. kept.by "'s, row " lost.by "'s is beside it in " what ".conflict")
	return 1
}

;The roster file as it stands, so a change can be noticed. Size and time
;together catch an edit that happens to keep the length the same.
;
;"none" rather than an empty string when the file is absent: the stamp rides on
;every broadcast as the generation number, and a generation has to be a value a
;macro can compare. The absence of a file is a state the roster can be in and
;come back from.
fleet_RosterStamp() {
	global rosterPath

	if !FileExist(rosterPath)
		return "none"
	return FileGetTime(rosterPath, "M") "/" FileGetSize(rosterPath)
}

;The server file as it stands. "none" rather than an empty string when there is
;no file: the generation has to be a value a macro can compare, and the absence
;of a file is a state the list can be in and come back from.
fleet_ServersStamp() {
	global serversPath

	if !FileExist(serversPath)
		return "none"
	return FileGetTime(serversPath, "M") "/" FileGetSize(serversPath)
}

;Carry an edited roster into the peers already connected, so a renamed or
;re-roled account does not have to reconnect for the change to be seen.
fleet_ApplyRoster() {
	global peers, roster
	local row, p, struck := []

	for row, p in peers {
		;struck off the roster by hand. Leaving the row on screen would suggest
		;its macro is still welcome, and it is not - the next HELLO is refused.
		;Collected rather than deleted here, because dropping a row mid-loop
		;mutates the map being walked.
		if !roster.Has(row) {
			struck.Push(row)
			continue
		}
		p.name := roster[row].name, p.role := roster[row].role
		p.user := roster[row].user
		;re-roled by hand into a resident, so it is owed the field the hive is
		;on - the same reason a resident gets one when it joins
		fleet_FollowOne(p)
	}
	for _, row in struck
		fleet_Drop(row, "was removed from the roster")
}

;Shout where we are. The fingerprint says which fleet this is without putting
;the secret on the wire; the port says where to knock. 255.255.255.255 reaches
;every machine on this subnet, which is as far as a fleet ever spans.
fleet_Beacon() {
	global beacon, port, term, startedBy, coordKey, fleetId, bindUntil, roster, label
	local open := (nowUnix() < bindUntil) ? 1 : 0

	if !beacon
		return 0
	;The fleet's identity rather than anything derived from the secret: the
	;fingerprint it carried gave most of the secret away (AUDIT.md, S3). The
	;mac says the beacon is the fleet's own, to a macro that holds the key, so
	;a beacon forged on the network cannot draw the fleet's macros away.
	return sock_UdpSend(beacon, "255.255.255.255", port + 1
		, fleet_Frame("FLEET", Map("port", port, "term", term, "row", startedBy
			, "fid", fleetId, "open", open
			, "mac", fleet_BeaconMac(coordKey, fleetId, port, term, startedBy, open)
			, "host", A_ComputerName, "size", roster.Count
			, "label", label)))
}

;Open the door. Only the host may ask, and never for longer than five
;minutes - the point of a window is that it closes.
fleet_OnOpen(s, frame) {
	global bindUntil, mandate, roster, doorMisses
	local row := fleet_RowOf(s), secs := fleet_Num(fleet_Field(frame, "secs", 120))

	;The mandate rather than the starter: a stand-in used to inherit this door.
	;
	;Said rather than ignored. A macro that is running the coordinator but does
	;not hold the say still offers its own Accept button, and a refusal in
	;silence made that button look as though it had worked.
	if !fleet_MayCommand(mandate, row, roster) {
		fleet_Log("refused to open the door for row " row
			. " - row " mandate " holds the say over this fleet")
		if row
			sock_SendLine(s, fleet_Frame("FAIL", Map("verb", "OPEN"
				, "why", "only row " mandate " may accept new macros")))
		return
	}
	;secs<=0 is the host shutting the door early rather than waiting it out -
	;the toggle on its own button sends this
	if (secs <= 0) {
		bindUntil := 0
		fleet_Event("stopped accepting new macros")
		return
	}
	bindUntil := nowUnix() + Min(Max(secs, 10), 300), doorMisses := 0
	fleet_Event("accepting new macros for " (bindUntil - nowUnix()) " seconds")
}

;A macro asking to be let in. It has proved the code - the fleet's secret,
;shown on the PC that opened the door - and its connection is sealed, so the
;secret is not handed over: it already has it. It used to arrive without one
;and be given it in clear (AUDIT.md, S2 and S4).
;
;The row number is assigned here and sent back. Nobody invents one, nobody
;has to remember which machine is which - the macro stores what it is told
;and uses it for every reconnection afterwards.
fleet_OnBind(s, frame) {
	global roster, rosterPath, rosterStamp, bindUntil, secret, fleetId
	local row, again, main

	if (fleet_RowOf(s) || !fleet_SessionProven(s)) {
		fleet_Log("refused a bind from a connection that has not proved the code")
		sock_SendLine(s, fleet_Frame("BYE", Map("why", "type the code shown on the fleet's PC"
			. " - or update this macro", "final", 0)))
		return
	}
	if (nowUnix() > bindUntil) {
		fleet_Log("refused a bind: the door is shut")
		sock_SendLine(s, fleet_Frame("BYE", Map("why", "this fleet is not accepting new macros")))
		return
	}
	again := (row := fleet_RowFor(frame)) ? 1 : 0
	if !again
		row := fleet_NextRow()
	if ((fleet_Field(frame, "role") = "main") && (main := roster_MainOtherThan(roster, row))) {
		fleet_Log("refused a bind as main: row " main " already is")
		sock_SendLine(s, fleet_Frame("BYE", Map("why", roster[main].name
			. " is already the main of this fleet. Join with another role, or change "
			. roster[main].name "'s role first.")))
		return
	}
	roster[row] := { row: row
		, name: fleet_Field(frame, "name", "row " row)
		, role: fleet_Field(frame, "role", "guid")
		, user: fleet_Field(frame, "user", "")
		, machine: fleet_Field(frame, "machine", "") }
	fleet_BumpRoster()
	fleet_Event((again ? "rebound " : "bound ") roster[row].name
		. " (" roster[row].role ") from "
		. fleet_Field(frame, "machine", "somewhere"))
	;the identity goes with the secret: a macro that was told one but not the
	;other would file this fleet's configuration in the last fleet's folder
	sock_SendLine(s, fleet_Frame("BOUND", Map("row", row, "fid", fleetId)))
	;a new account is a new configuration, and it travels at once for the same
	;reason a departure does
	fleet_BroadcastRoster()
}

;"Row N takes the coordinator from here."
;
;Only from the macro the mandate names. The order is broadcast rather than
;sent to N alone, and not only so everybody stops expecting this process:
;every macro keeps a local preference for who coordinates by default, and one
;that still named itself would reclaim the job within five seconds and undo
;the handover. The preference has to move with the order or the order does
;not hold.
;
;Then this process ends. A coordinator that has handed over has no job, and on
;one machine it has to go for the handover to work at all: the port is
;exclusive, so N could not bind while this one holds it. Not at once, because
;the order has to reach N and N has to get a process started - which it does
;against a listener that retries its bind for five seconds.
fleet_OnHost(s, frame) {
	global peers, roster, mandate, term
	local row := fleet_RowOf(s), want := fleet_Num(fleet_Field(frame, "row"))

	if !fleet_MayCommand(mandate, row, roster) {
		fleet_Log("refused a handover asked for by row " row
			. " - row " mandate " holds the say over this fleet")
		sock_SendLine(s, fleet_Frame("FAIL", Map("verb", "HOST"
			, "why", "only row " mandate " may hand the coordinator on")))
		return
	}
	if (!want || !roster.Has(want)) {
		fleet_Log("refused a handover to row " want " - not in the roster")
		sock_SendLine(s, fleet_Frame("FAIL", Map("verb", "HOST"
			, "why", "row " want " is not in this fleet")))
		return
	}
	;a row that is configured but not connected cannot start anything, and
	;handing the fleet to it would leave nobody coordinating until the grace
	;period ran out and an election picked somebody else anyway
	if (!peers.Has(want) || !peers[want].socket) {
		fleet_Log("refused a handover to row " want " - it is not connected")
		sock_SendLine(s, fleet_Frame("FAIL", Map("verb", "HOST"
			, "why", "row " want " is not connected")))
		return
	}
	fleet_Event("row " want " was asked to take the coordinator on behalf of row "
		. mandate)
	fleet_Send(fleet_Frame("TAKEOVER", Map("row", want, "mandate", mandate
		, "term", term)))
	SetTimer fleet_HandedOver, -2500
}

;Stand down. Its own function and its own timer so the order is out on the
;wire before the process that sent it goes.
fleet_HandedOver() {
	fleet_Log("handed the coordinator on - stopping")
	ExitApp 0
}

;The row this account already has, or 0 - see roster_RowFor for the rule.
fleet_RowFor(frame) {
	global roster

	return roster_RowFor(roster, fleet_Field(frame, "user")
		, fleet_Field(frame, "machine"), fleet_Field(frame, "name"))
}

;The next free row. Rows are never reused: a number that once meant one
;account should not quietly come to mean another.
fleet_NextRow() {
	global roster
	local r, best := 0

	for r, _ in roster
		if (r > best)
			best := r
	return best + 1
}

;Point the followers at the field the main is farming - fuzzy and tad, and
;only those, which is what roster_Follows says. They improve the field they
;stand in, so they go where the main goes - but only
;to farm, which is all a FIELD report ever means. Forwarded once per change:
;the main re-enters nm_GoGather every trip, and moving the whole hive on an
;unchanged field would be pure churn.
fleet_LeadField(field) {
	global peers, leadField
	local p, sent := 0

	if (field = leadField)
		return 0
	leadField := field
	for _, p in peers
		sent += fleet_FollowOne(p)
	if sent
		fleet_Event("main farming " field " - " sent " fuzzy/tad following")
	return sent
}

;Send one macro where the hive is standing, if it is a macro that follows at
;all. Every GOTO goes through here, so "who follows" is written down once.
fleet_FollowOne(p) {
	global leadField

	if ((leadField = "") || !p.socket || (p.state != "online"))
		return 0
	if !roster_Follows(p.role)
		return 0
	return sock_SendLine(p.socket, fleet_Frame("GOTO", Map("field", leadField))) ? 1 : 0
}

;Something worth a line in everybody's view, not only in the log file here.
;The macros keep their own copy, so the panel can show what the fleet has
;been doing without reading a file off somebody else's machine.
;The guid hop, once a beat: who goes in and out of the main server.
;
;The rules are fleet_HopPlan's; this only gathers what the macros have said
;and sends the moves. Nothing happens unless the main server says the hop is
;on. An account that has never said which server it is in takes no part - an
;older build, or one that has only just connected - because ordering it in or
;out on a guess is how accounts end up bouncing between servers. One that says
;it is in none of the fleet's servers does: a main link changed by hand leaves
;the whole fleet in a server it no longer has.
;
;The atk's seat follows what the atk says: it wants it from the extensions'
;Mondo timer and only until its Mondo is done, so it spends as little time in
;the main as the kill takes.
fleet_Hop() {
	global peers, servers, hopState
	local main := servers_Main(servers), now := nowUnix(), fleet := Map(), row, p, o, target, opt
	local mondo := 0

	if !(main && main.hop)
		return 0
	for row, p in peers {
		if !p.stated
			continue
		if ((p.role = "atk") && p.mondo && p.socket)
			mondo := 1
		if (p.charge < main.threshold)
			p.waitSince := 0
		else if !p.waitSince
			p.waitSince := now
		;present for ten minutes after it went quiet: its Roblox may well still
		;be holding the seat
		fleet[row] := { row: row, role: p.role
			, online: ((p.state = "online") && p.socket) ? 1 : 0
			, present: (p.socket || ((now - p.lastSeen) < 600)) ? 1 : 0
			, server: p.server, charge: p.charge, guidingField: p.guidingField
			, guidingUntil: p.guidingUntil, waitSince: p.waitSince }
	}
	opt := { now: now, capacity: main.capacity, threshold: main.threshold
		, blue: fleet_HopBlue(main.blue)
		, mondo: mondo }
	for o in fleet_HopPlan(fleet, opt, hopState) {
		target := (o.to = "main") ? main : servers_FirstReserve(servers)
		if !target {
			fleet_Event("guid hop: nowhere to send row " o.row " - the fleet has no reserve server")
			if hopState.pending.Has(o.row)
				hopState.pending.Delete(o.row)
			continue
		}
		sock_SendLine(peers[o.row].socket, fleet_Frame("MOVE"
			, Map("server", o.to, "slot", target.slot, "why", o.why)))
		fleet_Event("guid hop: row " o.row " (" peers[o.row].name ") to the " o.to " - " o.why)
	}
	return 1
}

fleet_OnError(e, *) {
	try fleet_Event("ERROR: " e.Message " (" e.What ", line " e.Line ")")
	return 1
}

fleet_Event(text) {
	fleet_Log(text)
	fleet_Send(fleet_Frame("EVENT", Map("at", nowUnix(), "text", text)))
}

;A plain text log beside the macro's own settings. Debugging a fleet by watching
;seven windows is hopeless; one file with timestamps is not. Bounded - see
;fleet_Append.
fleet_Log(text) {
	global logPath
	fleet_Append(logPath, text)
}

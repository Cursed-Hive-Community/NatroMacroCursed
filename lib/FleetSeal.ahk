;Fleet seal - proving the secret without sending it, and sealing what follows
;
;The fleet used to send its secret in clear in every HELLO, and handed it over
;in clear at binding. A macro obeyed whatever answered on the port or beaconed
;the right fingerprint, and the fingerprint gave most of the secret away. On a
;network anybody else is on, that let a stranger drive every macro of a fleet
;(AUDIT.md, S1 to S4).
;
;Now, on every connection:
;
;	coordinator -> CHALLENGE cn fid           a random number, in clear
;	macro       -> HELLO row fid mn proof     its own random number, and a
;	                                          keyed hash of both
;	coordinator -> WELCOME proof              the same, the other way round
;
;Each side proves it holds the fleet's key without sending it, and everything
;after WELCOME is sealed: encrypted, and signed with a sequence number, so it
;can be neither read, changed, replayed nor injected. Nothing here trusts the
;network.
;
;The key is not the secret itself but stretched from it (PBKDF2, a hundred
;thousand rounds, salted with the fleet's identity), so a recorded handshake
;or beacon cannot be used to guess the secret offline: each guess costs a
;hundred thousand hashes.
;
;The cipher is HMAC-SHA-256 in counter mode, then HMAC-SHA-256 over the
;result: one primitive, which Windows provides (bcrypt), and the same on 32-bit
;and 64-bit AutoHotkey. Frames are short, so its speed does not matter.
;
;The client side is invisible to the code that uses it: fleet_Dial returns an
;ordinary socket, the HELLO a macro sends with its secret is turned into a
;proof on the way out, and anything sent before the coordinator has proved
;itself waits. The server side is explicit - the coordinator decides what to
;say to a macro that fails - through fleet_Serve, fleet_Proven and
;fleet_Welcome.

;--- primitives ---------------------------------------------------------------

;SHA-256 opened for HMAC, once per process.
fleet_SealAlg() {
	static h := 0

	if !h
		if DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &h, "WStr", "SHA256"
			, "Ptr", 0, "UInt", 0x8, "UInt")
			throw Error("Windows refused to open SHA-256 (bcrypt)")
	return h
}

;A string as its UTF-8 bytes, without the null StrPut adds.
fleet_Utf8(text) {
	local n := StrPut(text, "UTF-8"), b := Buffer(Max(n, 1), 0)

	StrPut(text, b, "UTF-8")
	b.Size := n - 1
	return b
}

fleet_Hex(buf) {
	local out := ""

	Loop buf.Size
		out .= Format("{:02x}", NumGet(buf, A_Index - 1, "UChar"))
	return out
}
;Bytes from hex, or 0 for anything that is not an even run of hex digits -
;what is decoded here arrived from the network.
fleet_Unhex(hex) {
	local b

	if (Mod(StrLen(hex), 2) || RegExMatch(hex, "[^0-9a-fA-F]"))
		return 0
	b := Buffer(StrLen(hex) // 2, 0)
	Loop b.Size
		NumPut("UChar", Integer("0x" SubStr(hex, 2 * A_Index - 1, 2)), b, A_Index - 1)
	return b
}

;HMAC-SHA-256 of data under key, both Buffers, as a Buffer of 32 bytes.
fleet_HmacBuf(key, data) {
	local out := Buffer(32, 0)

	if DllCall("bcrypt\BCryptHash", "Ptr", fleet_SealAlg(), "Ptr", key, "UInt", key.Size
		, "Ptr", data, "UInt", data.Size, "Ptr", out, "UInt", 32, "UInt")
		throw Error("Windows refused to compute an HMAC (bcrypt)")
	return out
}
;The same with a key in hex and a text, as hex.
fleet_Hmac(keyHex, text) {
	return fleet_Hex(fleet_HmacBuf(fleet_Unhex(keyHex), fleet_Utf8(text)))
}

;n random bytes from the system's generator, as hex.
fleet_Random(n := 16) {
	local b := Buffer(n, 0)

	if DllCall("bcrypt\BCryptGenRandom", "Ptr", 0, "Ptr", b, "UInt", n, "UInt", 0x2, "UInt")
		throw Error("Windows refused random bytes (bcrypt)")
	return fleet_Hex(b)
}

;The fleet's key, from its secret and identity. A hundred thousand rounds:
;about a tenth of a second here, once per secret, and the whole cost of every
;guess for anybody holding a recorded handshake. Kept for the life of the
;process.
fleet_Key(secret, fid) {
	static cache := Map()
	local id := secret "`n" fid, pw, salt, out

	if (secret = "")
		return ""
	if cache.Has(id)
		return cache[id]
	pw := fleet_Utf8(secret), salt := fleet_Utf8("natro fleet|" fid), out := Buffer(32, 0)
	if DllCall("bcrypt\BCryptDeriveKeyPBKDF2", "Ptr", fleet_SealAlg(), "Ptr", pw, "UInt", pw.Size
		, "Ptr", salt, "UInt", salt.Size, "Int64", 100000, "Ptr", out, "UInt", 32, "UInt", 0, "UInt")
		throw Error("Windows refused to derive a key (bcrypt)")
	return cache[id] := fleet_Hex(out)
}

;A proof: the key's hash of what it is for and the values it binds, joined.
;Each use names itself first, so a proof made for one step can never be
;played back as another.
fleet_Proof(key, what, parts*) {
	local text := what, p

	for p in parts
		text .= "|" p
	return fleet_Hmac(key, text)
}

;--- sealing ------------------------------------------------------------------

;The keys of one connection, from the fleet's key and both random numbers:
;"up" is macro to coordinator, "down" the other way. Each direction has its
;own keys and its own count.
fleet_SealKeys(key, cn, mn) {
	local base := fleet_Hmac(key, "session|" cn "|" mn)

	return { up: { e: fleet_Hmac(base, "up enc"), m: fleet_Hmac(base, "up mac"), seq: 0 }
		, down: { e: fleet_Hmac(base, "down enc"), m: fleet_Hmac(base, "down mac"), seq: 0 } }
}

;One line sealed: ~seq:ciphertext:mac. The keystream is the encryption key's
;hash of the sequence number and the block number, so no two lines ever share
;one.
fleet_Seal(d, text) {
	local seq := ++d.seq, pt := fleet_Utf8(text)
	local ct := fleet_SealXor(d.e, seq, pt), hex := fleet_Hex(ct)

	return "~" seq ":" hex ":" SubStr(fleet_Hmac(d.m, seq ":" hex), 1, 32)
}
;The line back, or "" when it is not the next one in order or its mac is not
;right - which is the only thing a caller needs to know about it.
fleet_Unseal(d, line) {
	local m, pt

	if !RegExMatch(line, "^~(\d{1,15}):([0-9a-f]*):([0-9a-f]{32})$", &m)
		return ""
	if (Integer(m[1]) != d.seq + 1)
		return ""
	if !(SubStr(fleet_Hmac(d.m, m[1] ":" m[2]), 1, 32) == m[3])
		return ""
	d.seq++
	if !(pt := fleet_Unhex(m[2]))
		return ""
	pt := fleet_SealXor(d.e, d.seq, pt)
	return pt.Size ? StrGet(pt, pt.Size, "UTF-8") : ""
}
fleet_SealXor(keyHex, seq, src) {
	local key := fleet_Unhex(keyHex), out := Buffer(Max(src.Size, 1), 0), i := 0, blk, n

	out.Size := src.Size
	while (i < src.Size) {
		blk := fleet_HmacBuf(key, fleet_Utf8(seq ":" (i // 32)))
		n := Min(32, src.Size - i)
		Loop n
			NumPut("UChar", NumGet(src, i + A_Index - 1, "UChar") ^ NumGet(blk, A_Index - 1, "UChar")
				, out, i + A_Index - 1)
		i += 32
	}
	return out
}

;--- the macro's side ---------------------------------------------------------

;sock_Connect, with the handshake underneath. The HELLO sent on it is turned
;into a proof - its secret field never leaves this machine - and everything
;sent before the coordinator has proved itself waits for it.
;
;What the caller's callback can see that it could not before: a BYE that came
;before the coordinator proved anything carries unproven=1, because anybody
;can send one, and one from a coordinator that failed its proof carries
;impostor=1 too.
fleet_Dial(host, port, callback) {
	local s := sock_Connect(host, port, callback), st

	if !s
		return 0
	st := sock_Entry(s)
	st.sess := { side: "client", state: "wait", at: nowUnix(), held: [], hello: ""
		, cn: "", fid: "", key: "", mn: "", row: "", keys: 0 }
	st.in := fleet_ClientIn, st.out := fleet_ClientOut
	return s
}
;Has this connection's coordinator proved itself? For a macro that waits too
;long: an older coordinator never asks.
fleet_SessionReady(s) {
	local st := sock_Entry(s)

	return (st && st.HasOwnProp("sess") && (st.sess.state = "ready")) ? 1 : 0
}
fleet_SessionAge(s) {
	local st := sock_Entry(s)

	return (st && st.HasOwnProp("sess")) ? nowUnix() - st.sess.at : 0
}

fleet_ClientOut(s, text) {
	local st := sock_Entry(s), sess := st.sess, frame

	switch sess.state {
		case "ready":
			return fleet_Seal(sess.keys.up, text)
		case "bad":
			return ""
	}
	frame := fleet_Parse(text)
	if (frame && (frame.verb = "HELLO") && (sess.hello = "")) {
		sess.hello := text
		if (sess.cn != "")
			sock_SendRaw(s, fleet_ClientHello(sess))
		return ""
	}
	sess.held.Push(text)
	return ""
}
;The HELLO as it goes out: no secret, a random number and the proof instead.
;The identity is the HELLO's own, or, for a macro joining a fleet it has not
;been told the identity of, the one the coordinator gave.
fleet_ClientHello(sess) {
	local frame := fleet_Parse(sess.hello), fid, secret

	secret := fleet_Field(frame, "secret")
	fid := fleet_Field(frame, "fid")
	if (fid = "")
		fid := sess.fid
	sess.key := fleet_Key(secret, fid), sess.mn := fleet_Random(16)
	sess.row := fleet_Field(frame, "row"), sess.fidUsed := fid
	if frame.fields.Has("secret")
		frame.fields.Delete("secret")
	frame.fields["fid"] := fid
	frame.fields["mn"] := sess.mn
	frame.fields["proof"] := fleet_Proof(sess.key, "hello", fid, sess.row, sess.cn, sess.mn)
	sess.state := "hello"
	return fleet_Frame("HELLO", frame.fields)
}

fleet_ClientIn(s, line) {
	local st := sock_Entry(s), sess := st.sess, frame, text, held

	if (sess.state = "ready") {
		if ((text := fleet_Unseal(sess.keys.down, line)) = "")
			fleet_SealBroken(s, "a sealed line from the coordinator did not check out")
		return text
	}
	if (sess.state = "bad")
		return ""
	if !(frame := fleet_Parse(line))
		return ""
	switch frame.verb {
		case "CHALLENGE":
			if (sess.cn != "")
				return ""
			sess.cn := fleet_Field(frame, "cn"), sess.fid := fleet_Field(frame, "fid")
			if (sess.hello != "")
				sock_SendRaw(s, fleet_ClientHello(sess))
			return ""
		case "WELCOME":
			if ((sess.state != "hello")
				|| !(fleet_Field(frame, "proof") == fleet_Proof(sess.key, "welcome"
					, sess.fidUsed, sess.row, sess.cn, sess.mn))) {
				sess.state := "bad"
				return fleet_Frame("BYE", Map("why", "the coordinator could not prove it"
					. " holds this fleet's secret", "final", 0, "unproven", 1, "impostor", 1))
			}
			sess.keys := fleet_SealKeys(sess.key, sess.cn, sess.mn)
			sess.state := "ready"
			held := sess.held, sess.held := []
			for text in held
				sock_SendLine(s, text)
			return ""
		case "BYE":
			;anybody can say this before the coordinator has proved itself
			return line " unproven=1"
	}
	return ""
}

;--- the coordinator's side ---------------------------------------------------

;A connection has just been accepted: ask it to prove itself. Nothing it says
;is believed until it has.
fleet_Serve(s, fid) {
	local st := sock_Entry(s), cn := fleet_Random(16)

	if !st
		return 0
	st.sess := { side: "server", state: "wait", at: nowUnix(), cn: cn, fid: fid, keys: 0 }
	st.in := fleet_ServerIn
	return sock_SendLine(s, fleet_Frame("CHALLENGE", Map("cn", cn, "fid", fid, "v", 2)))
}
;Does this HELLO prove the key? It binds the identity and row the macro claims,
;and both random numbers.
fleet_Proven(s, frame, key) {
	local st := sock_Entry(s)

	if !(st && st.HasOwnProp("sess") && (st.sess.side = "server") && (st.sess.state = "wait"))
		return 0
	if ((fleet_Field(frame, "mn") = "") || (key = ""))
		return 0
	return (fleet_Field(frame, "proof") == fleet_Proof(key, "hello", fleet_Field(frame, "fid")
		, fleet_Field(frame, "row"), st.sess.cn, fleet_Field(frame, "mn"))) ? 1 : 0
}
;Prove ourselves back, then seal the connection both ways.
fleet_Welcome(s, frame, key) {
	local st := sock_Entry(s), sess := st.sess, mn := fleet_Field(frame, "mn")

	sock_SendLine(s, fleet_Frame("WELCOME", Map("proof", fleet_Proof(key, "welcome"
		, fleet_Field(frame, "fid"), fleet_Field(frame, "row"), sess.cn, mn))))
	sess.keys := fleet_SealKeys(key, sess.cn, mn)
	sess.state := "ready"
	st.out := fleet_ServerOut
	return 1
}
;Has this connection proved itself?
fleet_SessionProven(s) {
	local st := sock_Entry(s)

	return (st && st.HasOwnProp("sess") && (st.sess.state = "ready")) ? 1 : 0
}

fleet_ServerOut(s, text) {
	return fleet_Seal(sock_Entry(s).sess.keys.down, text)
}
;Before the proof, lines pass as they are: the coordinator reads the HELLO
;itself and ignores anything else from a connection with no row. After it,
;only sealed lines, in order.
fleet_ServerIn(s, line) {
	local sess := sock_Entry(s).sess, text

	if (sess.state != "ready")
		return line
	if ((text := fleet_Unseal(sess.keys.up, line)) = "")
		fleet_SealBroken(s, "a sealed line from a macro did not check out")
	return text
}

;Connections that have not proved themselves in fifteen seconds are closed,
;and no more than thirty-two may wait at once: anybody can open one, and an
;unanswered connection used to be kept for ever (AUDIT.md, S7).
fleet_SweepUnproven(limit := 15) {
	global sock_state
	local s, st, stale := []

	for s, st in sock_state
		if (st.HasOwnProp("sess") && (st.sess.side = "server") && (st.sess.state != "ready")
			&& ((nowUnix() - st.sess.at) > limit))
			stale.Push(s)
	for s in stale
		sock_Close(s)
	return stale.Length
}
fleet_UnprovenCount() {
	global sock_state
	local s, st, n := 0

	for s, st in sock_state
		if (st.HasOwnProp("sess") && (st.sess.side = "server") && (st.sess.state != "ready"))
			n++
	return n
}

;A line that fails its seal ends the connection, through the owner's callback
;as a close from the other end would.
fleet_SealBroken(s, why) {
	local st := sock_Entry(s), cb

	sock_Problem(s, why)
	st.sess.state := "bad"
	cb := st.callback
	SetTimer () => (sock_Entry(s) ? (cb.Call(s, "close", ""), sock_Close(s)) : 0), -1
}

;--- the beacon ---------------------------------------------------------------

;The mac on a beacon: who may trust it is whoever holds the key. It binds
;what a macro acts on - where to knock, the term and who started it, and
;whether the door is open.
fleet_BeaconMac(key, fid, port, term, row, open) {
	return SubStr(fleet_Proof(key, "beacon", fid, port, term, row, open), 1, 32)
}

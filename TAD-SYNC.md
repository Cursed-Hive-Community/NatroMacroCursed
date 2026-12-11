# Tad sync: your tad and fuzzy accounts follow your main

Your main farms a field; every tad and fuzzy account walks to that field and
farms it too, because the field they stand in is the one they improve. When
the main changes field, they change with it. Nothing is typed twice.

In this fork, tad sync is part of **Fleet**: the macros on your accounts talk
to each other over your network. It is not the `tad-sync` branch of Natro
Macro Dev, which works differently and is not in this fork.

> **Status.** The pieces are covered by automated tests on one Windows
> machine. One fleet has run for a day on two PCs, and its logs were read:
> following works, to within about three seconds of the main, but the alts
> stopped following after the main's macro was restarted. That is fixed in
> this version and tested on one machine, not yet on two: see "The alts
> stopped following" below. Use it on a network that only
> your own machines are on: a macro does not yet check who it is taking
> orders from.

# Before you start

- Every account has its own macro folder, each one installed with this fork:
  see [INSTALL.md][install].
- All the macros run on **one PC**, or on PCs on **the same home network**.
- Every account is in the **same server**. Tad sync chooses the field the
  alts gather; it does not move them between servers.

# 1. Start the fleet on the main

On the macro that plays your **main** account:

1. Open the **Extensions** tab and press **Fleet panel**, then **Settings**.
2. Press **Set up this macro**.
3. Fill in the window:
   - **Name**: anything, it is only a label - `Main` will do;
   - **Role**: `main`;
   - **User**: the exact Roblox username of that account.
4. Press **Start a new fleet here**.

That macro now runs the fleet.

# 2. Add each tad and fuzzy account

Do this once per alt, one at a time.

Every macro of the fleet has to run the same version. Since 7 December a
macro proves the fleet's secret instead of sending it, and an older macro and
a newer one refuse each other, with a message saying to update.

On the **main's** macro, in the same Settings window, press **Accept new
macros**. The door stays open for two minutes and the button counts down.
While it is open, the window shows **Code for the new macro**: a short code
of letters and digits.

Then on the **alt's** macro:

1. **Extensions**, **Fleet panel**, **Settings**, **Set up this macro**.
2. **Role**: `tad` or `fuzzy`. Nothing is picked for you, and the buttons
   stay grey until a role is chosen.
3. **User**: the alt's Roblox username.
4. **Code shown on the fleet's PC**: the code from the main's window.
5. Wait for the line saying `Found ... accepting new macros`, then press
   **Join this fleet**. If nothing is found after a few seconds, type the
   address the main's Settings window shows (`Address: ...`) in **Not found?
   Type its address**, then press **Join this fleet**.

A message says `Joined`. From now on that macro rejoins by itself every time
it starts; this step is never repeated.

# 3. Choose which trips the alts follow

On the **main's** macro only: Settings, **Advanced**, the box **Fuzzy and tad
accounts follow the main into**.

| Box | Ticked by default | Why |
|---|---|---|
| Its own field | yes | where the main normally farms |
| The boosted field | yes | the whole point of a fuzzy |
| A quest field | no | an errand for the main alone |
| A planter field | no | the same |

When a trip is not followed, the alts stay where they were: in the field the
main will come back to.

# 4. Start everything

Start every macro the usual way (F1).

The main says which field it is going to as soon as it picks it, before it
walks there. Every tad and fuzzy stops what it is doing within a quarter of a
second, resets to its hive and goes to that field. It stays there until the
main moves again or its own bag is full. A full bag is converted the way that
macro's Natro is set, reset or walk, and the alt goes straight back.

An alt that starts, restarts or reconnects later is told the main's field as
soon as it joins. The field is also repeated every five seconds, so an alt
that missed the order is put right within one beat.

# What a tad or fuzzy account does not do

An account set as `tad` or `fuzzy` has one job: being in the main's field,
as soon as possible and for as long as possible. Its macro skips everything
else Natro would do:

- planters, quests and bug runs;
- collecting, dispensers and the sticker stack;
- boosts, boosters and the shrine;
- Mondo and the night hunt.

It gathers with no time limit: only a full bag or the main moving makes it
leave.

Until the main has said where it is, the alt farms its own field. If Fleet is
switched off on it, or the fleet turns it away for good, it is an ordinary
Natro again and does all of the above.

# Changing an account later

On any macro in the fleet, Settings, section **3 - the accounts**: click the
account, change its **Role**, press **Update**. The change reaches every
macro. A fleet has one main: to move the role, change the old main first.
An alt taken off `tad` or `fuzzy` stops following straight away, without a
restart.

To take a macro out of the fleet: its own Settings, **Leave the fleet**.

**Talk to the other macros**, on the macro's main window, works at once:
untick it and that macro stops talking to the fleet, tick it and it joins
again, without a restart. It is not the same as leaving: the macro keeps its
place in the fleet and comes back to it.

# Copying a macro folder

A copied folder carries the account with it: its place in the fleet is in
`settings\nm_config.ini`. Started, a copy notices it is not where that
account was set up, does not talk to the fleet, and asks what it is for:

- **Stay out of the fleet**: to change or test things. Nothing is sent to
  the fleet, and the original keeps its place.
- **Join as another account**: the copy will play another Roblox account. It
  opens the usual join window, where you pick that account's username and
  role; the original's username is refused. Press **Accept new macros** on
  the main first, as for any new account.
- **This replaces the original**: the macro moved to this folder or PC.
  Close the old folder first: while it is running, the fleet keeps it and
  turns the new one away.

Never press **Leave the fleet** in a copy made before this version: it
would take the original's place off the fleet.

# When something is wrong

**The alt says `Listening for a fleet on your network...` and nothing
happens.**

- The door is shut: press **Accept new macros** on the main again. It only
  stays open for two minutes.
- Windows Firewall blocked the macro. If Windows asks whether to allow
  **AutoHotkey** on the network, allow it on **private** networks, on every
  PC. If you already answered no, allow AutoHotkey in Windows Security,
  Firewall, *Allow an app through firewall*.
- The two PCs cannot hear each other. A macro finds the fleet by a message
  sent to the whole network, and guest Wi-Fi or a router with *client
  isolation* drops it. Put both PCs on the same normal network, or run the
  macros on one PC.

Or go round it: the main's Settings window shows the main PC's address in
section 1. Type it in the alt's join window under **Not found? Type its
address**. The alt keeps that address and uses it to reconnect from then on.

**The alt says `That code is not this fleet's`.**

Type the code again, exactly as the main's window shows it. Three wrong codes
close the main's door: press **Accept new macros** again.

**A macro's panel says it is older than the fleet's coordinator, or that the
coordinator did not ask it to prove itself.**

One macro runs another version. Update every macro of the fleet, then start
them again.

**A macro's panel says `... is already connected from ... - this macro is
a copy of it`.**

Two macro folders hold the same account, and the other one is running. It
is a copy made before copies could recognise themselves. Close one, or in
the one that should not be there untick **Talk to the other macros**.

**The alt joined but keeps farming its own field.**

Open the Fleet panel on the alt. The line at the top says what that account
is doing: following the main into a field, waiting for the main to say
where it farms, or farming its own field because of its role. On any
macro, a yellow card is a follower that is not in the main's field, and
each card shows the field next to the role.

- Its role is not `tad` or `fuzzy`: check section 3 on the main.
- The main's role is not `main`. Only an account set as main is followed.
- The main is on a trip whose box is unticked in step 3.
- The main has not started a gather trip yet since it was started.
- The alt's Natro has no pattern for the main's field.

Each macro writes what it heard and did in `settings\fleet_macro.log`. On the
alt, `the main is farming X - following it now` means the order arrived, and
`gather trip: following the main into X` means it acted on it. On the main,
each field is listed with whether it was announced.

**The alts stopped following, and nothing looks wrong.**

Every macro says it is connected, the main changes field, and an alt stays
where it was. This happens after the main's macro has been stopped for more
than 45 seconds while the alts kept running: an alt takes over running the
fleet, and when the main came back the macros could end up split between
two coordinators. It is fixed in this version: the main asks the alt for
its job back, and every macro moves with it within a few seconds. If you
still see it, this is how to tell and what to do.

- On the main, the Fleet panel should show every account, and
  `settings\fleet_macro.log` should say `main farming X - 2 fuzzy/tad
  following` (with your number of alts) at each change of field. A lower
  number, or no such line, means some alts are elsewhere.
- To put it right: stop the alts' macros, check the main's macro is
  running, then start the alts again.
- Every macro must be on this version: an older one still splits.

**The main's PC is turned off.**

Another macro takes over running the fleet after 45 seconds. The alts keep
farming the last field they were sent to. No macro stops because the fleet
is gone. When the main returns it asks for the job back and is given it.

**The Fleet panel shows an error.**

Copy the exact line and send it along with the step you were on.

[install]: INSTALL.md

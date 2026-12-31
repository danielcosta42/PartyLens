-- LibChehulMesh v4 - shared mesh for the Chehul addon family (PartyLens, GuildOS,
-- ProfessionHelper, Lodestar). SHIP THIS FILE IDENTICAL in each addon.
--
-- Transport is now AceComm-3.0 + ChatThrottleLib (bundled) — proper priority-based
-- rate limiting (no more disconnect-from-spam) + automatic message chunking (no more
-- manual byte budgets). One instance at _G.ChehulMesh; first addon to load wins.
--
-- BUSES (all automatic, all work from timers — measured on this client):
--   :Guild / :Group / :Proximity(SAY) / :Yell / :Whisper(target)   -> fire-and-forget
--   :Realm(prefix, payload [, key])  -> the WIDE bus. The old click-flushed CHANNEL is
--     DEAD here (timer channel-send is gated; the click-flush delivered 0 in practice),
--     so realm-wide now rides YELL — zone-wide (whole city, >> SAY's ~40yd), timer-safe,
--     exactly how NovaWorldBuffs syncs. Coalesced by key + probabilistic (only a subset
--     yells each cycle, anti-spam) + gated to non-instance/non-ghost. Callers already do
--     Guild/Proximity themselves, so :Realm adds the zone-wide YELL on top. YELL is
--     layer-local (like SAY), so cross-LAYER reach still comes from Guild + Whisper.
--
--     CRITICAL: SAY/YELL ride the PUBLIC-chat pipe, governed by the client's strict
--     chat-message rate limit ("The number of messages that can be sent is limited").
--     ChatThrottleLib does NOT model that limit (it only paces the addon byte-throttle),
--     so the realm flush PACES itself: at most YELL_PER_FLUSH yells per cycle, spaced
--     YELL_GAP seconds apart, off a size-bounded queue. ALWAYS pass a stable, low-
--     cardinality coalesceKey — feeding per-item/unbounded data without one is what
--     floods the limit (a per-node feed with no key made every item its own queue slot).
--
-- RECEIVE: :Register(prefix, handler) - handler(payload, sender, dist) fires for any
-- distribution (Guild/Group/SAY/YELL/Whisper) of that prefix.
--
-- v5: WoW: Forever (and retail) refuse SAY and YELL addon messages outright: InvalidChatType (4), measured by
-- the CehulNet backoffice in cities and in a dungeon, from clicks and from timers, build 1.60.1.70862. They also
-- refuse addon messages on custom channels. AceComm never reads the result, so v4 counted every yell as sent
-- and the realm bus reached nobody. Now:
--   * the first SAY and the first YELL of a session go raw through C_ChatInfo.SendAddonMessage, which answers.
--     A bus the game calls InvalidChatType is dead for the session (M.dead): :Proximity/:Yell return false,
--     CanYell() says no. Where it works (TBC Anniversary) the message simply went out, and nothing changes.
--   * once YELL is dead, a DIRECTORY: one hidden, passworded channel per faction that every client joins, never
--     to talk in it (the game refuses that) but to read its member list, which the server still hands out. It
--     is how WoWForeverRace, Overlord and HeadHunter cross the realm on Forever (same faction, every home
--     server). :Realm then flushes each item by whisper to REALM_FANOUT random members of it; callers that relay
--     (beacons, race digests, the HELLO) spread it on from there. Nothing goes from inside an instance or a
--     chat lockdown: a whisper there counts against the prefix throttle, and a lockdown holds it anyway.
-- v6: a member who logs off stays on the directory until the next read, and the realm flush's whisper to them
-- printed "No player named X is currently playing" in every v5 client's chat (launch peak, 2026-11-08). Now
-- that line is hidden for a name the directory whispered in the last TRIED_SECONDS, the name leaves the list at
-- once and stays out for BAD_SECONDS, and a name the roster gave with a realm is tried once in that spelling
-- before it goes. The list is read every 120 s instead of 300.
-- v7 (chehulnet#1): on 2026-11-08 the Forever server began answering INVALID_NAME to ChehulNetH (other channel names
-- still join, same build). At login the game put clients back in the saved channel, the server refused it, the
-- channel stayed listed but disabled, and v6 took GetChannelName > 0 for "in" and never read a member: the realm bus
-- reached nobody outside the guild. A refusal that looks deliberate is not dodged with another name. Now:
--   * a refusal notice (INVALID_NAME, WRONG_PASSWORD, BANNED) marks the directory refused for the session
--     (M.dir.refused): the list empties, the client leaves the dead channel and stops joining. A channel listed but
--     disabled gets one leave and one join, and the server's answer decides.
--   * PEERS replace the directory: every sender heard on a registered prefix (guild, group, whisper) is a peer,
--     guild ones marked; once YELL is dead a client whispers a sample of the peers it heard to one peer every
--     PEX_INTERVAL ("ChehulPeers", PX1|q|names), and gets that peer's sample back (PX1|a), rate-limited per asker
--     and per minute. The realm flush whispers fresh peers outside the guild, plus directory members where the
--     directory still works. Hosts may pass a SavedVariables table (Mesh:PeerStore) so the next login starts the
--     exchange with names it knew; those get no realm item until they answer.
--   * every prefix an older copy registered is pointed at this version's receive route, so its senders count.
-- v8 (chehulnet#3): a realm item reached 3 peers and stopped there; the guild of whoever got it never heard it; the
-- flush still drew YELL's 34% share; the fan-out took names nobody confirmed; a new peer waited up to a minute for
-- an exchange; and the mesh did not know which addons a peer runs. Now:
--   * RELAY: :Realm(prefix, payload, key, true) marks an item for relaying. It goes to peers that run v8 in an
--     envelope on ChehulRelay ("RL1|id|hops|origin|prefix|payload"), raw to the others as before. A v8 client
--     takes each origin/id once, hands it to the host as dist "RELAY" with the origin as sender (claimed, not
--     verified) only for prefixes the host declared with :Relayable, and passes it on while hops remain to
--     RELAY_FANOUT v8 peers outside its guild, never back to who sent it. Hosts trust dist "GUILD" (GuildOS's
--     officer ads, Lodestar's guild boards), so a relayed item is never handed over as GUILD or WHISPER, and the
--     control prefixes (alerts, ping, peers, probe, relay) are never relayed.
--   * GUILD RELAY: who gets an envelope by whisper says it once on GUILD after 0.5-3 s, unless the same item comes
--     on GUILD first: one whisper into a guild reaches all of it. Who gets it on GUILD passes nothing on.
--   * a budget per minute for relay whispers and guild relays; nothing from an instance or a chat lockdown.
--   * the flush draws YELL_PERCENT only while YELL lives: a whisper outside an instance has no prefix throttle.
--   * the fan-out draws heard peers first (they answered); named ones only fill what is missing.
--   * a peer outside the guild heard for the first time gets an exchange within seconds (PEX_EAGER a minute).
--   * :Seed(name) takes a name a host knows runs Chehul (an author of its data); :Tag(name, tags, version) keeps
--     the addons and mesh version a peer's HELLO gave, and :Peers(tag) lists the fresh ones running that addon.
-- v9 (chehulnet#5): on 2026-11-10 the server took ChehulNetH again, with no new build and no hotfix about chat: the
-- INVALID_NAME of 11-08 looks like a block on that one name after the launch's peak of "No player named". What
-- weighs on the server is ours, so:
--   * ONE CHANNEL PER RULESET where the game has regional unique names (Forever): ChehulNet + faction + HC, RPPvP,
--     RP, PvP or PvE (C_GameRules). A whisper does not cross rulesets, and the faction-wide list sent every realm
--     item drawn from another ruleset to a "No player named". A client the game put back in the old faction channel
--     leaves it once. Without regional unique names (Anniversary, retail) the name is the one it was.
--   * THE LIST IS READ RARELY: on joining, then after DIR_READ plus a jitter fixed per client, and only while the
--     client has fewer than DIR_ENOUGH confirmed links (it was every client, every 120 s, the whole list).
--   * THE DIRECTORY ONLY FILLS: realm items draw heard peers first, members of a list read within DIR_FRESH after.
--   * A BRAKE: NF_LIMIT "No player named" for names the mesh whispered within NF_WINDOW and the realm bus and the
--     peer exchange use heard peers only, until the count drops.
--   * WRONG_PASSWORD or BANNED (someone took the channel and locked it) lead to the same name with a number (…2, up
--     to DIR_MAX_NUM), one step per refusal. INVALID_NAME still ends the directory for the session, no other name.
-- v10 (chehulnet#9): Warmth, the family's campfire addon, announces a camp on the realm bus under ChehulCamp. The
-- prefix joins the family's relayed prefixes, so a client that runs GuildOS, Lodestar or PartyLens and not Warmth
-- still passes a camp's announce on. Low rate by design: one announce per camp every four minutes.
-- v11 (chehulnet#11): someone took ChehulNetH and changed its password (CurseForge report, 2026-11-10). Besides the
-- WRONG_PASSWORD notice the game fires CHANNEL_PASSWORD_REQUEST, and Blizzard's UI answers it with a password box,
-- on each of our joins and on each login, when the game rejoins the channels saved at logout. v10 heard only the
-- notice, so the box stayed. Now, for a channel whose name starts with DIR_PREFIX:
--   * the box is closed at once and again a frame later, except in gamepad mode: closing a Blizzard dialog from an
--     addon runs its close callbacks tainted, and in gamepad mode those include the gamepad's popup handler (the
--     taint of guildos#315). There the player cancels it.
--   * the directory's own channel steps to the next number, as WRONG_PASSWORD does (whichever comes first steps;
--     the other finds the name already changed).
--   * any other family channel (the faction-wide one of v5–v8, one this session moved away from) is left, so the
--     game stops saving it and the next login asks nothing. Its notices stay out of the chat.
-- v12 (guildos#393): GuildOS players on WoW: Forever saw a red "You are doing that too fast" (ERR_GENERIC_THROTTLE)
-- while idle, and "No player named" lines in chat. The Forever server answers about 30 whispers a minute from one
-- character with that error (measured in guildos#393), and refuses what came too fast; AGENTS.md said whispers outside
-- instances had no throttle, which was wrong. v11 whispered unpaced: the realm flush (up to YELL_PER_FLUSH items x
-- REALM_FANOUT names every REALM_INTERVAL), the relay (30 whispers a minute x RELAY_FANOUT, counted per message while
-- an envelope of 2000 bytes is 8 parts on the wire), the peer exchange and ChehulNet's replies: 70 and more a minute
-- at worst. ChatThrottleLib paces bytes a second, not whispers. Now:
--   * ONE BUDGET for every whisper the mesh sends (realm flush, relay, peer exchange, :Whisper): WHISPER_BUDGET parts
--     a minute (12; a host may set ChehulMesh.WHISPER_BUDGET), a part being one message on the wire (AceComm cuts a
--     payload over 255 bytes into parts of 254). A token bucket of WHISPER_BURST parts refilled at the budget's pace,
--     plus a log of the last 60 s that never lets a minute hold more than the budget (a message bigger than the whole
--     budget goes only into an empty minute). Over budget a realm item waits in the queue (the newest per key still
--     replaces it), a relay is dropped (stats.rlDrop), an exchange is skipped (stats.pexSkip), a budgeted :Whisper
--     returns false (stats.wRefused).
--   * THE ERROR ITSELF: UI_ERROR_MESSAGE with ERR_GENERIC_THROTTLE (the global string, or the message id through
--     GetGameMessageInfo / LE_GAME_ERR_GENERIC_THROTTLE) pauses every mesh whisper for THROTTLE_PAUSE (60 s) and halves
--     the budget (not below WHISPER_MIN); from the pause's end it wins one part a minute back every THROTTLE_RECOVER.
--   * lower defaults: RELAY_BUDGET 30 -> 6, now in parts; REALM_FANOUT 3 -> 2.
--   * M.whisperGate = function(target, parts, prefix) ... end: a host (GuildOS's WhisperQueue) may veto (false) or
--     account each mesh whisper the budget lets through. A host's own :Whisper(prefix, payload, target) is charged to
--     the budget (the mesh's own whispers wait while hosts fill it) but never refused nor gated: a host paces its own,
--     and a host copy older than v12 cannot know a whisper might not go. :Whisper(prefix, payload, target, true) is
--     one the family sends on its own account (ChehulNet v18's PONG, DIAGR, HELLO answers): budgeted, paused, gated.
--   * "No player named": every mesh whisper, :Whisper too, marks its name tried for TRIED_SECONDS (60), refreshed when
--     AceComm actually sends each part (a long ChatThrottleLib backlog sent parts after v11's 30 s), and the line
--     matches whatever the server spells: hyphen or space, any case, with or without the realm. M:MarkTried(name)
--     lets a host mark its own. The new filter goes through the shared table; v6–v11's stay installed but find their
--     old table empty, so they hide nothing and act on nothing.
--   * Stats(): wBudget, wUsed, wTokens, wPaused (seconds left), wSent (parts), wRefused, wGate, wThrottle, rlDrop,
--     pexSkip, realmWait. M:WhisperBudget() returns the same live numbers.
-- v13 (chehulnet#16): the life of a node. Nobody said goodbye, so a client that logged off stayed "fresh" for 15
-- minutes and got realm items, relays and exchanges until one whisper hit "No player named"; and the exchange asked
-- the peer asked longest ago, that is, names nobody confirmed first and the longest silent next. Now:
--   * A NODE SAYS IT LEAVES: "PX1|b" on ChehulPeers, raw, to the guild, the group and the BYE_PEERS v13 peers it
--     whispered last (they are who believes it is on), at PLAYER_CAMPING, PLAYER_QUITING or PLAYER_LOGOUT (not on a
--     /reload). LOGOUT_CANCEL takes it back. While leaving it starts nothing. Older copies ignore the message, and a
--     peer not known to run v13 is not whispered one: hearing it would only make an old copy think it is on.
--   * WHAT THE GAME ALREADY SAYS counts too: "X has gone offline" and a member leaving the directory's channel (one
--     that joins enters the list, with no new read). The not-found line is also read from the event itself: the chat
--     filter runs only when some chat window shows system lines.
--   * GONE: whoever left is not whispered for GONE_SECONDS, or until heard. Hosts hear it with :OnGone(key, fn).
--   * BACKOFF: "No player named" keeps a name out for 10 minutes, then 20, 40... up to BAD_MAX; hearing it resets.
--     What was known before the answer no longer counts as fresh afterwards.
--   * ISLANDS: a client that knew anyone at all never tried a saved name again, and a few peers who only know each
--     other stayed so: tools/chehulsim.lua showed 50 clients in some ten islands, a relayed item reaching 11% of
--     them. Now, below PEX_ENOUGH links, one exchange in PEX_MIX goes to a saved name. RELAY_FANOUT 2 -> 3 (under the
--     same RELAY_BUDGET).
--   * THE EXCHANGE asks peers heard lately; names only passed on below PEX_ENOUGH links, or one time in PEX_MIX to
--     keep the network mixed; with PEX_ENOUGH links it slows to one every PEX_SLOW. A sample carries only names heard
--     within SAMPLE_TTL, and ends in ",|<mesh version>", which older copies drop as a bad name.
--   * THE SAVED LIST is kept per faction and ruleset (an alt's names of another one never answer), without guild
--     mates, STORE_MAX at most; STORE_LOAD are loaded, newest first; a name that does not answer loses a day of its
--     three. One heard within RECENT_TTL (a /reload) is a link again at once.
--   * THE REALM QUEUE goes in order of arrival, and an item not renewed for REALM_TTL is dropped (it waited out a
--     whole dungeon and went anyway). The fan-out draws peers heard within RECENT_TTL first.
--   * the roster's own spelling of a name stops being tried once RAW_TRIES of them found nobody; NF_LIMIT 20 -> 10;
--     :Group uses INSTANCE_CHAT in an instance group; leaving a guild unmarks its members.
--   * a budgeted :Whisper to a name known to be off returns false (stats.wGone). A host's own still always goes;
--     it can ask :Online(name) first. :Peer(name), :Lifecycle(), :QueueSize() are for the backoffice.
--   * Chehul99 (99Portals) joins the family's relayed prefixes.
-- v14 (chehulnet#18): on the first test of Warpool (tag np, Chehul99) two players with no guild nor group in common
-- never got each other's ads. An item went to REALM_FANOUT names drawn from the whole family's directory, where
-- hardly anybody runs a new addon, and a mesh older than v13 drops its prefix instead of passing it on. Now:
--   * A ROOM PER ADDON, for the host that asks: :Room(tag, prefix) joins one more hidden, passworded channel (ROOM_PREFIX
--     + tag + faction + ruleset) whose members are exactly who runs that addon. Its list is read seconds after joining
--     and every ROOM_READ, and joins and leaves change it at once. Notices, lock, refusal and ruleset as the directory's.
--   * :Peers(tag) brings the room's members too; :OnRoom(tag, fn) tells who comes and goes; :RoomInfo(tag) its state.
--   * :Realm items of the room's prefix, and their relay, go to its members first, longest unserved first, and leave
--     within ROOM_FLUSH seconds; then to peers that at least pass the prefix on.
--   * GROUP MATES WERE AN ISLAND, for every addon: heard on PARTY they are peers, heard peers were served first and the
--     directory only filled what was missing, so with two of them on, a client whispered nobody else (measured in game:
--     "dir 18, view 2"). Below PEX_ENOUGH links one name of each fan-out comes from the directory, and each exchange
--     also asks PEX_DIR of its members, whose answers are links.
--   * the item whose YELL found the bus dead waits in the queue; it was lost when nobody was known yet.
-- v15 (chehulnet#20): A FAMILY CHANNEL NEVER HOLDS A LOW NUMBER. The game gives a channel joined the lowest free number, and
-- a player's macros write to /1, /2...: Warpool's room was seen as 1, with LookingForGroup as 2 (2026-12-31), and a
-- family channel at 2 out in the wild takes Trade's number in the next city. Now every family channel in the list, whoever
-- joined it, is moved to SLOT_FROM or above with the swap Blizzard's own channel settings use, which takes empty numbers:
-- right after joining, on every notice of a channel joined, on entering the world and on each tick. The player's
-- channels keep their numbers. Where the game refuses an empty number, a family channel goes past the player's
-- last one, and where not even that works, or it would be the only one, the client stays out of it.
-- Also, a room in the player's list was seen as not joined (Warpool's footer, same day): one listed as disabled was
-- tried once and never again, and a YELL answered with nothing counted as alive, which keeps rooms closed. Now a
-- disabled one is read all the same (names in its list say we are in) and tried again every ROOM_RETRY, no answer is
-- no verdict, a live YELL only keeps new rooms from being joined, and :RoomInfo(tag).why says why a room is not in.

local VERSION = 15
if _G.ChehulMesh and (_G.ChehulMesh.version or 0) >= VERSION then
    return
end

local M = _G.ChehulMesh or {}
_G.ChehulMesh = M

-- Cleanly take over from an older (v1/v2) instance: silence its CHAT_MSG_ADDON receive
-- frame so we don't double-dispatch during a mixed-version transition. Its old
-- WorldFrame click-flush hooks become harmless no-ops (we never fill its channel queue).
if M.frame and M.frame.UnregisterAllEvents then
    pcall(M.frame.UnregisterAllEvents, M.frame)
end

M.version    = VERSION
M.PREFIX_ROOT = "Chehul"
M.CHANNEL    = "ChehulMesh" -- kept for compatibility; the channel is no longer used to send
M.handlers   = M.handlers or {} -- [prefix] = handler(payload, sender, dist); KEPT across an
                                -- upgrade so a still-old sibling's registrations survive (they
                                -- get re-registered with AceComm below).
-- [prefix] = true once an AceComm receive callback is installed. v3-SPECIFIC field name
-- ON PURPOSE: the old v1/v2 used `_registered` for a DIFFERENT meaning (game addon-prefix
-- registration), so reusing it would make Ensure() early-return and leave the mesh
-- receive-DEAD after a v2->v3 upgrade. Do NOT rename this back to `_registered`.
M._commReg = M._commReg or {}
M._realmQueue = M._realmQueue or {} -- [prefix\tkey] = { prefix, payload } pending YELL flush
-- Recompute the queue size (a carried-over instance may already hold items) and clear any
-- in-flight drain flag from a superseded version.
M._realmQueueCount = 0
for _ in pairs(M._realmQueue) do M._realmQueueCount = M._realmQueueCount + 1 end
M._draining = false
M.stats = M.stats or {}
do
    local s = M.stats
    s.ok = s.ok or 0; s.fail = s.fail or 0; s.recv = s.recv or 0
    s.yell = s.yell or 0; s.realmQueued = s.realmQueued or 0; s.realmSent = s.realmSent or 0
    s.realmDropped = s.realmDropped or 0
    s.refused = s.refused or 0; s.dirSent = s.dirSent or 0
    s.nf = s.nf or 0
    s.rlIn = s.rlIn or 0; s.rlOut = s.rlOut or 0; s.rlFwd = s.rlFwd or 0; s.rlGuild = s.rlGuild or 0; s.rlDup = s.rlDup or 0
    s.wSent = s.wSent or 0; s.wRefused = s.wRefused or 0; s.wGate = s.wGate or 0; s.wThrottle = s.wThrottle or 0
    s.goneIn = s.goneIn or 0; s.byeOut = s.byeOut or 0; s.wGone = s.wGone or 0; s.realmStale = s.realmStale or 0
    s.rlDrop = s.rlDrop or 0; s.pexSkip = s.pexSkip or 0; s.realmWait = s.realmWait or 0
end
M.dead   = M.dead or {}   -- [dist] = "InvalidChatType": a bus the game refused this session (v5)
M.probed = M.probed or {} -- [dist] = true: the game took a raw send on it once, so it lives
M.rooms = M.rooms or {} -- v14: [tag] = { tag, prefix, names = { [name] = last served }, count, channel, at, ... }
M.dir    = M.dir or { names = {}, count = 0 } -- the directory's members (whisper spelling), carried on upgrade

M.YELL_PERCENT    = 34  -- like NWB: only ~1/3 of clients yell each cycle (zone-level anti-spam)
M.REALM_INTERVAL  = 25  -- seconds between YELL-flush cycles
M.YELL_GAP        = 2   -- seconds between individual YELLs within a flush. Public SAY/YELL are
                        -- governed by the strict chat-message rate limit, which ChatThrottleLib
                        -- does NOT pace — so we space them ourselves.
M.YELL_PER_FLUSH  = 4   -- max YELLs emitted per flush cycle; the remainder stays queued (coalesced)
M.REALM_QUEUE_MAX = 40  -- hard cap on distinct queued realm items; new keys past this are dropped
M.REALM_FANOUT    = 2   -- names a realm item goes to, by whisper, once YELL is dead (v12: was 3)
M.DIR_PREFIX      = "ChehulNet" -- the directory channel: this plus the faction's initial (A/H)
-- ponytail: the password ships in every copy, so it keeps chat clients out, not a griefer who reads it.
M.DIR_PASSWORD    = "chehulmesh"
M.ROOM_PREFIX     = "ChehulRoom" -- v14: an addon's channel: this, its tag, the faction's initial and the ruleset
M.SLOT_FROM       = 10  -- v15: the lowest number a family channel may keep in the player's list
M.ROOM_TICK       = 20  -- v14: seconds between checks of each room
M.ROOM_RETRY      = 300 -- v15: seconds before a room listed as disabled is left and joined again
M.ROOM_READ       = 120 -- v14: a room's list is read again after this long...
M.ROOM_READ_BIG   = 600 -- ...or this, with ROOM_BIG members or more: joins and leaves keep it anyway
M.ROOM_BIG        = 50
M.ROOM_FANOUT     = 3   -- v14: members a realm item of the room's prefix goes to
M.ROOM_FLUSH      = 2   -- v14: seconds a realm item of a room waits, with somebody in it
M.DIR_REFRESH     = 120 -- seconds between directory checks (join state, stale whispers); v9 reads the list rarely
M.DIR_READ        = 600 -- v9: a list read after this long (plus the client's jitter), while links are few
M.DIR_JITTER      = 180 -- v9: up to this many seconds added to DIR_READ, fixed per client so reads spread out
M.DIR_ENOUGH      = 6   -- v9: with this many confirmed links the list is not read at all
M.DIR_FRESH       = 960 -- v9: members of a list older than this are not whispered (longer than a read's cycle:
                        -- DIR_READ + DIR_JITTER + one DIR_REFRESH tick, so a client that reads is never left without)
M.DIR_FIRST_TRIES = 3   -- v9: list reads asked before the first one arrives, then at the DIR_READ pace
M.DIR_MAX_NUM     = 5   -- v9: …2..…5 after a WRONG_PASSWORD or BANNED
M.NF_WINDOW       = 600 -- v9: the brake's window, in seconds
M.NF_LIMIT        = 10  -- v9 (v13: was 20): "No player named" in the window that put the brake on
M.TRIED_SECONDS   = 60  -- seconds a "No player named" line for a name the mesh whispered stays hidden (v12: from
                        -- each part AceComm actually sends)
M.BAD_SECONDS     = 600 -- seconds a name that answered "No player named" is not whispered; doubles each time (v13)
M.BAD_MAX         = 7200 -- v13: ...up to this
M.GONE_SECONDS    = 600 -- v13: seconds a name that said it left is not whispered, unless heard
M.RAW_TRIES       = 3   -- v13: roster spellings that may find nobody before they stop being tried
M.REALM_TTL       = 900 -- v13: a queued realm item not renewed for this long is dropped
M.BYE_PEERS       = 6   -- v13: peers whispered a goodbye at most
M.LEAVE_SECONDS   = 30  -- v13: a logout asked for this long ago and still here was not one
-- v12: [lowercase, hyphen as space, with and without the realm] = { till = clock, name = the spelling whispered }.
-- v6–v11 kept [exact name] = GetTime() in M.dir.tried and their filters read it: emptied, so those hide nothing.
M.dir.tries = M.dir.tries or {}
M.dir.tried = {}
M.dir.bad   = M.dir.bad or {}   -- [whisper target] = time() until which it is not picked
M.dir.misses = M.dir.misses or {} -- v13: [whisper target] = "No player named" answers in a row
M.dir.gone  = M.dir.gone or {}  -- v13: [whisper target] = true: in `bad` because it left, not because it was not found
M.dir.raw   = M.dir.raw or {}   -- [spelling we whisper] = the roster's own spelling, when they differ
M.dir.past  = M.dir.past or {}  -- v9: channel names this session moved away from (their notices stay out of chat)

M.nf     = M.nf or {}     -- v9: time() of each "No player named" for a name the mesh whispered, within NF_WINDOW
M.view   = M.view or {}   -- [name] = { heard, named, guild, asked, stored } (v7): the Chehul clients this one knows
M.stores = M.stores or {} -- functions from :PeerStore, each returning a SavedVariables table of name -> time()
M.pex    = M.pex or { replied = {}, window = 0, answers = 0 }
M.PEX_PREFIX    = "ChehulPeers"
M.PEX_INTERVAL  = 60     -- seconds between this client's exchanges
M.PEX_SAMPLE    = 8      -- names in one exchange
M.PEX_REPLY_GAP = 60     -- one answer per asker per this
M.PEX_BUDGET    = 6      -- answers per minute at most
M.HEARD_TTL     = 900    -- a peer heard within this is fresh
M.NAMED_TTL     = 600    -- a name a peer passed on is fresh this long
M.STORE_TTL     = 259200 -- saved names older than three days are dropped
M.VIEW_MAX      = 300
M.goneFns       = M.goneFns or {} -- v13: [key] = fn(name), from :OnGone
M.RECENT_TTL    = 300    -- v13: heard within this is as good as on
M.SAMPLE_TTL    = 300    -- v13: only names heard within this are passed on
M.PEX_ENOUGH    = 12     -- v13: with this many links the exchange slows down...
M.PEX_DIR       = 2      -- v14: directory members asked at each exchange below PEX_ENOUGH links
M.PEX_SLOW      = 180    -- ...to one every this many seconds
M.PEX_MIX       = 4      -- v13: one exchange in this many looks further: a saved name while links are few, a name
                         -- only passed on when they are enough
M.STORE_LOAD    = 60     -- v13: saved names loaded, newest first
M.STORE_MAX     = 200    -- v13: saved names kept per faction and ruleset
M.STORE_PENALTY = 86400  -- v13: what a saved name that found nobody loses
M.STORE_QUICK   = 5      -- v13: saved names tried one a minute; the next ones every STORE_SLOW
M.STORE_SLOW    = 300

-- v8: the relay.
M.relay     = M.relay or {}
M.relay.seen    = M.relay.seen or {}    -- [origin/id] = { at, guild }: each item taken once
M.relay.seq     = M.relay.seq or 0
M.relay.budget  = M.relay.budget or { window = 0, used = 0 }
M.relay.gbudget = M.relay.gbudget or { window = 0, used = 0 }
M.relay.origins = M.relay.origins or { window = 0, count = {} } -- [origin] = items passed on this minute
M.relay.senders = M.relay.senders or { window = 0, count = {} } -- [whisperer] = items passed on this minute
M.relayable = M.relayable or {}   -- [prefix] = true: a host takes relayed items of it (dist "RELAY")
M.pex.eager = M.pex.eager or { window = 0, used = 0 }
M.RELAY_PREFIX       = "ChehulRelay"
M.RELAY_HOPS         = 3    -- hops an item may still make after the first whisper
M.RELAY_FANOUT       = 3    -- peers each relay passes an item on to (v13: was 2; RELAY_BUDGET still caps it)
M.RELAY_BUDGET       = 6    -- relay parts a minute at most (v12: was 30 whispers of any size)
M.GUILD_RELAY_BUDGET = 6    -- guild relays a minute at most
M.GUILD_RELAY_DELAY  = 3    -- a guild relay waits 0.5..this seconds, and drops when the guild already said it
M.SEEN_TTL           = 900
M.SEEN_MAX           = 400
M.RELAY_MAX          = 2000 -- bytes of relayed payload at most
M.PEX_EAGER          = 3    -- exchanges a minute with peers heard for the first time
M.RELAY_PER_ORIGIN   = 5    -- items of one claimed origin a client passes on a minute
M.RELAY_PER_SENDER   = 10   -- items one whisperer (the real sender, not the claimed origin) gets passed on a minute
-- What the family relays even where no host takes it (the opaque hop): GuildOS craft and recruitment, Lodestar quests
-- and races, PartyLens's board, ChehulNet's trace, Warmth's camps (v10), 99Portals (v13). A host
-- adds its own with :Relayable.
M.FAMILY = { ChehulCraft = true, ChehulRecruit = true, ChehulQuest = true, LSRace = true, PartyLens = true,
    ChehulTrace = true, ChehulCamp = true, Chehul99 = true }
-- Never relayed nor handed over relayed: what these carry rests on who sent it.
M.CONTROL = { ChehulAlert = true, ChehulPing = true, ChehulPeers = true, ChehulProbe = true, ChehulRelay = true }

-- v12: the whisper budget every mesh whisper shares (guildos#393: the Forever server throttles ~30 a minute).
M.WHISPER_BUDGET   = 12  -- parts a minute; a host may lower or raise it (ChehulMesh.WHISPER_BUDGET = n)
M.WHISPER_BURST    = 3   -- parts that may leave back to back after a quiet spell
M.WHISPER_MIN      = 2   -- the halving after a throttle error stops here
M.THROTTLE_PAUSE   = 60  -- seconds every mesh whisper waits after ERR_GENERIC_THROTTLE
M.THROTTLE_RECOVER = 60  -- seconds for each part a minute the budget wins back after a halving
M.PART_BYTES       = 254 -- AceComm: a payload over 255 bytes goes in parts of 254
M.wb = M.wb or {}        -- tokens, at (clock), log { {clock, parts} } of the last 60 s, cut, pausedUntil, stepAt
M.wb.log = M.wb.log or {}
M.wb.cut = M.wb.cut or 0
-- M.whisperGate = function(target, parts, prefix) return false end  -- a host's veto; nil by default

-- ---------------------------------------------------------------------------
-- Peers (v7)
-- ---------------------------------------------------------------------------
local function Secret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

-- "First Surname-Realm" whispers as "First Surname" on WoW: Forever (the Name-Realm form does not arrive there,
-- WoWForeverRace measured). A name with no space is a realm-bound one and keeps its realm.
local function WhisperName(name)
    return name:match("^(%S+ %S+)%-%S+$") or name
end

-- ponytail: on retail a same-named player of another realm passes for me and is not learned; harmless.
local function IsMe(name)
    if not UnitFullName then return false end
    local first, second = UnitFullName("player") -- both values: `a and f()` would keep only the first
    if type(first) ~= "string" or Secret(first) or Secret(second) then return false end
    local short = name:match("^[^%-]+") or name
    return short == first or (type(second) == "string" and short == first .. " " .. second)
end

-- v9: the ruleset, where the game has regional unique names (Forever); nil elsewhere (Anniversary, retail).
local function Ruleset()
    local unique = RegionalUniqueNamesEnabled
    if type(unique) ~= "function" then return nil end
    local ok, on = pcall(unique)
    local rules, active = Enum and Enum.GameRule, C_GameRules and C_GameRules.IsGameRuleActive
    if not ok or on ~= true or type(rules) ~= "table" or type(active) ~= "function" then return nil end
    -- these names are not in the client's generated docs: if any is missing, keep the faction's name rather than
    -- put every ruleset in "PvE" without a word (the DIAG's dirch shows which name a client uses)
    if rules.HardcoreRuleset == nil or rules.RPRuleset == nil or rules.PvPRuleset == nil then return nil end
    local function is(rule)
        local done, yes = pcall(active, rules[rule])
        return done and yes == true
    end
    if is("HardcoreRuleset") then return "HC" end
    local rp, pvp = is("RPRuleset"), is("PvPRuleset")
    return (rp and pvp and "RPPvP") or (rp and "RP") or (pvp and "PvP") or "PvE"
end

-- The faction's channel of v5–v8, and (v9) the one in use: plus the ruleset, plus a number after a lock.
local function FactionName()
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    return M.DIR_PREFIX .. ((type(faction) == "string" and faction ~= "") and faction:sub(1, 1) or "N")
end

-- v13: the saved tables, one per host, each cut to this faction and ruleset: t["@H:PvE"][name] = time(). An older copy
-- drops a key whose value is not a number, so going back to one only loses the list.
local function Stores()
    local out, scope = {}, "@" .. FactionName():sub(-1) .. ":" .. (Ruleset() or (GetRealmName and GetRealmName()) or "")
    for _, fn in ipairs(M.stores) do
        local ok, t = pcall(fn)
        if ok and type(t) == "table" then
            if type(t[scope]) ~= "table" then t[scope] = {} end
            out[#out + 1] = { all = t, mine = t[scope] }
        end
    end
    return out
end

-- A saved name's time changed by fn(at); nil forgets it.
local function Restamp(name, fn)
    for _, st in ipairs(Stores()) do
        local at = st.mine[name]
        if type(at) == "number" then st.mine[name] = fn(at) end
    end
end

local function Usable(name)
    local till = M.dir.bad[name]
    return not till or time() > till
end

-- v9: the brake. "No player named" answers within NF_WINDOW; NF_LIMIT of them and only heard peers are whispered.
local function NotFoundCount()
    local now, kept = time(), {}
    for _, at in ipairs(M.nf) do
        if now - at < M.NF_WINDOW then kept[#kept + 1] = at end
    end
    M.nf = kept
    return #kept
end

local function Tripped()
    return NotFoundCount() >= M.NF_LIMIT
end

local function Heard(v, now)
    return v.heard ~= nil and now - v.heard <= M.HEARD_TTL
end

-- v9: members of a list read within DIR_FRESH may be whispered; an older list only tells who joined.
local function DirFresh()
    return M.dir.at ~= nil and time() - M.dir.at <= M.DIR_FRESH and #M.dir.names > 0
end

local function Fresh(v, name, now)
    if not Usable(name) then return false end
    return (v.heard and now - v.heard <= M.HEARD_TTL) or (v.named and now - v.named <= M.NAMED_TTL) or false
end

-- `how` is "heard" (it sent me something on `dist`) or "named" (a peer passed it on).
local function Learn(name, how, dist)
    if type(name) ~= "string" or Secret(name) or name == "" or #name > 48 or name:find("[,|]") then return end
    name = WhisperName(name)
    if IsMe(name) then return end
    if how == "named" and not Usable(name) then return end -- v13: hearsay does not bring back who left
    local now, v = time(), M.view[name]
    if not v then
        local count, oldest, oldestAt = 0, nil, nil
        for k, p in pairs(M.view) do
            count = count + 1
            local at = math.max(p.heard or 0, p.named or 0, p.stored or 0)
            if not oldestAt or at < oldestAt then oldest, oldestAt = k, at end
        end
        if count >= M.VIEW_MAX and oldest then M.view[oldest] = nil end
        v = {}
        M.view[name] = v
    end
    if how == "named" then
        v.named = now
        return
    end
    local new = not v.heard or now - v.heard > M.HEARD_TTL
    v.heard = now
    M.dir.bad[name], M.dir.misses[name], M.dir.gone[name] = nil, nil, nil -- it is online: what it was no longer counts
    if dist == "GUILD" then v.guild = true end
    if new and not v.guild and M._eagerPex then M._eagerPex(name) end
    if not v.guild and now - (v.saved or 0) >= 60 then -- the guild is heard on GUILD at login: no need to save it
        v.saved = now
        for _, st in ipairs(Stores()) do st.mine[name] = now end
    end
end

-- v13: `name` is off: nothing known about it counts as fresh, it leaves the directory's list, and the hosts hear it.
local function Forget(name)
    local v = M.view[name]
    if v then v.heard, v.named, v.told = nil, nil, nil end
    local kept = {}
    for _, n in ipairs(M.dir.names) do
        if n ~= name then kept[#kept + 1] = n end
    end
    M.dir.names, M.dir.count = kept, #kept
    for _, fn in pairs(M.goneFns) do pcall(fn, name) end
end

-- v13: it said so itself, or the game did. Not a miss: it counts neither in the brake nor in the backoff.
local function Gone(name)
    if type(name) ~= "string" or Secret(name) or name == "" then return end
    name = WhisperName(name)
    if IsMe(name) then return end
    local now = time()
    if not M.dir.gone[name] then M.stats.goneIn = M.stats.goneIn + 1 end
    M.dir.bad[name] = math.max(M.dir.bad[name] or 0, now + M.GONE_SECONDS)
    M.dir.gone[name] = true
    Restamp(name, function(at) return math.min(at, now - M.RECENT_TTL - 1) end) -- a lead for later, not a link
    Forget(name)
end

-- v13: fn(name) when a client leaves (said so, or found off). One per key, so a newer copy replaces an older one's.
function M:OnGone(key, fn)
    if key ~= nil and (fn == nil or type(fn) == "function") then M.goneFns[key] = fn end
end

-- v13: true for one heard within RECENT_TTL, false for one that left or was not found, nil when nobody knows.
function M:Online(name)
    if type(name) ~= "string" or Secret(name) then return nil end
    name = WhisperName(name)
    if not Usable(name) then return false end
    local v = M.view[name]
    if v and v.heard and time() - v.heard <= M.RECENT_TTL then return true end
    return nil
end

-- "heard", "named" (passed on), "saved" (from an earlier session), "gone" (left), "missing" (no such player on), "old".
local function State(name, v, now)
    if not Usable(name) then return M.dir.gone[name] and "gone" or "missing" end
    if not v then return nil end
    if Heard(v, now) then return "heard" end
    if v.named and now - v.named <= M.NAMED_TTL then return "named" end
    return v.stored and not v.asked and "saved" or "old"
end

-- v13: what is known of a name, a copy: { state, heard, named, asked, stored, guild, tags, mv, misses, till }, or nil.
function M:Peer(name)
    if type(name) ~= "string" or Secret(name) then return nil end
    name = WhisperName(name)
    local v = M.view[name]
    local state = State(name, v, time())
    if not state then return nil end
    v = v or {}
    return { state = state, heard = v.heard, named = v.named, asked = v.asked, stored = v.stored, guild = v.guild,
        tags = v.tags, mv = v.mv, misses = M.dir.misses[name] or 0, till = not Usable(name) and M.dir.bad[name] or nil }
end

-- v13: how many names are in each state.
function M:Lifecycle()
    local out, now = { heard = 0, named = 0, saved = 0, gone = 0, missing = 0, old = 0 }, time()
    for name, v in pairs(M.view) do
        local state = State(name, v, now)
        out[state] = out[state] + 1
    end
    for name in pairs(M.dir.bad) do
        if not M.view[name] and not Usable(name) then
            local state = State(name, nil, now)
            out[state] = out[state] + 1
        end
    end
    return out
end

-- v14: the room whose items go under `prefix`, and whether `name` is in it.
local function RoomOf(prefix)
    for _, room in pairs(M.rooms) do
        if prefix and room.prefix == prefix then return room end
    end
end

-- v14: the members of a room that may be whispered: on as far as anybody knows, and outside my guild (it has GUILD).
local function RoomNames(room)
    local out = {}
    for name in pairs(room.names) do
        if Usable(name) and not (M.view[name] and M.view[name].guild) then out[#out + 1] = name end
    end
    return out
end

-- v14: who sent me an item of a room's prefix runs its addon, whether or not the room works.
local function TagByPrefix(name, prefix)
    local room = RoomOf(prefix)
    local v = room and type(name) == "string" and not Secret(name) and M.view[WhisperName(name)]
    if not v then return end
    v.tags = v.tags or {}
    v.tags[room.tag] = true
end

-- The fresh peers outside my guild: who a realm item may go to. With `tag`, only those whose HELLO named it (v8) and
-- the members of its room (v14).
function M:Peers(tag)
    local now, out = time(), {}
    for name, v in pairs(M.view) do
        if not v.guild and Fresh(v, name, now) and (not tag or (v.tags and v.tags[tag])) then out[#out + 1] = name end
    end
    local room = tag and M.rooms[tag]
    if room then
        local have = {}
        for _, name in ipairs(out) do have[name] = true end
        for _, name in ipairs(RoomNames(room)) do
            if not have[name] then out[#out + 1] = name end
        end
    end
    return out
end

-- v8: heard (confirmed) fresh peers outside the guild, and the fresh peers known to take the relay.
function M:NotFoundCount() return NotFoundCount() end
function M:Tripped() return Tripped() end

function M:LinkCount()
    local now, n = time(), 0
    for name, v in pairs(M.view) do
        if not v.guild and v.heard and now - v.heard <= M.HEARD_TTL and Usable(name) then n = n + 1 end
    end
    return n
end

function M:V8Count()
    local now, n = time(), 0
    for name, v in pairs(M.view) do
        if v.v8 and Fresh(v, name, now) then n = n + 1 end
    end
    return n
end

-- v8: a name a host knows runs Chehul (the author of something it got), taken as named.
function M:Seed(name)
    Learn(name, "named")
end

-- v8: what a peer's HELLO said: its addon tags (a set or "a+b") and its mesh version.
function M:Tag(name, tags, version)
    if type(name) ~= "string" or Secret(name) then return end
    local v = M.view[WhisperName(name)]
    if not v then return end
    if type(tags) == "string" and not Secret(tags) then
        local set = {}
        for t in tags:gmatch("[^+]+") do set[t] = true end
        tags = set
    end
    if type(tags) == "table" then v.tags = tags end
    version = tonumber(version)
    if version then
        v.mv = version
        if version >= 8 then v.v8 = true end
    end
end

-- v8: a host takes relayed items of `prefix` (handed over as dist "RELAY", the origin as a claimed sender).
function M:Relayable(prefix)
    if type(prefix) == "string" and prefix ~= "" and not M.CONTROL[prefix] then M.relayable[prefix] = true end
end

function M:PeerCount()
    local now, n = time(), 0
    for name, v in pairs(M.view) do
        if Fresh(v, name, now) then n = n + 1 end
    end
    return n
end

-- fn() returns a SavedVariables table the mesh keeps name -> time() in, resolved when used (after the SV load).
function M:PeerStore(fn)
    if type(fn) == "function" then M.stores[#M.stores + 1] = fn end
end

-- ---------------------------------------------------------------------------
-- AceComm transport
-- ---------------------------------------------------------------------------
local AceComm = LibStub and LibStub("AceComm-3.0", true)
local COMM = M._comm or {}
M._comm = COMM

local function OnReceive(prefix, message, dist, sender)
    M.stats.recv = M.stats.recv + 1
    Learn(sender, "heard", dist)
    TagByPrefix(sender, prefix)
    local h = M.handlers[prefix]
    if h then pcall(h, message, sender, dist) end
end
M._onReceive = OnReceive

-- Through the shared table, so a newer copy's OnReceive takes over routes an older one registered.
local function Route(prefix, message, distribution, sender)
    return M._onReceive(prefix, message, distribution, sender)
end

-- Ensure a prefix is registered with AceComm (server delivery + a receive route). Safe
-- to call for send-only prefixes: OnReceive just no-ops when no handler is registered.
local function Ensure(prefix)
    if not AceComm or M._commReg[prefix] then return end
    M._commReg[prefix] = true
    pcall(AceComm.RegisterComm, COMM, prefix, Route)
end

-- v7: an older copy's routes call its own OnReceive. Registering again on the same object replaces them.
if AceComm then
    for prefix in pairs(M._commReg) do
        pcall(AceComm.RegisterComm, COMM, prefix, Route)
    end
end

local RESULT = Enum and Enum.SendAddonMessageResult
local INVALID = RESULT and RESULT.InvalidChatType
local PROBE = { SAY = true, YELL = true }
local StartDirectory -- defined with the directory below

local function Send(prefix, payload, dist, target, onPart)
    if M.dead[dist] then M.stats.refused = M.stats.refused + 1; return false end
    if not AceComm then M.stats.fail = M.stats.fail + 1; return false end
    Ensure(prefix)
    -- The first SAY/YELL of a session goes raw, to read the game's answer. For a payload of 255 bytes or less
    -- that does not start with a control character, an AceComm single part is these very bytes.
    if PROBE[dist] and not M.probed[dist] and INVALID and C_ChatInfo and C_ChatInfo.SendAddonMessage
        and #payload <= 255 and not payload:find("^[\001-\009]") then
        local done, r = pcall(C_ChatInfo.SendAddonMessage, prefix, payload, dist, target)
        if done and r == INVALID then
            M.dead[dist] = "InvalidChatType"
            M.stats.refused = M.stats.refused + 1
            if dist == "YELL" and StartDirectory then StartDirectory() end
            return false
        end
        if done and (r == nil or r == true or r == 0) then
            if r ~= nil then M.probed[dist] = true end -- v15: it went, but no answer is no verdict
            M.stats.ok = M.stats.ok + 1
            return true
        end
        -- a throttle, a lockdown, anything else is no verdict: AceComm queues it as before
    end
    local ok = pcall(AceComm.SendCommMessage, COMM, prefix, payload, dist, target, "NORMAL", onPart)
    if ok then M.stats.ok = M.stats.ok + 1 else M.stats.fail = M.stats.fail + 1 end
    return ok
end
M.SendAddon = Send -- back-compat alias

-- ---------------------------------------------------------------------------
-- v12: "No player named" for names the mesh whispered, whatever spelling the server answers with
-- ---------------------------------------------------------------------------
local function Clock()
    return (GetTime and GetTime()) or time()
end

-- The keys a name is known by: lowercase with hyphens as spaces ("First-Surname" and "First Surname" alike), and the
-- same without a trailing "-Realm" when it has one.
local function NameKeys(name)
    local full = (name:lower():gsub("%-", " "))
    local bare = name:match("^(.-)%-[^%-]+$")
    if bare and bare ~= "" then return full, (bare:lower():gsub("%-", " ")) end
    return full, nil
end

local function InstallNotFound()
    if M.dir.nfRoute then return end
    local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
    if not add then return end
    M.dir.nfRoute = true
    -- through the shared table, so a newer copy's matching takes over this filter
    pcall(add, "CHAT_MSG_SYSTEM", function(...) return M._hideNotFound(...) end)
end

-- A name whispered (or about to be): its not-found line, within TRIED_SECONDS, is the mesh's.
local function MarkTried(name)
    if type(name) ~= "string" or Secret(name) or name == "" then return end
    InstallNotFound()
    local e = { till = Clock() + M.TRIED_SECONDS, name = name }
    local full, bare = NameKeys(name)
    M.dir.tries[full] = e
    if bare then M.dir.tries[bare] = e end
end

-- The entry for the name of a not-found line, while it lasts.
local function TriedEntry(name)
    local full, bare = NameKeys(name)
    local e = M.dir.tries[full] or (bare and M.dir.tries[bare]) or nil
    if e and Clock() <= e.till then return e end
    return nil
end

function M:MarkTried(name) MarkTried(name) end
function M:Tried(name) return type(name) == "string" and not Secret(name) and TriedEntry(name) ~= nil end

-- ---------------------------------------------------------------------------
-- v12: the whisper budget
-- ---------------------------------------------------------------------------
local function Parts(payload)
    local n = type(payload) == "number" and payload or #payload
    if n <= 255 then return 1 end
    return math.ceil(n / M.PART_BYTES)
end
M.Parts = Parts

-- Parts a minute allowed now: the host's budget less what a throttle error cut, never below WHISPER_MIN.
local function Budget()
    local full = tonumber(M.WHISPER_BUDGET) or 12
    return math.max(math.min(M.WHISPER_MIN, full), full - (M.wb.cut or 0))
end

local function Refill(t)
    local b = M.wb
    if (b.cut or 0) > 0 then
        b.stepAt = b.stepAt or t
        while b.cut > 0 and t - b.stepAt >= M.THROTTLE_RECOVER do
            b.cut, b.stepAt = b.cut - 1, b.stepAt + M.THROTTLE_RECOVER
        end
    end
    local budget = Budget()
    local burst = math.min(M.WHISPER_BURST, budget)
    if not b.tokens then b.tokens, b.at = burst, t end
    local dt = t - (b.at or t)
    if dt > 0 then b.tokens = math.min(burst, b.tokens + dt * budget / 60) end
    b.at = t
    local kept = {}
    for _, e in ipairs(b.log) do
        if t - e[1] < 60 then kept[#kept + 1] = e end
    end
    b.log = kept
end

local function UsedParts()
    local n = 0
    for _, e in ipairs(M.wb.log) do n = n + e[2] end
    return n
end

local function Paused(t)
    local till = M.wb.pausedUntil
    return till ~= nil and t < till
end

-- Whether the budget lets `parts` go now: not paused, a whole token in the bucket (a bigger message goes into debt),
-- and room in the last 60 s.
local function Room(parts, t)
    t = t or Clock()
    if Paused(t) then return false end
    Refill(t)
    if M.wb.tokens < 1 then return false end
    local used = UsedParts()
    return used == 0 or used + parts <= Budget()
end

local function Charge(parts, t)
    local b = M.wb
    b.tokens = (b.tokens or 0) - parts
    b.log[#b.log + 1] = { t, parts }
    M.stats.wSent = M.stats.wSent + parts
end

-- Every whisper of the mesh. `paced`: a host's own (it paces it), so it is charged and never refused nor gated.
-- Returns whether it went, and why not ("budget", "gate", "gone", or nil for a transport failure).
local function Whisper(prefix, payload, target, paced)
    local parts, t = Parts(payload), Clock()
    if paced then
        Refill(t)
    else
        -- v13: known to be off. The roster's own spelling is the one try left after the plain one found nobody.
        local plain = WhisperName(target)
        if not Usable(target) or (not Usable(plain) and M.dir.raw[plain] ~= target) then
            M.stats.wGone = M.stats.wGone + 1
            return false, "gone"
        end
        if not Room(parts, t) then
            M.stats.wRefused = M.stats.wRefused + 1
            return false, "budget"
        end
        local gate = M.whisperGate
        if type(gate) == "function" then
            local ok, yes = pcall(gate, target, parts, prefix)
            if ok and yes == false then
                M.stats.wGate = M.stats.wGate + 1
                return false, "gate"
            end
        end
    end
    Charge(parts, t)
    MarkTried(target)
    local v = M.view[WhisperName(target)]
    if v then v.told = time() end -- v13: it believes I am on from now: who a goodbye goes to
    -- each part AceComm hands the server starts the not-found window again: a backlog may send it late
    return Send(prefix, payload, "WHISPER", target, function() MarkTried(target) end)
end

-- v12: ERR_GENERIC_THROTTLE, from the global string or the message id; secrets are no answer.
local function IsThrottle(id, msg)
    local text = ERR_GENERIC_THROTTLE
    for _, v in ipairs({ msg or false, id or false }) do
        if type(v) == "string" and not Secret(v) and type(text) == "string" and v == text then return true end
    end
    if type(id) == "number" and not Secret(id) then
        if type(LE_GAME_ERR_GENERIC_THROTTLE) == "number" and id == LE_GAME_ERR_GENERIC_THROTTLE then return true end
        if GetGameMessageInfo then
            local ok, name = pcall(GetGameMessageInfo, id)
            if ok and type(name) == "string" and not Secret(name) and name == "ERR_GENERIC_THROTTLE" then return true end
        end
    end
    return false
end

-- The server said too fast: every mesh whisper waits THROTTLE_PAUSE, and the budget halves (once per pause; another
-- error while paused only makes the pause longer). It wins one part a minute back from the pause's end.
local function OnThrottle()
    local b, t = M.wb, Clock()
    M.stats.wThrottle = M.stats.wThrottle + 1
    Refill(t)
    if not Paused(t) then
        local full = tonumber(M.WHISPER_BUDGET) or 12
        b.cut = math.max(0, full - math.max(M.WHISPER_MIN, math.floor(Budget() / 2)))
    end
    b.pausedUntil = t + M.THROTTLE_PAUSE
    b.stepAt = b.pausedUntil
    b.tokens = 0
end
M._onThrottle = OnThrottle

function M:WhisperBudget()
    local t = Clock()
    Refill(t)
    local till = M.wb.pausedUntil
    return {
        budget = Budget(), used = UsedParts(), tokens = M.wb.tokens,
        paused = (till and t < till) and math.ceil(till - t) or 0,
    }
end

-- Re-register (with AceComm) any handlers carried over from an upgraded older instance,
-- so receive keeps working even if the addon that registered them isn't reloaded.
for existing in pairs(M.handlers) do
    Ensure(existing)
end

-- ---------------------------------------------------------------------------
-- Receive registration
-- ---------------------------------------------------------------------------
function M:Register(prefix, handler)
    if type(prefix) ~= "string" or prefix == "" or type(handler) ~= "function" then
        return
    end
    M.handlers[prefix] = handler
    Ensure(prefix)
end

-- ---------------------------------------------------------------------------
-- Buses
-- ---------------------------------------------------------------------------
local function CanYell()
    if M.dead.YELL then return false end                       -- the game refuses it here (v5)
    if IsInInstance and IsInInstance() then return false end -- no yell in dungeons/raids/BGs/arenas
    if UnitIsGhost and UnitIsGhost("player") then return false end
    return true
end
M.CanYell = CanYell

function M:Guild(prefix, payload)
    if IsInGuild and not IsInGuild() then return false end
    return Send(prefix, payload, "GUILD")
end

function M:Group(prefix, payload)
    if IsInGroup and not IsInGroup() then return false end
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then -- v13
        return Send(prefix, payload, "INSTANCE_CHAT")
    end
    return Send(prefix, payload, (IsInRaid and IsInRaid()) and "RAID" or "PARTY")
end

function M:Proximity(prefix, payload)
    return Send(prefix, payload, "SAY")
end

function M:Yell(prefix, payload)
    if not CanYell() then return false end
    return Send(prefix, payload, "YELL")
end

-- v12: its name is marked tried, and its parts are charged to the shared budget, so the mesh's own whispers wait
-- while a host's fill it. A host's whisper is never refused: GuildOS paces its own (WhisperQueue) and counts on what
-- it hands over going, and a copy of a host older than v12 cannot know it might not. `budgeted` (true): a whisper the
-- mesh family sends on its own account (ChehulNet's PONG, DIAGR and HELLO answers), under the budget, the throttle
-- pause and the host's gate like the mesh's own; false when it did not go.
function M:Whisper(prefix, payload, target, budgeted)
    if type(target) ~= "string" or target == "" or type(payload) ~= "string" then return false end
    return (Whisper(prefix, payload, target, not budgeted))
end

-- Realm-wide (zone-wide via YELL): queue coalesced by key; flushed paced + capped.
function M:Realm(prefix, payload, coalesceKey, relay)
    if type(prefix) ~= "string" or type(payload) ~= "string" then return end
    relay = relay and not M.CONTROL[prefix] and #payload <= M.RELAY_MAX or nil
    Ensure(prefix)
    local key = prefix .. "\t" .. (coalesceKey or payload)
    -- Bound the queue. An unbounded queue + a burst flush is exactly what let a chatty
    -- caller (per-node/per-listing WITHOUT a stable coalesceKey — its key falls back to
    -- the payload, so every item is distinct) pile up and spam the chat-rate limit.
    -- Updates to an already-queued key always pass; brand-new keys are dropped when full.
    local queued = M._realmQueue[key]
    if not queued then
        if M._realmQueueCount >= M.REALM_QUEUE_MAX then
            M.stats.realmDropped = M.stats.realmDropped + 1
            return
        end
        M._realmQueueCount = M._realmQueueCount + 1
    end
    -- v13: a renewed item keeps its place in the line (`seq`) and starts its REALM_TTL again (`at`)
    M._realmSeq = (M._realmSeq or 0) + 1
    M._realmQueue[key] = { prefix = prefix, payload = payload, relay = relay, at = time(),
        seq = queued and queued.seq or M._realmSeq }
    M.stats.realmQueued = M.stats.realmQueued + 1
    local room = RoomOf(prefix) -- v14: somebody is waiting for it right there
    if room and next(room.names) and not M._roomFlush and C_Timer and C_Timer.After then
        M._roomFlush = true
        C_Timer.After(M.ROOM_FLUSH, function()
            M._roomFlush = nil
            M.FlushRealm()
        end)
    end
end

-- v13: items waiting to go out on the realm bus.
function M:QueueSize() return M._realmQueueCount end

-- v13: the key of the item queued first; the ones nobody renewed for REALM_TTL are dropped on the way.
local function NextItem()
    local now, first, seq = time(), nil, nil
    for key, item in pairs(M._realmQueue) do
        if now - (item.at or now) > M.REALM_TTL then
            M._realmQueue[key] = nil
            M._realmQueueCount = M._realmQueueCount - 1
            M.stats.realmStale = M.stats.realmStale + 1
        elseif not seq or (item.seq or 0) < seq then
            first, seq = key, item.seq or 0
        end
    end
    return first
end

-- v13: a logout asked for a moment ago; nothing new starts, since an answer would find nobody.
local function Leaving()
    return M.leaving ~= nil and Clock() - M.leaving < M.LEAVE_SECONDS
end
function M:Leaving() return Leaving() end

-- An instance, a chat lockdown or a logout under way (v13) holds whispers back.
local function Quiet()
    if Leaving() then return true end
    if IsInInstance and IsInInstance() then return true end
    local lockdown = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
    return (lockdown and lockdown()) and true or false
end

-- Whether whispers can carry a realm item now: YELL is dead, somebody is listed in the directory or a fresh peer
-- is known outside the guild (v7), and nothing holds whispers back.
local function CanWhisperWide()
    if not M.dead.YELL or Quiet() then return false end
    local now, braked = time(), Tripped()
    for _, name in ipairs(M:Peers()) do
        if not braked or Heard(M.view[name], now) then return true end
    end
    for _, room in pairs(M.rooms) do
        if #RoomNames(room) > 0 then return true end -- v14: the server's own list of who is on
    end
    return not braked and DirFresh()
end

-- v14: the members of a list read lately that are no link yet: not heard, not guild, on as far as anybody knows.
local function DirStrangers()
    local out, now = {}, time()
    if Tripped() or not DirFresh() then return out end
    for _, name in ipairs(M.dir.names) do
        local v = M.view[name]
        if Usable(name) and not (v and (v.guild or Heard(v, now))) then out[#out + 1] = name end
    end
    return out
end

-- `k` distinct names at random among directory members and fresh peers outside the guild: heard peers and the
-- directory first (v8), names only passed on fill what is missing. `want(name)` narrows the choice.
-- v9: the directory only fills, from a list read within DIR_FRESH; with the brake on, heard peers only.
-- v14: `prefix`: the members of its room first, the longest unserved of them, then peers known to run its addon or to
-- pass it on. For any other item a room's members are names like the directory's.
local function Pick(k, want, except, prefix)
    local now, seen, recent, sure, named, out = time(), {}, {}, {}, {}, {}
    local room, able = RoomOf(prefix), {}
    local braked = Tripped()
    if except then for _, n in ipairs(except) do seen[n] = true end end
    local function add(name, list)
        if not seen[name] and (not want or want(name)) then seen[name], list[#list + 1] = true, name end
    end
    if room then
        local list = RoomNames(room)
        for i = #list, 2, -1 do -- shuffled, so names served at the same time are drawn evenly
            local j = math.random(1, i)
            list[i], list[j] = list[j], list[i]
        end
        while #out < k do
            local best
            for _, name in ipairs(list) do
                if not seen[name] and (not best or room.names[name] < room.names[best]) then best = name end
            end
            if not best then break end
            seen[best], out[#out + 1] = true, best
            room.names[best] = now
        end
    end
    for _, name in ipairs(M:Peers()) do
        local v = M.view[name]
        if room and ((v.tags and v.tags[room.tag]) or (v.mv or 0) >= 14) and (Heard(v, now) or not braked) then
            add(name, able)
        elseif v.heard and now - v.heard <= M.RECENT_TTL then add(name, recent) -- v13: the likeliest to still be on
        elseif Heard(v, now) then add(name, sure) elseif not braked then add(name, named) end
    end
    if not braked and DirFresh() then
        for _, name in ipairs(M.dir.names) do
            if not (M.view[name] and M.view[name].guild) then add(name, named) end -- the guild gets it on GUILD
        end
    end
    -- v14: a few peers, a whole group of friends say, must not keep everything to themselves
    if not want and k > 1 and #out < k and M:LinkCount() < M.PEX_ENOUGH then
        local far, spot = DirStrangers(), {}
        for i, name in ipairs(named) do spot[name] = i end -- the directory is in `named` already
        for i = #far, 1, -1 do
            if not spot[far[i]] then table.remove(far, i) end
        end
        if #far > 0 then
            out[#out + 1] = table.remove(named, spot[far[math.random(1, #far)]])
        end
    end
    for _, other in pairs(M.rooms) do
        if other ~= room then
            for _, name in ipairs(RoomNames(other)) do add(name, named) end
        end
    end
    for _, pool in ipairs({ able, recent, sure, named }) do
        while #pool > 0 and #out < k do
            out[#out + 1] = table.remove(pool, math.random(1, #pool))
        end
    end
    return out
end

-- A whisper to a name that may have logged off: its "No player named" line, if one comes, is hidden and acted on.
-- v12: every mesh whisper does so now, under the budget (Whisper above).
local function WhisperTried(prefix, payload, name)
    return Whisper(prefix, payload, name)
end

-- ---------------------------------------------------------------------------
-- Relay (v8)
-- ---------------------------------------------------------------------------
-- My name as whispers spell it: "First Surname" on WoW: Forever, the plain name elsewhere.
local function MyName()
    if not UnitFullName then return nil end
    local first, second = UnitFullName("player")
    if type(first) ~= "string" or Secret(first) or Secret(second) then return nil end
    local surname = C_PlayerInfo and C_PlayerInfo.ShouldDisplaySurname and C_PlayerInfo.ShouldDisplaySurname()
    if surname and type(second) == "string" and second ~= "" then return first .. " " .. second end
    return first
end

-- `cost` (v12: parts for the relay; 1 by default) out of `limit` a minute. A cost bigger than the limit goes only
-- into an empty minute.
local function Spend(b, limit, cost)
    cost = cost or 1
    local now = time()
    if now - b.window >= 60 then b.window, b.used = now, 0 end
    if b.used >= limit or (b.used > 0 and b.used + cost > limit) then return false end
    b.used = b.used + cost
    return true
end

local function Envelope(id, hops, origin, prefix, payload)
    return table.concat({ "RL1", id, tostring(hops), origin, prefix, payload }, "|")
end

-- Remember an item; drop the oldest past SEEN_MAX and anything past SEEN_TTL.
local function See(key, guild)
    local seen, now = M.relay.seen, time()
    local e = seen[key]
    if e then
        if guild then e.guild = true end
        return false
    end
    local n, oldest, oldestAt = 0, nil, nil
    for k, v in pairs(seen) do
        if now - v.at > M.SEEN_TTL then
            seen[k] = nil
        else
            n = n + 1
            if not oldestAt or v.at < oldestAt then oldest, oldestAt = k, v.at end
        end
    end
    if n >= M.SEEN_MAX and oldest then seen[oldest] = nil end
    seen[key] = { at = now, guild = guild or nil }
    return true
end

local function IsV8(name)
    local v = M.view[name]
    return v and v.v8 or false
end

-- A new realm item of mine to be relayed: its envelope (or nil when I cannot say who I am).
local function NewEnvelope(item)
    local me = MyName()
    if not me or me:find("[,|]") then return nil end
    M.relay.seq = (M.relay.seq + 1) % 65536
    -- the random part keeps a forger from guessing my next id and taking its place in everyone's seen list
    local id = string.format("%x%04x%04x", time(), M.relay.seq, math.random(0, 0xffff))
    See(me .. "/" .. id)
    return Envelope(id, M.RELAY_HOPS, me, item.prefix, item.payload)
end

-- A claimed origin may fill RELAY_PER_ORIGIN of the passes a minute, and the real whisperer RELAY_PER_SENDER: an
-- origin is only claimed, so a spammer changing it on every item is still capped by who it is.
local function Used(o, who)
    local now = time()
    if now - o.window >= 60 then o.window, o.count = now, {} end
    return o.count[who] or 0
end

local function OriginRoom(origin, via)
    local s, o = M.relay.senders, M.relay.origins
    if Used(s, via) >= M.RELAY_PER_SENDER or Used(o, origin) >= M.RELAY_PER_ORIGIN then return false end
    s.count[via], o.count[origin] = Used(s, via) + 1, Used(o, origin) + 1 -- both counted only when both have room
    return true
end

local function SaidInGuild(key)
    local e = M.relay.seen[key]
    return e and e.guild
end

local function OnRelay(payload, sender, dist)
    if type(payload) ~= "string" or Secret(payload) or type(sender) ~= "string" or Secret(sender) then return end
    -- Where YELL lives (Anniversary) nothing is relayed. Before the session's first YELL tells which game this is,
    -- an envelope is handed to the host (on Forever that probe may be minutes away) but passed on nowhere.
    if M.probed.YELL then return end
    local id, hops, origin, prefix, inner = payload:match("^RL1|(%x+)|(%d)|([^|]+)|([%w_]+)|(.*)$")
    hops = tonumber(hops)
    if not id or #id > 16 or hops > M.RELAY_HOPS or #prefix > 16 or #inner > M.RELAY_MAX or M.CONTROL[prefix] then
        return
    end
    if origin:find(",", 1, true) or #origin > 48 then return end
    local via = WhisperName(sender)
    if IsMe(via) then return end -- my own guild relay, echoed back by the game
    if M.view[via] then M.view[via].v8 = true end
    origin = WhisperName(origin)
    if IsMe(origin) then return end
    local key = origin .. "/" .. id
    local fromGuild = dist == "GUILD"
    if not See(key, fromGuild) then
        M.stats.rlDup = M.stats.rlDup + 1
        return
    end
    M.stats.rlIn = M.stats.rlIn + 1
    Learn(origin, "named")
    TagByPrefix(origin, prefix)
    local h = M.relayable[prefix] and M.handlers[prefix]
    if h then pcall(h, inner, origin, "RELAY", via, hops) end
    if dist ~= "WHISPER" or not M.dead.YELL or Quiet() then return end
    if not (M.FAMILY[prefix] or M.relayable[prefix]) or not OriginRoom(origin, via) then return end
    -- Into my guild, once, unless a guild mate says it first. An item from a guild mate: the guild has it already.
    local fromMate = M.view[origin] and M.view[origin].guild
    if not fromMate and IsInGuild and IsInGuild() and C_Timer and C_Timer.After then
        C_Timer.After(0.5 + math.random() * (M.GUILD_RELAY_DELAY - 0.5), function()
            if SaidInGuild(key) or Quiet() or not Spend(M.relay.gbudget, M.GUILD_RELAY_BUDGET) then return end
            local e = M.relay.seen[key] -- it may have left the list meanwhile (SEEN_MAX)
            if e then e.guild = true end
            if Send(M.RELAY_PREFIX, Envelope(id, 0, origin, prefix, inner), "GUILD") then
                M.stats.rlGuild = M.stats.rlGuild + 1
            end
        end)
    end
    if hops < 1 then return end
    -- v12: a relay the budgets cannot pay for now is dropped, not queued: the item already reached me and my guild
    local envelope = Envelope(id, hops - 1, origin, prefix, inner)
    local parts = Parts(envelope)
    for _, name in ipairs(Pick(M.RELAY_FANOUT, IsV8, { via, origin }, prefix)) do
        if not Spend(M.relay.budget, M.RELAY_BUDGET, parts) then
            M.stats.rlDrop = M.stats.rlDrop + 1
        else
            local ok, why = WhisperTried(M.RELAY_PREFIX, envelope, name)
            if ok then
                M.stats.rlFwd = M.stats.rlFwd + 1
            elseif why then
                M.relay.budget.used = math.max(0, M.relay.budget.used - parts) -- nothing went: nothing paid
                M.stats.rlDrop = M.stats.rlDrop + 1
            end
        end
    end
end

-- Emit ONE queued realm item as YELL, then reschedule the next after YELL_GAP — one at a
-- time, capped at YELL_PER_FLUSH per cycle. Dumping the whole queue in a single frame (the
-- old behavior) let ChatThrottleLib release small yells faster than the public chat pipe
-- accepts, tripping ERR_CHAT_THROTTLED. Pacing keeps us under it.

local function EmitNextYell(sent)
    if sent >= M.YELL_PER_FLUSH or not (CanYell() or CanWhisperWide()) then
        M._draining = false
        return
    end
    local key = NextItem()
    if not key then
        M._draining = false
        return
    end
    local item = M._realmQueue[key]
    -- v12: where it would go by whisper, an item the budget cannot pay one whisper of waits in the queue (a newer
    -- one of its key still replaces it) and the flush stops until the next cycle
    local function wait()
        if not M._realmQueue[key] then
            M._realmQueue[key] = item
            M._realmQueueCount = M._realmQueueCount + 1
        end
        M.stats.realmWait = M.stats.realmWait + 1
        M._draining = false
    end
    if not CanYell() and not Room(Parts(#item.payload + (item.relay and 100 or 0))) then
        M.stats.realmWait = M.stats.realmWait + 1
        M._draining = false
        return
    end
    M._realmQueue[key] = nil
    M._realmQueueCount = M._realmQueueCount - 1
    if CanYell() and Send(item.prefix, item.payload, "YELL") then
        M.stats.yell = M.stats.yell + 1
        M.stats.realmSent = M.stats.realmSent + 1
    elseif CanWhisperWide() then -- the yell just found the bus dead, or it was already
        if not Room(Parts(#item.payload + (item.relay and 100 or 0))) then return wait() end
        local envelope = item.relay and NewEnvelope(item)
        local went, held = 0, false
        local room = RoomOf(item.prefix) -- v14
        for _, name in ipairs(Pick(room and next(room.names) and M.ROOM_FANOUT or M.REALM_FANOUT, nil, nil, item.prefix)) do
            local wrapped = envelope and (IsV8(name) or (room and room.names[name] ~= nil))
            local ok, why = WhisperTried(wrapped and M.RELAY_PREFIX or item.prefix, wrapped and envelope or item.payload, name)
            if ok then
                went = went + 1
                M.stats.dirSent = M.stats.dirSent + 1
                if wrapped then M.stats.rlOut = M.stats.rlOut + 1 end
            elseif why == "budget" then
                held = true
                break -- the rest of the fan-out is not paid for: the next names get it from the relay or the next round
            elseif why == "gate" then
                held = true
            end
        end
        if went == 0 and held then return wait() end
        M.stats.realmSent = M.stats.realmSent + 1
    else
        return wait() -- v14: this very yell found the bus dead, and nobody is known yet
    end
    if next(M._realmQueue) and C_Timer and C_Timer.After then
        C_Timer.After(M.YELL_GAP, function() EmitNextYell(sent + 1) end)
    else
        M._draining = false
    end
end

local function FlushRealm()
    if M._draining then return end
    if not next(M._realmQueue) then return end
    -- Only a subset of clients yell each cycle (zone-level anti-spam). Presence/data
    -- re-queues over cycles, so everything still radiates out zone-wide over time.
    -- The same share carries the directory's whispers: a realm item goes REALM_FANOUT whispers wide per client.
    -- A YELL not yet probed counts as alive: the first flush is what finds it dead.
    -- The share keeps YELL under the public chat limit; a whisper outside an instance has no such limit (v8).
    if not (CanYell() and math.random(1, 100) <= M.YELL_PERCENT) and not CanWhisperWide() then
        return
    end
    M._draining = true
    EmitNextYell(0)
end
M.FlushRealm = FlushRealm

-- ---------------------------------------------------------------------------
-- Directory (v5): the member list of one hidden channel per faction. Nobody talks in it.
-- ---------------------------------------------------------------------------
-- v9: a list dropped (another channel now): the next check reads the new one, as on joining.
local function DropList()
    M.dir.names, M.dir.count, M.dir.index, M.dir.at, M.dir.asks, M.dir.askedAt = {}, 0, nil, nil, nil, nil
end

local function ChannelName()
    local num = M.dir.num or 1
    return FactionName() .. (Ruleset() or "") .. (num > 1 and tostring(num) or "")
end

-- v7: a channel the server refused can stay in the client's list, disabled (GetChannelList: id, name, disabled...).
local function Disabled(name)
    if not GetChannelList then return false end
    local list = { pcall(GetChannelList) }
    if not list[1] then return false end
    for i = 2, #list - 2, 3 do
        if not Secret(list[i + 1]) and list[i + 1] == name then return list[i + 2] == true end
    end
    return false
end

-- v15: the numbers of the player's list: [number] = true, the family's as { id, name }, the player's last one.
local function Slots()
    local taken, ours, last = {}, {}, 0
    local list = GetChannelList and { pcall(GetChannelList) } or { false }
    if not list[1] then return taken, ours, last end
    for i = 2, #list - 2, 3 do
        local id, name = tonumber(list[i]), list[i + 1]
        if id then
            taken[id] = true
            local low = type(name) == "string" and not Secret(name) and name:lower() or ""
            if low:sub(1, #M.DIR_PREFIX) == M.DIR_PREFIX:lower() or low:sub(1, #M.ROOM_PREFIX) == M.ROOM_PREFIX:lower() then
                ours[#ours + 1] = { id = id, name = name }
            elseif id > last then
                last = id
            end
        end
    end
    return taken, ours, last
end

local function Swap(a, b)
    local swap = C_ChatInfo and C_ChatInfo.SwapChatChannelsByChannelIndex
    return swap ~= nil and pcall(swap, a, b)
end

-- The number a family channel goes to: the first free one from SLOT_FROM up, else the last free one past `id`.
local function FreeSlot(taken, id)
    local max = (Constants and Constants.ChatFrameConstants and Constants.ChatFrameConstants.MaxChatChannels) or 10
    for n = M.SLOT_FROM, max do if not taken[n] then return n end end
    for n = math.min(M.SLOT_FROM, max + 1) - 1, id + 1, -1 do if not taken[n] then return n end end
end

-- M.slot: tries that moved nothing. empty: into a free number; past: over a channel of the player's.
M.slot = { empty = 0, past = 0 }
local SLOT_TRIES = 3
local ParkSoon
local function Park()
    local _, ours = Slots()
    local low = false
    for _, c in ipairs(ours) do
        local known, now = pcall(GetChannelName, c.name) -- the ones before it may have moved it
        if known and tonumber(now) and tonumber(now) > 0 then c.id = tonumber(now) end
        if c.id < M.SLOT_FROM then
            low = true
            local taken, _, last = Slots()
            local target = M.slot.empty < SLOT_TRIES and FreeSlot(taken, c.id) or nil
            local kind = target and "empty" or "past"
            if target then
                Swap(c.id, target)
            elseif c.id < last and M.slot.past < SLOT_TRIES then
                for n = c.id, last - 1 do Swap(n, n + 1) end -- the player's keep their order
            elseif c.id < last or last == 0 then
                if LeaveChannelByName then pcall(LeaveChannelByName, c.name) end
                kind = nil
            else
                kind = nil -- after all of the player's: as good as it gets
            end
            if kind then
                local ok, id = pcall(GetChannelName, c.name)
                if ok and tonumber(id) == c.id then
                    M.slot[kind] = M.slot[kind] + 1
                    ParkSoon(1)
                else
                    M.slot[kind] = 0
                    M.stats.parked = (M.stats.parked or 0) + 1
                end
            end
        end
    end
    if ours[1] and not low then M.slot.empty = 0 end -- the moves do work, however late they show
end

ParkSoon = function(seconds)
    if M.slot.soon or not (C_Timer and C_Timer.After) then return end
    M.slot.soon = true
    C_Timer.After(seconds, function()
        M.slot.soon = nil
        Park()
    end)
end

-- Joining would leave a family channel below the player's own for good.
local function NoSlot()
    if M.slot.empty < SLOT_TRIES then return false end
    local taken, _, last = Slots()
    if last == 0 then return true end
    if M.slot.past < SLOT_TRIES then return false end
    for n = 1, last do if not taken[n] then return true end end
    return false
end

local function JoinHidden(name)
    if NoSlot() then return end
    pcall(JoinTemporaryChannel, name, M.DIR_PASSWORD)
    Park() -- where the client numbers it at once
    ParkSoon(1)
end

local function JoinDirectory()
    if not M.dir.on or M.dir.refused or not JoinTemporaryChannel or (IsInInstance and IsInInstance()) then return end
    -- v9: the name may come out otherwise once the game knows the rules (a ruleset read before it did): the old
    -- channel is left and its list dropped, at most twice a session
    local want, justLeft = ChannelName(), nil
    if not M.dir.channel then
        M.dir.channel = want
    elseif M.dir.channel ~= want and (M.dir.renames or 0) < 2 then -- past the limit the channel stays as it is
        local old = M.dir.channel
        M.dir.renames, M.dir.past[old] = (M.dir.renames or 0) + 1, true
        justLeft = old -- left here: not again below in the same frame (a leave takes a moment to show)
        local inOld, oldId = pcall(GetChannelName, old)
        if inOld and tonumber(oldId) and tonumber(oldId) > 0 and LeaveChannelByName then pcall(LeaveChannelByName, old) end
        DropList()
        M.dir.retried, M.dir.rejoinAt, M.dir.channel = nil, nil, want
    end
    -- v9: the faction-wide channel of v5–v8 spans every ruleset; the game may put this client back in it at any
    -- point of the login, so it is looked for on every check and left once it shows up
    local legacy = FactionName()
    if M.dir.channel ~= legacy and not M.dir.legacyLeft and justLeft ~= legacy then
        M.dir.legacy = legacy
        local inOld, oldId = pcall(GetChannelName, legacy)
        if inOld and tonumber(oldId) and tonumber(oldId) > 0 and LeaveChannelByName then
            M.dir.legacyLeft = true
            pcall(LeaveChannelByName, legacy)
        end
    end
    local ok, id = pcall(GetChannelName, M.dir.channel)
    if ok and tonumber(id) and tonumber(id) > 0 then
        if not Disabled(M.dir.channel) or M.dir.retried then return end
        -- once a session: leave the dead entry and ask again; the server's answer decides
        M.dir.retried, M.dir.rejoinAt = true, time() + 3
        if LeaveChannelByName then pcall(LeaveChannelByName, M.dir.channel) end
        if C_Timer and C_Timer.After then
            C_Timer.After(3, function()
                if not M.dir.refused then JoinHidden(M.dir.channel) end
            end)
        end
        return
    end
    if M.dir.rejoinAt and time() < M.dir.rejoinAt then return end -- the planned try is on its way
    JoinHidden(M.dir.channel)
end

-- v7: the server's refusal of the directory's channel ends it for the session.
local REFUSED = { INVALID_NAME = true, WRONG_PASSWORD = true, BANNED = true }
local LOCKED = { WRONG_PASSWORD = true, BANNED = true } -- v9: someone else holds the channel; the name is fine
local function OnNotice(kind, channel, base)
    local name = M.dir.channel
    if not name or M.dir.refused or Secret(kind) or Secret(channel) or Secret(base) or not REFUSED[kind] then return end
    if base ~= name and not (type(channel) == "string" and channel:find(name, 1, true)) then return end
    DropList()
    local ok, id = pcall(GetChannelName, name)
    if ok and tonumber(id) and tonumber(id) > 0 and LeaveChannelByName then pcall(LeaveChannelByName, name) end
    if LOCKED[kind] and (M.dir.num or 1) < M.DIR_MAX_NUM then
        M.dir.past[name] = true
        M.dir.num = (M.dir.num or 1) + 1
        M.dir.channel, M.dir.retried, M.dir.rejoinAt = ChannelName(), nil, time() + 3
        M.stats.dirMoves = (M.stats.dirMoves or 0) + 1
        if C_Timer and C_Timer.After then C_Timer.After(3, JoinDirectory) end
        return
    end
    M.dir.refused = kind
end

-- The server sends a channel's list only when it is selected, and selecting another one first makes it send it
-- again (Overlord, measured 2026-11-06). Left alone while the player has the Channels window open or fights.
local function Select(channel)
    if not (channel and SetSelectedDisplayChannel and GetNumDisplayChannels and GetChannelDisplayInfo) then return end
    if (ChannelFrame and ChannelFrame.IsShown and ChannelFrame:IsShown()) or (InCombatLockdown and InCombatLockdown()) then return end
    local mine, other
    for i = 1, GetNumDisplayChannels() or 0 do
        local ok, name, header = pcall(GetChannelDisplayInfo, i)
        if ok and not header and type(name) == "string" and not Secret(name) then
            if name == channel then mine = i elseif not other then other = i end
        end
    end
    if not mine then return end
    M.selectAt = Clock()
    if other then pcall(SetSelectedDisplayChannel, other) end
    pcall(SetSelectedDisplayChannel, mine)
    return mine
end
M._select = Select

local function RequestRoster()
    local mine = Select(M.dir.channel)
    if mine then M.dir.index, M.dir.asks, M.dir.askedAt = mine, (M.dir.asks or 0) + 1, time() end -- v9
end

local function OnRoster(displayIndex, count)
    if displayIndex ~= M.dir.index or not (C_ChatInfo and C_ChatInfo.GetChannelRosterInfo) then return end
    -- v7: the index may now hold another channel (ours was left); its members are not the directory
    local shown, name = pcall(GetChannelDisplayInfo, displayIndex)
    if not shown or Secret(name) or name ~= M.dir.channel then return end
    local me = UnitGUID and UnitGUID("player")
    local names = {}
    for i = 1, tonumber(count) or 0 do
        local ok, name, _, _, guid = pcall(C_ChatInfo.GetChannelRosterInfo, displayIndex, i)
        if ok and type(name) == "string" and not Secret(name) and not Secret(guid) and guid ~= me then
            local spelled = WhisperName(name)
            if spelled ~= name then M.dir.raw[spelled] = name end
            local raw = M.dir.raw[spelled]
            if Usable(spelled) then
                names[#names + 1] = spelled
            elseif raw and Usable(raw) and (M.dir.rawMisses or 0) < M.RAW_TRIES then
                -- the plain spelling found nobody: the roster's own one, while it lasts
                names[#names + 1] = raw
            end
        end
    end
    M.dir.names, M.dir.count, M.dir.at = names, #names, time()
end

-- A name the mesh whispered answered "No player named": it is not whispered for BAD_SECONDS, twice as long each time in
-- a row (v13), and leaves the directory's list. A plain "First Surname" the roster gave with a realm gets one try in
-- the roster's spelling, until RAW_TRIES of those found nobody (v13).
local function Unreachable(name)
    if not Usable(name) then return end -- every chat window runs the filter, and a long message gets a line per part
    local miss = (M.dir.misses[name] or 0) + 1
    M.dir.misses[name], M.dir.gone[name] = miss, nil
    M.dir.bad[name] = time() + math.min(M.BAD_MAX, M.BAD_SECONDS * 2 ^ math.min(miss - 1, 10))
    M.nf[#M.nf + 1] = time() -- v9: the brake counts it
    M.stats.nf = M.stats.nf + 1
    Restamp(name, function(at) return at - M.STORE_PENALTY end)
    local listed = false
    for _, n in ipairs(M.dir.names) do listed = listed or n == name end
    Forget(name)
    if WhisperName(name) ~= name then M.dir.rawMisses = (M.dir.rawMisses or 0) + 1 end
    local raw = M.dir.raw[name]
    if listed and raw and raw ~= name and Usable(raw) and (M.dir.rawMisses or 0) < M.RAW_TRIES then
        M.dir.names[#M.dir.names + 1] = raw
        M.dir.count = #M.dir.names
    end
end

-- The name in a system line the client formats from `fmt` ("... %s ..."), or nil.
local patterns = {}
local function NameIn(msg, fmt)
    if type(fmt) ~= "string" or not fmt:find("%s", 1, true) then return nil end
    if not patterns[fmt] then
        local p = fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
        patterns[fmt] = "^" .. p:gsub("%%%%s", "(.+)") .. "$"
    end
    return msg:match(patterns[fmt])
end

-- The client's "No player named X" line, for X the directory whispered a moment ago: nobody's business in a
-- chat window. Anyone else's line passes untouched.
-- v12: any spelling of a name any mesh whisper went to (TriedEntry); the spelling whispered is the one acted on.
local function HideNotFound(_, _, msg)
    if Secret(msg) or type(msg) ~= "string" or not next(M.dir.tries) then return false end
    local name = NameIn(msg, ERR_CHAT_PLAYER_NOT_FOUND_S)
    local e = name and TriedEntry(name)
    if not e then return false end
    Unreachable(e.name)
    return true
end
M._hideNotFound = HideNotFound

-- v13: the same line from the event (no chat window may be showing system lines), and "X has gone offline", which the
-- game says of guild mates and friends.
local function OnSystem(msg)
    if HideNotFound(nil, nil, msg) or Secret(msg) or type(msg) ~= "string" then return end
    local name = NameIn(msg, ERR_FRIEND_OFFLINE_S)
    if name then Gone(name:match("%[(.-)%]") or name) end
end

-- v13: a member came into or left the directory's channel.
local function OnMember(joined, name, channel, base)
    local mine = M.dir.channel
    if not mine or type(name) ~= "string" or Secret(name) or name == "" or Secret(channel) or Secret(base) then return end
    if base ~= mine and not (type(channel) == "string" and channel:match("^%d*%.?%s*(.-)$") == mine) then return end
    if not joined then return Gone(name) end
    name = WhisperName(name)
    if IsMe(name) then return end
    if M.dir.gone[name] then M.dir.gone[name], M.dir.bad[name] = nil, nil end -- back; a name not found stays out
    if not M.dir.at or not Usable(name) then return end -- the first read brings everyone
    for _, n in ipairs(M.dir.names) do
        if n == name then return end
    end
    M.dir.names[#M.dir.names + 1] = name
    M.dir.count = #M.dir.names
end

-- ---------------------------------------------------------------------------
-- Rooms (v14): one more hidden channel for each addon that asks, with the directory's care
-- ---------------------------------------------------------------------------
local function RoomName(room)
    local num = room.num or 1
    return M.ROOM_PREFIX .. room.tag:sub(1, 1):upper() .. room.tag:sub(2) .. FactionName():sub(-1) .. (Ruleset() or "")
        .. (num > 1 and tostring(num) or "")
end

local function IsRoomChannel(room, channel, base)
    local mine = room.channel
    if not mine or Secret(channel) or Secret(base) then return false end
    return base == mine or (type(channel) == "string" and channel:match("^%d*%.?%s*(.-)$") == mine)
end

local function ChannelIn(name)
    local ok, id = pcall(GetChannelName, name)
    return ok and tonumber(id) ~= nil and tonumber(id) > 0
end

local function RoomTell(room, name, joined)
    for _, fn in pairs(room.fns) do pcall(fn, name, joined) end
end

local function RoomReset(room)
    room.names, room.count, room.at, room.askedAt, room.asks, room.joined = {}, 0, nil, nil, 0, false
end

-- The server hands out a channel's list when it is selected: one at a time, the directory's included.
local function ReadRoom(room)
    if M.selectAt and Clock() - M.selectAt < 4 then return end -- the next tick
    local index = M._select(room.channel)
    if index then room.asks, room.askedAt = (room.asks or 0) + 1, time() end
end

local RoomTick
local function RoomSoon(room, seconds)
    if room.soon or not (C_Timer and C_Timer.After) then return end
    room.soon = true -- one at a time, however many ask
    C_Timer.After(seconds, function()
        room.soon = nil
        RoomTick(room)
    end)
end

RoomTick = function(room)
    -- where YELL works (Anniversary) the realm bus needs none; before the probe, on Forever, there is no time to lose
    room.why = room.refused or (Leaving() and "leaving") or nil
    if room.why or M.rooms[room.tag] ~= room or not JoinTemporaryChannel then return end
    local want = RoomName(room)
    if room.channel ~= want then -- the first time, a lock, or a ruleset the game knew late
        if room.channel then
            M.dir.past[room.channel] = true
            if ChannelIn(room.channel) and LeaveChannelByName then pcall(LeaveChannelByName, room.channel) end
        end
        RoomReset(room)
        room.channel, room.retried, room.asked = want, nil, nil -- v15: `retried` is when
        M.dir.past[want] = nil
    end
    local disabled = Disabled(want)
    -- v15: one still disabled after the retry is read all the same: a list with names in it says we are in
    if ChannelIn(want) and (not disabled or room.joined or time() - (tonumber(room.retried) or 0) < M.ROOM_RETRY) then
        if disabled and not room.joined then room.why = "disabled" else room.joined = true end
        local every = room.count >= M.ROOM_BIG and M.ROOM_READ_BIG or M.ROOM_READ
        local early = not room.at and (room.asks or 0) < 6
        if early or not room.askedAt or time() - room.askedAt >= every then ReadRoom(room) end
        if early then RoomSoon(room, 5) end
        return
    end
    if room.joined then RoomReset(room) end
    room.why = (IsInInstance and IsInInstance() and "instance") or (M.probed.YELL and "yell") or (NoSlot() and "slot") or "joining"
    if room.why ~= "joining" then return end
    if disabled and LeaveChannelByName then
        room.retried = time() -- leave the dead entry and ask again; the server's answer decides
        pcall(LeaveChannelByName, want)
        return RoomSoon(room, 3)
    end
    JoinHidden(want)
    if not room.asked then room.asked = true; RoomSoon(room, 3) end -- after that, at ROOM_TICK's pace
end

local function RoomTicks()
    Park()
    for _, room in pairs(M.rooms) do RoomTick(room) end
end

local function RoomRoster(index, count)
    if not (C_ChatInfo and C_ChatInfo.GetChannelRosterInfo) then return end
    local shown, channel = pcall(GetChannelDisplayInfo, index)
    if not shown or type(channel) ~= "string" or Secret(channel) then return end
    for _, room in pairs(M.rooms) do
        if room.channel == channel then
            local me, names, n, whole = UnitGUID and UnitGUID("player"), {}, 0, true
            for i = 1, tonumber(count) or 0 do
                local ok, name, _, _, guid = pcall(C_ChatInfo.GetChannelRosterInfo, index, i)
                if ok and type(name) == "string" and not Secret(name) and not Secret(guid) then
                    local spelled = WhisperName(name)
                    if guid ~= me and not IsMe(spelled) then
                        if not names[spelled] then n = n + 1 end
                        names[spelled] = room.names[spelled] or 0
                    end
                else
                    whole = false -- names still on their way: take what came, ask again
                end
            end
            local old, first = room.names, not room.at
            if not whole then
                for name, at in pairs(old) do
                    if not names[name] then names[name], n = at, n + 1 end
                end
            end
            -- an empty answer before anybody, me included, is listed is no answer
            if (tonumber(count) or 0) > 0 then
                room.names, room.count, room.joined, room.why = names, n, true, nil
                if whole then room.at = time() end
                if first and room.at then
                    RoomTell(room, nil, true)
                elseif not first then
                    for name in pairs(names) do if not old[name] then RoomTell(room, name, true) end end
                    for name in pairs(old) do if not names[name] then RoomTell(room, name, false) end end
                end
            end
        end
    end
end

local function RoomMember(joined, name, channel, base)
    if type(name) ~= "string" or Secret(name) or name == "" then return end
    name = WhisperName(name)
    if IsMe(name) then return end
    for _, room in pairs(M.rooms) do
        if IsRoomChannel(room, channel, base) then
            local had = room.names[name] ~= nil
            if joined then
                -- the server says it is on: what was known before no longer counts
                M.dir.bad[name], M.dir.misses[name], M.dir.gone[name] = nil, nil, nil
                room.names[name] = room.names[name] or 0
            else
                room.names[name] = nil
            end
            if had ~= joined then
                room.count = room.count + (joined and 1 or -1)
                RoomTell(room, name, joined)
            end
        end
    end
end

local function RoomNotice(kind, channel, base)
    if Secret(kind) or not REFUSED[kind] then return end
    for _, room in pairs(M.rooms) do
        if not room.refused and IsRoomChannel(room, channel, base) then
            if ChannelIn(room.channel) and LeaveChannelByName then pcall(LeaveChannelByName, room.channel) end
            RoomReset(room)
            if LOCKED[kind] and (room.num or 1) < M.DIR_MAX_NUM then
                room.num = (room.num or 1) + 1
                RoomSoon(room, 3)
            else
                room.refused = kind
            end
        end
    end
end

-- A host asks for its addon's room once, at load. `tag`: its ChehulNet tag, letters and digits. `prefix`: its items'.
function M:Room(tag, prefix)
    if type(tag) ~= "string" or not tag:find("^%a%w*$") or #tag > 8 then return false end
    local room = M.rooms[tag]
    if not room then
        room = { tag = tag, fns = {} }
        RoomReset(room)
        M.rooms[tag] = room
        -- after the game's own channels, whose numbers a join before them would take
        RoomSoon(room, IsLoggedIn and IsLoggedIn() and 2 or 12)
    end
    room.prefix = prefix or room.prefix
    M._roomFilters()
    return true
end

-- fn(name, joined): somebody came into the room (true) or left it (false). fn(nil, true): the list just came for the first
-- time; :Peers(tag) has it.
function M:OnRoom(tag, fn, key)
    local room = M.rooms[tag]
    if room and type(fn) == "function" then room.fns[key or #room.fns + 1] = fn end
end

function M:RoomInfo(tag)
    local room = M.rooms[tag]
    if not room then return nil end
    local ok, slot = pcall(GetChannelName, room.channel)
    return { channel = room.channel, joined = room.joined, count = room.count, readAt = room.at, refused = room.refused,
        why = room.why, slot = room.channel and ok and tonumber(slot) or nil }
end

-- v13: leaving a guild: its members are peers like any other.
local function OnGuildChange()
    local guild = IsInGuild and IsInGuild() and GetGuildInfo and GetGuildInfo("player") or nil
    if Secret(guild) or (not guild and IsInGuild and IsInGuild()) then return end -- not known yet
    if M.guild and guild ~= M.guild then
        for _, v in pairs(M.view) do v.guild = nil end
    end
    M.guild = guild
end

-- The join and leave lines of the directory are nobody's business in a chat window.
local function HideNotice(_, _, _, _, _, channel, _, _, _, _, base)
    if Secret(channel) or Secret(base) then return false end
    if type(base) == "string" and M.dir.past[base] then return true end -- v9: a channel this session left
    for _, room in pairs(M.rooms) do
        if IsRoomChannel(room, channel, base) then return true end
    end
    for _, name in ipairs({ M.dir.channel or false, M.dir.legacy or false }) do -- v9: the old faction channel too
        if name and (base == name or (type(channel) == "string" and channel:find(name, 1, true) ~= nil)) then
            return true
        end
    end
    return false
end

local function InstallFilters()
    local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
    if not add then return end
    if not M.dir.filtered then
        M.dir.filtered = true
        for _, event in ipairs({ "CHAT_MSG_CHANNEL_NOTICE", "CHAT_MSG_CHANNEL_NOTICE_USER", "CHAT_MSG_CHANNEL_JOIN",
            "CHAT_MSG_CHANNEL_LEAVE" }) do
            pcall(add, event, HideNotice)
        end
    end
    -- v12: its own route (InstallNotFound); the v6–v11 filters stay in, reading a table nothing fills any more
    InstallNotFound()
end
M._roomFilters = InstallFilters

StartDirectory = function()
    if M.dir.on then return end
    M.dir.on = true
    InstallFilters()
    JoinDirectory()
    if C_Timer and C_Timer.After then C_Timer.After(15, RequestRoster) end
end
-- v7: an older copy may have started the directory already, and a v5 one set `filtered` without the not-found
-- filter; v7 whispers saved and passed-on names, so that filter must be in before any of its whispers.
if M.dir.on then InstallFilters() end

-- v11: closing a Blizzard dialog from here runs its close callbacks tainted; in gamepad mode they include the
-- gamepad's popup handler (guildos#315). Unknown counts as on.
local function GamepadOn()
    if not (C_GamePad and C_GamePad.IsEnabled) then return false end
    local ok, on = pcall(C_GamePad.IsEnabled)
    return not ok or on == true
end

local function CloseBox(name)
    if not StaticPopup_Hide or GamepadOn() then return end
    pcall(StaticPopup_Hide, "CHAT_CHANNEL_PASSWORD", name)
    -- whichever handler showed it may run after this one
    if C_Timer and C_Timer.After then C_Timer.After(0, function() pcall(StaticPopup_Hide, "CHAT_CHANNEL_PASSWORD", name) end) end
end

-- v11: the server wants a password for a family channel: someone holds it.
local function OnPasswordRequest(name)
    if type(name) ~= "string" or Secret(name) then return end
    if name:lower():sub(1, #M.ROOM_PREFIX) == M.ROOM_PREFIX:lower() then -- v14
        CloseBox(name)
        for _, room in pairs(M.rooms) do
            if room.channel and room.channel:lower() == name:lower() then return RoomNotice("WRONG_PASSWORD", nil, room.channel) end
        end
        M.dir.past[name] = true
        InstallFilters()
        if LeaveChannelByName then pcall(LeaveChannelByName, name) end
        return
    end
    if name:lower():sub(1, #M.DIR_PREFIX) ~= M.DIR_PREFIX:lower() then return end
    CloseBox(name)
    local mine = M.dir.channel
    if M.dir.on and mine and name:lower() == mine:lower() then
        OnNotice("WRONG_PASSWORD", nil, mine)
        return
    end
    -- not the one in use: a saved channel the game rejoined at login, or one already moved away from
    M.dir.past[name] = true
    InstallFilters()
    if LeaveChannelByName then pcall(LeaveChannelByName, name) end
end

-- One frame and one ticker, bound to THIS version's functions (a superseded one's are cancelled/replaced).
M.dirFrame = M.dirFrame or (CreateFrame and CreateFrame("Frame")) or nil
if M.dirFrame then
    pcall(M.dirFrame.RegisterEvent, M.dirFrame, "CHANNEL_ROSTER_UPDATE")
    pcall(M.dirFrame.RegisterEvent, M.dirFrame, "PLAYER_ENTERING_WORLD")
    pcall(M.dirFrame.RegisterEvent, M.dirFrame, "CHAT_MSG_CHANNEL_NOTICE")
    pcall(M.dirFrame.RegisterEvent, M.dirFrame, "CHAT_MSG_CHANNEL_NOTICE_USER")
    pcall(M.dirFrame.RegisterEvent, M.dirFrame, "CHANNEL_PASSWORD_REQUEST") -- v11
    for _, event in ipairs({ "CHAT_MSG_SYSTEM", "CHAT_MSG_CHANNEL_JOIN", "CHAT_MSG_CHANNEL_LEAVE", "PLAYER_GUILD_UPDATE",
        "PLAYER_CAMPING", "PLAYER_QUITING", "PLAYER_LOGOUT", "LOGOUT_CANCEL" }) do -- v13
        pcall(M.dirFrame.RegisterEvent, M.dirFrame, event)
    end
    pcall(M.dirFrame.RegisterEvent, M.dirFrame, "UI_ERROR_MESSAGE") -- v12: (messageType, message); older: (message)
    -- a channel notice: (kind, player, language, "N. Channel", player2, flags, zoneChannelID, index, baseName)
    M.dirFrame:SetScript("OnEvent", function(_, event, a, b, _, d, _, _, _, _, i)
        if event == "CHANNEL_ROSTER_UPDATE" then
            OnRoster(a, b)
            RoomRoster(a, b)
        elseif event == "CHANNEL_PASSWORD_REQUEST" then
            OnPasswordRequest(a)
        elseif event == "UI_ERROR_MESSAGE" then
            if IsThrottle(a, b) then OnThrottle() end
        elseif event == "CHAT_MSG_CHANNEL_NOTICE" or event == "CHAT_MSG_CHANNEL_NOTICE_USER" then
            OnNotice(a, d, i)
            RoomNotice(a, d, i)
            if not Secret(a) and (a == "YOU_JOINED" or a == "YOU_CHANGED") then ParkSoon(0) end -- v15
        elseif event == "CHAT_MSG_SYSTEM" then
            OnSystem(a)
        elseif event == "CHAT_MSG_CHANNEL_JOIN" or event == "CHAT_MSG_CHANNEL_LEAVE" then
            OnMember(event == "CHAT_MSG_CHANNEL_JOIN", b, d, i)
            RoomMember(event == "CHAT_MSG_CHANNEL_JOIN", b, d, i)
        elseif event == "PLAYER_GUILD_UPDATE" then
            OnGuildChange()
        elseif event == "PLAYER_CAMPING" or event == "PLAYER_QUITING" or event == "PLAYER_LOGOUT" then
            M._bye(event)
        elseif event == "LOGOUT_CANCEL" then
            M._stay()
        elseif event == "PLAYER_ENTERING_WORLD" and C_Timer and C_Timer.After then
            ParkSoon(0) -- v15: a channel kept across a reload or a loading screen
            -- the game joins its own channels first; a join before them is lost
            C_Timer.After(12, JoinDirectory)
            C_Timer.After(12, RoomTicks)
        end
    end)
end
if M._dirTicker and M._dirTicker.Cancel then pcall(function() M._dirTicker:Cancel() end) end
if C_Timer and C_Timer.NewTicker then
    M._dirTicker = C_Timer.NewTicker(M.DIR_REFRESH, function()
        if not M.dir.on then return end
        local now = Clock()
        for key, e in pairs(M.dir.tries) do
            if now > e.till then M.dir.tries[key] = nil end
        end
        JoinDirectory()
        -- v9: the whole list, from the server, only when it is old and links are few
        M.dir.jitter = M.dir.jitter or math.random(0, M.DIR_JITTER)
        local last = M.dir.at or ((M.dir.asks or 0) >= M.DIR_FIRST_TRIES and M.dir.askedAt) or nil
        if not last or (time() - last >= M.DIR_READ + M.dir.jitter and M:LinkCount() < M.DIR_ENOUGH) then
            RequestRoster()
        end
    end)
end

if M._roomTicker and M._roomTicker.Cancel then pcall(function() M._roomTicker:Cancel() end) end
if C_Timer and C_Timer.NewTicker then M._roomTicker = C_Timer.NewTicker(M.ROOM_TICK, RoomTicks) end

-- v9: a list an older copy read belongs to the faction-wide channel: not this version's directory
if M.dir.channel and M.dir.channel ~= ChannelName() then
    DropList()
end

function M:Directory()
    return M.dir
end

function M:RefreshDirectory()
    JoinDirectory()
    RequestRoster()
end

-- ---------------------------------------------------------------------------
-- Peer exchange (v7), only where YELL is dead: PX1|q|names asks, PX1|a|names answers. Names are first-hand only.
-- ---------------------------------------------------------------------------
local function Sample(except)
    local now, pool, out, size = time(), {}, {}, 0
    for name, v in pairs(M.view) do
        if name ~= except and v.heard and now - v.heard <= M.SAMPLE_TTL and Usable(name) then pool[#pool + 1] = name end
    end
    while #pool > 0 and #out < M.PEX_SAMPLE do
        local name = table.remove(pool, math.random(1, #pool))
        if size + #name + 1 > 200 then break end
        out[#out + 1], size = name, size + #name + 1
    end
    -- v13: my version at the end: whoever reads it knows I take a goodbye and the relay. Older copies refuse a "name"
    -- with a "|" in it, so they skip it.
    return table.concat(out, ",") .. ",|" .. VERSION
end

-- Saved names come in once a session, as a start for the exchange; they are not fresh until they answer, but for the
-- ones heard moments ago, before a /reload (v13).
local function LoadStores()
    if M.pex.loaded then return end
    M.pex.loaded = true
    local now, best = time(), {}
    for _, st in ipairs(Stores()) do
        -- before v13 names sat in the host's table itself, of whatever faction and ruleset: kept, a miss away from out
        for name, at in pairs(st.all) do
            if type(at) == "number" then
                if type(name) == "string" and not st.mine[name] then st.mine[name] = at - M.STORE_PENALTY end
                st.all[name] = nil
            end
        end
        local list = {}
        for name, at in pairs(st.mine) do
            if type(name) ~= "string" or type(at) ~= "number" or now - at > M.STORE_TTL then
                st.mine[name] = nil
            else
                list[#list + 1] = name
            end
        end
        table.sort(list, function(a, b) return st.mine[a] > st.mine[b] end)
        for i, name in ipairs(list) do
            if i > M.STORE_MAX then
                st.mine[name] = nil
            elseif not IsMe(name) and Usable(name) then
                best[name] = math.max(best[name] or 0, st.mine[name])
            end
        end
    end
    local names = {}
    for name in pairs(best) do names[#names + 1] = name end
    table.sort(names, function(a, b) return best[a] > best[b] end)
    for i = 1, math.min(#names, M.STORE_LOAD) do
        local name, at = names[i], best[names[i]]
        local v = M.view[name] or {}
        M.view[name] = v
        v.stored = math.max(v.stored or 0, at)
        if now - at <= M.RECENT_TTL then v.heard = math.max(v.heard or 0, at) end
    end
end

-- v13: who to exchange with. A peer heard within RECENT_TTL, or else within HEARD_TTL, the one asked longest ago (guild
-- ones too: they know people outside it). Below PEX_ENOUGH links, or one time in PEX_MIX, the newest name only passed
-- on. With nobody known, or one time in PEX_MIX below PEX_ENOUGH links, the newest saved name not asked this session.
-- (v7 asked whoever was asked longest ago, heard or not: mostly people who had left.)
local function PexTarget()
    local now, links = time(), M:LinkCount()
    local braked = Tripped() -- v9: with the brake on, heard peers only
    local recent, sure, named, saved
    local function older(a, b) return not b or (M.view[a].asked or 0) < (M.view[b].asked or 0) end
    for name, v in pairs(M.view) do
        if Usable(name) then
            if Heard(v, now) then
                if now - v.heard <= M.RECENT_TTL then
                    if older(name, recent) then recent = name end
                elseif older(name, sure) then
                    sure = name
                end
            elseif not braked and Fresh(v, name, now) then
                if not named or v.named > M.view[named].named then named = name end
            elseif not braked and v.stored and not v.asked then
                if not saved or v.stored > M.view[saved].stored then saved = name end
            end
        end
    end
    local known = recent or sure or named
    local tries = M.pex.storeTries or 0
    if saved and tries >= M.STORE_QUICK and now - (M.pex.storeAt or 0) < M.STORE_SLOW then saved = nil end
    -- a few peers who only know each other are an island: a saved name is a way out of it
    if saved and (not known or (links < M.PEX_ENOUGH and math.random(1, M.PEX_MIX) == 1)) then
        M.pex.storeTries, M.pex.storeAt = tries + 1, now
        return saved
    end
    if named and (links < M.PEX_ENOUGH or math.random(1, M.PEX_MIX) == 1) then return named end
    return known
end

-- v13: names nobody has a use for any more.
local function Sweep(now)
    for name, v in pairs(M.view) do
        local last = math.max(v.heard or 0, v.named or 0, v.asked or 0)
        if not v.guild and (not v.stored or v.asked) and now - last > 2 * M.HEARD_TTL then M.view[name] = nil end
    end
    for name, till in pairs(M.dir.bad) do -- the backoff is remembered for as long again
        if now > till + M.BAD_MAX then M.dir.bad[name], M.dir.misses[name], M.dir.gone[name] = nil, nil, nil end
    end
end

local function PexTick()
    if not M.dead.YELL or Quiet() then return end
    LoadStores()
    local now = time()
    Sweep(now)
    for name, at in pairs(M.pex.replied) do
        if now - at >= M.PEX_REPLY_GAP then M.pex.replied[name] = nil end
    end
    local links = M:LinkCount()
    if links >= M.PEX_ENOUGH and now - (M.pex.last or 0) < M.PEX_SLOW - 5 then return end -- v13
    if links < M.PEX_ENOUGH then -- v14
        local far, asked = DirStrangers(), 0
        while #far > 0 and asked < M.PEX_DIR do
            local name = table.remove(far, math.random(1, #far))
            local v = M.view[name] or {}
            if not v.asked or now - v.asked >= M.HEARD_TTL then
                if not WhisperTried(M.PEX_PREFIX, "PX1|q|" .. Sample(name), name) then break end
                M.view[name], v.asked, v.told, asked = v, now, now, asked + 1
            end
        end
    end
    local target = PexTarget()
    if not target then return end
    -- v12: over the budget the exchange is skipped; the same peer is asked first next time
    if not WhisperTried(M.PEX_PREFIX, "PX1|q|" .. Sample(target), target) then
        M.stats.pexSkip = M.stats.pexSkip + 1
        return
    end
    M.view[target].asked, M.pex.last = now, now
end

local BYE = "PX1|b"

local function OnPex(payload, sender, dist)
    if payload == BYE then return Gone(sender) end -- v13: on any bus, from its own sender
    if dist ~= "WHISPER" or type(payload) ~= "string" or Secret(payload) or type(sender) ~= "string" or Secret(sender) then
        return
    end
    local kind, list = payload:match("^PX1|([qa])|(.*)$")
    if not kind then return end
    local mv = tonumber(list:match(",|(%d+)$")) -- v13
    if mv then
        M:Tag(sender, nil, mv)
        list = list:gsub(",|%d+$", "")
    end
    local n = 0
    for name in list:gmatch("[^,]+") do
        n = n + 1
        if n > M.PEX_SAMPLE then break end
        Learn(name, "named")
    end
    if kind ~= "q" or Quiet() then return end
    local now, asker, pex = time(), WhisperName(sender), M.pex
    if M.view[asker] then M.view[asker].asked = now end -- my answer is our exchange: no eager one on top (v8)
    if now - (pex.replied[asker] or 0) < M.PEX_REPLY_GAP then return end
    if now - pex.window >= 60 then pex.window, pex.answers = now, 0 end
    if pex.answers >= M.PEX_BUDGET then return end
    -- it may log off before the answer leaves (tried); v12: over the budget no answer, and none counted
    if not WhisperTried(M.PEX_PREFIX, "PX1|a|" .. Sample(asker), asker) then
        M.stats.pexSkip = M.stats.pexSkip + 1
        return
    end
    pex.replied[asker], pex.answers = now, pex.answers + 1
end
M:Register(M.PEX_PREFIX, OnPex)
M:Register(M.RELAY_PREFIX, OnRelay)

-- v8: a peer outside the guild heard for the first time gets my sample within seconds, not at its turn.
M._eagerPex = function(name)
    if not M.dead.YELL or not (C_Timer and C_Timer.After) then return end
    C_Timer.After(3 + math.random() * 5, function()
        local v = M.view[name]
        local now = time()
        if not v or not Heard(v, now) or v.guild or Quiet() or (v.asked and now - v.asked < M.PEX_INTERVAL) then return end
        if not Room(1) then -- v12: the budget first, so a skipped exchange spends no eager one
            M.stats.pexSkip = M.stats.pexSkip + 1
            return
        end
        if not Spend(M.pex.eager, M.PEX_EAGER) then return end
        LoadStores()
        if WhisperTried(M.PEX_PREFIX, "PX1|q|" .. Sample(name), name) then v.asked = now else M.stats.pexSkip = M.stats.pexSkip + 1 end
    end)
end

-- v13: goodbye. Raw: a queue would not outlive the logout. To the guild, the group, and by whisper to the v13 peers I
-- whispered last, who are the ones that think I am on: at once, so by the budget's minute and not by its burst.
local function Raw(dist, target)
    local done, r = pcall(C_ChatInfo.SendAddonMessage, M.PEX_PREFIX, BYE, dist, target)
    if done and (r == nil or r == true or r == 0) then M.stats.byeOut = M.stats.byeOut + 1 end
end

M._bye = function(event)
    if M.leaving and Clock() - M.leaving < M.LEAVE_SECONDS then return end -- said already
    if event == "PLAYER_LOGOUT" and M.reloading then return end
    M.leaving, M.byeTo = Clock(), {}
    local lockdown = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) or (lockdown and lockdown()) then return end
    if IsInGuild and IsInGuild() then Raw("GUILD") end
    if IsInGroup and IsInGroup() then
        local inst = LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE)
        Raw((inst and "INSTANCE_CHAT") or (IsInRaid and IsInRaid() and "RAID") or "PARTY")
    end
    if not M.dead.YELL or (IsInInstance and IsInInstance()) then return end
    local now, list, t = time(), {}, Clock()
    for name, v in pairs(M.view) do
        if not v.guild and (v.mv or 0) >= 13 and v.told and now - v.told <= M.HEARD_TTL and Usable(name) then
            list[#list + 1] = name
        end
    end
    table.sort(list, function(a, b) return M.view[a].told > M.view[b].told end)
    Refill(t)
    for i = 1, math.min(#list, M.BYE_PEERS) do
        if Paused(t) or UsedParts() >= Budget() then break end
        Charge(1, t)
        MarkTried(list[i])
        Raw("WHISPER", list[i])
        M.byeTo[#M.byeTo + 1] = list[i]
    end
end

-- The logout was called off: hearing from me undoes the goodbye (ChehulNet says it to the guild and the group).
M._stay = function()
    local told = M.byeTo or {}
    M.leaving, M.byeTo = nil, nil
    if Quiet() then return end
    for _, name in ipairs(told) do WhisperTried(M.PEX_PREFIX, "PX1|q|" .. Sample(name), name) end
end

-- A /reload fires PLAYER_LOGOUT too, and is no goodbye.
if hooksecurefunc and not M._reloadHook then
    M._reloadHook = true
    local function mark() M.reloading = true end
    if C_UI and C_UI.Reload then pcall(hooksecurefunc, C_UI, "Reload", mark) end
    if ReloadUI then pcall(hooksecurefunc, "ReloadUI", mark) end
end

if M._pexTicker and M._pexTicker.Cancel then pcall(function() M._pexTicker:Cancel() end) end
if C_Timer and C_Timer.NewTicker then
    M._pexTicker = C_Timer.NewTicker(M.PEX_INTERVAL, PexTick)
end

-- (Re)install the flush ticker bound to THIS version's FlushRealm. A superseded instance's
-- ticker still points at its own (possibly burst-y) flush, so cancel it first.
if M._realmTicker and M._realmTicker.Cancel then
    pcall(function() M._realmTicker:Cancel() end)
    M._realmTicker = nil
end
if C_Timer and C_Timer.NewTicker then
    M._realmTicker = C_Timer.NewTicker(M.REALM_INTERVAL, FlushRealm)
end

-- ---------------------------------------------------------------------------
-- Diagnostics
-- ---------------------------------------------------------------------------
function M:Stats()
    local s, b = M.stats, M:WhisperBudget() -- v12: the budget's live numbers next to the counters
    local lc = M:Lifecycle() -- v13
    s.lcHeard, s.lcNamed, s.lcSaved, s.lcGone, s.lcMissing = lc.heard, lc.named, lc.saved, lc.gone, lc.missing
    s.queue = M:QueueSize()
    s.wBudget, s.wUsed, s.wTokens, s.wPaused = b.budget, b.used, math.floor(b.tokens * 10 + 0.5) / 10, b.paused
    return s
end

function M:HealthLine()
    local s = M.stats
    local line = string.format("addon %d ok", s.ok)
    if s.fail > 0 then line = line .. " \194\183 fail " .. s.fail end
    line = line .. " \194\183 yell " .. s.yell .. " \194\183 recv " .. s.recv
    if s.realmDropped > 0 then line = line .. " \194\183 drop " .. s.realmDropped end
    local dead = {}
    for dist in pairs(M.dead) do dead[#dead + 1] = dist end
    if #dead > 0 then
        table.sort(dead)
        line = line .. " \194\183 dead " .. table.concat(dead, ",") .. " \194\183 dir " .. M.dir.count
        if M.dir.refused then line = line .. " \194\183 dir refused " .. M.dir.refused end
        line = line .. " \194\183 view " .. M:PeerCount()
    end
    for tag, room in pairs(M.rooms) do -- v14
        line = line .. " \194\183 room " .. tag .. " " .. (room.refused or (room.at and room.count) or (room.joined and "joined") or "-")
    end
    if not AceComm then line = line .. " \194\183 |cffff5555AceComm missing|r" end
    return line
end

return M

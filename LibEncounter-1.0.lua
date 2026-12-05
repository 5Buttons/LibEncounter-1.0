-- LibEncounter-1.0: ENCOUNTER_START / ENCOUNTER_END for 3.3.5a without a boss mod.
-- Detection mirrors DBM-Core; data in Encounters.lua is generated from DBM modules.

local MAJOR, MINOR = "LibEncounter-1.0", 2
local lib = LibStub:NewLibrary(MAJOR, MINOR)
if not lib then return end

lib.DATA_VERSION = 2
lib.callbacks = lib.callbacks or LibStub("CallbackHandler-1.0"):New(lib)
lib.frame = lib.frame or CreateFrame("Frame")

local frame = lib.frame
frame:UnregisterAllEvents()
frame:Hide()

local GetTime, UnitGUID, UnitExists, UnitIsDeadOrGhost, UnitAffectingCombat = GetTime, UnitGUID, UnitExists, UnitIsDeadOrGhost, UnitAffectingCombat
local GetNumRaidMembers, GetNumPartyMembers = GetNumRaidMembers, GetNumPartyMembers
local pairs, ipairs, next, tonumber, select, unpack, tremove, wipe, max = pairs, ipairs, next, tonumber, select, unpack, tremove, wipe, math.max

local locale = GetLocale()
local msgLocales = locale == "esMX" and { "esMX", "esES", "enUS" } or { locale, "enUS" }
local inCombat = {}  -- rec -> state
local byZone, bossIds = {}, {}
local active          -- records for the current zone
local preparedFrom

local function debug(...)
	if lib.debug then print("|cff69ccf0LibEncounter|r", ...) end
end

-- scheduler
local timers = {}
local function schedule(delay, fn, ...)
	timers[#timers + 1] = { GetTime() + delay, fn, ... }
	frame:Show()
end
local function unschedule(fn)
	for i = #timers, 1, -1 do
		if timers[i][2] == fn then tremove(timers, i) end
	end
end
local due = {}
frame:SetScript("OnUpdate", function(self)
	local now = GetTime()
	for i = #timers, 1, -1 do
		if timers[i][1] <= now then due[#due + 1] = tremove(timers, i) end
	end
	for i = #due, 1, -1 do
		local t = due[i]
		due[i] = nil
		t[2](unpack(t, 3))
	end
	if #timers == 0 then self:Hide() end
end)

-- data
local function msgSet(t)
	if not t then return end
	local set
	for _, loc in ipairs(msgLocales) do
		for _, msg in ipairs(t[loc] or {}) do
			set = set or {}
			set[msg] = true
		end
	end
	return set
end

local function toSet(list)
	if not list then return end
	local set = {}
	for _, v in ipairs(list) do set[v] = true end
	return set
end

local function prepare()
	preparedFrom = lib.encounters
	wipe(byZone)
	wipe(bossIds)
	local faction = UnitFactionGroup("player")
	for _, enc in ipairs(lib.encounters or {}) do
		local mobs = faction == "Alliance" and enc.mobsAlliance or faction == "Horde" and enc.mobsHorde or enc.mobs
		if mobs then
			local names = enc.names
			local rec = {
				id = enc.id,
				key = enc.mod,
				name = names and (names[locale] or names.enUS) or enc.mod,
				pull = enc.pull,
				combatPull = enc.pull:find("combat") ~= nil,
				mobList = mobs,
				mobs = toSet(mobs),
				pullMsgs = msgSet(enc.pullMsgs),
				killType = enc.killType,
				killMsgs = msgSet(enc.killMsgs),
				wipeTime = enc.wipeTime,
				minCombatTime = enc.minCombatTime,
				reCombatTime = enc.reCombatTime,
				noFriendly = enc.noFriendlyEngagement,
				noMultiBoss = enc.noMultiBoss,
				noRegen = enc.noRegenDetection,
				noIEEU = enc.noIEEUDetection,
				noBossDeathKill = enc.noBossDeathKill,
				noCombatInVehicle = enc.noCombatInVehicle,
			}
			-- the fight is won once every mob of any one kill set is dead
			rec.killSets = {}
			for i, list in ipairs(enc.killSets or { enc.killMobs or mobs }) do
				rec.killSets[i] = toSet(list)
				for _, cid in ipairs(list) do bossIds[cid] = true end
			end
			for _, cid in ipairs(mobs) do bossIds[cid] = true end
			for _, zone in ipairs(enc.zones or {}) do
				byZone[zone] = byZone[zone] or {}
				local list = byZone[zone]
				list[#list + 1] = rec
			end
		end
	end
end

-- helpers
local function cidFromGUID(guid)
	if not guid then return end
	local t = tonumber(guid:sub(5, 5), 16)
	if t == 3 or t == 5 then return tonumber(guid:sub(8, 12), 16) end
end

local function forGroup(fn)
	local n = GetNumRaidMembers()
	if n > 0 then
		for i = 1, n do
			if fn("raid" .. i) then return true end
		end
	else
		if fn("player") then return true end
		for i = 1, GetNumPartyMembers() do
			if fn("party" .. i) then return true end
		end
	end
end

local targets = {}
local function addTarget(unit)
	local cid = cidFromGUID(UnitGUID(unit))
	if cid and bossIds[cid] then targets[cid] = unit end
end
local function buildTargets()
	wipe(targets)
	addTarget("target")
	forGroup(function(u) addTarget(u .. "target") end)
	for i = 1, 4 do addTarget("boss" .. i) end
	addTarget("focus")
end

local function getDifficulty()
	local _, instanceType, difficulty, _, maxPlayers, dynamicDifficulty, isDynamic = GetInstanceInfo()
	if instanceType == "raid" then
		if isDynamic then
			local heroic = dynamicDifficulty == 1 or difficulty > 2
			local size25 = difficulty == 2 or difficulty == 4
			return heroic and (size25 and 194 or 193) or (size25 and 176 or 175), maxPlayers
		elseif difficulty == 1 then
			return ({ [40] = 186, [25] = 176, [20] = 148, [10] = 175 })[maxPlayers] or difficulty, maxPlayers
		end
		return ({ [2] = 176, [3] = 193, [4] = 194 })[difficulty] or difficulty, maxPlayers
	elseif instanceType == "party" then
		return difficulty == 2 and 174 or 173, maxPlayers
	end
	return 0, maxPlayers
end

local function blockedByMulti(rec)
	return rec.noMultiBoss and next(inCombat) ~= nil
end

-- combat state
local checkWipe

local function startEncounter(rec, event)
	if inCombat[rec] or blockedByMulti(rec) then return end
	if rec.lastKill and GetTime() - rec.lastKill < max(rec.reCombatTime or 0, 10) then return end
	if rec.noCombatInVehicle and UnitInVehicle("player") then return end
	local difficulty, size = getDifficulty()
	local killLeft = {}
	for i, set in ipairs(rec.killSets) do
		killLeft[i] = {}
		for cid in pairs(set) do killLeft[i][cid] = true end
	end
	inCombat[rec] = { start = GetTime(), difficulty = difficulty, size = size, killLeft = killLeft }
	unschedule(checkWipe)
	schedule(max(rec.minCombatTime or 3, 3), checkWipe)
	debug("start", rec.key, rec.id, event)
	lib.callbacks:Fire("ENCOUNTER_START", rec.id, rec.name, difficulty, size, rec.key)
end

local function endEncounter(rec, success, reason)
	local st = inCombat[rec]
	if not st then return end
	inCombat[rec] = nil
	if success then rec.lastKill = GetTime() end
	if not next(inCombat) then unschedule(checkWipe) end
	debug("end", rec.key, rec.id, success and "kill" or "wipe", reason)
	lib.callbacks:Fire("ENCOUNTER_END", rec.id, rec.name, st.difficulty, st.size, success and 1 or 0, rec.key)
end

local function aliveInCombat(u)
	return UnitAffectingCombat(u) and not UnitIsDeadOrGhost(u)
end

function checkWipe(confirm)
	if not next(inCombat) then return end
	local inInstance = IsInInstance()
	local isWipe = not (not inInstance and UnitIsDeadOrGhost("player")) and not forGroup(aliveInCombat)
	unschedule(checkWipe)
	if not isWipe then
		schedule(3, checkWipe)
	elseif confirm then
		for rec in pairs(inCombat) do endEncounter(rec, false, "wipe") end
	else
		local delay = inInstance and 5 or 15
		for rec in pairs(inCombat) do delay = max(delay, rec.wipeTime or 0) end
		schedule(delay, checkWipe, true)
	end
end

-- detection
local function scanForPull()
	if not active then return end
	buildTargets()
	for _, rec in ipairs(active) do
		if rec.combatPull and not rec.noRegen and not inCombat[rec] then
			for _, cid in ipairs(rec.mobList) do
				local unit = targets[cid]
				if unit and UnitAffectingCombat(unit) and not (rec.noFriendly and UnitIsFriend("player", unit))
					and not (UnitPlayerOrPetInRaid(unit) or UnitPlayerOrPetInParty(unit)) then
					startEncounter(rec, "PLAYER_REGEN_DISABLED")
					break
				end
			end
		end
	end
end

local function onMobKill(cid)
	if active then
		for _, rec in ipairs(active) do
			if rec.combatPull and rec.mobs[cid] and not inCombat[rec] then
				startEncounter(rec, "UNIT_DIED")
			end
		end
	end
	for rec, st in pairs(inCombat) do
		if not rec.noBossDeathKill then
			for _, left in ipairs(st.killLeft) do
				if left[cid] then
					left[cid] = nil
					if not next(left) then
						endEncounter(rec, true, "mobs down")
						break
					end
				end
			end
		end
	end
end

local function onMonsterMessage(msgType, msg)
	if active then
		for _, rec in ipairs(active) do
			if rec.pullMsgs and rec.pullMsgs[msg] and not inCombat[rec]
				and (rec.pull == msgType or rec.pull == "combat_" .. msgType and IsInInstance()) then
				startEncounter(rec, "MONSTER_MESSAGE")
			end
		end
	end
	for rec in pairs(inCombat) do
		if rec.killType == msgType and rec.killMsgs and rec.killMsgs[msg] then
			endEncounter(rec, true, "kill message")
		end
	end
end

-- zone
local zoneEvents = {
	"PLAYER_REGEN_DISABLED", "INSTANCE_ENCOUNTER_ENGAGE_UNIT", "COMBAT_LOG_EVENT_UNFILTERED",
	"CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_EMOTE", "CHAT_MSG_RAID_BOSS_EMOTE", "CHAT_MSG_MONSTER_SAY",
}

local function updateZone()
	if WorldMapFrame and WorldMapFrame:IsShown() then
		lib.zonePending = true
		return
	end
	lib.zonePending = nil
	if preparedFrom ~= lib.encounters then prepare() end
	SetMapToCurrentZone()
	local zone = GetCurrentMapAreaID()
	if zone <= 4 then zone = GetCurrentMapContinent() end
	lib.zone = zone
	active = byZone[zone]
	debug("zone", zone, active and #active or 0)
	for _, e in ipairs(zoneEvents) do
		if active then frame:RegisterEvent(e) else frame:UnregisterEvent(e) end
	end
	-- left the instance mid fight
	if not active and next(inCombat) and not UnitAffectingCombat("player") then
		for rec in pairs(inCombat) do endEncounter(rec, false, "zone change") end
	end
end

if WorldMapFrame and not lib.mapHooked then
	lib.mapHooked = true
	WorldMapFrame:HookScript("OnHide", function()
		if lib.zonePending then lib.updateZone() end
	end)
end
lib.updateZone = updateZone

local handlers = {}
function handlers.PLAYER_ENTERING_WORLD()
	schedule(1, updateZone)
end
function handlers.ZONE_CHANGED_NEW_AREA()
	schedule(1, updateZone)
	schedule(5, updateZone)
end
function handlers.PLAYER_REGEN_DISABLED()
	scanForPull()
	schedule(0.5, scanForPull)
	schedule(2, scanForPull)
end
function handlers.INSTANCE_ENCOUNTER_ENGAGE_UNIT()
	for i = 1, 4 do
		local unit = "boss" .. i
		local cid = UnitExists(unit) and not UnitIsDeadOrGhost(unit) and cidFromGUID(UnitGUID(unit))
		if cid then
			for _, rec in ipairs(active or {}) do
				if rec.combatPull and not rec.noIEEU and rec.mobs[cid] and not (rec.noFriendly and UnitIsFriend("player", unit)) then
					startEncounter(rec, "IEEU")
				end
			end
		end
	end
end
function handlers.COMBAT_LOG_EVENT_UNFILTERED(_, subEvent, _, _, _, destGUID)
	if subEvent == "UNIT_DIED" or subEvent == "UNIT_DESTROYED" then
		local cid = cidFromGUID(destGUID)
		if cid and bossIds[cid] then onMobKill(cid) end
	end
end
function handlers.CHAT_MSG_MONSTER_YELL(msg) onMonsterMessage("yell", msg) end
function handlers.CHAT_MSG_MONSTER_EMOTE(msg) onMonsterMessage("emote", msg) end
function handlers.CHAT_MSG_MONSTER_SAY(msg) onMonsterMessage("say", msg) end
handlers.CHAT_MSG_RAID_BOSS_EMOTE = handlers.CHAT_MSG_MONSTER_EMOTE

frame:SetScript("OnEvent", function(_, event, ...)
	handlers[event](...)
end)
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
if IsLoggedIn() then schedule(0, updateZone) end

-- API
function lib:IsEncounterInProgress()
	return next(inCombat) ~= nil
end

-- returns id, name, difficultyID, groupSize, startTime, key of the first engaged encounter
function lib:GetCurrentEncounter()
	local rec, st = next(inCombat)
	if rec then return rec.id, rec.name, st.difficulty, st.size, st.start, rec.key end
end

function lib:GetEncounterName(id)
	if preparedFrom ~= lib.encounters then prepare() end
	for _, list in pairs(byZone) do
		for _, rec in ipairs(list) do
			if rec.id == id then return rec.name end
		end
	end
end

-- for testing: /run LibStub("LibEncounter-1.0"):Simulate(856)
function lib:Simulate(id, success)
	if preparedFrom ~= lib.encounters then prepare() end
	for _, list in pairs(byZone) do
		for _, rec in ipairs(list) do
			if rec.id == id or rec.key == id then
				if inCombat[rec] then endEncounter(rec, success ~= false, "simulate") else startEncounter(rec, "simulate") end
				return
			end
		end
	end
end

local lib = LibStub("LibEncounter-1.0")
local log = {}
local obj = {}
lib.RegisterCallback(obj, "ENCOUNTER_START", function(_, ...) log[#log + 1] = { "START", ... } end)
lib.RegisterCallback(obj, "ENCOUNTER_END", function(_, ...) log[#log + 1] = { "END", ... } end)

local failed = 0
local function check(name, cond)
	print((cond and "ok   " or "FAIL ") .. name)
	if not cond then failed = failed + 1 end
end
local function last() return log[#log] or {} end
local function find(id)
	for _, e in ipairs(lib.encounters) do if e.id == id then return e end end
end
local function reset()
	log = {}
	mock.units = { raid1 = { guid = "0x0000000000000001", player = true, combat = false } }
	mock.raid = 1
end

mock.fire("PLAYER_ENTERING_WORLD")
mock.advance(1.5)
check("zone 605 active", lib.zone == 605)

-- combat pull + boss death
reset()
mock.units.raid1.combat = true
mock.units.raid1target = { guid = mock.guid(36597), combat = true }
mock.fire("PLAYER_REGEN_DISABLED")
check("LK start", last()[1] == "START" and last()[2] == 856 and last()[3] == "The Lich King")
check("LK difficulty heroic25", last()[4] == 194 and last()[5] == 25)
check("in progress", lib:IsEncounterInProgress())
mock.advance(1)
check("no double start", #log == 1)
mock.died(36597)
check("LK kill", last()[1] == "END" and last()[2] == 856 and last()[6] == 1)
check("not in progress", not lib:IsEncounterInProgress())
mock.fire("PLAYER_REGEN_DISABLED")
check("no re-pull right after kill", #log == 2)

-- wipe
reset()
mock.units.raid1.combat = true
mock.units.raid1target = { guid = mock.guid(36612), combat = true }
mock.fire("PLAYER_REGEN_DISABLED")
check("Marrowgar start", last()[2] == 845)
mock.advance(10)
check("still fighting", #log == 1)
mock.units.raid1.combat = false
mock.advance(4)
check("wipe not confirmed yet", #log == 1)
mock.advance(6)
check("Marrowgar wipe", last()[1] == "END" and last()[2] == 845 and last()[6] == 0)

-- friendly target ignored, player target ignored
reset()
mock.units.raid1target = { guid = mock.guid(36612), combat = true, friend = false, player = true }
mock.fire("PLAYER_REGEN_DISABLED")
mock.advance(3)
check("player-controlled unit does not pull", #log == 0)

-- IEEU pull + yell kill (Horde)
reset()
mock.units.raid1.combat = true
mock.units.boss1 = { guid = mock.guid(37540), combat = true }
mock.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT")
check("Gunship start via IEEU", last()[2] == 847)
mock.fire("CHAT_MSG_MONSTER_YELL", find(847).killMsgs.enUS[1], "Muradin")
check("Gunship kill via yell", last()[1] == "END" and last()[2] == 847 and last()[6] == 1)

-- multi mob kill
reset()
mock.units.raid1.combat = true
mock.units.boss1 = { guid = mock.guid(37970), combat = true }
mock.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT")
check("BPC start", last()[2] == 852)
mock.died(37970)
mock.died(37972)
check("BPC not done after 2", last()[1] == "START")
mock.died(37973)
check("BPC kill after 3", last()[1] == "END" and last()[6] == 1)

-- yell pull in another zone
reset()
mock.zone = 530
mock.instance = { "Ulduar", "raid", 1, "", 10, 0, false }
mock.fire("ZONE_CHANGED_NEW_AREA")
mock.advance(1.5)
check("zone 530 active", lib.zone == 530)
mock.units.raid1.combat = true
mock.fire("CHAT_MSG_MONSTER_YELL", find(757).pullMsgs.enUS[1], "Algalon")
check("Algalon yell pull", last()[1] == "START" and last()[2] == 757 and last()[4] == 175)
mock.fire("CHAT_MSG_MONSTER_YELL", find(757).killMsgs.enUS[1], "Algalon")
check("Algalon yell kill", last()[1] == "END" and last()[6] == 1)

-- Warmane: Algalon pulled by combat (merged combat_yell)
reset()
mock.advance(11) -- no re-pull within 10s of a kill
mock.units.raid1.combat = true
mock.units.raid1target = { guid = mock.guid(32871), combat = true }
mock.fire("PLAYER_REGEN_DISABLED")
check("Algalon combat pull", last()[1] == "START" and last()[2] == 757)
lib:Simulate(757)

-- kill sets: Halazzi has a different creature id on AC and Warmane
for _, cid in ipairs({ 24144, 23577 }) do
	reset()
	mock.zone = 782
	mock.instance = { "Zul'Aman", "raid", 1, "", 10, 0, false }
	mock.fire("ZONE_CHANGED_NEW_AREA")
	mock.advance(1.5)
	mock.units.raid1.combat = true
	mock.units.raid1target = { guid = mock.guid(cid), combat = true }
	mock.fire("PLAYER_REGEN_DISABLED")
	check("Halazzi " .. cid .. " start", last()[1] == "START" and last()[2] == 1192)
	mock.died(cid)
	check("Halazzi " .. cid .. " kill", last()[1] == "END" and last()[6] == 1)
	mock.advance(11)
end
mock.zone = 530
mock.instance = { "Ulduar", "raid", 1, "", 10, 0, false }
mock.fire("ZONE_CHANGED_NEW_AREA")
mock.advance(1.5)

-- ICC boss ignored outside ICC
reset()
mock.units.raid1.combat = true
mock.units.raid1target = { guid = mock.guid(36597), combat = true }
mock.fire("PLAYER_REGEN_DISABLED")
mock.advance(3)
check("other zone bosses ignored", #log == 0)

-- outside instance: nothing registered
mock.zone = 1
mock.instance = { "", "none", 0, "", 0, 0, false }
mock.fire("ZONE_CHANGED_NEW_AREA")
mock.advance(1.5)
check("events off outside", not lib.frame.events.COMBAT_LOG_EVENT_UNFILTERED)

-- data sanity
local n = 0
for _, e in ipairs(lib.encounters) do
	n = n + 1
	assert(e.mod and e.pull, "bad entry")
end
check("encounters loaded (" .. n .. ")", n > 400)

print(failed == 0 and "ALL PASSED" or (failed .. " FAILED"))
TEST_FAILED = failed

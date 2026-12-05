-- minimal 3.3.5a API mock for LibEncounter tests
unpack = unpack or table.unpack
strmatch, strfind, strsub, tinsert, tremove, wipe = string.match, string.find, string.sub, table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end return t end
local now = 0
function GetTime() return now end

local frames = {}
function CreateFrame()
	local f = { events = {}, scripts = {}, shown = true }
	function f:RegisterEvent(e) self.events[e] = true end
	function f:UnregisterEvent(e) self.events[e] = nil end
	function f:UnregisterAllEvents() self.events = {} end
	function f:SetScript(k, fn) self.scripts[k] = fn end
	function f:HookScript(k, fn) self.scripts[k] = fn end
	function f:Show() self.shown = true end
	function f:Hide() self.shown = false end
	function f:IsShown() return self.shown end
	frames[#frames + 1] = f
	return f
end
WorldMapFrame = CreateFrame()
WorldMapFrame:Hide()

function geterrorhandler() return function(e) error(e) end end
function print(...) io.write(table.concat({ ... }, " "), "\n") end

mock = { units = {}, zone = 605, instance = { "Icecrown Citadel", "raid", 2, "", 25, 1, true }, raid = 0, party = 0, locale = "enUS" }
function GetLocale() return mock.locale end
function IsLoggedIn() return false end
function SetMapToCurrentZone() end
function GetCurrentMapAreaID() return mock.zone end
function GetCurrentMapContinent() return 1 end
function GetInstanceInfo() return unpack(mock.instance) end
function IsInInstance() return mock.instance[2] ~= "none", mock.instance[2] end
function GetNumRaidMembers() return mock.raid end
function GetNumPartyMembers() return mock.party end
local function u(unit) return mock.units[unit] or {} end
function UnitGUID(unit) return u(unit).guid end
function UnitExists(unit) return u(unit).guid ~= nil end
function UnitAffectingCombat(unit) return u(unit).combat or false end
function UnitIsDeadOrGhost(unit) return u(unit).dead or false end
function UnitIsFriend(_, unit) return u(unit).friend or false end
function UnitInVehicle() return false end
function UnitPlayerOrPetInRaid(unit) return u(unit).player or false end
function UnitPlayerOrPetInParty(unit) return u(unit).player or false end

function mock.guid(cid) return ("0xF1300%05X000001"):format(cid) end
function mock.fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end
function mock.advance(sec)
	local target = now + sec
	while now < target do
		now = now + 0.1
		for _, f in ipairs(frames) do
			if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.1) end
		end
	end
end
function mock.died(cid) mock.fire("COMBAT_LOG_EVENT_UNFILTERED", now, "UNIT_DIED", nil, nil, 0, mock.guid(cid), "x", 0) end

# LibEncounter-1.0

Boss encounter detection for WoW 3.3.5a (AzerothCore/ChromieCraft and Warmane) without a boss mod. Fires the retail-style
`ENCOUNTER_START` / `ENCOUNTER_END` callbacks, so addons like WeakAuras do not need DBM
to know when a boss fight starts and ends.

Detection mirrors DBM-Core: pull by combat (raid targets, `boss1-4`, focus,
`INSTANCE_ENCOUNTER_ENGAGE_UNIT`), by yell/emote, kill by boss death or kill yell, and
wipe when nobody in the group is alive and in combat.

## Usage

```lua
local LE = LibStub("LibEncounter-1.0")

LE.RegisterCallback(self, "ENCOUNTER_START", function(event, encounterID, name, difficultyID, groupSize, key) end)
LE.RegisterCallback(self, "ENCOUNTER_END", function(event, encounterID, name, difficultyID, groupSize, success, key) end)

LE:IsEncounterInProgress()
LE:GetCurrentEncounter() -- id, name, difficultyID, groupSize, startTime, key
LE:GetEncounterName(id)
```

- `encounterID`: DungeonEncounter ID (same IDs WeakAuras lists), `0` if DBM has none.
- `difficultyID` / `groupSize`: same values `DBM:GetCurrentDifficulty()` / `DBM:GetGroupSize()` return.
- `key`: the DBM mod name, unique even where encounter IDs are shared (Karazhan Opera).

Embed with `Libs\LibStub`, `Libs\CallbackHandler-1.0` and `lib.xml`.

Testing in game: `/run LibStub("LibEncounter-1.0").debug = true`,
`/run LibStub("LibEncounter-1.0"):Simulate(856)` (call again to end).

## Data

`Encounters.lua` is generated from DBM-Chromiecraft and DBM-Warmane modules, do not edit it:

```
python tools/extract_dbm.py <path to DBM-Chromiecraft> <path to DBM-Warmane>
```

The first repo is the base. Others add pull types (combat + yell), pull/kill messages,
missing encounter IDs and longer wipe times. A boss with entirely different creature IDs
on the other server gets an alternative kill set.

`tools/report.txt` lists encounters that need a look (yell pulls, kill yells, missing
translations, missing encounter IDs). Missing `SetEncounterID`s can be patched via
`EID_OVERRIDES` in the script, better fix them in DBM.

## Tests

```
pip install lupa
python tests/run_tests.py
```

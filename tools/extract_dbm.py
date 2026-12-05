import os, re, sys, json
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
ROOTS = sys.argv[1:]  # first one is the base, others are merged in
OUT_LUA = os.path.join(HERE, "..", "Encounters.lua")
OUT_REPORT = os.path.join(HERE, "report.txt")
CORE = os.path.join(HERE, "..", "LibEncounter-1.0.lua")

# DBM mods lacking SetEncounterID that WA lists (DungeonEncounter ids)
EID_OVERRIDES = {}

# duplicates of other addons or custom events the lib cannot detect
SKIP_ADDONS = {"DBM-VanillaNaxx"}
SKIP_MODS = {"WarmaneTowerDefense"}

# flags LibEncounter-1.0.lua reads, the rest only go to the report
LIB_FLAGS = {"noFriendlyEngagement", "noMultiBoss", "noRegenDetection", "noIEEUDetection", "noBossDeathKill", "noCombatInVehicle"}

LOCALES = {"en": "enUS", "de": "deDE", "fr": "frFR", "es": "esES", "mx": "esMX",
           "ru": "ruRU", "kr": "koKR", "cn": "zhCN", "tw": "zhTW"}

STR = r'"(?:[^"\\]|\\.)*"|\'(?:[^\'\\]|\\.)*\''


def strip_comments(src):
    out = []
    for line in src.split("\n"):
        # drop -- comments that are not inside strings (good enough for module headers)
        res, q, i = "", None, 0
        while i < len(line):
            c = line[i]
            if q:
                res += c
                if c == "\\" and i + 1 < len(line):
                    res += line[i + 1]; i += 2; continue
                if c == q: q = None
            elif c in "\"'":
                q = c; res += c
            elif line.startswith("--", i):
                break
            else:
                res += c
            i += 1
        out.append(res)
    return "\n".join(out)


def split_args(s):
    args, depth, cur, q, i = [], 0, "", None, 0
    while i < len(s):
        c = s[i]
        if q:
            cur += c
            if c == "\\":
                cur += s[i + 1]; i += 2; continue
            if c == q: q = None
        elif c in "\"'":
            q = c; cur += c
        elif c in "({":
            depth += 1; cur += c
        elif c in ")}":
            depth -= 1; cur += c
        elif c == "," and depth == 0:
            args.append(cur.strip()); cur = ""
        else:
            cur += c
        i += 1
    if cur.strip(): args.append(cur.strip())
    return args


def calls(src, method):
    """yield (args_string, indented) for every mod:method(...)"""
    for m in re.finditer(r"^([ \t]*)mod:" + method + r"\(", src, re.M):
        i, depth, q = m.end(), 1, None
        while i < len(src) and depth:
            c = src[i]
            if q:
                if c == "\\": i += 2; continue
                if c == q: q = None
            elif c in "\"'": q = c
            elif c == "(": depth += 1
            elif c == ")": depth -= 1
            i += 1
        yield src[m.end():i - 1], bool(m.group(1))


def parse_toc(path):
    info = {"mapIds": [], "zone": None}
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            m = re.match(r"## X-DBM-Mod-MapID:\s*(.+)", line)
            if m: info["mapIds"] = [int(x) for x in re.findall(r"\d+", m.group(1))]
            m = re.match(r"## X-DBM-Mod-LoadZone:\s*(.+)", line)
            if m: info["zone"] = m.group(1).strip()
    return info


def parse_localizations(addon_dir):
    """{modName: {locale: {key: rawLuaLiteral}}}"""
    res = defaultdict(lambda: defaultdict(dict))
    for fn in os.listdir(addon_dir):
        m = re.match(r"localization\.(\w+)\.lua$", fn)
        if not m or m.group(1) not in LOCALES: continue
        loc = LOCALES[m.group(1)]
        src = strip_comments(open(os.path.join(addon_dir, fn), encoding="utf-8", errors="replace").read())
        parts = re.split(r'L\s*=\s*DBM:GetModLocalization\(\s*("[^"]*"|\'[^\']*\'|\d+)\s*\)', src)
        for i in range(1, len(parts), 2):
            name = parts[i].strip("\"'")
            body = parts[i + 1]
            for km in re.finditer(r"(?:\[\s*\"(\w+)\"\s*\]|\b(\w+))\s*=\s*(" + STR + ")", body):
                res[name][loc][km.group(1) or km.group(2)] = km.group(3)
    return res


def resolve(tok, locs):
    """return ('num', n) | ('str', {loc: lit}) | ('raw', tok)"""
    tok = tok.strip()
    if re.fullmatch(r"\d+", tok): return ("num", int(tok))
    if re.fullmatch(STR, tok): return ("str", {"enUS": tok})
    m = re.fullmatch(r"L\.(\w+)", tok)
    if m:
        d = {loc: kv[m.group(1)] for loc, kv in locs.items() if m.group(1) in kv}
        return ("str", d) if d else ("raw", tok)
    return ("raw", tok)


def collect(root):
    mods = []
    for addon in sorted(os.listdir(root)):
        adir = os.path.join(root, addon)
        toc = os.path.join(adir, addon + ".toc")
        if not addon.startswith("DBM-") or not os.path.isfile(toc) or addon in ("DBM-Core", "DBM-GUI") or addon in SKIP_ADDONS:
            continue
        tocinfo = parse_toc(toc)
        locs = parse_localizations(adir)
        for dp, _, files in os.walk(adir):
            for fn in sorted(files):
                if not fn.endswith(".lua") or fn.startswith("localization"): continue
                path = os.path.join(dp, fn)
                src = strip_comments(open(path, encoding="utf-8", errors="replace").read())
                nm = re.search(r'DBM:NewMod\(\s*("[^"]*"|\'[^\']*\'|\d+)', src)
                if not nm: continue
                name = nm.group(1).strip("\"'")
                if name in SKIP_MODS: continue
                rel = os.path.relpath(path, root).replace("\\", "/")
                modlocs = locs.get(name, {})
                d = {"mod": name, "addon": addon, "file": rel, "zones": tocinfo["mapIds"], "flags": [], "unresolved": []}
                if re.search(r"mod\.isTrashMod\s*=\s*true", src): d["flags"].append("trash")
                if re.search(r"mod\.noBossDeathKill\s*=\s*true", src): d["flags"].append("noBossDeathKill")

                cond = []
                for a, ind in calls(src, "SetCreatureID"):
                    ids = [int(x) for x in re.findall(r"\d+", a)]
                    if ind: cond.append(ids)
                    elif "mobs" in d: d["flags"].append("duplicateCreatureID")  # e.g. SetCreatureID used for SetEncounterID
                    else: d["mobs"] = ids
                if cond:
                    # DBM pattern: if UnitFactionGroup("player") == "Alliance" then ... else ... end
                    if len(cond) != 2 or not re.search(r'== "Alliance" then', src):
                        raise SystemExit("unexpected conditional SetCreatureID in " + path)
                    d["mobsAlliance"], d["mobsHorde"] = cond
                    d["mobs"] = sorted(set(cond[0] + cond[1]))
                for a, _ in calls(src, "SetEncounterID"):
                    ids = re.findall(r"\d+", a)
                    if ids: d["eid"] = int(ids[0])
                if "eid" not in d and name in EID_OVERRIDES: d["eid"] = EID_OVERRIDES[name]
                for a, _ in calls(src, "SetMainBossID"):
                    d["mainBoss"] = int(re.findall(r"\d+", a)[0])
                for meth, key in (("SetWipeTime", "wipeTime"), ("SetMinCombatTime", "minCombatTime"), ("SetReCombatTime", "reCombatTime")):
                    for a, _ in calls(src, meth):
                        m = re.match(r"\s*([\d.]+)", a)
                        if m: d[key] = float(m.group(1))
                for meth, flag in (("DisableFriendlyDetection", "noFriendlyEngagement"), ("DisableMultiBossPulls", "noMultiBoss"),
                                   ("DisableRegenDetection", "noRegenDetection"), ("DisableIEEUCombatDetection", "noIEEUDetection")):
                    if list(calls(src, meth)): d["flags"].append(flag)
                for a, _ in calls(src, "SetDetectCombatInVehicle"):
                    if a.strip() == "false": d["flags"].append("noCombatInVehicle")
                d["names"] = {loc: kv["name"] for loc, kv in modlocs.items() if "name" in kv}
                for meth, zkey in (("SetZone", "zones"),):
                    for a, _ in calls(src, meth):
                        a = a.strip()
                        if "DBM_DISABLE_ZONE_DETECTION" in a: d["zones"] = []; d["flags"].append("noZone")
                        elif a: d["zones"] = [int(x) for x in re.findall(r"\d+", a)]

                rc = list(calls(src, "RegisterCombat"))
                if not rc: continue
                if len(rc) > 1: d["flags"].append("multipleRegisterCombat")
                args = split_args(rc[-1][0])
                d["pull"] = args[0].strip("\"'").lower() if args else "combat"
                msgs = []
                for t in args[1:]:
                    kind, v = resolve(t, modlocs)
                    if kind == "num":
                        d.setdefault("pullMobs", []).append(v)
                    elif kind == "str":
                        msgs.append(v)
                    else:
                        d["unresolved"].append("pull:" + t)
                if msgs: d["pullMsgs"] = msgs

                for a, ind in calls(src, "RegisterKill"):
                    args = split_args(a)
                    kt = args[0].strip("\"'")
                    if ind: d["flags"].append("conditionalKill")
                    if kt == "kill":
                        ids = [int(x) for x in args[1:] if re.fullmatch(r"\d+", x)]
                        if ids: d["killMobs"] = sorted(set(d.get("killMobs", []) + ids))
                    else:
                        d["killType"] = kt
                        for t in args[1:]:
                            kind, v = resolve(t, modlocs)
                            if kind == "str": d.setdefault("killMsgs", []).append(v)
                            else: d["unresolved"].append("kill:" + t)
                d["flags"] = sorted(set(d["flags"]))
                mods.append(d)
    return mods


def kill_set(d):
    return sorted(d.get("killMobs") or d.get("mobs") or [])


def union_msgs(a, b):
    out = list(a or [])
    seen = {tuple(sorted(m.items())) for m in out}
    for m in b or []:
        if tuple(sorted(m.items())) not in seen: out.append(m)
    return out


def merge_pull(ta, tb):
    if ta == tb: return ta
    combat = "combat" in ta or "combat" in tb
    msg = [t.replace("combat_", "").replace("combat", "") for t in (ta, tb)]
    msg = [m for m in msg if m]
    if len(set(msg)) > 1: return ta  # yell vs emote: keep base
    if not msg: return "combat"
    return ("combat_" + msg[0]) if combat else msg[0]


def merge(a, b, src):
    notes = []
    if "eid" not in a and "eid" in b:
        a["eid"] = b["eid"]; notes.append("eid %d" % b["eid"])
    faction = a.get("mobsAlliance") or b.get("mobsAlliance")
    sa, sb = kill_set(a), kill_set(b)
    known = set(a.get("mobs", [])) | set(sa)
    extra = [m for m in b.get("mobs", []) if m not in a.get("mobs", [])]
    if extra and not faction:
        a["mobs"] = a.get("mobs", []) + extra; notes.append("mobs +%s" % extra)
        if sb and set(sb).isdisjoint(known):
            # different creature for the same boss on the other server: either set dead = kill
            a["killSets"] = [sa, sb]; notes.append("killSets %s" % a["killSets"])
        elif sa:
            a["killMobs"] = sa  # keep base kill rule although mobs grew
    pull = merge_pull(a["pull"], b["pull"])
    if pull != a["pull"]:
        notes.append("pull %s+%s -> %s" % (a["pull"], b["pull"], pull)); a["pull"] = pull
    for k in ("pullMsgs", "killMsgs"):
        u = union_msgs(a.get(k), b.get(k))
        if len(u) > len(a.get(k, [])):
            notes.append("%s +%d" % (k, len(u) - len(a.get(k, [])))); a[k] = u
    if b.get("killType") and a.get("killType") not in (None, b["killType"]):
        notes.append("CONFLICT killType %s/%s" % (a["killType"], b["killType"]))
    elif b.get("killType") and not a.get("killType"):
        a["killType"] = b["killType"]
    for k in ("wipeTime", "minCombatTime", "reCombatTime"):
        if b.get(k, 0) > a.get(k, 0):
            notes.append("%s %g->%g" % (k, a.get(k, 0), b[k])); a[k] = b[k]
    for z in b.get("zones", []):
        if z not in a.get("zones", []): a["zones"] = a.get("zones", []) + [z]
    for loc, n in b.get("names", {}).items(): a["names"].setdefault(loc, n)
    a["flags"] = sorted(set(a["flags"]) | (set(b["flags"]) - {"multipleRegisterCombat", "conditionalKill", "duplicateCreatureID"}))
    if notes: a.setdefault("merged", []).append("%s: %s" % (src, "; ".join(notes)))


def main():
    mods = collect(ROOTS[0])
    byname = {d["mod"]: d for d in mods}
    for root in ROOTS[1:]:
        src = os.path.basename(os.path.normpath(root))
        for d in collect(root):
            if d["mod"] in byname:
                merge(byname[d["mod"]], d, src)
            else:
                d["merged"] = ["only in " + src]
                d["file"] = src + ":" + d["file"]
                mods.append(d); byname[d["mod"]] = d
    write_lua(mods)
    write_report(mods)


def lua_str_list(msgs):
    # msgs: [{loc: literal}] -> { enUS = {lit, lit}, deDE = {...} }
    by = defaultdict(list)
    for m in msgs:
        for loc, lit in m.items():
            if lit not in by[loc]: by[loc].append(lit)
    return "{ " + ", ".join("%s = { %s }" % (loc, ", ".join(v)) for loc, v in sorted(by.items())) + " }"


def write_lua(mods):
    ver = re.search(r"DATA_VERSION\s*=\s*(\d+)", open(CORE, encoding="utf-8").read()).group(1)
    L = ["-- generated from %s by tools/extract_dbm.py, do not edit" % ", ".join(os.path.basename(os.path.normpath(r)) for r in ROOTS),
         "local lib = LibStub and LibStub(\"LibEncounter-1.0\", true)",
         "if not lib or lib.DATA_VERSION ~= %s then return end" % ver, "", "lib.encounters = {"]
    for d in mods:
        if "trash" in d["flags"]: continue
        f = ["id = %d" % d.get("eid", 0), 'mod = "%s"' % d["mod"]]
        if d.get("names"): f.append("names = { %s }" % ", ".join("%s = %s" % kv for kv in sorted(d["names"].items())))
        if d.get("zones"): f.append("zones = { %s }" % ", ".join(map(str, d["zones"])))
        if d.get("mobs"): f.append("mobs = { %s }" % ", ".join(map(str, d["mobs"])))
        for k in ("mobsAlliance", "mobsHorde"):
            if d.get(k): f.append("%s = { %s }" % (k, ", ".join(map(str, d[k]))))
        f.append('pull = "%s"' % d["pull"])
        if d.get("pullMobs"): f.append("pullMobs = { %s }" % ", ".join(map(str, d["pullMobs"])))
        if d.get("pullMsgs"): f.append("pullMsgs = " + lua_str_list(d["pullMsgs"]))
        if d.get("killSets"): f.append("killSets = { %s }" % ", ".join("{ %s }" % ", ".join(map(str, ks)) for ks in d["killSets"]))
        elif d.get("killMobs"): f.append("killMobs = { %s }" % ", ".join(map(str, d["killMobs"])))
        if d.get("killType"): f.append('killType = "%s"' % d["killType"])
        if d.get("killMsgs"): f.append("killMsgs = " + lua_str_list(d["killMsgs"]))
        if d.get("mainBoss"): f.append("mainBoss = %d" % d["mainBoss"])
        for k in ("wipeTime", "minCombatTime", "reCombatTime"):
            if k in d: f.append("%s = %g" % (k, d[k]))
        for fl in d["flags"]:
            if fl in LIB_FLAGS: f.append("%s = true" % fl)
        L.append("  { %s }, -- %s" % (", ".join(f), d["file"]))
    L.append("}")
    open(OUT_LUA, "w", encoding="utf-8", newline="\n").write("\n".join(L) + "\n")


def write_report(mods):
    bosses = [d for d in mods if "trash" not in d["flags"]]
    r = []
    p = r.append
    p("Mods with RegisterCombat: %d (trash skipped: %d)" % (len(bosses), len(mods) - len(bosses)))
    p("With EncounterID: %d, without: %d" % (sum("eid" in d for d in bosses), sum("eid" not in d for d in bosses)))
    by = defaultdict(int)
    for d in bosses: by[d["pull"]] += 1
    p("Pull types: " + ", ".join("%s=%d" % kv for kv in sorted(by.items())))
    eids = defaultdict(list)
    for d in bosses:
        if "eid" in d: eids[d["eid"]].append(d["mod"])
    dup = {k: v for k, v in eids.items() if len(v) > 1}
    p("Duplicate EncounterIDs: %s" % (dup or "none"))
    p("")
    p("== Automatic (combat pull, death kill, no special flags) ==")
    auto = [d for d in bosses if d["pull"] == "combat" and not d.get("killType") and not d["unresolved"]
            and not set(d["flags"]) - {"noFriendlyEngagement"} and d.get("mobs") and not d.get("mobsAlliance")]
    p("count: %d" % len(auto))
    p("")
    p("== Needs review ==")
    for d in bosses:
        if d in auto: continue
        why = []
        if d["pull"] != "combat": why.append("pull=" + d["pull"] + "(%d msgs)" % len(d.get("pullMsgs", [])))
        if d.get("killType"): why.append("kill=" + d["killType"] + "(%d msgs)" % len(d.get("killMsgs", [])))
        if d["flags"]: why.append("flags=" + ",".join(d["flags"]))
        if d.get("mobsAlliance"): why.append("faction mobs")
        if d["unresolved"]: why.append("UNRESOLVED=" + ",".join(d["unresolved"]))
        if not d.get("mobs"): why.append("NO CREATURE ID")
        p("  %-28s eid=%-5s %-55s %s" % (d["mod"], d.get("eid", "-"), d["file"], "; ".join(why)))
    p("")
    p("== Merged from other sources ==")
    for d in bosses:
        for m in d.get("merged", []): p("  %-28s %s" % (d["mod"], m))
    p("")
    p("== Missing EncounterID ==")
    for d in bosses:
        if "eid" not in d: p("  %-28s %s" % (d["mod"], d["file"]))
    p("")
    p("== Locale coverage of pull/kill messages ==")
    for d in bosses:
        for k in ("pullMsgs", "killMsgs"):
            for m in d.get(k, []):
                missing = sorted(set(LOCALES.values()) - set(m))
                if missing: p("  %-28s %s missing %s" % (d["mod"], k, ",".join(missing)))
    open(OUT_REPORT, "w", encoding="utf-8", newline="\n").write("\n".join(r) + "\n")


main()

local TAG = "|cff33ff99Pocketwatch|r"
local ADDON_VERSION = GetAddOnMetadata("Pocketwatch", "Version") or "?"
local function Log(msg) DEFAULT_CHAT_FRAME:AddMessage(TAG .. " " .. msg) end
local function LogLoad(hint) Log("v" .. ADDON_VERSION .. " loaded." .. (hint and (" " .. hint) or "")) end

local WINDOW, MAX_ROWS = 30, 10 -- seconds of rolling average in combat; rows in the hover tooltip
local GAP = 3 -- seconds: a longer pause between two casts or attacks is idle time
local RATE = { "DPS", "HPS", "DTPS", "TPS", "Lead", "ETA" } -- the first four are stat slots with a tooltip; the last two only mean something in combat

-- absorb shields by spell id (Skada's list: potions, trinkets, items, boss shields, talents), the damage they soak is credited to their caster as healing
-- { prio: which soaks first when several are up, as the server does; only: the one damage school it covers; skip: the one it never covers; none: damage of this school is not credited at all }
local SHIELDS, PLAIN = {}, { 9 } -- PLAIN: one rule table shared by every shield without special rules
for _, id in ipairs({
    48707, 51052, 52286, 49497, 62606, 11426, 13031, 13032, 13033, 27134, 33405, 43038, 43039, 6143, 8461, 8462, 10177, 28609, 32796, 43012, 1463,
    8494, 8495, 10191, 10192, 10193, 27131, 43019, 43020, 543, 8457, 8458, 10223, 10225, 27128, 43010, 58597, 66233, 31230, 17, 592, 600, 3747, 6065,
    6066, 10898, 10899, 10900, 10901, 25217, 25218, 48065, 48066, 47509, 47511, 47515, 47753, 54704, 47788, 7812, 19438, 19440, 19441, 19442, 19443,
    27273, 47985, 47986, 6229, 11739, 11740, 28610, 47890, 47891, 25228, 29674, 29719, 29701, 28538, 28537, 28536, 28513, 28512, 28511, 7233, 7239,
    7242, 7245, 7254, 53915, 53914, 53913, 53911, 53910, 17548, 17546, 17545, 17544, 17543, 17549, 28527, 29432, 36481, 17252, 25750, 25747, 25746,
    23991, 30997, 31002, 30999, 30994, 31000, 23506, 12561, 31771, 21956, 29506, 4057, 4077, 39228, 27779, 11657, 10368, 37515, 42137, 26467, 26470,
    27539, 28810, 55019, 64413, 40322, 71586, 60218, 57350, 70845, 65874, 67257, 67256, 67258, 65858, 67260, 67259, 67261, 65686, 65684
}) do SHIELDS[id] = PLAIN end
local function Rule(rule, ...) for _, id in ipairs({ ... }) do SHIELDS[id] = rule end end
Rule({ 0 }, 28527)                                                      -- Fel Blossom
Rule({ 1 }, 47509, 47511, 47515, 47753, 54704)                          -- Divine Aegis
Rule({ 2 }, 11426, 13031, 13032, 13033, 27134, 33405, 43038, 43039)     -- Ice Barrier
Rule({ 3 }, 7812, 19438, 19440, 19441, 19442, 19443, 27273, 47985, 47986) -- Sacrifice
Rule({ 4, skip = 1 }, 48707)                                            -- Anti-Magic Shell: magic only
Rule({ 9, skip = 1 }, 51052, 49497, 62606)                              -- Anti-Magic Zone, Spell Deflection, Savage Defense
Rule({ 5 }, 52286)                                                      -- Will of the Necropolis
Rule({ 6 }, 66233)                                                      -- Ardent Defender
Rule({ 7 }, 71586)                                                      -- Hardened Skin
Rule({ 9, only = 4 }, 543, 8457, 8458, 10223, 10225, 27128, 43010)     -- Fire Ward
Rule({ 9, only = 16 }, 6143, 8461, 8462, 10177, 28609, 32796, 43012)    -- Frost Ward
Rule({ 9, only = 32 }, 6229, 11739, 11740, 28610, 47890, 47891)         -- Shadow Ward
Rule({ 9, none = 4 }, 65686)                                            -- Twin Val'kyr Light Essence: fire damage isn't credited
Rule({ 9, none = 32 }, 65684)                                           -- Dark Essence: shadow damage isn't credited

local THREAT, FRIENDLY = 4, 5 -- stat slots after damage, healing and damage taken (RATE and cfg.hide index 5 is Lead instead)
local roster, pets = {}, {} -- guid -> {name, class, unit} / guid -> owner guid
local miss = {} -- guid -> time of a failed owner lookup: the tooltip lookup is slow, so it is retried after 2s, not on every event
local marks = {} -- Mark of Blood: marked mob guid -> the Death Knight who gets credit for the heals it causes
local shields = {} -- victim guid -> spell id -> { caster guid, applied time, SHIELDS entry }
local buckets, ubuckets = { {}, {}, {} }, { {}, {}, {} } -- [slot][second] = amount / useful amount, for me only: feeds the in-combat rolling rate
local stat = { {}, {}, {}, {}, {} } -- [slot][guid] = { total, seconds hit, last second hit, useful total }: feeds the averages; also THREAT gained and FRIENDLY damage
local busy, mybusy = {}, {} -- activity (casting and attacking): guid -> { seconds, last second } / second -> true for me
local me, closed -- closed: hidden from the right-click menu until the next fight
local frozen = true -- 2s after combat the fight's numbers stop changing, so later heals and falls don't skew the averages
local setup = false -- /pw setup: the meter stays open for moving, showing sample data out of combat
local cfg -- settings of the active talent spec of this character: { hide, show, useful, ..., [frame name] = position }

---------------------------------------------------------------- roster
local function AddMember(u, p)
    local g = UnitGUID(u); if not g then return end
    roster[g] = { name = UnitName(u), class = select(2, UnitClass(u)), unit = u }
    if p and UnitExists(p) then pets[UnitGUID(p)] = g end
end

local function Scan()
    wipe(roster); wipe(pets); wipe(miss)
    local n = GetNumRaidMembers()
    if n > 0 then
        for i = 1, n do AddMember("raid" .. i, "raidpet" .. i) end
    else
        AddMember("player", "pet")
        for i = 1, GetNumPartyMembers() do AddMember("party" .. i, "partypet" .. i) end
    end
    me = UnitGUID("player")
    if not roster[me] then AddMember("player", "pet") end
end

-- in my group: a member, a pet, or anything the log flags as mine / party / raid (guardians, totems)
local GROUP = bit.bor(COMBATLOG_OBJECT_AFFILIATION_MINE, COMBATLOG_OBJECT_AFFILIATION_PARTY, COMBATLOG_OBJECT_AFFILIATION_RAID)

-- guardians/totems of other players aren't in any unit frame: their tooltip says "<Owner>'s Guardian"
local tip = CreateFrame("GameTooltip", "PocketwatchOwnerTip", nil, "GameTooltipTemplate")
local function TipOwner(g)
    tip:SetOwner(WorldFrame, "ANCHOR_NONE"); tip:ClearLines(); tip:SetHyperlink("unit:" .. g)
    local fs = PocketwatchOwnerTipTextLeft2
    local text = fs and fs:GetText(); if not text then return end
    -- the owner's name is somewhere in the line, whatever the locale words around it; the longest name wins ("Bob" vs "Bobby")
    local best, len = nil, 0
    for og, p in pairs(roster) do
        if #p.name > len and text:find(p.name, 1, true) then best, len = og, #p.name end
    end
    return best
end

local function Owner(g, flags)
    if roster[g] then return g end
    if pets[g] then return pets[g] end
    if not (g and flags and bit.band(flags, GROUP) > 0) then return end
    -- guardians/totems of ours aren't in any unit frame, but the log flags them as ours
    if bit.band(flags, COMBATLOG_OBJECT_AFFILIATION_MINE) > 0 then return me end
    local now = GetTime()
    if (miss[g] or -2) > now - 2 then return end
    local o = TipOwner(g)
    if o then pets[g] = o; miss[g] = nil else miss[g] = now end -- remembered until the next roster scan
    return o
end

---------------------------------------------------------------- data
-- amount counts everything (overkill, overheal); useful (default: amount) leaves those out
local function Add(m, g, amount, useful)
    if not g or amount <= 0 then return end
    useful = useful or amount
    local b = floor(GetTime())
    local s = stat[m][g]; if not s then s = { 0, 0, 0, 0 }; stat[m][g] = s end
    s[1] = s[1] + amount; s[4] = s[4] + useful
    if m == 3 and s[3] ~= b then s[3] = b; s[2] = s[2] + 1 end -- damage taken is timed by the seconds I was hit
    local t = g == me and buckets[m] -- only damage, healing and taken have a rolling rate here
    if t then
        local u = ubuckets[m]
        t[b] = (t[b] or 0) + amount; u[b] = (u[b] or 0) + useful
    end
end

-- activity comes from what a player does, not from what lands: DoT and HoT ticks, pets and procs don't count
-- the log has nothing during a long cast or channel, so the driver also polls for one (see OnUpdate)
local ACTIONS = { SPELL_CAST_START = true, SPELL_CAST_SUCCESS = true, SWING_DAMAGE = true, SWING_MISSED = true, RANGE_DAMAGE = true, RANGE_MISSED = true }
local function Act(g)
    local b = floor(GetTime())
    local a = busy[g]; if not a then a = { 0, -GAP - 1 }; busy[g] = a end
    if a[2] == b then return end
    for t = b - a[2] <= GAP and a[2] + 1 or b, b do -- a short pause (cast time, global cooldown, swing timer) is active too
        a[1] = a[1] + 1
        if g == me then mybusy[t] = true end
    end
    a[2] = b
end

local function Rate(m, useful) -- my rolling rate over the active seconds of the window: idle seconds don't count
    local t, u, sum, n, cutoff = buckets[m], ubuckets[m], 0, 0, floor(GetTime()) - WINDOW
    for b, v in pairs(t) do if b > cutoff then sum = sum + (useful and u[b] or v); if m == 3 then n = n + 1 end else t[b] = nil; u[b] = nil end end
    if m ~= 3 then for b in pairs(mybusy) do if b > cutoff then n = n + 1 else mybusy[b] = nil end end end
    return sum / max(1, n) -- no active second yet: 0 / 1
end

local function Avg(m, g, useful) -- average over active seconds, and the total it comes from
    local s = stat[m][g]; if not s then return 0, 0 end
    local total = s[useful and 4 or 1]
    local n = m == 3 and s[2] or busy[g] and busy[g][1] or 0 -- no cast or attack seen: no time, 0
    return n > 0 and total / n or 0, total
end

-- Threat has no log event: once a second, everyone's threat on my target is stored for WINDOW seconds
local hist, last, tguid, tacc = {}, {}, nil, 0 -- hist[guid][second] = threat; last[guid] = previous sample, for the average
local function SampleThreat(dt)
    tacc = tacc + dt; if tacc < 1 then return end
    tacc = 0
    local g = UnitGUID("target")
    if g ~= tguid then tguid = g; wipe(hist); wipe(last) end -- new target: old values are not comparable
    if not g or not UnitCanAttack("player", "target") then return end
    local b = floor(GetTime())
    for guid, p in pairs(roster) do
        local h = hist[guid]; if not h then h = {}; hist[guid] = h end
        local v = select(5, UnitDetailedThreatSituation(p.unit, "target"))
        if v and last[guid] then Add(THREAT, guid, v - last[guid]) end -- only gains count; a missing reading is skipped, not read as 0
        last[guid] = v
        h[b] = v or 0
        for k in pairs(h) do if k <= b - WINDOW then h[k] = nil end end
    end
end

local function ThreatRate(g) -- threat per second over the stored samples
    local h, lo, hi = hist[g]
    if not h then return 0 end
    for k in pairs(h) do
        if not lo or k < lo then lo = k end
        if not hi or k > hi then hi = k end
    end
    return hi and hi > lo and (h[hi] - h[lo]) / (hi - lo) or 0
end

-- lead: my threat minus the highest in the group (+ I am on top, - someone, the tank, is ahead)
-- eta: seconds until the gap closes at the current rates (someone catches me, or I catch the top), nil if it is not closing
local others = {} -- scratch for Lead, reused so the 5 Hz refresh allocates nothing
local function Lead()
    if not UnitExists("target") or not UnitCanAttack("player", "target") then return end
    local mine = select(5, UnitDetailedThreatSituation("player", "target")) or 0
    local top, topG = nil, nil
    wipe(others)
    for g, p in pairs(roster) do
        if g ~= me then
            local v = select(5, UnitDetailedThreatSituation(p.unit, "target")) or 0
            others[g] = v
            if not top or v > top then top, topG = v, g end
        end
    end
    if not top then return end
    if mine == 0 and top == 0 then return end
    local myRate, eta = ThreatRate(me)
    if mine >= top then
        for g, v in pairs(others) do
            local closing = ThreatRate(g) - myRate
            if closing > 0 then eta = min(eta or 1e9, (mine - v) / closing) end
        end
    else
        local closing = myRate - ThreatRate(topG)
        if closing > 0 then eta = (top - mine) / closing end
    end
    return mine - top, eta
end

local function Mine(g, flags) return roster[g] or pets[g] or (flags and bit.band(flags, GROUP) > 0) end

-- damage that a shield on the victim soaked goes to the caster of the shield that takes it first
local function Soak(dg, n, school)
    local t = shields[dg]; if not t then return end
    local best, now = nil, GetTime()
    for id, s in pairs(t) do
        local r = s[3]
        if s.gone and now - s.gone > 0.1 then t[id] = nil -- the removal can be logged just before the hit that broke the shield: it stays valid for 0.1s
        elseif r.none == school then return
        elseif not (r.only and school ~= r.only or r.skip and school == r.skip) then
            if not best or r[1] < best[3][1] or r[1] == best[3][1] and s[2] < best[2] then best = s end
        end
    end
    -- shortcut: a hit that breaks one shield and eats into the next is credited whole to the first, as the log gives no shield sizes
    if best then Add(2, best[1], n) end -- no shield claims it (e.g. passive talents, which have no aura): not credited to anyone
end

-- shields already up when the fight starts: read them off the group's buffs (casters outside the group are not credited)
local function ScanShields()
    for g, p in pairs(roster) do
        for i = 1, 40 do
            local name, _, _, _, _, _, _, caster, _, _, id = UnitBuff(p.unit, i)
            if not name then break end
            local r = SHIELDS[id]
            if r then
                local t = shields[g]; if not t then t = {}; shields[g] = t end
                if not t[id] then t[id] = { caster and Owner(UnitGUID(caster)), GetTime(), r } end
            end
        end
    end
end

-- arg layout: swing amount/overkill/absorbed = a1/a2/a6, spell damage = a4/a5/a9 (school a3), environmental = a2/a3/a7 (school a4), heal amount/overheal = a4/a5
local function Dmg(sg, sf, dg, df, school, amount, overkill, absorbed)
    if frozen then return end
    amount, absorbed = amount or 0, absorbed or 0
    local o = Owner(sg, sf)
    overkill = overkill and overkill > 0 and overkill or 0
    if not Mine(dg, df) then Add(1, o, amount, amount - overkill); return end
    if o then Add(FRIENDLY, o, amount); Add(1, o, amount, 0) end -- friendly fire, even on myself: also in its own statistic, counted as damage (not useful) and as damage taken
    if roster[dg] then Add(3, dg, amount + absorbed, amount + absorbed - overkill) end
    if absorbed > 0 then Soak(dg, absorbed, school or 1) end
end

-- combat log handlers by event, called with sg, sn, sf, dg, dn, df, a1..a9 (every raid event passes through here: one lookup, no chain)
local function OnSwing(sg, _, sf, dg, _, df, a1, a2, _, _, _, a6) Dmg(sg, sf, dg, df, 1, a1, a2, a6) end
local function OnSpellDamage(sg, _, sf, dg, _, df, _, _, a3, a4, a5, _, _, _, a9) Dmg(sg, sf, dg, df, a3, a4, a5, a9) end
local function OnEnvironment(sg, _, sf, dg, _, df, _, a2, a3, a4, _, _, a7) Dmg(sg, sf, dg, df, a4, a2, a3, a7) end
local function OnHeal(sg, _, sf, _, _, _, a1, _, _, a4, a5)
    if frozen then return end
    Add(2, Owner(sg, sf) or a1 == 50424 and marks[sg] or nil, a4, a4 - (a5 or 0)) -- 50424: Mark of Blood heals the mob's target
end
local function OnAura(sg, _, sf, dg, _, df, a1)
    if a1 == 49005 then marks[dg] = Owner(sg, sf); return end -- Mark of Blood
    local r = SHIELDS[a1]; if not (r and Mine(dg, df)) then return end
    local t = shields[dg]; if not t then t = {}; shields[dg] = t end
    local s = t[a1]; if not s then s = { nil, GetTime(), r }; t[a1] = s end
    s.gone = nil
    s[1] = Owner(sg, sf) -- nil if not ours: the shield still soaks, but nobody here is credited
end
local function OnAuraRemoved(_, _, _, dg, _, _, a1)
    if a1 == 49005 then marks[dg] = nil; return end
    local s = shields[dg] and shields[dg][a1]; if s then s.gone = GetTime() end
end
local CLEU = {
    SWING_DAMAGE = OnSwing,
    SPELL_DAMAGE = OnSpellDamage, RANGE_DAMAGE = OnSpellDamage, SPELL_PERIODIC_DAMAGE = OnSpellDamage, DAMAGE_SHIELD = OnSpellDamage,
    DAMAGE_SPLIT = OnSpellDamage, SPELL_BUILDING_DAMAGE = OnSpellDamage,
    ENVIRONMENTAL_DAMAGE = OnEnvironment,
    SPELL_HEAL = OnHeal, SPELL_PERIODIC_HEAL = OnHeal,
    SPELL_AURA_APPLIED = OnAura, SPELL_AURA_REFRESH = OnAura, SPELL_AURA_REMOVED = OnAuraRemoved,
}

---------------------------------------------------------------- UI: stock tooltip frame and fonts
local PAD = 8

local DEFAULT = {}
local function Frame(name, x, y, width, height)
    local w = CreateFrame("Frame", name, UIParent)
    w:SetSize(width, height)
    w:SetPoint("CENTER", x, y)
    DEFAULT[name] = { "CENTER", x, y }
    w:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    w:SetBackdropColor(TOOLTIP_DEFAULT_BACKGROUND_COLOR.r, TOOLTIP_DEFAULT_BACKGROUND_COLOR.g, TOOLTIP_DEFAULT_BACKGROUND_COLOR.b)
    w:SetBackdropBorderColor(TOOLTIP_DEFAULT_COLOR.r, TOOLTIP_DEFAULT_COLOR.g, TOOLTIP_DEFAULT_COLOR.b)
    w:SetMovable(true); w:EnableMouse(true); w:RegisterForDrag("LeftButton")
    w:SetClampedToScreen(true); w:Hide()
    w:SetScript("OnDragStart", function(self) if setup then self:StartMoving() end end)
    w:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, _, px, py = self:GetPoint()
        cfg[name] = { p, px, py }
    end)
    return w
end

-- me only: rolling rates in combat, the fight's averages after it
local CELL = 44
local live = Frame("PocketwatchLive", 0, -120, 6 * CELL + 2 * PAD, 38)
local cells, caps = {}, {}
for i = 1, 6 do
    cells[i] = live:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    caps[i] = live:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    caps[i]:SetText(RATE[i])
end
local Scale -- ("num"/"lbl") -> how much bigger than the default the chosen font size is; defined with the fonts
local order, cellW = {}, CELL -- visible columns left to right and their width, to find the hovered one
local function LayoutLive() -- only the numbers I chose to show, packed left, window shrinks to fit
    local n = 0
    cellW = CELL * max(Scale("num"), Scale("lbl")) -- columns grow with the text
    wipe(order)
    for i = 1, 6 do
        if cfg.hide[i] then cells[i]:Hide(); caps[i]:Hide()
        else
            n = n + 1; order[n] = i
            cells[i]:ClearAllPoints(); cells[i]:SetPoint("TOP", live, "TOPLEFT", PAD + (n - .5) * cellW, -PAD)
            caps[i]:ClearAllPoints(); caps[i]:SetPoint("BOTTOM", live, "BOTTOMLEFT", PAD + (n - .5) * cellW, PAD) -- pinned to the bottom: same margin as the top
            cells[i]:Show(); caps[i]:Show()
        end
    end
    live:SetWidth(max(n, 1) * cellW + 2 * PAD)
    -- rows are pinned top and bottom, so any error in this estimate only widens the gap between them
    live:SetHeight(2 * PAD + 1.05 * (select(2, cells[1]:GetFont()) + select(2, caps[1]:GetFont())))
end

local function Fmt(v) return v >= 1e6 and format("%.2fm", v / 1e6) or v >= 1e3 and format("%.1fk", v / 1e3) or format("%d", v) end

local function Put(fs, text) if fs.last ~= text then fs.last = text; fs:SetText(text) end end -- SetText only when it changed

local SAMPLE_LIVE = { "12.3k", "8.1k", "4.2k", "9.8k", "+1.2k", "+12s" }

local function Color(i, c) if cells[i].color ~= c then cells[i].color = c; cells[i]:SetTextColor(c.r, c.g, c.b) end end

local AVG = { "DMG", "HEAL", "TKN", "THRT" } -- captions while the numbers are the fight's averages

local function RefreshLive(combat)
    local hide = cfg.hide
    local dummy = setup and not combat
    local names = (combat or dummy) and RATE or AVG
    for i = 1, 4 do Put(caps[i], names[i]) end
    if dummy then
        for i, t in ipairs(SAMPLE_LIVE) do Put(cells[i], t) end
        Color(5, GREEN_FONT_COLOR)
        return
    end
    if not combat then -- the fight's averages
        for i = 1, 4 do if not hide[i] then Put(cells[i], Fmt(Avg(i, me, cfg.useful))) end end
        Color(5, HIGHLIGHT_FONT_COLOR); Put(cells[5], "--"); Put(cells[6], "--")
        return
    end
    for i = 1, 3 do if not hide[i] then Put(cells[i], Fmt(Rate(i, cfg.useful))) end end
    if not hide[4] then Put(cells[4], Fmt(max(ThreatRate(me), 0))) end
    if hide[5] and hide[6] then return end
    local lead, eta = Lead()
    local c = not lead and HIGHLIGHT_FONT_COLOR or lead >= 0 and GREEN_FONT_COLOR or RED_FONT_COLOR
    Color(5, c)
    Put(cells[5], lead and (lead >= 0 and "+" or "-") .. Fmt(abs(lead)) or "--")
    Put(cells[6], eta and eta < 100 and format("%s%ds", lead >= 0 and "+" or "-", eta) or "--") -- same sign as Lead: + I am on top, - someone is ahead
end

-- the fight goes on while anyone in the group is in combat: my death, Feign Death or Vanish doesn't end it
-- only my own combat starts one, so others fighting elsewhere don't bring up the meter
local function InCombat()
    if UnitAffectingCombat("player") then return true end
    if frozen then return false end
    for _, p in pairs(roster) do if UnitAffectingCombat(p.unit) then return true end end
    return false
end

---------------------------------------------------------------- tooltip: the fight's averages of my class (or the group) for the hovered number
local list, pool = {}, {} -- sorted rows / their reusable entry tables
local function ByValue(a, b) return a.v > b.v end

local TITLE = { "Damage", "Healing", "Damage Taken", "Threat", "Friendly Damage" } -- by stat slot

local function Section(m, size) -- adds the ranking of one stat slot, size rows long, to the tooltip
    local everyone = IsShiftKeyDown()
    local useful = m < THREAT and cfg.useful
    local class, n = roster[me] and roster[me].class, 0
    for g, p in pairs(roster) do
        local v, total = Avg(m, g, useful)
        if (everyone or p.class == class) and (m ~= FRIENDLY or v > 0) then -- friendly damage: only those who did any
            n = n + 1
            local e = pool[n]; if not e then e = {}; pool[n] = e end
            e.g, e.name, e.class, e.v, e.total = g, p.name, p.class, v, total
            list[n] = e
        end
    end
    if m == FRIENDLY and n == 0 then return end
    for i = #list, n + 1, -1 do list[i] = nil end
    table.sort(list, ByValue)
    if GameTooltip:NumLines() > 0 then GameTooltip:AddLine(" ") end
    GameTooltip:AddDoubleLine("Average " .. TITLE[m] .. (useful and " (useful)" or ""), everyone and "group" or "your class")
    for i = 1, min(n, size) do
        local rank = i
        if i == MAX_ROWS then -- in the full ranking always show me: if I'm below the top rows, I take the last one
            for j = i, n do if list[j].g == me then rank = j end end
        end
        local e = list[rank]
        local c = RAID_CLASS_COLORS[e.class] or NORMAL_FONT_COLOR
        GameTooltip:AddDoubleLine(rank .. ". " .. e.name .. (e.g == me and "*" or ""), Fmt(e.v) .. "  (" .. Fmt(e.total) .. ")", c.r, c.g, c.b, c.r, c.g, c.b)
    end
end

local ALL = { 1, FRIENDLY, 2, 3, THREAT } -- stat slots in the order of the Ctrl overview

local function ShowTip(m) -- m: stat slot, or 0 for the top three of everything
    GameTooltip:SetOwner(live, "ANCHOR_TOP")
    if m == 0 then
        local combat = InCombat()
        for _, slot in ipairs(ALL) do if slot ~= THREAT or combat then Section(slot, 3) end end -- threat means nothing after the fight
    else
        Section(m, MAX_ROWS)
        if m == 1 then Section(FRIENDLY, MAX_ROWS) end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Shift: whole group    Ctrl: top 3 of everything", GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b)
    GameTooltip:Show()
end

local hovered -- what the tooltip shows: stat slot and whether Shift is down
local function Hover() -- the column is found from the cursor, so no child frames get in the way of right-click and drag
    local m, key
    if GetMouseFocus() == live and not setup and not DropDownList1:IsShown() then -- focus: not when covered by another window
        local x = GetCursorPosition() / live:GetEffectiveScale() - live:GetLeft() - PAD
        m = order[floor(x / cellW) + 1]
        if IsControlKeyDown() then m = 0 elseif m and m > 4 then m = nil end
        key = m and m * 2 + (IsShiftKeyDown() and 1 or 0)
    end
    if m and (key ~= hovered or not GameTooltip:IsOwned(live)) then ShowTip(m)
    elseif not m and GameTooltip:IsOwned(live) then GameTooltip:Hide() end
    hovered = key
end
live:SetScript("OnUpdate", Hover)
live:SetScript("OnHide", function() hovered = nil; if GameTooltip:IsOwned(live) then GameTooltip:Hide() end end)

---------------------------------------------------------------- fonts: numbers and labels each get face (default/combat), size, outline
local GROUPS = { num = cells, lbl = caps } -- numbers / labels
for _, g in pairs(GROUPS) do
    for _, fs in ipairs(g) do fs.baseFont, fs.baseSize = fs:GetFont() end
end

local function FontOpt(k) -- settings from older versions lack them
    cfg.font = cfg.font or {}
    cfg.font.live = cfg.font.live or {}
    cfg.font.live[k] = cfg.font.live[k] or { combat = k == "num" or nil }
    return cfg.font.live[k]
end

function Scale(k)
    local o, fs = FontOpt(k), GROUPS[k][1]
    return (o.size or fs.baseSize) / fs.baseSize
end

local function ApplyFonts()
    local E = ElvUI and ElvUI[1]
    local combat = E and E.media.combatFont or DAMAGE_TEXT_FONT
    for k, g in pairs(GROUPS) do
        local o = FontOpt(k)
        for _, fs in ipairs(g) do fs:SetFont(o.combat and combat or fs.baseFont, o.size or fs.baseSize, o.outline) end
    end
    LayoutLive()
end

local function FontMenu(k, text) -- three entries, each a one-level submenu (ElvUI skins no deeper)
    local o = FontOpt(k)
    local function Set(field, v) return function() o[field] = v; ApplyFonts(); CloseDropDownMenus() end end
    local face = {
        { text = "Default", isNotRadio = true, checked = not o.combat, func = Set("combat", nil) },
        { text = "Combat", isNotRadio = true, checked = o.combat, func = Set("combat", true) },
    }
    local size = { { text = "Default", isNotRadio = true, checked = not o.size, func = Set("size", nil) } }
    for _, v in ipairs({ 8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32 }) do
        size[#size + 1] = { text = v, isNotRadio = true, checked = o.size == v, func = Set("size", v) }
    end
    local outline = {}
    for _, e in ipairs({ { "None" }, { "Outline", "OUTLINE" }, { "Thick", "THICKOUTLINE" } }) do
        outline[#outline + 1] = { text = e[1], isNotRadio = true, checked = o.outline == e[2], func = Set("outline", e[2]) }
    end
    return { text = text .. " face", hasArrow = true, notCheckable = true, menuList = face },
        { text = text .. " size", hasArrow = true, notCheckable = true, menuList = size },
        { text = text .. " outline", hasArrow = true, notCheckable = true, menuList = outline }
end

local function AddFontMenus(list)
    for _, k in ipairs({ "num", "lbl" }) do
        local a, b, c = FontMenu(k, k == "num" and "Number" or "Label")
        list[#list + 1] = a; list[#list + 1] = b; list[#list + 1] = c
    end
end

---------------------------------------------------------------- right-click menus (stock dropdown)
local menu = CreateFrame("Frame", "PocketwatchMenu", UIParent, "UIDropDownMenuTemplate")
local function Open(list) EasyMenu(list, menu, "cursor", 0, 0, "MENU") end

live:SetScript("OnMouseUp", function(_, b)
    if b ~= "RightButton" or UnitAffectingCombat("player") then return end
    local list = { { text = "Pocketwatch", isTitle = true, notCheckable = true } }
    for i = 1, 6 do
        list[#list + 1] = { text = i <= 4 and TITLE[i] or RATE[i], isNotRadio = true, checked = not cfg.hide[i],
            func = function() cfg.hide[i] = not cfg.hide[i] or nil; LayoutLive() end }
    end
    list[#list + 1] = { text = "Without overkill/overheal", isNotRadio = true, checked = cfg.useful,
        func = function() cfg.useful = not cfg.useful or nil end }
    if not setup then -- the rest (show, fonts) is only for /pw setup
        list[#list + 1] = { text = "Close", notCheckable = true, func = function() closed = true; live:Hide() end }
        Open(list); return
    end
    list[#list + 1] = { text = "Settings", isTitle = true, notCheckable = true }
    local sub = {}
    for _, e in ipairs({ { "Never", "never" }, { "In combat", "combat" }, { "Always" } }) do
        sub[#sub + 1] = { text = e[1], isNotRadio = true, checked = cfg.show == e[2],
            func = function() cfg.show = e[2]; closed = nil; CloseDropDownMenus() end }
    end
    list[#list + 1] = { text = "Show", hasArrow = true, notCheckable = true, menuList = sub }
    AddFontMenus(list)
    list[#list + 1] = { text = "Export", notCheckable = true, func = function() StaticPopup_Show("POCKETWATCH_EXPORT") end }
    list[#list + 1] = { text = "Import", notCheckable = true, func = function() StaticPopup_Show("POCKETWATCH_IMPORT") end }
    Open(list)
end)

---------------------------------------------------------------- settings: per character (SavedVariablesPerCharacter), per talent group
local function LoadSpec()
    PocketwatchDB = PocketwatchDB or {}
    PocketwatchDB.spec = PocketwatchDB.spec or {}
    local g = GetActiveTalentGroup() or 1
    cfg = PocketwatchDB.spec[g]
    if not cfg then
        cfg = { hide = {} } -- show: "never", "combat" (only while fighting), nil = always
        PocketwatchDB.spec[g] = cfg
    end
    local p = cfg[live:GetName()] or DEFAULT[live:GetName()]
    live:ClearAllPoints(); live:SetPoint(p[1], UIParent, p[1], p[2], p[3])
    ApplyFonts()
end

---------------------------------------------------------------- export / import: the active spec's settings as base64 text
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function Encode(s)
    local out = {}
    for i = 1, #s, 3 do
        local a, b, c = s:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        for j = 1, 4 do
            local v = floor(n / 64 ^ (4 - j)) % 64 + 1
            out[#out + 1] = j > (c and 4 or b and 3 or 2) and "=" or B64:sub(v, v)
        end
    end
    return table.concat(out)
end

local function Decode(s)
    local out, n, bits = {}, 0, 0
    for ch in s:gsub("=+$", ""):gmatch(".") do
        local v = B64:find(ch, 1, true); if not v then return end
        n, bits = n * 64 + v - 1, bits + 6
        if bits >= 8 then
            bits = bits - 8
            out[#out + 1] = string.char(floor(n / 2 ^ bits))
            n = n % 2 ^ bits
        end
    end
    return table.concat(out)
end

local SHOW = { [""] = true, never = true, combat = true }
local OUTLINE = { [""] = true, OUTLINE = true, THICKOUTLINE = true }
local POINT = { TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true, BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true }

local function Export()
    local hide = ""
    for i = 1, 6 do hide = hide .. (cfg.hide[i] and "1" or "0") end
    local p = cfg[live:GetName()] or DEFAULT[live:GetName()]
    local t = { "PW1", hide, cfg.show or "", cfg.useful and "1" or "0", p[1], format("%.1f", p[2]), format("%.1f", p[3]) }
    for _, k in ipairs({ "num", "lbl" }) do
        local o = FontOpt(k)
        t[#t + 1] = o.combat and "1" or "0"; t[#t + 1] = o.size or ""; t[#t + 1] = o.outline or ""
    end
    return Encode(table.concat(t, ";"))
end

local function Parse(text) -- a settings table, or nil if anything is off: pasted text is never run or half applied
    local s = Decode((text:gsub("%s", ""))); if not s then return end
    local t = { strsplit(";", s) }
    local x, y = tonumber(t[6]), tonumber(t[7])
    if #t ~= 13 or t[1] ~= "PW1" or not t[2]:match("^[01][01][01][01][01][01]$") or not SHOW[t[3]] or not POINT[t[5]]
        or not (x and y and abs(x) < 1e5 and abs(y) < 1e5) then return end
    local c = { hide = {}, show = t[3] ~= "" and t[3] or nil, useful = t[4] == "1" or nil, font = { live = {} } }
    for i = 1, 6 do c.hide[i] = t[2]:sub(i, i) == "1" or nil end
    c[live:GetName()] = { t[5], x, y }
    for i, k in ipairs({ "num", "lbl" }) do
        local j = 5 + 3 * i -- 8, 11
        local size = tonumber(t[j + 1])
        if t[j + 1] ~= "" and not (size and size >= 8 and size <= 32) or not OUTLINE[t[j + 2]] then return end
        c.font.live[k] = { combat = t[j] == "1" or nil, size = size, outline = t[j + 2] ~= "" and t[j + 2] or nil }
    end
    return c
end

local function Import(text)
    local c = Parse(text)
    if not c then Log("import failed: not a Pocketwatch settings string. Nothing changed."); return end
    PocketwatchDB.spec[GetActiveTalentGroup() or 1] = c
    closed = nil
    LoadSpec()
    Log("settings imported.")
end

local function Box(self) return _G[self:GetName() .. "WideEditBox"] end
local function Popup(name, text, button, onShow, onAccept)
    StaticPopupDialogs[name] = {
        text = text, button1 = button, button2 = onAccept and CANCEL or nil,
        hasEditBox = 1, hasWideEditBox = 1, timeout = 0, whileDead = 1, hideOnEscape = 1,
        OnShow = function(self)
            local e = Box(self)
            e:SetMaxLetters(0); e:SetText(onShow()); e:HighlightText(); e:SetFocus()
        end,
        OnAccept = onAccept and function(self) onAccept(Box(self):GetText()) end,
        EditBoxOnEnterPressed = function(self)
            local d = self:GetParent()
            if onAccept then onAccept(self:GetText()) end
            d:Hide()
        end,
        EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    }
end
Popup("POCKETWATCH_EXPORT", "Pocketwatch settings: Ctrl+C to copy", OKAY, Export)
Popup("POCKETWATCH_IMPORT", "Paste Pocketwatch settings: they replace this spec's", ACCEPT, function() return "" end, Import)

---------------------------------------------------------------- driver (always shown, so it keeps sampling while the meter is hidden)
local TICK = 0.5 -- seconds between refreshes
local acc, lastCombat = 0, -999

local function OnOff(b) return b and "|cff00ff00ON|r" or "|cffff0000OFF|r" end

local function Status()
    local shown = cfg.show == "combat" and "in combat" or cfg.show or "always"
    Log(string.format("the meter shows %s. Setup mode: %s.", shown, OnOff(setup)))
end

local function PrintHelp()
    Log("commands:")
    DEFAULT_CHAT_FRAME:AddMessage("  /pw setup  - show the meter with sample data to move it and change settings, again to leave")
    DEFAULT_CHAT_FRAME:AddMessage("  /pw status  - show current settings")
    DEFAULT_CHAT_FRAME:AddMessage("  hover a number for the ranking; right-click picks the values, Show and fonts are there during setup")
end

SLASH_POCKETWATCH1 = "/pocketwatch"
SLASH_POCKETWATCH2 = "/pw"
SlashCmdList["POCKETWATCH"] = function(msg)
    if not cfg then return end
    local cmd = strlower(strtrim(msg or ""))
    if cmd == "setup" then
        setup = not setup
        Log("setup mode: " .. OnOff(setup) .. (setup and ". Drag to move, right-click for settings, /pw setup again to release." or "."))
    elseif cmd == "status" then
        Status()
    else
        Status()
        PrintHelp()
    end
end

local function SkinElvUI() -- ElvUI loads first (alphabetical)
    local E = ElvUI and ElvUI[1]
    if not (E and live.SetTemplate) then return end
    live:SetTemplate("Transparent")
end

local f = CreateFrame("Frame")
f:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PARTY_MEMBERS_CHANGED", "RAID_ROSTER_UPDATE", "UNIT_PET", "ADDON_LOADED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ACTIVE_TALENT_GROUP_CHANGED" }) do f:RegisterEvent(e) end
f:SetScript("OnEvent", function(self, ev, ts, e, sg, sn, sf, dg, dn, df, a1, a2, a3, a4, a5, a6, a7, a8, a9)
    if ev == "COMBAT_LOG_EVENT_UNFILTERED" then
        if ACTIONS[e] and roster[sg] and not frozen then Act(sg) end
        local h = CLEU[e]; if h then h(sg, sn, sf, dg, dn, df, a1, a2, a3, a4, a5, a6, a7, a8, a9) end
        return
    end
    hovered = nil -- roster, spec or combat changed: rebuild an open tooltip
    if ev == "PLAYER_REGEN_ENABLED" then
        lastCombat = GetTime(); acc = TICK -- switch to the averages now
    elseif ev == "PLAYER_REGEN_DISABLED" then
        acc = TICK
        if setup then setup = false; CloseDropDownMenus(); Log("setup mode: off, combat started.") end
        if frozen then -- new fight: start every meter from zero (back from a battle res the same fight goes on)
            closed = nil; frozen = false
            wipe(shields); ScanShields() -- shields whose removal we never saw (out of range) don't linger
            for m = 1, #stat do wipe(stat[m]) end
            for m = 1, #buckets do wipe(buckets[m]); wipe(ubuckets[m]) end
            wipe(busy); wipe(mybusy)
            wipe(hist); wipe(last)
        end
    elseif ev == "ADDON_LOADED" then
        if ts ~= "Pocketwatch" then return end
        SkinElvUI()
        LoadSpec()
        LogLoad("/pw for commands.")
    elseif ev == "PLAYER_ENTERING_WORLD" then
        wipe(shields); wipe(marks); Scan(); LoadSpec() -- talents are only reliable now
        -- ElvUI skins buttons that exist when a menu initializes; our size list is long, so make them up front
        if UIDROPDOWNMENU_MAXBUTTONS < 20 then UIDropDownMenu_CreateFrames(2, 20); UIDropDownMenu_InitializeHelper(menu) end
    elseif ev == "ACTIVE_TALENT_GROUP_CHANGED" then LoadSpec()
    else Scan() end
end)
f:SetScript("OnUpdate", function(_, dt)
    acc = acc + dt; if acc < TICK then return end
    local elapsed, now, hide = acc, GetTime(), cfg.hide
    acc = 0
    local combat = InCombat()
    if combat then
        lastCombat = now
        for g, p in pairs(roster) do if UnitCastingInfo(p.unit) or UnitChannelInfo(p.unit) then Act(g) end end -- long casts and channels: active throughout
        if not (hide[4] and hide[5] and hide[6]) then SampleThreat(elapsed) end -- threat is only sampled while a threat number is shown
    end
    if not frozen then hovered = nil end -- rebuild an open tooltip while its numbers move; before the line below, for one last rebuild
    frozen = not combat and now - lastCombat >= 2 -- 2s: late log events after combat ends
    local show = cfg.show
    if setup or show ~= "never" and (combat or not show and not closed) then live:Show(); RefreshLive(combat) else live:Hide() end
end)

local TAG = "|cff33ff99Pocketwatch|r"
local ADDON_VERSION = GetAddOnMetadata("Pocketwatch", "Version") or "?"
local function Log(msg) DEFAULT_CHAT_FRAME:AddMessage(TAG .. " " .. msg) end
local function LogLoad(hint) Log("v" .. ADDON_VERSION .. " loaded." .. (hint and (" " .. hint) or "")) end

local WINDOW, MAX_ROWS = 30, 5 -- seconds of rolling average in combat; rows in the after-fight window
-- report modes: title, stat slot, useful (no overkill/overheal), rate label
local MODES = {
    { "Damage", 1, false, "DPS" }, { "Useful Damage", 1, true, "DPS" },
    { "Healing", 2, false, "HPS" }, { "Useful Healing", 2, true, "HPS" },
    { "Damage Taken", 3, false, "DTPS" }, { "Useful Damage Taken", 3, true, "DTPS" }, { "Friendly Damage", 4, false, "DPS" }, -- friendly damage: report only
}
local RATE = { "DPS", "HPS", "DTPS", "TPS", "Lead", "Catch" } -- the last three exist only in the combat window
local mode = 1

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

local roster, pets = {}, {} -- guid -> {name, class, unit} / guid -> owner guid
local miss = {} -- guid -> time of a failed owner lookup: the tooltip lookup is slow, so it is retried after 2s, not on every event
local marks = {} -- Mark of Blood: marked mob guid -> the Death Knight who gets credit for the heals it causes
local shields = {} -- victim guid -> spell id -> { caster guid, applied time, SHIELDS entry }
local buckets, ubuckets = { {}, {}, {}, {} }, { {}, {}, {}, {} } -- [mode][second] = amount / useful amount, for me only: feeds the in-combat rolling rate
local stat = { {}, {}, {}, {} }    -- [mode][guid] = { total, active seconds, last active second, useful total }: feeds the after-fight window
local me, hasFight, bossKilled
local dirty = true -- the report must be redrawn; out of combat nothing else changes it
local setup = false -- /pw setup: windows stay open for moving and settings, showing sample data out of combat
local function Dummy() return setup and not UnitAffectingCombat("player") end
local cfg -- settings of the active talent spec of this character: { hide, timeout, everyone, ..., [window name] = position }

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
    dirty = true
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
    if s[3] ~= b then s[3] = b; s[2] = s[2] + 1 end -- a second counts as active if anything happened in it
    if g == me and m < 4 then -- friendly damage has no live rate
        local t, u = buckets[m], ubuckets[m]
        t[b] = (t[b] or 0) + amount; u[b] = (u[b] or 0) + useful
    end
end

local function Rate(m, useful) -- my rolling rate over the active seconds of the window, like the report: idle seconds don't count
    local t, u, sum, n, cutoff = buckets[m], ubuckets[m], 0, 0, floor(GetTime()) - WINDOW
    for b, v in pairs(t) do if b > cutoff then sum = sum + (useful and u[b] or v); n = n + 1 else t[b] = nil; u[b] = nil end end
    return sum / max(1, n) -- no active second yet: 0 / 1
end

local function Avg(m, g, useful) local s = stat[m][g]; return s and s[2] > 0 and s[useful and 4 or 1] / s[2] or 0 end

-- Threat has no log event: once a second, everyone's threat on my target is stored for WINDOW seconds
local hist, tguid, tacc = {}, nil, 0 -- hist[guid][second] = threat
local function SampleThreat(dt)
    tacc = tacc + dt; if tacc < 1 then return end
    tacc = 0
    local g = UnitGUID("target")
    if g ~= tguid then tguid = g; wipe(hist) end -- new target: old values are not comparable
    if not g or not UnitCanAttack("player", "target") then return end
    local b = floor(GetTime())
    for guid, p in pairs(roster) do
        local h = hist[guid]; if not h then h = {}; hist[guid] = h end
        h[b] = select(5, UnitDetailedThreatSituation(p.unit, "target")) or 0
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

-- a boss is a world-boss classification or a "??" level; a dead mob is still targetable by whoever had it, so look through our targets
local function CheckBoss(g)
    local units = { "target", "focus", "mouseover" }
    for _, p in pairs(roster) do units[#units + 1] = p.unit .. "target" end
    for _, u in ipairs(units) do
        if UnitGUID(u) == g and (UnitClassification(u) == "worldboss" or UnitLevel(u) == -1) then bossKilled = true; return end
    end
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
    amount, absorbed = amount or 0, absorbed or 0
    local o = Owner(sg, sf)
    overkill = overkill and overkill > 0 and overkill or 0
    if not Mine(dg, df) then Add(1, o, amount, amount - overkill); return end
    if o then Add(4, o, amount); Add(1, o, amount, 0) end -- friendly fire, even on myself: also in its own statistic, counted as damage (not useful) and as damage taken
    if roster[dg] then Add(3, dg, amount + absorbed, amount + absorbed - overkill) end
    if absorbed > 0 then Soak(dg, absorbed, school or 1) end
end

-- combat log handlers by event, called with sg, sn, sf, dg, dn, df, a1..a9 (every raid event passes through here: one lookup, no chain)
local function OnSwing(sg, _, sf, dg, _, df, a1, a2, _, _, _, a6) Dmg(sg, sf, dg, df, 1, a1, a2, a6) end
local function OnSpellDamage(sg, _, sf, dg, _, df, _, _, a3, a4, a5, _, _, _, a9) Dmg(sg, sf, dg, df, a3, a4, a5, a9) end
local function OnEnvironment(sg, _, sf, dg, _, df, _, a2, a3, a4, _, _, a7) Dmg(sg, sf, dg, df, a4, a2, a3, a7) end
local function OnHeal(sg, _, sf, _, _, _, a1, _, _, a4, a5) Add(2, Owner(sg, sf) or a1 == 50424 and marks[sg] or nil, a4, a4 - (a5 or 0)) end -- 50424: Mark of Blood heals the mob's target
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
local function OnDied(_, _, _, dg) CheckBoss(dg) end
local CLEU = {
    SWING_DAMAGE = OnSwing,
    SPELL_DAMAGE = OnSpellDamage, RANGE_DAMAGE = OnSpellDamage, SPELL_PERIODIC_DAMAGE = OnSpellDamage, DAMAGE_SHIELD = OnSpellDamage,
    DAMAGE_SPLIT = OnSpellDamage, SPELL_BUILDING_DAMAGE = OnSpellDamage,
    ENVIRONMENTAL_DAMAGE = OnEnvironment,
    SPELL_HEAL = OnHeal, SPELL_PERIODIC_HEAL = OnHeal,
    SPELL_AURA_APPLIED = OnAura, SPELL_AURA_REFRESH = OnAura, SPELL_AURA_REMOVED = OnAuraRemoved,
    UNIT_DIED = OnDied,
}

---------------------------------------------------------------- UI: stock tooltip frame, stock fonts and status bar texture
local BAR = "Interface\\TargetingFrame\\UI-StatusBar"
local PAD, TOT_W, RATE_W = 8, 56, 52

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

-- in combat: me only, four rates
local CELL, ROW_H, HEAD_H = 44, 16, 24
local live = Frame("PocketwatchLive", 0, -120, 6 * CELL + 2 * PAD, 38)
live:EnableMouse(false)
local cells, caps = {}, {}
for i = 1, 6 do
    cells[i] = live:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    caps[i] = live:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    caps[i]:SetText(RATE[i])
end
local Scale -- (window, "num"/"lbl") -> how much bigger than the default the chosen font size is; defined with the fonts
local function LayoutLive() -- only the numbers I chose to show, packed left, window shrinks to fit
    local n = 0
    local CELL = CELL * max(Scale("live", "num"), Scale("live", "lbl")) -- columns grow with the text
    for i = 1, 6 do
        if cfg.hide[i] then cells[i]:Hide(); caps[i]:Hide()
        else
            n = n + 1
            cells[i]:ClearAllPoints(); cells[i]:SetPoint("TOP", live, "TOPLEFT", PAD + (n - .5) * CELL, -PAD)
            caps[i]:ClearAllPoints(); caps[i]:SetPoint("BOTTOM", live, "BOTTOMLEFT", PAD + (n - .5) * CELL, PAD) -- pinned to the bottom: same margin as the top
            cells[i]:Show(); caps[i]:Show()
        end
    end
    live:SetWidth(max(n, 1) * CELL + 2 * PAD)
    -- rows are pinned top and bottom, so any error in this estimate only widens the gap between them
    live:SetHeight(2 * PAD + 1.05 * (select(2, cells[1]:GetFont()) + select(2, caps[1]:GetFont())))
end

-- out of combat: the whole group's class, total and average rate over active time
local big = Frame("PocketwatchFight", 0, 0, 240, HEAD_H + MAX_ROWS * ROW_H + PAD)
big:EnableMouseWheel(true)
local function Cycle(d) mode = (mode - 1 + d) % #MODES + 1; dirty = true end
big:SetScript("OnMouseWheel", function(_, d) Cycle(-d) end)

local title = big:CreateFontString(nil, "OVERLAY", "GameFontNormal"); title:SetPoint("TOPLEFT", PAD + 2, -7)
local capTot = big:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); capTot:SetPoint("TOPRIGHT", -PAD - 2, -8); capTot:SetText("Total")
local capRate = big:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); capRate:SetPoint("TOPRIGHT", -PAD - 2 - TOT_W, -8)

local rows = {}
for i = 1, MAX_ROWS do
    local r = CreateFrame("StatusBar", nil, big)
    r:SetStatusBarTexture(BAR); r:SetMinMaxValues(0, 1)
    r:SetPoint("TOPLEFT", PAD, -HEAD_H - (i - 1) * ROW_H); r:SetPoint("TOPRIGHT", -PAD, -HEAD_H - (i - 1) * ROW_H)
    r:SetHeight(ROW_H - 2)
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.name:SetPoint("LEFT", 2, 0)
    r.tot = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.tot:SetPoint("RIGHT", -2, 0)
    r.rate = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.rate:SetPoint("RIGHT", -2 - TOT_W, 0)
    rows[i] = r
end

local function Fmt(v) return v >= 1e6 and format("%.2fm", v / 1e6) or v >= 1e3 and format("%.1fk", v / 1e3) or format("%d", v) end

local function Put(fs, text) if fs.last ~= text then fs.last = text; fs:SetText(text) end end -- SetText only when it changed

local SAMPLE_LIVE = { "12.3k", "8.1k", "4.2k", "9.8k", "+1.2k", "+12s" }

local function RefreshLive()
    local hide = cfg.hide
    if Dummy() then
        for i, t in ipairs(SAMPLE_LIVE) do Put(cells[i], t) end
        cells[5]:SetTextColor(GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b); cells[5].color = GREEN_FONT_COLOR
        return
    end
    for i = 1, 3 do if not hide[i] then Put(cells[i], Fmt(Rate(i, cfg.useful))) end end
    if not hide[4] then Put(cells[4], Fmt(max(ThreatRate(me), 0))) end
    if hide[5] and hide[6] then return end
    local lead, eta = Lead()
    local c = not lead and HIGHLIGHT_FONT_COLOR or lead >= 0 and GREEN_FONT_COLOR or RED_FONT_COLOR
    if cells[5].color ~= c then cells[5].color = c; cells[5]:SetTextColor(c.r, c.g, c.b) end
    Put(cells[5], lead and (lead >= 0 and "+" or "-") .. Fmt(abs(lead)) or "--")
    Put(cells[6], eta and eta < 100 and format("%s%ds", lead >= 0 and "+" or "-", eta) or "--") -- same sign as Lead: + I am on top, - someone is ahead
end

local SAMPLE = {} -- setup mode rows
for i, c in ipairs({ "WARRIOR", "MAGE", "ROGUE", "PRIEST", "HUNTER" }) do
    SAMPLE[i] = { name = "Player" .. i, class = c, v = 12000 - i * 1800, t = (12000 - i * 1800) * 40 }
end
local list, pool = {}, {} -- sorted rows / their reusable entry tables, so the 5 Hz refresh allocates nothing
local function ByValue(a, b) return a.v > b.v end

local function RefreshBig()
    local M = MODES[mode]
    Put(title, M[1]); Put(capRate, "Avg " .. M[4])
    for _, r in ipairs(rows) do r:Hide() end
    local n = 0
    if Dummy() then
        SAMPLE[1].g = me -- the solid "me" row
        for i, e in ipairs(SAMPLE) do list[i] = e end
        n = #SAMPLE
    else
        local class = roster[me] and roster[me].class
        for g, p in pairs(roster) do
            if cfg.everyone or p.class == class then
                n = n + 1
                local e = pool[n]; if not e then e = {}; pool[n] = e end
                e.g, e.name, e.class, e.v = g, p.name, p.class, Avg(M[2], g, M[3])
                list[n] = e
            end
        end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
    table.sort(list, ByValue)
    local top = list[1] and list[1].v or 0
    for i = 1, min(n, MAX_ROWS) do
        local rank = i
        if i == MAX_ROWS then -- always show me: if I'm below the top rows, I take the last one
            for j = i, n do if list[j].g == me then rank = j end end
        end
        local e, r = list[rank], rows[i]
        local c = RAID_CLASS_COLORS[e.class] or { r = .6, g = .6, b = .6 }
        r:SetStatusBarColor(c.r, c.g, c.b, e.g == me and 1 or .55) -- my row is the solid one
        r:SetValue(top > 0 and e.v / top or 0)
        Put(r.name, rank .. ". " .. e.name); Put(r.rate, Fmt(e.v)); Put(r.tot, Fmt(e.t or stat[M[2]][e.g] and stat[M[2]][e.g][M[3] and 4 or 1] or 0))
        r:Show()
    end
end

---------------------------------------------------------------- fonts: numbers and labels each get face (default/combat), size, outline
local GROUPS = { live = { num = {}, lbl = {} }, rep = { num = {}, lbl = {} } } -- window -> numbers / labels
local function Grp(w, k, ...) for _, fs in ipairs({ ... }) do table.insert(GROUPS[w][k], fs) end end
Grp("live", "num", unpack(cells)); Grp("live", "lbl", unpack(caps))
Grp("rep", "lbl", title, capTot, capRate)
for _, r in ipairs(rows) do Grp("rep", "num", r.rate, r.tot); Grp("rep", "lbl", r.name) end
for _, w in pairs(GROUPS) do
    for _, g in pairs(w) do
        for _, fs in ipairs(g) do fs.baseFont, fs.baseSize = fs:GetFont() end
    end
end

local function FontOpt(w, k) -- settings from older versions lack them
    cfg.font = cfg.font or {}
    cfg.font[w] = cfg.font[w] or {}
    cfg.font[w][k] = cfg.font[w][k] or { combat = k == "num" or nil }
    return cfg.font[w][k]
end

function Scale(w, k)
    local o, fs = FontOpt(w, k), GROUPS[w][k][1]
    return (o.size or fs.baseSize) / fs.baseSize
end

local function LayoutBig() -- header, rows, columns and width all follow the report's font sizes
    local kn, kl = Scale("rep", "num"), Scale("rep", "lbl")
    local k = max(kn, kl)
    local headH, rowH, totW = HEAD_H * kl, ROW_H * k, TOT_W * kn
    local gap = cfg.gap or 0
    big:SetSize(240 * k, headH + MAX_ROWS * (rowH + gap) + PAD)
    title:SetPoint("TOPLEFT", PAD + 2, -7 * kl)
    capTot:SetPoint("TOPRIGHT", -PAD - 2, -8 * kl)
    capRate:SetPoint("TOPRIGHT", -PAD - 2 - totW, -8 * kl)
    for i, r in ipairs(rows) do
        local y = -headH - (i - 1) * (rowH + gap)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", PAD, y); r:SetPoint("TOPRIGHT", -PAD, y)
        r:SetHeight(rowH)
        r.rate:ClearAllPoints(); r.rate:SetPoint("RIGHT", -2 - totW, 0)
    end
end

local function ApplyFonts()
    local E = ElvUI and ElvUI[1]
    local combat = E and E.media.combatFont or DAMAGE_TEXT_FONT
    for w, ks in pairs(GROUPS) do
        for k, g in pairs(ks) do
            local o = FontOpt(w, k)
            for _, fs in ipairs(g) do fs:SetFont(o.combat and combat or fs.baseFont, o.size or fs.baseSize, o.outline) end
        end
    end
    LayoutLive(); LayoutBig()
end

local function FontMenu(w, k, text) -- three entries, each a one-level submenu (ElvUI skins no deeper)
    local o = FontOpt(w, k)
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

local function AddFontMenus(list, w)
    for _, k in ipairs({ "num", "lbl" }) do
        local a, b, c = FontMenu(w, k, k == "num" and "Number" or "Label")
        list[#list + 1] = a; list[#list + 1] = b; list[#list + 1] = c
    end
end

---------------------------------------------------------------- right-click menus (stock dropdown)
local menu = CreateFrame("Frame", "PocketwatchMenu", UIParent, "UIDropDownMenuTemplate")
local function Open(list) EasyMenu(list, menu, "cursor", 0, 0, "MENU") end

live:SetScript("OnMouseUp", function(_, b)
    if b ~= "RightButton" then return end
    local list = { { text = "In-combat meter", isTitle = true, notCheckable = true } }
    for i = 1, 6 do
        list[#list + 1] = { text = RATE[i], isNotRadio = true, checked = not cfg.hide[i],
            func = function() cfg.hide[i] = not cfg.hide[i] or nil; LayoutLive() end }
    end
    list[#list + 1] = { text = "Without overkill/overheal", isNotRadio = true, checked = cfg.useful,
        func = function() cfg.useful = not cfg.useful or nil end }
    local sub = {}
    for _, v in ipairs({ 0, 5, 15, 30, 60 }) do
        sub[#sub + 1] = { text = v == 0 and "Off" or v .. " seconds", isNotRadio = true, checked = (cfg.linger or 0) == v,
            func = function() cfg.linger = v > 0 and v or nil; CloseDropDownMenus() end }
    end
    list[#list + 1] = { text = "Stay after combat", hasArrow = true, notCheckable = true, menuList = sub }
    AddFontMenus(list, "live")
    Open(list)
end)

big:SetScript("OnMouseUp", function(_, b)
    if b ~= "RightButton" then return end
    -- top: what the report shows (one at a time); below: settings
    local list = { { text = "Show", isTitle = true, notCheckable = true } }
    for i, name in ipairs(MODES) do
        list[#list + 1] = { text = name[1], isNotRadio = true, checked = mode == i, func = function() mode = i; dirty = true end }
    end
    list[#list + 1] = { text = "Whole group", isNotRadio = true, checked = cfg.everyone,
        func = function() cfg.everyone = not cfg.everyone or nil; dirty = true end }
    if not setup then -- the rest is only for setting up, during /pw setup, which keeps the windows open
        list[#list + 1] = { text = "Close", notCheckable = true, func = function() hasFight = nil; big:Hide() end }
        Open(list); return
    end
    list[#list + 1] = { text = "Settings", isTitle = true, notCheckable = true }
    list[#list + 1] = { text = "Boss kills only", isNotRadio = true, checked = not cfg.anyFight,
        func = function() cfg.anyFight = not cfg.anyFight or nil end }
    local sub = {}
    for _, v in ipairs({ 10, 30, 60, 120, 0 }) do
        sub[#sub + 1] = { text = v == 0 and "Never" or v .. " seconds", isNotRadio = true, checked = cfg.timeout == v,
            func = function() cfg.timeout = v; CloseDropDownMenus() end }
    end
    list[#list + 1] = { text = "Hide after combat", hasArrow = true, notCheckable = true, menuList = sub }
    local gaps = {}
    for v = 0, 5 do
        gaps[#gaps + 1] = { text = v .. " px", isNotRadio = true, checked = (cfg.gap or 0) == v,
            func = function() cfg.gap = v > 0 and v or nil; LayoutBig(); CloseDropDownMenus() end }
    end
    list[#list + 1] = { text = "Bar gap", hasArrow = true, notCheckable = true, menuList = gaps }
    AddFontMenus(list, "rep")
    Open(list)
end)

---------------------------------------------------------------- settings: per character (SavedVariablesPerCharacter), per talent group
local function LoadSpec()
    PocketwatchDB = PocketwatchDB or {}
    PocketwatchDB.spec = PocketwatchDB.spec or {}
    local g = GetActiveTalentGroup() or 1
    cfg = PocketwatchDB.spec[g]
    if not cfg then
        cfg = { hide = {}, timeout = 0 } -- timeout: seconds the report stays after combat; 0 = never hides
        PocketwatchDB.spec[g] = cfg
    end
    for _, w in ipairs({ live, big }) do
        local p = cfg[w:GetName()] or DEFAULT[w:GetName()]
        w:ClearAllPoints(); w:SetPoint(p[1], UIParent, p[1], p[2], p[3])
    end
    ApplyFonts()
    LayoutLive()
    dirty = true
end

---------------------------------------------------------------- driver (always shown, so it keeps sampling while the windows are hidden)
local TICK = 0.5 -- seconds between refreshes
local acc, lastCombat = 0, -999

local function OnOff(b) return b and "|cff00ff00ON|r" or "|cffff0000OFF|r" end

local function Status()
    local t = cfg.timeout
    Log(string.format("report shows %s for %s, and hides %s. Setup mode: %s.",
        MODES[mode][1], cfg.everyone and "the whole group" or "your class",
        t == 0 and "never" or "after " .. t .. "s", OnOff(setup)))
    Log("report shows after: " .. (cfg.anyFight and "any fight" or "boss kills only") .. ".")
end

local function PrintHelp()
    Log("commands:")
    DEFAULT_CHAT_FRAME:AddMessage("  /pw setup  - open both windows with sample data to move them and change all settings, again to leave")
    DEFAULT_CHAT_FRAME:AddMessage("  /pw status  - show current settings")
    DEFAULT_CHAT_FRAME:AddMessage("  right-click the report to choose what it shows")
end

SLASH_POCKETWATCH1 = "/pocketwatch"
SLASH_POCKETWATCH2 = "/pw"
SlashCmdList["POCKETWATCH"] = function(msg)
    if not cfg then return end
    local cmd = strlower(strtrim(msg or ""))
    if cmd == "setup" then
        setup = not setup; dirty = true
        live:EnableMouse(setup) -- the live window ignores the mouse except while setup
        Log("setup mode: " .. OnOff(setup) .. (setup and ". Drag to move, /pw setup again to release." or "."))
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
    live:SetTemplate("Transparent"); big:SetTemplate("Transparent")
    for _, r in ipairs(rows) do r:SetStatusBarTexture(E.media.normTex) end
end

local f = CreateFrame("Frame")
f:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PARTY_MEMBERS_CHANGED", "RAID_ROSTER_UPDATE", "UNIT_PET", "ADDON_LOADED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ACTIVE_TALENT_GROUP_CHANGED" }) do f:RegisterEvent(e) end
f:SetScript("OnEvent", function(self, ev, ts, e, sg, sn, sf, dg, dn, df, a1, a2, a3, a4, a5, a6, a7, a8, a9)
    if ev == "COMBAT_LOG_EVENT_UNFILTERED" then
        local h = CLEU[e]; if h then h(sg, sn, sf, dg, dn, df, a1, a2, a3, a4, a5, a6, a7, a8, a9) end
    elseif ev == "PLAYER_REGEN_ENABLED" then
        lastCombat = GetTime(); dirty = true; acc = TICK -- final numbers: redraw now
    elseif ev == "PLAYER_REGEN_DISABLED" then -- new fight: start every meter from zero
        hasFight = true; bossKilled = nil; acc = TICK
        wipe(shields); ScanShields() -- shields whose removal we never saw (out of range) don't linger
        for m = 1, #stat do wipe(buckets[m]); wipe(ubuckets[m]); wipe(stat[m]) end
        wipe(hist)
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
    local combat = UnitAffectingCombat("player")
    if combat then
        lastCombat = now
        if not (hide[4] and hide[5] and hide[6]) then SampleThreat(elapsed) end -- threat is only sampled while a threat number is shown
    end
    local t = cfg.timeout
    local report = hasFight and not combat and (cfg.anyFight or bossKilled) and (t == 0 or now - lastCombat < t)
    if combat or setup or cfg.linger and now - lastCombat < cfg.linger then live:Show(); RefreshLive() else live:Hide() end
    if report or setup then
        if not big:IsShown() then big:Show(); dirty = true end
        if dirty or combat or now - lastCombat < 2 then dirty = false; RefreshBig() end -- 2s: late log events after combat ends
    else big:Hide() end
end)

local ADDON_NAME = ...

-- UI sizing; adjust these values to resize the totem slots and their labels.
local ELEMENT_SIZE = 40
local DISTANCE_TEXT_SIZE = 10
local AURA_TEXT_SIZE = 9
local AURA_CLIP_IN_TEXT_SIZE = 10
local AURA_CLIP_OUT_TEXT_SIZE = 9
local TIMER_SIZE_RATIO = 0.68
local OUT_OF_RANGE_FADE_DURATION = 0.45

-- Effect range in yards per totem name.
-- Verified against WoW Forever spell data unless marked UNVERIFIED.
-- Anything not listed uses DEFAULT_RANGE.
local DEFAULT_RANGE = 30
local RANGE = {
    -- Earth
    ["Stoneskin Totem"]         = 30,   -- verified
    ["Earthbind Totem"]         = 10,   -- verified
    ["Stoneclaw Totem"]         = 8,    -- verified
    ["Strength of Earth Totem"] = 30,   -- verified
    ["Tremor Totem"]            = 30,   -- verified

    -- Fire
    ["Searing Totem"]           = 20,   -- verified
    ["Magma Totem"]             = 8,    -- verified
    ["Flametongue Totem"]       = 30,   -- verified
    ["Frost Resistance Totem"]  = 30,   -- verified

    -- Water
    ["Healing Stream Totem"]    = 30,   -- verified
    ["Mana Tide Totem"]         = 30,   -- verified
    ["Mana Spring Totem"]       = 30,   -- UNVERIFIED
    ["Poison Cleansing Totem"]  = 30,   -- verified
    ["Disease Cleansing Totem"] = 30,   -- verified
    ["Fire Resistance Totem"]   = 30,   -- verified

    -- Air
    ["Grounding Totem"]         = 30,   -- UNVERIFIED
    ["Windfury Totem"]          = 30,   -- verified
    ["Windwall Totem"]          = 30,   -- verified
    ["Nature Resistance Totem"] = 30,   -- verified
    ["Grace of Air Totem"]      = 30,   -- verified
    ["Sentry Totem"]            = 30,   -- UNVERIFIED
}

-- Typical lifetimes in seconds. Used only when the game hides the real duration in combat.
local DEFAULT_DURATION = 300
local DURATION = {
    -- Earth
    ["Stoneskin Totem"]         = 300,
    ["Earthbind Totem"]         = 45,
    ["Stoneclaw Totem"]         = 15,
    ["Strength of Earth Totem"] = 300,
    ["Tremor Totem"]            = 300,

    -- Fire
    ["Searing Totem"]           = 30,   -- 30 to 55 sec by rank
    ["Magma Totem"]             = 20,
    ["Flametongue Totem"]       = 300,
    ["Frost Resistance Totem"]  = 300,

    -- Water
    ["Healing Stream Totem"]    = 300,
    ["Mana Tide Totem"]         = 12,
    ["Mana Spring Totem"]       = 300,
    ["Poison Cleansing Totem"]  = 300,
    ["Disease Cleansing Totem"] = 300,
    ["Fire Resistance Totem"]   = 300,

    -- Air
    ["Grounding Totem"]         = 45,
    ["Windfury Totem"]          = 300,
    ["Windwall Totem"]          = 300,
    ["Nature Resistance Totem"] = 300,
    ["Grace of Air Totem"]      = 300,
    ["Sentry Totem"]            = 300,
}

-- Totem slots: 1 = Fire, 2 = Earth, 3 = Water, 4 = Air
local ELEMENT = { [1] = "Fire", [2] = "Earth", [3] = "Water", [4] = "Air" }

local SLOT_GAP = 6
local SLOT_STEP = ELEMENT_SIZE + SLOT_GAP
local NUM_SLOTS = 4
local QUESTION_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local PLACE_WINDOW = 3            -- seconds after a totem cast in which a slot update counts as that placement
local VERIFY_INTERVAL = 0.5       -- seconds between checks that each tracked totem still exists
local UPDATE_INTERVAL = 0.5        -- UI refresh; aura changes are handled by events
local TOTEM_CALL_SPELL = 437009   -- Totemic Call: relocates active totems
local TOTEM_CALL_NAME = "Totemic Call"
local TOTEM_RECALL_SPELL = 36936  -- Totemic Recall: destroys active totems
local TOTEM_RECALL_NAME = "Totemic Recall"
local TOTEM_AURA_BUFFS = {
    ["Strength of Earth Totem"] = "Strength of Earth",
    ["Windwall Totem"]          = "Windwall",
    ["Stoneskin Totem"]         = "Stoneskin",
    ["Frost Resistance Totem"]  = "Frost Resistance",
    ["Fire Resistance Totem"]   = "Fire Resistance",
    ["Nature Resistance Totem"] = "Nature Resistance",
    ["Grace of Air Totem"]      = "Grace of Air",
    ["Mana Tide Totem"]         = "Mana Tide",
    ["Healing Stream Totem"]    = "Healing Stream",
    ["Mana Spring Totem"]    = "Mana Spring",
    ["Windfury Totem"]    = "Windfury"
}
local function NormalizeTotemName(name)
    if not name then return nil end
    name = name:gsub("%s*%(%s*[Rr]ank%s+%d+%)$", "")
    name = name:gsub("%s+[Rr]ank%s+%d+$", "")
    return name:gsub("%s+[IVXLCDMivxlcdm]+$", "")
end

local AURA_NAME_TO_KEY = {}
for totemName, buffName in pairs(TOTEM_AURA_BUFFS) do
    local key = buffName:lower()
    local totemKey = totemName:lower()
    AURA_NAME_TO_KEY[key] = key
    AURA_NAME_TO_KEY[totemKey] = key
    AURA_NAME_TO_KEY[totemKey:gsub(" totem$", "")] = key
end
local function AuraKeyForName(name)
    if not name then return nil end
    local key = name:lower()
    return AURA_NAME_TO_KEY[key] or AURA_NAME_TO_KEY[NormalizeTotemName(name):lower()]
end

local AURA_SCAN_MAX_ID = 500000
local AURA_SCAN_BUDGET_MS = 6
local MIN_SCALE, MAX_SCALE = 0.5, 3
local DEFAULT_SCALE = 1
local DEFAULT_ORIENTATION = "vertical"

local active = {}          -- [slot] = { name, baseName, buffName, range, element, placedAt, duration, x, y, continent, confirmedAt }
local icons = {}           -- [slot] = frame
local lastText = {}        -- [slot] = last distance string shown
local lastState = {}       -- [slot] = "ok" | "out" | "unknown"
local auraTrackers = {}    -- [slot] = AuraContainer and its in/out clips
local auraSpellIDs = {}    -- [lowercase aura name] = { [spellID] = true }
local auraSpellIDReady = {} -- [lowercase aura name] = true once every rank has been scanned
local auraScanTargets = {} -- [lowercase aura name] = display name
local auraStatusByKey = {} -- [lowercase aura name] = latest readable direct player-aura result
local auraScanNext
local auraScanner = CreateFrame("Frame")
local lastCastName         -- name of the last single-totem spell you cast
local pendingCast          -- { name, spellID, x, y, continent, time } captured when a totem spell finishes casting
local RefreshConfig        -- assigned once the config window is built

local function chat(msg)
    print("|cff33ccff[TotemRange]|r " .. msg)
end

local function debugChat(msg, force)
    if force or (TotemRangeSettings and TotemRangeSettings.debugLogging) then
        chat(msg)
    end
end

-- Returns the value only if the game lets addons read it. Secret values become nil.
local function Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

local lastBuffLogAt = {}
local lastBuffLogSnapshot = {}

local function LogActiveBuffs(context, force)
    if not force and not (TotemRangeSettings and TotemRangeSettings.debugLogging) then return end

    local now = GetTime()
    if not force and now - (lastBuffLogAt[context] or 0) < 2 then return end
    lastBuffLogAt[context] = now

    if not (C_UnitAuras and C_UnitAuras.GetBuffDataByIndex) then
        debugChat("Active buffs (" .. context .. "): aura API unavailable.", force)
        return
    end

    local entries, auraCount, unreadable, readSucceeded = {}, 0, 0, false
    for index = 1, 40 do
        local ok, aura = pcall(C_UnitAuras.GetBuffDataByIndex, "player", index, "HELPFUL")
        if ok then
            readSucceeded = true
            if not aura then break end

            auraCount = auraCount + 1
            local name, spellID = Plain(aura.name), Plain(aura.spellId)
            if name then
                entries[#entries + 1] = name .. (spellID and " (ID " .. tostring(spellID) .. ")" or "")
            else
                unreadable = unreadable + 1
            end
        else
            entries[#entries + 1] = "<aura read failed at index " .. index .. ">"
        end
    end

    if not readSucceeded then
        debugChat("Active buffs (" .. context .. "): aura data could not be read.", force)
        return
    end
    if auraCount == 0 then
        entries[1] = "none"
    elseif unreadable > 0 then
        entries[#entries + 1] = string.format("%d aura name(s) protected", unreadable)
    elseif #entries == 0 then
        entries[1] = string.format("%d aura name(s) protected", auraCount)
    end

    table.sort(entries)
    local snapshot = table.concat(entries, ", ")
    if force or snapshot ~= lastBuffLogSnapshot[context] then
        debugChat("Active buffs (" .. context .. "): " .. snapshot, force)
        lastBuffLogSnapshot[context] = snapshot
    end
end

-- Icon for a spell. Spell icons are not hidden in combat, unlike totem icons.
local function SpellIcon(spellID)
    if not spellID then return nil end
    if C_Spell and C_Spell.GetSpellTexture then
        local ok, tex = pcall(C_Spell.GetSpellTexture, spellID)
        if ok and tex then return tex end
    end
    if GetSpellInfo then
        local ok, _, _, texture = pcall(GetSpellInfo, spellID)
        if ok then return Plain(texture) end
    end
    return nil
end

-- Reads the player position. Defined once so GetPlayerPosition doesn't create a closure per call.
local function ReadPlayerPosition()
    local mapID = C_Map.GetBestMapForUnit("player")
    if not mapID then return end
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return end
    local cont, world = C_Map.GetWorldPosFromMapPos(mapID, pos)
    if not cont or not world then return end
    local wx, wy = world:GetXY()
    return wx, wy, cont
end

-- Player position in yards on the continent, or nil if unavailable.
local function GetPlayerPosition()
    local ok, x, y, continent = pcall(ReadPlayerPosition)
    if not ok then return nil end
    x, y, continent = Plain(x), Plain(y), Plain(continent)
    if x and y and continent then return x, y, continent end
    return nil
end

local function NonEmptyAuraIDs(ids)
    if next(ids) then return ids end
    return { [1] = true }
end

local function CreateAuraTracker(host, slot)
    local getTemplate = C_XMLUtil and C_XMLUtil.GetTemplateInfo
    if not (getTemplate and getTemplate("CustomAuraContainerTemplate")
        and getTemplate("DisableUntrustedLayoutScriptsTemplate")) then
        return nil
    end

    local status = CreateFrame("Frame", nil, host)
    status:SetSize(ELEMENT_SIZE, ELEMENT_SIZE)
    status:SetPoint("TOPLEFT", host, "TOPLEFT")
    status:SetFrameLevel(host:GetFrameLevel() + 10)
    status:EnableMouse(false)

    local ok, auraContainer = pcall(CreateFrame, "AuraContainer", nil, status, "CustomAuraContainerTemplate")
    if not ok or not auraContainer then return nil end
    auraContainer:SetPoint("TOPLEFT", status, "TOPLEFT")
    auraContainer:SetFrameLevel(status:GetFrameLevel())
    auraContainer:SetUnit("player")

    local groupKey = "TotemRangeTracker" .. slot
    local groupOK = pcall(auraContainer.AddAuraGroup, auraContainer, groupKey, "HELPFUL", {
        candidateFilters = { includeSpellIDs = { [1] = true } },
        maxFrameCount = 1,
        layout = { elementWidth = ELEMENT_SIZE + 1, elementHeight = ELEMENT_SIZE },
        initializeFrame = function(auraButton)
            if auraButton.SetMouseMotionEnabled then auraButton:SetMouseMotionEnabled(false) end
            if auraButton.SetMouseClickEnabled then auraButton:SetMouseClickEnabled(false) end
        end,
    })
    if not groupOK then return nil end

    local activeOK, activeClip = pcall(CreateFrame, "Frame", nil, status, "DisableUntrustedLayoutScriptsTemplate")
    local missingOK, missingClip = pcall(CreateFrame, "Frame", nil, status, "DisableUntrustedLayoutScriptsTemplate")
    if not activeOK or not activeClip or not missingOK or not missingClip then return nil end

    activeClip:SetClipsChildren(true)
    activeClip:SetPoint("TOPRIGHT", auraContainer, "TOPRIGHT", -1, 0)
    activeClip:SetPoint("BOTTOMLEFT", status, "BOTTOMLEFT", 0, 0)
    activeClip:SetFrameLevel(status:GetFrameLevel() + 1)

    missingClip:SetClipsChildren(true)
    missingClip:SetPoint("TOPLEFT", auraContainer, "TOPRIGHT", -1, 0)
    missingClip:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT", 0, 0)
    missingClip:SetFrameLevel(status:GetFrameLevel() + 1)

    local inText = activeClip:CreateFontString(nil, "OVERLAY")
    inText:SetFont(STANDARD_TEXT_FONT, AURA_CLIP_IN_TEXT_SIZE, "OUTLINE")
    inText:SetPoint("CENTER", status, "CENTER")
    inText:SetText("IN")
    inText:SetJustifyH("CENTER")
    inText:SetJustifyV("MIDDLE")
    inText:SetTextColor(0.2, 1, 0.2)

    local outText = missingClip:CreateFontString(nil, "OVERLAY")
    outText:SetFont(STANDARD_TEXT_FONT, AURA_CLIP_OUT_TEXT_SIZE, "OUTLINE")
    outText:SetPoint("CENTER", status, "CENTER")
    outText:SetText("OUT")
    outText:SetJustifyH("CENTER")
    outText:SetJustifyV("MIDDLE")
    outText:SetTextColor(1, 0.3, 0.3)

    activeClip:SetAlpha(0)
    missingClip:SetAlpha(0)
    auraContainer:SetEnabled(true)

    return {
        container = auraContainer,
        groupKey = groupKey,
        activeClip = activeClip,
        missingClip = missingClip,
    }
end

local function SetAuraIndicatorVisible(slot, visible, hasBuff)
    local tracker = auraTrackers[slot]
    local icon = icons[slot]
    if not icon then return end
    if icon.auraStatusVisible == visible and icon.auraStatusBuff == hasBuff then return end
    local alpha = visible and 1 or 0

    if visible and hasBuff ~= nil then
        if tracker then
            tracker.activeClip:SetAlpha(0)
            tracker.missingClip:SetAlpha(0)
        end
        icon.auraText:SetText(hasBuff and "IN" or "OUT")
        icon.auraText:SetTextColor(hasBuff and 0.2 or 1, hasBuff and 1 or 0.3, hasBuff and 0.2 or 0.3)
        icon.auraText:Show()
    elseif visible and tracker then
        icon.auraText:Hide()
        tracker.activeClip:SetAlpha(alpha)
        tracker.missingClip:SetAlpha(alpha)
    else
        icon.auraText:Hide()
        if tracker then
            tracker.activeClip:SetAlpha(0)
            tracker.missingClip:SetAlpha(0)
        end
    end
    icon.dist:SetShown(not visible)
    icon.auraStatusVisible = visible
    icon.auraStatusBuff = hasBuff
    if tracker then
        tracker.visible = visible
        tracker.hasBuff = hasBuff
    end
end

local function ApplyAuraFilter(slot, totemName, force)
    local tracker = auraTrackers[slot]
    local buffName = TOTEM_AURA_BUFFS[NormalizeTotemName(totemName)]
    local key = buffName and buffName:lower()
    local ids = key and auraSpellIDs[key]
    if not tracker or not key or not auraSpellIDReady[key] or not ids or not next(ids) then
        if tracker then tracker.filterName = nil end
        return false
    end
    if not force and tracker.filterName == totemName then return true end

    local now = GetTime()
    if not force and tracker.attemptName == totemName and now - tracker.lastAttempt < 1 then
        return false
    end
    tracker.attemptName = totemName
    tracker.lastAttempt = now

    local setFilters = tracker.container.SetAuraGroupCandidateFilters
    if not setFilters then
        tracker.filterName = nil
        return false
    end
    local ok = pcall(setFilters,
        tracker.container, tracker.groupKey, { includeSpellIDs = NonEmptyAuraIDs(ids) })
    if ok then
        tracker.filterName = totemName
        return true
    end
    tracker.filterName = nil
    return false
end

local function SpellName(spellID)
    if C_Spell and C_Spell.GetSpellName then
        local ok, name = pcall(C_Spell.GetSpellName, spellID)
        if ok then return Plain(name) end
    elseif GetSpellInfo then
        local ok, name = pcall(GetSpellInfo, spellID)
        if ok then return Plain(name) end
    end
end

local function SpellIDForName(name)
    if C_Spell and C_Spell.GetSpellInfo then
        local ok, info = pcall(C_Spell.GetSpellInfo, name)
        if ok and info then return Plain(info.spellID) end
    elseif GetSpellInfo then
        local ok, _, _, _, _, _, _, spellID = pcall(GetSpellInfo, name)
        if ok then return Plain(spellID) end
    end
end

local function ScanAuraSpellIDs()
    local stopAt = debugprofilestop() + AURA_SCAN_BUDGET_MS
    while auraScanNext <= AURA_SCAN_MAX_ID do
        local name = SpellName(auraScanNext)
        if name then
            local key = name:lower()
            if auraScanTargets[key] then
                auraSpellIDs[key][auraScanNext] = true
            end
        end
        auraScanNext = auraScanNext + 1
        if auraScanNext % 500 == 0 and debugprofilestop() > stopAt then break end
    end

    if auraScanNext > AURA_SCAN_MAX_ID then
        auraScanner:SetScript("OnUpdate", nil)
        local saved = TotemRangeDB.totemAuraSpellIDs
        for key in pairs(auraScanTargets) do
            if next(auraSpellIDs[key]) then
                saved[key] = auraSpellIDs[key]
                auraSpellIDReady[key] = true
            else
                saved[key] = nil
                auraSpellIDReady[key] = nil
            end
        end
        auraScanTargets = {}
        for slot = 1, NUM_SLOTS do
            if active[slot] then ApplyAuraFilter(slot, active[slot].name, true) end
        end
    end
end

local function InitializeAuraSpellIDs()
    local saved = TotemRangeDB.totemAuraSpellIDs
    if type(saved) ~= "table" then
        saved = {}
        TotemRangeDB.totemAuraSpellIDs = saved
    end

    for _, buffName in pairs(TOTEM_AURA_BUFFS) do
        local key = buffName:lower()
        if not auraSpellIDs[key] then
            auraSpellIDs[key] = {}
            local cached = saved[key]
            if type(cached) == "table" and next(cached) then
                for spellID in pairs(cached) do
                    if type(spellID) == "number" then auraSpellIDs[key][spellID] = true end
                end
                auraSpellIDReady[key] = next(auraSpellIDs[key]) ~= nil
            else
                auraScanTargets[key] = buffName
                local spellID = SpellIDForName(buffName)
                if spellID then auraSpellIDs[key][spellID] = true end
            end
        end
    end

    if next(auraScanTargets) then
        auraScanNext = 1
        auraScanner:SetScript("OnUpdate", ScanAuraSpellIDs)
    end
end

local lastAuraCheckLog = {}

local function LogTotemAuraCheck(slot, totemName, buffName, hasBuff, matchedName, matchedID, matchedBy, filterApplied)
    if not (TotemRangeSettings and TotemRangeSettings.debugLogging) then return end

    local detail
    if hasBuff == true then
        detail = string.format("matched %s (ID %s) by %s",
            matchedName or buffName, tostring(matchedID or "unknown"), matchedBy or "aura")
    elseif hasBuff == false then
        detail = "expected buff not found in readable player buffs"
    else
        detail = "direct aura read unavailable; AuraContainer filter "
            .. (filterApplied and "applied" or "not applied")
    end

    local line = string.format("Aura check slot %d: placed=%s, lookup=%s, %s.",
        slot, totemName, buffName or "unmapped", detail)
    if lastAuraCheckLog[slot] ~= line then
        debugChat(line)
        lastAuraCheckLog[slot] = line
    end
end

local function LearnTotemAuraSpellIDs()
    if TotemRangeSettings and TotemRangeSettings.hideInInstances and IsInInstance() then return end
    if InCombatLockdown() or not (C_UnitAuras and C_UnitAuras.GetBuffDataByIndex) then return end
    local saved = TotemRangeDB.totemAuraSpellIDs
    if type(saved) ~= "table" then
        saved = {}
        TotemRangeDB.totemAuraSpellIDs = saved
    end
    local changed = {}
    local trackedKeys, matches = {}, {}
    for slot = 1, NUM_SLOTS do
        local totem = active[slot]
        local buffName = totem and totem.buffName
        if buffName then trackedKeys[buffName:lower()] = true end
    end

    local readable = false
    for index = 1, 40 do
        local ok, aura = pcall(C_UnitAuras.GetBuffDataByIndex, "player", index, "HELPFUL")
        if ok then
            readable = true
            if not aura then break end
            local spellID, name = Plain(aura.spellId), Plain(aura.name)
            local key = AuraKeyForName(name)
            if spellID and key then
                local ids = auraSpellIDs[key]
                if not ids then
                    ids = {}
                    auraSpellIDs[key] = ids
                end
                if not ids[spellID] then
                    ids[spellID] = true
                    saved[key] = saved[key] or {}
                    saved[key][spellID] = true
                    auraSpellIDReady[key] = true
                    changed[key] = true
                end
            end

            for buffKey in pairs(trackedKeys) do
                if not matches[buffKey] then
                    local ids = auraSpellIDs[buffKey]
                    local idMatch = spellID and ids and ids[spellID]
                    if idMatch or key == buffKey then
                        matches[buffKey] = {
                            hasBuff = true,
                            name = name,
                            spellID = spellID,
                            matchedBy = idMatch and "spell ID" or "name",
                        }
                    end
                end
            end
        end
    end

    if readable then
        for buffKey in pairs(trackedKeys) do
            auraStatusByKey[buffKey] = matches[buffKey] or { hasBuff = false }
        end
    else
        for buffKey in pairs(trackedKeys) do
            auraStatusByKey[buffKey] = nil
        end
    end

    for slot = 1, NUM_SLOTS do
        local totem = active[slot]
        local buffName = totem and totem.buffName
        if buffName and changed[buffName:lower()] then
            ApplyAuraFilter(slot, totem.name, true)
        end
    end
end

-- Moves settings saved by older versions out of TotemRangeDB into TotemRangeSettings.
local function MigrateSettings()
    for _, key in ipairs({ "point", "locked", "scale", "orientation" }) do
        if TotemRangeDB[key] ~= nil then
            if TotemRangeSettings[key] == nil then
                TotemRangeSettings[key] = TotemRangeDB[key]
            end
            TotemRangeDB[key] = nil
        end
    end
end

-- Container: the draggable stack
local container = CreateFrame("Frame", "TotemRangeContainer", UIParent)
container:SetMovable(true)
container:SetClampedToScreen(true)
container:EnableMouse(true)
container:RegisterForDrag("LeftButton")
container:SetScript("OnDragStart", function(self)
    if not TotemRangeSettings.locked then self:StartMoving() end
end)
container:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    TotemRangeSettings.point = { point, relPoint, x, y }
end)

-- Each slot: icon with a duration sweep and a centered distance label
for slot = 1, NUM_SLOTS do
    local f = CreateFrame("Frame", nil, container)
    f:SetSize(ELEMENT_SIZE, ELEMENT_SIZE)
    f:EnableMouse(false)

    local iconSize = ELEMENT_SIZE * 0.78
    local tex = f:CreateTexture(nil, "ARTWORK")
    tex:SetSize(iconSize, iconSize)
    tex:SetPoint("CENTER")
    tex:SetTexCoord(0, 1, 0, 1)
    local mask = f:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask",
        "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(tex)
    tex:AddMaskTexture(mask)
    f.tex = tex

    local border = f:CreateTexture(nil, "OVERLAY")
    border:SetAtlas("UI-HUD-UnitFrame-TotemFrame")
    border:SetSize(ELEMENT_SIZE * 1.02, ELEMENT_SIZE * 1.02)
    border:SetPoint("CENTER", f, "CENTER", ELEMENT_SIZE / 37, -ELEMENT_SIZE * 1.5 / 37)

    -- Duration sweep. Countdown numbers are off so the center shows distance instead.
    local cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
    local timerSize = ELEMENT_SIZE * TIMER_SIZE_RATIO
    cd:SetSize(timerSize, timerSize)
    cd:SetPoint("CENTER")
    cd:SetHideCountdownNumbers(true)
    if cd.SetDrawEdge then cd:SetDrawEdge(false) end
    cd:EnableMouse(false)
    local circleMask = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("CircleMask")
    local swipeTexture = circleMask and (circleMask.file or circleMask.filename)
    if swipeTexture and cd.SetSwipeTexture and cd.SetTexCoordRange
        and circleMask.leftTexCoord and circleMask.topTexCoord
        and circleMask.rightTexCoord and circleMask.bottomTexCoord then
        cd:SetSwipeTexture(swipeTexture)
        cd:SetTexCoordRange(
            { x = circleMask.leftTexCoord, y = circleMask.topTexCoord },
            { x = circleMask.rightTexCoord, y = circleMask.bottomTexCoord })
    end
    f.cd = cd

    -- Distance label, drawn above the sweep
    local label = CreateFrame("Frame", nil, f)
    label:SetAllPoints(f)
    label:SetFrameLevel(cd:GetFrameLevel() + 5)
    label:EnableMouse(false)

    local outOfRangePulse = f:CreateAnimationGroup()
    outOfRangePulse:SetLooping("BOUNCE")
    local fade = outOfRangePulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.2)
    fade:SetDuration(OUT_OF_RANGE_FADE_DURATION)
    fade:SetSmoothing("IN_OUT")
    f.outOfRangePulse = outOfRangePulse

    local dist = label:CreateFontString(nil, "OVERLAY")
    dist:SetFont(STANDARD_TEXT_FONT, DISTANCE_TEXT_SIZE, "OUTLINE")
    dist:SetPoint("CENTER", label, "CENTER", 0, 0)
    dist:SetText("")
    f.dist = dist

    local auraText = label:CreateFontString(nil, "OVERLAY")
    auraText:SetFont(STANDARD_TEXT_FONT, AURA_TEXT_SIZE, "OUTLINE")
    auraText:SetPoint("CENTER", label, "CENTER", 0, 0)
    auraText:SetJustifyH("CENTER")
    auraText:SetJustifyV("MIDDLE")
    auraText:Hide()
    f.auraText = auraText

    auraTrackers[slot] = CreateAuraTracker(f, slot)

    f:Hide()
    icons[slot] = f
end

local function ApplyPosition()
    local p = TotemRangeSettings.point
    container:ClearAllPoints()
    if p then
        container:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        container:SetPoint("CENTER", UIParent, "CENTER", 0, 200)
    end
end

-- Show or hide the stack according to the saved visibility options.
local function ApplyVisibility()
    local hideInInstance = TotemRangeSettings.hideInInstances and IsInInstance()
    if TotemRangeSettings.hidden or hideInInstance then
        container:Hide()
    else
        container:Show()
    end
end

-- Place active slots in a line with no gaps, vertical or horizontal
local function Layout()
    local horizontal = TotemRangeSettings.orientation == "horizontal"
    local index = 0
    for slot = 1, NUM_SLOTS do
        local f = icons[slot]
        if active[slot] then
            f:ClearAllPoints()
            if horizontal then
                f:SetPoint("LEFT", container, "LEFT", index * SLOT_STEP, 0)
            else
                f:SetPoint("TOP", container, "TOP", 0, -index * SLOT_STEP)
            end
            f:Show()
            index = index + 1
        else
            f:Hide()
        end
    end
end

-- Apply scale and orientation to the container, then re-lay the slots
local function ApplyLayout()
    local horizontal = TotemRangeSettings.orientation == "horizontal"
    container:SetScale(TotemRangeSettings.scale or DEFAULT_SCALE)
    if horizontal then
        container:SetSize(NUM_SLOTS * SLOT_STEP - SLOT_GAP, ELEMENT_SIZE)
    else
        container:SetSize(ELEMENT_SIZE, NUM_SLOTS * SLOT_STEP - SLOT_GAP)
    end
    Layout()
    if RefreshConfig then RefreshConfig() end
end

local function ClearSlot(slot)
    active[slot] = nil
    lastText[slot] = nil
    lastState[slot] = nil
    local icon = icons[slot]
    icon.outOfRangePulse:Stop()
    icon:SetAlpha(1)
    icon.tex:SetVertexColor(1, 1, 1)
    icon.dist:SetTextColor(1, 1, 1)
    SetAuraIndicatorVisible(slot, false, nil)
    icon.cd:Clear()
    Layout()
end

local function ClearAllSlots()
    for slot = 1, NUM_SLOTS do
        if active[slot] then ClearSlot(slot) end
    end
end

-- Asks the game whether the totem in a slot still exists. Clears the slot if it doesn't.
-- Returns "gone", "present", or "unknown" (the game hid the answer, e.g. in combat).
local function VerifySlot(slot)
    local ok, have, name = pcall(GetTotemInfo, slot)
    if not ok then return "unknown" end
    have, name = Plain(have), Plain(name)

    if have == false or (have and name == "") then
        if active[slot] then ClearSlot(slot) end
        return "gone"
    end
    if have == true or (have and name) then
        if active[slot] then active[slot].confirmedAt = GetTime() end
        return "present"
    end
    return "unknown"
end

-- Checks every tracked totem against the game (kills, cancels, recalls, expiry).
local function VerifyAll()
    for slot = 1, NUM_SLOTS do
        if active[slot] then VerifySlot(slot) end
    end
end

local function OnTotemUpdate(slot)
    local ok, have, name, _, duration, icon = pcall(GetTotemInfo, slot)
    if not ok then return end
    have, name, duration, icon = Plain(have), Plain(name), Plain(duration), Plain(icon)

    -- Slot is empty
    if have == false or (have and name == "") then
        ClearSlot(slot)
        return
    end

    -- Is this update a new placement? Yes if it follows a totem cast we just saw.
    -- Otherwise only record a totem we don't already track.
    local recent = pendingCast and (GetTime() - pendingCast.time) < PLACE_WINDOW
    if recent and active[slot] and active[slot].placementCastTime == pendingCast.time then
        active[slot].confirmedAt = GetTime()
        return
    end
    if not recent then
        if active[slot] then
            active[slot].confirmedAt = GetTime()
            return
        end
        if not name then return end
    end

    -- Call of the Elements places several totems, so its spell name says nothing about each one
    local isCall = recent and pendingCast.name:find("^Call of") ~= nil

    local tname = name
    if not tname and recent and not isCall then tname = pendingCast.name end
    if not tname and not isCall then tname = lastCastName end
    tname = tname or "Totem"

    local x, y, continent
    if recent and pendingCast.x then
        x, y, continent = pendingCast.x, pendingCast.y, pendingCast.continent
    else
        x, y, continent = GetPlayerPosition()
    end

    local baseName = NormalizeTotemName(tname)
    local buffName = TOTEM_AURA_BUFFS[baseName]
    active[slot] = {
        name = tname,
        baseName = baseName,
        buffName = buffName,
        range = RANGE[baseName] or DEFAULT_RANGE,
        element = ELEMENT[slot],
        placedAt = GetTime(),
        duration = duration or DURATION[baseName] or DEFAULT_DURATION,
        x = x, y = y, continent = continent,
        confirmedAt = GetTime(),
        placementCastTime = recent and pendingCast.time or nil,
    }
    local castID = recent and pendingCast and pendingCast.spellID
    local castName = recent and pendingCast.name or "not captured"
    local castInfo = castID and string.format("%s (ID %d)", castName, castID) or castName
    local inInstance, instanceType = IsInInstance()
    local place = inInstance and (instanceType or "instance") or "open world"
    local combatState = InCombatLockdown() and "combat" or "out of combat"
    debugChat(string.format("Placed %s in %s slot; cast=%s; context=%s, %s; aura lookup: %s -> %s.",
        tname, ELEMENT[slot] or "unknown", castInfo, place, combatState, baseName, buffName or "unmapped"))
    lastAuraCheckLog[slot] = nil
    ApplyAuraFilter(slot, tname)
    LearnTotemAuraSpellIDs()

    -- New totem in this slot: forget the old label and state so the cache starts fresh
    local f = icons[slot]
    f.outOfRangePulse:Stop()
    f:SetAlpha(1)
    f.tex:SetVertexColor(1, 1, 1)
    f.dist:SetTextColor(1, 1, 1)
    lastText[slot] = nil
    lastState[slot] = nil

    -- Icon: the game's totem icon if readable, otherwise the spell's own icon
    local texture = icon
        or (recent and SpellIcon(pendingCast.spellID))
        or QUESTION_ICON
    f.tex:SetTexture(texture)

    f.cd:SetCooldown(active[slot].placedAt, active[slot].duration)
    Layout()
end

local lastVerify = 0

local function UpdateIcons()
    if TotemRangeSettings and TotemRangeSettings.hidden then return end
    if not next(active) then return end  -- nothing placed, nothing to do
    if TotemRangeSettings and TotemRangeSettings.hideInInstances and IsInInstance() then
        if container:IsShown() then container:Hide() end
        return
    elseif not container:IsShown() then
        container:Show()
    end

    local now = GetTime()

    -- Poll the game: a totem that is gone clears at once. Hidden answers keep the icon.
    if now - lastVerify >= VERIFY_INTERVAL then
        lastVerify = now
        VerifyAll()
    end

    local hasKnownTotemPosition = false
    for slot = 1, NUM_SLOTS do
        local totem = active[slot]
        if totem and totem.x and totem.y then
            hasKnownTotemPosition = true
            break
        end
    end
    local px, py, pcont
    if hasKnownTotemPosition then
        px, py, pcont = GetPlayerPosition()
    end
    local inInstance = IsInInstance()
    local inCombat = InCombatLockdown()
    for slot = 1, NUM_SLOTS do
        local t = active[slot]
        if t then
            -- The timer only ends an icon when the game has not confirmed the totem recently
            local confirmed = t.confirmedAt and (now - t.confirmedAt) < VERIFY_INTERVAL * 3
            if not confirmed and now - t.placedAt >= t.duration then
                ClearSlot(slot)
            else
                local f = icons[slot]
                local range = t.range
                local auraTracker = auraTrackers[slot]

                -- dist stays nil when the player's position or the totem's position is unknown
                local dist
                if px and t.x and pcont == t.continent then
                    dist = math.sqrt((px - t.x) ^ 2 + (py - t.y) ^ 2)
                end

                if auraTracker and auraTracker.filterName ~= t.name then
                    ApplyAuraFilter(slot, t.name)
                end

                local buffName = t.buffName
                local needsAuraFallback = inInstance and dist == nil and buffName
                if needsAuraFallback then
                    LogActiveBuffs("checking " .. buffName, false)
                end
                local hasBuff, matchedName, matchedID, matchedBy
                if needsAuraFallback and not inCombat then
                    local cachedAura = auraStatusByKey[buffName:lower()]
                    if cachedAura then
                        hasBuff = cachedAura.hasBuff
                        matchedName = cachedAura.name
                        matchedID = cachedAura.spellID
                        matchedBy = cachedAura.matchedBy
                    end
                end
                local filterApplied = auraTracker and auraTracker.filterName == t.name
                local showAuraStatus = needsAuraFallback and (hasBuff ~= nil or filterApplied) or false
                if needsAuraFallback then
                    LogTotemAuraCheck(slot, t.name, buffName, hasBuff, matchedName, matchedID, matchedBy, filterApplied)
                end
                SetAuraIndicatorVisible(slot, showAuraStatus, hasBuff)

                -- Only touch the label when its text actually changed
                local text = dist and string.format("%d/%d", math.floor(dist + 0.5), range)
                    or string.format("?/%d", range)
                if text ~= lastText[slot] then
                    f.dist:SetText(text)
                    lastText[slot] = text
                end

                local state
                if dist ~= nil then
                    state = dist > range and "out" or "ok"
                elseif needsAuraFallback and hasBuff ~= nil then
                    state = hasBuff and "ok" or "out"
                else
                    state = "unknown"
                end

                if state == "out" then
                    if lastState[slot] ~= "out" then
                        f.tex:SetVertexColor(1, 0.35, 0.35)
                        f.dist:SetTextColor(1, 0.3, 0.3)
                        f.outOfRangePulse:Play()
                    end
                elseif lastState[slot] == "out" then
                    f.outOfRangePulse:Stop()
                    f:SetAlpha(1)
                    f.tex:SetVertexColor(1, 1, 1)
                    f.dist:SetTextColor(1, 1, 1)
                end
                lastState[slot] = state
            end
        end
    end
end

C_Timer.NewTicker(UPDATE_INTERVAL, UpdateIcons)

-- Describes the saved location in words
local function DescribeLocation()
    local p = TotemRangeSettings.point
    if not p then
        return "default (center of screen, 200 px up)"
    end
    return string.format("anchor %s, offset x %.0f, y %.0f", p[1], p[3], p[4])
end

local function ShowStatus()
    chat("Location: " .. DescribeLocation())
    chat(string.format("Scale: %.2f", TotemRangeSettings.scale or DEFAULT_SCALE))
    chat("Orientation: " .. (TotemRangeSettings.orientation or DEFAULT_ORIENTATION))
    chat("Locked: " .. (TotemRangeSettings.locked and "yes" or "no"))
    chat("Shown: " .. (TotemRangeSettings.hidden and "no" or "yes"))
end

---------------------------------------------------------------------------
-- Config window
---------------------------------------------------------------------------
local configFrame = CreateFrame("Frame", "TotemRangeConfig", UIParent, "BasicFrameTemplateWithInset")
configFrame:SetSize(300, 280)
configFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
configFrame:SetFrameStrata("DIALOG")
configFrame:SetMovable(true)
configFrame:EnableMouse(true)
configFrame:RegisterForDrag("LeftButton")
configFrame:SetScript("OnDragStart", configFrame.StartMoving)
configFrame:SetScript("OnDragStop", configFrame.StopMovingOrSizing)
configFrame:SetClampedToScreen(true)
configFrame:Hide()
tinsert(UISpecialFrames, "TotemRangeConfig") -- closes with Escape

configFrame.TitleText:SetText("Totem Range")

-- Scale slider
local scaleLabel = configFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
scaleLabel:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 20, -40)
scaleLabel:SetText("Scale")

local scaleSlider = CreateFrame("Slider", "TotemRangeScaleSlider", configFrame, "OptionsSliderTemplate")
scaleSlider:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 20, -60)
scaleSlider:SetWidth(240)
scaleSlider:SetMinMaxValues(MIN_SCALE, MAX_SCALE)
scaleSlider:SetValueStep(0.05)
scaleSlider:SetObeyStepOnDrag(true)
if scaleSlider.Low then scaleSlider.Low:SetText(tostring(MIN_SCALE)) end
if scaleSlider.High then scaleSlider.High:SetText(tostring(MAX_SCALE)) end
scaleSlider:SetScript("OnValueChanged", function(self, value)
    local v = math.floor(value * 100 + 0.5) / 100
    if self.text then self.text:SetText(string.format("%.2f", v)) end
    if configFrame.syncing then return end
    TotemRangeSettings.scale = v
    ApplyLayout()
end)
scaleSlider.text = scaleSlider.Text

-- Orientation buttons
local orientLabel = configFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
orientLabel:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 20, -100)
orientLabel:SetText("Orientation")

local vertBtn = CreateFrame("Button", nil, configFrame, "UIPanelButtonTemplate")
vertBtn:SetSize(110, 24)
vertBtn:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 20, -120)
vertBtn:SetText("Vertical")
vertBtn:SetScript("OnClick", function()
    TotemRangeSettings.orientation = "vertical"
    ApplyLayout()
end)

local horizBtn = CreateFrame("Button", nil, configFrame, "UIPanelButtonTemplate")
horizBtn:SetSize(110, 24)
horizBtn:SetPoint("LEFT", vertBtn, "RIGHT", 10, 0)
horizBtn:SetText("Horizontal")
horizBtn:SetScript("OnClick", function()
    TotemRangeSettings.orientation = "horizontal"
    ApplyLayout()
end)

-- Lock checkbox
local lockCheck = CreateFrame("CheckButton", "TotemRangeLockCheck", configFrame, "UICheckButtonTemplate")
lockCheck:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 16, -160)
lockCheck.text = lockCheck.Text or _G["TotemRangeLockCheckText"]
if lockCheck.text then lockCheck.text:SetText("Lock position (prevent dragging)") end
lockCheck:SetScript("OnClick", function(self)
    TotemRangeSettings.locked = self:GetChecked() and true or false
    RefreshConfig()
end)

local hideCheck = CreateFrame("CheckButton", "TotemRangeHideCheck", configFrame, "UICheckButtonTemplate")
hideCheck:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 16, -190)
hideCheck.text = hideCheck.Text or _G["TotemRangeHideCheckText"]
if hideCheck.text then hideCheck.text:SetText("Hide tracker") end
hideCheck:SetScript("OnClick", function(self)
    if configFrame.syncing then return end
    TotemRangeSettings.hidden = self:GetChecked() and true or false
    ApplyVisibility()
end)

local hideInInstancesCheck = CreateFrame("CheckButton", "TotemRangeHideInInstancesCheck", configFrame, "UICheckButtonTemplate")
hideInInstancesCheck:SetPoint("TOPLEFT", configFrame, "TOPLEFT", 16, -220)
hideInInstancesCheck.text = hideInInstancesCheck.Text or _G["TotemRangeHideInInstancesCheckText"]
if hideInInstancesCheck.text then hideInInstancesCheck.text:SetText("Hide in instances (skip updates)") end
hideInInstancesCheck:SetScript("OnClick", function(self)
    if configFrame.syncing then return end
    TotemRangeSettings.hideInInstances = self:GetChecked() and true or false
    ApplyVisibility()
end)

-- Copies the saved settings into the window's controls without triggering their handlers
function RefreshConfig()
    if not configFrame:IsShown() and not configFrame.everShown then return end
    configFrame.syncing = true

    scaleSlider:SetValue(TotemRangeSettings.scale or DEFAULT_SCALE)
    if scaleSlider.text then
        scaleSlider.text:SetText(string.format("%.2f", TotemRangeSettings.scale or DEFAULT_SCALE))
    end

    local horizontal = TotemRangeSettings.orientation == "horizontal"
    vertBtn:SetEnabled(horizontal)
    horizBtn:SetEnabled(not horizontal)

    lockCheck:SetChecked(TotemRangeSettings.locked and true or false)
    hideCheck:SetChecked(TotemRangeSettings.hidden and true or false)
    hideInInstancesCheck:SetChecked(TotemRangeSettings.hideInInstances and true or false)

    configFrame.syncing = false
end

configFrame:SetScript("OnShow", function(self)
    self.everShown = true
    RefreshConfig()
end)

local function ToggleConfig()
    if configFrame:IsShown() then
        configFrame:Hide()
    else
        configFrame:Show()
    end
end

local settingsPanel = CreateFrame("Frame", "TotemRangeSettingsPanel", UIParent)
settingsPanel.name = "Totem Range Tracker"

local settingsTitle = settingsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
settingsTitle:SetPoint("TOPLEFT", settingsPanel, "TOPLEFT", 16, -16)
settingsTitle:SetText("Totem Range Tracker")

local settingsDescription = settingsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
settingsDescription:SetPoint("TOPLEFT", settingsTitle, "BOTTOMLEFT", 0, -12)
settingsDescription:SetWidth(550)
settingsDescription:SetJustifyH("LEFT")
settingsDescription:SetText("Open the Totem Range Tracker configuration window to adjust its scale, orientation, and position.")

local openConfigButton = CreateFrame("Button", nil, settingsPanel, "UIPanelButtonTemplate")
openConfigButton:SetSize(220, 28)
openConfigButton:SetPoint("TOPLEFT", settingsDescription, "BOTTOMLEFT", 0, -16)
openConfigButton:SetText("Open Totem Range Tracker")
openConfigButton:SetScript("OnClick", ToggleConfig)

if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local category = Settings.RegisterCanvasLayoutCategory(settingsPanel, settingsPanel.name)
    Settings.RegisterAddOnCategory(category)
elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(settingsPanel)
end

-- Events
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_TOTEM_UPDATE")
events:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UNIT_AURA")
events:SetScript("OnEvent", function(_, event, arg1, _, arg3)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        TotemRangeDB = TotemRangeDB or {}
        TotemRangeDB.log = nil  -- the cast log was removed; clear any left from older versions
        InitializeAuraSpellIDs()
        TotemRangeSettings = TotemRangeSettings or {}
        MigrateSettings()
        TotemRangeSettings.scale = TotemRangeSettings.scale or DEFAULT_SCALE
        TotemRangeSettings.orientation = TotemRangeSettings.orientation or DEFAULT_ORIENTATION
        TotemRangeSettings.hidden = TotemRangeSettings.hidden or false
        TotemRangeSettings.hideInInstances = TotemRangeSettings.hideInInstances == true
        TotemRangeSettings.debugLogging = TotemRangeSettings.debugLogging == true
        ApplyPosition()
        ApplyLayout()
        ApplyVisibility()
    elseif event == "PLAYER_REGEN_ENABLED" then
        LearnTotemAuraSpellIDs()
        for slot = 1, NUM_SLOTS do
            if active[slot] then ApplyAuraFilter(slot, active[slot].name, true) end
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        LearnTotemAuraSpellIDs()
        ApplyVisibility()
    elseif event == "UNIT_AURA" and arg1 == "player" then
        LearnTotemAuraSpellIDs()
    elseif event == "PLAYER_TOTEM_UPDATE" then
        OnTotemUpdate(arg1)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" and arg1 == "player" then
        local spellName = SpellName(arg3)
        if arg3 == TOTEM_RECALL_SPELL or spellName == TOTEM_RECALL_NAME then
            ClearAllSlots()
            pendingCast = nil
            lastCastName = nil
            return
        end

        if arg3 == TOTEM_CALL_SPELL or spellName == TOTEM_CALL_NAME then
            local x, y, continent = GetPlayerPosition()
            for slot = 1, NUM_SLOTS do
                local totem = active[slot]
                if totem then
                    totem.x, totem.y, totem.continent = x, y, continent
                end
            end
            pendingCast = nil
            lastCastName = nil
            return
        end

        if spellName and (spellName:find("Totem") or spellName:find("Call of")) then
            local x, y, continent = GetPlayerPosition()
            pendingCast = {
                name = spellName,
                spellID = arg3,
                x = x, y = y, continent = continent,
                time = GetTime(),
            }
            if not spellName:find("^Call of") then
                lastCastName = spellName
            end
        end
    end
end)

-- Slash commands
SLASH_TOTEMRANGE1 = "/totemrange"
SlashCmdList["TOTEMRANGE"] = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")

    if cmd == "" then
        ToggleConfig()
    elseif cmd == "lock" then
        TotemRangeSettings.locked = true
        chat("Locked.")
        RefreshConfig()
    elseif cmd == "unlock" then
        TotemRangeSettings.locked = false
        chat("Unlocked. Drag the stack to move it.")
        RefreshConfig()
    elseif cmd == "hide" then
        TotemRangeSettings.hidden = true
        ApplyVisibility()
        chat("Stack hidden. Use /totemrange show to bring it back.")
        RefreshConfig()
    elseif cmd == "show" then
        TotemRangeSettings.hidden = false
        ApplyVisibility()
        chat("Stack shown.")
        RefreshConfig()
    elseif cmd == "reset" then
        TotemRangeSettings.point = nil
        ApplyPosition()
        chat("Position reset.")
    elseif cmd == "status" then
        ShowStatus()
    elseif cmd == "buffs" then
        LogActiveBuffs("manual", true)
    elseif cmd == "logging" then
        if arg == "" or arg == "toggle" then
            TotemRangeSettings.debugLogging = not TotemRangeSettings.debugLogging
        elseif arg == "on" then
            TotemRangeSettings.debugLogging = true
        elseif arg == "off" then
            TotemRangeSettings.debugLogging = false
        else
            chat("Usage: /totemrange logging [on|off|toggle]")
            return
        end
        lastAuraCheckLog = {}
        lastBuffLogAt = {}
        lastBuffLogSnapshot = {}
        chat("Diagnostic logging " .. (TotemRangeSettings.debugLogging and "enabled." or "disabled."))
    elseif cmd == "set" then
        local s, o = arg:match("^(%S+)%s+(%S+)$")
        if not s then
            chat("Usage: /totemrange set <scale> <horizontal|vertical>  (example: /totemrange set 1.5 h)")
            return
        end
        local n = tonumber(s)
        if not n or n < MIN_SCALE or n > MAX_SCALE then
            chat(string.format("Scale must be between %.1f and %.1f.", MIN_SCALE, MAX_SCALE))
            return
        end
        local orientation
        if o == "horizontal" or o == "h" then
            orientation = "horizontal"
        elseif o == "vertical" or o == "v" then
            orientation = "vertical"
        else
            chat("Orientation must be horizontal (h) or vertical (v).")
            return
        end
        TotemRangeSettings.scale = n
        TotemRangeSettings.orientation = orientation
        ApplyLayout()
        ShowStatus()
    elseif cmd == "scale" then
        local n = tonumber(arg)
        if not n then
            chat(string.format("Current scale: %.2f. Usage: /totemrange scale <%.1f-%.1f>",
                TotemRangeSettings.scale, MIN_SCALE, MAX_SCALE))
        elseif n < MIN_SCALE or n > MAX_SCALE then
            chat(string.format("Scale must be between %.1f and %.1f.", MIN_SCALE, MAX_SCALE))
        else
            TotemRangeSettings.scale = n
            ApplyLayout()
            chat(string.format("Scale set to %.2f.", n))
        end
    elseif cmd == "horizontal" or cmd == "h" then
        TotemRangeSettings.orientation = "horizontal"
        ApplyLayout()
        chat("Stack set to horizontal.")
    elseif cmd == "vertical" or cmd == "v" then
        TotemRangeSettings.orientation = "vertical"
        ApplyLayout()
        chat("Stack set to vertical.")
    else
        chat("Commands: /totemrange (opens the window) | lock | unlock | hide | show | reset | status | buffs | logging [on|off|toggle] | set <scale> <h|v> | scale <0.5-3> | horizontal | vertical")
    end
end
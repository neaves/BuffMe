local PARTY_UNITS = { "player", "party1", "party2", "party3", "party4" }

-- TOTEM HARVESTING (2026-12-08, user request): Shaman totems are a persistent minion
-- that applies an aura to nearby group members -- the user wants to add curated
-- support for them (SpellDB.lua already has `auraToTypeGroup` entries like
-- "manaspringtotem"/"watertotems" for RECOGNIZING a totem buff by name, but nothing
-- castable yet). Before any of that can be built, we need to confirm what the totem's
-- own AURA actually looks like in this client's aura data -- its exact display name,
-- numeric spellId, and `sourceUnit` (the user's hunch is it's cast by the totem
-- minion, not the shaman player unit directly, which would need its own handling
-- distinct from every other buff in this addon). Logs the FIRST time any new
-- totem-related aura is seen this session (gated behind diagnosticMode, same as every
-- other BuffMe_Debug call, so it's free when off) -- read BuffMeCharDB.diagnosticLog
-- after a shaman party member drops totems nearby. Remove once totems are curated.
--
-- CORRECTED (2026-12-08, real in-game data): "Stoneskin Totem" (spellId 8071) grants
-- an aura named just "Stoneskin" -- the applied aura drops the "Totem" suffix the
-- summon SPELL has, so matching on the AURA name alone (the original version of this
-- check) misses almost every totem. Broadened to ALSO fire whenever an aura's
-- sourceUnit isn't one of the handful of tokens every other buff in this addon is
-- ever cast from ("player"/partyN) -- a totem minion's sourceUnit (if the real API
-- even exposes one for it) should show up as exactly this kind of unusual value.
local STANDARD_CASTERS = {
    player = true, party1 = true, party2 = true, party3 = true, party4 = true, target = true,
}
local seenTotemAuras = {}
local function HarvestTotemAura(unit, buffName, normalName, casterUnit, duration, spellId)
    local looksLikeTotem = normalName:find("totem") or (casterUnit and not STANDARD_CASTERS[casterUnit])
    if not looksLikeTotem then return end
    local key = normalName .. "|" .. tostring(casterUnit)
    if seenTotemAuras[key] then return end
    seenTotemAuras[key] = true
    BuffMe_Debug("TOTEM HARVEST: aura=\"" .. buffName .. "\" unit=" .. unit ..
        " spellId=" .. tostring(spellId) .. " sourceUnit=" .. tostring(casterUnit) ..
        " duration=" .. tostring(duration))
end

-- true if `unit` is the player or a party-member token — used to gate partyOnly spells,
-- which can be targeted via any non-party unit token (the BuffMe button's "target",
-- Clique's "mouseover", etc.), not just "target".
local function IsPartyUnit(unit)
    for _, u in ipairs(PARTY_UNITS) do
        if u == unit then return true end
    end
    return false
end

-- CONFIRMED (2026-11-28, in-game error, NOT during combat -- a separate restriction
-- from the combat-only aura-read wall elsewhere in this addon): UnitExists/
-- UnitIsDeadOrGhost can return a Secret Value boolean for a non-party unit
-- token like "target", even one GetCandidateUnits() already validated as a friendly
-- player -- "attempt to perform boolean test on a secret boolean value" when used
-- directly in an `and`/`if` chain, or even compared with `==`. Every raw call below is
-- routed through BuffMe_SafeBool (defined in BuffMe.lua, used globally the same way
-- BuffMe_UnitBuffCompat is) first, which converts an unreadable secret result to nil
-- before it's ever tested, rather than guarding only the final `if`.
--
-- RANGE IS DELIBERATELY NOT CHECKED HERE ANYMORE (2026-12-07, user report: BuffMe got
-- permanently stuck suggesting Blessing of Might for an out-of-range party member,
-- "Out of range" erroring on every click, and never falling through to a reachable
-- party member instead). History: UnitInRange was designed for party/raid frames and
-- reliably returned a real true/false for a partyN token on Ascension, with nil
-- reserved for non-party tokens like "target" -- but on THIS client UnitInRange(partyN)
-- returns nil even for a party member standing right next to the player (confirmed
-- in-game), so there is no reliable signal left in UnitInRange to gate candidacy on at
-- all. Worse, gating candidacy itself (excluding the whole unit before any typeGroup is
-- even considered) is the wrong altitude anyway: range is a property of the SPELL being
-- cast, not the unit, and rejecting the unit outright meant one out-of-range buff
-- permanently blocked every OTHER typeGroup/unit from ever being reached, since
-- GetNextCast's priority search just kept re-selecting the same (unreachable) best
-- candidate every tick. See CanCastSpellOnUnit below (modeled on TellMeWhen's bundled
-- LibSpellRange-1.0 / C_Spell.IsSpellInRange) for the real, per-spell replacement,
-- applied at the point a specific spell+unit pairing is chosen in BuffMe_GetNextCast --
-- not here.
local function IsUsableCandidate(unit)
    local label = unit .. " (" .. (UnitName(unit) or "?") .. ")"
    local exists = BuffMe_SafeBool(UnitExists(unit))
    if not exists then
        BuffMe_Debug("IsUsableCandidate: " .. label .. " excluded -- UnitExists false/secret")
        return false
    end
    local dead = BuffMe_SafeBool(UnitIsDeadOrGhost(unit))
    if dead == nil or dead then
        BuffMe_Debug("IsUsableCandidate: " .. label .. " excluded -- dead=" .. tostring(dead))
        return false
    end
    return true
end

-- Per-spell range check, replacing the unreliable generic UnitInRange gate above.
-- C_Spell.IsSpellInRange (confirmed available on this client -- TellMeWhen bundles
-- LibSpellRange-1.0, which prefers this exact API and is confirmed working here per
-- wow-forever-addon-dev's ground-truth list) checks range for the ACTUAL spell about to
-- be cast against the ACTUAL target unit, which is the precise question GetNextCast
-- needs answered -- unlike UnitInRange, which only ever answered "is this unit within
-- some generic interact/party-frame range," not "can this specific buff reach them."
-- Returns true unless the spell+unit pairing is CONFIRMED out of range; an unreadable
-- secret value, a missing API, or "this spell has no range restriction" (e.g. nil from
-- IsSpellInRange) all fall back to "allow it" -- a genuine out-of-range cast still fails
-- with a clear, harmless server error, same reasoning the old UnitInRange comment used.
local function CanCastSpellOnUnit(spellId, unit)
    if unit == "player" or not spellId then return true end
    if not (C_Spell and C_Spell.IsSpellInRange) then return true end
    local inRange = BuffMe_SafeBool(C_Spell.IsSpellInRange(spellId, unit))
    return inRange ~= false
end

-- Build the live candidate unit list: party members + current friendly non-party target.
-- "target" is appended only when outside combat, the target is a player, is friendly,
-- cannot be attacked by the player (guards against PvP-flagged same-faction players and
-- opposite-faction targets where UnitIsFriend may behave unexpectedly on private servers),
-- and is not already one of the party tokens (avoids double-counting a party member
-- who is also the current target).
local function GetCandidateUnits()
    local units = {}
    for _, u in ipairs(PARTY_UNITS) do
        if UnitExists(u) and BuffMe_IsTrivialTarget(u) then
            -- DIAGNOSTIC (2026-12-07): trivialTargets is session-only and keyed by GUID
            -- (BuffMe.lua) -- if a unit got flagged here by an earlier misfire this
            -- session, they're silently excluded from candidacy for every remaining
            -- GetNextCast call with no trace anywhere else.
            BuffMe_Debug("GetCandidateUnits: \"" .. u .. "\" (" .. (UnitName(u) or "?") ..
                ") excluded -- flagged trivial this session")
        else
            units[#units + 1] = u
        end
    end
    -- "target" validation chain, SafeBool-guarded throughout (see IsUsableCandidate's
    -- comment above): any of these can return a Secret Value for a non-party unit
    -- token, confirmed in-game even for an otherwise-legitimate friendly player target.
    -- A secret/unreadable result excludes "target" from candidacy -- conservative, same
    -- reasoning as IsUsableCandidate.
    local targetExists  = BuffMe_SafeBool(UnitExists("target"))
    local targetIsPlayer = targetExists and BuffMe_SafeBool(UnitIsPlayer("target"))
    local targetIsFriend = targetIsPlayer and BuffMe_SafeBool(UnitIsFriend("player", "target"))
    local targetCanAttack = targetIsFriend and BuffMe_SafeBool(UnitCanAttack("player", "target"))
    if not InCombatLockdown()
       and targetExists
       and targetIsPlayer
       and targetIsFriend
       and targetCanAttack == false
       and not BuffMe_IsTrivialTarget("target") then
        local alreadyIn = false
        for _, u in ipairs(PARTY_UNITS) do
            if UnitExists(u) and BuffMe_SafeBool(UnitIsUnit("target", u)) then
                alreadyIn = true
                break
            end
        end
        if not alreadyIn then
            units[#units + 1] = "target"
        end
    elseif targetExists then
        -- DIAGNOSTIC (2026-12-07, user report: BuffMe never suggested anything for
        -- Ester Cabaret -- GetNextCast's own trace is silent about "target" whenever
        -- IsUsableCandidate/GetCandidateUnits excludes it, with no reason ever logged).
        -- This exists to catch the Secret-Value failure mode documented above: if
        -- UnitIsPlayer/UnitIsFriend/UnitCanAttack return an unreadable secret for this
        -- target, SafeBool turns it into nil and the whole inclusion chain silently
        -- fails even for a perfectly normal friendly player.
        BuffMe_Debug("GetCandidateUnits: \"target\" excluded -- inCombat=" ..
            tostring(InCombatLockdown()) .. " isPlayer=" .. tostring(targetIsPlayer) ..
            " isFriend=" .. tostring(targetIsFriend) .. " canAttack=" .. tostring(targetCanAttack) ..
            " trivial=" .. tostring(BuffMe_IsTrivialTarget("target")))
    end
    return units
end

-- Scan all live party members' buffs.
-- Returns: { [unit] = { [normalizedAuraName] = { auraName, caster, typeGroup, effectSig } } }
-- effectSig is set only for external buffs (caster ~= "player") matched via effectGroups.
-- It lets GetNextCast distinguish "our spell covers the typeGroup" from "an external buff
-- covers only this specific effect sig" — the latter still leaves room for sibling spells
-- in the same typeGroup whose effects haven't been covered.
local function ScanPartyAuras()
    -- Build a reverse index: normalName → sig, from the persisted effectGroups table.
    -- This lets us tag already-registered external buffs with their sig in O(1) without
    -- re-reading tooltips on every scan (tooltip reads are only needed for truly new buffs).
    local effectSigByNorm = {}
    for sig, egEntry in pairs(BuffMeCharDB.effectGroups) do
        for normalName in pairs(egEntry.members) do
            effectSigByNorm[normalName] = sig
        end
    end

    -- CONFIRMED (2026-12-01, user report -- a dungeon party's "blessings" typeGroup
    -- stopped being suggested at all): BuffMe_RegisterAuraInTypeGroup permanently writes
    -- ANY effectGroup-matched external buff straight into auraToTypeGroup (e.g.
    -- "Winterfall Firewater", a raid consumable that happens to share Blessing of Might's
    -- exact tooltip text, got promoted into the "blessings" typeGroup this session). Once
    -- there, every later scan hit the fast `auraToTypeGroup[normalName]` lookup below and
    -- got treated as FULL typeGroup coverage -- not the sig-specific partial coverage the
    -- effectGroup system exists to provide -- so simply having that consumable active
    -- silently blocked Might/Wisdom/Kings from ever being suggested again. Only a real
    -- castable spell's own auraName should ever grant full coverage via the coarse
    -- auraToTypeGroup table; anything else must always resolve through its specific
    -- effect sig (partial coverage), every scan, not just on first discovery.
    local ownSpellAuraNames = {}
    for _, entry in pairs(BuffMeCharDB.spells) do
        ownSpellAuraNames[BuffMe_NormalizeName(entry.auraName)] = true
    end

    local candidates = GetCandidateUnits()
    local auraMap = {}
    for _, unit in ipairs(candidates) do
        if BuffMe_SafeBool(UnitExists(unit)) then
            auraMap[unit] = {}
            local i = 1
            while true do
                local buffName, _, _, _, _, duration, _, casterUnit, _, spellId =
                    BuffMe_UnitBuffCompat(unit, i)
                if not buffName then break end
                local normalName = BuffMe_NormalizeName(buffName)
                HarvestTotemAura(unit, buffName, normalName, casterUnit, duration, spellId)
                -- Only a real castable spell's own auraName trusts auraToTypeGroup for
                -- FULL coverage -- anything else (even if auraToTypeGroup happens to have
                -- a stale/promoted entry for it from a past discovery) always resolves
                -- through its specific sig below instead, so it only ever grants partial
                -- coverage. See the ownSpellAuraNames comment above for why.
                local typeGroup = ownSpellAuraNames[normalName] and BuffMeCharDB.auraToTypeGroup[normalName] or nil
                local matchedValue = nil
                if not typeGroup then
                    if effectSigByNorm[normalName] then
                        -- Already-discovered external equivalent -- reuse its cached sig
                        -- (and the value last recorded for it) rather than re-reading the
                        -- tooltip every scan.
                        local egEntry = BuffMeCharDB.effectGroups[effectSigByNorm[normalName]]
                        if egEntry then
                            typeGroup = egEntry.typeGroup
                            matchedValue = egEntry.members[normalName] and egEntry.members[normalName].value
                        end
                    elseif next(BuffMeCharDB.effectGroups) then
                        -- Genuinely unknown buff: try to identify it via effectGroup tooltip matching
                        local sig, value = BuffMe_GetUnitBuffInfo(unit, i)
                        if sig and sig ~= "" then
                            local egEntry, matchedSig = BuffMe_FindEffectGroup(sig)
                            -- CURATED GUARD (2026-12-05): this path only ever runs for
                            -- an aura that ISN'T one of our own known castable spells
                            -- (see ownSpellAuraNames above), so it can't directly
                            -- mis-file a curated spell we already know. Still refuse to
                            -- sig-match an unrelated buff INTO a curated typeGroup
                            -- (e.g. a foreign effect coincidentally sharing a tooltip
                            -- sig with something registered under "blessings") -- a
                            -- curated typeGroup's real membership is closed, by design.
                            -- BuffMe_IsCuratedTypeGroup, spells.lua.
                            if egEntry and not BuffMe_IsCuratedTypeGroup(egEntry.typeGroup) then
                                BuffMe_RegisterAuraInTypeGroup(buffName, egEntry.typeGroup)
                                BuffMe_RegisterInEffectGroup(matchedSig, egEntry.typeGroup, normalName, buffName, value)
                                typeGroup = egEntry.typeGroup
                                effectSigByNorm[normalName] = matchedSig  -- index for this session
                                matchedValue = value
                                BuffMe_Debug("Effect group match: \"" .. buffName .. "\" → typeGroup \"" .. egEntry.typeGroup .. "\"")
                            end
                        end
                    end
                end
                typeGroup = typeGroup or normalName
                -- effectSig: only meaningful for non-player casters; used by GetNextCast
                -- to cover only the specific effect sig rather than the whole typeGroup.
                -- Set whenever this aura resolved through the sig path above (i.e. it is
                -- NOT one of our own castable spells), regardless of caster being
                -- "player" -- e.g. a self-consumed item buff like Winterfall Firewater
                -- has no real caster at all and must still only grant partial coverage.
                local effectSig = (not ownSpellAuraNames[normalName]) and effectSigByNorm[normalName] or nil
                -- Need this sig's numeric magnitude too (not just "matches"), so GetNextCast
                -- can tell a genuinely-equal-or-stronger external buff apart from a weaker
                -- overlapping one (e.g. Camp Benefits' weaker stats% line vs Blessing of
                -- Kings') -- a weaker external match must never block the real stronger
                -- spell from still being offered as a candidate.
                if effectSig and not matchedValue then
                    local egEntry = BuffMeCharDB.effectGroups[effectSig]
                    local member = egEntry and egEntry.members[normalName]
                    matchedValue = member and member.value
                end
                auraMap[unit][normalName] = {
                    auraName  = buffName,
                    caster    = casterUnit,
                    typeGroup = typeGroup,
                    effectSig = effectSig,
                    value     = effectSig and matchedValue or nil,
                }

                -- CONFIRMED (2026-11-29, user-specified): "Camp Benefits" (spellId
                -- 1229741) describes several independent camp amenities, one per line,
                -- each potentially a weaker overlapping version of a different real
                -- typeGroup (e.g. a stats% line below Blessing of Kings' value). Treating
                -- the whole tooltip as one sig (the normal path above) can't represent
                -- "this one buff partially covers several different, unrelated slots" --
                -- so for this specific spell, additionally decompose its tooltip
                -- line-by-line and register one synthetic sub-entry per matched line,
                -- keyed uniquely so they coexist with (not replace) the whole-buff entry
                -- above. Scoped to this one confirmed spell rather than every multi-line
                -- tooltip in general -- tooltip shapes vary too much to generalize safely.
                if buffName == "Camp Benefits" then
                    local _, _, rawText = BuffMe_GetUnitBuffInfo(unit, i)
                    local lineIdx = 0
                    for line in (rawText or ""):gmatch("[^\n]+") do
                        lineIdx = lineIdx + 1
                        local lineSig, lineValue = BuffMe_GetLineInfo(line)
                        if lineSig and lineSig ~= "" then
                            local egEntry, matchedSig = BuffMe_FindEffectGroup(lineSig)
                            if egEntry then
                                auraMap[unit][normalName .. "__line" .. lineIdx] = {
                                    auraName  = buffName,
                                    caster    = casterUnit,
                                    typeGroup = egEntry.typeGroup,
                                    effectSig = matchedSig,
                                    value     = lineValue,
                                }
                            end
                        end
                    end
                end
                i = i + 1
            end

            -- Tracking abilities (Find Herbs, Find Minerals, etc.) are flagged isTracking
            -- at registration because UnitBuff never returns them. For the player only,
            -- check GetTrackingInfo to inject active tracking into the aura map so the
            -- optimizer doesn't see them as perpetually missing.
            if unit == "player" then
                for j = 1, BuffMe_GetNumTrackingTypesCompat() do
                    local trackName, _, isActive = BuffMe_GetTrackingInfoCompat(j)
                    if isActive and trackName and BuffMeCharDB.nameToKey[trackName] then
                        local normalName = BuffMe_NormalizeName(trackName)
                        if not auraMap[unit][normalName] then
                            local typeGroup = BuffMeCharDB.auraToTypeGroup[normalName] or normalName
                            auraMap[unit][normalName] = {
                                auraName  = trackName,
                                caster    = "player",
                                typeGroup = typeGroup,
                            }
                        end
                    end
                end
            end
        end
    end
    return auraMap, candidates
end

-- Build a table of typeGroup -> best spell entry that the player can currently cast.
-- Also returns the full knownSpells list so callers can reuse it without re-scanning.
function BuffMe_GetProviderTypeGroups()
    local providers   = {}
    local knownSpells = BuffMe_GetKnownBuffSpells()
    for _, entry in ipairs(knownSpells) do
        local normalAura = BuffMe_NormalizeName(entry.auraName)
        local typeGroup  = BuffMeCharDB.auraToTypeGroup[normalAura] or normalAura
        local existing   = providers[typeGroup]
        if not existing or (entry.priority or 5) > (existing.priority or 5) then
            providers[typeGroup] = entry
        end
    end
    return providers, knownSpells
end

-- Pick which spell to cast for a typeGroup on a specific unit.
-- coveredSigs: set of effect sigs already covered by external buffs on this unit.
--   Spells whose tooltipSig appears in coveredSigs are skipped — their effect is already
--   provided by a stronger external source. Other spells in the same typeGroup (with
--   different sigs) remain valid so the optimizer can still fill a useful buff slot.
-- A confirmed group-cast sibling ("Greater X") always wins when available: one self-cast
-- covers every candidate unit, which is strictly more efficient than casting a single-target
-- sibling once per person — even over a recorded per-target last-cast preference, which
-- could otherwise pin the optimizer onto the single-target version indefinitely.
-- Otherwise falls back to the highest-priority castable spell whose effect isn't covered.
-- unitAuras (2026-12-07, user report: Cupa already had Blessing of Wisdom AND Blessing
-- of Kings from other casters, but BuffMe still suggested re-casting Kings instead of
-- Might, the one actually-missing blessing effect): optional map of this unit's CURRENT
-- auras (any caster, normalName -> auraData, same shape ScanPartyAuras/auraMap produces).
-- "blessings" is one typeGroup covering three independent, co-stackable effects (one per
-- caster, see the 2026-12-05 coveredTG comment in BuffMe_GetNextCast) -- the static
-- `rank` tie-break below only ever matters when nothing else distinguishes candidates,
-- and blindly always picks the same "preferred" blessing even when it's already present
-- on the target from someone else, while a sibling that's genuinely absent sits unpicked.
-- When unitAuras is supplied, a candidate whose own auraName is NOT already present on
-- this unit (from anyone) is preferred over one that IS present, before the rank
-- tie-break ever runs -- so the optimizer fills the actually-missing effect instead of
-- redundantly re-offering one the target already has. Passing nil preserves the old
-- rank-only behavior for any caller that hasn't been updated to supply it.
local function SelectSpellForGroup(typeGroup, unit, knownSpells, coveredSigs, unitAuras)
    local targetName   = UnitName(unit)
    local preferredKey = BuffMe_GetPreferredSpellKey(typeGroup, targetName)

    -- For rank selection below (2026-12-05, static-curation initiative). A nil/<=0
    -- level is treated as "unknown, don't restrict" -- conservative in the OPPOSITE
    -- direction from IsUsableCandidate's "unknown, exclude" convention elsewhere in
    -- this file: here, picking a lower rank is the safety behavior for a CONFIRMED
    -- too-low level, not the default for an unreadable one, so an unknown level
    -- falls through to "use the highest known rank" rather than wrongly downranking.
    local unitLevel = UnitLevel(unit)
    if not unitLevel or unitLevel <= 0 then unitLevel = nil end

    -- CORRECTED 2026-12-05 -- an earlier pass this session concluded this server
    -- collapses every multi-rank classic buff to ONE castable spellId, and built a
    -- "just suppress the whole spell for a too-low-level target" fallback on that
    -- premise. User correction: that premise was wrong -- multiple classic rank
    -- spellIds genuinely exist and are independently castable (confirmed:
    -- "/cast Spell Name(Rank N)", visible in the spellbook with "show all ranks"
    -- enabled). The earlier conclusion came from a live character only ever having
    -- LEARNED (registered via BuffMe's own Learn Mode) the one rank they'd actually
    -- clicked -- never casting a lower rank isn't the same as it not existing.
    --
    -- Real downranking, not suppression: each rank of a multi-rank spell gets its own
    -- SpellDB.lua entry sharing the same `auraName` (so every rank still shares one
    -- typeGroup/preference/priority) but its own `spellRank` (classic rank number)
    -- and `minTargetLevel` (the level at which THIS rank becomes the correct pick --
    -- not a suppression floor). IsBestRankFor keeps exactly one rank entry alive per
    -- auraName per target: the highest rank whose own `minTargetLevel` the target
    -- still meets. A spell with no `spellRank` at all (single-rank, or not yet
    -- rank-mapped) is always "best" -- unaffected by any of this.
    local function IsBestRankFor(entry)
        if not entry.spellRank then return true end
        if entry.minTargetLevel and unitLevel and unitLevel < entry.minTargetLevel then
            return false
        end
        for _, other in ipairs(knownSpells) do
            if other ~= entry and other.auraName == entry.auraName and other.spellRank
            and other.spellRank > entry.spellRank
            and (not other.minTargetLevel or not unitLevel or unitLevel >= other.minTargetLevel) then
                return false -- a strictly-better, still-appropriate rank exists
            end
        end
        return true
    end

    local preferred        = nil
    local groupCastPick    = nil
    local groupCastPriority = -1
    local fallback          = nil
    local fallbackPriority  = -1

    for _, entry in ipairs(knownSpells) do
        -- Self-only spells (toggleable auras that only affect the caster) are never
        -- cast on party members — skip them when evaluating non-player units.
        -- Party-only spells (rejected by the server on non-party targets — see
        -- BuffMe_MarkPartyOnly) are never offered for a non-party unit token.
        -- Mana-only spells (e.g. Blessing of Wisdom, Divine Spirit -- both grant mana
        -- regen) are never offered to a unit whose power type isn't Mana (0) -- a
        -- Rogue/Warrior/feral Druid/etc. gets nothing out of either, confirmed user
        -- request (2026-12-05). This one check covers BOTH callers of
        -- SelectSpellForGroup -- BuffMe_GetNextCast's party/target queue AND
        -- BuffMe_GetBestCastForUnit's Clique/hover path -- since they share this
        -- function rather than duplicating the filter.
        -- Rank selection (see IsBestRankFor above): exactly one rank of a multi-rank
        -- spell survives per auraName per target -- the correct one for this target's
        -- level, matching real classic downranking.
        if not (entry.selfOnly and unit ~= "player") and not (entry.partyOnly and not IsPartyUnit(unit))
        and not (entry.manaOnly and UnitPowerType(unit) ~= 0)
        and IsBestRankFor(entry) then
            local normalAura = BuffMe_NormalizeName(entry.auraName)
            local entryTG    = BuffMeCharDB.auraToTypeGroup[normalAura] or normalAura
            if entryTG == typeGroup then
                -- Skip if this spell's specific effect is already covered by an external
                -- buff (e.g. "Whispers of Y'shaarj" covers "Grove Instinct"'s sig, but
                -- not "Primal Instinct"'s sig — so Primal remains a valid candidate).
                -- CORRECTED (2026-11-29, user): "covered" must be value-aware, not just
                -- sig-aware -- a weaker external match (e.g. Camp Benefits' stats% line
                -- below Blessing of Kings') must NOT disqualify the real, stronger spell.
                -- coveredSigs[sig] is either `true` (covering aura's value unknown --
                -- conservative, treat as fully covering, same as the old behavior) or a
                -- number (the covering aura's actual value, compared against this
                -- candidate's own tooltipValue).
                local coveredValue = entry.tooltipSig and coveredSigs[entry.tooltipSig]
                local sigCovered = false
                if coveredValue == true then
                    sigCovered = true
                elseif coveredValue then
                    sigCovered = entry.tooltipValue ~= nil and coveredValue >= entry.tooltipValue
                end
                if not sigCovered then
                    if preferredKey and entry.spellId == preferredKey then
                        preferred = entry
                    end
                    local p = entry.priority or 5
                    -- Already-present check (see unitAuras comment above the function):
                    -- a sibling whose own effect is already on this unit (any caster) is
                    -- a worse pick than one that's genuinely missing, independent of the
                    -- static rank tie-break below.
                    local entryPresent = unitAuras and unitAuras[normalAura] ~= nil or false
                    local fallbackPresent = fallback and unitAuras
                        and unitAuras[BuffMe_NormalizeName(fallback.auraName)] ~= nil or false
                    if p > fallbackPriority then
                        fallbackPriority = p
                        fallback         = entry
                    elseif p == fallbackPriority and fallback then
                        if entryPresent ~= fallbackPresent then
                            -- One is already on the unit, the other isn't -- prefer the
                            -- absent one regardless of rank.
                            if not entryPresent then
                                fallback = entry
                            end
                        -- Tie-break WITHIN a typeGroup only -- `rank` never affects
                        -- `priority` itself (still a flat 5 for every spell in this
                        -- addon, so cross-typeGroup urgency is untouched), it only
                        -- decides which SAME-typeGroup candidate wins when nothing
                        -- else does. CONFIRMED user request (2026-12-05): Blessings
                        -- should default to Kings > Wisdom > Might when no per-target
                        -- preference (BuffMe_GetPreferredSpellKey) is recorded yet --
                        -- see SpellDB.lua's `rank` field on those three.
                        elseif (entry.rank or 0) > (fallback.rank or 0) then
                            fallback = entry
                        end
                    end
                    if entry.groupCast and p > groupCastPriority then
                        groupCastPriority = p
                        groupCastPick     = entry
                    end
                end
            end
        end
    end

    return groupCastPick or preferred or fallback
end

-- Determine which playerGroups are already active on the caster
local function GetActivePlayerGroups(playerAuras)
    local active = {}
    for normalAura, auraData in pairs(playerAuras) do
        if auraData.caster == "player" then
            for spellId, entry in pairs(BuffMeCharDB.spells) do
                if BuffMe_NormalizeName(entry.auraName) == normalAura then
                    local pg = BuffMeCharDB.spellToPlayerGroup[spellId]
                    if pg then active[pg] = true end
                end
            end
        end
    end
    return active
end

-- Typegroups learned as "global singleton" (server allows only one live instance
-- anywhere, e.g. "Bless") are covered for every unit as soon as any one unit has
-- them — recasting elsewhere only relocates the buff, it never adds coverage.
local function GetGloballyCoveredTypeGroups(auraMap, candidates)
    local covered = {}
    for _, unit in ipairs(candidates) do
        for _, auraData in pairs(auraMap[unit] or {}) do
            if not auraData.effectSig and BuffMeCharDB.globalTypeGroups[auraData.typeGroup] then
                covered[auraData.typeGroup] = true
            end
        end
    end
    return covered
end

-- Main: return (spellId, targetUnit) for the highest-priority missing buff, or nil, nil
function BuffMe_GetNextCast()
    local auraMap, candidates = ScanPartyAuras()
    local providers, knownSpells = BuffMe_GetProviderTypeGroups()
    local playerAuras        = auraMap["player"] or {}
    local activePlayerGroups = GetActivePlayerGroups(playerAuras)
    local globallyCoveredTG  = GetGloballyCoveredTypeGroups(auraMap, candidates)

    local providerCount = 0
    for _ in pairs(providers) do providerCount = providerCount + 1 end
    if providerCount == 0 then
        BuffMe_Debug("GetNextCast: 0 provider spells — DB empty or all filtered by spec/cooldown")
        return nil, nil
    end

    local bestSpellId, bestUnit, bestPriority = nil, nil, -1

    for _, unit in ipairs(candidates) do
        if IsUsableCandidate(unit) then
            if unit == "target" then
                local n = UnitName("target") or "?"
                local coveredCount = 0
                for _ in pairs(auraMap["target"] or {}) do coveredCount = coveredCount + 1 end
                BuffMe_Debug("GetNextCast: evaluating target=" .. n ..
                    " (" .. coveredCount .. " aura(s) scanned)")
            end
            local unitAuras = auraMap[unit] or {}

            -- Split coverage into two buckets:
            --   coveredTG  — typeGroup fully blocked (our own spell is up, or another
            --                player's registered spell covers the slot)
            --   coveredSigs — specific effect sigs covered by external effectGroup-matched
            --                 buffs (e.g. "Whispers of Y'shaarj" has same sig as Grove
            --                 Instinct). These block only that sig; sibling spells in the
            --                 same typeGroup with different sigs remain valid candidates.
            -- partiallyCoveredTG: a typeGroup where SOME external effect already applies
            -- (even a weaker one, e.g. Camp Benefits' stats% line under Blessing of
            -- Kings'), as opposed to a typeGroup with literally nothing active on it.
            -- CORRECTED (2026-11-29, user): a typeGroup that's already got *something*
            -- -- even a weaker version -- is less urgent to act on than one with zero
            -- coverage at all. Two different typeGroups each getting their first (full)
            -- buff beats "upgrading" one already-partially-covered typeGroup from weak to
            -- strong -- matches BuffBroker's "two partial fills beat one top-up" judgment.
            -- coveredSigs now stores the covering VALUE (not just true) so SelectSpellForGroup
            -- can tell a genuinely equal-or-stronger external match apart from a weaker
            -- one that must NOT disqualify the real spell as a candidate.
            local coveredTG   = {}
            local coveredSigs = {}
            local partiallyCoveredTG = {}
            for _, auraData in pairs(unitAuras) do
                if auraData.effectSig then
                    coveredSigs[auraData.effectSig] = auraData.value or true
                    local egEntry = BuffMeCharDB.effectGroups[auraData.effectSig]
                    if egEntry and egEntry.typeGroup then
                        partiallyCoveredTG[egEntry.typeGroup] = true
                    end
                elseif auraData.caster == "player" then
                    coveredTG[auraData.typeGroup] = true
                end
                -- CORRECTED 2026-12-05 (user, after the first pass at this fix tried
                -- to treat a foreign-cast blessing as "partial" coverage -- still
                -- wrong): a target can carry a blessing from EVERY paladin buffing
                -- them simultaneously, one each -- the real rule is "only one from a
                -- given caster," not "only one, period." Renault had only another
                -- paladin's Blessing of Might (no Wisdom, no Kings), and this used to
                -- treat the whole "blessings" typeGroup as fully covered regardless of
                -- who cast it, so Handsome's own blessing was never even considered.
                -- A buff some OTHER caster provided says nothing about whether OUR OWN
                -- cast in the same typeGroup is needed -- it's a fully independent,
                -- additive slot from our perspective, not a partial fill -- so it's
                -- deliberately not recorded anywhere above (no coveredTG, no
                -- partiallyCoveredTG discount either). Only OUR OWN prior cast
                -- (caster == "player") actually occupies our one slot in this typeGroup.
            end

            -- Player/party units never got the same "what did we scan" trace target did
            -- (see the `unit == "target"` block above) -- this was a blind spot when
            -- diagnosing a self/group-cast spell (e.g. a Ward) that kept getting
            -- recommended for recast despite already being active; there was no way to
            -- see which typeGroups the scan actually resolved to for "player" itself.
            if unit == "player" then
                local tgList = {}
                for tg in pairs(coveredTG) do tgList[#tgList + 1] = tg end
                BuffMe_Debug("GetNextCast: player coveredTG = { " .. table.concat(tgList, ", ") .. " }")
            elseif unit:match("^party%d$") then
                -- DIAGNOSTIC (2026-12-07, user report: no suggestion ever appeared for
                -- Ester, a party member -- party1-4 never got this trace at all, by
                -- design, which is exactly why nothing could be confirmed about her
                -- from the log alone). Temporary widening, same reasoning as the
                -- player-only version above: diagnosticMode is opt-in, so this is free
                -- once enabled.
                local tgList = {}
                for tg in pairs(coveredTG) do tgList[#tgList + 1] = tg end
                BuffMe_Debug("GetNextCast: " .. unit .. " (" .. (UnitName(unit) or "?") ..
                    ") coveredTG = { " .. table.concat(tgList, ", ") .. " }")
            end

            -- TEMPORARILY widened to every unit (2026-12-07 debugging session, see
            -- comment above) -- was previously "player"/"target" only, with party1-4
            -- silenced as "too noisy." diagnosticMode is opt-in, so the extra volume
            -- only ever appears when the user has deliberately turned logging on.
            local traceThisUnit = true

            for typeGroup in pairs(providers) do
                local shouldSkip = false
                local skipReason = nil

                -- Skip if this typeGroup is already fully covered (our spell is up),
                -- or if it's a global-singleton typeGroup already covered on another unit.
                if coveredTG[typeGroup] then
                    shouldSkip = true
                    skipReason = "typeGroup already fully covered on this unit"
                elseif globallyCoveredTG[typeGroup] then
                    shouldSkip = true
                    skipReason = "global-singleton typeGroup already covered elsewhere"
                end

                -- Select the preferred (or best available) spell for this unit/typeGroup,
                -- excluding spells whose specific effect sig is already externally covered.
                local selectedEntry = nil
                if not shouldSkip then
                    selectedEntry = SelectSpellForGroup(typeGroup, unit, knownSpells, coveredSigs, unitAuras)
                    if not selectedEntry then
                        shouldSkip = true
                        skipReason = "no usable spell for this typeGroup (none known, wrong spec/cd, " ..
                            "or every candidate's effect sig already externally covered)"
                    end
                end

                -- Skip (this pairing only, not the whole unit) if the selected spell is
                -- confirmed out of range for this unit -- see CanCastSpellOnUnit above.
                -- Deliberately scoped here rather than in IsUsableCandidate: rejecting
                -- just this one typeGroup/unit pairing lets the loop keep looking --
                -- a different, in-range unit's own missing buff can still win the slot
                -- this same tick, instead of GetNextCast getting permanently stuck
                -- re-offering the same unreachable unit's buff every call.
                if not shouldSkip and not CanCastSpellOnUnit(selectedEntry.spellId, unit) then
                    shouldSkip = true
                    skipReason = "out of range for \"" .. selectedEntry.name .. "\""
                end

                -- Skip if our playerGroup for this spell is already active
                if not shouldSkip then
                    local pg = BuffMeCharDB.spellToPlayerGroup[selectedEntry.spellId]
                    if pg and activePlayerGroups[pg] then
                        shouldSkip = true
                        skipReason = "playerGroup \"" .. pg .. "\" already active on caster"
                    end
                end

                -- Skip if unit already has a same-or-higher priority spell from our targetGroup
                if not shouldSkip then
                    local tg = BuffMeCharDB.spellToTargetGroup[selectedEntry.spellId]
                    if tg then
                        for _, tgSpellId in ipairs(BuffMeCharDB.targetGroupMembers[tg] or {}) do
                            local tgEntry = BuffMeCharDB.spells[tgSpellId]
                            if tgEntry then
                                local normalTGAura = BuffMe_NormalizeName(tgEntry.auraName)
                                if unitAuras[normalTGAura] and unitAuras[normalTGAura].caster == "player" then
                                    if (tgEntry.priority or 5) >= (selectedEntry.priority or 5) then
                                        shouldSkip = true
                                        skipReason = "already has our own \"" .. tgEntry.name ..
                                            "\" (targetGroup \"" .. tg .. "\", priority " ..
                                            (tgEntry.priority or 5) .. " >= " .. (selectedEntry.priority or 5) .. ")"
                                        break
                                    end
                                end
                            end
                        end
                    end
                end

                if shouldSkip then
                    if traceThisUnit then
                        BuffMe_Debug("GetNextCast: typeGroup \"" .. typeGroup .. "\" on " .. unit ..
                            " -- skipped (" .. (skipReason or "?") .. ")")
                    end
                else
                    local priority = selectedEntry.priority or 5
                    -- A typeGroup that already has SOME external coverage (even a weaker
                    -- one -- see partiallyCoveredTG above) is less urgent than one with
                    -- none at all: filling an empty slot beats upgrading a partial one.
                    -- A small penalty (not exclusion) breaks ties among the otherwise-flat
                    -- default priority=5 without overriding a genuine, larger, user/data
                    -- -set priority difference between two real candidates.
                    if partiallyCoveredTG[typeGroup] then
                        priority = priority - 0.5
                    end
                    if traceThisUnit then
                        BuffMe_Debug("GetNextCast: typeGroup \"" .. typeGroup .. "\" NOT covered on " .. unit ..
                            " -- candidate " .. selectedEntry.name ..
                            " (ID " .. tostring(selectedEntry.spellId) .. ", priority " .. priority .. ")")
                    end
                    if priority > bestPriority then
                        bestPriority = priority
                        bestSpellId  = selectedEntry.spellId
                        bestUnit     = unit
                    end
                end
            end
        end
    end

    -- Group-cast spells ("Greater" auras) apply to the whole party/raid from a single
    -- self-cast and reject any other target. Coverage is still correctly detected per-unit
    -- above (each member gets a real aura instance), but the actual cast must always be
    -- aimed at "player" regardless of which member's gap triggered the selection.
    if bestSpellId then
        local bestSpellEntry = BuffMe_GetSpell(bestSpellId)
        if bestSpellEntry and bestSpellEntry.groupCast then
            bestUnit = "player"
        end
    end

    return bestSpellId, bestUnit
end

-- Return (spellId, spellEntry) for the best buff to cast on a single unit.
-- Used by BuffMeHoverButton (Clique integration) so it can target "mouseover"
-- independently of the full party-queue logic in BuffMe_GetNextCast.
function BuffMe_GetBestCastForUnit(unit)
    if not BuffMeCharDB then return nil, nil end
    -- `unit` is caller-supplied (e.g. "mouseover" from Clique) and arbitrary, same
    -- SafeBool-guarded treatment as IsUsableCandidate above.
    if not BuffMe_SafeBool(UnitExists(unit)) or BuffMe_SafeBool(UnitIsDeadOrGhost(unit)) ~= false then return nil, nil end

    local effectSigByNorm = {}
    for sig, egEntry in pairs(BuffMeCharDB.effectGroups) do
        for normalName in pairs(egEntry.members) do
            effectSigByNorm[normalName] = sig
        end
    end

    -- Scan the target unit's auras into coverage buckets
    local coveredTG       = {}
    local coveredSigs     = {}
    local unitPlayerAuras = {}   -- normalName set for player-cast buffs (targetGroup check)
    local unitAuras       = {}   -- normalName set for ANY caster's buffs -- see
                                  -- SelectSpellForGroup's unitAuras param comment
                                  -- (2026-12-07): lets it prefer a same-typeGroup
                                  -- sibling that's genuinely absent on this unit over
                                  -- the static rank-order default.
    local i = 1
    while true do
        local buffName, _, _, _, _, _, _, casterUnit = BuffMe_UnitBuffCompat(unit, i)
        if not buffName then break end
        local normalName = BuffMe_NormalizeName(buffName)
        local typeGroup  = BuffMeCharDB.auraToTypeGroup[normalName] or normalName
        local effectSig  = (casterUnit ~= "player") and effectSigByNorm[normalName] or nil
        if effectSig then
            coveredSigs[effectSig] = true
        elseif casterUnit == "player" then
            coveredTG[typeGroup] = true
        end
        unitAuras[normalName] = true
        -- A known spell of ours cast by someone ELSE (e.g. another paladin's Blessing
        -- of Might) does NOT fully cover its typeGroup here either -- same fix as
        -- BuffMe_GetNextCast's identical bug (see its own comment, 2026-12-05). Simply
        -- not marking coveredTG lets SelectSpellForGroup still offer our own
        -- (possibly more suitable) member of the same typeGroup below.
        if casterUnit == "player" then
            unitPlayerAuras[normalName] = true
        end
        i = i + 1
    end

    -- Scan player's own buffs to find which playerGroups are already active
    local playerAuras = {}
    i = 1
    while true do
        local buffName, _, _, _, _, _, _, casterUnit = BuffMe_UnitBuffCompat("player", i)
        if not buffName then break end
        playerAuras[BuffMe_NormalizeName(buffName)] = { caster = casterUnit }
        i = i + 1
    end
    local activePlayerGroups = GetActivePlayerGroups(playerAuras)

    local providers, knownSpells = BuffMe_GetProviderTypeGroups()
    local bestSpellId, bestEntry, bestPriority = nil, nil, -1

    for typeGroup in pairs(providers) do
        if not coveredTG[typeGroup] then
            local selectedEntry = SelectSpellForGroup(typeGroup, unit, knownSpells, coveredSigs, unitAuras)
            if selectedEntry then
                local pg = BuffMeCharDB.spellToPlayerGroup[selectedEntry.spellId]
                if not (pg and activePlayerGroups[pg]) then
                    local shouldSkip = false
                    local tg = BuffMeCharDB.spellToTargetGroup[selectedEntry.spellId]
                    if tg then
                        for _, tgSpellId in ipairs(BuffMeCharDB.targetGroupMembers[tg] or {}) do
                            local tgEntry = BuffMeCharDB.spells[tgSpellId]
                            if tgEntry then
                                local normalTGAura = BuffMe_NormalizeName(tgEntry.auraName)
                                if unitPlayerAuras[normalTGAura] then
                                    if (tgEntry.priority or 5) >= (selectedEntry.priority or 5) then
                                        shouldSkip = true
                                        break
                                    end
                                end
                            end
                        end
                    end
                    if not shouldSkip then
                        local priority = selectedEntry.priority or 5
                        if priority > bestPriority then
                            bestPriority = priority
                            bestSpellId  = selectedEntry.spellId
                            bestEntry    = selectedEntry
                        end
                    end
                end
            end
        end
    end

    return bestSpellId, bestEntry
end

-- Count total missing buff slots across all party members (for the button badge)
function BuffMe_CountMissingBuffs()
    local count    = 0
    local auraMap, candidates = ScanPartyAuras()
    local providers, knownSpells = BuffMe_GetProviderTypeGroups()
    local globallyCoveredTG  = GetGloballyCoveredTypeGroups(auraMap, candidates)

    for _, unit in ipairs(candidates) do
        if IsUsableCandidate(unit) then
            local unitAuras = auraMap[unit] or {}
            -- coveredSigs stores the covering VALUE (not just true), matching
            -- BuffMe_GetNextCast, so a weaker external match (e.g. Camp Benefits) never
            -- makes the badge undercount a slot that still has a real, uncast upgrade.
            local coveredTG   = {}
            local coveredSigs = {}
            for _, auraData in pairs(unitAuras) do
                if auraData.effectSig then
                    coveredSigs[auraData.effectSig] = auraData.value or true
                else
                    coveredTG[auraData.typeGroup] = true
                end
            end
            for typeGroup in pairs(providers) do
                -- No top-level selfOnly/partyOnly pre-filter here: a typeGroup can contain
                -- a mix of member spells (e.g. "Boon of the Turtle" is selfOnly but sibling
                -- "Boon of the Bear" isn't), so gating on one arbitrary representative entry
                -- (as BuffMe_GetProviderTypeGroups picks) incorrectly skips the whole group.
                -- SelectSpellForGroup already applies selfOnly/partyOnly per individual
                -- entry — its nil/non-nil return is the only signal needed, matching
                -- BuffMe_GetNextCast so the badge count and the suggested-cast icon agree.
                if not coveredTG[typeGroup] and not globallyCoveredTG[typeGroup] then
                    -- typeGroup not fully covered; count as missing only if at least
                    -- one spell in it has an uncovered (or unknown) effect sig.
                    local hasCastable = SelectSpellForGroup(typeGroup, unit, knownSpells, coveredSigs, unitAuras)
                    if hasCastable then
                        count = count + 1
                    end
                end
            end
        end
    end
    return count
end

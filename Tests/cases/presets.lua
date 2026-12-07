-- Reusable knownSpellNames lists per class/family, so individual cases in this folder
-- stay short. Names are real auraName values from the live SpellDB.lua[""] block --
-- see Tests plan (abundant-fluttering-patterson.md) for the full curated-family list.
return {
    PALADIN_BLESSINGS = { "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings" },
    PALADIN_SEALS = {
        "Seal of Righteousness", "Seal of Wisdom", "Seal of Command", "Seal of Fury",
    },
    PALADIN_AURAS = {
        "Devotion Aura", "Retribution Aura", "Concentration Aura",
        "Fire Resistance Aura", "Frost Resistance Aura", "Shadow Resistance Aura",
    },
    PALADIN_RIGHTEOUS_FURY = { "Righteous Fury" },

    WARRIOR_SHOUTS = { "Battle Shout", "Commanding Shout" },

    PRIEST_FORTITUDE = { "Power Word: Fortitude", "Prayer of Fortitude" },
    PRIEST_SPIRIT = { "Divine Spirit", "Prayer of Spirit" },
    PRIEST_INNERFIRE = { "Inner Fire" },
    PRIEST_SHADOWPROT = { "Shadow Protection", "Prayer of Shadow Protection" },

    MAGE_BRILLIANCE = { "Arcane Intellect", "Arcane Brilliance" },
    MAGE_ARMOR = { "Mage Armor", "Frost Armor", "Ice Armor", "Molten Armor" },

    WARLOCK_ARMOR = { "Demon Skin", "Demon Armor", "Fel Armor" },

    DRUID_WILD = { "Mark of the Wild", "Gift of the Wild" },
    DRUID_THORNS = { "Thorns" },
}

/*
 * This file is part of the TrinityCore Project. See AUTHORS file for Copyright information
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms of the GNU General Public License as published by the
 * Free Software Foundation; either version 2 of the License, or (at your
 * option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
 * more details.
 *
 * You should have received a copy of the GNU General Public License along
 * with this program. If not, see <http://www.gnu.org/licenses/>.
 */

// Self-control (Bot/SelfControl.h, Session/SelfBotController.h): the feature manager, the `.playerbot self` command words and the
// pure gates. What needs a live player (attach, hand-back of the keys) is in docs/selfbot/SELF_CONTROL_TESTING.md as in-game checks.

#include "tc_catch2.h"

#include "../../src/modules/PlayerbotV2/Bot/SelfControl.h"
#include "../../src/modules/PlayerbotV2/Session/SelfBotController.h"
#include "../../src/modules/PlayerbotV2/Bot/ClassTables.h"

#include <filesystem>
#include <fstream>
#include <vector>
#include <set>
#include <sstream>
#include <string>

using namespace Playerbot::SelfControl;

namespace
{
std::string ReadSourceFile(std::filesystem::path const& p)
{
    std::ifstream in(p, std::ios::binary);
    std::ostringstream text;
    text << in.rdbuf();
    std::string s = text.str();
    std::erase(s, '\r');   // the checkout may have CRLF line ends
    return s;
}

// Every "idle:<name>" after `lead` (which ends just before the name's "idle:" part is taken with it), std::regex is far too slow on
// the 23,000-line State_Idle.cpp.
std::vector<std::string> IdleNamesAfter(std::string const& text, std::string const& lead)
{
    std::vector<std::string> out;
    size_t const skip = lead.size() - 5;   // keep "idle:"
    for (size_t pos = text.find(lead); pos != std::string::npos; pos = text.find(lead, pos + 1))
    {
        size_t const a = pos + skip;
        size_t b = a + 5;
        while (b < text.size() && ((text[b] >= 'a' && text[b] <= 'z') || (text[b] >= '0' && text[b] <= '9') || text[b] == '_'))
            ++b;
        out.push_back(text.substr(a, b - a));
    }
    return out;
}

std::filesystem::path ModuleDir() { return std::filesystem::path(TC_SOURCE_DIR) / "src/modules/PlayerbotV2"; }
}

// ---- Feature manager ----

TEST_CASE("SelfControl: every feature but autoequip is on by default", "[SelfControl]")
{
    // A self bot never changes its player's gear unless he says so; every other feature starts on. Ordinary bots carry kAll.
    Prefs& p = Prefs::Instance();
    p.Reset(900001);
    CHECK(p.Get(900001) == kSelfDefault);
    CHECK(kSelfDefault == (kAll & ~Mask(AutoEquip)));
    for (FeatureName const& f : kFeatures)
    {
        INFO(f.name);
        CHECK(Allows(p.Get(900001), f.bit) == (f.bit != AutoEquip));
    }
}

TEST_CASE("SelfControl: the feature bits are fixed (the add-on sends them as a number)", "[SelfControl]")
{
    CHECK(Mask(Combat) == 1u);
    CHECK(Mask(Heal)   == 2u);
    CHECK(Mask(Pull)   == 4u);
    CHECK(Mask(Move)   == 8u);
    CHECK(Mask(Npc)    == 16u);
    CHECK(Mask(Loot)   == 32u);
    CHECK(Mask(AutoAttack) == 64u);
    CHECK(Mask(Engage)     == 128u);
    CHECK(Mask(Aoe)        == 256u);
    CHECK(Mask(Taunt)      == 512u);
    CHECK(Mask(Resurrect)  == 1024u);
    CHECK(Mask(Dispel)     == 2048u);
    CHECK(Mask(Cleanse)    == 4096u);
    CHECK(Mask(Pet)        == 8192u);
    CHECK(Mask(Buff)       == 16384u);
    CHECK(Mask(Potion)     == 32768u);
    CHECK(Mask(Recovery)   == 65536u);
    CHECK(Mask(Targeting)  == 131072u);
    CHECK(Mask(Facing)     == 262144u);
    CHECK(Mask(AutoDefense) == 524288u);
    CHECK(Mask(Interrupt)  == 1048576u);
    CHECK(Mask(Cooldowns)  == 2097152u);
    CHECK(Mask(HealSelf)   == 4194304u);
    CHECK(Mask(HealGroup)  == 8388608u);
    CHECK(Mask(HealRaid)   == 16777216u);
    CHECK(Mask(ManaManagement) == 33554432u);
    CHECK(Mask(Threat)     == 67108864u);
    CHECK(Mask(Aggro)      == 134217728u);
    CHECK(Mask(AoeAggro)   == 268435456u);
    CHECK(Mask(Dot)        == 536870912u);
    CHECK(Mask(Avoidance)  == 1073741824u);
    CHECK(Mask(AutoEquip)  == 2147483648u);
    CHECK(kAll == 4294967295u);
    // Every bit of kAll has its row in the name table, once.
    Mask seen = 0;
    for (FeatureName const& n : kFeatures)
    {
        CHECK((seen & n.bit) == 0u);
        seen |= n.bit;
    }
    CHECK(seen == kAll);
}

TEST_CASE("SelfControl: each feature switches on and off alone", "[SelfControl]")
{
    for (FeatureName const& f : kFeatures)
    {
        Command off;
        off.verb = Verb::Set;
        off.off = f.bit;
        Mask const m = Apply(off, kAll);
        CHECK_FALSE(Allows(m, f.bit));
        CHECK(m == (kAll & ~Mask(f.bit)));   // nothing else changed

        Command on;
        on.verb = Verb::Set;
        on.on = f.bit;
        CHECK(Apply(on, m) == kAll);
    }
}

TEST_CASE("SelfControl: movement off keeps combat, heal off keeps combat, loot off keeps the rest", "[SelfControl]")
{
    Mask const no_move = Apply(Parse("move off"), kAll);
    CHECK(Allows(no_move, Combat));
    CHECK(Allows(no_move, Heal));
    CHECK(Allows(no_move, Pull));
    CHECK_FALSE(Allows(no_move, Move));

    Mask const no_heal = Apply(Parse("heal off"), kAll);
    CHECK(Allows(no_heal, Combat));
    CHECK_FALSE(Allows(no_heal, Heal));

    Mask const no_combat = Apply(Parse("combat off"), kAll);
    CHECK(Allows(no_combat, Heal));
    CHECK(Allows(no_combat, Move));

    // Auto buff off keeps the potions and the heals; potions off keep the buffs.
    Mask const no_buff = Apply(Parse("autobuff off"), kAll);
    CHECK(no_buff == (kAll & ~Mask(Buff)));
    CHECK(Allows(no_buff, Potion | Heal | Resurrect));
    CHECK(Apply(Parse("autopotion off"), kAll) == (kAll & ~Mask(Potion)));
    // Heal off keeps resurrection, dispels and buffs: each is its own switch now.
    CHECK(Allows(no_heal, Resurrect | Dispel | Cleanse | Buff));
}

TEST_CASE("SelfControl: combinations of features", "[SelfControl]")
{
    // A healer the player steers: heals, no walking, no pulling, no damage.
    Mask const m = Apply(Parse("only heal loot"), kAll);
    CHECK(m == Mask(Heal | Loot));
    // Then he lets it fight too.
    CHECK(Apply(Parse("combat on"), m) == Mask(Heal | Loot | Combat));
    // Several pairs in one command; the last word for a feature wins.
    CHECK(Apply(Parse("set move off loot off move on"), kAll) == Mask(kAll & ~Mask(Loot)));
}

TEST_CASE("SelfControl: the per-character choice is kept, others are untouched", "[SelfControl]")
{
    Prefs& p = Prefs::Instance();
    p.Set(900002, Combat | Heal);
    p.Reset(900003);
    CHECK(p.Get(900002) == Mask(Combat | Heal));
    CHECK(p.Get(900003) == kSelfDefault);
    p.Set(900002, kAll);
    CHECK(p.Get(900002) == kAll);
    p.Set(900002, Mask(0xFFFFFFFFu));   // bits of features that do not exist are dropped
    CHECK(p.Get(900002) == kAll);
    p.Set(900002, Move);
    p.Reset(900002);
    CHECK(p.Get(900002) == kSelfDefault);
    // The role is kept apart from the features; reset leaves it.
    p.SetRole(900002, SelfRole::Healer);
    p.Set(900002, Heal);
    p.Reset(900002);
    CHECK(p.Get(900002) == kSelfDefault);
    CHECK(p.GetRole(900002) == SelfRole::Healer);
    p.SetRole(900002, SelfRole::Auto);
    CHECK(p.GetRole(900002) == SelfRole::Auto);
    CHECK(p.GetRole(900099) == SelfRole::Auto);
}

TEST_CASE("SelfControl: names, aliases and the status text", "[SelfControl]")
{
    CHECK(ParseFeature("movement") == Mask(Move));
    CHECK(ParseFeature("heal") == Mask(Heal));
    CHECK(ParseFeature("looting") == Mask(Loot));
    CHECK(ParseFeature("all") == kAll);
    CHECK(ParseFeature("tank") == 0u);   // a role, not a feature
    CHECK(ParseFeature("") == 0u);
    for (FeatureName const& f : kFeatures)
        CHECK(ParseFeature(f.name) == Mask(f.bit));
    // The command names of the specification (section 15) that have an effect.
    CHECK(ParseFeature("movement") == Mask(Move));
    CHECK(ParseFeature("autobuff") == Mask(Buff));
    CHECK(ParseFeature("autoattack") == Mask(AutoAttack));
    CHECK(ParseFeature("autopotion") == Mask(Potion));
    CHECK(ParseFeature("autoloot") == Mask(Loot));
    CHECK(ParseFeature("autorecovery") == Mask(Recovery));
    CHECK(ParseFeature("rotation") == Mask(Combat));
    CHECK(ParseFeature("engage") == Mask(Engage));
    CHECK(ParseFeature("aoe") == Mask(Aoe));
    CHECK(ParseFeature("taunt") == Mask(Taunt));
    CHECK(ParseFeature("resurrect") == Mask(Resurrect));
    CHECK(ParseFeature("cleanse") == Mask(Cleanse));
    CHECK(ParseFeature("dispel") == Mask(Dispel));
    CHECK(ParseFeature("pet") == Mask(Pet));
    CHECK(ParseFeature("buff") == Mask(Buff));   // no longer part of heal
    CHECK(ParseFeature("targeting") == Mask(Targeting));
    CHECK(ParseFeature("facing") == Mask(Facing));
    CHECK(ParseFeature("autodefense") == Mask(AutoDefense));
    CHECK(ParseFeature("defensive") == Mask(AutoDefense));   // the tank section's word for the same switch
    CHECK(ParseFeature("interrupt") == Mask(Interrupt));
    CHECK(ParseFeature("cooldowns") == Mask(Cooldowns));
    // Every feature once, all on.
    std::string const all = Describe(kAll);
    for (FeatureName const& n : kFeatures)
        CHECK(all.find(std::string(n.name) + "=on") != std::string::npos);
    CHECK(all.find("=off") == std::string::npos);
    CHECK(Describe(0u).find("=on") == std::string::npos);
    FeatureGroup const healer = FeatureGroup::Healer;
    CHECK(Describe(Heal | Dispel, &healer) ==
          "heal=on resurrect=off dispel=on cleanse=off healself=off healgroup=off healraid=off manamanagement=off");
    FeatureGroup const tank = FeatureGroup::Tank;
    CHECK(Describe(0u, &tank) == "taunt=off aggro=off aoeaggro=off");
    FeatureGroup const dps = FeatureGroup::Dps;
    CHECK(Describe(kAll, &dps) == "pet=on dotmanagement=on");
}

TEST_CASE("SelfControl: names of the specification without an effect are refused, not faked", "[SelfControl]")
{
    // Every command name of the specification (section 15) is either a feature, a command, or refused with its reason.
    for (char const* w : { "movement", "targeting", "facing", "autobuff", "autodefense", "autoattack", "interrupt", "autopotion",
                           "autoloot", "autorecovery", "pull", "engage", "rotation", "aoe", "cooldowns", "threat", "avoidance", "aggro",
                           "taunt", "defensive", "aoeaggro", "heal", "healself", "healgroup", "healraid", "resurrect", "cleanse",
                           "dispel", "manamanagement", "dotmanagement", "pet" })
    {
        INFO(w);
        CHECK(ParseFeature(w) != 0u);
    }
    // "single target" is written with a blank in the specification; it cannot be switched off sensibly.
    Command const st = Parse("single target on");
    CHECK(st.verb == Verb::Invalid);
    CHECK(st.error.find("'singletarget' is not supported") != std::string::npos);
    CHECK(Parse("role hybrid").verb == Verb::Invalid);
    for (FeatureName const& f : kFeatures)
        CHECK(NotYet(f.name) == nullptr);   // a feature that exists is never also listed as missing
}

TEST_CASE("SelfControl: roles", "[SelfControl]")
{
    CHECK(Parse("role tank").verb == Verb::Role);
    CHECK(Parse("role tank").role == SelfRole::Tank);
    CHECK(Parse("role healer").role == SelfRole::Healer);
    CHECK(Parse("role heal").role == SelfRole::Healer);
    CHECK(Parse("role dps").role == SelfRole::Dps);
    CHECK(Parse("role auto").role == SelfRole::Auto);
    CHECK(Parse("role").verb == Verb::Invalid);
    CHECK(Parse("role wizard").verb == Verb::Invalid);
    CHECK(std::string(RoleName(SelfRole::Auto)) == "auto");

    // The specification's role table (section 7.3) for the nine Classic classes.
    uint8_t const warrior = 1, paladin = 2, hunter = 3, rogue = 4, priest = 5, shaman = 7, mage = 8, warlock = 9, druid = 11;
    CHECK(ClassCanRole(warrior, SelfRole::Tank));
    CHECK_FALSE(ClassCanRole(warrior, SelfRole::Healer));
    CHECK(ClassCanRole(paladin, SelfRole::Tank));
    CHECK(ClassCanRole(paladin, SelfRole::Healer));
    for (uint8_t c : { hunter, rogue, mage, warlock })
    {
        CHECK_FALSE(ClassCanRole(c, SelfRole::Tank));
        CHECK_FALSE(ClassCanRole(c, SelfRole::Healer));
    }
    for (uint8_t c : { priest, shaman })
    {
        CHECK_FALSE(ClassCanRole(c, SelfRole::Tank));
        CHECK(ClassCanRole(c, SelfRole::Healer));
    }
    CHECK(ClassCanRole(druid, SelfRole::Tank));
    CHECK(ClassCanRole(druid, SelfRole::Healer));
    for (uint8_t c : { warrior, paladin, hunter, rogue, priest, shaman, mage, warlock, druid })
    {
        CHECK(ClassCanRole(c, SelfRole::Dps));
        CHECK(ClassCanRole(c, SelfRole::Auto));
        // The pure table agrees with the spec tables the controller pins the rotation by (Bot/ClassTables.cpp).
        INFO(int(c));
        CHECK(ClassCanRole(c, SelfRole::Tank) == (Playerbot::TankSpecForClass(c) != 0));
        CHECK(ClassCanRole(c, SelfRole::Healer) == (Playerbot::HealerSpecForClass(c) != 0));
    }
    CHECK_FALSE(ClassCanRole(6, SelfRole::Dps));   // death knight: not a Classic class
}

TEST_CASE("SelfControl: a pull without combat is reported", "[SelfControl]")
{
    CHECK(Warnings(kAll).empty());
    CHECK(Warnings(Mask(Pull | Heal)).size() == 1);
    CHECK(Warnings(Mask(Heal)).empty());
    CHECK(Warnings(kAll & ~Mask(Combat)).size() == 9);   // pull, engage, autoattack, aoe, taunt, interrupt, dot, aggro, aoeaggro
    CHECK(Warnings(kAll & ~Mask(Heal)).size() == 3);     // healself, healgroup, healraid
}

// ---- Command words ----

TEST_CASE("SelfControl: command words", "[SelfControl]")
{
    CHECK(Parse("").verb == Verb::Status);
    CHECK(Parse("status").verb == Verb::Status);
    CHECK(Parse("STATUS").verb == Verb::Status);
    CHECK(Parse("help").verb == Verb::Help);
    CHECK(Parse("reset").verb == Verb::Reset);
    CHECK(Parse("off").verb == Verb::Off);
    CHECK(Parse("on").verb == Verb::On);
    CHECK(Parse("on").on == 0u);
    CHECK(Parse("on heal, move").on == Mask(Heal | Move));
    CHECK(Parse("only combat").verb == Verb::Only);
    CHECK(Parse("set loot off").verb == Verb::Set);
    CHECK(Parse("set loot off").off == Mask(Loot));
    CHECK(Parse("loot off").verb == Verb::Set);               // short form
    CHECK(Parse("  Movement   ON ").on == Mask(Move));
    CHECK(Parse("status healer").verb == Verb::Status);
    CHECK(Parse("status healer").has_group);
    CHECK(Parse("status healer").group == FeatureGroup::Healer);
    CHECK(Parse("status general").group == FeatureGroup::General);
    CHECK(Parse("status combat").group == FeatureGroup::Combat);
    CHECK(Parse("status tank").group == FeatureGroup::Tank);
    CHECK(Parse("status dps").group == FeatureGroup::Dps);
    CHECK_FALSE(Parse("status").has_group);
}

TEST_CASE("SelfControl: bad command words are refused with a reason", "[SelfControl]")
{
    for (char const* bad : { "dance", "set", "set loot", "set loot maybe", "set flying on", "only", "only flying",
                             "on flying", "off now", "loot", "help me", "reset all", "status combat now", "status nonsense" })
    {
        Command const c = Parse(bad);
        INFO(bad);
        CHECK(c.verb == Verb::Invalid);
        CHECK_FALSE(c.error.empty());
    }
}

TEST_CASE("SelfControl: what a command leaves", "[SelfControl]")
{
    Mask const some = Mask(Heal | Move);
    CHECK(Apply(Parse("status"), some) == some);
    CHECK(Apply(Parse("off"), some) == some);          // off keeps the choice for the next on
    CHECK(Apply(Parse("on"), some) == some);           // on without features: the last choice
    CHECK(Apply(Parse("on combat"), some) == Mask(Combat));
    CHECK(Apply(Parse("reset"), some) == kSelfDefault);
    CHECK(Apply(Parse("set all off"), kAll) == 0u);
    CHECK(Apply(Parse("set all on"), 0u) == kAll);
    CHECK(Apply(Parse("role tank"), some) == some);    // a role is not a feature
    CHECK(Apply(Parse("status tank"), some) == some);
}

// ---- Gates ----

TEST_CASE("SelfControl: what a cast needs", "[SelfControl]")
{
    SpellFacts f;
    CHECK(SpellNeed(f) == 0u);   // unknown spell: not gated

    auto friendly = [](auto set)
    {
        SpellFacts x;
        x.known = x.positive = x.has_target = true;
        set(x);
        return SpellNeed(x);
    };
    CHECK(friendly([](SpellFacts& x) { x.heals = true; }) == Mask(Heal | HealGroup));              // a heal on another (party)
    CHECK(friendly([](SpellFacts& x) { x.heals = true; x.raid_group = true; }) == Mask(Heal | HealRaid));   // in a raid group
    CHECK(friendly([](SpellFacts& x) { x.heals = true; x.on_self = true; }) == Mask(Heal | HealSelf));      // on itself
    CHECK(friendly([](SpellFacts& x) { x.heals = true; x.on_pet = true; }) == Mask(Pet));          // Mend Pet
    CHECK(friendly([](SpellFacts& x) { x.resurrects = true; }) == Mask(Resurrect));
    CHECK(friendly([](SpellFacts& x) { x.dispels = true; }) == Mask(Dispel));
    CHECK(friendly([](SpellFacts& x) { x.cleanses = true; }) == Mask(Cleanse));
    CHECK(friendly([](SpellFacts& x) { x.dispels = x.cleanses = true; }) == Mask(Dispel));         // Cleanse (all kinds)
    CHECK(friendly([](SpellFacts&) {}) == Mask(Buff));                                             // a buff on another
    CHECK(friendly([](SpellFacts& x) { x.on_self = true; }) == 0u);                                // form, stance, self buff
    CHECK(friendly([](SpellFacts& x) { x.pet_cast = true; }) == Mask(Pet));                        // the pet's own buff
    SpellFacts call;
    call.known = call.positive = call.summons_pet = true;
    CHECK(SpellNeed(call) == Mask(Pet));                                                           // Call Pet, Summon Imp, Revive Pet
    SpellFacts nobody;
    nobody.known = nobody.positive = true;
    CHECK(SpellNeed(nobody) == 0u);                                                                // no target: on itself

    auto harmful = [](auto set)
    {
        SpellFacts x;
        x.known = x.has_target = true;
        set(x);
        return SpellNeed(x);
    };
    CHECK(harmful([](SpellFacts&) {}) == Mask(Combat));                                                    // defending itself
    CHECK(harmful([](SpellFacts& x) { x.fight = FightStart::New; }) == Mask(Combat | Pull));
    CHECK(harmful([](SpellFacts& x) { x.fight = FightStart::Ongoing; }) == Mask(Combat | Engage));
    CHECK(harmful([](SpellFacts& x) { x.auto_repeat = true; }) == Mask(Combat | AutoAttack));               // Auto Shot, Shoot
    CHECK(harmful([](SpellFacts& x) { x.taunts = true; }) == Mask(Combat | Taunt));
    CHECK(harmful([](SpellFacts& x) { x.pet_cast = true; x.fight = FightStart::Ongoing; }) == Mask(Combat | Pet | Engage));
    CHECK(harmful([](SpellFacts& x) { x.on_self = true; }) == 0u);                                         // Life Tap, Bloodrage
    CHECK(harmful([](SpellFacts& x) { x.on_pet = true; }) == 0u);                                          // Dark Pact

    // Taunt off lets the rest of a tank's rotation go on.
    Mask const no_taunt = kAll & ~Mask(Taunt);
    CHECK_FALSE(Allows(no_taunt, harmful([](SpellFacts& x) { x.taunts = true; })));
    CHECK(Allows(no_taunt, harmful([](SpellFacts&) {})));
}

TEST_CASE("SelfControl: what an intent needs", "[SelfControl]")
{
    FightStart const me = FightStart::AttacksMe, ongoing = FightStart::Ongoing, fresh = FightStart::New;
    CHECK(IntentNeed(IntentKind::Move, me) == Mask(Move));
    CHECK(IntentNeed(IntentKind::Travel, me) == Mask(Move | Npc));
    CHECK(IntentNeed(IntentKind::Npc, me) == Mask(Npc));
    CHECK(IntentNeed(IntentKind::Loot, me) == Mask(Loot));
    CHECK(IntentNeed(IntentKind::Attack, me) == Mask(Combat | AutoAttack));
    CHECK(IntentNeed(IntentKind::Attack, fresh) == Mask(Combat | AutoAttack | Pull));
    CHECK(IntentNeed(IntentKind::Attack, ongoing) == Mask(Combat | AutoAttack | Engage));
    CHECK(IntentNeed(IntentKind::PetAttack, ongoing) == Mask(Combat | Pet | Engage));
    CHECK(IntentNeed(IntentKind::PetManage, me) == Mask(Pet));
    CHECK(IntentNeed(IntentKind::Other, fresh) == 0u);

    // Pull off: a fight that goes on goes on, a new pull does not.
    Mask const no_pull = kAll & ~Mask(Pull);
    CHECK(Allows(no_pull, IntentNeed(IntentKind::Attack, me)));
    CHECK(Allows(no_pull, IntentNeed(IntentKind::Attack, ongoing)));
    CHECK_FALSE(Allows(no_pull, IntentNeed(IntentKind::Attack, fresh)));
    // Engage and pull off: only what attacks the bot.
    Mask const defend_only = kAll & ~Mask(Pull | Engage);
    CHECK(Allows(defend_only, IntentNeed(IntentKind::Attack, me)));
    CHECK_FALSE(Allows(defend_only, IntentNeed(IntentKind::Attack, ongoing)));
    // Auto attack off: no swing, the spells go on.
    Mask const no_swing = kAll & ~Mask(AutoAttack);
    CHECK_FALSE(Allows(no_swing, IntentNeed(IntentKind::Attack, me)));
    SpellFacts bolt;
    bolt.known = bolt.has_target = true;
    CHECK(Allows(no_swing, SpellNeed(bolt)));
    // Every other bot has everything.
    CHECK(Allows(kAll, IntentNeed(IntentKind::Travel, me)));
}

TEST_CASE("SelfControl: idle rules and their features", "[SelfControl]")
{
    CHECK(IdleRuleSelfFeatures("idle:vendor_visit") == Mask(Npc | Move));
    CHECK(IdleRuleSelfFeatures("idle:loot_corpse") == Mask(Loot));
    CHECK(IdleRuleSelfFeatures("idle:kind_heal") == Mask(Heal));
    CHECK(IdleRuleSelfFeatures("idle:kind_buff") == Mask(Buff));
    CHECK(IdleRuleSelfFeatures("idle:kind_rez") == Mask(Resurrect));
    CHECK(IdleRuleSelfFeatures("idle:ooc_eat_food") == Mask(Recovery));
    CHECK(IdleRuleSelfFeatures("idle:ooc_potion") == Mask(Potion));
    CHECK(IdleRuleSelfFeatures("idle:pet_heal") == Mask(Pet));
    CHECK(IdleRuleSelfFeatures("idle:pet_swap_from_stable") == Mask(Pet | Npc));
    CHECK(IdleRuleSelfFeatures("idle:grind_roam") == Mask(Pull));
    CHECK(IdleRuleSelfFeatures("idle:wander") == Mask(Npc | Move));   // town life since Phase 4: the CombatBot mode does not wander
    CHECK(IdleRuleSelfFeatures("idle:quest_kill") == Mask(Npc));
    CHECK(IdleRuleSelfFeatures("idle:travel_plan_walk") == Mask(Move));
    // Survival runs whatever the player switched off (hazard zones have their own switch since Phase 9: avoidance).
    CHECK(IdleRuleSelfFeatures("idle:flee_hazard") == Mask(Avoidance));
    CHECK(IdleRuleSelfFeatures("idle:surface_to_breathe") == 0u);
    CHECK(IdleRuleSelfFeatures("idle:flee_damaging_liquid") == 0u);
}

TEST_CASE("SelfControl: every idle rule prefix still names a rule in the source", "[SelfControl]")
{
    // An upstream rename would silently ungate a rule. Collect the rule names the module uses and the prefixes the map tests.
    std::set<std::string> names;
    for (auto const& e : std::filesystem::recursive_directory_iterator(ModuleDir() / "Bot"))
    {
        if (!e.is_regular_file() || e.path().filename() == "SelfControl.h") continue;
        std::string const ext = e.path().extension().string();
        if (ext != ".cpp" && ext != ".h") continue;
        std::string const text = ReadSourceFile(e.path());
        for (std::string const& n : IdleNamesAfter(text, "\"idle:"))
            names.insert(n);
    }
    REQUIRE(names.size() > 100);

    std::string const header = ReadSourceFile(ModuleDir() / "Bot/SelfControl.h");
    std::string const body = header.substr(header.find("Mask IdleRuleSelfFeatures"));
    size_t prefixes = 0;
    for (std::string const& p : IdleNamesAfter(body, "starts(\"idle:"))
    {
        ++prefixes;
        bool found = false;
        for (std::string const& n : names)
            if (n.starts_with(p)) { found = true; break; }
        INFO(p);
        CHECK(found);
    }
    CHECK(prefixes > 50);
}

// ---- Controller (pure parts) ----

TEST_CASE("SelfControl: who holds the movement keys", "[SelfControl]")
{
    // `.playerbot self on`: the client always keeps them.
    CHECK(ClientKeepsKeys(KeyPolicy::KeepKeys, kAll));
    CHECK(ClientKeepsKeys(KeyPolicy::KeepKeys, 0u));
    // The add-on's toggle: the server takes them only while the bot may move.
    CHECK_FALSE(ClientKeepsKeys(KeyPolicy::LockWhileMoving, kAll));
    CHECK(ClientKeepsKeys(KeyPolicy::LockWhileMoving, kAll & ~Mask(Move)));
}

TEST_CASE("SelfControl: the status line shows the real state", "[SelfControl]")
{
    SelfStatus st;
    CHECK(StatusLine(st) == "attached=0 marked=0 keys=client mode=auto role=auto features=2147483647 " + Describe(kSelfDefault));
    st.attached = true;
    st.marked = true;
    st.client_keys = false;
    st.features = Mask(Combat | Move);
    st.role = SelfRole::Tank;
    st.mode = SelfMode::Custom;
    FeatureGroup const combat = FeatureGroup::Combat;
    CHECK(StatusLine(st, &combat) ==
          "attached=1 marked=1 keys=server mode=custom role=tank features=9 combat=on pull=off engage=off aoe=off cooldowns=off "
          "threat=off");
}

TEST_CASE("SelfControl: on and off share one controller", "[SelfControl]")
{
    // Both ways in (chat command and add-on) call the controller; neither keeps its own copy of the attach / detach steps.
    std::string const cmd = ReadSourceFile(ModuleDir() / "Commands/cs_playerbot_v2.cpp");
    std::string const addon = ReadSourceFile(ModuleDir() / "Session/AddonControl.cpp");
    // The body runs from its head to the closing brace at its own indent (a member of the command class: 4 spaces).
    auto const body_of = [](std::string const& text, std::string const& head, std::string const& close)
    {
        size_t const a = text.find(head);
        REQUIRE(a != std::string::npos);
        size_t const b = text.find(close, a);
        REQUIRE(b != std::string::npos);
        return text.substr(a, b - a);
    };
    std::string const self_cmd = body_of(cmd, "static bool HandleSelf(", "\n    }\n");
    std::string const self_addon = body_of(addon, "void HandleSelfToggle(", "\n}\n");
    for (std::string const* body : { &self_cmd, &self_addon })
    {
        CHECK(body->find("Activate(me") != std::string::npos);
        CHECK(body->find("Deactivate(me") != std::string::npos);
        CHECK(body->find("register_bot") == std::string::npos);
        CHECK(body->find("unregister_bot") == std::string::npos);
    }
}

TEST_CASE("SelfControl: the chat command gets the whole line, not its first word", "[SelfControl]")
{
    // TrinityCore's command parser hands a std::string argument one word only: `.playerbot self move off` failed with the usage text
    // in game (Phase 3 test, checklist 3), while `on` and `status` worked. Tail takes the rest of the line.
    std::string const cmd = ReadSourceFile(ModuleDir() / "Commands/cs_playerbot_v2.cpp");
    CHECK(cmd.find("static bool HandleSelf(ChatHandler* handler, Tail arg)") != std::string::npos);
}

// ---- Phase 4: CombatBot ----

TEST_CASE("SelfControl: targeting, interrupts and cooldowns", "[SelfControl]")
{
    auto harmful = [](auto set)
    {
        SpellFacts x;
        x.known = x.has_target = true;
        set(x);
        return SpellNeed(x);
    };
    // Targeting off: only the player's selection.
    CHECK(harmful([](SpellFacts& x) { x.on_selection = false; }) == Mask(Combat | Targeting));
    CHECK(harmful([](SpellFacts&) {}) == Mask(Combat));
    SpellFacts ground;
    ground.known = true;
    ground.on_selection = false;   // no unit target: not gated by targeting
    CHECK(SpellNeed(ground) == Mask(Combat));
    CHECK(IntentNeed(IntentKind::Attack, FightStart::AttacksMe, false) == Mask(Combat | AutoAttack | Targeting));
    CHECK(IntentNeed(IntentKind::PetAttack, FightStart::AttacksMe, false) == Mask(Combat | Pet | Targeting));
    // Interrupt: an interrupt or silence at a casting target; Earth Shock at a mob that does not cast is plain damage.
    CHECK(harmful([](SpellFacts& x) { x.interrupts = true; x.target_casting = true; }) == Mask(Combat | Interrupt));
    CHECK(harmful([](SpellFacts& x) { x.interrupts = true; }) == Mask(Combat));
    // Facing.
    CHECK(IntentNeed(IntentKind::Face, FightStart::AttacksMe) == Mask(Facing));
    // Cooldown lists, also on friendly self spells (Recklessness, Evasion) that need nothing else.
    SpellFacts reck;
    reck.known = reck.positive = true;
    reck.first_rank = 1719;
    CHECK(SpellNeed(reck) == Mask(Cooldowns));
    SpellFacts wall = reck;
    wall.first_rank = 871;
    CHECK(SpellNeed(wall) == Mask(AutoDefense));
    SpellFacts prayer = reck;
    prayer.first_rank = 13908;   // Desperate Prayer: a heal and a defensive cooldown
    prayer.heals = true;
    CHECK(SpellNeed(prayer) == Mask(Heal | HealSelf | AutoDefense));   // no target: on itself
    CHECK(CooldownNeed(0) == 0u);
    CHECK(CooldownNeed(78) == 0u);   // Heroic Strike: no cooldown list
    for (uint32_t a : kDefensiveCooldowns)
        for (uint32_t b : kOffensiveCooldowns)
            CHECK(a != b);
}

TEST_CASE("SelfControl: every cooldown id is a spell the Classic rotations use", "[SelfControl]")
{
    // No id is made up: each one is written as a constant in a Combat/Apl/Apl_Classic_*.cpp file (" = <id>;").
    std::string apl;
    for (auto const& e : std::filesystem::directory_iterator(ModuleDir() / "Combat/Apl"))
        if (e.path().filename().string().starts_with("Apl_Classic_"))
            apl += ReadSourceFile(e.path());
    REQUIRE(apl.size() > 10000);
    auto const has = [&apl](uint32_t id)
    {
        std::string const needle = "= " + std::to_string(id) + ";";
        return apl.find(needle) != std::string::npos;
    };
    for (uint32_t id : kDefensiveCooldowns) { INFO(id); CHECK(has(id)); }
    for (uint32_t id : kOffensiveCooldowns) { INFO(id); CHECK(has(id)); }
}

TEST_CASE("SelfControl: modes", "[SelfControl]")
{
    CHECK(Parse("mode combat").verb == Verb::Mode);
    CHECK(Parse("mode combat").mode == SelfMode::Combat);
    CHECK(Parse("mode auto").mode == SelfMode::Auto);
    CHECK(Parse("mode custom").mode == SelfMode::Custom);
    CHECK(Parse("mode").verb == Verb::Invalid);
    CHECK(Parse("mode party").verb == Verb::Invalid);
    // The CombatBot: everything but quests, NPCs and town life.
    CHECK(kCombatMode == (kSelfDefault & ~Mask(Npc)));
    CHECK(Apply(Parse("mode combat"), kAll) == kCombatMode);
    CHECK(Apply(Parse("mode auto"), Mask(Heal)) == kSelfDefault);
    CHECK(Apply(Parse("mode custom"), Mask(Heal)) == Mask(Heal));
    // A feature change makes the mode custom; reset makes it auto; status and role leave it.
    CHECK(ModeAfter(Parse("mode combat"), SelfMode::Auto) == SelfMode::Combat);
    CHECK(ModeAfter(Parse("loot off"), SelfMode::Combat) == SelfMode::Custom);
    CHECK(ModeAfter(Parse("only heal"), SelfMode::Auto) == SelfMode::Custom);
    CHECK(ModeAfter(Parse("reset"), SelfMode::Custom) == SelfMode::Auto);
    CHECK(ModeAfter(Parse("status"), SelfMode::Combat) == SelfMode::Combat);
    CHECK(ModeAfter(Parse("role tank"), SelfMode::Combat) == SelfMode::Combat);
    CHECK(ModeAfter(Parse("on"), SelfMode::Combat) == SelfMode::Combat);
    CHECK(ModeAfter(Parse("on heal"), SelfMode::Combat) == SelfMode::Custom);
    // The CombatBot stops the town life too.
    CHECK(IdleRuleSelfFeatures("idle:rpg_linger") == Mask(Npc | Move));
    CHECK(IdleRuleSelfFeatures("idle:wander") == Mask(Npc | Move));
    CHECK(IdleRuleSelfFeatures("idle:grind_roam") == Mask(Pull));   // grinding stays: it is fighting
    Prefs& p = Prefs::Instance();
    p.SetMode(900010, SelfMode::Combat);
    CHECK(p.GetMode(900010) == SelfMode::Combat);
    p.Reset(900010);
    CHECK(p.GetMode(900010) == SelfMode::Auto);
}

TEST_CASE("SelfControl: facing off also stops the turn before a cast", "[SelfControl]")
{
    std::string const api = ReadSourceFile(ModuleDir() / "Api/PlayerbotAPI.cpp");
    size_t const a = api.find("static bool FaceUnitForCast(Player* p, Unit* tu)");
    REQUIRE(a != std::string::npos);
    CHECK(api.find("SelfKeepsFacing(p)", a) < api.find("SetFacingToPoint", a));
}

// ---- Phase 5 / 6: rotations and roles ----

TEST_CASE("SelfControl: heals on itself, in a party and in a raid are separate", "[SelfControl]")
{
    SpellFacts h;
    h.known = h.positive = h.heals = h.has_target = true;
    Mask const no_raid = kAll & ~Mask(HealRaid);
    CHECK(Allows(no_raid, SpellNeed(h)));                 // party heals go on
    h.raid_group = true;
    CHECK_FALSE(Allows(no_raid, SpellNeed(h)));           // raid heals do not
    SpellFacts self;
    self.known = self.positive = self.heals = true;       // no target: itself
    CHECK_FALSE(Allows(kAll & ~Mask(HealSelf), SpellNeed(self)));
    CHECK(Allows(kAll & ~Mask(HealGroup | HealRaid), SpellNeed(self)));
    // heal off stops every heal; the three only narrow it.
    CHECK_FALSE(Allows(kAll & ~Mask(Heal), SpellNeed(self)));
}

TEST_CASE("SelfControl: damage over time", "[SelfControl]")
{
    SpellFacts dot;
    dot.known = dot.has_target = dot.periodic_damage = true;
    CHECK(SpellNeed(dot) == Mask(Combat | Dot));
    CHECK_FALSE(Allows(kAll & ~Mask(Dot), SpellNeed(dot)));
    SpellFacts bolt;
    bolt.known = bolt.has_target = true;
    CHECK(Allows(kAll & ~Mask(Dot), SpellNeed(bolt)));   // direct damage goes on
}

TEST_CASE("SelfControl: the role helpers read the switches from the snapshot", "[SelfControl]")
{
    // threat / aggro / aoeaggro / manamanagement decide without an intent, so the helpers read BotSnapshot::self_features.
    std::string const view = ReadSourceFile(ModuleDir() / "Bot/BotSnapshotView.cpp");
    CHECK(view.find("!self_allows(SelfControl::Threat)") != std::string::npos);
    CHECK(view.find("if (!self_allows(SelfControl::Aggro))") != std::string::npos);
    std::string const tank = ReadSourceFile(ModuleDir() / "Combat/Apl/ApTankThreat.h");
    CHECK(tank.find("s.self_allows(SelfControl::AoeAggro)") != std::string::npos);
    CHECK(tank.find("s.self_allows(SelfControl::Aggro)") != std::string::npos);
    std::string const heal = ReadSourceFile(ModuleDir() / "Combat/Apl/ApClassicHeal.h");
    CHECK(heal.find("s.self_allows(SelfControl::ManaManagement) ? ManaPct(s) : 100") != std::string::npos);
    CHECK(heal.find("int32 const mana = ManaPct(s);") == std::string::npos);   // every planning spot uses PlanManaPct
    std::string const builder = ReadSourceFile(ModuleDir() / "Bot/BotSnapshotBuilder.cpp");
    CHECK(builder.find("snap->self_features = bot_ai->self_features();") != std::string::npos);
}

TEST_CASE("SelfControl: every role a class can pick has a Classic rotation", "[SelfControl]")
{
    // Phase 5: the combat routine layer is the APL registry (Combat/ApRegistry.h). Each role ClassCanRole allows must have its rotation
    // registered for the spec ClassTables pins it to, so `.playerbot self role` never leaves a class without a routine.
    std::string apl;
    for (auto const& e : std::filesystem::directory_iterator(ModuleDir() / "Combat/Apl"))
        if (e.path().filename().string().starts_with("Apl_Classic_"))
            apl += ReadSourceFile(e.path());
    struct C { uint8_t id; char const* name; };
    for (C c : { C{ 1, "CLASS_WARRIOR" }, C{ 2, "CLASS_PALADIN" }, C{ 3, "CLASS_HUNTER" }, C{ 4, "CLASS_ROGUE" }, C{ 5, "CLASS_PRIEST" },
                 C{ 7, "CLASS_SHAMAN" }, C{ 8, "CLASS_MAGE" }, C{ 9, "CLASS_WARLOCK" }, C{ 11, "CLASS_DRUID" } })
    {
        INFO(c.name);
        std::string const reg = std::string("RegisterRotationOverride(") + c.name + ", ";
        CHECK(apl.find(reg + "0,") != std::string::npos);   // auto / no talents
        CHECK(apl.find(reg) != std::string::npos);
    }
    // The tank and healer specs the controller pins are registered (numeric or named constant in the Apl file).
    CHECK(apl.find("RegisterRotationOverride(CLASS_WARRIOR, SPEC_PROTECTION, tank)") != std::string::npos);
    CHECK(apl.find("RegisterRotationOverride(CLASS_PALADIN, SPEC_PROT, tank)") != std::string::npos);
    CHECK(apl.find("RegisterRotationOverride(CLASS_PALADIN, SPEC_HOLY, healer)") != std::string::npos);
    CHECK(apl.find("RegisterRotationOverride(CLASS_PRIEST, 257, healer)") != std::string::npos);
    CHECK(apl.find("RegisterRotationOverride(CLASS_SHAMAN, SPEC_RESTO, resto)") != std::string::npos);
    CHECK(apl.find("RegisterRotationOverride(CLASS_DRUID, 104, bear)") != std::string::npos);
    CHECK(apl.find("RegisterRotationOverride(CLASS_DRUID, 105, healer)") != std::string::npos);
    CHECK(Playerbot::TankSpecForClass(11) == 104u);
    CHECK(Playerbot::HealerSpecForClass(11) == 105u);
    CHECK(Playerbot::HealerSpecForClass(5) == 257u);
}

// ---- Phase 8 / 9 / 11: RaidBot, avoidance, profiles ----

TEST_CASE("SelfControl: the RaidBot mode and the presets", "[SelfControl]")
{
    CHECK(Parse("mode raid").verb == Verb::Mode);
    CHECK(Parse("mode raid").mode == SelfMode::Raid);
    CHECK(std::string(ModeName(SelfMode::Raid)) == "raid");
    // RaidBot: the CombatBot that starts no fight of its own.
    CHECK(kRaidMode == (kSelfDefault & ~Mask(Npc | Pull)));
    CHECK(Apply(Parse("mode raid"), kAll) == kRaidMode);
    CHECK(Allows(kRaidMode, Engage));
    // The presets of section 15.11 are the modes.
    CHECK(Parse("preset solo").verb == Verb::Mode);
    CHECK(Parse("preset solo").mode == SelfMode::Auto);
    CHECK(Parse("preset dungeon").mode == SelfMode::Combat);
    CHECK(Parse("preset raid").mode == SelfMode::Raid);
    CHECK(Parse("preset party").verb == Verb::Invalid);
    CHECK(ModeAfter(Parse("preset raid"), SelfMode::Auto) == SelfMode::Raid);
    // status raid: group and raid awareness.
    CHECK(Parse("status raid").verb == Verb::Status);
    CHECK(Parse("status raid").raid_status);
    CHECK_FALSE(Parse("status raid").has_group);
    CHECK_FALSE(Parse("status").raid_status);
}

TEST_CASE("SelfControl: avoidance", "[SelfControl]")
{
    CHECK(ParseFeature("avoidance") == Mask(Avoidance));
    CHECK(IdleRuleSelfFeatures("idle:flee_hazard") == Mask(Avoidance));
    CHECK(IdleRuleSelfFeatures("idle:dungeon_step_out_dangerous_aura") == Mask(Avoidance));
    CHECK(IdleRuleSelfFeatures("idle:surface_to_breathe") == 0u);   // breathing stays
    std::string const idle = ReadSourceFile(ModuleDir() / "Bot/States/State_Idle.cpp");
    size_t const a = idle.find("bool RaidHazardStepOut(BotSnapshotView const& s");
    REQUIRE(a != std::string::npos);
    CHECK(idle.find("if (!s.self_allows(SelfControl::Avoidance)) return false;", a) < idle.find("\n}\n", a));
    // A self bot also steps out in the open world; other bots keep it to instances.
    CHECK(idle.find("(!s.is_in_instance() && !s.raw().self_bot)", a) < idle.find("\n}\n", a));
    std::string const builder = ReadSourceFile(ModuleDir() / "Bot/BotSnapshotBuilder.cpp");
    CHECK(builder.find("if (haz_instance || (snap->self_bot && haz_combat))") != std::string::npos);
}

TEST_CASE("SelfControl: profiles", "[SelfControl]")
{
    CHECK(Parse("profile list").verb == Verb::Profile);
    CHECK(Parse("profile list").profile == ProfileAction::List);
    Command const s = Parse("profile save heal-raid_2");
    CHECK(s.verb == Verb::Profile);
    CHECK(s.profile == ProfileAction::Save);
    CHECK(s.name == "heal-raid_2");
    CHECK(Parse("profile load x").profile == ProfileAction::Load);
    CHECK(Parse("profile delete x").profile == ProfileAction::Delete);
    for (char const* bad : { "profile", "profile save", "profile wipe x", "profile save a b", "profile save abcdefghijklmnopqrstuvwxy",
                             "profile save it's", "profile save a;b" })
    {
        INFO(bad);
        CHECK(Parse(bad).verb == Verb::Invalid);
    }
    CHECK(ValidProfileName("tank"));
    CHECK_FALSE(ValidProfileName(""));
    CHECK_FALSE(ValidProfileName("a'b"));

    // Round trip, and every damaged form is refused whole.
    uint8_t const druid = 11, mage = 8;
    ProfileData d;
    d.features = kRaidMode & ~Mask(Loot);
    d.role = SelfRole::Healer;
    d.mode = SelfMode::Custom;
    std::string const text = EncodeProfile(d);
    CHECK(text == "self1;features=" + std::to_string(unsigned(d.features)) + ";role=healer;mode=custom");
    ProfileData back;
    REQUIRE(DecodeProfile(text, druid, back));
    CHECK(back.features == d.features);
    CHECK(back.role == SelfRole::Healer);
    CHECK(back.mode == SelfMode::Custom);
    CHECK_FALSE(DecodeProfile(text, mage, back));   // a mage cannot heal: the profile is not applied
    for (char const* bad : { "", "self1", "self2;features=1;role=auto;mode=auto", "self1;features=1;role=auto",
                             "self1;features=x;role=auto;mode=auto", "self1;features=99999999999;role=auto;mode=auto",
                             "self1;features=1;role=king;mode=auto", "self1;features=1;role=auto;mode=fast",
                             "self1;features=1;role=auto;mode=auto;extra=1", "self1;features=1;role=auto;mode" })
    {
        INFO(bad);
        ProfileData x;
        CHECK_FALSE(DecodeProfile(bad, druid, x));
    }
    // Unknown feature bits in a stored mask are dropped, not applied.
    ProfileData z;
    REQUIRE(DecodeProfile("self1;features=4294967295;role=auto;mode=auto", mage, z));
    CHECK(z.features == kAll);
}

// ---- Phase 12: review fixes ----

TEST_CASE("SelfControl: nothing of the self bot outlives a logout", "[SelfControl]")
{
    // The module's logout hook hands a real client's logout to the controller, which drops the key policy and a pinned role's spec
    // override (Classic::EffectiveSpecId would read it for the player afterwards).
    std::string const mod = ReadSourceFile(ModuleDir() / "PlayerbotV2.cpp");
    size_t const a = mod.find("void Module::OnPlayerLogout(Player* p)");
    REQUIRE(a != std::string::npos);
    CHECK(mod.find("SelfControl::OnLogout(p);", a) < mod.find("\n}\n", a));
    std::string const ctl = ReadSourceFile(ModuleDir() / "Session/SelfBotController.cpp");
    size_t const b = ctl.find("void OnLogout(Player* me)");
    REQUIRE(b != std::string::npos);
    CHECK(ctl.find("ErasePolicy(id);", b) < ctl.find("\n}\n", b));
    CHECK(ctl.find("Classic::SetSpecOverride(me, 0);", b) < ctl.find("\n}\n", b));
}

TEST_CASE("SelfControl: targeting checks the unit a spell really goes at", "[SelfControl]")
{
    // A harmful spell sent without a target goes at the victim: the gate checks the victim, but not a ground or self-centred area spell.
    std::string const em = ReadSourceFile(ModuleDir() / "Bot/BotIntentEmitter.cpp");
    CHECK(em.find("!si->NeedsExplicitUnitTarget()) ? ObjectGuid::Empty") != std::string::npos);
    CHECK(em.find("f.on_selection = on_selection(aim);") != std::string::npos);
}

TEST_CASE("SelfControl: the status line says what the bot did last", "[SelfControl]")
{
    SelfStatus st;
    st.doing = "classic_war:execute";
    CHECK(StatusLine(st).find("doing=") == std::string::npos);   // only while attached
    st.attached = true;
    CHECK(StatusLine(st).ends_with(" doing=classic_war:execute"));
    st.doing.clear();
    CHECK(StatusLine(st).find("doing=") == std::string::npos);
}
// ---- The player's gear (autoequip) ----

TEST_CASE("SelfControl: a self bot leaves the player's gear alone unless autoequip is on", "[SelfControl]")
{
    // Discord 2026-11-30 (Egod): do the modes keep the bot from changing talents and gear? Talents: never touched on a player's own
    // character (State_Idle MaintainContextTalents / MaintainStarterTalents*). Gear: the autoequip switch, off by default.
    CHECK(ParseFeature("autoequip") == Mask(AutoEquip));
    CHECK(ParseFeature("gear") == Mask(AutoEquip));
    for (char const* rule : { "idle:auto_equip", "idle:equip_upgrade", "idle:equip_bag_upgrade", "idle:dungeon_auto_equip",
                              "idle:classic_resist_gear", "idle:classic_onyxia_cloak" })
    {
        INFO(rule);
        CHECK((IdleRuleSelfFeatures(rule) & AutoEquip) != 0u);
        CHECK_FALSE(Allows(kSelfDefault, IdleRuleSelfFeatures(rule)));
    }
    CHECK(IntentNeed(IntentKind::Equip, FightStart::AttacksMe) == Mask(AutoEquip));
    CHECK_FALSE(Allows(kSelfDefault, IntentNeed(IntentKind::Equip, FightStart::AttacksMe)));
    CHECK(Allows(kAll, IntentNeed(IntentKind::Equip, FightStart::AttacksMe)));   // ordinary bots equip as before
    // No mode turns it on; the player does.
    for (SelfMode m : { SelfMode::Auto, SelfMode::Combat, SelfMode::Raid })
        CHECK_FALSE(Allows(ModeMask(m, kAll), AutoEquip));
    CHECK(Allows(Apply(Parse("autoequip on"), kSelfDefault), AutoEquip));
    // The talent maintainers skip a player's own character.
    std::string const idle = ReadSourceFile(ModuleDir() / "Bot/States/State_Idle.cpp");
    for (char const* fn : { "bool MaintainContextTalents(", "bool MaintainStarterTalents(", "bool MaintainStarterTalentsExtend(" })
    {
        INFO(fn);
        size_t const a = idle.find(fn);
        REQUIRE(a != std::string::npos);
        CHECK(idle.find("if (s.raw().players_own_character) return false;", a) < idle.find("\n}\n", a));
    }
    // The emitter gates every equip intent of the bot logic.
    std::string const em = ReadSourceFile(ModuleDir() / "Bot/BotIntentEmitter.h");
    CHECK(em.find("std::is_same_v<W, EquipItemIntent>") != std::string::npos);
}

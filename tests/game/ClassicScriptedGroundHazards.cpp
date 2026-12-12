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
#include "tc_catch2.h"

#include "../../src/modules/PlayerbotV2/Bot/Dungeon/ScriptedGroundHazards.h"

using namespace Playerbot::ScriptedGroundHazards;

TEST_CASE("ScriptedGroundHazards: Fel Cracks in City of Dalaran only", "[playerbot][dungeon][ground_hazard]")
{
    REQUIRE(MapHas(2959));
    REQUIRE_FALSE(MapHas(0));
    Def const* d = Find(2959, 553754);
    REQUIRE(d != nullptr);
    REQUIRE(d->radius == 4.0f);
    REQUIRE(d->spell == 24530);
    REQUIRE(Find(0, 553754) == nullptr);       // another map: not a hazard
    REQUIRE(Find(2959, 555247) == nullptr);    // the Prismatic Door: not a hazard
}

TEST_CASE("ScriptedGroundHazards: only a summoned pool with a hostile owner burns", "[playerbot][dungeon][ground_hazard]")
{
    REQUIRE(Burns(0, true, false));            // the Fel Ancient's pool
    REQUIRE_FALSE(Burns(55375400, false, false));  // the world spawn under the boss
    REQUIRE_FALSE(Burns(0, false, false));     // no owner
    REQUIRE_FALSE(Burns(0, true, true));       // a friendly owner
}

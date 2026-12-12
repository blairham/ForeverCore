-- WoW Forever: quest 5721 The Battle of Darrowshire. Putting down the Relic Bundle at the Darrowshire town square started
-- nothing (object 177526 had no script) and Joseph Redpath's spirit, the quest credit, never came.
-- Scripts ported from VMaNGOS go_darrowshire_trigger and npc_joseph_redpath (GPL-2), see classic_eastern_plaguelands.cpp.
-- Prompted by ntlf9t's ForeverCore fork (94c1ca8f), which found the missing script.
UPDATE `gameobject_template` SET `ScriptName`='classic_go_darrowshire_trigger' WHERE `entry`=177526;
UPDATE `creature_template` SET `AIName`='', `ScriptName`='classic_npc_joseph_redpath' WHERE `entry`=10936;

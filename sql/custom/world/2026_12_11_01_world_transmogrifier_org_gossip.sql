-- The Orgrimmar transmogrifier (Mon'ye, creature 270582) uses gossip menu 2998113,
-- which was imported empty, so talking to it offered no "transmogrify" option and the
-- transmogrifier window never opened. Copy the working transmog option from menu 44189
-- (Spellweaver Thaldris, verified build 71139) into menu 2998113. Idempotent.
INSERT INTO `gossip_menu_option`
  (`MenuID`,`GossipOptionID`,`OptionID`,`OptionNpc`,`OptionText`,`OptionBroadcastTextID`,`Language`,`Flags`,
   `ActionMenuID`,`ActionPoiID`,`GossipNpcOptionID`,`BoxCoded`,`BoxMoney`,`BoxText`,`BoxBroadcastTextID`,
   `SpellID`,`OverrideIconID`,`VerifiedBuild`)
SELECT 2998113, 299811300, 0, o.`OptionNpc`, o.`OptionText`, o.`OptionBroadcastTextID`, o.`Language`, o.`Flags`,
       o.`ActionMenuID`, o.`ActionPoiID`, o.`GossipNpcOptionID`, o.`BoxCoded`, o.`BoxMoney`, o.`BoxText`,
       o.`BoxBroadcastTextID`, o.`SpellID`, o.`OverrideIconID`, o.`VerifiedBuild`
FROM `gossip_menu_option` o
WHERE o.`MenuID`=44189 AND o.`OptionNpc`=34
  AND NOT EXISTS (SELECT 1 FROM `gossip_menu_option` x WHERE x.`MenuID`=2998113 AND x.`OptionNpc`=34);

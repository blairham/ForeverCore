-- The last played character is kept per realm, not per account: with several realms on one login, playing on one
-- overwrote the other's, and the client, told of no character on the realm picked, opened the ruleset choice.
-- Safe to run again. A worldserver from before this still works with it: it deletes the account's rows and inserts its own,
-- and one from after it works on the old key too (the insert then updates the account's one row).
DELETE FROM `account_last_played_character` WHERE `realmId` IS NULL;
ALTER TABLE `account_last_played_character`
  MODIFY COLUMN `realmId` int unsigned NOT NULL,
  DROP PRIMARY KEY,
  ADD PRIMARY KEY (`accountId`,`region`,`battlegroup`,`realmId`);

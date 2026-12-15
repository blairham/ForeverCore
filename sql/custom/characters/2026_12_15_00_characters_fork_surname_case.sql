-- Surnames are title case, like names: first letter upper case, the rest lower case ("BEar" -> "Bear").
-- The server normalizes every surname it saves from now on; this fixes the ones saved as typed before that.
-- Safe to run twice: a second run matches no rows.
UPDATE `characters`
SET `surname` = CONCAT(UPPER(LEFT(TRIM(`surname`), 1)), LOWER(SUBSTRING(TRIM(`surname`), 2)))
WHERE `surname` <> ''
  AND BINARY `surname` <> BINARY CONCAT(UPPER(LEFT(TRIM(`surname`), 1)), LOWER(SUBSTRING(TRIM(`surname`), 2)));

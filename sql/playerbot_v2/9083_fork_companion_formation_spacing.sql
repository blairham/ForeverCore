-- Migration: 9083_fork_companion_formation_spacing (fork-only)
-- Date:    2026-12-18
-- Purpose: Our realms ran our own 0083_barrens_chat_more before upstream numbered its Barrens lines 0084 and gave 0083 to
--          0083_companion_formation_spacing. A shared-only migration also records its version in the characters ledger, so
--          those realms have 83 recorded there and skip upstream's 0083: playerbot_v2_character would have no
--          formation_spacing / spacing_yd, and the first query naming them stops the worldserver (ER_BAD_FIELD_ERROR aborts).
--          This adds the same two columns under a version upstream does not use. Where 0083 already added them (any realm
--          that never ran our 0083), MySQL answers "Duplicate column name", which the core logs and goes on from.
-- Reverts: no (0083_companion_formation_spacing owns the columns).

ALTER TABLE playerbot_v2_character
    ADD COLUMN formation_spacing TINYINT UNSIGNED NOT NULL DEFAULT 1,
    ADD COLUMN spacing_yd FLOAT NOT NULL DEFAULT 0;

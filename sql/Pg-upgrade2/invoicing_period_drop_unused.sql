-- @tag: invoicing_period_drop_unused
-- @description: Unbenutzten Abrechnungszeitraum bei Auftragspositionen entfernen
-- @depends: release_4_1_0


ALTER TABLE orderitems     DROP COLUMN invoicing_period_start,
                           DROP COLUMN invoicing_period_end;

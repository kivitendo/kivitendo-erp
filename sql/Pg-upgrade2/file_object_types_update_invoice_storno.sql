-- @tag: file_object_types_update_invoice_storno
-- @description: Typ invoice_storno (Verkaufsrechnungsstorno ausdrucken) für bestehende Stornos korrekt setzen
-- @depends: release_4_1_0 add_invoice_storno_to_file_object_types

UPDATE files SET object_type = 'invoice_storno'
WHERE object_type = 'invoice'
AND (SELECT record_type FROM ar WHERE ar.id = files.object_id) = 'invoice_storno';

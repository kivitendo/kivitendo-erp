-- @tag: zugferd_profiles_as_enum
-- @description: ZUGFeRD-Einstellungen (Profile) als DB-Datentyp
-- @depends: release_4_1_0 customer_create_zugferd_invoices defaults_zugferd_test_mode

CREATE TYPE zugferd_profiles_type AS ENUM (
  'dont_create',
  'factur_x_en16931',
  'factur_x_extended',
  'factur_x_extended_test_mode',
  'xrechnung'
);

ALTER TABLE defaults
ALTER COLUMN create_zugferd_invoices TYPE zugferd_profiles_type
USING CASE create_zugferd_invoices
         WHEN 0 THEN 'dont_create'::zugferd_profiles_type
         WHEN 1 THEN 'factur_x_extended'::zugferd_profiles_type
         WHEN 2 THEN 'factur_x_extended_test_mode'::zugferd_profiles_type
         WHEN 3 THEN 'xrechnung'::zugferd_profiles_type
         WHEN 4 THEN 'xrechnung'::zugferd_profiles_type      -- no test mode anymore
         WHEN 5 THEN 'factur_x_en16931'::zugferd_profiles_type
       END;

ALTER TABLE customer
  ALTER COLUMN create_zugferd_invoices DROP NOT NULL,
  ALTER COLUMN create_zugferd_invoices DROP DEFAULT;

ALTER TABLE customer
ALTER COLUMN create_zugferd_invoices TYPE zugferd_profiles_type
USING CASE create_zugferd_invoices
         WHEN  0 THEN 'dont_create'::zugferd_profiles_type
         WHEN  1 THEN 'factur_x_extended'::zugferd_profiles_type
         WHEN  2 THEN 'factur_x_extended_test_mode'::zugferd_profiles_type
         WHEN  3 THEN 'xrechnung'::zugferd_profiles_type
         WHEN  4 THEN 'xrechnung'::zugferd_profiles_type      -- no test mode anymore
         WHEN  5 THEN 'factur_x_en16931'::zugferd_profiles_type
         ELSE         NULL                                    -- means "follow client config"
       END;

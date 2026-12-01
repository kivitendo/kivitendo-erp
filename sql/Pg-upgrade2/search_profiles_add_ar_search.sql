-- @tag: search_profiles_add_ar_search
-- @description: Suchprofile auch für den Verkaufsrechnungsbericht (ar/search) ermöglichen
-- @depends: add_search_profiles

ALTER TYPE search_profiles_module_type ADD VALUE IF NOT EXISTS 'ar/search';

-- @tag: charts_cleared_dissolve_triggers
-- @description: Ausziffern: Ausziffergruppen bei gelöschten oder geänderten Buchungen auflösen, auch in Datenbanken mit älterer Fassung von charts_cleared
-- @depends: charts_cleared

-- Databases that ran an earlier version of charts_cleared (UKD master before
-- 4.1) lack the triggers that the current version creates. Create them here;
-- for databases that already have them this is a no-op.
CREATE OR REPLACE FUNCTION clearing_dissolve_cleared_group() RETURNS trigger AS $$
BEGIN
  DELETE FROM cleared_group
   WHERE id IN (SELECT cleared_group_id FROM cleared WHERE acc_trans_id = OLD.acc_trans_id);
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS acc_trans_dissolve_cleared_group_on_delete ON acc_trans;
CREATE TRIGGER acc_trans_dissolve_cleared_group_on_delete
  BEFORE DELETE ON acc_trans
  FOR EACH ROW EXECUTE PROCEDURE clearing_dissolve_cleared_group();

DROP TRIGGER IF EXISTS acc_trans_dissolve_cleared_group_on_update ON acc_trans;
CREATE TRIGGER acc_trans_dissolve_cleared_group_on_update
  BEFORE UPDATE OF amount, chart_id ON acc_trans
  FOR EACH ROW
  WHEN (OLD.amount IS DISTINCT FROM NEW.amount OR OLD.chart_id IS DISTINCT FROM NEW.chart_id)
  EXECUTE PROCEDURE clearing_dissolve_cleared_group();

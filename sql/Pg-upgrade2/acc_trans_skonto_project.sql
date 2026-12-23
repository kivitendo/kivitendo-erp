-- @tag: acc_trans_skonto_project
-- @description: Automatisch gebuchtes Skonto bekommt das Projekt der Rechnung
-- @depends: release_4_1_0

-- Skonto booked automatically for bank transactions or SEPA exports (skonto
-- line in the invoice and both lines of the skonto tax correction) used to be
-- booked without project. Set the project the same way
-- SL::DB::Helper::Payment::skonto_project_id does for new bookings. Skonto
-- booked by hand is left as it is. Only the project is set, amounts and
-- charts are not changed.

-- Skonto charts of all taxes.
CREATE TEMPORARY TABLE tmp_skonto_charts AS
  SELECT skonto_sales_chart_id    AS chart_id FROM tax WHERE skonto_sales_chart_id    IS NOT NULL
  UNION
  SELECT skonto_purchase_chart_id AS chart_id FROM tax WHERE skonto_purchase_chart_id IS NOT NULL;

-- Lines booked for bank transactions or SEPA exports: payment and skonto lines
-- of the invoice (ar_id or ap_id) and lines of the skonto tax corrections
-- (gl_id).
CREATE TEMPORARY TABLE tmp_skonto_links AS
  SELECT acc_trans_id, coalesce(ar_id, ap_id) AS arap_id, gl_id FROM bank_transaction_acc_trans
  UNION
  SELECT acc_trans_id, coalesce(ar_id, ap_id) AS arap_id, gl_id FROM sepa_exports_acc_trans;

-- Project of each invoice (see skonto_project_id): if all revenue, expense and
-- inventory lines have the same project, this one. If none of them has a
-- project, the project of the invoice. Otherwise none.
CREATE TEMPORARY TABLE tmp_skonto_project AS
  WITH line_projects AS (
    SELECT trans_id, array_agg(DISTINCT coalesce(project_id, 0)) AS project_ids
    FROM acc_trans
    WHERE chart_link ~  '(^|:)(AR_amount|AP_amount|IC|IC_sale|IC_income|IC_cogs|IC_expense)(:|$)'
      AND chart_link !~ '_paid'
    GROUP BY trans_id
  ),
  invoices AS (
    SELECT id, 'ar' AS arap, globalproject_id FROM ar
    UNION ALL
    SELECT id, 'ap' AS arap, globalproject_id FROM ap
  )
  SELECT inv.id AS trans_id, inv.arap,
    CASE
      WHEN cardinality(lp.project_ids) = 1 AND lp.project_ids[1] <> 0 THEN lp.project_ids[1]
      WHEN lp.project_ids IS NULL OR lp.project_ids = '{0}'           THEN inv.globalproject_id
    END AS project_id
  FROM invoices inv
  LEFT JOIN line_projects lp ON (lp.trans_id = inv.id);

DELETE FROM tmp_skonto_project WHERE project_id IS NULL;

-- Skonto lines in the invoice.
UPDATE acc_trans acc
SET project_id = sp.project_id
FROM tmp_skonto_links link, tmp_skonto_project sp
WHERE link.acc_trans_id = acc.acc_trans_id
  AND link.arap_id      = acc.trans_id
  AND sp.trans_id       = acc.trans_id
  AND acc.project_id IS NULL
  AND acc.chart_id IN (SELECT chart_id FROM tmp_skonto_charts);

-- Skonto tax corrections: GL bookings with a line on a skonto chart, linked to
-- exactly one invoice and without project. Canceled corrections are left out,
-- because their reversal isn't linked and would stay without project.
UPDATE acc_trans acc
SET project_id = sp.project_id
FROM (
  SELECT link.gl_id, min(rl.from_id) AS invoice_id, min(rl.from_table) AS arap
  FROM (SELECT DISTINCT gl_id FROM tmp_skonto_links WHERE gl_id IS NOT NULL) link
  JOIN gl              ON (gl.id = link.gl_id AND NOT coalesce(gl.storno, FALSE))
  JOIN record_links rl ON (rl.to_table = 'gl' AND rl.to_id = link.gl_id AND rl.from_table IN ('ar', 'ap'))
  WHERE NOT EXISTS (SELECT 1 FROM acc_trans a WHERE a.trans_id = link.gl_id AND a.project_id IS NOT NULL)
    AND EXISTS     (SELECT 1 FROM acc_trans a WHERE a.trans_id = link.gl_id AND a.chart_id IN (SELECT chart_id FROM tmp_skonto_charts))
  GROUP BY link.gl_id
  HAVING count(DISTINCT (rl.from_table, rl.from_id)) = 1
) corr, tmp_skonto_project sp
WHERE acc.trans_id = corr.gl_id
  AND sp.trans_id  = corr.invoice_id
  AND sp.arap      = corr.arap
  AND acc.project_id IS NULL;

DROP TABLE tmp_skonto_project;
DROP TABLE tmp_skonto_links;
DROP TABLE tmp_skonto_charts;

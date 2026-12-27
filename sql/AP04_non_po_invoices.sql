/* ============================================================================
   AP04  Non-PO invoices above threshold (with GL account charged)
   ----------------------------------------------------------------------------
   Finds     : Standard/mixed invoices entered in the period with NO purchase
               order on the header or on ANY line, at or above the threshold,
               excluding supplier types that are legitimately non-PO (tax
               authority, employees). Shows the main GL account charged and
               flags invoices charged to a balance-sheet ASSET account
               (inventory, fixed assets, prepayments) - stock and assets
               should come through a PO.
   Why       : Procurement bypass. Non-PO spend skips the requisition, quote
               and approval workflow.
   the ERP environment note : AP does not tag invoices as goods or services, so every non-PO
               invoice is listed. Two columns sharpen it: SITE_REQUIRES_PO (the
               supplier site is set to "Hold Unmatched Invoices", i.e. this
               supplier should only be paid through a PO) and PO_REQUIRED_HOLD
               (whether Oracle's PO REQUIRED hold fired and was released).
               SUPPLIER_PROFILE compares with the supplier's own last 12 months:
               a supplier that mostly bills through POs sending a non-PO invoice
               is a bypass signal; one that never uses POs (utilities, rent,
               statutory) is a policy question best reviewed as a list, not
               invoice by invoice (Sept-2026 first run: 509 invoices).
   Fixes     : 1) R12 matches POs at LINE level - header po_header_id is usually
                  blank even on PO invoices, so header-only checks over-report.
               2) Only ITEM/ACCRUAL/FREIGHT/MISC distributions are read. The old
                  "account_type = 'A'" filter also matched the recoverable VAT
                  distribution (an asset account) on almost every invoice.
               3) One row per invoice - the old distribution-level join repeated
                  the invoice amount per account and double counted totals.
   Anchor    : ap_invoices_all.creation_date
   Binds     : start_date, end_date, non_po_min_amount, excluded_vendor_types
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                            AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                        AS d_end_excl,
           TO_NUMBER(:non_po_min_amount)                                 AS min_amount,
           ',' || UPPER(REPLACE(:excluded_vendor_types, ' ', '')) || ',' AS excl_types
    FROM   dual
),
inv AS (
    SELECT i.invoice_id
    FROM   ap_invoices_all i
    CROSS  JOIN p
    JOIN   ap_suppliers v ON v.vendor_id = i.vendor_id
    WHERE  i.creation_date >= p.d_start
    AND    i.creation_date <  p.d_end_excl
    AND    i.cancelled_date IS NULL
    AND    i.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
    AND    i.po_header_id IS NULL
    AND    NOT EXISTS (SELECT 1
                       FROM   ap_invoice_lines_all l
                       WHERE  l.invoice_id = i.invoice_id
                       AND    l.po_header_id IS NOT NULL)
    AND    NVL(i.base_amount, i.invoice_amount) >= p.min_amount
    AND    INSTR(p.excl_types,
                 ',' || UPPER(REPLACE(NVL(v.vendor_type_lookup_code, 'NONE'), ' ', '')) || ',') = 0
),
acct AS (
    SELECT d.invoice_id,
           d.dist_code_combination_id,
           SUM(NVL(d.base_amount, d.amount)) AS item_amount
    FROM   ap_invoice_distributions_all d
    WHERE  d.invoice_id IN (SELECT invoice_id FROM inv)
    AND    d.line_type_lookup_code IN ('ITEM', 'ACCRUAL', 'FREIGHT', 'MISCELLANEOUS')
    GROUP  BY d.invoice_id, d.dist_code_combination_id
    HAVING SUM(NVL(d.base_amount, d.amount)) <> 0
),
acct_ranked AS (
    SELECT a.invoice_id,
           a.dist_code_combination_id,
           gcc.account_type,
           ROW_NUMBER() OVER (PARTITION BY a.invoice_id ORDER BY ABS(a.item_amount) DESC) AS rn,
           COUNT(*)     OVER (PARTITION BY a.invoice_id)                                AS n_accounts,
           MAX(CASE WHEN gcc.account_type = 'A' THEN 'Y' ELSE 'N' END)
                        OVER (PARTITION BY a.invoice_id)                                AS any_asset
    FROM   acct a
    JOIN   gl_code_combinations gcc ON gcc.code_combination_id = a.dist_code_combination_id
),
usage_base AS (
    -- the same suppliers' invoices over the 12 months to period end, PO-matched or not
    SELECT i2.vendor_id,
           NVL(i2.base_amount, i2.invoice_amount) AS amount_kes,
           CASE WHEN EXISTS (SELECT 1 FROM ap_invoice_lines_all l2
                             WHERE  l2.invoice_id = i2.invoice_id
                             AND    l2.po_header_id IS NOT NULL)
                THEN 1 ELSE 0 END                 AS is_po
    FROM   ap_invoices_all i2
    CROSS  JOIN p
    WHERE  i2.vendor_id IN (SELECT ii.vendor_id FROM ap_invoices_all ii
                            WHERE  ii.invoice_id IN (SELECT invoice_id FROM inv))
    AND    i2.creation_date >= ADD_MONTHS(p.d_end_excl, -12)
    AND    i2.creation_date <  p.d_end_excl
    AND    i2.cancelled_date IS NULL
    AND    i2.invoice_type_lookup_code IN ('STANDARD', 'MIXED')
),
usage AS (
    SELECT u.vendor_id,
           SUM(u.amount_kes)                                    AS total_kes,
           SUM(CASE WHEN u.is_po = 1 THEN u.amount_kes ELSE 0 END) AS po_kes
    FROM   usage_base u
    GROUP  BY u.vendor_id
)
SELECT v.vendor_name                                         AS vendor_name,
       v.segment1                                            AS vendor_number,
       NVL(v.vendor_type_lookup_code, '(none)')              AS vendor_type,
       i.invoice_num                                         AS invoice_num,
       i.invoice_date                                        AS invoice_date,
       TRUNC(i.creation_date)                                AS entered_on,
       fu.user_name                                          AS entered_by,
       i.source                                              AS invoice_source,
       i.description                                         AS description,
       i.invoice_currency_code                               AS currency,
       i.invoice_amount                                      AS invoice_amount,
       k.concatenated_segments                               AS primary_gl_account,
       DECODE(ar.account_type, 'A', 'Asset', 'E', 'Expense', 'L', 'Liability',
              'O', 'Equity', 'R', 'Revenue', ar.account_type) AS primary_account_type,
       ar.n_accounts                                         AS gl_accounts_charged,
       NVL(ar.any_asset, 'N')                                AS charged_to_asset_account,
       ROUND(100 * us.po_kes / NULLIF(us.total_kes, 0), 1)   AS supplier_po_share_pct,
       CASE WHEN us.po_kes / NULLIF(us.total_kes, 0) >= 0.5 THEN 'Mostly bills via POs'
            WHEN us.po_kes > 0                              THEN 'Mixed PO / non-PO'
            ELSE 'Never bills via POs' END                  AS supplier_profile,
       -- supplier site set to "Hold Unmatched Invoices" = this supplier must be paid via a PO
       NVL(ss.hold_unmatched_invoices_flag, 'N')             AS site_requires_po,
       CASE WHEN EXISTS (SELECT 1 FROM ap_holds_all h
                         WHERE  h.invoice_id = i.invoice_id
                         AND    h.hold_lookup_code = 'PO REQUIRED'
                         AND    h.release_lookup_code IS NULL)
                 THEN 'Open'
            WHEN EXISTS (SELECT 1 FROM ap_holds_all h
                         WHERE  h.invoice_id = i.invoice_id
                         AND    h.hold_lookup_code = 'PO REQUIRED')
                 THEN 'Released'
            ELSE 'None' END                                  AS po_required_hold,
       DECODE(i.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', i.payment_status_flag)          AS payment_status,
       NVL(i.base_amount, i.invoice_amount)                  AS risk_amount_kes,
       i.invoice_id                                          AS invoice_id
FROM   inv x
JOIN   ap_invoices_all i  ON i.invoice_id = x.invoice_id
JOIN   ap_suppliers v     ON v.vendor_id  = i.vendor_id
LEFT   JOIN ap_supplier_sites_all ss ON ss.vendor_site_id = i.vendor_site_id
LEFT   JOIN usage us      ON us.vendor_id  = i.vendor_id
LEFT   JOIN acct_ranked ar ON ar.invoice_id = i.invoice_id AND ar.rn = 1
LEFT   JOIN gl_code_combinations_kfv k ON k.code_combination_id = ar.dist_code_combination_id
LEFT   JOIN fnd_user fu   ON fu.user_id = i.created_by
ORDER  BY risk_amount_kes DESC;

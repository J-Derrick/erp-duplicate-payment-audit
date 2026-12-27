/* ============================================================================
   AP13  Invoice holds released manually (by a person, not by Oracle)
   ----------------------------------------------------------------------------
   Finds     : Holds released in the period with a manual release (at the ERP environment:
               "HOLDS QUICK RELEASED") for the hold types in release_hold_codes:
                 PO REQUIRED  supplier site set to "Hold Unmatched Invoices" and
                              the invoice has no PO - released = a PO-only
                              supplier paid without a PO
                 VENDOR       supplier site set to "Hold Unvalidated Invoices"
                              (supplier deliberately put on hold) - released =
                              that supplier's invoice let through
                 QTY REC / QTY ORD / PRICE / AMT ...  3-way match holds
               Flags self-release (the user who keyed the invoice released it)
               and shows the supplier SITE's hold reason; reasons citing KRA or
               an agency notice are flagged (<snapshot_date>: several site holds
               cite KRA letters).
   Why       : A manual release is the moment a control is overridden. Every
               one should be supported by evidence.
   the ERP environment note : QUALITY (4-way: billed > accepted) is excluded by default -
               ~8,300 were quick-released in 12 months because acceptance is not
               recorded in Oracle. AP26 reports QUALITY release volumes by user,
               and AP09 tests whether the goods were actually received.
               System releases (VARIANCE CORRECTED, MATCHED, CAN FUNDS CHECK,
               ENCUMBRANCE ACCTG OK, AMOUNT LOWERED - all by APPSMGR) are ignored.
   Anchor    : ap_holds_all.last_update_date (release date)
   Binds     : start_date, end_date, release_hold_codes, system_release_codes
   ============================================================================ */
WITH p AS (
    SELECT TO_DATE(:start_date, 'YYYY-MM-DD')                           AS d_start,
           TO_DATE(:end_date,   'YYYY-MM-DD') + 1                       AS d_end_excl,
           ',' || UPPER(REPLACE(:release_hold_codes,   ' ', '')) || ',' AS hold_codes,
           ',' || UPPER(REPLACE(:system_release_codes, ' ', '')) || ',' AS sys_codes
    FROM   dual
)
SELECT v.vendor_name                                              AS vendor_name,
       v.segment1                                                 AS vendor_number,
       i.invoice_num                                              AS invoice_num,
       i.invoice_date                                             AS invoice_date,
       fe.user_name                                               AS invoice_entered_by,
       i.invoice_currency_code                                    AS currency,
       i.invoice_amount                                           AS invoice_amount,
       ph.segment1                                                AS po_number,
       h.hold_lookup_code                                         AS hold_code,
       h.hold_reason                                              AS hold_reason,
       ss.hold_reason                                             AS site_hold_reason,
       CASE WHEN UPPER(NVL(ss.hold_reason, ' ')) LIKE '%KRA%'
              OR UPPER(NVL(ss.hold_reason, ' ')) LIKE '%AGENCY%'
            THEN 'Y' ELSE 'N' END                                 AS kra_or_agency_notice,
       TRUNC(h.hold_date)                                         AS held_on,
       h.release_lookup_code                                      AS release_code,
       h.release_reason                                           AS release_reason,
       TRUNC(h.last_update_date)                                  AS released_on,
       ROUND((h.last_update_date - h.hold_date) * 24, 1)          AS hours_on_hold,
       fr.user_name                                               AS released_by,
       CASE WHEN h.last_updated_by = i.created_by
            THEN 'Y' ELSE 'N' END                                 AS same_user_entered_and_released,
       DECODE(i.payment_status_flag, 'Y', 'Paid', 'P', 'Partially paid',
              'N', 'Unpaid', i.payment_status_flag)               AS payment_status,
       NVL(i.base_amount, i.invoice_amount)                       AS risk_amount_kes,
       i.invoice_id                                               AS invoice_id,
       h.hold_id                                                  AS hold_id
FROM   ap_holds_all h
CROSS  JOIN p
JOIN   ap_invoices_all i            ON i.invoice_id        = h.invoice_id
JOIN   ap_suppliers v               ON v.vendor_id         = i.vendor_id
LEFT   JOIN ap_supplier_sites_all ss ON ss.vendor_site_id   = i.vendor_site_id
LEFT   JOIN po_line_locations_all ll ON ll.line_location_id = h.line_location_id
LEFT   JOIN po_headers_all ph       ON ph.po_header_id     = ll.po_header_id
LEFT   JOIN fnd_user fe             ON fe.user_id          = i.created_by
LEFT   JOIN fnd_user fr             ON fr.user_id          = h.last_updated_by
WHERE  h.release_lookup_code IS NOT NULL
AND    h.last_update_date >= p.d_start
AND    h.last_update_date <  p.d_end_excl
AND    i.cancelled_date IS NULL
AND    INSTR(p.hold_codes, ',' || UPPER(REPLACE(h.hold_lookup_code,    ' ', '')) || ',') > 0
AND    INSTR(p.sys_codes,  ',' || UPPER(REPLACE(h.release_lookup_code, ' ', '')) || ',') = 0
ORDER  BY risk_amount_kes DESC;

-- Every place a PIN can sit for one supplier. Enter part of the name, e.g. CRIMSON
SELECT v.vendor_name, v.segment1 AS vendor_number, v.vendor_type_lookup_code AS vendor_type,
       v.enabled_flag, v.end_date_active, v.num_1099 AS taxpayer_id,
       v.vat_registration_num AS supplier_tax_reg, ss.vendor_site_code,
       ss.vat_registration_num AS site_tax_reg, ss.country
FROM   ap_suppliers v
LEFT   JOIN ap_supplier_sites_all ss ON ss.vendor_id = v.vendor_id
WHERE  UPPER(v.vendor_name) LIKE '%' || UPPER(:supplier_name) || '%'
ORDER  BY v.vendor_name, ss.vendor_site_code;

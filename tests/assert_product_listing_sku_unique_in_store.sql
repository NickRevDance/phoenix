{{ config(severity = 'warn') }}

-- A product SKU names one product within a store. GA4 product views resolve on it; a shared SKU falls through to the page.

select
      l.store_code
    , trim(l.product_sku)                       as product_sku
    , count(distinct l.bigcommerce_product_id)  as products
from {{ ref('dim_product_listing') }} l
where nullif(trim(l.product_sku), '') is not null
group by l.store_code, trim(l.product_sku)
having count(distinct l.bigcommerce_product_id) > 1

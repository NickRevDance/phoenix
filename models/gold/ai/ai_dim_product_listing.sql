{{ config(alias = 'dim_product_listing') }}

select
      g.bigcommerce_variant_key as product_listing_key
    , g.product_key
    , g.source_system
    , g.store_code
    , g.bigcommerce_variant_id
    , g.bigcommerce_product_id
    , g.sku
    , g.product_sku
    , g.product_name
    , g.product_type
    , g.brand_name
    , g.category_names
    , g.product_url_path
    , g.product_url_key
    , g.brand_url_key
    , g.category_url_keys
    , g.is_visible
    , g.is_featured
    , g.purchasing_disabled as is_purchasing_disabled
    , g.availability
    , g.inventory_tracking
    , g.inventory_level
    , g.inventory_warning_level
    , g.list_price
    , g.sale_price
    , g.calculated_price
    , g.retail_price
    , g.cost_price
    , g.product_total_sold
    , g.product_view_count
    , g.product_reviews_count
    , g.product_average_rating
    , g.product_created_datetime_utc
    , g.product_modified_datetime_utc
    , g.record_source_table
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_bigcommerce_product_variant') }} as g

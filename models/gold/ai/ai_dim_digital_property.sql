{{ config(alias = 'dim_digital_property') }}

select
      g.digital_property_key
    , g.property_code
    , g.property_name
    , g.source_system
    , g.store_code
    , g.sales_channel_key
    , g.business_line
    , g.storefront_host
    , g.klaviyo_platform_account
    , g.property_time_zone
    , g.currency_code
    , g.is_ecommerce_instrumented_flag
    , g.is_search_instrumented_flag
    , g.is_consent_mode_flag
    , g.export_start_date
    , g.reporting_start_date
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_digital_property') }} as g

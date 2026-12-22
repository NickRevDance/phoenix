{{ config(
    materialized = 'incremental',
    unique_key = ['digital_event_key', 'event_date'],
    incremental_strategy = 'merge',
    on_schema_change = 'sync_all_columns',
    liquid_clustered_by = ['event_date'],
    merge_exclude_columns = ['etl_insert_datetime']
) }}

-- GA4 rows of fact_digital_event. Each run rewrites the last digital_event_lookback_days of each property whole, so a
-- row's type, page type and product are as of its last night in the window. event_date is in the merge key only to
-- let the merge skip files outside the window; digital_event_key is unique on its own.

with

{%- if is_incremental() %}

property_window as (

    select
          t.platform_account                                                    as property_code
        , date_sub(max(t.event_date), {{ var('digital_event_lookback_days') }}) as window_start_date
    from {{ this }} t
    group by t.platform_account

),
{%- endif %}

ga4_event as (

    select
          e.digital_event_key
        , e.property_code
        , e.event_name
        , e.event_datetime_utc
        , e.user_pseudo_id
        , e.ga_session_id
        , e.ga_session_number
        , e.analytics_storage
        , e.entrances
        , e.engagement_time_msec
        , e.session_source
        , e.session_medium
        , e.session_campaign_value
        , e.ga4_default_channel_group
        , {{ page_host('e.page_location') }}                                    as page_host
        , {{ page_path('e.page_location') }}                                    as page_path
        , e.search_term
        , e.link_domain
        , e.form_id
        , nullif(trim(e.first_item_id), '')                                     as first_item_id
        , e.item_list_name
        , e.item_count
        , e.item_quantity
        , e.event_value
        , e.currency_code
        , e.transaction_id
    from {{ ref('silver_ga4_events') }} e
    {%- if is_incremental() %}
    left join property_window w
        on w.property_code = e.property_code
    where e.event_date >= coalesce(w.window_start_date, date'2000-01-01')
    {%- endif %}

),

event_name as (

    select
          n.event_name
        , m.digital_event_type_code
        , coalesce(m.load_rule, 'LOAD')                                         as load_rule
    from (select distinct g.event_name from ga4_event g) n
    left join {{ ref('ref_digital_event_name_map') }} m
        on m.source_system = 'GA4'
        and ((m.match_type = 'EXACT' and m.source_event_name = n.event_name)
          or (m.match_type = 'REGEX' and n.event_name rlike m.source_event_name))
    qualify row_number() over (partition by n.event_name order by m.match_type) = 1

),

typed as (

    select
          g.*
        , coalesce(t.digital_event_type_key, {{ unknown_member_key() }})        as digital_event_type_key
        , coalesce(t.digital_event_type_code, 'UNCLASSIFIED')                   as digital_event_type_code
        , g.user_pseudo_id is not null and g.ga_session_id is not null          as has_session
    from ga4_event g
    inner join event_name n
        on n.event_name = g.event_name
    left join {{ ref('dim_digital_event_type') }} t
        on t.digital_event_type_code = n.digital_event_type_code
    where n.load_rule = 'LOAD'

),

-- a SKU that sits on two products of one store is left out, so the event falls through to its page
product_sku as (

    select
          l.store_code
        , trim(l.product_sku)                                                   as item_id
        , min(l.bigcommerce_product_id)                                         as bigcommerce_product_id
    from {{ ref('dim_product_listing') }} l
    where nullif(trim(l.product_sku), '') is not null
    group by l.store_code, trim(l.product_sku)
    having count(distinct l.bigcommerce_product_id) = 1

),

variant_sku as (

    select
          l.store_code
        , trim(l.sku)                                                           as item_id
        , min(l.bigcommerce_product_id)                                         as bigcommerce_product_id
        , max(l.product_key)                                                    as product_key
    from {{ ref('dim_product_listing') }} l
    where nullif(trim(l.sku), '') is not null
    group by l.store_code, trim(l.sku)
    having count(distinct l.bigcommerce_product_id) = 1

),

resolved as (

    select
          t.*
        , p.digital_property_key
        , p.store_code
        , p.sales_channel_key
        , p.business_line
        , s.traffic_source_key                                                  as session_traffic_source_key
        , pg.host_role
        , pg.page_type
        , t.digital_event_type_code in ('PRODUCT_VIEW', 'ADD_TO_CART', 'REMOVE_FROM_CART') as is_product_event
        , t.digital_event_type_code in ('ADD_TO_CART', 'REMOVE_FROM_CART')      as is_variant_event
        , ps.bigcommerce_product_id                                             as sku_product_id
        , vs.bigcommerce_product_id                                             as variant_product_id
        , vs.product_key                                                        as variant_product_key
        , pg.bigcommerce_product_key                                            as page_product_key
    from typed t
    left join {{ ref('dim_digital_property') }} p
        on p.property_code = t.property_code
    left join {{ ref('silver_stage_ga4_session') }} s
        on s.property_code = t.property_code
        and s.user_pseudo_id = t.user_pseudo_id
        and s.ga_session_id = t.ga_session_id
    left join {{ ref('silver_stage_digital_page') }} pg
        on pg.property_code = t.property_code
        and pg.page_host = t.page_host
        and pg.page_path = t.page_path
    left join product_sku ps
        on t.digital_event_type_code = 'PRODUCT_VIEW'
        and ps.store_code = p.store_code
        and ps.item_id = t.first_item_id
    left join variant_sku vs
        on t.digital_event_type_code in ('ADD_TO_CART', 'REMOVE_FROM_CART')
        and vs.store_code = p.store_code
        and vs.item_id = t.first_item_id

)

select
      r.digital_event_key
    , 'GA4'                                                                     as source_system
    , r.property_code                                                           as platform_account
    , r.business_line
    , cast(null as string)                                                      as source_event_id
    , cast(null as bigint)                                                      as marketing_event_key
    , coalesce(r.digital_property_key, {{ unknown_member_key() }})              as digital_property_key
    , r.store_code
    , coalesce(r.sales_channel_key, {{ unknown_member_key() }})                 as sales_channel_key
    , r.digital_event_type_key
    , r.digital_event_type_code
    , r.event_name                                                              as source_event_name
    , to_date(from_utc_timestamp(r.event_datetime_utc, 'America/Chicago'))      as event_date
    , cast(date_format(from_utc_timestamp(r.event_datetime_utc, 'America/Chicago'), 'yyyyMMdd') as int) as event_date_key
    , r.event_datetime_utc
    , case when r.has_session then xxhash64(r.property_code, r.user_pseudo_id, r.ga_session_id) else {{ unknown_member_key() }} end as digital_session_key
    , case when r.user_pseudo_id is not null then xxhash64(r.property_code, r.user_pseudo_id) else {{ unknown_member_key() }} end as digital_visitor_key
    , r.user_pseudo_id
    , r.ga_session_id
    , cast(r.ga_session_number as int)                                          as ga_session_number
    , coalesce(r.analytics_storage = 'No', false)                               as is_consent_denied_flag
    , coalesce(r.entrances = 1, false)                                          as is_entrance_flag
    , cast({{ unknown_member_key() }} as bigint)                                as marketing_profile_key
    , cast({{ unknown_member_key() }} as bigint)                                as customer_key
    , coalesce(
          r.session_traffic_source_key
        , {{ digital_traffic_source_key('r.property_code', 'r.session_source', 'r.session_medium', 'r.session_campaign_value', 'r.ga4_default_channel_group') }}
      )                                                                         as traffic_source_key
    , r.page_host
    , r.page_path
    , coalesce(r.page_type, 'UNKNOWN')                                          as page_type
    , coalesce(r.host_role = 'STOREFRONT', false)                               as is_storefront_host_flag
    -- a term holding an email is replaced whole, so no name typed beside it stays
    , case
        when r.digital_event_type_code not in ('SEARCH', 'SEARCH_RESULTS_VIEW') then null
        when r.search_term rlike {{ email_pattern() }} then '[redacted]'
        else nullif(lower(trim(r.search_term)), '')
      end                                                                       as search_term
    , case when r.digital_event_type_code = 'OUTBOUND_CLICK' then {{ redact_email('r.link_domain') }} end as link_domain
    , case when r.digital_event_type_code in ('FORM_START', 'FORM_SUBMIT') then r.form_id end as form_id
    , case when r.digital_event_type_code = 'CATALOG_PAGE_VIEW'
           then nullif(regexp_extract(r.page_path, '/view/([^/]+)', 1), '') end as catalog_document_id
    , case when r.digital_event_type_code = 'CATALOG_PAGE_VIEW'
           then try_cast(regexp_extract(r.event_name, '([0-9]+)$', 1) as int) end as catalog_page_number
    , cast(case
        when not r.is_product_event then {{ unknown_member_key() }}
        when r.sku_product_id is not null then xxhash64(r.store_code, r.sku_product_id)
        when r.variant_product_id is not null then xxhash64(r.store_code, r.variant_product_id)
        else coalesce(r.page_product_key, {{ unknown_member_key() }})
      end as bigint)                                                            as bigcommerce_product_key
    , case
        when not r.is_variant_event or r.first_item_id is null then '{{ default_member_key() }}'
        else coalesce(r.variant_product_key, '{{ unknown_member_key() }}')
      end                                                                       as product_key
    , case
        when not r.is_product_event then 'NONE'
        when r.sku_product_id is not null then 'PRODUCT_SKU'
        when r.variant_product_id is not null then 'VARIANT_SKU'
        when r.page_product_key <> {{ unknown_member_key() }} then 'PAGE_URL'
        else 'NONE'
      end                                                                       as product_resolution_method
    , {{ redact_email('r.first_item_id') }}                                     as source_item_id
    , case when r.digital_event_type_code = 'PRODUCT_LIST_VIEW' then {{ redact_email('r.item_list_name') }} end as item_list_name
    , nullif(r.item_count, 0)                                                   as item_count
    , r.item_quantity
    , r.event_value
    , r.currency_code
    , case when r.digital_event_type_code = 'PURCHASE' then r.transaction_id end as ga4_transaction_id
    , cast(case
        when r.digital_event_type_code = 'PURCHASE' and r.transaction_id is not null
        then xxhash64(r.property_code, r.transaction_id)
        else {{ unknown_member_key() }}
      end as bigint)                                                            as digital_order_key
    , r.engagement_time_msec
    , 'silver_ga4_events'                                                       as record_source_table
    , {{ audit_columns() }}
from resolved r

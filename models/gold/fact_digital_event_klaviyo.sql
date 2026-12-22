{{ config(materialized = 'table') }}

-- Klaviyo onsite rows of fact_digital_event, replaced at each build so the profile, customer and product keys stay current.

with

onsite_event as (

    select
          e.*
        , t.integration_name
        , {{ page_host('e.page_url') }}                                         as page_host
        , {{ page_path('e.page_url') }}                                         as page_path
    from {{ ref('fact_marketing_event') }} e
    inner join {{ ref('dim_marketing_event_type') }} t
        on t.marketing_event_type_key = e.marketing_event_type_key
    where t.event_category = 'ONSITE'

),

-- a map row naming the integration wins over the name-only row
metric_type as (

    select
          n.metric_name
        , n.integration_name
        , m.digital_event_type_code
    from (select distinct o.metric_name, o.integration_name from onsite_event o) n
    inner join {{ ref('ref_digital_event_name_map') }} m
        on m.source_system = 'Klaviyo'
        and m.load_rule = 'LOAD'
        and m.source_event_name = n.metric_name
        and (m.integration_name is null or m.integration_name = n.integration_name)
    qualify row_number() over (
        partition by n.metric_name, n.integration_name
        order by case when m.integration_name is null then 2 else 1 end
    ) = 1

),

resolved as (

    select
          o.*
        , t.digital_event_type_key
        , t.digital_event_type_code
        , p.digital_property_key
        , p.store_code
        , p.sales_channel_key
        , pg.host_role
        , pg.page_type
        , case when t.digital_event_type_code in ('PRODUCT_VIEW', 'ADD_TO_CART') then pg.bigcommerce_product_key end as page_product_key
        , pr.customer_key
    from onsite_event o
    left join metric_type mt
        on mt.metric_name = o.metric_name
        and mt.integration_name <=> o.integration_name
    left join {{ ref('dim_digital_event_type') }} t
        on t.digital_event_type_code = mt.digital_event_type_code
    left join {{ ref('ref_digital_property_host') }} h
        on h.host_role = 'STOREFRONT'
        and o.page_host like h.host_pattern
    left join {{ ref('dim_digital_property') }} p
        on p.property_code = h.property_code
    left join {{ ref('silver_stage_digital_page') }} pg
        on pg.property_code <=> h.property_code
        and pg.page_host = o.page_host
        and pg.page_path = o.page_path
    left join {{ ref('dim_marketing_profile') }} pr
        on pr.marketing_profile_key = o.marketing_profile_key

)

select
      xxhash64('Klaviyo', r.platform_account, r.event_id)                       as digital_event_key
    , 'Klaviyo'                                                                 as source_system
    , r.platform_account
    , case when r.platform_account = '2D4' then 'DTC' else 'B2B' end            as business_line
    , r.event_id                                                                as source_event_id
    , r.marketing_event_key
    , coalesce(r.digital_property_key, {{ unknown_member_key() }})              as digital_property_key
    , r.store_code
    , coalesce(r.sales_channel_key, {{ unknown_member_key() }})                 as sales_channel_key
    , coalesce(r.digital_event_type_key, {{ unknown_member_key() }})            as digital_event_type_key
    , coalesce(r.digital_event_type_code, 'UNCLASSIFIED')                       as digital_event_type_code
    , r.metric_name                                                             as source_event_name
    , r.event_date
    , r.event_date_key
    , r.event_datetime_utc
    , cast({{ unknown_member_key() }} as bigint)                                as digital_session_key
    , cast({{ unknown_member_key() }} as bigint)                                as digital_visitor_key
    , cast(null as string)                                                      as user_pseudo_id
    , cast(null as bigint)                                                      as ga_session_id
    , cast(null as int)                                                         as ga_session_number
    , false                                                                     as is_consent_denied_flag
    , false                                                                     as is_entrance_flag
    , r.marketing_profile_key
    , coalesce(r.customer_key, {{ unknown_member_key() }})                      as customer_key
    , cast(case
        when coalesce(nullif(trim(r.utm_source), ''), nullif(trim(r.utm_medium), ''), nullif(trim(r.utm_campaign), '')) is null
        then {{ default_member_key() }}
        else {{ digital_traffic_source_key('r.platform_account', 'r.utm_source', 'r.utm_medium', 'r.utm_campaign', "'(none)'") }}
      end as bigint)                                                            as traffic_source_key
    , r.page_host
    , r.page_path
    , coalesce(r.page_type, 'UNKNOWN')                                          as page_type
    , coalesce(r.host_role = 'STOREFRONT', false)                               as is_storefront_host_flag
    , cast(null as string)                                                      as search_term
    , cast(null as string)                                                      as link_domain
    , case when r.digital_event_type_code like 'FORM%' then r.form_id end       as form_id
    , cast(null as string)                                                      as catalog_document_id
    , cast(null as int)                                                         as catalog_page_number
    , cast(coalesce(r.page_product_key, {{ unknown_member_key() }}) as bigint)  as bigcommerce_product_key
    , '{{ default_member_key() }}'                                              as product_key
    , case when r.page_product_key <> {{ unknown_member_key() }} then 'PAGE_URL' else 'NONE' end as product_resolution_method
    , cast(null as string)                                                      as source_item_id
    , cast(null as string)                                                      as item_list_name
    , r.item_count
    , cast(null as bigint)                                                      as item_quantity
    , r.event_value
    , r.currency_code
    , cast(null as string)                                                      as ga4_transaction_id
    , cast({{ unknown_member_key() }} as bigint)                                as digital_order_key
    , cast(null as bigint)                                                      as engagement_time_msec
    , 'fact_marketing_event'                                                    as record_source_table
    , {{ audit_columns() }}
from resolved r

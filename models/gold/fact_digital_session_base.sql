{{ config(materialized = 'table') }}

-- Everything on fact_digital_session except its channel, campaign and order columns. The order link reads its
-- session's attributes here and the session fact reads its orders from the order link, so the two do not form a cycle.

{%- set stage_flags = [
    ('has_product_list_view_flag', 'PRODUCT_LIST_VIEW'), ('has_product_view_flag', 'PRODUCT_VIEW'),
    ('has_add_to_cart_flag', 'ADD_TO_CART'), ('has_view_cart_flag', 'VIEW_CART'),
    ('has_begin_checkout_flag', 'BEGIN_CHECKOUT'), ('has_add_shipping_info_flag', 'ADD_SHIPPING_INFO'),
    ('has_add_payment_info_flag', 'ADD_PAYMENT_INFO'), ('has_purchase_flag', 'PURCHASE')
] %}
{%- set page_counts = [
    ('product_page_view_count', 'PRODUCT'), ('category_page_view_count', 'CATEGORY'), ('cart_page_view_count', 'CART'),
    ('checkout_page_view_count', 'CHECKOUT'), ('order_confirmation_page_view_count', 'ORDER_CONFIRMATION'),
    ('account_application_page_view_count', 'ACCOUNT_APPLICATION'),
    ('account_application_confirmation_page_view_count', 'ACCOUNT_APPLICATION_CONFIRMATION')
] %}

with

session_event as (

    select e.*
    from {{ ref('fact_digital_event') }} e
    where e.source_system = 'GA4'
      and e.digital_session_key <> {{ unknown_member_key() }}

),

session_total as (

    select
          e.digital_session_key
        , min(e.event_date)                                                     as session_date
        , min(e.event_datetime_utc)                                             as session_start_datetime_utc
        , max(e.event_datetime_utc)                                             as session_end_datetime_utc
        , count(distinct e.event_date) > 1                                      as is_multi_day_session_flag
        , bool_or(e.is_storefront_host_flag)                                    as has_storefront_event
        , bool_or(e.page_type = 'CATALOG')                                      as has_catalog_event
        , cast(coalesce(sum(e.engagement_time_msec), 0) / 1000 as decimal(18,3)) as engagement_time_seconds
        , count(*)                                                              as event_count
        , count_if(e.digital_event_type_code = 'PAGE_VIEW')                     as page_view_count
        {%- for column_name, event_type in stage_flags %}
        , bool_or(e.digital_event_type_code = '{{ event_type }}')               as {{ column_name }}
        {%- endfor %}
        , count_if(e.digital_event_type_code in ('SEARCH', 'SEARCH_RESULTS_VIEW')) as search_count
        , count_if(e.digital_event_type_code = 'PRODUCT_VIEW')                  as product_view_count
        , count(distinct case when e.digital_event_type_code = 'PRODUCT_VIEW'
                               and e.bigcommerce_product_key <> {{ unknown_member_key() }}
                              then e.bigcommerce_product_key end)               as products_viewed_count
        , count_if(e.digital_event_type_code = 'ADD_TO_CART')                   as add_to_cart_count
        , count_if(e.digital_event_type_code = 'CATALOG_PAGE_VIEW')             as catalog_page_view_count
        {%- for column_name, page_type in page_counts %}
        , count_if(e.digital_event_type_code = 'PAGE_VIEW' and e.page_type = '{{ page_type }}') as {{ column_name }}
        {%- endfor %}
    from session_event e
    group by e.digital_session_key

)

select
      t.digital_session_key
    , 'GA4'                                                                     as source_system
    , s.property_code                                                           as platform_account
    , p.business_line
    , coalesce(p.digital_property_key, {{ unknown_member_key() }})              as digital_property_key
    , p.store_code
    , coalesce(p.sales_channel_key, {{ unknown_member_key() }})                 as sales_channel_key
    , coalesce(p.is_ecommerce_instrumented_flag, false)                         as is_ecommerce_instrumented_flag
    , s.digital_visitor_key
    , s.user_pseudo_id
    , s.ga_session_id
    , cast(s.ga_session_number as int)                                          as ga_session_number
    , coalesce(s.ga_session_number = 1, false)                                  as is_new_visitor_flag
    , t.session_date
    , cast(date_format(t.session_date, 'yyyyMMdd') as int)                      as session_date_key
    , t.session_start_datetime_utc
    , t.session_end_datetime_utc
    , cast(unix_timestamp(t.session_end_datetime_utc) - unix_timestamp(t.session_start_datetime_utc) as int) as session_duration_seconds
    , t.is_multi_day_session_flag
    , case
        when t.has_storefront_event then 'STOREFRONT'
        when t.has_catalog_event then 'CATALOG_ONLY'
        else 'OTHER'
      end                                                                       as session_scope
    , s.traffic_source_key
    , s.session_source
    , s.session_medium
    , s.session_campaign_value
    , s.ga4_default_channel_group
    , s.session_manual_campaign_id
    , s.session_content
    , s.session_term
    , l.page_host                                                               as landing_page_host
    , l.page_path                                                               as landing_page_path
    , coalesce(l.page_type, 'UNKNOWN')                                          as landing_page_type
    , cast(case when l.page_type = 'PRODUCT' then coalesce(lp.bigcommerce_product_key, {{ unknown_member_key() }})
                else {{ unknown_member_key() }} end as bigint)                  as landing_bigcommerce_product_key
    , s.device_category
    , s.device_operating_system
    , s.device_browser
    , s.geo_country
    , s.geo_region
    , s.is_engaged_session_flag
    , t.engagement_time_seconds
    , cast(t.event_count as int)                                                as event_count
    , cast(t.page_view_count as int)                                            as page_view_count
    -- NULL, not false, where the property sends no such event
    {%- for column_name, event_type in stage_flags %}
    , case when p.is_ecommerce_instrumented_flag then t.{{ column_name }} end   as {{ column_name }}
    {%- endfor %}
    , case when p.is_search_instrumented_flag then t.search_count > 0 end       as has_search_flag
    , cast(case when p.is_search_instrumented_flag then t.search_count end as int) as search_count
    , cast(case when p.is_ecommerce_instrumented_flag then t.product_view_count end as int) as product_view_count
    , cast(case when p.is_ecommerce_instrumented_flag then t.products_viewed_count end as int) as products_viewed_count
    , cast(case when p.is_ecommerce_instrumented_flag then t.add_to_cart_count end as int) as add_to_cart_count
    , cast(t.catalog_page_view_count as int)                                    as catalog_page_view_count
    {%- for column_name, page_type in page_counts %}
    , cast(t.{{ column_name }} as int)                                          as {{ column_name }}
    {%- endfor %}
    , {{ audit_columns() }}
from session_total t
inner join {{ ref('silver_stage_ga4_session') }} s
    on s.digital_session_key = t.digital_session_key
left join {{ ref('dim_digital_property') }} p
    on p.property_code = s.property_code
left join session_event l
    on l.digital_event_key = s.landing_event_key
left join {{ ref('silver_stage_digital_page') }} lp
    on lp.property_code = s.property_code
    and lp.page_host = l.page_host
    and lp.page_path = l.page_path

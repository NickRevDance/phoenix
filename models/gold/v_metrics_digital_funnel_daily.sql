{{ config(materialized = 'view') }}

-- V_METRICS_DIGITAL_FUNNEL_DAILY (EDW-114). GA4 storefront sessions by session date, property, traffic source, device
-- and landing page type, from each property's reporting start. Order measures are GA4's last click over the orders GA4
-- saw: show them beside v_metrics_sales_daily, never added to it. Stage and order columns are NULL, not zero, on a
-- property that sends no ecommerce events.
{%- set stages = ['product_list_view', 'product_view', 'add_to_cart', 'view_cart', 'begin_checkout', 'purchase'] %}
{%- set page_types = ['product', 'category', 'cart', 'checkout', 'order_confirmation'] %}
{%- set value_columns = ['ga4_linked_net_merchandise_usd', 'ga4_linked_invoiced_net_sales_usd', 'ga4_linked_return_value_usd', 'ga4_reported_revenue_usd'] %}

with

property_freshness as (

    select
          e.digital_property_key
        , max(e.event_date)                                                     as data_through_date
    from {{ ref('fact_digital_event') }} e
    where e.source_system = 'GA4'
    group by e.digital_property_key

),

property as (

    select
          p.*
        , f.data_through_date
    from {{ ref('dim_digital_property') }} p
    left join property_freshness f
        on f.digital_property_key = p.digital_property_key

),

daily as (

    select
          s.session_date
        , s.session_date_key
        , s.digital_property_key
        , s.traffic_source_key
        , s.marketing_channel_key
        , s.campaign_key
        , coalesce(s.device_category, '(not set)')                              as device_category
        , s.landing_page_type
        , count(*)                                                              as sessions
        , count_if(s.is_engaged_session_flag)                                   as engaged_sessions
        , count_if(s.is_new_visitor_flag)                                       as new_visitor_sessions
        , sum(s.engagement_time_seconds)                                        as engagement_time_seconds
        , sum(s.page_view_count)                                                as page_views
        {%- for stage in stages %}
        , count_if(s.has_{{ stage }}_flag)                                      as sessions_with_{{ stage }}
        {%- endfor %}
        , count_if(s.has_search_flag)                                           as sessions_with_search
        , sum(s.product_view_count)                                             as product_views
        , sum(s.add_to_cart_count)                                              as add_to_carts
        {%- for page_type in page_types %}
        , sum(s.{{ page_type }}_page_view_count)                                as {{ page_type }}_page_views
        {%- endfor %}
        , count_if(s.account_application_page_view_count > 0)                   as sessions_with_account_application_page
        , count_if(s.account_application_confirmation_page_view_count > 0)      as sessions_with_account_application_confirmation_page
        , sum(s.linked_order_count)                                             as linked_orders
        , sum(s.linked_sale_order_count)                                        as linked_sale_orders
        {%- for c in value_columns %}
        , sum(s.{{ c }})                                                        as {{ c }}
        {%- endfor %}
    from {{ ref('fact_digital_session') }} s
    inner join property p
        on p.digital_property_key = s.digital_property_key
    where s.session_scope = 'STOREFRONT'
      and s.session_date >= p.reporting_start_date
    group by all

)

select
      d.session_date
    , d.session_date_key
    , d.digital_property_key
    , d.traffic_source_key
    , d.device_category
    , d.landing_page_type
    , 'GA4_SESSION_LAST_CLICK'                                                  as attribution_model

    -- Property
    , p.property_code                                                           as platform_account
    , p.property_name
    , p.business_line
    , p.store_code
    , p.sales_channel_key
    , p.is_ecommerce_instrumented_flag
    , p.is_search_instrumented_flag

    -- Traffic source, channel and campaign
    , t.source
    , t.medium
    , t.campaign_value
    , t.ga4_default_channel_group
    , t.tagging_status
    , d.marketing_channel_key
    , ch.marketing_channel_code
    , ch.marketing_channel_name
    , d.campaign_key
    , c.campaign_id
    , c.campaign_name

    -- Date
    , dd.fiscal_year
    , dd.fiscal_quarter
    , dd.fiscal_month
    , dd.fiscal_year_week
    , dd.fiscal_year_month_int

    -- Sessions
    , d.sessions
    , d.engaged_sessions
    , d.new_visitor_sessions
    , d.engagement_time_seconds
    , d.page_views

    -- Sessions reaching each stage
    {%- for stage in stages %}
    , case when p.is_ecommerce_instrumented_flag then d.sessions_with_{{ stage }} end as sessions_with_{{ stage }}
    {%- endfor %}
    , case when p.is_search_instrumented_flag then d.sessions_with_search end   as sessions_with_search
    , d.product_views
    , d.add_to_carts

    -- Page views, on every property
    {%- for page_type in page_types %}
    , d.{{ page_type }}_page_views
    {%- endfor %}
    , d.sessions_with_account_application_page
    , d.sessions_with_account_application_confirmation_page

    -- Orders the sessions own. Net merchandise is storefront demand; the invoiced pair is the D365 outcome
    , d.linked_orders
    , d.linked_sale_orders
    {%- for m in value_columns %}
    , {{ amount('d.' ~ m) }}                                                    as {{ m }}
    {%- endfor %}

    , p.data_through_date
from daily d
inner join property p
    on p.digital_property_key = d.digital_property_key
left join {{ ref('dim_digital_traffic_source') }} t
    on t.traffic_source_key = d.traffic_source_key
left join {{ ref('dim_marketing_channel') }} ch
    on ch.marketing_channel_key = d.marketing_channel_key
left join {{ ref('v_dim_campaign_current') }} c
    on c.campaign_key = d.campaign_key
left join {{ ref('dim_date') }} dd
    on dd.date_key = d.session_date_key

{{ config(
    materialized = 'table',
    liquid_clustered_by = ['session_date']
) }}

-- One row per GA4 session per property, rebuilt at each run so channel, campaign and order outcomes restate over all
-- history. Order values also sit on fact_digital_order: a measure sums one or the other, never both.

with

session_order as (

    select
          o.digital_session_key
        , count_if(o.order_match_status = 'MATCHED')                            as linked_order_count
        , count_if(o.is_sale_order_flag and o.is_web_checkout_flag)             as linked_sale_order_count
        , min_by(o.customer_key, struct(o.purchase_datetime_utc, o.digital_order_key))
              filter (where o.order_match_status = 'MATCHED')                   as customer_key
        , min_by(o.bigcommerce_customer_key, struct(o.purchase_datetime_utc, o.digital_order_key))
              filter (where o.order_match_status = 'MATCHED')                   as bigcommerce_customer_key
        , sum(case when o.is_sale_order_flag and o.is_web_checkout_flag then o.net_merchandise_amount_usd end) as net_merchandise_usd
        , sum(case when o.is_sale_order_flag and o.is_web_checkout_flag then o.invoiced_net_sales_usd end) as invoiced_net_sales_usd
        , sum(case when o.is_sale_order_flag and o.is_web_checkout_flag then o.linked_return_value_usd end) as linked_return_value_usd
        , sum(o.ga4_reported_revenue_usd)                                       as ga4_reported_revenue_usd
    from {{ ref('fact_digital_order') }} o
    where o.digital_session_key <> {{ unknown_member_key() }}
    group by o.digital_session_key

)

select
      b.* except (b.is_ecommerce_instrumented_flag, b.etl_insert_datetime, b.etl_update_datetime)
    , coalesce(ts.marketing_channel_key, {{ unknown_member_key() }})            as marketing_channel_key
    , coalesce(ts.campaign_key, {{ unknown_member_key() }})                     as campaign_key
    , coalesce(ts.marketing_message_key, {{ unknown_member_key() }})            as marketing_message_key
    -- NULL on a property that sends no purchase event
    , cast(case when b.is_ecommerce_instrumented_flag then coalesce(o.linked_order_count, 0) end as int) as linked_order_count
    , cast(case when b.is_ecommerce_instrumented_flag then coalesce(o.linked_sale_order_count, 0) end as int) as linked_sale_order_count
    , coalesce(o.customer_key, {{ unknown_member_key() }})                      as customer_key
    , coalesce(o.bigcommerce_customer_key, {{ unknown_member_key() }})          as bigcommerce_customer_key
    , {{ amount('case when b.is_ecommerce_instrumented_flag then coalesce(o.net_merchandise_usd, 0) end') }} as ga4_linked_net_merchandise_usd
    , {{ amount('case when b.is_ecommerce_instrumented_flag then coalesce(o.invoiced_net_sales_usd, 0) end') }} as ga4_linked_invoiced_net_sales_usd
    , {{ amount('case when b.is_ecommerce_instrumented_flag then coalesce(o.linked_return_value_usd, 0) end') }} as ga4_linked_return_value_usd
    , {{ amount('case when b.is_ecommerce_instrumented_flag then coalesce(o.ga4_reported_revenue_usd, 0) end') }} as ga4_reported_revenue_usd
    , 'fact_digital_event, fact_digital_order'                                  as record_source_table
    , {{ audit_columns() }}
from {{ ref('fact_digital_session_base') }} b
left join {{ ref('dim_digital_traffic_source') }} ts
    on ts.traffic_source_key = b.traffic_source_key
left join session_order o
    on o.digital_session_key = b.digital_session_key

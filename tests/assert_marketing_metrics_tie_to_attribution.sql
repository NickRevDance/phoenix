{{ config(severity = 'warn') }}

-- EDW-113: the three certified attribution views add up to the headline on fact_marketing_attribution, and the
-- scorecard's walk from Klaviyo's claim to the headline closes.

with attribution as (

    select
          count_if(a.is_headline_claim)                                         as headline_orders
        , sum(case when a.is_headline_claim then coalesce(a.invoiced_net_sales_usd, 0) end) as invoiced
        , sum(case when a.is_headline_claim then coalesce(a.linked_return_value_usd, 0) end) as returned
        , count_if(a.claimant_platform = 'KLAVIYO' and a.is_platform_deduplicated_claim) as klaviyo_claims
        , count_if(a.claimant_platform = 'KLAVIYO' and a.is_platform_deduplicated_claim and a.confidence_tier = 'EXCLUDED') as excluded_claims
    from {{ ref('fact_marketing_attribution') }} a

),

scorecard as (

    select
          sum(s.headline_orders)                                                as headline_orders
        , sum(s.invoiced_net_sales_usd)                                         as invoiced
        , sum(s.linked_return_value_usd)                                        as returned
        , sum(s.klaviyo_claimed_orders)                                         as klaviyo_claims
        , sum(s.excluded_orders_no_order_id + s.excluded_orders_order_not_found + s.excluded_orders_no_message + s.excluded_orders_interaction_after_order
            + s.excluded_orders_reporting_excluded_message + s.excluded_orders_admin_message
            + s.excluded_orders_transactional_message + s.excluded_orders_machine_open_only
            + s.excluded_orders_bot_click_only)                                 as excluded_claims
    from {{ ref('v_metrics_campaign_scorecard') }} s

),

message as (

    select
          sum(m.headline_orders)                                                as headline_orders
        , sum(m.invoiced_net_sales_usd)                                         as invoiced
        , sum(m.linked_return_value_usd)                                        as returned
    from {{ ref('v_metrics_message_attribution') }} m

),

product as (

    select
          sum(p.invoiced_net_sales_usd)                                         as invoiced
        , sum(p.linked_return_value_usd)                                        as returned
    from {{ ref('v_metrics_attributed_sales_by_product') }} p

)

select 'v_metrics_campaign_scorecard' as view_name
from attribution a cross join scorecard s
where a.headline_orders <> s.headline_orders
   or a.klaviyo_claims <> s.klaviyo_claims
   or a.excluded_claims <> s.excluded_claims
   or abs(a.invoiced - s.invoiced) > 1
   or abs(a.returned - s.returned) > 1

union all

select 'v_metrics_message_attribution'
from attribution a cross join message m
where a.headline_orders <> m.headline_orders
   or abs(a.invoiced - m.invoiced) > 1
   or abs(a.returned - m.returned) > 1

union all

select 'v_metrics_attributed_sales_by_product'
from attribution a cross join product p
where abs(a.invoiced - p.invoiced) > 1
   or abs(a.returned - p.returned) > 1
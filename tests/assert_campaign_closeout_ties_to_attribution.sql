{{ config(severity = 'warn') }}

-- EDW-223 (D55): the closeout view's headline orders, invoiced sales, linked returns and Klaviyo claims equal the
-- attribution fact over each campaign's window (start date to attribution close date, on the order date). The four
-- measures are defined as v_metrics_campaign_scorecard defines them.

with closeout as (

    select
          c.campaign_key
        , c.start_date
        , c.attribution_close_date
        , c.headline_orders
        , c.invoiced_net_sales_usd
        , c.linked_return_value_usd
        , c.klaviyo_claimed_orders
    from {{ ref('v_metrics_campaign_closeout') }} c

),

fact as (

    select
          c.campaign_key
        , count_if(a.is_headline_claim)                                         as headline_orders
        , sum(case when a.is_headline_claim then coalesce(a.invoiced_net_sales_usd, 0) end) as invoiced_net_sales_usd
        , sum(case when a.is_headline_claim then coalesce(a.linked_return_value_usd, 0) end) as linked_return_value_usd
        , count_if(a.claimant_platform = 'KLAVIYO' and a.is_platform_deduplicated_claim) as klaviyo_claimed_orders
    from closeout c
    left join {{ ref('fact_marketing_attribution') }} a
        on a.campaign_key = c.campaign_key
        and a.order_date >= c.start_date
        and a.order_date <= c.attribution_close_date
    group by c.campaign_key

)

select
      c.campaign_key
    , c.headline_orders                                                         as closeout_headline_orders
    , f.headline_orders                                                         as fact_headline_orders
    , c.invoiced_net_sales_usd                                                  as closeout_invoiced_net_sales_usd
    , f.invoiced_net_sales_usd                                                  as fact_invoiced_net_sales_usd
    , c.linked_return_value_usd                                                 as closeout_linked_return_value_usd
    , f.linked_return_value_usd                                                 as fact_linked_return_value_usd
    , c.klaviyo_claimed_orders                                                  as closeout_klaviyo_claimed_orders
    , f.klaviyo_claimed_orders                                                  as fact_klaviyo_claimed_orders
from closeout c
inner join fact f
    on f.campaign_key = c.campaign_key
where coalesce(c.headline_orders, 0) <> coalesce(f.headline_orders, 0)
   or coalesce(c.klaviyo_claimed_orders, 0) <> coalesce(f.klaviyo_claimed_orders, 0)
   or abs(coalesce(c.invoiced_net_sales_usd, 0) - coalesce(f.invoiced_net_sales_usd, 0)) > 1
   or abs(coalesce(c.linked_return_value_usd, 0) - coalesce(f.linked_return_value_usd, 0)) > 1
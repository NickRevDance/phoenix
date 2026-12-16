{{ config(materialized = 'view') }}

-- V_METRICS_MESSAGE_ATTRIBUTION (EDW-113). The headline by message and by flow: message x platform account x attribution
-- model x confidence tier x exclusion reason x order date. Promo code claims carry no message, so they sit on -1 and
-- split by campaign. Marketing-attributable revenue is invoiced_net_sales_usd + linked_return_value_usd; never add it to
-- total invoiced sales.

with

-- one claim per order inside the claimant; every headline claim is one of these
claim as (

    select
          a.marketing_message_key
        , a.campaign_key
        , a.marketing_channel_key
        , a.platform_account
        , a.attribution_model
        , a.confidence_tier
        , a.exclusion_reason
        , a.order_date_key
        , a.order_date
        , a.is_headline_claim
        , a.claimant_platform = 'KLAVIYO'                                       as is_klaviyo_claim
        , a.invoiced_net_sales_usd
        , a.linked_return_value_usd
        , a.claimed_value_usd
        , a.claimed_value
    from {{ ref('fact_marketing_attribution') }} a
    where a.is_platform_deduplicated_claim

),

daily as (

    select
          c.marketing_message_key
        , c.campaign_key
        , c.marketing_channel_key
        , c.platform_account
        , c.attribution_model
        , c.confidence_tier
        , c.exclusion_reason
        , c.order_date_key
        , c.order_date
        , count(*)                                                              as claims
        , count_if(c.is_headline_claim)                                         as headline_orders
        , sum(case when c.is_headline_claim then c.invoiced_net_sales_usd end)  as invoiced_net_sales_usd
        , sum(case when c.is_headline_claim then c.linked_return_value_usd end) as linked_return_value_usd
        , sum(case when c.is_klaviyo_claim then c.claimed_value_usd end)        as klaviyo_claimed_value_usd
        , sum(case when c.is_klaviyo_claim then c.claimed_value end)            as klaviyo_claimed_value_as_reported
    from claim c
    group by c.marketing_message_key, c.campaign_key, c.marketing_channel_key, c.platform_account, c.attribution_model
           , c.confidence_tier, c.exclusion_reason, c.order_date_key, c.order_date

),

built as (

    select max(a.etl_update_datetime)                                           as built_at
    from {{ ref('fact_marketing_attribution') }} a

),

freshness as (

    select max(e.source_synced_datetime)                                        as data_through_datetime
    from {{ ref('fact_marketing_event') }} e
    cross join built b
    where e.source_synced_datetime <= b.built_at

)

select
      d.marketing_message_key
    , d.platform_account
    , d.attribution_model
    , d.confidence_tier
    , d.exclusion_reason
    , d.order_date_key
    , d.order_date
    , m.message_name
    , m.message_type
    , m.message_purpose
    , d.marketing_channel_key
    , ch.marketing_channel_code
    , ch.marketing_channel_name
    , m.marketing_flow_key
    , fl.flow_name
    , d.campaign_key
    , c.campaign_id
    , c.campaign_name
    , m.is_source_deleted_flag
    , m.is_late_arriving_flag
    , d.claims
    , d.headline_orders
    , {{ amount('coalesce(d.invoiced_net_sales_usd, 0)') }}                     as invoiced_net_sales_usd
    , {{ amount('coalesce(d.linked_return_value_usd, 0)') }}                    as linked_return_value_usd
    , {{ amount('coalesce(d.klaviyo_claimed_value_usd, 0)') }}                  as klaviyo_claimed_value_usd
    , {{ amount('coalesce(d.klaviyo_claimed_value_as_reported, 0)') }}          as klaviyo_claimed_value_as_reported
    , f.data_through_datetime
from daily d
cross join freshness f
left join {{ ref('dim_marketing_message') }} m
    on m.marketing_message_key = d.marketing_message_key
left join {{ ref('v_dim_marketing_flow_current') }} fl
    on fl.marketing_flow_key = m.marketing_flow_key
    and m.message_type = 'FLOW_MESSAGE'
left join {{ ref('v_dim_campaign_current') }} c
    on c.campaign_key = d.campaign_key
left join {{ ref('dim_marketing_channel') }} ch
    on ch.marketing_channel_key = d.marketing_channel_key

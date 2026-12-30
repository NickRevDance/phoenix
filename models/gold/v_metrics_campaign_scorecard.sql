{{ config(materialized = 'view') }}

-- V_METRICS_CAMPAIGN_SCORECARD (EDW-113). Campaign x platform account x marketing channel x date. Engagement is dated
-- by event date, attribution by order date. Marketing-attributable revenue is invoiced_net_sales_usd +
-- linked_return_value_usd, the same basis as v_metrics_sales_daily: show it beside invoiced sales, never add the two.
-- A share of sales is approximate, because invoiced sales is dated by invoice.
-- HIGH is a coupon code match (PROMO_CODE_MATCHED); MEDIUM and LOW are Klaviyo claims (PLATFORM_CLAIMED).
-- fiscal_year is the row's date; campaign_fiscal_year is the campaign's.
{%- set tiers = ['HIGH', 'MEDIUM', 'LOW'] %}
{%- set reasons = ['NO_ORDER_ID', 'ORDER_NOT_FOUND', 'NO_MESSAGE', 'INTERACTION_AFTER_ORDER', 'REPORTING_EXCLUDED_MESSAGE', 'ADMIN_MESSAGE', 'TRANSACTIONAL_MESSAGE', 'MACHINE_OPEN_ONLY', 'BOT_CLICK_ONLY'] %}
{%- set engagement_columns = [
      'message_count', 'recipients', 'delivered', 'bounces', 'opens', 'human_opens', 'clicks', 'human_clicks', 'unsubscribes', 'spam_complaints'
    , 'new_recipients_campaign', 'new_openers_campaign', 'new_human_openers_campaign', 'new_clickers_campaign', 'new_human_clickers_campaign'
    , 'new_recipients_channel', 'new_openers_channel', 'new_human_openers_channel', 'new_clickers_channel', 'new_human_clickers_channel'
    , 'admin_transactional_recipients', 'admin_transactional_delivered', 'registrations', 'new_registrants_campaign', 'vendor_registrations'
] %}

with

engagement as (

    select e.*
    from {{ ref('fact_campaign_channel_daily') }} e

),

claim as (

    select
          a.*
        , a.claimant_platform = 'KLAVIYO' and a.is_platform_deduplicated_claim  as is_klaviyo_claim
        , a.claimant_platform = 'KLAVIYO' and not a.is_platform_deduplicated_claim as is_klaviyo_duplicate
        , a.is_headline_claim and a.is_within_current_window_flag               as is_headline_current_window
    from {{ ref('fact_marketing_attribution') }} a

),

attribution as (

    select
          c.campaign_key
        , c.platform_account
        , c.marketing_channel_key
        , c.order_date
        , c.order_date_key
        , count_if(c.is_headline_claim)                                         as headline_orders
        {%- for t in tiers %}
        , count_if(c.is_headline_claim and c.confidence_tier = '{{ t }}')       as headline_orders_{{ t | lower }}
        {%- endfor %}
        {%- for m in ['invoiced_net_sales_usd', 'linked_return_value_usd'] %}
        , sum(case when c.is_headline_claim then c.{{ m }} end)                 as {{ m }}
        {%- for t in tiers %}
        , sum(case when c.is_headline_claim and c.confidence_tier = '{{ t }}' then c.{{ m }} end) as {{ m }}_{{ t | lower }}
        {%- endfor %}
        {%- endfor %}
        , count_if(c.is_headline_claim and c.invoice_status = 'NOT_INVOICED')   as headline_orders_not_invoiced
        , count_if(c.is_headline_claim and c.invoice_status = 'PART_INVOICED')  as headline_orders_part_invoiced
        , sum(case when c.is_headline_claim then c.ordered_net_sales_usd end)   as ordered_net_sales_usd
        , sum(case when c.is_headline_claim then c.open_order_value_usd end)    as open_order_value_usd
        , count_if(c.is_headline_current_window)                                as headline_orders_current_window
        , sum(case when c.is_headline_current_window then c.invoiced_net_sales_usd end) as invoiced_net_sales_usd_current_window
        , sum(case when c.is_headline_current_window then c.linked_return_value_usd end) as linked_return_value_usd_current_window
        , count_if(c.is_klaviyo_claim)                                          as klaviyo_claimed_orders
        , sum(case when c.is_klaviyo_claim then c.claimed_value_usd end)        as klaviyo_claimed_value_usd
        , sum(case when c.is_klaviyo_claim then c.claimed_value end)            as klaviyo_claimed_value_as_reported
        {%- for r in reasons %}
        , count_if(c.is_klaviyo_claim and c.exclusion_reason = '{{ r }}')       as excluded_orders_{{ r | lower }}
        {%- endfor %}
        {%- for r in reasons %}
        , sum(case when c.is_klaviyo_claim and c.exclusion_reason = '{{ r }}' then c.claimed_value_usd end) as excluded_claimed_value_usd_{{ r | lower }}
        {%- endfor %}
        , sum(case when c.is_klaviyo_claim and c.exclusion_reason = 'NO_ORDER_ID' then c.claimed_value end) as excluded_claimed_value_as_reported_no_order_id
        , sum(case when c.is_klaviyo_claim and c.exclusion_reason = 'ORDER_NOT_FOUND' then c.claimed_value end) as excluded_claimed_value_as_reported_order_not_found
        , count_if(c.is_klaviyo_duplicate)                                      as duplicate_claims
        , sum(case when c.is_klaviyo_duplicate then c.claimed_value end)        as duplicate_claimed_value
    from claim c
    group by c.campaign_key, c.platform_account, c.marketing_channel_key, c.order_date, c.order_date_key

),

-- start of the Klaviyo settings in force today, per account
current_setting as (

    select
          s.platform_account
        , max(s.effective_from_date)                                            as current_from_date
    from {{ ref('ref_attribution_setting') }} s
    where s.platform = 'KLAVIYO'
      and s.setting_name = 'ATTRIBUTION_WINDOW_DAYS'
      and s.is_open_row = 1
    group by s.platform_account

),

-- the latest event sync both tables had when they were built; the event fact also refreshes between builds
built as (

    select least(
          (select max(e.etl_update_datetime) from engagement e)
        , (select max(a.etl_update_datetime) from {{ ref('fact_marketing_attribution') }} a)
    ) as built_at

),

freshness as (

    select max(e.source_synced_datetime)                                        as data_through_datetime
    from {{ ref('fact_marketing_event') }} e
    cross join built b
    where e.source_synced_datetime <= b.built_at

),

joined as (

    select
          coalesce(e.campaign_key, a.campaign_key)                              as campaign_key
        , coalesce(e.platform_account, a.platform_account)                      as platform_account
        , coalesce(e.marketing_channel_key, a.marketing_channel_key)            as marketing_channel_key
        , coalesce(e.event_date, a.order_date)                                  as activity_date
        , coalesce(e.event_date_key, a.order_date_key)                          as activity_date_key
        {%- for m in engagement_columns %}
        , coalesce(e.{{ m }}, 0)                                                as {{ m }}
        {%- endfor %}
        , a.* except (campaign_key, platform_account, marketing_channel_key, order_date, order_date_key)
    from engagement e
    full outer join attribution a
        on a.campaign_key = e.campaign_key
        and a.platform_account = e.platform_account
        and a.marketing_channel_key = e.marketing_channel_key
        and a.order_date_key = e.event_date_key

)

select
      j.campaign_key
    , j.platform_account
    , j.marketing_channel_key
    , j.activity_date_key
    , j.activity_date

    -- Campaign
    , c.campaign_id
    , c.campaign_name
    , c.campaign_type
    , c.initiative_code
    , c.fiscal_year                                                             as campaign_fiscal_year
    , c.business_line                                                           as campaign_business_line
    , c.is_always_on

    -- Account and channel
    , case when j.platform_account = '2D4' then 'DTC' else 'B2B' end            as business_line
    , ch.marketing_channel_code
    , ch.marketing_channel_name

    -- Date
    , d.fiscal_year
    , d.fiscal_quarter
    , d.fiscal_month
    , d.fiscal_year_week
    , d.fiscal_year_month_int

    -- Engagement, dated by event date
    {%- for m in engagement_columns %}
    , j.{{ m }}
    {%- endfor %}

    -- Headline, dated by order date
    , coalesce(j.headline_orders, 0)                                            as headline_orders
    {%- for t in tiers %}
    , coalesce(j.headline_orders_{{ t | lower }}, 0)                            as headline_orders_{{ t | lower }}
    {%- endfor %}
    {%- for m in ['invoiced_net_sales_usd', 'linked_return_value_usd'] %}
    , {{ amount('coalesce(j.' ~ m ~ ', 0)') }}                                  as {{ m }}
    {%- for t in tiers %}
    , {{ amount('coalesce(j.' ~ m ~ '_' ~ (t | lower) ~ ', 0)') }}              as {{ m }}_{{ t | lower }}
    {%- endfor %}
    {%- endfor %}

    -- Headline orders still shipping
    , coalesce(j.headline_orders_not_invoiced, 0)                               as headline_orders_not_invoiced
    , coalesce(j.headline_orders_part_invoiced, 0)                              as headline_orders_part_invoiced
    , {{ amount('coalesce(j.ordered_net_sales_usd, 0)') }}                      as ordered_net_sales_usd
    , {{ amount('coalesce(j.open_order_value_usd, 0)') }}                       as open_order_value_usd

    -- Like for like across a settings change
    , case when coalesce(j.activity_date >= cs.current_from_date, true) then 'CURRENT' else 'PRIOR' end as attribution_settings_period
    , coalesce(j.headline_orders_current_window, 0)                             as headline_orders_current_window
    , {{ amount('coalesce(j.invoiced_net_sales_usd_current_window, 0)') }}      as invoiced_net_sales_usd_current_window
    , {{ amount('coalesce(j.linked_return_value_usd_current_window, 0)') }}     as linked_return_value_usd_current_window

    -- Klaviyo's own claim, and the walk from it to the headline
    , coalesce(j.klaviyo_claimed_orders, 0)                                     as klaviyo_claimed_orders
    , {{ amount('coalesce(j.klaviyo_claimed_value_usd, 0)') }}                  as klaviyo_claimed_value_usd
    , {{ amount('coalesce(j.klaviyo_claimed_value_as_reported, 0)') }}          as klaviyo_claimed_value_as_reported
    {%- for r in reasons %}
    , coalesce(j.excluded_orders_{{ r | lower }}, 0)                            as excluded_orders_{{ r | lower }}
    {%- endfor %}
    {%- for r in reasons %}
    , {{ amount('coalesce(j.excluded_claimed_value_usd_' ~ (r | lower) ~ ', 0)') }} as excluded_claimed_value_usd_{{ r | lower }}
    {%- endfor %}
    , {{ amount('coalesce(j.excluded_claimed_value_as_reported_no_order_id, 0)') }} as excluded_claimed_value_as_reported_no_order_id
    , {{ amount('coalesce(j.excluded_claimed_value_as_reported_order_not_found, 0)') }} as excluded_claimed_value_as_reported_order_not_found
    , coalesce(j.duplicate_claims, 0)                                           as duplicate_claims
    , {{ amount('coalesce(j.duplicate_claimed_value, 0)') }}                    as duplicate_claimed_value

    , f.data_through_datetime
from joined j
cross join freshness f
left join {{ ref('v_dim_campaign_current') }} c
    on c.campaign_key = j.campaign_key
left join {{ ref('dim_marketing_channel') }} ch
    on ch.marketing_channel_key = j.marketing_channel_key
left join {{ ref('dim_date') }} d
    on d.date_key = j.activity_date_key
left join current_setting cs
    on cs.platform_account = j.platform_account
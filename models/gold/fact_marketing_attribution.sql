{{ config(materialized = 'table') }}

-- One row per claim (EDW-113): a Klaviyo conversion credited to an interaction, or a D365 order matched to a
-- campaign by coupon code. Rebuilt nightly. A claim is not revenue: value columns repeat on every claim of an order,
-- so a measure filters is_headline_claim (the headline) or is_platform_deduplicated_claim (Klaviyo's own claim).
-- The tier comes from the best human interaction on the credited message inside the window, at or before the
-- conversion; the credited interaction is kept beside it.

with

window_setting as (

    select
          s.platform_account
        , s.marketing_channel_code
        , s.interaction_type
        , cast(s.setting_value as int)                                          as window_days
        , s.effective_from_date
        , s.effective_to_date
        , s.is_open_row
    from {{ ref('ref_attribution_setting') }} s
    where s.platform = 'KLAVIYO'
      and s.setting_name = 'ATTRIBUTION_WINDOW_DAYS'

),

-- start of the settings in force today, for claims whose interaction has no window row
current_setting as (

    select
          w.platform_account
        , max(w.effective_from_date)                                            as current_from_date
    from window_setting w
    where w.is_open_row = 1
    group by w.platform_account

),

message as (

    select
          m.marketing_message_key
        , m.campaign_key
        , m.message_purpose
        , m.exclude_from_reporting
        , upper(m.send_channel)                                                 as marketing_channel_code
    from {{ ref('dim_marketing_message') }} m

),

channel as (

    select
          ch.marketing_channel_key
        , ch.marketing_channel_code
    from {{ ref('dim_marketing_channel') }} ch

),

-- Klaviyo claims --------------------------------------------------------------------------------------------------

conversion as (

    select
          e.event_id
        , e.platform_account
        , e.profile_id
        , e.marketing_profile_key
        , e.marketing_message_key
        , e.attributed_event_id
        , nullif(trim(e.d365_sales_order_id), '')                               as d365_sales_order_id
        , e.event_date
        , e.event_date_key
        , e.event_datetime_utc
        , e.conversion_value
    from {{ ref('fact_marketing_event') }} e
    where e.is_conversion_event
      and e.is_attributed_event

),

interaction as (

    select
          e.event_id
        , e.profile_id
        , e.marketing_message_key
        , e.marketing_message_variant_key
        , e.event_date
        , e.event_datetime_utc
        , upper(e.message_channel)                                              as marketing_channel_code
        , case e.message_event_type when 'clicked' then 'CLICK' when 'opened' then 'OPEN' end as interaction_type
        , case
            when e.message_event_type = 'clicked' and not e.is_bot_click and not e.is_machine_open then 'HUMAN_CLICK'
            when e.message_event_type = 'clicked' then 'BOT_CLICK'
            when e.message_event_type = 'opened' and not e.is_machine_open then 'HUMAN_OPEN'
            when e.message_event_type = 'opened' then 'MACHINE_OPEN'
            else 'NONE'
          end                                                                   as interaction_class
    from {{ ref('fact_marketing_event') }} e

),

evidence as (

    select
          c.event_id
        , max(case when i.interaction_class = 'HUMAN_CLICK' then 1 else 0 end)  as has_human_click
        , max(case when i.interaction_class = 'HUMAN_OPEN' then 1 else 0 end)   as has_human_open
    from conversion c
    inner join interaction i
        on i.profile_id = c.profile_id
        and i.marketing_message_key = c.marketing_message_key
        and i.event_datetime_utc <= c.event_datetime_utc
    inner join window_setting w
        on w.platform_account = c.platform_account
        and w.marketing_channel_code = i.marketing_channel_code
        and w.interaction_type = i.interaction_type
        and c.event_date >= w.effective_from_date
        and c.event_date < w.effective_to_date
    where c.marketing_message_key <> {{ unknown_member_key() }}
      and i.interaction_class in ('HUMAN_CLICK', 'HUMAN_OPEN')
      and unix_micros(c.event_datetime_utc) - unix_micros(i.event_datetime_utc) <= w.window_days * 86400000000
    group by c.event_id

),

klaviyo_claim as (

    select
          c.event_id                                                            as source_claim_id
        , 'PLATFORM_CLAIMED'                                                    as attribution_model
        , 'KLAVIYO'                                                             as claimant_platform
        , c.platform_account
        , 'Klaviyo'                                                             as source_system
        , c.d365_sales_order_id
        , c.event_date                                                          as conversion_event_date
        , c.event_date_key                                                      as conversion_event_date_key
        , c.event_datetime_utc                                                  as conversion_event_datetime_utc
        , c.marketing_message_key
        , coalesce(ci.marketing_message_variant_key, {{ unknown_member_key() }}) as marketing_message_variant_key
        , coalesce(m.campaign_key, {{ unknown_member_key() }})                  as campaign_key
        , coalesce(ch.marketing_channel_key, {{ unknown_member_key() }})        as marketing_channel_key
        , c.marketing_profile_key
        , cast({{ default_member_key() }} as bigint)                            as promotion_key
        , coalesce(ci.interaction_class, 'NONE')                                as credited_interaction_type
        , case
            when ev.has_human_click = 1 then 'HUMAN_CLICK'
            when ev.has_human_open = 1 then 'HUMAN_OPEN'
            else 'NONE'
          end                                                                   as evidence_interaction_type
        , c.attributed_event_id                                                 as credited_interaction_event_id
        , ci.event_datetime_utc                                                 as credited_interaction_datetime_utc
        , ci.event_date                                                         as credited_interaction_date
        , (unix_micros(c.event_datetime_utc) - unix_micros(ci.event_datetime_utc)) / 86400000000 as gap_days
        , w.window_days                                                         as attribution_window_days
        , w.effective_from_date                                                 as setting_effective_from_date
        , case
            when coalesce(w.is_open_row = 1, c.event_date >= cs.current_from_date, true) then 'CURRENT'
            else 'PRIOR'
          end                                                                   as attribution_settings_period
        , ow.window_days                                                        as current_window_days
        , m.message_purpose
        , coalesce(m.exclude_from_reporting, false)                             as exclude_from_reporting
        , c.conversion_value                                                    as claimed_value
    from conversion c
    left join interaction ci
        on ci.event_id = c.attributed_event_id
    left join evidence ev
        on ev.event_id = c.event_id
    left join message m
        on m.marketing_message_key = c.marketing_message_key
    left join channel ch
        on c.marketing_message_key <> {{ unknown_member_key() }}
        and ch.marketing_channel_code = coalesce(m.marketing_channel_code, ci.marketing_channel_code)
    left join window_setting w
        on w.platform_account = c.platform_account
        and w.marketing_channel_code = ci.marketing_channel_code
        and w.interaction_type = ci.interaction_type
        and c.event_date >= w.effective_from_date
        and c.event_date < w.effective_to_date
    left join window_setting ow
        on ow.platform_account = c.platform_account
        and ow.marketing_channel_code = ci.marketing_channel_code
        and ow.interaction_type = ci.interaction_type
        and ow.is_open_row = 1
    left join current_setting cs
        on cs.platform_account = c.platform_account

),

-- Promo code claims -----------------------------------------------------------------------------------------------

promotion_campaign as (

    select
          p.promotion_key
        , b.campaign_key
    from {{ ref('dim_promotion') }} p
    inner join {{ ref('bridge_campaign_platform') }} b
        on b.platform = 'BIGCOMMERCE'
        and b.platform_object_type = 'PROMOTION'
        and b.platform_account = p.source_storefront_code
        and b.platform_object_id = p.source_promotion_id
        and b.link_method = 'CODE_EXACT'
    where p.is_current_row = 1
      and p.source_system = 'BigCommerce'
      and b.campaign_key <> {{ unknown_member_key() }}

),

-- one claim per order and campaign
promo_order as (

    select
          i.order_id
        , pc.campaign_key
        , min(d.promotion_key)                                                  as promotion_key
    from {{ ref('fact_discount_application') }} d
    inner join {{ ref('fact_sales_invoice') }} i
        on i.sales_invoice_key = d.sales_invoice_key
    inner join promotion_campaign pc
        on pc.promotion_key = d.promotion_key
    where nullif(trim(d.coupon_code), '') is not null
      and i.order_id is not null
      and not i.is_return_flag
    group by i.order_id, pc.campaign_key

),

promo_claim as (

    select
          concat(po.order_id, ':', cast(po.promotion_key as string))            as source_claim_id
        , 'PROMO_CODE_MATCHED'                                                  as attribution_model
        , 'PROMOTION'                                                           as claimant_platform
        , 'REVOLUTION'                                                          as platform_account
        , 'BigCommerce'                                                         as source_system
        , po.order_id                                                           as d365_sales_order_id
        , cast(null as date)                                                    as conversion_event_date
        , cast(null as int)                                                     as conversion_event_date_key
        , cast(null as timestamp)                                               as conversion_event_datetime_utc
        , cast({{ unknown_member_key() }} as bigint)                            as marketing_message_key
        , cast({{ unknown_member_key() }} as bigint)                            as marketing_message_variant_key
        , po.campaign_key
        , cast({{ unknown_member_key() }} as bigint)                            as marketing_channel_key
        , cast({{ unknown_member_key() }} as bigint)                            as marketing_profile_key
        , po.promotion_key
        , 'NONE'                                                                as credited_interaction_type
        , 'PROMO_CODE'                                                          as evidence_interaction_type
        , cast(null as string)                                                  as credited_interaction_event_id
        , cast(null as timestamp)                                               as credited_interaction_datetime_utc
        , cast(null as date)                                                    as credited_interaction_date
        , cast(null as double)                                                  as gap_days
        , cast(null as int)                                                     as attribution_window_days
        , cast(null as date)                                                    as setting_effective_from_date
        , 'CURRENT'                                                             as attribution_settings_period
        , cast(null as int)                                                     as current_window_days
        , cast(null as string)                                                  as message_purpose
        , false                                                                 as exclude_from_reporting
        , cast(null as decimal(38,6))                                           as claimed_value
    from promo_order po

),

claim as (

    select * from klaviyo_claim
    union all
    select * from promo_claim

),

-- The D365 order --------------------------------------------------------------------------------------------------

claimed_order as (

    select distinct c.d365_sales_order_id
    from claim c
    where c.d365_sales_order_id is not null

),

d365_order as (

    select
          o.order_id
        , min(o.order_date)                                                     as order_date
        , min_by(o.customer_key, o.order_line_number)                           as customer_key
        , min_by(o.sales_channel_key, o.order_line_number)                      as sales_channel_key
        , min_by(o.transaction_currency_code, o.order_line_number)              as order_currency_code
        , min_by(o.fx_rate_to_usd, o.order_line_number)                         as order_date_fx_rate
        , {{ amount('sum(o.net_line_amount_usd)') }}                            as ordered_net_sales_usd
        , {{ amount('sum(o.open_line_amount_usd)') }}                           as open_order_value_usd
        , sum(coalesce(o.open_qty, 0))                                          as open_qty
    from {{ ref('fact_orders_returns') }} o
    inner join claimed_order co
        on co.d365_sales_order_id = o.order_id
    where not o.is_return_flag
    group by o.order_id

),

invoiced as (

    select
          i.order_id
        , {{ amount('sum(i.net_sales_amount_usd)') }}                           as invoiced_net_sales_usd
        , min(i.invoice_date)                                                   as first_invoice_date
        , min_by(i.fx_rate_to_usd, i.invoice_date)                              as first_invoice_fx_rate
    from {{ ref('fact_sales_invoice') }} i
    where i.order_id is not null
    group by i.order_id

),

-- credit on the return orders that point back to the order
return_order as (

    select
          r.order_id                                                            as return_order_id
        , max(r.original_order_id)                                              as original_order_id
    from {{ ref('fact_orders_returns') }} r
    where r.is_return_flag
      and nullif(trim(r.original_order_id), '') is not null
    group by r.order_id

),

linked_return as (

    select
          r.original_order_id
        , {{ amount('sum(i.invoiced_net_sales_usd)') }}                         as linked_return_value_usd
    from return_order r
    inner join invoiced i
        on i.order_id = r.return_order_id
    group by r.original_order_id

),

sales_channel as (

    select
          sc.sales_channel_key
        , sc.business_channel
    from {{ ref('dim_sales_channel') }} sc

),

-- Tier, exclusion reason and order values -------------------------------------------------------------------------

resolved as (

    select
          c.*
        , o.order_id is not null                                                as is_order_matched
        , o.order_date                                                          as d365_order_date
        , o.customer_key
        , o.sales_channel_key
        , o.order_currency_code
        , o.ordered_net_sales_usd
        , o.open_order_value_usd
        , o.open_qty
        , o.order_date_fx_rate
        , i.first_invoice_fx_rate
        , i.first_invoice_date
        , i.invoiced_net_sales_usd
        , lr.linked_return_value_usd
        , coalesce(c.credited_interaction_date > o.order_date, false)           as is_interaction_after_order_flag
        , case when sc.business_channel = 'DTC' then 'DTC' else 'B2B' end       as order_business_line
    from claim c
    left join d365_order o
        on o.order_id = c.d365_sales_order_id
    left join invoiced i
        on i.order_id = o.order_id
    left join linked_return lr
        on lr.original_order_id = o.order_id
    left join sales_channel sc
        on sc.sales_channel_key = o.sales_channel_key

),

reasoned as (

    select
          r.*
        -- first that applies. ORDER_NOT_FOUND (D44 to D46): the order is not in gold marketing_order_not_found_days after
        -- the conversion event; it never landed, or D365 deleted it. If it lands later the rebuild puts the claim back.
        -- A credited interaction that is neither an open nor a click has no confirmed human interaction.
        , case
            when r.attribution_model = 'PROMO_CODE_MATCHED' then null
            when r.d365_sales_order_id is null then 'NO_ORDER_ID'
            when not r.is_order_matched
                and r.conversion_event_date < date_sub(cast(from_utc_timestamp(current_timestamp(), 'America/Chicago') as date), {{ var('marketing_order_not_found_days') }})
                then 'ORDER_NOT_FOUND'
            when r.marketing_message_key = {{ unknown_member_key() }} then 'NO_MESSAGE'
            when r.is_interaction_after_order_flag then 'INTERACTION_AFTER_ORDER'
            when r.exclude_from_reporting then 'REPORTING_EXCLUDED_MESSAGE'
            when r.message_purpose = 'ADMIN' then 'ADMIN_MESSAGE'
            when r.message_purpose = 'TRANSACTIONAL' then 'TRANSACTIONAL_MESSAGE'
            when r.evidence_interaction_type <> 'NONE' then null
            when r.credited_interaction_type = 'BOT_CLICK' then 'BOT_CLICK_ONLY'
            else 'MACHINE_OPEN_ONLY'
          end                                                                   as exclusion_reason
        , case
            when not r.is_order_matched or r.order_currency_code is null then 'NONE'
            when r.order_currency_code = 'USD' then 'USD'
            when r.first_invoice_fx_rate is not null then 'INVOICE'
            when r.order_date_fx_rate is not null then 'ORDER_DATE_SPOT'
            else 'NONE'
          end                                                                   as fx_rate_source
    from resolved r

),

tiered as (

    select
          t.*
        , case
            when t.exclusion_reason is not null then 'EXCLUDED'
            when t.evidence_interaction_type = 'PROMO_CODE' then 'HIGH'
            when t.evidence_interaction_type = 'HUMAN_CLICK' then 'MEDIUM'
            else 'LOW'
          end                                                                   as confidence_tier
        , cast(case t.fx_rate_source
            when 'USD' then 1
            when 'INVOICE' then t.first_invoice_fx_rate
            when 'ORDER_DATE_SPOT' then t.order_date_fx_rate
          end as decimal(38,6))                                                 as fx_rate_to_usd
    from reasoned t

),

ranked as (

    select
          t.*
        , row_number() over (
            partition by t.claimant_platform, t.d365_sales_order_id
            order by case t.confidence_tier when 'HIGH' then 1 when 'MEDIUM' then 2 when 'LOW' then 3 else 4 end
                   , t.conversion_event_datetime_utc, t.source_claim_id)        as platform_rank
        , row_number() over (
            partition by t.d365_sales_order_id
            order by case t.confidence_tier when 'HIGH' then 1 when 'MEDIUM' then 2 when 'LOW' then 3 else 4 end
                   , t.conversion_event_datetime_utc, t.source_claim_id)        as order_rank
    from tiered t

),

final as (

    select
          {{ generate_surrogate_key(['k.attribution_model', 'k.claimant_platform', 'k.platform_account', 'k.source_claim_id']) }} as marketing_attribution_key
        , k.source_claim_id
        , k.attribution_model
        , k.claimant_platform
        , k.platform_account
        , k.source_system
        , k.d365_sales_order_id
        , case
            when k.d365_sales_order_id is null then 'NO_ORDER_ID'
            when k.is_order_matched then 'MATCHED'
            when k.exclusion_reason = 'ORDER_NOT_FOUND' then 'NOT_FOUND'
            else 'PENDING'
          end                                                                   as order_match_status
        , coalesce(k.d365_order_date, k.conversion_event_date)                  as order_date
        , coalesce(cast(date_format(coalesce(k.d365_order_date, k.conversion_event_date), 'yyyyMMdd') as int),
                   {{ unknown_member_key() }})                                  as order_date_key
        , k.conversion_event_date
        , k.conversion_event_date_key
        , k.conversion_event_datetime_utc
        , k.campaign_key
        , k.marketing_message_key
        , k.marketing_message_variant_key
        , k.marketing_channel_key
        , k.marketing_profile_key
        , coalesce(k.customer_key, {{ unknown_member_key() }})                  as customer_key
        , coalesce(k.sales_channel_key, {{ unknown_member_key() }})             as sales_channel_key
        , k.promotion_key
        , k.order_business_line
        , k.confidence_tier
        , k.exclusion_reason
        , k.credited_interaction_type
        , k.evidence_interaction_type
        , k.credited_interaction_event_id
        , k.credited_interaction_datetime_utc
        , cast(k.gap_days as decimal(9,4))                                      as attribution_gap_days
        , k.attribution_window_days
        , k.setting_effective_from_date
        , k.attribution_settings_period
        , case
            when k.attribution_model = 'PROMO_CODE_MATCHED' then true
            else coalesce(k.gap_days <= k.current_window_days, false)
          end                                                                   as is_within_current_window_flag
        , k.is_interaction_after_order_flag
        , k.d365_sales_order_id is null or k.platform_rank = 1                  as is_platform_deduplicated_claim
        , k.d365_sales_order_id is not null and k.order_rank = 1
          and k.confidence_tier <> 'EXCLUDED'                                   as is_headline_claim
        , k.claimed_value
        , k.order_currency_code
        , k.fx_rate_to_usd
        , k.fx_rate_source
        , {{ amount('k.claimed_value * k.fx_rate_to_usd') }}                    as claimed_value_usd
        , k.invoiced_net_sales_usd
        , k.linked_return_value_usd
        , k.first_invoice_date
        , k.ordered_net_sales_usd
        , k.open_order_value_usd
        , case
            when not k.is_order_matched then 'NOT_APPLICABLE'
            when k.first_invoice_date is null then 'NOT_INVOICED'
            when k.open_qty > 0 then 'PART_INVOICED'
            else 'INVOICED'
          end                                                                   as invoice_status
        , case k.attribution_model
            when 'PLATFORM_CLAIMED' then 'fact_marketing_event'
            else 'fact_discount_application'
          end                                                                   as record_source_table
        , {{ audit_columns() }}
    from ranked k

)

select * from final
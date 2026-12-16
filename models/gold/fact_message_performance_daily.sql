{{ config(materialized = 'table') }}

-- Message x variant x event date (EDW-113), all Klaviyo history, rebuilt nightly. Every event credited to a message
-- counts, so a date with only site or order activity keeps its row with zero message counts.
-- *_unique_daily: distinct profiles that day (not additive over days). *_unique_first: a profile counts once, on its
-- first day for the message (additive over days and variants). Neither adds up across messages.
-- klaviyo_claimed_* is Klaviyo's own claim, not revenue; certified revenue comes from fact_marketing_attribution.
-- non_bot_clicks_unique_* only feeds the two compatibility views and goes when they retire.

with

event as (

    select e.*
    from {{ ref('fact_marketing_event') }} e
    where e.marketing_message_key <> {{ unknown_member_key() }}

),

message as (

    select
          m.*
        , ch.marketing_channel_key
    from {{ ref('dim_marketing_message') }} m
    left join {{ ref('dim_marketing_channel') }} ch
        on ch.marketing_channel_code = upper(m.send_channel)

),

variant as (

    select v.marketing_message_variant_key
    from {{ ref('dim_marketing_message_variant') }} v
    where v.marketing_message_variant_key <> {{ unknown_member_key() }}

),

-- an attributed event takes the variant of the interaction Klaviyo credited
credited_interaction as (

    select
          e.event_id
        , i.marketing_message_variant_key
    from event e
    inner join {{ ref('fact_marketing_event') }} i
        on i.event_id = e.attributed_event_id
    where e.is_attributed_event

),

event_variant as (

    select
          e.*
        , v.marketing_message_variant_key                                       as resolved_variant_key
    from event e
    left join credited_interaction ci
        on ci.event_id = e.event_id
    left join variant v
        on v.marketing_message_variant_key
         = case when e.is_attributed_event then ci.marketing_message_variant_key else e.marketing_message_variant_key end

),

-- only an A/B send splits by variant; any other message takes its one variant on every row, or -1
single_variant as (

    select
          ev.marketing_message_key
        , max(ev.resolved_variant_key)                                          as single_variant_key
    from event_variant ev
    group by ev.marketing_message_key

),

x as (

    select
          ev.* except (marketing_message_variant_key, resolved_variant_key)
        , coalesce(case when m.is_ab_test then ev.resolved_variant_key else sv.single_variant_key end,
                   cast({{ unknown_member_key() }} as bigint))                  as marketing_message_variant_key
    from event_variant ev
    left join message m
        on m.marketing_message_key = ev.marketing_message_key
    left join single_variant sv
        on sv.marketing_message_key = ev.marketing_message_key

),

-- one row per profile, message, variant and day, with the first time that day for each unique measure
person_day as (

    select
          x.marketing_message_key
        , x.marketing_message_variant_key
        , x.event_date
        , x.event_date_key
        , x.platform_account
        , x.profile_id
        , count_if(x.message_event_type = 'received')                             as delivered
        , count_if(x.message_event_type = 'bounced')                              as bounces
        , count_if(x.message_event_type = 'bounced' and x.bounce_type = 'Hard')   as hard_bounces
        , count_if(x.message_event_type = 'failed')                               as failed
        , count_if(x.message_event_type = 'skipped')                              as skipped
        , count_if(x.message_event_type = 'unsubscribe_link_click')               as unsubscribe_link_clicks
        , count_if(x.message_event_type = 'inbound')                              as inbound_replies
        , count_if((x.message_channel = 'sms' and x.message_event_type = 'relayed')
               or (coalesce(x.message_channel, '') <> 'sms' and x.message_event_type in ('received', 'bounced'))) as recipients
        , count_if(x.message_event_type = 'opened')                               as opens
        , count_if(x.message_event_type = 'opened' and not x.is_machine_open)     as human_opens
        , count_if(x.message_event_type = 'clicked')                              as clicks
        , count_if(x.message_event_type = 'clicked' and not x.is_bot_click and not x.is_machine_open) as human_clicks
        , count_if(x.message_event_type = 'unsubscribed')                         as unsubscribes
        , count_if(x.message_event_type = 'spam_complaint')                       as spam_complaints
        , count_if(x.is_conversion_event)                                         as conversions
        , {{ amount('coalesce(sum(x.conversion_value), 0)') }}                    as klaviyo_claimed_value
        , min(case when (x.message_channel = 'sms' and x.message_event_type = 'relayed')
               or (coalesce(x.message_channel, '') <> 'sms' and x.message_event_type in ('received', 'bounced')) then x.event_datetime_utc end) as recipients_at
        , min(case when x.message_event_type = 'opened' then x.event_datetime_utc end) as opens_at
        , min(case when x.message_event_type = 'opened' and not x.is_machine_open then x.event_datetime_utc end) as human_opens_at
        , min(case when x.message_event_type = 'clicked' then x.event_datetime_utc end) as clicks_at
        , min(case when x.message_event_type = 'clicked' and not x.is_bot_click and not x.is_machine_open then x.event_datetime_utc end) as human_clicks_at
        , min(case when x.message_event_type = 'clicked' and not x.is_bot_click then x.event_datetime_utc end) as non_bot_clicks_at
        , min(case when x.message_event_type = 'unsubscribed' then x.event_datetime_utc end) as unsubscribes_at
        , min(case when x.message_event_type = 'spam_complaint' then x.event_datetime_utc end) as spam_complaints_at
        , min(case when x.is_conversion_event then x.event_datetime_utc end)      as conversions_at
    from x
    group by x.marketing_message_key, x.marketing_message_variant_key, x.event_date, x.event_date_key
           , x.platform_account, x.profile_id

),

first_touch as (

    select
          pd.*
        , min(case when pd.recipients_at is not null then struct(pd.recipients_at, pd.marketing_message_variant_key) end) over w as recipients_first
        , min(case when pd.opens_at is not null then struct(pd.opens_at, pd.marketing_message_variant_key) end) over w as opens_first
        , min(case when pd.human_opens_at is not null then struct(pd.human_opens_at, pd.marketing_message_variant_key) end) over w as human_opens_first
        , min(case when pd.clicks_at is not null then struct(pd.clicks_at, pd.marketing_message_variant_key) end) over w as clicks_first
        , min(case when pd.human_clicks_at is not null then struct(pd.human_clicks_at, pd.marketing_message_variant_key) end) over w as human_clicks_first
        , min(case when pd.non_bot_clicks_at is not null then struct(pd.non_bot_clicks_at, pd.marketing_message_variant_key) end) over w as non_bot_clicks_first
        , min(case when pd.unsubscribes_at is not null then struct(pd.unsubscribes_at, pd.marketing_message_variant_key) end) over w as unsubscribes_first
        , min(case when pd.spam_complaints_at is not null then struct(pd.spam_complaints_at, pd.marketing_message_variant_key) end) over w as spam_complaints_first
        , min(case when pd.conversions_at is not null then struct(pd.conversions_at, pd.marketing_message_variant_key) end) over w as conversions_first
    from person_day pd
    window w as (partition by pd.marketing_message_key, pd.profile_id)

),

counts as (

    select
          f.marketing_message_key
        , f.marketing_message_variant_key
        , f.event_date
        , f.event_date_key
        , f.platform_account
        , sum(f.recipients)                                                       as recipients
        , sum(f.delivered)                                                        as delivered
        , sum(f.bounces)                                                          as bounces
        , sum(f.hard_bounces)                                                     as hard_bounces
        , sum(f.failed)                                                           as failed
        , sum(f.skipped)                                                          as skipped
        , sum(f.opens)                                                            as opens
        , sum(f.human_opens)                                                      as human_opens
        , sum(f.clicks)                                                           as clicks
        , sum(f.human_clicks)                                                     as human_clicks
        , sum(f.unsubscribes)                                                     as unsubscribes
        , sum(f.unsubscribe_link_clicks)                                          as unsubscribe_link_clicks
        , sum(f.spam_complaints)                                                  as spam_complaints
        , sum(f.inbound_replies)                                                  as inbound_replies
        , count_if(f.opens_at is not null and f.profile_id is not null)           as opens_unique_daily
        , count_if(f.human_opens_at is not null and f.profile_id is not null)     as human_opens_unique_daily
        , count_if(f.clicks_at is not null and f.profile_id is not null)          as clicks_unique_daily
        , count_if(f.human_clicks_at is not null and f.profile_id is not null)    as human_clicks_unique_daily
        , count_if(f.non_bot_clicks_at is not null and f.profile_id is not null)  as non_bot_clicks_unique_daily
        , count_if(f.unsubscribes_at is not null and f.profile_id is not null)    as unsubscribes_unique_daily
        , count_if(f.spam_complaints_at is not null and f.profile_id is not null) as spam_complaints_unique_daily
        , count_if(f.conversions_at is not null and f.profile_id is not null)     as klaviyo_claimed_converters_daily
        , count_if(f.profile_id is not null and struct(f.recipients_at, f.marketing_message_variant_key) = f.recipients_first) as recipients_unique_first
        , count_if(f.profile_id is not null and struct(f.opens_at, f.marketing_message_variant_key) = f.opens_first) as opens_unique_first
        , count_if(f.profile_id is not null and struct(f.human_opens_at, f.marketing_message_variant_key) = f.human_opens_first) as human_opens_unique_first
        , count_if(f.profile_id is not null and struct(f.clicks_at, f.marketing_message_variant_key) = f.clicks_first) as clicks_unique_first
        , count_if(f.profile_id is not null and struct(f.human_clicks_at, f.marketing_message_variant_key) = f.human_clicks_first) as human_clicks_unique_first
        , count_if(f.profile_id is not null and struct(f.non_bot_clicks_at, f.marketing_message_variant_key) = f.non_bot_clicks_first) as non_bot_clicks_unique_first
        , count_if(f.profile_id is not null and struct(f.unsubscribes_at, f.marketing_message_variant_key) = f.unsubscribes_first) as unsubscribes_unique_first
        , count_if(f.profile_id is not null and struct(f.spam_complaints_at, f.marketing_message_variant_key) = f.spam_complaints_first) as spam_complaints_unique_first
        , count_if(f.profile_id is not null and struct(f.conversions_at, f.marketing_message_variant_key) = f.conversions_first) as klaviyo_claimed_converters_first
        , sum(f.conversions)                                                      as klaviyo_claimed_conversions
        , {{ amount('sum(f.klaviyo_claimed_value)') }}                            as klaviyo_claimed_value
    from first_touch f
    group by f.marketing_message_key, f.marketing_message_variant_key, f.event_date, f.event_date_key, f.platform_account

),

final as (

    select
          {{ generate_surrogate_key(['c.marketing_message_key', 'c.marketing_message_variant_key', 'c.event_date']) }} as message_performance_daily_key
        , 'Klaviyo'                                                             as source_system
        , c.platform_account
        , c.marketing_message_key
        , c.marketing_message_variant_key
        , coalesce(m.campaign_key, {{ unknown_member_key() }})                  as campaign_key
        , coalesce(m.marketing_channel_key, {{ unknown_member_key() }})         as marketing_channel_key
        , coalesce(m.marketing_flow_key, {{ unknown_member_key() }})            as marketing_flow_key
        , c.event_date_key
        , c.event_date
        , case when c.platform_account = '2D4' then 'DTC' else 'B2B' end        as business_line
        , coalesce(m.message_type, 'UNKNOWN')                                   as message_type
        , c.recipients
        , c.delivered
        , c.bounces
        , c.hard_bounces
        , c.failed
        , c.skipped
        , c.opens
        , c.human_opens
        , c.clicks
        , c.human_clicks
        , c.unsubscribes
        , c.unsubscribe_link_clicks
        , c.spam_complaints
        , c.inbound_replies
        , c.opens_unique_daily
        , c.human_opens_unique_daily
        , c.clicks_unique_daily
        , c.human_clicks_unique_daily
        , c.non_bot_clicks_unique_daily
        , c.unsubscribes_unique_daily
        , c.spam_complaints_unique_daily
        , c.klaviyo_claimed_converters_daily
        , c.recipients_unique_first
        , c.opens_unique_first
        , c.human_opens_unique_first
        , c.clicks_unique_first
        , c.human_clicks_unique_first
        , c.non_bot_clicks_unique_first
        , c.unsubscribes_unique_first
        , c.spam_complaints_unique_first
        , c.klaviyo_claimed_converters_first
        , c.klaviyo_claimed_conversions
        , c.klaviyo_claimed_value
        , 'fact_marketing_event'                                                as record_source_table
        , {{ audit_columns() }}
    from counts c
    left join message m
        on m.marketing_message_key = c.marketing_message_key

)

select * from final

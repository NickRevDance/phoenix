{{ config(materialized = 'view') }}

-- Compatibility view over fact_message_performance_daily (EDW-113): one row per send, lifetime, columns unchanged.
-- Uniques are the first-day family summed. conversion_* is Klaviyo's claim, with no model or tier.

with

counts as (

    select
          d.marketing_message_key
        , min(case when d.delivered > 0 then d.event_date end)                  as first_received_date
        , max(d.event_date)                                                     as last_event_date
        , sum(d.delivered + d.bounces)                                          as recipients
        , sum(d.bounces)                                                        as bounces
        , sum(d.hard_bounces)                                                   as hard_bounces
        , sum(d.failed)                                                         as failed
        , sum(d.skipped)                                                        as skipped
        , sum(d.opens)                                                          as opens
        , sum(d.opens_unique_first)                                             as opens_unique
        , sum(d.human_opens_unique_first)                                       as human_opens_unique
        , sum(d.clicks)                                                         as clicks
        , sum(d.clicks_unique_first)                                            as clicks_unique
        , sum(d.non_bot_clicks_unique_first)                                    as human_clicks_unique
        , sum(d.unsubscribes_unique_first)                                      as unsubscribes
        , sum(d.spam_complaints_unique_first)                                   as spam_complaints
        , sum(d.klaviyo_claimed_conversions)                                    as conversions
        , sum(d.klaviyo_claimed_converters_first)                               as conversion_uniques
        , {{ amount('sum(d.klaviyo_claimed_value)') }}                          as conversion_value
        , max(d.etl_insert_datetime)                                            as etl_insert_datetime
        , max(d.etl_update_datetime)                                            as etl_update_datetime
    from {{ ref('fact_message_performance_daily') }} d
    where d.message_type = 'SEND'
    group by d.marketing_message_key

),

-- the Klaviyo send and its governed campaign (EDW-112 PR 2: was the interim dim_campaign, same key values)
message as (

    select m.*
    from {{ ref('dim_marketing_message') }} m
    where m.message_type = 'SEND'
      and m.record_source_table <> 'fact_marketing_event'  -- not the inferred members

),

-- names of the lists and segments the send went to, sorted by id; an audience with no name keeps its slot as
-- NULL (DIM_CAMPAIGN spec 15.3: kept through the cutover, built from the send audience bridge)
included_audience as (

    select
          b.marketing_message_key
        , transform(
            array_sort(collect_set(named_struct('audience_id', b.audience_id, 'audience_name', a.audience_name))),
            x -> x.audience_name)                                               as included_audience_names
    from {{ ref('bridge_campaign_audience') }} b
    left join {{ ref('dim_audience') }} a
        on a.audience_key = b.audience_key
        and b.audience_key <> {{ unknown_member_key() }}
    where b.inclusion_type = 'included'
    group by b.marketing_message_key

),

final as (

    select
          c.marketing_message_key
        , c.campaign_key
        , 'Klaviyo'                                                             as source_system
        , c.klaviyo_campaign_id
        , c.message_name
        , c.message_status
        , c.send_channel
        , c.send_datetime_utc
        , to_date(cast(nullif(c.send_date_key, {{ unknown_member_key() }}) as string), 'yyyyMMdd') as send_date
        , c.send_date_key
        , c.tag_names
        , coalesce(ia.included_audience_names, cast(array() as array<string>))  as included_audience_names
        , m.first_received_date
        , m.last_event_date
        , coalesce(m.recipients, 0)                                             as recipients
        , coalesce(m.bounces, 0)                                                as bounces
        , coalesce(m.hard_bounces, 0)                                           as hard_bounces
        , coalesce(m.failed, 0)                                                 as failed
        , coalesce(m.skipped, 0)                                                as skipped
        , coalesce(m.opens, 0)                                                  as opens
        , coalesce(m.opens_unique, 0)                                           as opens_unique
        , coalesce(m.human_opens_unique, 0)                                     as human_opens_unique
        , coalesce(m.clicks, 0)                                                 as clicks
        , coalesce(m.clicks_unique, 0)                                          as clicks_unique
        , coalesce(m.human_clicks_unique, 0)                                    as human_clicks_unique
        , coalesce(m.unsubscribes, 0)                                           as unsubscribes
        , coalesce(m.spam_complaints, 0)                                        as spam_complaints
        , coalesce(m.conversions, 0)                                            as conversions
        , coalesce(m.conversion_uniques, 0)                                     as conversion_uniques
        , coalesce(m.conversion_value, {{ amount('0') }})                       as conversion_value
        , {{ klaviyo_message_rates('m') }}
        , m.etl_insert_datetime
        , m.etl_update_datetime
    from message c
    inner join counts m
        on m.marketing_message_key = c.marketing_message_key
    left join included_audience ia
        on ia.marketing_message_key = c.marketing_message_key

)

select * from final
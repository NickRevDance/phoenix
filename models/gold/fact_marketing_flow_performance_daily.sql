{{ config(materialized = 'view') }}

-- Compatibility view over fact_message_performance_daily (EDW-113): one row per flow message per day, columns
-- unchanged. Uniques are the day-distinct family. conversion_* is Klaviyo's claim, with no model or tier.

with

counts as (

    select
          d.marketing_message_key
        , dm.flow_message_id
        , d.event_date
        , d.event_date_key
        , d.delivered + d.bounces                                               as recipients
        , d.bounces
        , d.hard_bounces
        , d.failed
        , d.skipped
        , d.opens
        , d.opens_unique_daily                                                  as opens_unique
        , d.human_opens_unique_daily                                            as human_opens_unique
        , d.clicks
        , d.clicks_unique_daily                                                 as clicks_unique
        , d.non_bot_clicks_unique_daily                                         as human_clicks_unique
        , d.unsubscribes_unique_daily                                           as unsubscribes
        , d.spam_complaints_unique_daily                                        as spam_complaints
        , d.klaviyo_claimed_conversions                                         as conversions
        , d.klaviyo_claimed_converters_daily                                    as conversion_uniques
        , d.klaviyo_claimed_value                                               as conversion_value
        , d.etl_insert_datetime
        , d.etl_update_datetime
    from {{ ref('fact_message_performance_daily') }} d
    inner join {{ ref('dim_marketing_message') }} dm
        on dm.marketing_message_key = d.marketing_message_key
    where d.message_type = 'FLOW_MESSAGE'

),

-- the flow message and its governed campaign (EDW-112 PR 2: was the interim dim_marketing_flow_message, same key
-- values), with the flow name from the flow's latest version so a flow that left the source keeps its name
flow_message as (

    select
          m.marketing_message_key
        , m.campaign_key
        , m.message_name                                                        as flow_message_name
        , m.send_channel
        , m.marketing_flow_key
        , m.flow_id
        , f.flow_name
    from {{ ref('dim_marketing_message') }} m
    left join {{ ref('dim_marketing_flow') }} f
        on f.marketing_flow_key = m.marketing_flow_key
        and f.version_number = 1
    where m.message_type = 'FLOW_MESSAGE'
      and m.record_source_table <> 'fact_marketing_event'  -- not the inferred members

),

final as (

    select
          xxhash64(m.flow_message_id, m.event_date)                             as marketing_flow_performance_daily_key
        , m.marketing_message_key
        , coalesce(fm.campaign_key, {{ unknown_member_key() }})                 as campaign_key
        , 'Klaviyo'                                                             as source_system
        , m.flow_message_id
        , fm.flow_message_name
        , fm.send_channel
        , fm.marketing_flow_key
        , fm.flow_id
        , fm.flow_name
        , m.event_date_key
        , m.event_date
        , m.recipients
        , m.bounces
        , m.hard_bounces
        , m.failed
        , m.skipped
        , m.opens
        , m.opens_unique
        , m.human_opens_unique
        , m.clicks
        , m.clicks_unique
        , m.human_clicks_unique
        , m.unsubscribes
        , m.spam_complaints
        , m.conversions
        , m.conversion_uniques
        , m.conversion_value
        , {{ klaviyo_message_rates('m') }}
        , m.etl_insert_datetime
        , m.etl_update_datetime
    from counts m
    left join flow_message fm
        on fm.marketing_message_key = m.marketing_message_key

)

select * from final
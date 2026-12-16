with

event as (

    select e.*
    from {{ ref('fact_marketing_event') }} e
    where e.credited_message_type = 'flow'

),

counts as (

    select
          e.marketing_message_key
        , e.flow_message_id
        , e.event_date
        , e.event_date_key
        , {{ klaviyo_message_counts('e') }}
    from event e
    group by e.marketing_message_key, e.flow_message_id, e.event_date, e.event_date_key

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
        , {{ audit_columns() }}
    from counts m
    left join flow_message fm
        on fm.marketing_message_key = m.marketing_message_key

)

select * from final
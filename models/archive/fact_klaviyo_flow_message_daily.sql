with

event as (

    select e.*
    from {{ ref('fact_klaviyo_event') }} e
    where e.credited_message_type = 'flow'

),

counts as (

    select
          e.klaviyo_flow_message_key
        , e.flow_message_id
        , e.event_date
        , e.event_date_key
        , {{ klaviyo_message_counts('e') }}
    from event e
    group by e.klaviyo_flow_message_key, e.flow_message_id, e.event_date, e.event_date_key

),

flow_message as (

    select fm.*
    from {{ ref('dim_klaviyo_flow_message') }} fm

),

final as (

    select
          xxhash64(m.flow_message_id, m.event_date)                             as klaviyo_flow_message_daily_key
        , m.klaviyo_flow_message_key
        , m.flow_message_id
        , fm.flow_message_name
        , fm.send_channel
        , fm.klaviyo_flow_key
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
        on fm.klaviyo_flow_message_key = m.klaviyo_flow_message_key

)

select * from final

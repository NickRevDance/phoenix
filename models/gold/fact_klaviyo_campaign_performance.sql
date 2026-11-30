with

event as (

    select e.*
    from {{ ref('fact_klaviyo_event') }} e
    where e.credited_message_type = 'campaign'

),

counts as (

    select
          e.klaviyo_campaign_key
        , e.campaign_id
        , min(case when e.message_event_type = 'received' then e.event_date end)    as first_received_date
        , max(e.event_date)                                                          as last_event_date
        , {{ klaviyo_message_counts('e') }}
    from event e
    group by e.klaviyo_campaign_key, e.campaign_id

),

campaign as (

    select c.*
    from {{ ref('dim_klaviyo_campaign') }} c

),

final as (

    select
          c.klaviyo_campaign_key
        , c.campaign_id
        , c.campaign_name
        , c.campaign_status
        , c.send_channel
        , c.send_datetime_utc
        , cast(c.send_datetime_utc as date)                                     as send_date
        , c.tag_names
        , c.included_audience_names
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
        , {{ audit_columns() }}
    from campaign c
    inner join counts m
        on m.klaviyo_campaign_key = c.klaviyo_campaign_key

)

select * from final

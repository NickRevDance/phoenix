-- One row per campaign per list/segment the recipients were credited to, with the campaign metrics counted over
-- those recipients' events. A recipient credited to two audiences counts in both, so audience rows don't sum to
-- the campaign total; audience_key -1 holds recipients with no audience recorded (or deleted audiences).

with

event as (

    select e.*
    from {{ ref('fact_marketing_event') }} e
    where e.credited_message_type = 'campaign'

),

recipient_audience as (

    select
          b.marketing_message_key
        , b.marketing_profile_key
        , b.audience_key
        , b.audience_id
    from {{ ref('bridge_campaign_recipient_audience') }} b

),

event_audience as (

    select
          e.*
        , coalesce(ra.audience_key, {{ unknown_member_key() }})                 as audience_key
        , ra.audience_id
    from event e
    left join recipient_audience ra
        on ra.marketing_message_key = e.marketing_message_key
        and ra.marketing_profile_key = e.marketing_profile_key

),

counts as (

    select
          e.marketing_message_key
        , e.audience_key
        , e.audience_id
        , min(case when e.message_event_type = 'received' then e.event_date end)    as first_received_date
        , max(e.event_date)                                                          as last_event_date
        , {{ klaviyo_message_counts('e') }}
    from event_audience e
    group by e.marketing_message_key, e.audience_key, e.audience_id

),

-- the Klaviyo send and its governed campaign (EDW-112 PR 2: was the interim dim_campaign, same key values)
campaign as (

    select m.*
    from {{ ref('dim_marketing_message') }} m
    where m.message_type = 'SEND'
      and m.record_source_table <> 'fact_marketing_event'  -- not the inferred members

),

audience as (

    select a.*
    from {{ ref('dim_audience') }} a

),

final as (

    select
          xxhash64(c.klaviyo_campaign_id, coalesce(m.audience_id, 'NONE'))      as campaign_audience_performance_key
        , 'Klaviyo'                                                             as source_system
        , c.marketing_message_key
        , c.campaign_key
        , c.klaviyo_campaign_id
        , c.message_name
        , c.send_channel
        , c.send_datetime_utc
        , to_date(cast(nullif(c.send_date_key, {{ unknown_member_key() }}) as string), 'yyyyMMdd') as send_date
        , c.send_date_key
        , m.audience_key
        , m.audience_id
        , a.audience_type
        , case
            when m.audience_id is null then 'No audience recorded'
            else coalesce(a.audience_name, 'Deleted audience')
          end                                                                   as audience_name
        , m.audience_key <> {{ unknown_member_key() }}                          as is_audience_known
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
        on m.marketing_message_key = c.marketing_message_key
    left join audience a
        on a.audience_key = m.audience_key
        and m.audience_key <> {{ unknown_member_key() }}

)

select * from final
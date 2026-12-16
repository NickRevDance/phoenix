{{ config(severity = 'warn') }}

-- EDW-113: the message aggregate's counts equal the event fact's by message and date.

with aggregate as (

    select
          d.marketing_message_key
        , d.event_date
        , sum(d.delivered)                      as delivered
        , sum(d.bounces)                        as bounces
        , sum(d.opens)                          as opens
        , sum(d.clicks)                         as clicks
        , sum(d.klaviyo_claimed_conversions)    as conversions
    from {{ ref('fact_message_performance_daily') }} d
    group by d.marketing_message_key, d.event_date

),

event as (

    select
          e.marketing_message_key
        , e.event_date
        , count_if(e.message_event_type = 'received')   as delivered
        , count_if(e.message_event_type = 'bounced')    as bounces
        , count_if(e.message_event_type = 'opened')     as opens
        , count_if(e.message_event_type = 'clicked')    as clicks
        , count_if(e.is_conversion_event)               as conversions
    from {{ ref('fact_marketing_event') }} e
    where e.marketing_message_key <> -1
    group by e.marketing_message_key, e.event_date

)

select
      coalesce(a.marketing_message_key, e.marketing_message_key) as marketing_message_key
    , coalesce(a.event_date, e.event_date)                       as event_date
from aggregate a
full outer join event e
    on e.marketing_message_key = a.marketing_message_key
    and e.event_date = a.event_date
where a.event_date is null
   or e.event_date is null
   or a.delivered <> e.delivered
   or a.bounces <> e.bounces
   or a.opens <> e.opens
   or a.clicks <> e.clicks
   or a.conversions <> e.conversions

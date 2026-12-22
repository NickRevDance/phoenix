{{ config(severity = 'warn') }}

-- Event fact rows equal the source rows by account and day over each account's last 14 days: silver less the EXCLUDE
-- names for GA4, ONSITE events for Klaviyo.

with

fact_day as (

    select
          e.source_system
        , e.platform_account
        , e.event_date
        , count(*)                      as fact_rows
    from {{ ref('fact_digital_event') }} e
    group by e.source_system, e.platform_account, e.event_date

),

account_window as (

    select
          d.source_system
        , d.platform_account
        , date_sub(max(d.event_date), 14) as start_date
    from fact_day d
    group by d.source_system, d.platform_account

),

-- the midday job refreshes fact_marketing_event and not the digital facts, so later loads are left out
klaviyo_build as (

    select max(k.etl_insert_datetime)   as built_at
    from {{ ref('fact_digital_event_klaviyo') }} k

),

source_day as (

    select
          'GA4'                         as source_system
        , s.property_code               as platform_account
        , to_date(from_utc_timestamp(s.event_datetime_utc, 'America/Chicago')) as event_date
        , count(distinct s.digital_event_key) as source_rows
    from {{ ref('silver_ga4_events') }} s
    left anti join {{ ref('ref_digital_event_name_map') }} m
        on m.source_system = 'GA4'
        and m.load_rule = 'EXCLUDE'
        and ((m.match_type = 'EXACT' and m.source_event_name = s.event_name)
          or (m.match_type = 'REGEX' and s.event_name rlike m.source_event_name))
    group by all

    union all

    select
          'Klaviyo'
        , e.platform_account
        , e.event_date
        , count(*)
    from {{ ref('fact_marketing_event') }} e
    inner join {{ ref('dim_marketing_event_type') }} t
        on t.marketing_event_type_key = e.marketing_event_type_key
    cross join klaviyo_build b
    where t.event_category = 'ONSITE'
      and e.etl_insert_datetime <= b.built_at
    group by all

)

select
      coalesce(f.source_system, s.source_system)        as source_system
    , coalesce(f.platform_account, s.platform_account)  as platform_account
    , coalesce(f.event_date, s.event_date)              as event_date
    , f.fact_rows
    , s.source_rows
from source_day s
full outer join fact_day f
    on f.source_system = s.source_system
    and f.platform_account = s.platform_account
    and f.event_date = s.event_date
left join account_window w
    on w.source_system = coalesce(f.source_system, s.source_system)
    and w.platform_account = coalesce(f.platform_account, s.platform_account)
where coalesce(f.event_date, s.event_date) >= coalesce(w.start_date, date'2000-01-01')
  and f.fact_rows is distinct from s.source_rows

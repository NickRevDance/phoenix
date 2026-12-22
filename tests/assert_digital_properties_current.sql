{{ config(severity = 'warn') }}

-- A live property has gained no event date for 2 days. A day lands the next afternoon, so at the nightly the newest date
-- is normally 2 days back; 4 or more means two landings were missed.

with

today as (

    select to_date(from_utc_timestamp(current_timestamp(), 'America/Chicago')) as today_date

),

latest as (

    select
          e.property_code
        , max(e.event_date)                     as latest_event_date
    from {{ ref('silver_ga4_events') }} e
    group by e.property_code

)

select
      p.property_code
    , l.latest_event_date
    , t.today_date
from {{ ref('dim_digital_property') }} p
cross join today t
left join latest l
    on l.property_code = p.property_code
where p.digital_property_key <> {{ unknown_member_key() }}
  and p.reporting_start_date <= date_sub(t.today_date, 4)
  and coalesce(l.latest_event_date, date'1900-01-01') <= date_sub(t.today_date, 4)

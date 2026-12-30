{{ config(severity = 'warn') }}

-- EDW-113: PLATFORM_CLAIMED rows and claimed value equal the attributed conversion events and their value.
-- EDW-223 (D53): the claims are built at the nightly only and the event fact is also loaded at midday, so the test
-- asserts only while the claims are newer than the event fact's last load. Otherwise it returns no rows.

with gate as (

    select
          (select max(f.etl_update_datetime) from {{ ref('fact_marketing_attribution') }} f)
        > (select max(e.etl_update_datetime) from {{ ref('fact_marketing_event') }} e) as is_open

),

claim as (

    select count(*) as row_count, coalesce(sum(f.claimed_value), 0) as claimed_value
    from {{ ref('fact_marketing_attribution') }} f
    where f.attribution_model = 'PLATFORM_CLAIMED'

),

event as (

    select count(*) as row_count, coalesce(sum(e.conversion_value), 0) as claimed_value
    from {{ ref('fact_marketing_event') }} e
    where e.is_conversion_event
      and e.is_attributed_event

)

select c.row_count, e.row_count as event_row_count, c.claimed_value, e.claimed_value as event_claimed_value
from claim c
cross join event e
cross join gate g
where g.is_open
  and (c.row_count <> e.row_count
    or c.claimed_value <> e.claimed_value)
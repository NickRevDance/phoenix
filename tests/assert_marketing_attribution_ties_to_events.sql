{{ config(severity = 'warn') }}

-- EDW-113: PLATFORM_CLAIMED rows and claimed value equal the attributed conversion events and their value.

with claim as (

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
where c.row_count <> e.row_count
   or c.claimed_value <> e.claimed_value

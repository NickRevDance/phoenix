{{ config(severity = 'warn') }}

-- EDW-223 (D50): a Central day between the first snapshot and the newest with no snapshot. A missed night can be
-- filled for 7 days from dim_marketing_profile's table history, by a planned, recorded statement.

with bounds as (

    select min(f.snapshot_date) as first_date, max(f.snapshot_date) as last_date
    from {{ ref('fact_consent_count_daily') }} f

),

taken as (

    select distinct f.snapshot_date
    from {{ ref('fact_consent_count_daily') }} f

)

select d.date as missing_snapshot_date
from {{ ref('dim_date') }} d
cross join bounds b
left join taken t
    on t.snapshot_date = d.date
where d.date between b.first_date and b.last_date
  and t.snapshot_date is null
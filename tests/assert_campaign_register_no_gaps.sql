-- EDW-112 (DIM_CAMPAIGN spec v1.2, Section 9.1): versions of one campaign_id in the register must meet end to
-- start, with no gap between them, and a campaign is never deleted once used (it is ended by end_date, or by closing
-- its last row), so a campaign_key on a fact row never loses its campaign. Overlaps are tested separately
-- (ref_campaign_register_no_overlapping_effective_periods).

with versions as (

    select
          r.campaign_id
        , r.effective_from_date
        , r.effective_to_date
        , lead(r.effective_from_date) over (partition by r.campaign_id order by r.effective_from_date) as next_from_date
    from {{ ref('ref_campaign_register') }} r

)

select *
from versions
where next_from_date is not null
  and next_from_date <> effective_to_date
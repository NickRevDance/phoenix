-- EDW-112 PR 2 (DIM_CAMPAIGN spec 3.5, 9.1): dim_campaign carries exactly one current 0 NO_CAMPAIGN and one
-- current -1 UNCLASSIFIED row. Returns a row for each reserved member that is missing or duplicated.

with expected as (

    select 0 as campaign_key, 'NO_CAMPAIGN' as campaign_id
    union all
    select -1, 'UNCLASSIFIED'

),

found as (

    select campaign_key, campaign_id, count(*) as row_count
    from {{ ref('dim_campaign') }}
    where campaign_key in (0, -1)
      and is_current_row = 1
    group by campaign_key, campaign_id

)

select e.campaign_key, e.campaign_id, coalesce(f.row_count, 0) as row_count
from expected e
left join found f
    on f.campaign_key = e.campaign_key
    and f.campaign_id = e.campaign_id
where coalesce(f.row_count, 0) <> 1
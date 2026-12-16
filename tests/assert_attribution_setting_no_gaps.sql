{{ config(severity = 'warn') }}

-- EDW-113: versions of one attribution setting meet end to start, and each has exactly one open row.

with versions as (

    select
          concat_ws('|', s.platform, s.platform_account, s.setting_name, s.marketing_channel_code, s.interaction_type) as setting_id
        , s.effective_from_date
        , s.effective_to_date
        , s.is_open_row
        , lead(s.effective_from_date) over (
            partition by s.platform, s.platform_account, s.setting_name, s.marketing_channel_code, s.interaction_type
            order by s.effective_from_date)     as next_from_date
    from {{ ref('ref_attribution_setting') }} s

)

select v.setting_id, 'gap' as failure_reason
from versions v
where v.next_from_date is not null
  and v.next_from_date <> v.effective_to_date

union all

select v.setting_id, 'open row count'
from versions v
group by v.setting_id
having sum(v.is_open_row) <> 1

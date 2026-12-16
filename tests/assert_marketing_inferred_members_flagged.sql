{{ config(severity = 'warn') }}

-- EDW-113: an inferred member carries exactly one of the two flags; a real message never reads late-arriving, and a
-- profile in the person table carries neither.

select 'dim_marketing_message' as model_name, m.marketing_message_key as member_key
from {{ ref('dim_marketing_message') }} m
where m.marketing_message_key <> -1
  and case
        when m.record_source_table = 'fact_marketing_event' then m.is_source_deleted_flag = m.is_late_arriving_flag
        else m.is_late_arriving_flag
      end

union all

select 'dim_marketing_profile', p.marketing_profile_key
from {{ ref('dim_marketing_profile') }} p
left join {{ ref('silver_klaviyo_person') }} s
    on s.id = p.profile_id
where p.marketing_profile_key <> -1
  and case
        when s.id is null then p.is_source_deleted_flag = p.is_late_arriving_flag
        else p.is_source_deleted_flag or p.is_late_arriving_flag
      end

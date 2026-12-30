{{ config(severity = 'warn') }}

-- EDW-113: a claim on a message Klaviyo flags transactional while the settings say those earn no credit. Counts only
-- claims after the message's last edit, because silver holds the current flag only. EDW-223 (D54): conversions of the
-- last 30 days, so one explained claim does not warn for good.

select
      f.marketing_attribution_key
    , m.flow_message_id
    , f.conversion_event_date
from {{ ref('fact_marketing_attribution') }} f
inner join {{ ref('dim_marketing_message') }} m
    on m.marketing_message_key = f.marketing_message_key
inner join {{ ref('silver_klaviyo_flow_message') }} fm
    on fm.id = m.flow_message_id
inner join {{ ref('silver_klaviyo_flow_action') }} fa
    on fa.id = fm.flow_action_id
inner join {{ ref('ref_attribution_setting') }} s
    on s.platform = 'KLAVIYO'
    and s.platform_account = f.platform_account
    and s.setting_name = 'TRANSACTIONAL_CREDITED'
    and s.setting_value = 'false'
    and f.conversion_event_date >= s.effective_from_date
    and f.conversion_event_date < s.effective_to_date
where f.attribution_model = 'PLATFORM_CLAIMED'
  and fa.send_options_is_transactional
  and f.conversion_event_datetime_utc > fm.updated
  and f.conversion_event_date >= date_sub(cast(from_utc_timestamp(current_timestamp(), 'America/Chicago') as date), 30)
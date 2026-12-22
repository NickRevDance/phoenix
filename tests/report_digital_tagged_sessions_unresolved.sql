{{ config(severity = 'warn', warn_if = '>1000000000') }}

-- Reported, never a warning: tagged sessions that resolve to no campaign, Klaviyo left out. The rows are the campaign
-- values that need an alias; read them in the stored results.

select
      s.platform_account
    , t.source
    , t.medium
    , t.campaign_value
    , count(*)                                  as sessions
from {{ ref('fact_digital_session') }} s
inner join {{ ref('dim_digital_traffic_source') }} t
    on t.traffic_source_key = s.traffic_source_key
where t.tagging_status = 'TAGGED_UNRESOLVED'
  and t.source <> 'klaviyo'
group by s.platform_account, t.source, t.medium, t.campaign_value

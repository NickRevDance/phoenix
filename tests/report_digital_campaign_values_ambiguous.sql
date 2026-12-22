{{ config(severity = 'warn', warn_if = '>1000000000') }}

-- Reported, never a warning: campaign values whose bridge rows disagree on the campaign, with the sessions they hold.

select
      t.platform_account
    , t.source
    , t.campaign_value
    , count(s.digital_session_key)              as sessions
from {{ ref('dim_digital_traffic_source') }} t
left join {{ ref('fact_digital_session') }} s
    on s.traffic_source_key = t.traffic_source_key
where t.campaign_link_method = 'AMBIGUOUS'
  and t.source <> 'klaviyo'
group by t.platform_account, t.source, t.campaign_value

{{ config(alias = 'dim_campaign') }}

select
      g.campaign_key
    , g.source_system
    , g.campaign_id
    , g.campaign_name
    , g.campaign_type
    , g.initiative_code
    , g.fiscal_year
    , g.business_line
    , g.primary_brand
    , g.objective
    , g.audience
    , g.is_marketing
    , g.is_always_on
    , g.start_date
    , g.end_date
    , g.start_date_key
    , g.end_date_key
    , g.campaign_status
    , g.campaign_status_override
    , g.owner_role
    , g.cost_center
    , g.register_notes
    , g.approved_by_role
    , g.approved_date
    , g.channels_observed
    , g.klaviyo_send_count
    , g.live_flow_count
    , g.paid_utm_value_count
    , g.first_activity_date
    , g.last_activity_date
    , g.etl_insert_datetime
from {{ ref('v_dim_campaign_current') }} as g

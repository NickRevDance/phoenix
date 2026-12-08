{{ config(materialized = 'view') }}

-- V_DIM_CAMPAIGN_CURRENT (EDW-107 spec v1.5, Section 9.2). Current version of each governed campaign plus the
-- reserved members (0 NO_CAMPAIGN, -1 UNCLASSIFIED), without the SCD2 controls, with activity derived from the
-- platform bridge. Power BI binds here. The -1 row's counts are the unresolved platform objects.

with

campaign as (

    select c.*
    from {{ ref('dim_campaign') }} c
    where c.is_current_row = 1

),

bridge_activity as (

    select
          b.campaign_key
        , array_sort(collect_set(b.platform))                                   as channels_observed
        , count_if(b.platform_object_type = 'UTM_CAMPAIGN')                     as paid_utm_value_count
        , min(b.platform_first_date)                                            as first_activity_date
        , max(b.platform_last_date)                                             as last_activity_date
    from {{ ref('bridge_campaign_platform') }} b
    group by b.campaign_key

),

sends as (

    -- Klaviyo campaign sends with status Sent
    select
          m.campaign_key
        , count(*)                                                              as klaviyo_send_count
    from {{ ref('dim_marketing_message') }} m
    where m.message_type = 'SEND'
      and m.message_status = 'Sent'
    group by m.campaign_key

),

live_flows as (

    -- live, not archived, as fact_marketing_flow_status_daily counts a flow live
    select
          f.campaign_key
        , count(*)                                                              as live_flow_count
    from {{ ref('v_dim_marketing_flow_current') }} f
    where f.flow_status = 'live'
      and not coalesce(f.is_archived, false)
    group by f.campaign_key

)

select
      c.* except
        (
              effective_start_datetime
            , effective_end_datetime
            , is_current_row
            , version_number
            , scd_change_reason
            , campaign_change_hash
            , etl_update_datetime
        )
    , coalesce(ba.channels_observed, cast(array() as array<string>))           as channels_observed
    , coalesce(s.klaviyo_send_count, 0)                                         as klaviyo_send_count
    , coalesce(lf.live_flow_count, 0)                                           as live_flow_count
    , coalesce(ba.paid_utm_value_count, 0)                                      as paid_utm_value_count
    , ba.first_activity_date
    , ba.last_activity_date
from campaign c
left join bridge_activity ba
    on ba.campaign_key = c.campaign_key
left join sends s
    on s.campaign_key = c.campaign_key
left join live_flows lf
    on lf.campaign_key = c.campaign_key
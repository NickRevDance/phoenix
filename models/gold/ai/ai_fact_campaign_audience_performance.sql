{{ config(alias = 'fact_campaign_audience_performance') }}

select
      g.campaign_audience_performance_key
    , g.source_system
    , g.marketing_message_key
    , g.campaign_key
    , g.klaviyo_campaign_id
    , g.message_name
    , g.send_channel
    , g.send_datetime_utc
    , g.send_date
    , g.send_date_key
    , g.audience_key
    , g.audience_id
    , g.audience_type
    , g.audience_name
    , g.is_audience_known
    , g.first_received_date
    , g.last_event_date
    , g.recipients
    , g.bounces
    , g.hard_bounces
    , g.failed
    , g.skipped
    , g.opens
    , g.opens_unique
    , g.human_opens_unique
    , g.clicks
    , g.clicks_unique
    , g.human_clicks_unique
    , g.unsubscribes
    , g.spam_complaints
    , g.conversions
    , g.conversion_uniques
    , g.conversion_value
    , g.delivered
    , g.delivery_rate
    , g.open_rate
    , g.human_open_rate
    , g.click_rate
    , g.click_to_open_rate
    , g.bounce_rate
    , g.bounced_or_failed_rate
    , g.unsubscribe_rate
    , g.spam_complaint_rate
    , g.conversion_rate
    , g.revenue_per_recipient
    , g.average_order_value
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('fact_campaign_audience_performance') }} as g

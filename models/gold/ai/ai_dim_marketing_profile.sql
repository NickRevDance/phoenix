{{ config(alias = 'dim_marketing_profile') }}

-- gold carries a hashed email and no name, phone, city or zip (EDW-113), so this view reads those from silver

select
      g.marketing_profile_key
    , g.source_system
    , g.profile_id
    , g.customer_key
    , p.email
    , g.email_domain
    , p.phone_number
    , g.external_id
    , g.customer_code
    , g.studio_id
    , p.first_name
    , p.last_name
    , g.organization
    , g.organization_type
    , p.city
    , g.region
    , g.country
    , p.zip
    , g.timezone
    , g.customer_group
    , g.bigcommerce_customer_group
    , g.loyalty_tier
    , g.salesforce_account_status
    , g.fy27_recital_segment
    , g.buyer_persona
    , g.email_marketing_consent
    , g.email_marketing_consent_datetime_utc
    , g.email_marketing_consent_method
    , g.email_marketing_consent_method_detail
    , g.is_email_marketable
    , g.sms_marketing_consent
    , g.sms_marketing_consent_datetime_utc
    , g.sms_marketing_consent_method
    , g.is_sms_marketable
    , g.is_suppressed
    , g.suppression_reason
    , g.suppression_datetime_utc
    , g.list_count
    , g.segment_count
    , g.historic_clv
    , g.predicted_clv
    , g.total_clv
    , g.historic_order_count
    , g.predicted_order_count
    , g.average_order_value
    , g.average_days_between_orders
    , g.churn_probability
    , g.expected_next_order_date
    , g.profile_created_datetime_utc
    , g.profile_updated_datetime_utc
    , g.last_event_datetime_utc
    , g.etl_insert_datetime
    , g.etl_update_datetime
from {{ ref('dim_marketing_profile') }} as g
left join {{ ref('silver_klaviyo_person') }} as p
    on p.id = g.profile_id

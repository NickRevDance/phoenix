with

person as (

    select p.*
    from {{ ref('silver_klaviyo_person') }} p

),

suppression as (

    select
          ge.person_id
        , ge.reason
        , ge.timestamp
    from {{ ref('silver_klaviyo_global_exclusion') }} ge

),

membership as (

    select
          lp.person_id
        , count(*)                                                              as list_count
    from {{ ref('silver_klaviyo_list_person') }} lp
    group by lp.person_id

),

segment_membership as (

    select
          sp.person_id
        , count(*)                                                              as segment_count
    from {{ ref('silver_klaviyo_segment_person') }} sp
    group by sp.person_id

),

final as (

    select
          xxhash64(p.id)                                                        as marketing_profile_key
        , 'klaviyo'                                                             as source_system
        , p.id                                                                  as profile_id
        , p.email
        , substring_index(p.email, '@', -1)                                     as email_domain
        , p.phone_number
        , p.external_id
        , p.custom_customer_code                                                as customer_code
        , p.custom_studio_id                                                    as studio_id
        , p.first_name
        , p.last_name
        , p.organization
        , p.custom_org_type                                                     as organization_type
        , p.city
        , p.region
        , nullif(trim(regexp_replace(p.country, '"', '')), '')                  as country
        , p.zip
        , p.timezone
        , p.custom_customer_group                                               as customer_group
        , p.custom_big_commerce_customer_group                                  as bigcommerce_customer_group
        , p.custom_sv_loyalty_tier                                              as loyalty_tier
        , p.custom_sf_account_status                                            as salesforce_account_status
        , p.custom_fy_27_recital_segment                                        as fy27_recital_segment
        , p.custom_buyer_persona                                                as buyer_persona
        , p.subscriptions_email_marketing_consent                               as email_marketing_consent
        , p.subscriptions_email_marketing_timestamp                             as email_marketing_consent_datetime_utc
        , p.subscriptions_email_marketing_method                                as email_marketing_consent_method
        , p.subscriptions_email_marketing_method_detail                         as email_marketing_consent_method_detail
        , p.subscriptions_email_marketing_can_receive_email_marketing           as can_receive_email_marketing
        , p.subscriptions_sms_marketing_consent                                 as sms_marketing_consent
        , p.subscriptions_sms_marketing_timestamp                               as sms_marketing_consent_datetime_utc
        , p.subscriptions_sms_marketing_method                                  as sms_marketing_consent_method
        , p.subscriptions_sms_marketing_can_receive_sms_marketing               as can_receive_sms_marketing
        , s.person_id is not null                                               as is_suppressed
        , s.reason                                                              as suppression_reason
        , s.timestamp                                                           as suppression_datetime_utc
        , coalesce(m.list_count, 0)                                             as list_count
        , coalesce(sm.segment_count, 0)                                         as segment_count
        , {{ amount('p.predictive_analytics_historic_clv') }}                   as historic_clv
        , {{ amount('p.predictive_analytics_predicted_clv') }}                  as predicted_clv
        , {{ amount('p.predictive_analytics_total_clv') }}                      as total_clv
        , p.predictive_analytics_historic_number_of_orders                      as historic_order_count
        , p.predictive_analytics_predicted_number_of_orders                     as predicted_order_count
        , {{ amount('p.predictive_analytics_average_order_value') }}            as average_order_value
        , p.predictive_analytics_average_days_between_orders                    as average_days_between_orders
        , p.predictive_analytics_churn_probability                              as churn_probability
        , cast(p.predictive_analytics_expected_date_of_next_order as date)      as expected_next_order_date
        , p.created                                                             as profile_created_datetime_utc
        , p.updated                                                             as profile_updated_datetime_utc
        , p.last_event_date                                                     as last_event_datetime_utc
        , {{ audit_columns() }}
    from person p
    left join suppression s
        on s.person_id = p.id
    left join membership m
        on m.person_id = p.id
    left join segment_membership sm
        on sm.person_id = p.id

)

select * from final

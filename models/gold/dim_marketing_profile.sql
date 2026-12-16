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

resolved_customer as (

    -- the governed customer each Klaviyo profile resolves to in the identity bridge (-1 unresolved)
    select
          b.source_identity_id                                                  as profile_id
        , b.customer_key
    from {{ ref('bridge_customer_identity') }} b
    where b.source_system = 'Klaviyo'
      and b.is_current_row = 1

),

-- profiles the events carry that the person table has never held or no longer holds
missing_profile as (

    select
          e.profile_id
        , min(e.event_datetime_utc)                                             as first_event_datetime_utc
    from {{ ref('fact_marketing_event') }} e
    left anti join person p
        on p.id = e.profile_id
    where e.profile_id is not null
    group by e.profile_id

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
        , 'Klaviyo'                                                             as source_system
        , p.id                                                                  as profile_id
        , coalesce(rc.customer_key, cast({{ unknown_member_key() }} as bigint)) as customer_key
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
        , p.subscriptions_email_marketing_can_receive_email_marketing           as is_email_marketable
        , p.subscriptions_sms_marketing_consent                                 as sms_marketing_consent
        , p.subscriptions_sms_marketing_timestamp                               as sms_marketing_consent_datetime_utc
        , p.subscriptions_sms_marketing_method                                  as sms_marketing_consent_method
        , p.subscriptions_sms_marketing_can_receive_sms_marketing               as is_sms_marketable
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
        , 'REVOLUTION'                                                          as platform_account
        , false                                                                 as is_source_deleted_flag
        , false                                                                 as is_late_arriving_flag
        , {{ audit_columns() }}
    from person p
    left join suppression s
        on s.person_id = p.id
    left join membership m
        on m.person_id = p.id
    left join segment_membership sm
        on sm.person_id = p.id
    left join resolved_customer rc
        on rc.profile_id = p.id

),

unknown_member as (

    select
          cast({{ unknown_member_key() }} as bigint) as marketing_profile_key
        , 'Klaviyo' as source_system
        , 'UNKNOWN' as profile_id
        , cast({{ unknown_member_key() }} as bigint) as customer_key
        , cast(null as string) as email
        , cast(null as string) as email_domain
        , cast(null as string) as phone_number
        , cast(null as string) as external_id
        , cast(null as string) as customer_code
        , cast(null as string) as studio_id
        , cast(null as string) as first_name
        , cast(null as string) as last_name
        , cast(null as string) as organization
        , cast(null as string) as organization_type
        , cast(null as string) as city
        , cast(null as string) as region
        , cast(null as string) as country
        , cast(null as string) as zip
        , cast(null as string) as timezone
        , cast(null as string) as customer_group
        , cast(null as string) as bigcommerce_customer_group
        , cast(null as string) as loyalty_tier
        , cast(null as string) as salesforce_account_status
        , cast(null as string) as fy27_recital_segment
        , cast(null as string) as buyer_persona
        , cast(null as string) as email_marketing_consent
        , cast(null as timestamp) as email_marketing_consent_datetime_utc
        , cast(null as string) as email_marketing_consent_method
        , cast(null as string) as email_marketing_consent_method_detail
        , cast(null as boolean) as is_email_marketable
        , cast(null as string) as sms_marketing_consent
        , cast(null as timestamp) as sms_marketing_consent_datetime_utc
        , cast(null as string) as sms_marketing_consent_method
        , cast(null as boolean) as is_sms_marketable
        , cast(null as boolean) as is_suppressed
        , cast(null as string) as suppression_reason
        , cast(null as timestamp) as suppression_datetime_utc
        , cast(null as bigint) as list_count
        , cast(null as bigint) as segment_count
        , cast(null as decimal(38,6)) as historic_clv
        , cast(null as decimal(38,6)) as predicted_clv
        , cast(null as decimal(38,6)) as total_clv
        , cast(null as double) as historic_order_count
        , cast(null as double) as predicted_order_count
        , cast(null as decimal(38,6)) as average_order_value
        , cast(null as double) as average_days_between_orders
        , cast(null as double) as churn_probability
        , cast(null as date) as expected_next_order_date
        , cast(null as timestamp) as profile_created_datetime_utc
        , cast(null as timestamp) as profile_updated_datetime_utc
        , cast(null as timestamp) as last_event_datetime_utc
        , cast(null as string) as platform_account
        , false as is_source_deleted_flag
        , false as is_late_arriving_flag
        , current_timestamp() as etl_insert_datetime
        , current_timestamp() as etl_update_datetime

),

inferred_member as (

    select
          u.* except (marketing_profile_key, profile_id, platform_account, is_source_deleted_flag, is_late_arriving_flag, etl_insert_datetime, etl_update_datetime)
        , xxhash64(mp.profile_id) as marketing_profile_key
        , mp.profile_id
        , 'REVOLUTION' as platform_account
        , mp.first_event_datetime_utc < current_timestamp() - interval {{ var('marketing_late_arriving_days') }} days as is_source_deleted_flag
        , mp.first_event_datetime_utc >= current_timestamp() - interval {{ var('marketing_late_arriving_days') }} days as is_late_arriving_flag
        , {{ audit_columns() }}
    from missing_profile mp
    cross join unknown_member u

)

select * from final
union all
select * from unknown_member
union all
select
      i.marketing_profile_key
    , i.source_system
    , i.profile_id
    , i.* except (marketing_profile_key, source_system, profile_id, platform_account, is_source_deleted_flag, is_late_arriving_flag, etl_insert_datetime, etl_update_datetime)
    , i.platform_account
    , i.is_source_deleted_flag
    , i.is_late_arriving_flag
    , i.etl_insert_datetime
    , i.etl_update_datetime
from inferred_member i

{{ config(materialized = 'table') }}

-- One row per GA4 property, with the store, sales channel and Klaviyo account behind it.

with

final as (

    select

          {{ generate_surrogate_key(['upper(trim(s.property_code))']) }} as digital_property_key
        , upper(trim(s.property_code))                                  as property_code
        , trim(s.property_name)                                         as property_name
        , 'GA4'                                                         as source_system
        , nullif(trim(s.ga4_property_id), '')                           as ga4_property_id
        , nullif(trim(s.ga4_stream_id), '')                             as ga4_stream_id
        , nullif(lower(trim(s.raw_schema)), '')                         as raw_schema
        , upper(trim(s.store_code))                                     as store_code
        , coalesce(sc.sales_channel_key, {{ unknown_member_key() }})    as sales_channel_key
        , sc.business_channel                                           as business_line
        , nullif(lower(trim(s.storefront_host)), '')                    as storefront_host
        , upper(trim(s.klaviyo_platform_account))                       as klaviyo_platform_account
        , nullif(trim(s.property_time_zone), '')                        as property_time_zone
        , nullif(upper(trim(s.currency_code)), '')                      as currency_code
        , cast(trim(s.is_ecommerce_instrumented_flag) as boolean)       as is_ecommerce_instrumented_flag
        , cast(trim(s.is_search_instrumented_flag) as boolean)          as is_search_instrumented_flag
        , cast(trim(s.is_consent_mode_flag) as boolean)                 as is_consent_mode_flag
        , cast(trim(s.export_start_date) as date)                       as export_start_date
        , cast(trim(s.reporting_start_date) as date)                    as reporting_start_date
        , cast(nullif(trim(s.capture_warn_threshold), '') as decimal(5,4)) as capture_warn_threshold
        , cast(nullif(trim(s.capture_acceptance_threshold), '') as decimal(5,4)) as capture_acceptance_threshold
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
        , nullif(trim(s.property_notes), '')                            as property_notes
        , 'digital_property'                                            as record_source_table
        , {{ audit_columns() }}

    from {{ ref('digital_property') }} s
    left join {{ ref('dim_sales_channel') }} sc
        on sc.channel_code = upper(trim(s.channel_code))
    where coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') = '9999-12-31'

),

unknown_member as (

    select

          cast({{ unknown_member_key() }} as bigint)                    as digital_property_key
        , 'UNKNOWN'                                                     as property_code
        , 'Unknown'                                                     as property_name
        , 'GA4'                                                         as source_system
        , cast(null as string)                                          as ga4_property_id
        , cast(null as string)                                          as ga4_stream_id
        , cast(null as string)                                          as raw_schema
        , cast(null as string)                                          as store_code
        , cast({{ unknown_member_key() }} as bigint)                    as sales_channel_key
        , cast(null as string)                                          as business_line
        , cast(null as string)                                          as storefront_host
        , cast(null as string)                                          as klaviyo_platform_account
        , cast(null as string)                                          as property_time_zone
        , cast(null as string)                                          as currency_code
        , false                                                         as is_ecommerce_instrumented_flag
        , false                                                         as is_search_instrumented_flag
        , false                                                         as is_consent_mode_flag
        , cast(null as date)                                            as export_start_date
        , cast(null as date)                                            as reporting_start_date
        , cast(null as decimal(5,4))                                    as capture_warn_threshold
        , cast(null as decimal(5,4))                                    as capture_acceptance_threshold
        , date'1900-01-01'                                              as effective_from_date
        , date'9999-12-31'                                              as effective_to_date
        , cast(null as string)                                          as approved_by_role
        , cast(null as date)                                            as approved_date
        , cast(null as string)                                          as property_notes
        , 'digital_property'                                            as record_source_table
        , {{ audit_columns() }}

)

select * from final
union all
select * from unknown_member

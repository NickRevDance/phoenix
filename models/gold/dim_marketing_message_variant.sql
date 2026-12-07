{{ config(materialized = 'table') }}

-- DIM_MARKETING_MESSAGE_VARIANT (EDW-112; DIM_CAMPAIGN spec v1.2, Section 7.5).
-- One row per Klaviyo campaign message, the variant of a send: one per send, two on an A/B send. Flow messages have
-- no variant rows. marketing_message_variant_key = xxhash64(<campaign message id>); marketing_message_key is the
-- parent send's key in dim_marketing_message. The sender address stays here only (a company mailbox).

with

campaign as (

    select c.id
    from {{ ref('silver_klaviyo_campaign') }} c

),

final as (

    select
          {{ generate_surrogate_key(['cm.id']) }}                               as marketing_message_variant_key
        , {{ generate_surrogate_key(['cm.campaign_id']) }}                      as marketing_message_key
        , 'Klaviyo'                                                             as source_system
        , 'REVOLUTION'                                                          as platform_account
        , cm.id                                                                 as klaviyo_campaign_message_id
        , cm.campaign_id                                                        as klaviyo_campaign_id
        , cm.label                                                              as variant_label
        , lower(cm.channel)                                                     as send_channel
        , cm.content_subject                                                    as subject_line
        , cm.content_preview_text                                               as preview_text
        , cm.content_from_label                                                 as from_label
        , cm.content_from_email                                                 as from_email
        , cm.template_id
        , cm.created                                                            as variant_created_datetime_utc
        , cm.updated                                                            as variant_updated_datetime_utc
        , 'silver_klaviyo_campaign_message'                                     as record_source_table
        , {{ audit_columns() }}
    from {{ ref('silver_klaviyo_campaign_message') }} cm
    inner join campaign c
        on c.id = cm.campaign_id

),

unknown_member as (

    select
          cast({{ unknown_member_key() }} as bigint)   as marketing_message_variant_key
        , cast({{ unknown_member_key() }} as bigint)   as marketing_message_key
        , 'Klaviyo'                                    as source_system
        , cast(null as string)                         as platform_account
        , 'UNKNOWN'                                    as klaviyo_campaign_message_id
        , cast(null as string)                         as klaviyo_campaign_id
        , 'Unknown'                                    as variant_label
        , cast(null as string)                         as send_channel
        , cast(null as string)                         as subject_line
        , cast(null as string)                         as preview_text
        , cast(null as string)                         as from_label
        , cast(null as string)                         as from_email
        , cast(null as string)                         as template_id
        , cast(null as timestamp)                      as variant_created_datetime_utc
        , cast(null as timestamp)                      as variant_updated_datetime_utc
        , 'Manual Seed'                                as record_source_table
        , current_timestamp()                          as etl_insert_datetime
        , current_timestamp()                          as etl_update_datetime

)

select * from final
union all
select * from unknown_member
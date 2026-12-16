{{ config(
    materialized = 'incremental',
    unique_key = 'event_id',
    incremental_strategy = 'merge',
    on_schema_change = 'sync_all_columns',
    liquid_clustered_by = ['event_date', 'metric_id'],
    merge_exclude_columns = ['etl_insert_datetime']
) }}

with

event as (

    select e.*
    from {{ ref('silver_klaviyo_event') }} e
    {% if is_incremental() %}
    where e._fivetran_synced > (select max(t.source_synced_datetime) from {{ this }} t)
    {% endif %}

),

metric as (

    select m.*
    from {{ ref('dim_marketing_event_type') }} m

),

flow_message as (

    -- flow message to flow, straight from silver (EDW-112 PR 2): this model can't read dim_marketing_message,
    -- which resolves campaigns through bridge_campaign_platform, and the bridge reads this model's paid UTM values
    select
          fm.id                                                                 as flow_message_id
        , fa.flow_id
    from {{ ref('silver_klaviyo_flow_message') }} fm
    left join {{ ref('silver_klaviyo_flow_action') }} fa
        on fa.id = fm.flow_action_id

),

dim_date as (

    select d.date_key
    from {{ ref('dim_date') }} d

),

resolved as (

    select
          e.*
        , m.metric_name
        , m.integration_name                                                    as metric_integration_name
        , m.message_event_type
        , m.message_channel
        , m.is_conversion_metric
        , from_utc_timestamp(e.datetime, 'America/Chicago')                     as event_datetime_local  -- business date is Central for every account
        , coalesce(cast(e.property_message_variation as string), cast(e._variation as string)) as message_variation_id
        , coalesce(e.campaign_id, e.attributed_campaign_id)                     as credited_campaign_id
        , coalesce(e.flow_message_id, e.attributed_flow_message_id)             as credited_flow_message_id
    from event e
    left join metric m
        on m.metric_id = e.metric_id

),

final as (

    select
          xxhash64(r.id)                                                        as marketing_event_key
        , 'Klaviyo'                                                             as source_system
        , 'REVOLUTION'                                                          as platform_account
        , r.id                                                                  as event_id
        , r.uuid                                                                as event_uuid
        , xxhash64(r.metric_id)                                                 as marketing_event_type_key
        , r.metric_id
        , r.metric_name
        , r.metric_integration_name
        , r.message_event_type
        , coalesce(r.message_channel, lower(cast(r.property_channel as string))) as message_channel
        , coalesce(r.is_conversion_metric, false)                               as is_conversion_event
        , case when r.person_id is null then {{ unknown_member_key() }} else xxhash64(r.person_id) end as marketing_profile_key
        , r.person_id                                                           as profile_id
        , coalesce(dd.date_key, {{ unknown_member_key() }})                     as event_date_key
        , cast(r.event_datetime_local as date)                                  as event_date
        , r.datetime                                                            as event_datetime_utc
        , r.event_datetime_local
        , case
            when r.credited_campaign_id is not null then 'campaign'
            when r.credited_flow_message_id is not null then 'flow'
          end                                                                   as credited_message_type
        -- one key to dim_marketing_message (DIM_CAMPAIGN spec 15.1): the credited send, else the credited flow
        -- message; same values as the old campaign_key and marketing_flow_message_key. The governed campaign is
        -- reached through dim_marketing_message, not stored here, so alias fixes restate without a full refresh.
        , case
            when r.credited_campaign_id is not null then xxhash64(r.credited_campaign_id)
            when r.credited_flow_message_id is not null then xxhash64(r.credited_flow_message_id)
            else {{ unknown_member_key() }}
          end                                                                   as marketing_message_key
        -- variants exist on campaign sends only; a flow variation stays on -1
        , case
            when r.campaign_id is not null and r.message_variation_id is not null then xxhash64(r.message_variation_id)
            else {{ unknown_member_key() }}
          end                                                                   as marketing_message_variant_key
        , r.message_variation_id
        , r.credited_campaign_id                                                as klaviyo_campaign_id
        , r.credited_flow_message_id                                            as flow_message_id
        , case
            when coalesce(r.flow_id, r.attributed_flow_id, fm.flow_id) is not null
            then xxhash64(coalesce(r.flow_id, r.attributed_flow_id, fm.flow_id))
            else {{ unknown_member_key() }}
          end                                                                   as marketing_flow_key
        , coalesce(r.flow_id, r.attributed_flow_id, fm.flow_id)                 as flow_id
        , r.campaign_id is null and r.flow_message_id is null
          and r.attributed_event_id is not null                                 as is_attributed_event
        , r.attributed_event_id
        , {{ amount('try_cast(r.property_value as double)') }}                  as event_value
        , case when r.is_conversion_metric then {{ amount('try_cast(r.property_value as double)') }} end as conversion_value
        , cast(r.property_currency_code as string)                              as currency_code
        , cast(r.property_order_id as string)                                   as d365_sales_order_id
        , case
            when r.metric_integration_name = 'BigCommerce'
             and r.metric_name in ('Placed Order', 'Fulfilled Order', 'Cancelled Order', 'Refunded Order', 'Ordered Product')
            then try_cast(split_part(cast(r.property_event_id as string), ':', 1) as bigint)
          end                                                                   as bigcommerce_order_id
        , cast(r.property_customer_code as string)                              as customer_code
        , cast(r.property_sales_origin as string)                               as sales_origin
        , cast(try_cast(r.property_item_count as double) as int)                as item_count
        , cast(r.property_items as string)                                      as event_items
        , cast(r.property_email_domain as string)                               as email_domain
        , cast(r.property_inbox_provider as string)                             as inbox_provider
        , cast(r.property_bounce_type as string)                                as bounce_type
        , cast(r.property_klaviyo_bounce_category as string)                    as bounce_category
        , coalesce(try_cast(r.property_machine_open as boolean), false)         as is_machine_open
        , coalesce(try_cast(r.property_bot_click as boolean), false)            as is_bot_click
        , cast(r.property_utm_source as string)                                  as utm_source
        , cast(r.property_utm_medium as string)                                  as utm_medium
        , cast(r.property_utm_campaign as string)                                as utm_campaign
        , cast(r.property_utm_content as string)                                 as utm_content
        , cast(r.property_utm_term as string)                                    as utm_term
        , regexp_replace(cast(r.property_url as string),
              '[A-Za-z0-9._%+-]+(@|%(25)*40)[A-Za-z0-9.-]+[.][A-Za-z]{2,}', '[redacted]') as page_url
        , cast(r.property_form_id as string)                                     as form_id
        , cast(r.property_list_id as string)                                     as list_id
        , r._fivetran_synced                                                    as source_synced_datetime
        , 'phoenix_raw.klaviyo_rev.event'                                       as record_source_table
        , {{ audit_columns() }}
    from resolved r
    left join flow_message fm
        on fm.flow_message_id = r.credited_flow_message_id
    left join dim_date dd
        on dd.date_key = cast(date_format(r.event_datetime_local, 'yyyyMMdd') as int)

)

select * from final
{{ config(materialized = 'table') }}

-- Type 2 attributes and SCD2 controls from silver_snapshot_dim_marketing_flow, Type 1 attributes from the
-- current silver_stage_dim_marketing_flow row (a flow that has left the source keeps them as last written).
-- One row per flow version; is_current_row is the reporting filter, v_dim_marketing_flow_current the current view.
-- campaign_key (bridge_campaign_platform), journey_stage (Stage_* tag) and platform_account are Type 1 (EDW-112,
-- DIM_CAMPAIGN spec v1.2 Section 7.8): carried on every version, outside marketing_flow_change_hash, so they write
-- no version.

with flow_versions as (

    select
          snap_f.marketing_flow_key
        , snap_f.source_system
        , snap_f.flow_id
        , snap_f.flow_name
        , snap_f.flow_status
        , snap_f.is_archived
        , snap_f.trigger_type
        , case when stg.marketing_flow_key is not null then stg.send_channel else snap_f.send_channel end                           as send_channel
        , case when stg.marketing_flow_key is not null then stg.message_count else snap_f.message_count end                         as message_count
        , case when stg.marketing_flow_key is not null then stg.tag_names else snap_f.tag_names end                                 as tag_names
        , case when stg.marketing_flow_key is not null then stg.flow_created_datetime_utc else snap_f.flow_created_datetime_utc end as flow_created_datetime_utc
        , case when stg.marketing_flow_key is not null then stg.flow_updated_datetime_utc else snap_f.flow_updated_datetime_utc end as flow_updated_datetime_utc
        , coalesce(bcp.campaign_key, {{ unknown_member_key() }})                                                                   as campaign_key
        , array_min(filter(
            transform(case when stg.marketing_flow_key is not null then stg.tag_names else snap_f.tag_names end,
                      t -> case when startswith(lower(trim(t)), 'stage_') then upper(substr(trim(t), 7)) end),
            x -> x in ('AWARENESS', 'CONSIDERATION', 'ACQUISITION', 'EXPANSION', 'RETENTION', 'LOYALTY')))                     as journey_stage
        , 'REVOLUTION'                                                                                                             as platform_account
        , snap_f.effective_start_datetime
        , snap_f.effective_end_datetime
        , {{ scd2_version_number('snap_f.marketing_flow_key') }} as version_number
        , case
            when lag(snap_f.marketing_flow_change_hash) over w is null then 'Initial load'
            when lag(snap_f.marketing_flow_change_hash) over w = snap_f.marketing_flow_change_hash then 'Returned to source'
            else coalesce(nullif(concat_ws(', '
                , case when not (snap_f.flow_name <=> lag(snap_f.flow_name) over w) then 'flow_name' end
                , case when not (snap_f.flow_status <=> lag(snap_f.flow_status) over w) then 'flow_status' end
                , case when not (snap_f.is_archived <=> lag(snap_f.is_archived) over w) then 'is_archived' end
                , case when not (snap_f.trigger_type <=> lag(snap_f.trigger_type) over w) then 'trigger_type' end
              ), ''), 'Tracked attribute change')
          end as scd_change_reason
        , snap_f.record_source_table
        , snap_f.etl_insert_datetime
        , snap_f.etl_update_datetime
        , snap_f.marketing_flow_change_hash
        , snap_f.row_hash

    from {{ ref('silver_snapshot_dim_marketing_flow') }} snap_f
    left join {{ ref('silver_stage_dim_marketing_flow') }} stg
        on stg.marketing_flow_key = snap_f.marketing_flow_key
    left join {{ ref('bridge_campaign_platform') }} bcp
        on bcp.platform = 'KLAVIYO'
        and bcp.platform_account = 'REVOLUTION'
        and bcp.platform_object_type = 'FLOW'
        and bcp.platform_object_id = snap_f.flow_id

    window w as (partition by snap_f.marketing_flow_key order by snap_f.effective_start_datetime)

),

reserved_members as (

    select
          cast({{ unknown_member_key() }} as bigint)   as marketing_flow_key
        , 'Klaviyo'                                    as source_system
        , 'UNKNOWN'                                    as flow_id
        , 'Unknown'                                    as flow_name
        , cast(null as string)                         as flow_status
        , cast(null as boolean)                        as is_archived
        , cast(null as string)                         as trigger_type
        , cast(null as string)                         as send_channel
        , cast(null as bigint)                         as message_count
        , cast(null as array<string>)                  as tag_names
        , cast(null as timestamp)                      as flow_created_datetime_utc
        , cast(null as timestamp)                      as flow_updated_datetime_utc
        , cast({{ unknown_member_key() }} as bigint)   as campaign_key
        , cast(null as string)                         as journey_stage
        , cast(null as string)                         as platform_account
        , cast(null as timestamp)                      as effective_start_datetime
        , cast(null as timestamp)                      as effective_end_datetime
        , 1                                            as version_number
        , 'Reserved member'                            as scd_change_reason
        , 'Manual Seed'                                as record_source_table
        , current_timestamp()                          as etl_insert_datetime
        , current_timestamp()                          as etl_update_datetime
        , 'Reserved member -- not derived from a hash.' as marketing_flow_change_hash
        , 'RESERVED'                                   as row_hash

),

unioned as (

    select * from flow_versions
    union all
    select * from reserved_members

),

final as (

    select
          u.*
        , {{ scd2_is_current_row() }} as is_current_row
    from unioned u

)

select * from final
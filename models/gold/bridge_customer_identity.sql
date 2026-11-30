{{ config(materialized = 'table') }}

with identity_versions as (

    -- Resolution (Type 2) and SCD2 controls from the snapshot; source
    -- descriptors (Type 1) from the current stage row. An identity that left
    -- the source has no stage row and keeps its last snapshot values.
    select

          snap.customer_identity_key
        , snap.source_system
        , snap.source_identity_type
        , snap.source_identity_id
        , case when stg.customer_identity_key is not null then stg.source_storefront_code else snap.source_storefront_code end as source_storefront_code
        , case when stg.customer_identity_key is not null then stg.source_email_hash else snap.source_email_hash end           as source_email_hash
        , case when stg.customer_identity_key is not null then stg.source_email_domain else snap.source_email_domain end       as source_email_domain
        , case when stg.customer_identity_key is not null then stg.source_status else snap.source_status end                   as source_status
        , case when stg.customer_identity_key is not null then stg.source_created_date else snap.source_created_date end       as source_created_date
        , case when stg.customer_identity_key is not null then stg.is_excluded_email_flag else snap.is_excluded_email_flag end as is_excluded_email_flag

        , snap.master_customer_id
        , snap.customer_key
        , cast(null as bigint) as buyer_key  -- Source once available: DIM_B2B_BUYER (EDW-73) -- Phase 2 per spec, -2 Not Applicable once wired
        , snap.match_method
        , snap.match_confidence
        , snap.match_rule_version
        , snap.match_datetime
        , snap.is_conflict_flag
        , snap.conflict_customer_key
        , snap.unmatched_reason

        , snap.effective_start_datetime
        , snap.effective_end_datetime
        , {{ scd2_version_number('snap.customer_identity_key', 'snap.effective_start_datetime') }} as version_number

        , snap.record_source_table
        , snap.etl_insert_datetime
        , snap.etl_update_datetime
        , snap.identity_change_hash
        , snap.row_hash

        , lag(snap.customer_key) over (partition by snap.customer_identity_key order by snap.effective_start_datetime)  as prior_customer_key
        , lag(snap.match_method) over (partition by snap.customer_identity_key order by snap.effective_start_datetime)  as prior_match_method
        , lag(snap.is_conflict_flag) over (partition by snap.customer_identity_key order by snap.effective_start_datetime) as prior_is_conflict_flag

    from {{ ref('silver_snapshot_bridge_customer_identity') }} snap
    left join {{ ref('silver_stage_bridge_customer_identity') }} stg
        on snap.customer_identity_key = stg.customer_identity_key

),

final as (

    select

          v.customer_identity_key
        , v.source_system
        , v.source_identity_type
        , v.source_identity_id
        , v.source_storefront_code
        , v.source_email_hash
        , v.source_email_domain
        , v.source_status
        , v.source_created_date
        , v.is_excluded_email_flag

        , v.master_customer_id
        , v.customer_key
        , v.buyer_key
        , v.match_method
        , v.match_confidence
        , v.match_rule_version
        , v.match_datetime
        , v.is_conflict_flag
        , v.conflict_customer_key
        , v.unmatched_reason

        , v.effective_start_datetime
        , v.effective_end_datetime
        , v.version_number
        , {{ scd2_is_current_row() }} as is_current_row
        , case
            when v.prior_customer_key is null then 'Initial match'
            when v.prior_customer_key <> v.customer_key then 'Re-matched'
            when v.prior_match_method <> v.match_method then 'Match method changed'
            when v.prior_is_conflict_flag <> v.is_conflict_flag then 'Conflict changed'
            else 'Resolution changed'
          end as scd_change_reason

        , v.record_source_table
        , v.etl_insert_datetime
        , v.etl_update_datetime
        , v.identity_change_hash
        , v.row_hash

    from identity_versions v

)

select * from final

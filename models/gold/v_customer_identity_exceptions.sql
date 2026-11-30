{{ config(materialized = 'view') }}

with exceptions as (

    select b.*
    from {{ ref('v_bridge_customer_identity_current') }} b
    where b.customer_key = {{ unknown_member_key() }}
       or b.is_conflict_flag = 1

),

final as (

    select

          e.customer_identity_key
        , e.source_system
        , e.source_identity_type
        , e.source_identity_id
        , e.source_storefront_code
        , e.source_email_domain
        , e.source_status
        , e.source_created_date
        , e.is_excluded_email_flag
        , e.master_customer_id
        , e.customer_key
        , e.match_method
        , e.match_confidence
        , e.is_conflict_flag
        , e.conflict_customer_key
        , stg.conflict_account_id as conflict_customer_id
        , e.unmatched_reason
        , stg.m3_account_id      as m3_account
        , stg.m4_account_id      as m4_account
        , stg.m4_candidate_count as m4_candidate_count
        , stg.m5_account_id      as m5_account
        , stg.m5_candidate_count as m5_candidate_count
        , case
            when e.is_conflict_flag = 1 then 'Confirm the winning account or add an override'
            when e.unmatched_reason = 'AMBIGUOUS_EMAIL' then 'Pick one of the candidate accounts and add an override'
            when e.unmatched_reason = 'SOURCE_STATUS' then 'None until the Salesforce account is approved'
            when e.unmatched_reason = 'EXCLUDED_EMAIL' then 'Add an override if the account is known'
            else 'Find the account and add an override, or leave unmatched'
          end as suggested_action

    from exceptions e
    left join {{ ref('silver_stage_bridge_customer_identity') }} stg
        on e.customer_identity_key = stg.customer_identity_key

)

select * from final

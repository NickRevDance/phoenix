{{ config(materialized = 'table') }}

-- DIM_CAMPAIGN (EDW-107 spec v1.5; build EDW-112 PR 2). The governed campaign master: one row per
-- Marketing initiative per version, built from the effective-dated register seed (ref_campaign_register),
-- so it needs no silver stage or snapshot (spec 3.1). Type 2 attributes come from each register row; Type 1
-- attributes come from the campaign's current register row and are carried on every version (spec 5).
-- campaign_key = xxhash64(campaign_id), stable across versions (spec 3.9); 0 NO_CAMPAIGN and -1 UNCLASSIFIED
-- are unioned in as literals (spec 3.5). Replaces the interim Klaviyo dim_campaign, whose rows are now
-- dim_marketing_message sends with the same key values.

with

register as (

    select r.*
    from {{ ref('ref_campaign_register') }} r

),

-- the current register row per campaign: the open row, else the latest one
current_row as (

    select *
    from (
        select
              r.*
            , row_number() over (partition by r.campaign_id order by r.is_open_row desc, r.effective_from_date desc) as current_rank
        from register r
    )
    where current_rank = 1

),

versions as (

    select
          r.campaign_key
        , r.campaign_id
        -- Type 2, per version
        , r.campaign_type
        , r.initiative_code
        , r.business_line
        , r.objective
        , r.audience
        , r.is_marketing
        -- Type 1, from the current register row
        , c.campaign_name
        , c.fiscal_year
        , c.primary_brand
        , c.is_always_on
        , c.start_date
        , c.end_date
        -- when reporting treats the campaign as over: the register end date, else its fiscal year end
        , case
            when c.is_always_on then cast(null as date)
            else coalesce(c.end_date, make_date(c.fiscal_year, 6, 30))
          end                                                                   as reporting_end_date
        , c.campaign_status_override
        , c.owner_role
        , c.cost_center
        , c.register_notes
        , c.approved_by_role
        , c.approved_date
        , cast(r.effective_from_date as timestamp)                              as effective_start_datetime
        , case when r.is_open_row = 1 then cast(null as timestamp)
               else cast(r.effective_to_date as timestamp) end                  as effective_end_datetime
        , {{ generate_row_hash([
              "coalesce(cast(r.campaign_type as string), '')"
            , "coalesce(cast(r.initiative_code as string), '')"
            , "coalesce(cast(r.business_line as string), '')"
            , "coalesce(cast(r.objective as string), '')"
            , "coalesce(cast(r.audience as string), '')"
            , "coalesce(cast(r.is_marketing as string), '')"
          ]) }}                                                                 as campaign_change_hash
    from register r
    inner join current_row c
        on c.campaign_id = r.campaign_id

),

numbered as (

    select
          v.*
        , {{ scd2_version_number('v.campaign_id') }}                            as version_number
        , case
            when lag(v.campaign_change_hash) over w is null then 'Initial load'
            else coalesce(nullif(concat_ws(', '
                , case when not (v.campaign_type <=> lag(v.campaign_type) over w) then 'campaign_type' end
                , case when not (v.initiative_code <=> lag(v.initiative_code) over w) then 'initiative_code' end
                , case when not (v.business_line <=> lag(v.business_line) over w) then 'business_line' end
                , case when not (v.objective <=> lag(v.objective) over w) then 'objective' end
                , case when not (v.audience <=> lag(v.audience) over w) then 'audience' end
                , case when not (v.is_marketing <=> lag(v.is_marketing) over w) then 'is_marketing' end
              ), ''), 'Register row with no tracked change')
          end                                                                   as scd_change_reason
    from versions v
    window w as (partition by v.campaign_id order by v.effective_start_datetime)

),

final as (

    select
          n.campaign_key
        , n.campaign_id
        , 'CAMPAIGN_REGISTER'                                                   as source_system
        , n.campaign_name
        , n.campaign_type
        , n.initiative_code
        , n.fiscal_year
        , n.business_line
        , n.primary_brand
        , n.objective
        , n.audience
        , n.is_marketing
        , n.is_always_on
        , n.start_date
        , n.end_date
        , coalesce(cast(date_format(n.start_date, 'yyyyMMdd') as int), {{ unknown_member_key() }}) as start_date_key
        , coalesce(cast(date_format(n.end_date, 'yyyyMMdd') as int), {{ unknown_member_key() }})   as end_date_key
        , n.reporting_end_date
        , coalesce(cast(date_format(n.reporting_end_date, 'yyyyMMdd') as int), {{ unknown_member_key() }}) as reporting_end_date_key
        -- from the dates as of the build date, unless the register overrides it (spec 6)
        , case
            when n.campaign_status_override is not null then n.campaign_status_override
            when n.is_always_on then 'ACTIVE'
            when n.start_date > current_date() then 'PLANNED'
            when n.reporting_end_date < current_date() then 'COMPLETED'
            else 'ACTIVE'
          end                                                                   as campaign_status
        , n.campaign_status_override
        , n.owner_role
        , n.cost_center
        , n.register_notes
        , n.approved_by_role
        , n.approved_date
        , n.effective_start_datetime
        , n.effective_end_datetime
        , {{ scd2_is_current_row('n.version_number', 'n.effective_end_datetime') }} as is_current_row
        , n.version_number
        , n.scd_change_reason
        , 'ref_campaign_register'                                               as record_source_table
        , {{ audit_columns() }}
        , n.campaign_change_hash
    from numbered n

),

reserved as (

    select
          cast({{ default_member_key() }} as bigint)   as campaign_key
        , 'NO_CAMPAIGN'                                as campaign_id
        , 'Manual Seed'                                as source_system
        , 'No campaign'                                as campaign_name
        , 'NOT_APPLICABLE'                             as campaign_type
        , 'NOT_APPLICABLE'                             as initiative_code
        , cast(null as int)                            as fiscal_year
        , 'NOT_APPLICABLE'                             as business_line
        , cast(null as string)                         as primary_brand
        , 'NOT_SET'                                    as objective
        , 'NOT_SET'                                    as audience
        , false                                        as is_marketing
        , false                                        as is_always_on
        , cast(null as date)                           as start_date
        , cast(null as date)                           as end_date
        , {{ unknown_member_key() }}                   as start_date_key
        , {{ unknown_member_key() }}                   as end_date_key
        , cast(null as date)                           as reporting_end_date
        , {{ unknown_member_key() }}                   as reporting_end_date_key
        , 'NOT_APPLICABLE'                             as campaign_status
        , cast(null as string)                         as campaign_status_override
        , 'Reserved member'                            as owner_role
        , cast(null as string)                         as cost_center
        , 'Activity that has no campaign'              as register_notes
        , cast(null as string)                         as approved_by_role
        , cast(null as date)                           as approved_date
        , cast(null as timestamp)                      as effective_start_datetime
        , cast(null as timestamp)                      as effective_end_datetime
        , 1                                            as is_current_row
        , 1                                            as version_number
        , 'Reserved member'                            as scd_change_reason
        , 'Manual Seed'                                as record_source_table
        , {{ audit_columns() }}
        , 'RESERVED'                                   as campaign_change_hash

    union all

    select
          cast({{ unknown_member_key() }} as bigint)   as campaign_key
        , 'UNCLASSIFIED'                               as campaign_id
        , 'Manual Seed'                                as source_system
        , 'Unclassified'                               as campaign_name
        , 'UNKNOWN'                                    as campaign_type
        , 'UNKNOWN'                                    as initiative_code
        , cast(null as int)                            as fiscal_year
        , 'UNKNOWN'                                    as business_line
        , cast(null as string)                         as primary_brand
        , 'NOT_SET'                                    as objective
        , 'NOT_SET'                                    as audience
        , false                                        as is_marketing
        , false                                        as is_always_on
        , cast(null as date)                           as start_date
        , cast(null as date)                           as end_date
        , {{ unknown_member_key() }}                   as start_date_key
        , {{ unknown_member_key() }}                   as end_date_key
        , cast(null as date)                           as reporting_end_date
        , {{ unknown_member_key() }}                   as reporting_end_date_key
        , 'UNKNOWN'                                    as campaign_status
        , cast(null as string)                         as campaign_status_override
        , 'Reserved member'                            as owner_role
        , cast(null as string)                         as cost_center
        , 'A platform object that resolves to no register row'  as register_notes
        , cast(null as string)                         as approved_by_role
        , cast(null as date)                           as approved_date
        , cast(null as timestamp)                      as effective_start_datetime
        , cast(null as timestamp)                      as effective_end_datetime
        , 1                                            as is_current_row
        , 1                                            as version_number
        , 'Reserved member'                            as scd_change_reason
        , 'Manual Seed'                                as record_source_table
        , {{ audit_columns() }}
        , 'RESERVED'                                   as campaign_change_hash

)

select * from final
union all
select * from reserved
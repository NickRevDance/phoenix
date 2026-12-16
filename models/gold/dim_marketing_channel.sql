{{ config(materialized = 'table') }}

-- Marketing outreach channel, seed-backed (EDW-113). Not DIM_SALES_CHANNEL, which is where the order was placed.

with

final as (

    select

          {{ generate_surrogate_key(['upper(trim(s.marketing_channel_code))']) }} as marketing_channel_key
        , upper(trim(s.marketing_channel_code))                         as marketing_channel_code
        , 'Manual Seed'                                                 as source_system
        , trim(s.marketing_channel_name)                                as marketing_channel_name
        , upper(trim(s.channel_group))                                  as channel_group
        , cast(trim(s.is_paid) as boolean)                              as is_paid
        , cast(trim(s.sort_order) as int)                               as sort_order
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
        , {{ audit_columns() }}

    from {{ ref('marketing_channel') }} s
    where coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') = '9999-12-31'

),

unknown_member as (

    select

          cast({{ unknown_member_key() }} as bigint)                    as marketing_channel_key
        , 'UNKNOWN'                                                     as marketing_channel_code
        , 'Manual Seed'                                                 as source_system
        , 'Unknown'                                                     as marketing_channel_name
        , 'UNKNOWN'                                                     as channel_group
        , false                                                         as is_paid
        , 999                                                           as sort_order
        , date'1900-01-01'                                              as effective_from_date
        , date'9999-12-31'                                              as effective_to_date
        , cast(null as string)                                          as approved_by_role
        , cast(null as date)                                            as approved_date
        , {{ audit_columns() }}

)

select * from final
union all
select * from unknown_member

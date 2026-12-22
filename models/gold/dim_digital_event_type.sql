{{ config(materialized = 'table') }}

-- Governed digital event types. What a platform sends is mapped to a type in ref_digital_event_name_map.

with

final as (

    select

          {{ generate_surrogate_key(['upper(trim(s.digital_event_type_code))']) }} as digital_event_type_key
        , upper(trim(s.digital_event_type_code))                        as digital_event_type_code
        , trim(s.digital_event_type_name)                               as digital_event_type_name
        , upper(trim(s.event_group))                                    as event_group
        , nullif(upper(trim(s.funnel_stage)), '')                       as funnel_stage
        , cast(nullif(trim(s.funnel_stage_order), '') as int)           as funnel_stage_order
        , cast(trim(s.is_ecommerce_event_flag) as boolean)              as is_ecommerce_event_flag
        , cast(trim(s.sort_order) as int)                               as sort_order
        , cast(trim(s.effective_from_date) as date)                     as effective_from_date
        , cast(coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') as date) as effective_to_date
        , trim(s.approved_by_role)                                      as approved_by_role
        , cast(nullif(trim(s.approved_date), '') as date)               as approved_date
        , nullif(trim(s.event_type_notes), '')                          as event_type_notes
        , 'digital_event_type'                                          as record_source_table
        , {{ audit_columns() }}

    from {{ ref('digital_event_type') }} s
    where coalesce(nullif(trim(s.effective_to_date), ''), '9999-12-31') = '9999-12-31'

),

unknown_member as (

    select

          cast({{ unknown_member_key() }} as bigint)                    as digital_event_type_key
        , 'UNCLASSIFIED'                                                as digital_event_type_code
        , 'Unclassified'                                                as digital_event_type_name
        , 'OTHER'                                                       as event_group
        , cast(null as string)                                          as funnel_stage
        , cast(null as int)                                             as funnel_stage_order
        , false                                                         as is_ecommerce_event_flag
        , 999                                                           as sort_order
        , date'1900-01-01'                                              as effective_from_date
        , date'9999-12-31'                                              as effective_to_date
        , cast(null as string)                                          as approved_by_role
        , cast(null as date)                                            as approved_date
        , cast(null as string)                                          as event_type_notes
        , 'digital_event_type'                                          as record_source_table
        , {{ audit_columns() }}

)

select * from final
union all
select * from unknown_member

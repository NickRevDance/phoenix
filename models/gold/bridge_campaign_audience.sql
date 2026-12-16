with

campaign_list as (

    select cl.*
    from {{ ref('silver_klaviyo_campaign_list') }} cl

),

audience as (

    select
          a.audience_key
        , a.audience_id
        , a.audience_type
    from {{ ref('dim_audience') }} a
    where a.audience_key <> {{ unknown_member_key() }}

),

final as (

    select
          xxhash64(cl.campaign_id, cl.list_id, cl.list_included_or_excluded)   as campaign_audience_key
        , 'Klaviyo'                                                             as source_system
        -- the Klaviyo send: dim_marketing_message key (DIM_CAMPAIGN spec 15.2), same values as the old campaign_key
        , xxhash64(cl.campaign_id)                                              as marketing_message_key
        , cl.campaign_id                                                        as klaviyo_campaign_id
        -- audiences deleted in Klaviyo before the sync captured them land on the unknown member
        , coalesce(a.audience_key, {{ unknown_member_key() }})                  as audience_key
        , cl.list_id                                                            as audience_id
        , a.audience_type
        , cl.list_included_or_excluded                                          as inclusion_type
        , a.audience_key is not null                                            as is_audience_known
        , {{ audit_columns() }}
    from campaign_list cl
    left join audience a
        on a.audience_id = cl.list_id

)

select * from final
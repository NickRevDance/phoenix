{{ config(materialized = 'view') }}

-- One row per person, message and event (EDW-113): the MESSAGE metrics and the conversion metric. Not a Power BI
-- target; report from fact_message_performance_daily and the attribution object.

with

event as (

    select
          e.*
        , t.event_category
        , t.marketing_channel_key                                               as event_channel_key
    from {{ ref('fact_marketing_event') }} e
    inner join {{ ref('dim_marketing_event_type') }} t
        on t.marketing_event_type_key = e.marketing_event_type_key
    where t.event_category = 'MESSAGE'
       or t.is_conversion_metric

),

message as (

    select
          m.marketing_message_key
        , m.campaign_key
        , ch.marketing_channel_key
    from {{ ref('dim_marketing_message') }} m
    left join {{ ref('dim_marketing_channel') }} ch
        on ch.marketing_channel_code = upper(m.send_channel)

),

-- the interaction Klaviyo credited a conversion to
credited_interaction as (

    select
          i.event_id
        , i.marketing_message_variant_key
    from {{ ref('fact_marketing_event') }} i

),

d365_order as (

    select
          o.order_id
        , min_by(o.customer_key, o.order_line_number)                           as customer_key
    from {{ ref('fact_orders_returns') }} o
    where not o.is_return_flag
    group by o.order_id

),

customer as (

    select
          c.customer_key
        , c.customer_type
    from {{ ref('dim_customer') }} c
    where c.version_number = 1

)

select
      e.marketing_event_key
    , e.event_id
    , e.source_system
    , e.platform_account
    , case when e.is_conversion_event then 'CONVERSION' else 'MESSAGE_EVENT' end as touch_type
    , e.marketing_event_type_key
    , e.metric_name
    , e.message_event_type
    , e.marketing_message_key
    , case
        when e.is_conversion_event then coalesce(ci.marketing_message_variant_key, {{ unknown_member_key() }})
        else e.marketing_message_variant_key
      end                                                                       as marketing_message_variant_key
    , coalesce(m.campaign_key, {{ unknown_member_key() }})                      as campaign_key
    , coalesce(case when e.is_conversion_event then m.marketing_channel_key else e.event_channel_key end,
               {{ unknown_member_key() }})                                      as marketing_channel_key
    , e.marketing_profile_key
    , coalesce(case when e.is_conversion_event then o.customer_key else p.customer_key end,
               {{ unknown_member_key() }})                                      as customer_key
    , e.event_date_key
    , e.event_date
    , e.event_datetime_utc
    , case when e.platform_account = '2D4' then 'DTC' else 'B2B' end            as business_line
    , c.customer_type                                                           as recipient_customer_type
    , e.is_machine_open
    , e.is_bot_click
    , coalesce(e.message_event_type in ('opened', 'clicked') and not e.is_machine_open
               and not (e.message_event_type = 'clicked' and e.is_bot_click), false) as is_human_interaction
    , case when e.message_event_type = 'clicked' then
        nullif(lower(regexp_replace(split(trim(e.page_url), '[?#]')[0], '^[A-Za-z]+://', '')), '')
      end                                                                       as clicked_url_normalized
    , e.bounce_type
    , e.bounce_category
    , e.inbox_provider
    , case when e.is_conversion_event then nullif(trim(e.d365_sales_order_id), '') end as d365_sales_order_id
    , case when e.is_conversion_event then e.is_attributed_event end            as is_attributed_event
    , case when e.is_conversion_event then e.attributed_event_id end            as attributed_event_id
    , e.conversion_value                                                        as klaviyo_claimed_value
    , e.source_synced_datetime
from event e
left join message m
    on m.marketing_message_key = e.marketing_message_key
left join credited_interaction ci
    on e.is_conversion_event
    and ci.event_id = e.attributed_event_id
left join {{ ref('dim_marketing_profile') }} p
    on p.marketing_profile_key = e.marketing_profile_key
left join d365_order o
    on e.is_conversion_event
    and o.order_id = nullif(trim(e.d365_sales_order_id), '')
left join customer c
    on c.customer_key = p.customer_key
    and p.customer_key <> {{ unknown_member_key() }}

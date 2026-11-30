with

metric as (

    select m.*
    from {{ ref('silver_klaviyo_metric') }} m

),

final as (

    select
          xxhash64(m.id)                                                        as marketing_event_type_key
        , 'klaviyo'                                                             as source_system
        , m.id                                                                  as metric_id
        , m.name                                                                as metric_name
        , m.integration_name
        , m.integration_category
        , case
            when m.name in ('Received Email', 'Received Text Message', 'Received Push', 'Received WhatsApp') then 'received'
            when m.name in ('Opened Email', 'Opened Push', 'Opened WhatsApp')                              then 'opened'
            when m.name in ('Clicked Email', 'Clicked Text Message', 'Clicked WhatsApp')                   then 'clicked'
            when m.name in ('Bounced Email', 'Bounced Push')                                               then 'bounced'
            when m.name in ('Dropped Email', 'Failed to Deliver Text Message')                             then 'failed'
            when m.name = 'Skipped Send'                                                                   then 'skipped'
            when m.name in ('Unsubscribed from Email Marketing', 'Unsubscribed from Text Messaging Marketing') then 'unsubscribed'
            when m.name = 'Marked Email as Spam'                                                           then 'spam_complaint'
          end                                                                   as message_event_type
        , case
            when m.name like '%Email%' or m.name = 'Skipped Send'                then 'email'
            when m.name like '%Text Message%'                                   then 'sms'
            when m.name like '%Push%'                                           then 'push'
            when m.name like '%WhatsApp%'                                       then 'whatsapp'
          end                                                                   as message_channel
        , m.id = '{{ var("klaviyo_conversion_metric_id") }}'                    as is_conversion_metric
        , m.created                                                             as metric_created_datetime_utc
        , m.updated                                                             as metric_updated_datetime_utc
        , {{ audit_columns() }}
    from metric m

)

select * from final

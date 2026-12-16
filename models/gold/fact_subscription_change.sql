{{ config(materialized = 'table') }}

-- One row per Klaviyo consent, suppression or list membership event (EDW-113), from mid-2021, rebuilt nightly.
-- change_scope keeps the two apart: a list join is membership, not consent.

with

event as (

    select
          e.event_id
        , e.metric_name
        , e.platform_account
        , e.profile_id
        , e.marketing_profile_key
        , e.marketing_message_key
        , e.list_id
        , e.event_date
        , e.event_date_key
        , e.event_datetime_utc
        , t.event_category
        , e.message_event_type
    from {{ ref('fact_marketing_event') }} e
    inner join {{ ref('dim_marketing_event_type') }} t
        on t.marketing_event_type_key = e.marketing_event_type_key
    where t.event_category = 'SUBSCRIPTION'
       or (t.event_category = 'MESSAGE' and e.message_event_type in ('unsubscribed', 'spam_complaint'))

),

metric_change as (

    select
          lower(v.metric_name)                                                  as metric_name
        , v.change_scope
        , v.change_type
        , v.change_reason
        , v.consent_purpose
        , v.marketing_channel_code
    from values
          ('Subscribed to List', 'LIST', 'SUBSCRIBED', 'USER', null, null)
        , ('Unsubscribed from List', 'LIST', 'UNSUBSCRIBED', 'USER', null, null)
        , ('Subscribed to Newsletter', 'CHANNEL', 'SUBSCRIBED', 'USER', 'MARKETING', 'EMAIL')
        , ('Subscribed to Email Marketing', 'CHANNEL', 'SUBSCRIBED', 'USER', 'MARKETING', 'EMAIL')
        , ('Unsubscribed from Email Marketing', 'CHANNEL', 'UNSUBSCRIBED', 'USER', 'MARKETING', 'EMAIL')
        , ('Updated Email Preferences', 'CHANNEL', 'PREFERENCES_UPDATED', 'USER', 'MARKETING', 'EMAIL')
        , ('Manually Suppressed from Email Marketing', 'CHANNEL', 'SUPPRESSED', 'MANUAL', 'MARKETING', 'EMAIL')
        , ('Manually Unsuppressed from Email Marketing', 'CHANNEL', 'UNSUPPRESSED', 'MANUAL', 'MARKETING', 'EMAIL')
        , ('Bounce suppression added', 'CHANNEL', 'SUPPRESSED', 'BOUNCE', 'MARKETING', 'EMAIL')
        , ('Bounce suppression removed', 'CHANNEL', 'UNSUPPRESSED', 'BOUNCE', 'MARKETING', 'EMAIL')
        , ('Invalid Email suppression added', 'CHANNEL', 'SUPPRESSED', 'INVALID_EMAIL', 'MARKETING', 'EMAIL')
        , ('Marked Email as Spam', 'CHANNEL', 'SUPPRESSED', 'SPAM_COMPLAINT', 'MARKETING', 'EMAIL')
        , ('Subscribed to Text Messaging Marketing', 'CHANNEL', 'SUBSCRIBED', 'USER', 'MARKETING', 'SMS')
        , ('Unsubscribed from Text Messaging Marketing', 'CHANNEL', 'UNSUBSCRIBED', 'USER', 'MARKETING', 'SMS')
        , ('Subscribed to Text Messaging Transactional', 'CHANNEL', 'SUBSCRIBED', 'USER', 'TRANSACTIONAL', 'SMS')
        , ('Unsubscribed from Text Messaging Transactional', 'CHANNEL', 'UNSUBSCRIBED', 'USER', 'TRANSACTIONAL', 'SMS')
        as v(metric_name, change_scope, change_type, change_reason, consent_purpose, marketing_channel_code)

),

list_audience as (

    select
          a.audience_key
        , a.audience_id
    from {{ ref('dim_audience') }} a
    where a.audience_type = 'list'

),

final as (

    select
          {{ generate_surrogate_key(['e.event_id']) }}                          as subscription_change_key
        , 'Klaviyo'                                                             as source_system
        , e.platform_account
        , e.marketing_profile_key
        , coalesce(p.customer_key, {{ unknown_member_key() }})                  as customer_key
        , coalesce(ch.marketing_channel_key, {{ unknown_member_key() }})        as marketing_channel_key
        , c.change_scope
        , c.change_type
        , c.change_reason
        , c.consent_purpose
        , case when c.change_scope = 'LIST' then coalesce(a.audience_key, {{ unknown_member_key() }})
               else cast({{ unknown_member_key() }} as bigint) end              as audience_key
        , case when e.event_category = 'MESSAGE' then e.marketing_message_key
               else cast({{ unknown_member_key() }} as bigint) end              as marketing_message_key
        , e.metric_name
        , e.event_date_key
        , e.event_date
        , e.event_datetime_utc
        , 'fact_marketing_event'                                                as record_source_table
        , {{ audit_columns() }}
    from event e
    left join metric_change c
        on c.metric_name = lower(trim(e.metric_name))
    left join {{ ref('dim_marketing_channel') }} ch
        on ch.marketing_channel_code = c.marketing_channel_code
    left join {{ ref('dim_marketing_profile') }} p
        on p.marketing_profile_key = e.marketing_profile_key
    left join list_audience a
        on a.audience_id = e.list_id

)

select * from final

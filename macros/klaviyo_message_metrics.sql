{% macro klaviyo_message_counts(f) %}
{#-
    Klaviyo message performance counts over fact_klaviyo_event rows (alias f), for use in a GROUP BY.
    Matches Klaviyo's definitions: recipients = Received + Bounced events; bounces are events, not profiles;
    delivered = recipients less bounces (= Received); opens/clicks/conversions are unique profiles. Human opens/clicks drop Apple MPP machine opens and bot clicks.
-#}
          count_if({{ f }}.message_event_type in ('received', 'bounced'))                                           as recipients
        , count_if({{ f }}.message_event_type = 'bounced')                                                            as bounces
        , count_if({{ f }}.message_event_type = 'bounced' and {{ f }}.bounce_type = 'Hard')                           as hard_bounces
        , count_if({{ f }}.message_event_type = 'failed')                                                            as failed
        , count_if({{ f }}.message_event_type = 'skipped')                                                           as skipped
        , count(distinct case when {{ f }}.message_event_type = 'opened' then {{ f }}.profile_id end)                as opens_unique
        , count(distinct case when {{ f }}.message_event_type = 'opened' and not {{ f }}.is_machine_open then {{ f }}.profile_id end) as human_opens_unique
        , count_if({{ f }}.message_event_type = 'opened')                                                            as opens
        , count(distinct case when {{ f }}.message_event_type = 'clicked' then {{ f }}.profile_id end)               as clicks_unique
        , count(distinct case when {{ f }}.message_event_type = 'clicked' and not {{ f }}.is_bot_click then {{ f }}.profile_id end) as human_clicks_unique
        , count_if({{ f }}.message_event_type = 'clicked')                                                           as clicks
        , count(distinct case when {{ f }}.message_event_type = 'unsubscribed' then {{ f }}.profile_id end)          as unsubscribes
        , count(distinct case when {{ f }}.message_event_type = 'spam_complaint' then {{ f }}.profile_id end)        as spam_complaints
        , count_if({{ f }}.is_conversion_event)                                                                       as conversions
        , count(distinct case when {{ f }}.is_conversion_event then {{ f }}.profile_id end)                          as conversion_uniques
        , {{ amount('coalesce(sum(' ~ f ~ '.conversion_value), 0)') }}                                               as conversion_value
{%- endmacro %}

{% macro klaviyo_message_rates(m) %}
{#- Rates over the counts from klaviyo_message_counts (alias m). Denominators follow Klaviyo's reporting. -#}
          {{ m }}.recipients - {{ m }}.bounces                                                                        as delivered
        , cast(try_divide({{ m }}.recipients - {{ m }}.bounces, {{ m }}.recipients) as decimal(18,6))                 as delivery_rate
        , cast(try_divide({{ m }}.opens_unique, {{ m }}.recipients - {{ m }}.bounces) as decimal(18,6))               as open_rate
        , cast(try_divide({{ m }}.human_opens_unique, {{ m }}.recipients - {{ m }}.bounces) as decimal(18,6))         as human_open_rate
        , cast(try_divide({{ m }}.clicks_unique, {{ m }}.recipients - {{ m }}.bounces) as decimal(18,6))              as click_rate
        , cast(try_divide({{ m }}.clicks_unique, {{ m }}.opens_unique) as decimal(18,6))                              as click_to_open_rate
        , cast(try_divide({{ m }}.bounces, {{ m }}.recipients) as decimal(18,6))                                      as bounce_rate
        , cast(try_divide({{ m }}.failed + {{ m }}.bounces, {{ m }}.recipients + {{ m }}.failed) as decimal(18,6))   as bounced_or_failed_rate
        , cast(try_divide({{ m }}.unsubscribes, {{ m }}.recipients - {{ m }}.bounces) as decimal(18,6))               as unsubscribe_rate
        , cast(try_divide({{ m }}.spam_complaints, {{ m }}.recipients - {{ m }}.bounces) as decimal(18,6))            as spam_complaint_rate
        , cast(try_divide({{ m }}.conversion_uniques, {{ m }}.recipients - {{ m }}.bounces) as decimal(18,6))         as conversion_rate
        , {{ amount('try_divide(' ~ m ~ '.conversion_value, ' ~ m ~ '.recipients)') }}                              as revenue_per_recipient
        , {{ amount('try_divide(' ~ m ~ '.conversion_value, ' ~ m ~ '.conversions)') }}                             as average_order_value
{%- endmacro %}

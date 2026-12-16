{{ config(severity = 'warn') }}

-- EDW-113: a metric that has events and no row in the marketing_event_category seed. Metrics Klaviyo defines but has
-- never recorded an event on stay UNCLASSIFIED without a warning.

select
      t.metric_id
    , t.metric_name
    , t.integration_name
    , count(*)                  as event_count
from {{ ref('fact_marketing_event') }} e
inner join {{ ref('dim_marketing_event_type') }} t
    on t.marketing_event_type_key = e.marketing_event_type_key
where t.event_category = 'UNCLASSIFIED'
group by t.metric_id, t.metric_name, t.integration_name

{{ config(severity = 'warn') }}

-- GA4 purchase events with a blank transaction id. They get no fact_digital_order row.

select
      e.digital_event_key
    , e.platform_account
    , e.event_date
from {{ ref('fact_digital_event') }} e
where e.source_system = 'GA4'
  and e.digital_event_type_code = 'PURCHASE'
  and e.ga4_transaction_id is null

{{ config(severity = 'warn') }}

-- EDW-223 (D55): an event on a campaign send that carries a variation id and still reads -1 on the variant key.
-- Flow variations are on -1 by design and are left out.

select
      e.marketing_message_key
    , e.message_variation_id
    , count(*)                                                                  as event_rows
from {{ ref('fact_marketing_event') }} e
inner join {{ ref('dim_marketing_message') }} m
    on m.marketing_message_key = e.marketing_message_key
where m.message_type = 'SEND'
  and e.message_variation_id is not null
  and e.marketing_message_variant_key = {{ unknown_member_key() }}
group by e.marketing_message_key, e.message_variation_id
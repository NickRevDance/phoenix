{{ config(severity = 'warn') }}

-- Every session key on the event fact has one session row, and every session row has events.

with

event_session as (

    select distinct e.digital_session_key
    from {{ ref('fact_digital_event') }} e
    where e.digital_session_key <> {{ unknown_member_key() }}

)

select
      e.digital_session_key as event_session_key
    , s.digital_session_key as session_key
from event_session e
full outer join {{ ref('fact_digital_session') }} s
    on s.digital_session_key = e.digital_session_key
where e.digital_session_key is null
   or s.digital_session_key is null

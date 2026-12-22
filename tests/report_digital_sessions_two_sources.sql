{{ config(severity = 'warn', warn_if = '>1000000000') }}

-- Reported, never a warning: sessions whose events carry more than one session source. The session takes the first.

select
      s.property_code
    , s.digital_session_key
    , s.session_source_count
from {{ ref('silver_stage_ga4_session') }} s
where s.session_source_count > 1

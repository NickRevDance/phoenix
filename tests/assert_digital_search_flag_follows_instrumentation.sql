{{ config(severity = 'warn') }}

-- The session search flag is NULL exactly when the property sends no search event.

select
      s.platform_account
    , count(*)                                  as sessions
from {{ ref('fact_digital_session') }} s
inner join {{ ref('dim_digital_property') }} p
    on p.digital_property_key = s.digital_property_key
where (s.has_search_flag is null) = p.is_search_instrumented_flag
group by s.platform_account

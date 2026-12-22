{{ config(severity = 'warn') }}

-- The digital_property seed and var ga4_properties list the same properties, and each one has events in silver.

with

silver_property as (

    select distinct e.property_code
    from {{ ref('silver_ga4_events') }} e

),

seed_property as (

    select p.property_code
    from {{ ref('dim_digital_property') }} p
    where p.digital_property_key <> {{ unknown_member_key() }}

)

select
      s.property_code as silver_property_code
    , p.property_code as seed_property_code
from silver_property s
full outer join seed_property p
    on p.property_code = s.property_code
where s.property_code is null
   or p.property_code is null

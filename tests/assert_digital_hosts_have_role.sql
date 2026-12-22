{{ config(severity = 'warn') }}

-- Hosts with no digital_property_host row. They read PREVIEW until one is added.

select
      p.property_code
    , p.page_host
    , count(*)                                  as pages
from {{ ref('silver_stage_digital_page') }} p
where not p.is_host_mapped
group by p.property_code, p.page_host

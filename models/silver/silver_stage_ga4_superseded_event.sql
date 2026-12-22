{{ config(materialized = 'table') }}

-- Raw rows a later export of the same event replaced; silver_ga4_events leaves them out. The export has no load
-- timestamp, so the Delta commit that landed a row sets the order. Reads the source, not bronze: Databricks can't
-- resolve _metadata under the array and struct reads silver_ga4_events makes, so it is read here on scalar columns only.

with

raw_version as (
{% for prop in var('ga4_properties') %}
    select
          '{{ prop | upper }}'                                                  as property_code
        , s._databricks_row_hash
        , s.user_pseudo_id
        , s.event_timestamp
        , s.event_name
        , s.batch_page_id
        , s.batch_ordering_id
        , s.batch_event_index
        , max(s._metadata.row_commit_version)                                   as last_commit_version
    from {{ source('ga4_' ~ prop, 'events') }} s
    group by
          s._databricks_row_hash
        , s.user_pseudo_id
        , s.event_timestamp
        , s.event_name
        , s.batch_page_id
        , s.batch_ordering_id
        , s.batch_event_index
    {%- if not loop.last %}
    union all
    {%- endif %}
{% endfor %}
),

ranked as (

    select
          r.property_code
        , r._databricks_row_hash
        , r.last_commit_version
        , row_number() over (
              partition by r.property_code, r.user_pseudo_id, r.event_timestamp, r.event_name, r.batch_page_id,
                           r.batch_ordering_id, r.batch_event_index
              order by r.last_commit_version desc, r._databricks_row_hash
          )                                                                     as version_rank
    from raw_version r

)

select
      k.property_code
    , k._databricks_row_hash
    , k.last_commit_version
    , {{ audit_columns() }}
from ranked k
where k.version_rank > 1

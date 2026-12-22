{{ config(severity = 'error') }}

-- No email-shaped value reaches the digital objects. Returns column names and counts only, since failures are stored.

{%- set checks = [
    ('fact_digital_event', ['page_path', 'search_term', 'link_domain', 'source_item_id', 'item_list_name']),
    ('fact_digital_session', ['landing_page_path', 'session_source', 'session_medium', 'session_campaign_value', 'session_content', 'session_term']),
    ('dim_digital_traffic_source', ['source', 'medium', 'campaign_value', 'campaign_value_display'])
] %}

{% for model_name, columns in checks %}
{%- set outer_loop = loop %}
{%- for c in columns %}
select
      '{{ model_name }}.{{ c }}' as column_name
    , count(*)                   as failing_rows
from {{ ref(model_name) }} m
where m.{{ c }} rlike {{ email_pattern() }}
having count(*) > 0
{% if not (outer_loop.last and loop.last) %}union all{% endif %}
{% endfor %}
{%- endfor %}

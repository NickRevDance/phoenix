{% macro ga4_event_param(key, value_type='string', params='event_params') %}
{#-
    One value from GA4's event_params array; NULL when the event has no such key.
    value_type: string or int read that field alone; number is a double from any numeric field;
    text is a string from any field, for keys GA4 sends under more than one type.
-#}
{%- set v = "try_element_at(filter(" ~ params ~ ", p -> p.key = '" ~ key ~ "'), 1).value" -%}
{%- if value_type == 'number' -%}
coalesce({{ v }}.double_value, {{ v }}.float_value, cast({{ v }}.int_value as double))
{%- elif value_type == 'text' -%}
coalesce({{ v }}.string_value, cast({{ v }}.int_value as string), cast({{ v }}.double_value as string), cast({{ v }}.float_value as string))
{%- elif value_type in ('string', 'int') -%}
{{ v }}.{{ value_type }}_value
{%- else -%}
{{ exceptions.raise_compiler_error("ga4_event_param: unknown value_type '" ~ value_type ~ "'") }}
{%- endif -%}
{%- endmacro %}

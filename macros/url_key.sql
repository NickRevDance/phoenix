{% macro url_key(expression) %}
{#-
    Normalised storefront path used as a join key (BigCommerce catalogue, GA4 landing pages):
    trimmed, lower-case, everything from the first ? or # removed, exactly one trailing slash.
    NULL when the path is blank.
-#}
case
    when nullif(trim({{ expression }}), '') is null then null
    else concat(regexp_replace(lower(split(trim({{ expression }}), '[?#]')[0]), '/+$', ''), '/')
end
{%- endmacro %}

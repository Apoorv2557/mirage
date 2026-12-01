# storage/sql.jq — SQL escaping and quoting helpers for SQLite persistence
# Rules: Single quotes doubled; null becomes NULL.

def sql_str:
    if . == null or . == "" then "NULL"
    else "'" + (tostring | gsub("'"; "''")) + "'"
    end;

def sql_num:
    if . == null then "0"
    else (tonumber | tostring)
    end;

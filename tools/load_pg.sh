#!/bin/sh
# Load data/ into Postgres (default: ws_trideep, schema cdsco). Each list is a table (id text primary key, data jsonb);
# document_text has the text of each document. It replaces the tables each time. One connection, in one transaction.
#   sh tools/load_pg.sh [DB]
set -e
cd "$(dirname "$0")/.."
DB=${1:-ws_trideep}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
python3 -I - data "$T/text.jsonl" <<'PY'
import gzip, json, sys, glob, os
d, out = sys.argv[1], sys.argv[2]
with open(out, "w", encoding="utf-8") as o:
    for f in sorted(glob.glob(os.path.join(d, "text", "*", "*.json"))):
        m = json.load(open(f, encoding="utf-8"))
        t = f[:-5] + ".txt.gz"
        m["text"] = gzip.open(t, "rt", encoding="utf-8").read() if os.path.exists(t) else None
        m["id"] = m["num_id"]
        o.write(json.dumps(m, ensure_ascii=False).replace("\u2028", "\\u2028").replace("\u2029", "\\u2029") + "\n")
PY
# CSV with control characters as quote and delimiter: each JSON line goes in whole
L="with (format csv, quote e'\x01', delimiter e'\x02')"
{
echo "begin; create schema if not exists cdsco;"
for t in nsq_alerts:"data/nsq/*.jsonl" nsq_alerts_pdf:"data/nsq-pdf/*.jsonl" spurious_alerts:"data/spurious/*.jsonl" \
         manufacturing_sites:"data/manufacturing-sites.jsonl" drug_approvals:"data/approvals/*.jsonl" \
         approved_drugs:"data/approved-drugs.jsonl" brand_names:"data/brand-names.jsonl" \
         device_licences:"data/devices/*/*.jsonl" documents:"data/documents/*.jsonl" document_text:"$T/text.jsonl"; do
  n=${t%%:*}; g=${t#*:}
  echo "drop table if exists cdsco.$n; create table cdsco.$n (data jsonb);"
  printf '%s\n' "\\copy cdsco.$n (data) from program 'cat $g' $L"
  echo "alter table cdsco.$n add column id text generated always as (data->>'id') stored;"
done
echo "drop table if exists cdsco.files; create table cdsco.files (data jsonb);"
printf '%s\n' "\\copy cdsco.files (data) from program 'cat data/files.jsonl' $L"
echo "alter table cdsco.files add column num_id text generated always as (data->>'num_id') stored primary key;"
# a document can be listed in more than one section: its key is (id, section)
echo "alter table cdsco.documents add column section text generated always as (data->>'section') stored, add primary key (id, section);"
for n in nsq_alerts nsq_alerts_pdf spurious_alerts manufacturing_sites drug_approvals approved_drugs brand_names device_licences document_text; do
  echo "alter table cdsco.$n add primary key (id);"
done
echo "comment on schema cdsco is 'CDSCO public lists from github.com/s1d-labs/cdsco data/ (tools/load_pg.sh)';"
echo "commit;"
echo "select relname, n_live_tup from pg_stat_user_tables where schemaname = 'cdsco' order by 1;"
} | psql -q -v ON_ERROR_STOP=1 -d "$DB"

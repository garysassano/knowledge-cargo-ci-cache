#!/usr/bin/env bash
# Filters raw announcements from the archive repositories named in
# news/filters.yaml (garysassano/toolchain-news, garysassano/provider-news) and
# merges matching rows into news/<inbox>.md. Each archive is read from
# <archives>/<archive name>; <archives> defaults to the parent of this repository.
# Posts whose URL is already cited under the inbox's docs_dir are inserted as ✅
# with a note naming the file that documents them; unseen posts are inserted as 🆕.
#
#   news/update.sh <all|inbox> [--archives <dir>] [--explain]
#
# Prints one tab-separated line per newly added 🆕 row:
#   <topic>\t<date>\t<title>\t<url>
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$dir/.." && pwd)"
filters_yaml="$dir/filters.yaml"

target="${1:?usage: update.sh <all|inbox> [--archives <dir>] [--explain]}"
shift

archives="${NEWS_ARCHIVES:-$root/..}"
explain=0
while [[ $# -gt 0 ]]; do
  case "$1" in
  --archives)
    archives="${2:?--archives requires a directory path}"
    shift 2
    ;;
  --explain)
    explain=1
    shift
    ;;
  *)
    echo "unknown option: $1" >&2
    exit 2
    ;;
  esac
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

yq -o json '.' "$filters_yaml" >"$tmp/filters.json"

update_topic() {
  local topic="$1"
  local file="$dir/$topic.md"
  local docs_dir
  docs_dir="$(jq -r --arg t "$topic" '.[$t].docs_dir // "docs"' "$tmp/filters.json")"

  mapfile -t sources < <(jq -r --arg t "$topic" '.[$t].sources[]? // empty' "$tmp/filters.json")
  if [[ "${#sources[@]}" -eq 0 ]]; then
    echo "unknown topic or missing sources in filters.yaml: $topic" >&2
    exit 2
  fi

  local archive
  archive="$archives/$(jq -r --arg t "$topic" '.[$t].archive // "toolchain-news"' "$tmp/filters.json")"
  if [[ ! -d "$archive/data" ]]; then
    echo "raw archive not found at $archive/data (pass --archives <dir> or set NEWS_ARCHIVES)" >&2
    exit 1
  fi

  local files=() src
  for src in "${sources[@]}"; do
    if [[ ! -d "$archive/data/$src" ]]; then
      echo "archive source directory missing: $archive/data/$src" >&2
      exit 1
    fi
    for f in "$archive/data/$src"/*.jsonl; do
      [[ -f "$f" ]] && files+=("$f")
    done
  done

  jq -c --slurpfile cfg "$tmp/filters.json" --arg t "$topic" '
    def norm_url:
      gsub(" "; "%20") | sub("^http://"; "https://") | sub("/+$"; "");
    ($cfg[0][$t]) as $c
    | ($c.min_date // "") as $min_date
    | (if ($c.topic_title | length) > 0 then "(" + ($c.topic_title | join("|")) + ")" else null end) as $tt
    | (if ($c.topic_body | length) > 0 then "(" + ($c.topic_body | join("|")) + ")" else null end) as $tb
    | (if ($c.title_exclude | length) > 0 then "(" + ($c.title_exclude | join("|")) + ")" else null end) as $te
    | ($c.tags // []) as $tags
    | ($min_date == "" or .date >= $min_date) as $in_range
    | ([.tags[]? | select(IN($tags[]))] | length > 0) as $m_tag
    | ($tt != null and (.title | test($tt; "i"))) as $m_tt
    | ($tb != null and ((.text // "") | test($tb; "i"))) as $m_tb
    | ($te != null and (.title | test($te; "i"))) as $excluded
    | select($in_range and ($m_tag or $m_tt or $m_tb) and ($excluded | not))
    | {
        date,
        source,
        title,
        url: (.url | gsub(" "; "%20")),
        norm_url: (.url | norm_url),
        reasons: (
          (if $m_tag then ["tag"] else [] end)
          + (if $m_tt then ["title"] else [] end)
          + (if $m_tb then ["body"] else [] end)
        )
      }
  ' "${files[@]}" >"$tmp/matched-$topic.jsonl"

  if [[ "$explain" -eq 1 ]]; then
    jq -rs 'sort_by(.date) | reverse[] | "\(.date) | \(.source) | [\(.reasons | join(","))] | \(.title) | \(.url)"' "$tmp/matched-$topic.jsonl"
    return 0
  fi

  if [[ ! -f "$file" ]]; then
    echo "inbox file not found: $file" >&2
    exit 1
  fi

  # Collect URLs already documented in docs_dir so they auto-mark as ✅.
  : >"$tmp/doc-urls-$topic.tsv"
  if [[ -n "$docs_dir" && -d "$root/$docs_dir" ]]; then
    while IFS= read -r md; do
      rel="${md#"$root/"}"
      { rg -o --no-filename -r '$1' '\]\((https?://[^)\s]+)\)' "$md" || true; } | while IFS= read -r u; do
        printf '%s\t%s\n' "$u" "$rel"
      done
    done < <(find "$root/$docs_dir" -type f -name '*.md' | sort) >>"$tmp/doc-urls-$topic.tsv"
  fi

  jq -Rs '
    def norm_url: sub("^http://"; "https://") | sub("/+$"; "");
    split("\n") | map(select(. != "") | split("\t") | {key: (.[0] | norm_url), value: .[1]})
    | group_by(.key)
    | map({key: .[0].key, value: (map(.value) | unique | join(", "))})
    | from_entries
  ' "$tmp/doc-urls-$topic.tsv" >"$tmp/doc-map-$topic.json"

  local header
  header="$(awk '/^\| Date /{print NR; exit}' "$file")"
  if [[ -z "$header" ]]; then
    echo "no table header in $file" >&2
    exit 1
  fi

  head -n "$((header + 1))" "$file" >"$tmp/head-$topic.md"
  tail -n "+$((header + 2))" "$file" | { grep '^|' || true; } >"$tmp/rows-$topic.md"

  jq -rs --rawfile rows "$tmp/rows-$topic.md" --slurpfile docs "$tmp/doc-map-$topic.json" --arg topic "$topic" '
    def norm_url: sub("^http://"; "https://") | sub("/+$"; "");
    def cell: gsub("\\s+"; " ") | gsub("^ | $"; "") | gsub("\\|"; "\\|");
    def split_cols:
      gsub("\\\\\\|"; "\u0001")
      | sub("^\\|"; "") | sub("\\|$"; "")
      | split("|")
      | map(gsub("\u0001"; "\\|"));
    def first_url: [scan("\\]\\((https?://[^)\\s]+)\\)") | .[0]] | first // "";

    ($docs[0]) as $doc_map
    | (unique_by(.norm_url)) as $posts
    | ($rows | split("\n") | map(select(startswith("|")))) as $existing_lines
    | ($existing_lines | map(
        split_cols as $cols
        | ($cols[4] | first_url | norm_url) as $u
        | { norm_url: $u, line: . }
      )) as $kept
    | ($kept | map(.norm_url) | map({key: ., value: true}) | from_entries) as $known
    | ($posts | map(select($known[.norm_url] | not)) | sort_by([.date, .url]) | reverse) as $added
    | {
        kept_lines: ($kept | map(.line)),
        new_lines: ($added | map(
          ($doc_map[.norm_url] // "") as $doc
          | (if $doc != "" then "✅" else "🆕" end) as $status
          | (if $doc != "" then "Documented in \($doc)" else "" end) as $note
          | "| \(.date) | \(.source) | \(.title | cell) | \($status) | [Source](\(.url)) | \($note) |"
        )),
        new_untriaged_tsv: ($added | map(select(($doc_map[.norm_url] // "") == "") | "\($topic)\t\(.date)\t\(.title | gsub("[\t\r\n]+"; " "))\t\(.url)"))
      }
  ' "$tmp/matched-$topic.jsonl" >"$tmp/result-$topic.json"

  jq -r '.new_lines[]' "$tmp/result-$topic.json" >"$tmp/new-$topic.md"
  jq -r '.kept_lines[]' "$tmp/result-$topic.json" >"$tmp/kept-$topic.md"

  cat "$tmp/new-$topic.md" "$tmp/kept-$topic.md" | LC_ALL=C sort -s -r -t '|' -k2,2 >"$tmp/table-$topic.md"
  cat "$tmp/head-$topic.md" "$tmp/table-$topic.md" >"$file"

  jq -r '.new_untriaged_tsv[]' "$tmp/result-$topic.json"
}

if [[ "$target" == "all" ]]; then
  while IFS= read -r t; do
    update_topic "$t"
  done < <(jq -r 'keys_unsorted[]' "$tmp/filters.json")
else
  update_topic "$target"
fi

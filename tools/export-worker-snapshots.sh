#!/usr/bin/env bash
# Exports the first-look review set: all states by default or selected kinds, drawn headlessly by the
# built app in both appearances, each of them again in the other four languages, and an index of the lot.
# Nothing here drives the pointer, installs a service or grants anyone's approval.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
built=0
kinds=''
usage() { echo 'Use: export-worker-snapshots.sh [--built] [--kinds service,place] <absolute new evidence directory>' >&2; exit 2; }
while [[ $# -gt 1 ]]; do
  case "$1" in
    --built) built=1; shift ;;
    --kinds)
      [[ -z "$kinds" && "$2" =~ ^[a-z]+(,[a-z]+)*$ ]] || usage
      kinds="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ $# -eq 1 && "$1" == /* ]] || usage
out="$1"
[[ ! -e "$out" ]] || { echo 'Export directory already exists' >&2; exit 2; }
export SIGNALBOX_WORKER_ARENA="${SIGNALBOX_WORKER_ARENA:-$HOME/DerivedData/adhoc/signalbox-worker-s01}"
[[ $built -eq 1 ]] || "$repo/test/run.sh" --arena "$SIGNALBOX_WORKER_ARENA" --build-only
mkdir -p "$(dirname "$out")"
mkdir "$out"
# Each replay makes and removes its own files beneath this existing owned scratch directory.
scratch="${SIGNALBOX_WORKER_SCRATCH:-$HOME/BuildDrive/scratch}"
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd -P)"

plan="$out/plan.tsv"
scope="first-look set"
if [[ -n "$kinds" ]]; then
  scope="partial review ($kinds)"
  # Keep catalogue order and reject the entire request before rendering if any kind is missing.
  "$repo/tools/run-worker.sh" --built --review-plan tsv |
    awk -F '\t' -v kinds="$kinds" '
      BEGIN { n = split(kinds, names, ","); for (i = 1; i <= n; i++) wanted[names[i]] = 1 }
      $4 in wanted { seen[$4] = 1; print }
      END {
        for (kind in wanted) if (!(kind in seen)) {
          print "No review states for " kind > "/dev/stderr"
          exit 2
        }
      }
    ' > "$plan"
else
  "$repo/tools/run-worker.sh" --built --review-plan tsv > "$plan"
fi
[[ -s "$plan" ]] || { echo 'The app gave no review plan' >&2; exit 1; }

# One picture: file stem, launcher argument, fixture, scratch argument or "-", language, appearance, directory.
capture() {
  local stem="$1" option="$2" fixture="$3" scratch_option="$4" language="$5" appearance="$6" directory="$7"
  local arguments=("$option" "$fixture")
  [[ "$scratch_option" == - ]] || arguments+=("$scratch_option" "$scratch")
  arguments+=(--language "$language" --appearance "$appearance" --capture "$directory/$stem-$appearance.png")
  [[ "$language" != en ]] || arguments+=(--state "$directory/$stem-$appearance.json")
  "$repo/tools/run-worker.sh" --built "${arguments[@]}"
  if [[ "$language" == en && ! -s "$directory/$stem-$appearance.json" ]]; then
    echo "No state record for $stem ($appearance)" >&2; exit 1
  fi
  [[ -s "$directory/$stem-$appearance.png" ]] || { echo "No picture for $stem ($language, $appearance)" >&2; exit 1; }
}
languages=(es de fr ja)
for language in "${languages[@]}"; do mkdir -p "$out/locales/$language"; done
while IFS=$'\t' read -r stem family title kind option fixture scratch_option label shows; do
  for appearance in light dark; do capture "$stem" "$option" "$fixture" "$scratch_option" en "$appearance" "$out"; done
  for language in "${languages[@]}"; do capture "$stem" "$option" "$fixture" "$scratch_option" "$language" light "$out/locales/$language"; done
done < "$plan"

# The size of a picture in points; it is drawn at two pixels to the point.
points() { sips -g pixelWidth -g pixelHeight "$1" | awk '/pixelWidth/ { w = $2 / 2 } /pixelHeight/ { h = $2 / 2 } END { printf "%g × %g", w, h }'; }
commit="$(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo unknown)"
[[ -z "$(git -C "$repo" status --porcelain 2>/dev/null)" ]] || commit="$commit with uncommitted changes"
count="$(wc -l < "$plan" | tr -d ' ')"
made="$(date -u '+%Y-%m-%d %H:%M UTC')"
status='Acceptance: PENDING. Greg has not looked at this set. An agent inspecting it, and tests passing, are not approval.'
what="Every picture is a labelled fixture or a recorded replay, drawn headlessly by the built app at commit $commit. None shows a real Mac, service, Studio, simulator or Xcode run."

md="$out/INDEX.md"; html="$out/index.html"
{
  echo "# Signalbox Worker — native states, $scope"
  echo
  echo "**$status**"
  echo
  echo "$what"
  echo
  echo "$count states, each in light and dark (English) and again in Spanish, German, French and Japanese (light, under \`locales/\`). Made $made. Sizes are in points; see each row for its rendered width. Each English picture has its state record beside it as \`.json\`. Open \`index.html\` to see them side by side."
} > "$md"
{
  echo "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>Signalbox Worker — native states, $scope</title>"
  echo '<style>body{font:14px -apple-system,sans-serif;margin:24px;background:#888;color:#111}h1,h2,p.lead{background:#fff;padding:8px 12px;border-radius:6px}table{border-collapse:collapse;margin-bottom:32px}td,th{vertical-align:top;padding:8px;background:#fff;border:1px solid #bbb;text-align:left}td.note{max-width:260px}img{width:330px;height:auto;display:block}td.small img{width:220px}.pending{background:#ffe08a}code{font-size:12px}</style></head><body>'
  echo "<h1>Signalbox Worker — native states, $scope</h1>"
  echo "<p class=\"lead pending\"><strong>$status</strong></p>"
  echo "<p class=\"lead\">$what $count states. Made $made. Sizes are in points; see each row for its rendered width.</p>"
} > "$html"
previous=''
while IFS=$'\t' read -r stem family title kind option fixture scratch_option label shows; do
  if [[ "$family" != "$previous" ]]; then
    [[ -z "$previous" ]] || echo '</table>' >> "$html"
    { echo; echo "## $title"; echo; echo '| State | What it shows | Drawn from | Size | Light | Dark | Other languages |'; echo '|---|---|---|---|---|---|---|'; } >> "$md"
    echo "<h2>$title</h2><table><tr><th>State</th><th>Light</th><th>Dark</th><th>Spanish</th><th>German</th><th>French</th><th>Japanese</th></tr>" >> "$html"
    previous="$family"
  fi
  size="$(points "$out/$stem-light.png")"
  echo "| \`$stem\` | $shows | $label (\`$option $fixture\`) | $size | [light]($stem-light.png) | [dark]($stem-dark.png) | [es](locales/es/$stem-light.png) [de](locales/de/$stem-light.png) [fr](locales/fr/$stem-light.png) [ja](locales/ja/$stem-light.png) |" >> "$md"
  {
    echo "<tr><td class=\"note\"><strong><code>$stem</code></strong><br>$shows<br><br>Drawn from: $label<br><code>$option $fixture</code><br>$size points<br><a href=\"$stem-light.json\">state record</a></td>"
    echo "<td><img src=\"$stem-light.png\" alt=\"$stem, light\"></td><td><img src=\"$stem-dark.png\" alt=\"$stem, dark\"></td>"
    for language in "${languages[@]}"; do echo "<td class=\"small\"><img src=\"locales/$language/$stem-light.png\" alt=\"$stem, $language\"></td>"; done
    echo '</tr>'
  } >> "$html"
done < "$plan"
echo '</table></body></html>' >> "$html"
echo "Wrote $count states to $out"

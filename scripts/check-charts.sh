#!/usr/bin/env bash
#
# Checks for the charts in this repository. CI runs them on every pull request; they also run locally.
#
#   scripts/check-charts.sh render            lint, render and validate every chart
#   scripts/check-charts.sh versions <base>   a changed chart must raise its version
#   scripts/check-charts.sh diff <base>       Markdown diff of the manifests against <base>
#
# Every chart is rendered with its default values and with each file in tests/<chart>/. Those files
# are not inside charts/ on purpose: the release workflow publishes every chart with a changed file.
#
# A `# expect: <text>` line in a values file makes the check fail if no line of the manifests is
# <text>, leading spaces aside.
set -euo pipefail

cd "$(dirname "$0")/.."

KUBERNETES_VERSION="${KUBERNETES_VERSION:-1.37.0}"

WORK_DIR="$(mktemp -d)"
trap 'git worktree remove --force "$WORK_DIR/base" >/dev/null 2>&1 || true; rm -rf "$WORK_DIR"' EXIT

# Prints "<case name> <values file>" for a chart; the default values have no file.
cases() {
  local file
  echo "default"
  for file in "tests/$1"/*.yaml; do
    [ -e "$file" ] && echo "$(basename "$file" .yaml) $file"
  done
  return 0
}

# render <chart directory> <values file or empty>
render() {
  helm template release "$1" --namespace default --kube-version "$KUBERNETES_VERSION" ${2:+--values "$2"}
}

# Prints the expected lines of a values file that the manifests do not have
missing_lines() {
  local expected
  [ -n "$1" ] || return 0
  while IFS= read -r expected; do
    sed 's/^ *//' "$2" | grep -Fx -- "$expected" >/dev/null || echo "$expected"
  done < <(sed -n 's/^# expect: //p' "$1")
}

chart_version() {
  awk '/^version:/ { print $2; exit }' | tr -d "\"'"
}

# The higher of two versions. `sort -V` puts `~` first, as SemVer does with pre-releases (1.0.0-rc.1).
latest() {
  printf '%s\n%s\n' "$1" "$2" | sed 's/-/~/' | sort -V | tail -n 1 | sed 's/~/-/'
}

check_render() {
  local failed=0 dir chart name values missing manifests="$WORK_DIR/manifests.yaml"

  if ! command -v kubeconform >/dev/null; then
    if [ -n "${CI:-}" ]; then
      echo "kubeconform is required in CI" >&2
      exit 1
    fi
    echo "kubeconform not found: the manifests are rendered but not validated" >&2
  fi

  for dir in tests/*/; do
    chart="$(basename "$dir")"
    if [ ! -f "charts/$chart/Chart.yaml" ]; then
      echo "FAIL $dir has no chart"
      failed=1
    fi
  done

  for dir in charts/*/; do
    chart="$(basename "$dir")"
    helm lint --quiet "charts/$chart" || failed=1

    while read -r name values; do
      if ! render "charts/$chart" "$values" >"$manifests"; then
        echo "FAIL $chart ($name): does not render"
        failed=1
      elif command -v kubeconform >/dev/null &&
        ! kubeconform -strict -ignore-missing-schemas -kubernetes-version "$KUBERNETES_VERSION" "$manifests"; then
        echo "FAIL $chart ($name): invalid manifests"
        failed=1
      elif missing="$(missing_lines "$values" "$manifests")" && [ -n "$missing" ]; then
        echo "FAIL $chart ($name): lines not found in the manifests"
        printf '       %s\n' "${missing//$'\n'/$'\n'       }"
        failed=1
      else
        echo "ok   $chart ($name)"
      fi
    done < <(cases "$chart")
  done

  return "$failed"
}

check_versions() {
  local base failed=0 dir chart old new
  base="$(git merge-base "$1" HEAD)"

  for dir in charts/*/; do
    chart="$(basename "$dir")"
    git diff --quiet "$base" -- "charts/$chart" && continue

    new="$(chart_version <"charts/$chart/Chart.yaml")"
    old="$(git show "$base:charts/$chart/Chart.yaml" 2>/dev/null | chart_version || true)"
    if [ -z "$old" ]; then
      echo "ok   $chart: new chart, $new"
    elif [ "$old" = "$new" ] || [ "$(latest "$old" "$new")" != "$new" ]; then
      echo "FAIL $chart: changed, but its version goes from $old to $new"
      failed=1
    else
      echo "ok   $chart: $old -> $new"
    fi
  done

  return "$failed"
}

show_diff() {
  local base dir chart name values changed=0
  local old="$WORK_DIR/old.yaml" new="$WORK_DIR/new.yaml" out="$WORK_DIR/diff"
  base="$(git merge-base "$1" HEAD)"
  git worktree add --quiet --detach "$WORK_DIR/base" "$base"

  echo "## Manifest changes"
  echo
  echo "Chart version labels and checksums are left out."

  for dir in charts/*/; do
    chart="$(basename "$dir")"
    git diff --quiet "$base" -- "charts/$chart" && continue

    while read -r name values; do
      # A case that did not render before, or does not now, shows its error instead
      render "$WORK_DIR/base/charts/$chart" "$values" >"$old" 2>&1 || true
      render "charts/$chart" "$values" >"$new" 2>&1 || true
      sed -i.bak -E '/^ *(helm\.sh\/chart|checksum\/[a-z]+): /d' "$old" "$new"

      if ! diff -U 3 --label before --label after "$old" "$new" >"$out"; then
        changed=1
        printf '\n<details><summary>%s (%s)</summary>\n\n````diff\n' "$chart" "$name"
        cat "$out"
        printf '````\n\n</details>\n'
      fi
    done < <(cases "$chart")
  done

  [ "$changed" -eq 1 ] || printf '\nNo changes.\n'
}

case "${1:-}" in
  render) check_render ;;
  versions) check_versions "${2:?base ref missing}" ;;
  diff) show_diff "${2:?base ref missing}" ;;
  *)
    echo "usage: $0 render | versions <base> | diff <base>" >&2
    exit 2
    ;;
esac

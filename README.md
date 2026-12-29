# Casavo Helm Charts

A public collection of Helm Charts.

## Usage

You can add the repository using the appropriate helm command:

```console
helm repo add casavo https://casavo.github.io/charts
```

## Development

Every chart is rendered with its default values and with each file in `tests/<chart>/`. Add a file
there when a change needs values that no existing case covers. Keep the files out of `charts/`:
the release workflow publishes every chart with a changed file.

To check a value and not only that the manifests are valid, add a line such as
`# expect: maxUnavailable: 0` to the file: the check fails if the manifests do not have that line.

```console
scripts/check-charts.sh render                  # lint, render and validate
scripts/check-charts.sh versions origin/master  # a changed chart must raise its version
scripts/check-charts.sh diff origin/master      # what changes in the manifests
```

Validation needs [kubeconform](https://github.com/yannh/kubeconform); without it, the manifests are
only rendered. This repository is public: use invented names and values in the test files.

Merging to `master` publishes every changed chart with the version in its `Chart.yaml`. Do not
create tags by hand.

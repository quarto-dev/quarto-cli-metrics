# Quarto CLI Metrics

[![Data Discussions](https://github.com/quarto-dev/quarto-cli-metrics/actions/workflows/data-discussions.yml/badge.svg)](https://github.com/quarto-dev/quarto-cli-metrics/actions/workflows/data-discussions.yml)
[![Data Issues](https://github.com/quarto-dev/quarto-cli-metrics/actions/workflows/data-issues.yml/badge.svg)](https://github.com/quarto-dev/quarto-cli-metrics/actions/workflows/data-issues.yml)
[![Data Downloads](https://github.com/quarto-dev/quarto-cli-metrics/actions/workflows/data-downloads.yml/badge.svg)](https://github.com/quarto-dev/quarto-cli-metrics/actions/workflows/data-downloads.yml)
[![Deploy](https://github.com/quarto-dev/quarto-cli-metrics/actions/workflows/deploy.yml/badge.svg)](https://github.com/quarto-dev/quarto-cli-metrics/actions/workflows/deploy.yml)

A Quarto dashboard that tracks the activity of the [Quarto CLI](https://github.com/quarto-dev/quarto-cli) repository.

The dashboard is live at <https://quarto-dev.github.io/quarto-cli-metrics/>.

## Dashboard

The dashboard has three parts:

- Issues and discussions over the last week, month, year and all time, with a summary.
- Downloads of Quarto releases, by version and by month.
- Milestones, with bug and enhancement issues per milestone, and the top 25 labels on open issues with no milestone or the `future` milestone, by issue count and by reactions.

## Data

Scheduled GitHub Actions workflows fetch the data from the GitHub API every night, for [Quarto CLI](https://github.com/quarto-dev/quarto-cli) and for [Quarto 2](https://github.com/quarto-dev/q2).
They store it as CSV and JSON files in one folder per repository, [`data/quarto-cli/`](data/quarto-cli/) and [`data/q2/`](data/q2/).
The `Deploy` workflow then renders and publishes the dashboard.

Each fetch script takes the repository as its argument, for example `./assets/scripts/downloads.sh q2`.

## Local rendering

The project uses [uv](https://docs.astral.sh/uv/) for Python and needs a [Quarto pre-release](https://quarto.org/docs/download/prerelease.html), the same version as the `Deploy` workflow.

```bash
uv sync
uv run quarto render index.qmd
```

The output goes to `_site/`.

The data rules have tests:

```bash
uv run pytest tests
```

## Licence

The code is under the [MIT License](LICENSE).

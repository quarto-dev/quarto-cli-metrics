"""Data loading and summaries for the metrics dashboard.

Each loader reads the files of one repository under `<root>/<repo>/`, where
`<repo>` is `quarto-cli` or `q2`, and returns a frame ready for the charts.
"""

import datetime
from pathlib import Path

import polars as pl

REPOS = {"q1": "quarto-cli", "q2": "q2"}
"""Product id used in page ids, mapped to its repository."""

DATA_ROOT = Path("data")

QA_CATEGORY = {"quarto-cli": "Q&A (Q1)", "q2": "Q&A"}
"""The Q&A discussion category of each repository's own board.

quarto-cli renamed its category from "Q&A" to "Q&A (Q1)" on 2026-09-17.
"""

COMPARISON_SCHEMA = {
    "date": pl.Date,
    "product": pl.String,
    "monthly_count": pl.Int64,
    "share": pl.Float64,
}

# q2 installers are named q2-<version>-<os>_<arch>.tar.gz or .zip. Nightly
# builds (q2-2.0.55-nightly.20261221-...), signatures, checksums and the hub
# bundles do not match.
Q2_INSTALLER = r"^q2-[0-9]+\.[0-9]+\.[0-9]+-([a-z]+_[a-z0-9]+)\.(?:tar\.gz|zip)$"


def load_issues(repo: str, root: Path = DATA_ROOT) -> pl.DataFrame:
    """Issues of `repo`, one row per issue and label.

    Args:
        repo: `quarto-cli` or `q2`.
        root: Folder that holds one data folder per repository.

    Returns:
        `issues.csv` with `created` and `closed` as datetimes and `date_diff`,
        the time to close.
    """
    return (
        pl.read_csv(source=root / repo / "issues.csv")
        .with_columns(
            pl.col("created").str.to_datetime("%Y-%m-%dt%H:%M:%Sz"),
            pl.col("closed").str.to_datetime("%Y-%m-%dt%H:%M:%Sz", strict=False),
        )
        .with_columns((pl.col("closed") - pl.col("created")).alias("date_diff"))
    )


def issue_events(issues: pl.DataFrame) -> pl.DataFrame:
    """One row per opening and per closing of an issue.

    Args:
        issues: Output of `load_issues`.

    Returns:
        The issue columns plus `date` and `state` (`opened` or `closed`).
    """
    return (
        issues.unpivot(
            index=[col for col in issues.columns if col not in ["created", "closed"]],
            on=["created", "closed"],
            variable_name="type",
            value_name="date",
        )
        .filter(pl.col("date").is_not_null())
        .with_columns(
            pl.when(pl.col("type") == "created")
            .then(pl.lit("opened"))
            .otherwise(pl.lit("closed"))
            .alias("state")
        )
    )


def load_discussions(repo: str, root: Path = DATA_ROOT) -> pl.DataFrame:
    """Q&A discussions of `repo`.

    Args:
        repo: `quarto-cli` or `q2`.
        root: Folder that holds one data folder per repository.

    Returns:
        `discussions.csv` filtered to `QA_CATEGORY[repo]`, with parsed dates and
        `state` (`answered` or `unanswered`).
    """
    return (
        pl.read_csv(
            source=root / repo / "discussions.csv",
            schema_overrides={"isAnswered": pl.String},
        )
        .filter(pl.col("category") == QA_CATEGORY[repo])
        .with_columns(
            pl.col("createdAt").str.to_datetime("%Y-%m-%dT%H:%M:%SZ"),
            pl.col("answerChosenAt").str.to_datetime(
                "%Y-%m-%dT%H:%M:%SZ", strict=False
            ),
            pl.col("repliedAt").str.to_datetime("%Y-%m-%dT%H:%M:%SZ", strict=False),
            (pl.col("isAnswered") == "true").alias("isAnswered"),
        )
        .with_columns(
            pl.when(pl.col("isAnswered"))
            .then(pl.lit("answered"))
            .otherwise(pl.lit("unanswered"))
            .alias("state")
        )
    )


def load_releases(repo: str, root: Path = DATA_ROOT) -> pl.DataFrame:
    """Current download counts of the installer assets of `repo`.

    quarto-cli keeps every asset except the changelog and checksums, from
    1.0 on. q2 keeps installers only, without nightly builds, and groups its
    v0.* releases with 2.0, the line they lead up to.

    Args:
        repo: `quarto-cli` or `q2`.
        root: Folder that holds one data folder per repository.

    Returns:
        Columns `created`, `name`, `version`, `assets`, `platform` (q2 only,
        otherwise null), `major_minor`, `type` and `download_count`.
    """
    releases = pl.read_csv(source=root / repo / "releases.csv").with_columns(
        pl.col("created").str.to_datetime("%Y-%m-%dT%H:%M:%SZ"),
        pl.when(pl.col("is_prerelease"))
        .then(pl.lit("PRE-RELEASE"))
        .otherwise(pl.lit("RELEASE"))
        .alias("type"),
    )
    if repo == "q2":
        releases = releases.filter(pl.col("name").str.contains(Q2_INSTALLER))
    else:
        releases = releases.filter(pl.col("name") != "changelog.md")
    releases = releases.with_columns(
        pl.col("name")
        .str.extract(r"^[a-z0-9]+-([0-9]+\.[0-9]+\.[0-9]+)")
        .alias("version"),
        pl.col("name")
        .str.extract(r"^[a-z0-9]+-[0-9]+\.[0-9]+\.[0-9]+[-.]*(.*)")
        .alias("assets"),
        pl.col("name").str.extract(Q2_INSTALLER).alias("platform"),
    ).with_columns(
        pl.col("version").str.extract(r"^([0-9]+\.[0-9]+)").alias("major_minor")
    )
    if repo == "q2":
        releases = releases.with_columns(
            pl.when(pl.col("major_minor").str.starts_with("0."))
            .then(pl.lit("2.0"))
            .otherwise(pl.col("major_minor"))
            .alias("major_minor")
        )
    else:
        releases = releases.filter(
            pl.col("assets") != "checksums.txt",
            pl.col("major_minor").str.starts_with("0.").not_(),
        )
    return releases.select(
        "created",
        "name",
        "version",
        "assets",
        "platform",
        "major_minor",
        "type",
        "download_count",
    )


def load_downloads(repo: str, root: Path = DATA_ROOT) -> pl.DataFrame:
    """Monthly downloads of `repo`, as written by tidy_downloads.py.

    Args:
        repo: `quarto-cli` or `q2`.
        root: Folder that holds one data folder per repository.

    Returns:
        Columns `date` (last snapshot of the month), `major_minor` (text, so
        that 1.10 is not read as 1.1), `type` and `monthly_count`.
    """
    return pl.read_csv(
        source=root / repo / "downloads-tidy.csv",
        schema={
            "date": pl.Date,
            "major_minor": pl.String,
            "type": pl.String,
            "monthly_count": pl.Int64,
        },
    )


def first_snapshot(repo: str, root: Path = DATA_ROOT) -> datetime.date:
    """Date of the oldest daily download snapshot of `repo`."""
    return min(
        datetime.date.fromisoformat(path.stem)
        for path in (root / repo / "downloads" / "json").glob("*.json")
    )


def comparison_by_month(q1: pl.DataFrame, q2: pl.DataFrame) -> pl.DataFrame:
    """Stable-release downloads of both products per month, and q2's share.

    Args:
        q1: Output of `load_downloads("quarto-cli")`.
        q2: Output of `load_downloads("q2")`.

    Returns:
        Columns `date` (first day of the month), `product` (`Quarto 1` or
        `Quarto 2`), `monthly_count` and `share` (q2's share of the month, on
        both rows), from the first month with q2 data.
    """
    if q2.is_empty():
        return pl.DataFrame(schema=COMPARISON_SCHEMA)
    monthly = (
        pl.concat(
            [
                q1.with_columns(pl.lit("Quarto 1").alias("product")),
                q2.with_columns(pl.lit("Quarto 2").alias("product")),
            ]
        )
        .filter(pl.col("type") == "RELEASE")
        .with_columns(pl.col("date").dt.truncate("1mo"))
        .group_by(["date", "product"])
        .agg(pl.col("monthly_count").sum())
    )
    start = monthly.filter(pl.col("product") == "Quarto 2")["date"].min()
    if start is None:
        return pl.DataFrame(schema=COMPARISON_SCHEMA)
    return (
        monthly.filter(pl.col("date") >= start)
        .with_columns(
            (
                pl.col("monthly_count").filter(pl.col("product") == "Quarto 2").sum()
                / pl.col("monthly_count").sum()
            )
            .over("date")
            .alias("share")
        )
        .select([pl.col(name).cast(dtype) for name, dtype in COMPARISON_SCHEMA.items()])
        .sort("date", "product")
    )


def last_full_month(downloads: pl.DataFrame, today: datetime.date) -> int | None:
    """Downloads of the latest month that ended before `today`.

    Args:
        downloads: Output of `load_downloads`.
        today: The render date.

    Returns:
        The total of that month across versions and types, or `None` when no
        month has ended yet.
    """
    month_start = today.replace(day=1)
    ended = downloads.with_columns(pl.col("date").dt.truncate("1mo")).filter(
        pl.col("date") < month_start
    )
    if ended.is_empty():
        return None
    return ended.filter(pl.col("date") == pl.col("date").max())["monthly_count"].sum()


def latest_release(releases: pl.DataFrame) -> tuple[str, int] | None:
    """The newest release and its downloads.

    Args:
        releases: Output of `load_releases`.

    Returns:
        `(tag, downloads)`, such as `("v2.0.54", 370)`, or `None` when there
        is no release.
    """
    if releases.is_empty():
        return None
    version = releases.sort("created")["version"][-1]
    total = releases.filter(pl.col("version") == version)["download_count"].sum()
    return f"v{version}", total


def tracking_note(downloads: pl.DataFrame, first_snapshot: datetime.date) -> str | None:
    """A note for charts that have no monthly data yet.

    Args:
        downloads: Output of `load_downloads`.
        first_snapshot: Output of `first_snapshot`.

    Returns:
        `"Tracking starts <Month YYYY>."`, the first full month after the
        first snapshot, or `None` when there is data.
    """
    if not downloads.is_empty():
        return None
    first_full = (first_snapshot.replace(day=28) + datetime.timedelta(days=4)).replace(
        day=1
    )
    return f"Tracking starts {first_full:%B %Y}."


def _mean_days(durations: pl.Series) -> str:
    """Mean of durations in days, rounded to 2 decimals, or `NA` when empty."""
    mean = durations.drop_nulls().mean()
    return "NA" if mean is None else str(round(mean.total_seconds() / 86400, 2))


def period_counts(issues: pl.DataFrame, discussions: pl.DataFrame) -> dict:
    """Value box figures of one issues and discussions period.

    Args:
        issues: `issue_events` rows of the period.
        discussions: `load_discussions` rows of the period.

    Returns:
        `opened` and `closed` (unique issues), `time_closed`, `discussions`
        (unique Q&A discussions) and `time_replied`. The two times are labels,
        with `NA` when the period has no closed issue or no reply.
    """
    closed = issues.filter(pl.col("state") == "closed")
    replied = discussions["repliedAt"] - discussions["createdAt"]
    return {
        "opened": issues.filter(pl.col("state") == "opened")["number"].n_unique(),
        "closed": closed["number"].n_unique(),
        "time_closed": f"Average time to close (days): {_mean_days(closed['date_diff'])}",
        "discussions": discussions["number"].n_unique(),
        "time_replied": f"Average time to reply (days): {_mean_days(replied)}",
    }

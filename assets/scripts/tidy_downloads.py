#!/usr/bin/env python

"""Turn the daily release snapshots of one repository into monthly downloads.

Usage: tidy_downloads.py <repo>, where <repo> is quarto-cli or q2.

The script reads data/<repo>/downloads/json/*.json, keeps the installer
assets of the releases analysed for that repository, sums the cumulative
download counts per minor version, and writes the downloads of each month to
data/<repo>/downloads-tidy.csv.
"""

import sys
from pathlib import Path

import polars as pl

OUTPUT_SCHEMA = {
    "date": pl.Date,
    "major_minor": pl.String,
    "type": pl.String,
    "monthly_count": pl.Int64,
}


def load_snapshots(json_dir: Path) -> pl.DataFrame:
    """Read every daily snapshot of a folder into one frame.

    Args:
        json_dir: Folder of the `YYYY-MM-DD.json` snapshots.

    Returns:
        One row per snapshot and release, with the snapshot path in `filename`.
    """
    return pl.concat(
        [
            pl.read_json(source=file).with_columns(pl.lit(str(file)).alias("filename"))
            for file in sorted(json_dir.glob("*.json"))
        ]
    ).unique(subset=["filename", "tagName"], keep="first", maintain_order=True)


def _release_filter(repo: str) -> pl.Expr:
    """Releases analysed for `repo`.

    quarto-cli releases before 1.0 are not analysed. q2 keeps its v0.* tags,
    which are the early part of its 2.0 line, and drops the rolling `nightly`
    release (its assets are replaced every day, so its counts reset) and any
    other tag that is not a version, such as demo builds.
    """
    if repo == "q2":
        return pl.col("tagName").str.contains(r"^v\d")
    return pl.col("tagName").str.starts_with("v0.").not_()


def _asset_filter(repo: str) -> pl.Expr:
    """Installer assets of `repo`, without checksums, signatures or extras."""
    if repo == "q2":
        return pl.col("assets").str.contains(r"^q2-.*\.(tar\.gz|zip)$")
    return (pl.col("assets") != "changelog.md") & pl.col("assets").str.contains(
        "checksums.txt"
    ).not_()


def _major_minor(repo: str) -> pl.Expr:
    """The "major.minor" version group of a tag.

    Every q2 v0.* release belongs to the 2.0 line, so it groups as 2.0.
    """
    major_minor = pl.col("tagName").str.extract(r"v?([0-9]+\.[0-9]+)\.[0-9]+")
    if repo == "q2":
        return (
            pl.when(major_minor.str.starts_with("0."))
            .then(pl.lit("2.0"))
            .otherwise(major_minor)
        )
    return major_minor


def _complete_snapshots(snapshots: pl.DataFrame) -> pl.DataFrame:
    """Snapshot files that hold every release analysed here.

    A third of the snapshots written before the fetch script used `gh api
    --paginate` are truncated: the hand-rolled cursor loop could stop early
    and still write the pages it had. Truncation drops the *oldest* releases,
    so the cumulative total for an old version collapses and then springs back
    on the next complete snapshot, and the monthly diff turns each rebound into
    a spike of several hundred thousand downloads.

    Because truncation removes a block of the oldest releases, a snapshot that
    still holds the oldest release holds every release. The newest snapshot
    sets that release, so a release deleted upstream does not mark every later
    snapshot as partial.
    """
    oldest_tag = (
        snapshots.filter(pl.col("filename") == pl.col("filename").max())
        .select(pl.col("tagName").get(pl.col("createdAt").arg_min()))
        .item()
    )
    return snapshots.filter(pl.col("tagName") == oldest_tag).select("filename")


def tidy(snapshots: pl.DataFrame, repo: str) -> pl.DataFrame:
    """Monthly downloads per minor version and release type.

    The count of a month is the cumulative total at its last snapshot minus the
    total at the last snapshot of the month before. The first snapshot month
    has no month before, so its count would be the lifetime total; it is
    dropped.

    Args:
        snapshots: Output of `load_snapshots`.
        repo: `quarto-cli` or `q2`.

    Returns:
        Columns `date` (last snapshot of the month), `major_minor`, `type`
        (`RELEASE` or `PRE-RELEASE`) and `monthly_count`, sorted.
    """
    snapshots = snapshots.filter(_release_filter(repo))
    snapshots = snapshots.join(
        _complete_snapshots(snapshots), on="filename", how="semi"
    )

    cumulative = (
        snapshots.unnest("releaseAssets")
        .explode("nodes", empty_as_null=True)
        .with_columns(
            pl.col("nodes").struct.field("name").alias("assets"),
            pl.col("nodes").struct.field("downloadCount").alias("download_count"),
            pl.col("filename")
            .str.extract(r"(\d{4}-\d{2}-\d{2})\.json$")
            .str.to_date("%Y-%m-%d")
            .alias("date"),
        )
        .filter(_asset_filter(repo))
        .with_columns(
            _major_minor(repo).alias("major_minor"),
            pl.when(pl.col("isPrerelease"))
            .then(pl.lit("PRE-RELEASE"))
            .otherwise(pl.lit("RELEASE"))
            .alias("type"),
        )
        .group_by(["date", "major_minor", "type"])
        .agg(pl.col("download_count").sum())
    )

    first_month = snapshots.select(
        pl.col("filename").str.extract(r"(\d{4}-\d{2})-\d{2}\.json$").min()
    ).item()

    monthly = (
        cumulative.with_columns(pl.col("date").dt.strftime("%Y-%m").alias("month"))
        .sort("date")
        .group_by(["month", "major_minor", "type"])
        .agg(pl.all().last())
        .sort("date", "major_minor")
        .with_columns(
            pl.col("download_count")
            .diff()
            .over(["major_minor", "type"])
            .fill_null(pl.col("download_count"))
            .clip(lower_bound=0)
            .alias("monthly_count")
        )
        .filter(pl.col("month") != first_month)
    )

    return monthly.select(
        [pl.col(name).cast(dtype) for name, dtype in OUTPUT_SCHEMA.items()]
    ).sort("date", "major_minor", "type")


def main(repo: str) -> None:
    """Write data/<repo>/downloads-tidy.csv from the snapshots of `repo`."""
    if repo not in ("quarto-cli", "q2"):
        sys.exit(f"Expected 'quarto-cli' or 'q2' as the first argument, got '{repo}'.")
    root = Path("data") / repo
    tidy(load_snapshots(root / "downloads" / "json"), repo).write_csv(
        root / "downloads-tidy.csv"
    )


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "")

#!/usr/bin/env python

"""
This script performs data tidying on the downloaded files in the 'data/downloads/csv' directory.
It first filters out certain rows to exclude GitHub release assets that are not relevant to the analysis and releases
prior to the first stable release (v1.0.0).
It then extracts the date, version, and type of each release asset.
Next, it groups the data by date, version, and type, and aggregates the download count.
It then sorts the data by date and version.
Finally, it writes the tidied data to 'data/downloads-tidy.csv'.
"""

import glob
import polars as pl

snapshots_df = pl.concat([
    pl.read_json(source=file).with_columns(pl.lit(file).alias("filename"))
    for file in glob.glob("data/downloads/json/*.json")
]) \
    .unique(subset=["filename", "tagName"], keep="first", maintain_order=True)

# A third of the snapshots written before the fetch script used `gh api
# --paginate` are truncated: the hand-rolled cursor loop could stop early and
# still write the pages it had. Truncation drops the *oldest* releases, so the
# cumulative total for an old version collapses and then springs back on the
# next complete snapshot, and the diff() below turns each rebound into a
# spike of several hundred thousand downloads against real traffic of a few
# thousand a month.
#
# The API caps this connection at 1000 releases, so a complete snapshot has
# exactly as many as the fullest one ever seen and anything short is a partial
# read. Every month retains at least one complete snapshot, so discarding the
# rest costs no coverage. Comparing against the observed maximum rather than a
# hardcoded 1000 keeps this correct if the cap ever moves.
snapshot_sizes = snapshots_df \
    .group_by("filename") \
    .agg(pl.col("tagName").n_unique().alias("release_count"))

complete_snapshots = snapshot_sizes \
    .filter(pl.col("release_count") >= snapshot_sizes["release_count"].max()) \
    .select("filename")

downloads_df = snapshots_df \
    .join(complete_snapshots, on="filename", how="semi") \
    .unnest("releaseAssets") \
    .explode("nodes", empty_as_null=True) \
    .with_columns(
        pl.col("nodes").struct.field("name").alias("assets"),
        pl.col("nodes").struct.field("downloadCount").alias("downloadCount"),
        pl.col("filename").str.extract(r"(\d{4}-\d{2}-\d{2})").alias("date")
    ) \
    .rename({
        "tagName": "version",
        "createdAt": "release_date",
        "isPrerelease": "is_prerelease",
        "downloadCount": "download_count"
    }) \
    .filter(
        pl.col("assets") != "changelog.md",
        pl.col("assets").str.contains("checksums.txt").not_(),
        pl.col("version").str.contains("v0.9").not_()
    ) \
    .with_columns(
        pl.col("date").str.to_date("%Y-%m-%d"),
        pl.col("assets").str.extract("quarto-[0-9]+.[0-9]+.[0-9]+[-.]*(.*)").alias("name"),
        pl.col("version").str.replace("v", "").alias("version"),
        pl.when(pl.col("is_prerelease"))
          .then(pl.lit("pre-release"))
          .otherwise(pl.lit("release"))
          .str.to_uppercase()
          .alias("type"),
        pl.col("version").str.extract("([0-9]+.[0-9]+).[0-9]+").alias("major_minor")
    ) \
    .group_by(["date", "major_minor", "type"]) \
    .agg(pl.col("download_count").sum().alias("download_count")) \
    .with_columns(
        pl.col("date").dt.year().alias("year"),
        pl.col("date").dt.month().alias("month")
    ) \
    .group_by(["year", "month", "major_minor", "type"]) \
    .agg(pl.all().sort_by('date').last()) \
    .sort("date", "major_minor") \
    .group_by(["major_minor", "type"]) \
    .agg(
        pl.col("download_count").diff().fill_null(pl.col("download_count")).alias("monthly_count"),
        pl.col("date")
    ) \
    .explode(["monthly_count", "date"], empty_as_null=True) \
    .filter(pl.col("date") >= pl.lit("2024-07-01").str.to_date("%Y-%m-%d")) \
    .with_columns(
        pl.when(pl.col("monthly_count") < 0)
          .then(pl.lit(0))
          .otherwise(pl.col("monthly_count"))
          .alias("monthly_count")
    ) \
    .sort("date", "major_minor", "type") \
    .select([
        "date",
        "major_minor",
        "type",
        "monthly_count"
    ]) \
    .write_csv("data/downloads-tidy.csv")

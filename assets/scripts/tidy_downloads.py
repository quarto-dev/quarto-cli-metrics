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

downloads_df = pl.concat([
    pl.read_json(source=file).with_columns(pl.lit(file).alias("filename"))
    for file in glob.glob("data/downloads/json/*.json")
]) \
    .unnest("releaseAssets") \
    .explode("nodes") \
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
          .alias("type")
    ) \
    .group_by(["date", "version", "type"]) \
    .agg(pl.col("download_count").sum().alias("download_count")) \
    .sort("date") \
    .group_by(["version", "type"]) \
    .agg(
        pl.col("download_count").diff().fill_null(pl.col("download_count")).alias("daily_count"),
        pl.col("date").diff().dt.total_days().fill_null(1).alias("days_between"),
        pl.col("date")
    ) \
    .explode(["daily_count", "date", "days_between"]) \
    .filter(pl.col("daily_count").is_not_null(), pl.col("date") > pl.lit("2024-06-30").str.to_date("%Y-%m-%d")) \
    .with_columns(
        pl.col("version").str.extract("([0-9]+).[0-9]+.[0-9]+").cast(pl.Int32).alias("major"),
        pl.col("version").str.extract("[0-9]+.([0-9]+).[0-9]+").cast(pl.Int32).alias("minor"),
        pl.col("version").str.extract("[0-9]+.[0-9]+.([0-9]+)").cast(pl.Int32).alias("patch")
    ) \
    .sort("major", "minor", "patch", "date")

rows_to_add = downloads_df.filter(pl.col("days_between") > 1)
new_rows = rows_to_add.with_columns([
    (pl.col("date") - pl.duration(days=1)).alias("date"),
    (pl.col("daily_count") / pl.col("days_between")).alias("daily_count")
])

downloads_df \
    .with_columns(
        pl.when(pl.col("days_between") > 1)
        .then((pl.col("daily_count") / pl.col("days_between")))
        .otherwise(pl.col("daily_count"))
        .alias("daily_count")
    ) \
    .vstack(new_rows) \
    .drop(["days_between"]) \
    .sort("major", "minor", "patch", "date") \
    .write_csv("data/downloads-tidy.csv")

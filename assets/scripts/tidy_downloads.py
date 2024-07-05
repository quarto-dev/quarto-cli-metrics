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

pl.concat([pl.read_csv(source=file) for file in glob.glob("data/downloads/csv/*.csv")]) \
    .filter(
        pl.col("name") != "changelog.md",
        pl.col("name").str.contains("checksums.txt").not_(),
        pl.col("version").str.contains("v0.9").not_()
    ) \
    .with_columns(
        pl.col("date").str.to_date("%Y-%m-%d"),
        pl.col("name").str.extract("quarto-[0-9]+.[0-9]+.[0-9]+[-.]*(.*)").alias("assets"),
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
        pl.col("date")
    ) \
    .explode(["daily_count", "date"]) \
    .filter(pl.col("daily_count").is_not_null(), pl.col("date") > pl.lit("2024-06-30").str.to_date("%Y-%m-%d")) \
    .with_columns(
        pl.col("version").str.extract("([0-9]+).[0-9]+.[0-9]+").cast(pl.Int32).alias("major"),
        pl.col("version").str.extract("[0-9]+.([0-9]+).[0-9]+").cast(pl.Int32).alias("minor"),
        pl.col("version").str.extract("[0-9]+.[0-9]+.([0-9]+)").cast(pl.Int32).alias("patch")
    ) \
    .sort("major", "minor", "patch", "date") \
    .write_csv("data/downloads-tidy.csv")

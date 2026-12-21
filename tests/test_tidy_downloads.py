"""Tests for the monthly download counts written by tidy_downloads.py."""

import datetime
import json
from pathlib import Path

import polars as pl
from tidy_downloads import load_snapshots, tidy

Release = tuple[str, str, bool, list[tuple[str, int]]]


def write_snapshot(json_dir: Path, date: str, releases: list[Release]) -> None:
    """Write one daily snapshot in the shape that downloads.sh writes.

    Args:
        json_dir: Folder of the snapshots.
        date: Snapshot date, as `YYYY-MM-DD`.
        releases: `(tag, created, is_prerelease, [(asset, count), ...])`.
    """
    json_dir.mkdir(parents=True, exist_ok=True)
    payload = [
        {
            "tagName": tag,
            "createdAt": created,
            "isPrerelease": prerelease,
            "releaseAssets": {
                "nodes": [
                    {"name": name, "downloadCount": count} for name, count in assets
                ]
            },
        }
        for tag, created, prerelease, assets in releases
    ]
    (json_dir / f"{date}.json").write_text(json.dumps(payload))


def q2_release(
    tag: str, count: int, extra: list[tuple[str, int]] | None = None
) -> Release:
    """A stable q2 release with one Linux installer of `count` downloads."""
    version = tag.lstrip("v")
    assets = [(f"q2-{version}-linux_amd64.tar.gz", count)] + (extra or [])
    return (tag, "2026-11-01T00:00:00Z", False, assets)


def tidy_two_months(
    tmp_path: Path, repo: str, december: list[Release], january: list[Release]
) -> pl.DataFrame:
    """Tidy a December snapshot followed by a January one."""
    write_snapshot(tmp_path, "2026-12-22", december)
    write_snapshot(tmp_path, "2027-01-31", january)
    return tidy(load_snapshots(tmp_path), repo)


def test_q2_drops_nightly(tmp_path: Path) -> None:
    nightly = (
        "nightly",
        "2026-12-21T00:00:00Z",
        True,
        [("q2-2.0.55-nightly.20261221-linux_amd64.tar.gz", 5)],
    )
    nightly_later = (
        "nightly",
        "2026-12-21T00:00:00Z",
        True,
        [("q2-2.0.55-nightly.20261221-linux_amd64.tar.gz", 50)],
    )
    out = tidy_two_months(
        tmp_path,
        "q2",
        [q2_release("v2.0.54", 10), nightly],
        [q2_release("v2.0.54", 15), nightly_later],
    )
    assert out["type"].to_list() == ["RELEASE"]
    assert out["monthly_count"].to_list() == [5]


def test_q2_keeps_installers_only(tmp_path: Path) -> None:
    def release(count: int) -> Release:
        return q2_release(
            "v2.0.54",
            count,
            [
                ("q2-2.0.54-windows_amd64.zip", count),
                ("q2-2.0.54-linux_amd64.tar.gz.minisig", 1000 + count),
                ("q2-2.0.54-linux_amd64.tar.gz.sha256", 1000 + count),
                ("checksums.sha256", 1000 + count),
                ("quarto-hub-client-wasm-2.0.54.tar.gz", 1000 + count),
                ("quarto-hub-mcp-2.0.54.tar.gz", 1000 + count),
            ],
        )

    out = tidy_two_months(tmp_path, "q2", [release(10)], [release(13)])
    assert out["monthly_count"].to_list() == [6]


def test_q2_groups_v0_with_v2_0(tmp_path: Path) -> None:
    out = tidy_two_months(
        tmp_path,
        "q2",
        [q2_release("v0.47.0", 10), q2_release("v2.0.54", 20)],
        [q2_release("v0.47.0", 12), q2_release("v2.0.54", 25)],
    )
    assert out["major_minor"].to_list() == ["2.0"]
    assert out["monthly_count"].to_list() == [7]


def test_quarto_cli_drops_v0(tmp_path: Path) -> None:
    def releases(count: int) -> list[Release]:
        return [
            (
                "v0.9.1",
                "2022-01-01T00:00:00Z",
                False,
                [("quarto-0.9.1-linux-amd64.deb", 99 + count)],
            ),
            (
                "v1.8.1",
                "2026-01-01T00:00:00Z",
                False,
                [("quarto-1.8.1-linux-amd64.deb", count)],
            ),
        ]

    out = tidy_two_months(tmp_path, "quarto-cli", releases(100), releases(140))
    assert out["major_minor"].to_list() == ["1.8"]
    assert out["monthly_count"].to_list() == [40]


def test_first_snapshot_month_dropped(tmp_path: Path) -> None:
    out = tidy_two_months(
        tmp_path, "q2", [q2_release("v2.0.54", 100)], [q2_release("v2.0.54", 130)]
    )
    assert out.columns == ["date", "major_minor", "type", "monthly_count"]
    assert out["date"].to_list() == [datetime.date(2027, 1, 31)]
    assert out["monthly_count"].to_list() == [30]


def test_tidy_single_month_is_empty(tmp_path: Path) -> None:
    write_snapshot(tmp_path, "2026-12-20", [q2_release("v2.0.54", 100)])
    write_snapshot(tmp_path, "2026-12-21", [q2_release("v2.0.54", 110)])
    out = tidy(load_snapshots(tmp_path), "q2")
    assert out.is_empty()
    assert out.columns == ["date", "major_minor", "type", "monthly_count"]


def test_negative_monthly_clipped(tmp_path: Path) -> None:
    out = tidy_two_months(
        tmp_path, "q2", [q2_release("v2.0.54", 100)], [q2_release("v2.0.54", 90)]
    )
    assert out["monthly_count"].to_list() == [0]

"""Tests for the dashboard data helpers in metrics.py."""

import datetime
from pathlib import Path

import polars as pl
import pytest
from metrics import (
    comparison_by_month,
    last_full_month,
    latest_release,
    load_discussions,
    load_releases,
    tracking_note,
)


def downloads(rows: list[tuple[str, str, str, int]]) -> pl.DataFrame:
    """A downloads-tidy frame from `(date, major_minor, type, monthly_count)` rows."""
    return pl.DataFrame(
        rows,
        schema={
            "date": pl.String,
            "major_minor": pl.String,
            "type": pl.String,
            "monthly_count": pl.Int64,
        },
        orient="row",
    ).with_columns(pl.col("date").str.to_date("%Y-%m-%d"))


def test_comparison_share() -> None:
    q1 = downloads(
        [
            ("2027-01-31", "1.8", "RELEASE", 900),
            ("2027-01-31", "1.9", "PRE-RELEASE", 50),
        ]
    )
    q2 = downloads([("2027-01-31", "2.0", "RELEASE", 100)])
    out = comparison_by_month(q1, q2)
    assert out.columns == ["date", "product", "monthly_count", "share"]
    assert out.sort("product")["monthly_count"].to_list() == [900, 100]
    assert out["share"].to_list() == [0.1, 0.1]


def test_comparison_starts_at_first_q2_month() -> None:
    q1 = downloads(
        [
            ("2026-12-31", "1.8", "RELEASE", 800),
            ("2027-01-31", "1.8", "RELEASE", 900),
        ]
    )
    q2 = downloads([("2027-01-31", "2.0", "RELEASE", 100)])
    out = comparison_by_month(q1, q2)
    assert out["date"].unique().to_list() == [datetime.date(2027, 1, 1)]


def test_comparison_empty_q2() -> None:
    q1 = downloads([("2027-01-31", "1.8", "RELEASE", 900)])
    out = comparison_by_month(q1, downloads([]))
    assert out.is_empty()
    assert out.columns == ["date", "product", "monthly_count", "share"]


@pytest.mark.filterwarnings("error")
def test_comparison_q2_without_stable_release() -> None:
    q1 = downloads([("2027-01-31", "1.8", "RELEASE", 900)])
    q2 = downloads([("2027-01-31", "2.0", "PRE-RELEASE", 100)])
    out = comparison_by_month(q1, q2)
    assert out.is_empty()
    assert out.columns == ["date", "product", "monthly_count", "share"]


def test_last_full_month_skips_current() -> None:
    data = downloads(
        [
            ("2026-11-30", "2.0", "RELEASE", 30),
            ("2026-11-30", "2.0", "PRE-RELEASE", 10),
            ("2026-12-20", "2.0", "RELEASE", 5),
        ]
    )
    assert last_full_month(data, datetime.date(2026, 12, 21)) == 40
    assert last_full_month(downloads([]), datetime.date(2026, 12, 21)) is None


def test_latest_release() -> None:
    releases = pl.DataFrame(
        {
            "created": [
                datetime.datetime(2026, 12, 15),
                datetime.datetime(2026, 12, 16),
                datetime.datetime(2026, 12, 16),
            ],
            "version": ["2.0.53", "2.0.54", "2.0.54"],
            "download_count": [400, 300, 70],
        }
    )
    assert latest_release(releases) == ("v2.0.54", 370)
    assert latest_release(releases.clear()) is None


def test_load_releases_q2(tmp_path: Path) -> None:
    folder = tmp_path / "q2"
    folder.mkdir()
    (folder / "releases.csv").write_text(
        "created,name,is_prerelease,download_count\n"
        '"2026-12-21T09:27:45Z","q2-2.0.55-nightly.20261221-linux_amd64.tar.gz",true,28\n'
        '"2026-12-16T23:10:26Z","q2-2.0.54-linux_amd64.tar.gz",false,100\n'
        '"2026-12-16T23:10:26Z","q2-2.0.54-linux_amd64.tar.gz.sha256",false,9\n'
        '"2026-12-16T23:10:26Z","q2-2.0.54-windows_amd64.zip",false,20\n'
        '"2026-12-16T23:10:26Z","quarto-hub-mcp-2.0.54.tar.gz",false,3\n'
        '"2026-11-17T21:46:28Z","q2-0.47.0-darwin_arm64.tar.gz",false,50\n'
    )
    out = load_releases("q2", root=tmp_path).sort("download_count")
    assert out["name"].to_list() == [
        "q2-2.0.54-windows_amd64.zip",
        "q2-0.47.0-darwin_arm64.tar.gz",
        "q2-2.0.54-linux_amd64.tar.gz",
    ]
    assert out["version"].to_list() == ["2.0.54", "0.47.0", "2.0.54"]
    assert out["major_minor"].unique().to_list() == ["2.0"]
    assert out["platform"].to_list() == ["windows_amd64", "darwin_arm64", "linux_amd64"]
    assert out["type"].unique().to_list() == ["RELEASE"]


def test_tracking_note() -> None:
    first_snapshot = datetime.date(2026, 12, 20)
    assert (
        tracking_note(downloads([]), first_snapshot) == "Tracking starts January 2027."
    )
    data = downloads([("2027-01-31", "2.0", "RELEASE", 1)])
    assert tracking_note(data, first_snapshot) is None


def test_load_discussions_own_qa_board(tmp_path: Path) -> None:
    header = "number,createdAt,closed,isAnswered,answerChosenAt,category,repliedAt\n"
    rows = {
        "quarto-cli": [
            "1,2026-12-01T00:00:00Z,false,true,2026-12-02T00:00:00Z,Q&A (Q1),2026-12-01T01:00:00Z",
            "2,2026-12-01T00:00:00Z,false,false,null,Q&A (Q2),null",
            "3,2026-12-01T00:00:00Z,false,null,null,Feature Requests,null",
        ],
        "q2": [
            "4,2026-12-01T00:00:00Z,false,false,null,Q&A,null",
            "5,2026-12-01T00:00:00Z,false,null,null,Ideas,null",
        ],
    }
    for repo, lines in rows.items():
        (tmp_path / repo).mkdir()
        (tmp_path / repo / "discussions.csv").write_text(
            header + "\n".join(lines) + "\n"
        )
    q1 = load_discussions("quarto-cli", root=tmp_path)
    assert q1["number"].to_list() == [1]
    assert q1["state"].to_list() == ["answered"]
    assert load_discussions("q2", root=tmp_path)["number"].to_list() == [4]

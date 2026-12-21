"""Tests for the value box counts of an issues and discussions period."""

import datetime

import polars as pl
from metrics import period_counts

ISSUE_SCHEMA = {"number": pl.Int64, "state": pl.String, "date_diff": pl.Duration("us")}
DISCUSSION_SCHEMA = {
    "number": pl.Int64,
    "category": pl.String,
    "createdAt": pl.Datetime("us"),
    "repliedAt": pl.Datetime("us"),
}


def test_period_counts_empty() -> None:
    out = period_counts(
        pl.DataFrame(schema=ISSUE_SCHEMA), pl.DataFrame(schema=DISCUSSION_SCHEMA)
    )
    assert out == {
        "opened": 0,
        "closed": 0,
        "time_closed": "Average time to close (days): NA",
        "discussions": 0,
        "time_replied": "Average time to reply (days): NA",
    }


def test_period_counts_basic() -> None:
    day = datetime.timedelta(days=1)
    issues = pl.DataFrame(
        {
            "number": [1, 2, 2, 3],
            "state": ["opened", "opened", "closed", "opened"],
            "date_diff": [None, 3 * day, 3 * day, None],
        },
        schema=ISSUE_SCHEMA,
    )
    start = datetime.datetime(2026, 12, 1)
    discussions = pl.DataFrame(
        {
            "number": [10, 11],
            "category": ["Q&A", "Q&A"],
            "createdAt": [start, start],
            "repliedAt": [start + day, start + 2 * day],
        },
        schema=DISCUSSION_SCHEMA,
    )
    assert period_counts(issues, discussions) == {
        "opened": 3,
        "closed": 1,
        "time_closed": "Average time to close (days): 3.0",
        "discussions": 2,
        "time_replied": "Average time to reply (days): 1.5",
    }

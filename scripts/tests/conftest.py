import pytest


@pytest.fixture(autouse=True)
def isolate_execution_summaries(tmp_path, monkeypatch):
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(tmp_path / "summary.md"))

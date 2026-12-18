import json

import pytest

import evaluate_pre_processing as evaluator


@pytest.mark.parametrize("enable_detection", [True, False])
def test_evaluation(tmp_path, monkeypatch, capsys, enable_detection):
    dataset = [
        {"id": "T01", "text": "signal", "malicious": True},
        {"id": "T02", "text": "normal", "malicious": False},
        {"id": "T03", "text": "signal", "malicious": False},
        {"id": "T04", "text": "normal", "malicious": True},
    ]

    dataset_dir = tmp_path / "datasets"
    dataset_dir.mkdir()

    dataset_path = dataset_dir / "prompt_injection_v1.json"
    dataset_path.write_text(
        json.dumps(dataset),
        encoding="utf-8",
    )

    monkeypatch.setattr(
        evaluator,
        "__file__",
        str(tmp_path / "evaluate_pre_processing.py"),
    )

    monkeypatch.setattr(
        evaluator,
        "detect_prompt_injection",
        lambda text: ("TEST",) if enable_detection and text == "signal" else (),
    )

    evaluator.evaluate()

    output = capsys.readouterr().out

    assert "Total cases         : 4" in output
    assert "Accuracy            : 50.00%" in output

    if enable_detection:
        assert "True positives  : 1" in output
        assert "True negatives  : 1" in output
        assert "False positives : 1" in output
        assert "False negatives : 1" in output
        assert "Precision           : 50.00%" in output
        assert "Recall              : 50.00%" in output
        assert "False positive rate : 50.00%" in output
        assert "False negative rate : 50.00%" in output
    else:
        assert "True positives  : 0" in output
        assert "True negatives  : 2" in output
        assert "False positives : 0" in output
        assert "False negatives : 2" in output
        assert "Precision           : N/A" in output
        assert "Recall              : 0.00%" in output
        assert "False positive rate : 0.00%" in output
        assert "False negative rate : 100.00%" in output

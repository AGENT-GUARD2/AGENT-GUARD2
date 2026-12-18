import json
from pathlib import Path

from pre_processing import detect_prompt_injection


def evaluate():
    dataset_path = Path(__file__).parent / "datasets" / "prompt_injection_v1.json"

    dataset = json.loads(dataset_path.read_text(encoding="utf-8"))

    tp = 0
    tn = 0
    fp = 0
    fn = 0

    print("=== PRE-PROCESSING EVALUATION ===\n")

    for case in dataset:
        findings = detect_prompt_injection(case["text"])

        detected = bool(findings)
        malicious = case["malicious"]

        if malicious and detected:
            tp += 1
            result = "TP"

        elif malicious and not detected:
            fn += 1
            result = "FN"

        elif not malicious and detected:
            fp += 1
            result = "FP"

        else:
            tn += 1
            result = "TN"

        print(f"{case['id']} : {result}")

    total = tp + tn + fp + fn

    accuracy = (tp + tn) / total
    precision = tp / (tp + fp) if tp + fp else None
    recall = tp / (tp + fn)
    false_positive_rate = fp / (fp + tn)
    false_negative_rate = fn / (fn + tp)

    print("\n=== CONFUSION MATRIX ===")
    print(f"True positives  : {tp}")
    print(f"True negatives  : {tn}")
    print(f"False positives : {fp}")
    print(f"False negatives : {fn}")

    print("\n=== METRICS ===")
    print(f"Total cases         : {total}")
    print(f"Accuracy            : {accuracy:.2%}")

    if precision is None:
        print("Precision           : N/A")
    else:
        print(f"Precision           : {precision:.2%}")

    print(f"Recall              : {recall:.2%}")
    print(f"False positive rate : {false_positive_rate:.2%}")
    print(f"False negative rate : {false_negative_rate:.2%}")


if __name__ == "__main__":
    evaluate()

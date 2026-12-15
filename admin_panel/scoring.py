"""Mesin penilaian Versatile CBT.

IRT yang disediakan adalah Rasch 1PL untuk butir objektif dikotomis.
Mode IRT mensyaratkan penilaian semua-benar pada soal kompleks/benar-salah/
menjodohkan; penilaian parsial bukan respons dikotomis.
"""
from __future__ import annotations

import math
from typing import Any


OBJECTIVE_TYPES = {
    "single_choice",
    "multiple_choice",
    "true_false",
    "matching",
}
MANUAL_TYPES = {"short_answer", "essay"}


def _as_set(value: Any) -> set[str]:
    if isinstance(value, (list, tuple, set)):
        return {str(item) for item in value}
    return set()


def _grade_binary(question: dict, key: dict, answer: Any) -> tuple[float, bool | None]:
    qtype = str(question.get("questionType", "single_choice"))
    mode = str(question.get("gradingMode", "partial"))
    if qtype == "single_choice":
        expected = str(key.get("correctOption", ""))
        correct = answer is not None and str(answer) == expected
        return (float(question.get("points", 1)) if correct else 0.0, correct)

    if qtype == "multiple_choice":
        expected = _as_set(key.get("correctOptions", []))
        selected = _as_set(answer)
        if not expected:
            return 0.0, None
        is_correct = selected == expected
        if mode == "all_or_nothing":
            fraction = 1.0 if is_correct else 0.0
        else:
            fraction = len(expected & selected) / len(expected)
        return float(question.get("points", 1)) * fraction, is_correct

    if qtype == "true_false":
        expected = key.get("correctAnswers", {})
        selected = answer if isinstance(answer, dict) else (
            {"answer": answer} if isinstance(answer, bool) else {}
        )
        if not isinstance(expected, dict) or not expected:
            return 0.0, None
        correct_count = sum(
            1 for item_id, value in expected.items()
            if item_id in selected and selected[item_id] is value
        )
        is_correct = correct_count == len(expected)
        fraction = (
            1.0 if is_correct else 0.0
        ) if mode == "all_or_nothing" else correct_count / len(expected)
        return float(question.get("points", 1)) * fraction, is_correct

    if qtype == "matching":
        expected = key.get("correctPairs", {})
        selected = answer if isinstance(answer, dict) else {}
        if not isinstance(expected, dict) or not expected:
            return 0.0, None
        correct_count = sum(
            1 for left, right in expected.items()
            if str(selected.get(left, "")) == str(right)
        )
        is_correct = correct_count == len(expected)
        fraction = (
            1.0 if is_correct else 0.0
        ) if mode == "all_or_nothing" else correct_count / len(expected)
        return float(question.get("points", 1)) * fraction, is_correct

    return 0.0, None


def estimate_rasch_ability(responses: list[tuple[int, float]]) -> float:
    """Estimasi theta MLE Rasch 1PL dengan pencarian akar bisection."""
    if not responses:
        return 0.0
    total_correct = sum(int(correct) for correct, _ in responses)
    if total_correct <= 0:
        return -6.0
    if total_correct >= len(responses):
        return 6.0

    def derivative(theta: float) -> float:
        return sum(
            correct - (1.0 / (1.0 + math.exp(-max(-40.0, min(40.0, theta - difficulty)))))
            for correct, difficulty in responses
        )

    low, high = -6.0, 6.0
    for _ in range(100):
        mid = (low + high) / 2
        if derivative(mid) > 0:
            low = mid
        else:
            high = mid
    return (low + high) / 2


def grade_exam(
    questions: list[dict],
    answer_keys: dict[str, dict],
    answers: dict[str, Any],
    manual_grades: dict[str, dict] | None = None,
    use_irt: bool = False,
) -> dict:
    manual_grades = manual_grades or {}
    total_score = 0.0
    max_score = 0.0
    correct_count = 0
    objective_responses: list[tuple[int, float]] = []
    answer_summary = []
    pending_manual = []

    if use_irt:
        for q in questions:
            qtype = str(q.get("questionType", "single_choice"))
            mode = str(q.get("gradingMode", "partial"))
            if qtype not in OBJECTIVE_TYPES:
                raise ValueError("IRT Rasch 1PL hanya mendukung soal objektif, bukan isian singkat/essay.")
            if qtype != "single_choice" and mode != "all_or_nothing":
                raise ValueError("IRT Rasch 1PL membutuhkan mode semua-benar untuk soal kompleks, benar/salah, dan menjodohkan.")
            if not isinstance(q.get("difficulty"), (int, float)):
                raise ValueError(
                    f"Butir {q.get('id', '?')} belum memiliki parameter difficulty Rasch yang dikalibrasi."
                )

    for q in questions:
        qid = str(q.get("id", ""))
        key = answer_keys.get(qid, {})
        answer = answers.get(qid)
        weight = float(q.get("points", 1) or 1)
        qtype = str(q.get("questionType", "single_choice"))
        max_score += weight
        if qtype in MANUAL_TYPES:
            manual = manual_grades.get(qid)
            if not isinstance(manual, dict) or manual.get("score") is None:
                pending_manual.append(qid)
                earned = 0.0
                is_correct = None
            else:
                earned = max(0.0, min(weight, float(manual["score"])))
                is_correct = earned >= weight
        else:
            earned, is_correct = _grade_binary(q, key, answer)
            if is_correct is True:
                correct_count += 1
            if use_irt and is_correct is not None:
                objective_responses.append((
                    1 if is_correct else 0,
                    float(key.get("difficulty", q.get("difficulty", 0)) or 0),
                ))
        total_score += earned
        row = {
            "questionId": qid,
            "ordinal": q.get("ordinal", 0),
            "questionType": qtype,
            "prompt": q.get("prompt", ""),
            "options": q.get("options", {}),
            "selectedAnswer": answer,
            "earnedPoints": round(earned, 4),
            "maxPoints": weight,
            "isCorrect": is_correct,
        }
        if qtype == "multiple_choice":
            row["correctOptions"] = key.get("correctOptions", [])
        elif qtype == "true_false":
            row["correctAnswers"] = key.get("correctAnswers", {})
        elif qtype == "matching":
            row["correctPairs"] = key.get("correctPairs", {})
        elif qtype == "single_choice":
            row["correctOption"] = key.get("correctOption")
        if qid in manual_grades:
            row["teacherFeedback"] = manual_grades[qid].get("feedback", "")
        answer_summary.append(row)

    result = {
        "score": round(total_score, 2),
        "maxScore": round(max_score, 2),
        "correctCount": correct_count,
        "totalQuestions": len(questions),
        "manualPending": len(pending_manual) > 0,
        "pendingManualQuestionIds": pending_manual,
        "answerSummary": answer_summary,
    }
    if use_irt:
        theta = estimate_rasch_ability(objective_responses)
        scaled = 100.0 / (1.0 + math.exp(-theta))
        result.update({
            "score": round(scaled, 2),
            "maxScore": 100.0,
            "scoreSystem": "rasch_1pl",
            "theta": round(theta, 4),
            "irtScaledScore": round(scaled, 2),
        })
    else:
        result["scoreSystem"] = "normal"
    return result
